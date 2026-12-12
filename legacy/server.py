"""iphone-mic: use an iPhone (Safari) as a Windows-wide microphone.

iPhone Safari --(WebSocket, Int16 PCM)--> this server --> VB-CABLE "CABLE Input"
Windows apps then record from "CABLE Output", which behaves like a real mic.

HTTPS (required by Safari for microphone access) is provided by
`tailscale serve`, which this script starts in the foreground and stops on exit.
The HTTP server itself listens on 127.0.0.1 only, and requests arriving through
Tailscale are accepted only from the PC owner's own Tailscale login.

Designed to run unattended from Windows logon (see install_autostart.ps1):
it waits for Tailscale and VB-CABLE to become ready and restarts either if
it drops (e.g. after sleep/resume).
"""

from __future__ import annotations

import argparse
import asyncio
import json
import logging
import logging.handlers
import os
import shutil
import subprocess
import sys
import threading
from contextlib import suppress
from pathlib import Path

import numpy as np
import sounddevice as sd
from aiohttp import WSMsgType, web

HERE = Path(__file__).resolve().parent
STATIC = HERE / "static"
OUT_RATE = 48000
LOG_DIR = Path(os.environ.get("LOCALAPPDATA", str(HERE))) / "iphone-mic"
NO_WINDOW = 0x08000000 if os.name == "nt" else 0  # CREATE_NO_WINDOW

log = logging.getLogger("iphone-mic")


def setup_logging() -> None:
    LOG_DIR.mkdir(parents=True, exist_ok=True)
    fmt = logging.Formatter("%(asctime)s %(levelname)s %(message)s", "%Y-%m-%d %H:%M:%S")
    fh = logging.handlers.RotatingFileHandler(LOG_DIR / "server.log", maxBytes=512_000,
                                              backupCount=3, encoding="utf-8")
    fh.setFormatter(fmt)
    log.addHandler(fh)
    if sys.stdout is not None:  # pythonw.exe has no console
        with suppress(AttributeError, OSError, ValueError):
            sys.stdout.reconfigure(encoding="utf-8")
        sh = logging.StreamHandler(sys.stdout)
        sh.setFormatter(fmt)
        log.addHandler(sh)
    log.setLevel(logging.INFO)


class RingBuffer:
    """Thread-safe float32 jitter buffer between the network and PortAudio."""

    def __init__(self, rate: int, prebuffer_ms: int, max_ms: int) -> None:
        self.buf = np.zeros(rate * 2, dtype=np.float32)  # 2 s capacity
        self.size = 0
        self.read_pos = 0
        self.lock = threading.Lock()
        self.prebuffer = rate * prebuffer_ms // 1000
        self.max_fill = rate * max_ms // 1000
        self.playing = False
        self.underruns = 0
        self.dropped = 0

    def write(self, samples: np.ndarray) -> None:
        cap = len(self.buf)
        with self.lock:
            n = len(samples)
            if n >= cap:
                samples = samples[-cap:]
                n = cap
            write_pos = (self.read_pos + self.size) % cap
            first = min(n, cap - write_pos)
            self.buf[write_pos:write_pos + first] = samples[:first]
            self.buf[: n - first] = samples[first:]
            self.size += n
            if self.size > cap:
                self.read_pos = (self.read_pos + self.size - cap) % cap
                self.size = cap
            # Keep latency bounded: drop the oldest audio beyond max_fill.
            if self.size > self.max_fill:
                excess = self.size - self.prebuffer
                self.read_pos = (self.read_pos + excess) % cap
                self.size -= excess
                self.dropped += excess

    def read(self, out: np.ndarray) -> None:
        cap = len(self.buf)
        n = len(out)
        with self.lock:
            if not self.playing:
                if self.size < self.prebuffer:
                    out.fill(0)
                    return
                self.playing = True
            take = min(n, self.size)
            first = min(take, cap - self.read_pos)
            out[:first] = self.buf[self.read_pos:self.read_pos + first]
            out[first:take] = self.buf[: take - first]
            out[take:] = 0
            self.read_pos = (self.read_pos + take) % cap
            self.size -= take
            if take < n:
                self.playing = False
                self.underruns += 1

    def clear(self) -> None:
        with self.lock:
            self.size = 0
            self.playing = False

    @property
    def fill_ms(self) -> float:
        return self.size * 1000 / OUT_RATE


def resample(x: np.ndarray, src: int, dst: int) -> np.ndarray:
    if src == dst or len(x) == 0:
        return x
    n_out = round(len(x) * dst / src)
    t = np.linspace(0, len(x) - 1, n_out, dtype=np.float64)
    return np.interp(t, np.arange(len(x)), x).astype(np.float32)


def find_output_device(name_hint: str | None) -> int | None:
    """Prefer a WASAPI 'CABLE Input' device, else any host API, else None."""
    hint = (name_hint or "CABLE Input").lower()
    hostapis = sd.query_hostapis()
    candidates = []
    for idx, dev in enumerate(sd.query_devices()):
        if dev["max_output_channels"] < 1 or hint not in dev["name"].lower():
            continue
        api = hostapis[dev["hostapi"]]["name"]
        candidates.append((0 if "WASAPI" in api else 1, idx))
    return min(candidates)[1] if candidates else None


class Audio:
    """Owns the PortAudio output stream and reopens it when it dies."""

    def __init__(self, ring: RingBuffer, hint: str | None, speaker: bool) -> None:
        self.ring, self.hint, self.speaker = ring, hint, speaker
        self.stream: sd.OutputStream | None = None
        self.name = "not ready"
        self._warned = False
        self._lock = threading.Lock()

    def ensure(self) -> None:
        with self._lock:
            if self.stream is not None and self.stream.active:
                return
            if self.stream is not None:
                log.warning("audio stream stopped; reopening")
                with suppress(sd.PortAudioError):
                    self.stream.close()
                self.stream = None
                sd._terminate()  # rescan devices
                sd._initialize()
            try:
                device = None if self.speaker else find_output_device(self.hint)
                if device is None and not self.speaker:
                    if not self._warned:
                        log.error("VB-CABLE ('CABLE Input') not found; will keep retrying. "
                                  "Install it from https://vb-audio.com/Cable/")
                        self._warned = True
                    sd._terminate()
                    sd._initialize()
                    return
                self.stream = self._open(device)
                self.name = ("default speaker (test mode)" if device is None
                             else sd.query_devices(device)["name"])
                self._warned = False
                log.info("audio output -> %s", self.name)
            except (sd.PortAudioError, OSError, ValueError, RuntimeError) as e:  # device busy, driver restarting, ...
                log.error("could not open audio output: %s", e)
                self.stream = None

    def _open(self, device: int | None) -> sd.OutputStream:
        ring = self.ring

        def callback(outdata, frames, _time, _status):
            mono = np.empty(frames, dtype=np.float32)
            ring.read(mono)
            outdata[:] = mono[:, None]

        kwargs = {"samplerate": OUT_RATE, "channels": 1, "dtype": "float32",
                  "callback": callback, "latency": "low", "device": device}
        if device is not None:
            api = sd.query_hostapis(sd.query_devices(device)["hostapi"])["name"]
            if "WASAPI" in api:
                kwargs["extra_settings"] = sd.WasapiSettings(auto_convert=True)
        stream = sd.OutputStream(**kwargs)
        stream.start()
        return stream

    def close(self) -> None:
        with self._lock:
            if self.stream is not None:
                self.stream.stop()
                self.stream.close()
                self.stream = None


def tailscale_exe() -> str | None:
    found = shutil.which("tailscale")
    if found:
        return found
    default = Path(os.environ.get("ProgramFiles", r"C:\Program Files")) / "Tailscale" / "tailscale.exe"
    return str(default) if default.exists() else None


def kill_with_parent(proc: subprocess.Popen) -> object | None:
    """On Windows, put proc in a Job Object that is killed when this process dies
    (even if it is force-killed), so `tailscale serve` never outlives us."""
    if os.name != "nt":
        return None
    import ctypes
    from ctypes import wintypes

    class IO_COUNTERS(ctypes.Structure):
        _fields_ = [(n, ctypes.c_ulonglong) for n in (
            "ReadOperationCount", "WriteOperationCount", "OtherOperationCount",
            "ReadTransferCount", "WriteTransferCount", "OtherTransferCount")]

    class BASIC_LIMIT(ctypes.Structure):
        _fields_ = [("PerProcessUserTimeLimit", ctypes.c_longlong),
                    ("PerJobUserTimeLimit", ctypes.c_longlong),
                    ("LimitFlags", wintypes.DWORD),
                    ("MinimumWorkingSetSize", ctypes.c_size_t),
                    ("MaximumWorkingSetSize", ctypes.c_size_t),
                    ("ActiveProcessLimit", wintypes.DWORD),
                    ("Affinity", ctypes.c_size_t),
                    ("PriorityClass", wintypes.DWORD),
                    ("SchedulingClass", wintypes.DWORD)]

    class EXTENDED_LIMIT(ctypes.Structure):
        _fields_ = [("BasicLimitInformation", BASIC_LIMIT),
                    ("IoInfo", IO_COUNTERS),
                    ("ProcessMemoryLimit", ctypes.c_size_t),
                    ("JobMemoryLimit", ctypes.c_size_t),
                    ("PeakProcessMemoryUsed", ctypes.c_size_t),
                    ("PeakJobMemoryUsed", ctypes.c_size_t)]

    k32 = ctypes.WinDLL("kernel32", use_last_error=True)
    k32.CreateJobObjectW.restype = wintypes.HANDLE
    k32.OpenProcess.restype = wintypes.HANDLE
    job = k32.CreateJobObjectW(None, None)
    info = EXTENDED_LIMIT()
    info.BasicLimitInformation.LimitFlags = 0x2000  # JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE
    k32.SetInformationJobObject(wintypes.HANDLE(job), 9, ctypes.byref(info),
                                ctypes.sizeof(info))  # 9 = ExtendedLimitInformation
    hproc = k32.OpenProcess(0x0001 | 0x0100, False, proc.pid)  # TERMINATE | SET_QUOTA
    k32.AssignProcessToJobObject(wintypes.HANDLE(job), wintypes.HANDLE(hproc))
    k32.CloseHandle(wintypes.HANDLE(hproc))
    return job  # keep the handle open for our lifetime


class Serve:
    """Keeps a foreground `tailscale serve` running once Tailscale is up."""

    def __init__(self, https_port: int, local_port: int) -> None:
        self.https_port, self.local_port = https_port, local_port
        self.ts = tailscale_exe()
        self.proc: subprocess.Popen | None = None
        self.job = None
        self.url: str | None = None
        self.owner: str | None = None
        self._waiting_logged = False

    def info(self) -> tuple[str, str] | None:
        out = subprocess.run([self.ts, "status", "--json"], capture_output=True, text=True,
                             timeout=10, creationflags=NO_WINDOW, check=False).stdout
        st = json.loads(out)
        if st.get("BackendState") != "Running":
            return None
        dns = st["Self"]["DNSName"].rstrip(".")
        owner = st["User"][str(st["Self"]["UserID"])]["LoginName"]
        return dns, owner

    def ensure(self) -> None:
        if self.proc is not None and self.proc.poll() is None:
            return
        if self.proc is not None:
            log.warning("tailscale serve exited (code %s); restarting", self.proc.returncode)
            self.proc = None
        if not self.ts:
            if not self._waiting_logged:
                log.error("tailscale.exe not found")
                self._waiting_logged = True
            return
        try:
            got = self.info()
        except (OSError, subprocess.SubprocessError, ValueError, LookupError, TypeError, AttributeError) as e:
            got = None
            if not self._waiting_logged:
                log.info("waiting for Tailscale (%s)", e)
        if got is None:
            if not self._waiting_logged:
                log.info("waiting for Tailscale to be connected...")
                self._waiting_logged = True
            return
        self._waiting_logged = False
        dns, self.owner = got
        self.proc = subprocess.Popen(
            [self.ts, "serve", f"--https={self.https_port}", f"http://127.0.0.1:{self.local_port}"],
            stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
            creationflags=NO_WINDOW)
        self.job = kill_with_parent(self.proc)
        suffix = "" if self.https_port == 443 else f":{self.https_port}"
        self.url = f"https://{dns}{suffix}/"
        log.info("published on the tailnet: %s", self.url)

    def stop(self) -> None:
        if self.proc and self.proc.poll() is None:
            self.proc.terminate()
            try:
                self.proc.wait(timeout=5)
            except subprocess.TimeoutExpired:
                self.proc.kill()


def build_app(ring: RingBuffer, audio: Audio, serve: Serve | None, state: dict) -> web.Application:
    def allowed(req: web.Request) -> bool:
        """Through `tailscale serve`, only the PC owner's own login is accepted.
        Direct local requests (no forwarding headers) come from this PC itself."""
        via_tailscale = ("X-Forwarded-For" in req.headers
                         or "Tailscale-User-Login" in req.headers)
        if not via_tailscale:
            return True
        login = req.headers.get("Tailscale-User-Login")
        ok = serve is not None and serve.owner is not None and login == serve.owner
        if not ok:
            log.warning("rejected request from %s (login=%s)",
                        req.headers.get("X-Forwarded-For"), login or "none")
        return ok

    @web.middleware
    async def guard(req, handler):
        if not allowed(req):
            raise web.HTTPForbidden(text="forbidden")
        return await handler(req)

    async def index(_req):
        return web.FileResponse(STATIC / "index.html", headers={"Cache-Control": "no-store"})

    async def manifest(_req):
        return web.FileResponse(STATIC / "manifest.json",
                                headers={"Content-Type": "application/manifest+json"})

    async def status(_req):
        return web.json_response({
            "clients": state["clients"],
            "device": audio.name,
            "audio_ok": audio.stream is not None and audio.stream.active,
            "url": serve.url if serve else None,
            "buffer_ms": round(ring.fill_ms, 1),
            "underruns": ring.underruns,
        })

    async def ws_handler(req):
        ws = web.WebSocketResponse(heartbeat=10, max_msg_size=1 << 20)
        await ws.prepare(req)
        if state["clients"] >= 1:
            await ws.send_json({"type": "error", "message": "busy"})
            await ws.close()
            return ws
        state["clients"] += 1
        src_rate = OUT_RATE
        log.info("client connected (%s)", req.headers.get("X-Forwarded-For", "local"))
        try:
            async for msg in ws:
                if msg.type == WSMsgType.BINARY:
                    pcm = np.frombuffer(msg.data, dtype="<i2").astype(np.float32) / 32768.0
                    ring.write(resample(pcm, src_rate, OUT_RATE))
                elif msg.type == WSMsgType.TEXT:
                    data = json.loads(msg.data)
                    if data.get("type") == "hello":
                        src_rate = int(data.get("sampleRate", OUT_RATE))
                        ring.clear()
                        log.info("stream started: %d Hz", src_rate)
                    elif data.get("type") == "ping":
                        await ws.send_json({"type": "pong", "t": data.get("t"),
                                            "buffer_ms": round(ring.fill_ms, 1),
                                            "audio_ok": audio.stream is not None
                                            and audio.stream.active})
        finally:
            state["clients"] -= 1
            ring.clear()
            log.info("client disconnected")
        return ws

    async def watchdog(app):
        loop = asyncio.get_running_loop()

        async def run():
            while True:
                # PortAudio (WASAPI/COM) must be driven from the thread that
                # initialised it, so this runs on the event-loop (main) thread.
                audio.ensure()
                if serve is not None:
                    await loop.run_in_executor(None, serve.ensure)
                await asyncio.sleep(5)

        task = asyncio.create_task(run())
        yield
        task.cancel()

    app = web.Application(middlewares=[guard])
    app.router.add_get("/", index)
    app.router.add_get("/manifest.json", manifest)
    app.router.add_get("/status", status)
    app.router.add_get("/ws", ws_handler)
    app.cleanup_ctx.append(watchdog)
    return app


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--port", type=int, default=18765, help="local HTTP port (127.0.0.1)")
    ap.add_argument("--https-port", type=int, default=14443,
                    help="tailnet HTTPS port used by tailscale serve")
    ap.add_argument("--device", help="output device name substring (default: 'CABLE Input')")
    ap.add_argument("--speaker", action="store_true",
                    help="play to the default speaker instead (for testing)")
    ap.add_argument("--no-tailscale", action="store_true", help="do not start tailscale serve")
    ap.add_argument("--prebuffer-ms", type=int, default=60)
    ap.add_argument("--max-buffer-ms", type=int, default=250)
    ap.add_argument("--list-devices", action="store_true")
    args = ap.parse_args()

    if args.list_devices:
        print(sd.query_devices())
        return

    setup_logging()
    log.info("starting (pid %d)", os.getpid())
    # Fail fast if another instance already owns the port, before touching
    # audio or tailscale serve (which would clobber the running instance's mapping).
    import socket
    probe = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    try:
        probe.bind(("127.0.0.1", args.port))
    except OSError:
        log.error("127.0.0.1:%d is in use - another instance is already running; exiting",
                  args.port)
        sys.exit(1)
    finally:
        probe.close()
    ring = RingBuffer(OUT_RATE, args.prebuffer_ms, args.max_buffer_ms)
    audio = Audio(ring, args.device, args.speaker)
    serve = None if args.no_tailscale else Serve(args.https_port, args.port)
    state = {"clients": 0}

    try:
        web.run_app(build_app(ring, audio, serve, state), host="127.0.0.1", port=args.port,
                    print=None, handle_signals=True)
    except OSError as e:
        log.error("cannot listen on 127.0.0.1:%d (%s) - already running?", args.port, e)
        sys.exit(1)
    finally:
        audio.close()
        if serve:
            serve.stop()
        log.info("stopped")


if __name__ == "__main__":
    main()

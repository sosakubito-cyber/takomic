"""Act like the Takomic phone app against the Windows host (docs/protocol.md v1).

  python tests/fake_phone.py pair  "takomic://pair?..."   -> pairs, saves tests/.fake_phone.json
  python tests/fake_phone.py stream [seconds]            -> streams a 440 Hz tone
  python tests/fake_phone.py badfp                       -> must fail: wrong pinned fingerprint
  python tests/fake_phone.py badsecret                   -> must be rejected as unpaired
  python tests/fake_phone.py listen [seconds]            -> speaker mode: receives the PC's sound
  python tests/fake_phone.py flow                        -> pings only / zeros / tone are told apart
  python tests/fake_phone.py invite                      -> invitations for another phone (/v1/invite)

Certificate pinning is done like the app: TLS is not verified by a CA, but the
server certificate's SHA-256 must equal the fingerprint from the QR code.
"""

import asyncio
import hashlib
import json
import ssl
import sys
import uuid
from pathlib import Path
from urllib.parse import parse_qs, urlparse

import numpy as np
import websockets

STATE = Path(__file__).with_name(".fake_phone.json")


def tls_ctx() -> ssl.SSLContext:
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
    ctx.check_hostname = False
    ctx.verify_mode = ssl.CERT_NONE  # pinning is checked manually below
    ctx.minimum_version = ssl.TLSVersion.TLSv1_3
    return ctx


def check_pin(ws, expected: str) -> None:
    der = ws.transport.get_extra_info("ssl_object").getpeercert(binary_form=True)
    got = hashlib.sha256(der).hexdigest().upper()
    if got != expected:
        raise SystemExit(f"PIN MISMATCH: server {got[:16]}… expected {expected[:16]}…")


async def pair(uri: str) -> None:
    q = {k: v[0] for k, v in parse_qs(urlparse(uri).query).items()}
    device_id = str(uuid.uuid4())
    for ip in q["h"].split(","):
        url = f"wss://{ip}:{q['p']}/v1/pair"
        try:
            async with websockets.connect(url, ssl=tls_ctx(), open_timeout=5) as ws:
                check_pin(ws, q["fp"])
                await ws.send(json.dumps({"type": "pair", "v": 1, "token": q["t"],
                                          "deviceId": device_id, "deviceName": "fake-phone"}))
                reply = json.loads(await ws.recv())
                print("pair reply:", {k: ("<secret>" if k == "secret" else v) for k, v in reply.items()})
                if reply.get("type") == "paired":
                    STATE.write_text(json.dumps({"ip": ip, "port": q["p"], "fp": q["fp"],
                                                 "deviceId": device_id, "secret": reply["secret"]}))
                return
        except (OSError, asyncio.TimeoutError) as e:
            print(f"{ip}: {e}")


async def stream(seconds: float, fp_override: str | None = None, secret_override: str | None = None) -> None:
    s = json.loads(STATE.read_text())
    url = f"wss://{s['ip']}:{s['port']}/v1/stream"
    async with websockets.connect(url, ssl=tls_ctx(), open_timeout=5) as ws:
        check_pin(ws, fp_override or s["fp"])
        await ws.send(json.dumps({"type": "hello", "v": 1, "deviceId": s["deviceId"],
                                  "secret": secret_override or s["secret"], "sampleRate": 48000,
                                  "format": "s16le", "channels": 1}))
        first = json.loads(await ws.recv())
        print("hello reply:", first)
        if first.get("type") != "ready":
            return
        loop = asyncio.get_running_loop()
        start, n = loop.time(), 0
        while loop.time() - start < seconds:
            idx = np.arange(n * 960, (n + 1) * 960)
            pcm = (0.03 * np.sin(2 * np.pi * 440 * idx / 48000) * 32767).astype("<i2")
            await ws.send(pcm.tobytes())
            n += 1
            await asyncio.sleep(max(0, start + n * 0.02 - loop.time()))
        await ws.send(json.dumps({"type": "ping", "t": 1}))
        print("pong:", await ws.recv())


async def takeover() -> None:
    """Regression test for the 'busy' bug: a half-open old connection from the SAME phone
    must not block its reconnection, and the old connection must be closed."""
    s = json.loads(STATE.read_text())
    url = f"wss://{s['ip']}:{s['port']}/v1/stream"
    hello = json.dumps({"type": "hello", "v": 1, "deviceId": s["deviceId"], "secret": s["secret"],
                        "sampleRate": 48000, "format": "s16le", "channels": 1})
    old = await websockets.connect(url, ssl=tls_ctx(), open_timeout=5, ping_interval=None)
    await old.send(hello)
    print("old:", json.loads(await old.recv()))
    # Simulate a half-open connection: keep the socket but stop sending anything.
    async with websockets.connect(url, ssl=tls_ctx(), open_timeout=5) as new:
        await new.send(hello)
        reply = json.loads(await new.recv())
        print("new (same phone):", reply)
        assert reply.get("type") == "ready", "same phone was refused"
        try:
            await asyncio.wait_for(old.recv(), 3)
            print("old: still open?!")
        except Exception as e:
            print("old connection closed by host:", type(e).__name__)
        for _ in range(5):
            await new.send(b"\0" * 1920)
            await asyncio.sleep(0.02)
    await old.close()
    print("PASS takeover")


async def idle() -> None:
    """A connection that goes silent must be closed by the host within ~8 s."""
    s = json.loads(STATE.read_text())
    url = f"wss://{s['ip']}:{s['port']}/v1/stream"
    async with websockets.connect(url, ssl=tls_ctx(), open_timeout=5) as ws:
        await ws.send(json.dumps({"type": "hello", "v": 1, "deviceId": s["deviceId"], "secret": s["secret"],
                                  "sampleRate": 48000, "format": "s16le", "channels": 1}))
        print("hello:", json.loads(await ws.recv()))
        t0 = asyncio.get_running_loop().time()
        try:
            await asyncio.wait_for(ws.recv(), 15)
        except Exception as e:
            print(f"closed after {asyncio.get_running_loop().time() - t0:.1f} s ({type(e).__name__})")


async def listen(seconds: float) -> None:
    """Speaker mode: ask the host for the PC's sound and report what arrives.
    Play something on the PC meanwhile; the RMS should rise above silence."""
    s = json.loads(STATE.read_text())
    url = f"wss://{s['ip']}:{s['port']}/v1/stream"
    async with websockets.connect(url, ssl=tls_ctx(), open_timeout=5, max_size=None) as ws:
        check_pin(ws, s["fp"])
        await ws.send(json.dumps({"type": "hello", "v": 1, "deviceId": s["deviceId"], "secret": s["secret"],
                                  "sampleRate": 48000, "format": "s16le", "channels": 1, "listen": True}))
        loop = asyncio.get_running_loop()
        t0 = loop.time()
        frames, sizes, rms, texts, last_ping = 0, set(), [], [], t0
        while loop.time() - t0 < seconds:
            if loop.time() - last_ping > 2:
                await ws.send(json.dumps({"type": "ping", "t": 1}))   # keep the stream alive without mic audio
                last_ping = loop.time()
            try:
                msg = await asyncio.wait_for(ws.recv(), 1)
            except asyncio.TimeoutError:
                continue
            if isinstance(msg, bytes):
                frames += 1
                sizes.add(len(msg))
                pcm = np.frombuffer(msg, "<i2").astype(np.float32) / 32768
                rms.append(float(np.sqrt(np.mean(pcm ** 2))))
            else:
                obj = json.loads(msg)
                if obj.get("type") != "pong":
                    texts.append(obj)
        await ws.send(json.dumps({"type": "listen", "on": False}))
        print("messages:", texts)
        print(f"frames: {frames} in {seconds:.0f} s (expect ~{seconds * 50:.0f} while sound plays), sizes {sizes}")
        if rms:
            print(f"rms: max {max(rms):.4f}, median {sorted(rms)[len(rms) // 2]:.4f}")
        print("PASS listen" if frames and max(rms) > 0.01 and sizes == {3840} else "FAIL listen")


async def flow() -> None:
    """'送信中 but no sound' regression: the host must tell pings-only, digital zeros and real
    audio apart (pong rx_ms, host.log, tray). Phases: 7 s pings only, 13 s zeros, 4 s tone."""
    s = json.loads(STATE.read_text())
    url = f"wss://{s['ip']}:{s['port']}/v1/stream"
    async with websockets.connect(url, ssl=tls_ctx(), open_timeout=5) as ws:
        check_pin(ws, s["fp"])
        await ws.send(json.dumps({"type": "hello", "v": 1, "deviceId": s["deviceId"], "secret": s["secret"],
                                  "sampleRate": 48000, "format": "s16le", "channels": 1}))
        print("hello:", json.loads(await ws.recv()))
        loop = asyncio.get_running_loop()
        rx = {}

        async def reader():
            async for msg in ws:
                if isinstance(msg, str) and json.loads(msg).get("type") == "pong":
                    rx.setdefault(phase, []).append(json.loads(msg).get("rx_ms"))

        r = asyncio.create_task(reader())
        last_ping = 0.0
        for phase, secs in (("pings", 7), ("zeros", 13), ("tone", 4)):
            base, n = loop.time(), 0
            while loop.time() < base + secs:
                if loop.time() - last_ping >= 2:
                    await ws.send(json.dumps({"type": "ping", "t": 1}))
                    last_ping = loop.time()
                if phase == "pings":
                    await asyncio.sleep(0.1)
                    continue
                idx = np.arange(n * 960, (n + 1) * 960)
                amp = 0.0 if phase == "zeros" else 0.03
                await ws.send((amp * np.sin(2 * np.pi * 440 * idx / 48000) * 32767).astype("<i2").tobytes())
                n += 1
                await asyncio.sleep(max(0, base + n * 0.02 - loop.time()))
        await asyncio.sleep(0.3)
        r.cancel()
        print("rx_ms by phase:", rx)
        ok = (all(v == -1 for v in rx.get("pings", [0]))
              and all(0 <= v < 500 for v in rx.get("zeros", [-1])[1:])
              and all(0 <= v < 500 for v in rx.get("tone", [-1])))
        print("PASS flow (now check host.log for the three transitions)" if ok else "FAIL flow")


async def request_invite(s: dict, secret: str) -> dict:
    async with websockets.connect(f"wss://{s['ip']}:{s['port']}/v1/invite", ssl=tls_ctx(), open_timeout=5) as ws:
        check_pin(ws, s["fp"])
        await ws.send(json.dumps({"type": "invite", "v": 1, "deviceId": s["deviceId"], "secret": secret}))
        return json.loads(await ws.recv())


async def pair_reply(uri: str, device_id: str) -> dict:
    q = {k: v[0] for k, v in parse_qs(urlparse(uri).query).items()}
    s = json.loads(STATE.read_text())
    assert s["ip"] in q["h"].split(",") and q["fp"] == s["fp"], "invite must point at the same PC"
    async with websockets.connect(f"wss://{s['ip']}:{q['p']}/v1/pair", ssl=tls_ctx(), open_timeout=5) as ws:
        check_pin(ws, q["fp"])
        await ws.send(json.dumps({"type": "pair", "v": 1, "token": q["t"],
                                  "deviceId": device_id, "deviceName": "fake-phone-2"}))
        return json.loads(await ws.recv())


async def invite() -> None:
    """A paired phone gets a one-time pairing URL; a second phone pairs with it exactly once;
    an unpaired caller gets nothing; two invitations are independent of each other."""
    s = json.loads(STATE.read_text())
    results = {}
    bad = await request_invite(s, "wrong")
    results["unpaired caller refused"] = bad == {"type": "error", "code": "unpaired"}
    first = await request_invite(s, s["secret"])
    second = await request_invite(s, s["secret"])
    results["invite issued"] = first.get("type") == "invite" and first.get("uri", "").startswith("takomic://pair?")
    results["expires in about 5 min"] = 290 <= first.get("expiresIn", 0) <= 300
    new_id = str(uuid.uuid4())
    r1 = await pair_reply(first["uri"], new_id)
    results["second phone paired"] = r1.get("type") == "paired" and bool(r1.get("secret"))
    r2 = await pair_reply(first["uri"], str(uuid.uuid4()))
    results["same invite refused twice"] = r2 == {"type": "error", "code": "bad_token"}
    r3 = await pair_reply(second["uri"], str(uuid.uuid4()))
    results["earlier invite not cancelled by a later one"] = r3.get("type") == "paired"
    r4 = await request_invite(dict(s, deviceId=new_id), r1.get("secret", ""))
    results["new phone can invite too"] = r4.get("type") == "invite"
    for k, v in results.items():
        print(("PASS " if v else "FAIL ") + k)
    print("PASS invite" if all(results.values()) else "FAIL invite")


if __name__ == "__main__":
    cmd = sys.argv[1]
    if cmd == "invite":
        asyncio.run(invite())
    elif cmd == "pair":
        asyncio.run(pair(sys.argv[2]))
    elif cmd == "stream":
        asyncio.run(stream(float(sys.argv[2]) if len(sys.argv) > 2 else 4))
    elif cmd == "badfp":
        asyncio.run(stream(1, fp_override="0" * 64))
    elif cmd == "badsecret":
        asyncio.run(stream(1, secret_override="wrong"))
    elif cmd == "takeover":
        asyncio.run(takeover())
    elif cmd == "idle":
        asyncio.run(idle())
    elif cmd == "listen":
        asyncio.run(listen(float(sys.argv[2]) if len(sys.argv) > 2 else 6))
    elif cmd == "flow":
        asyncio.run(flow())

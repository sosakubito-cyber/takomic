"""Speaker-mode echo check: does the PC's own sound come back through the phone's mic?

Plays a 660 Hz tone on the PC's default output while recording 'CABLE Output' (what Windows
apps hear from the phone), and compares the 660 Hz level with a quiet stretch before it.
Needs the phone with the mic ON and "PC の音を聞く" ON.

  python tests/echo_check.py [tone_amplitude]

Note: if the PC also has audible speakers, the phone's mic may pick them up through the air;
that is ordinary acoustic pickup, not the speaker-mode loop.
"""

import sys
import threading
import time

import numpy as np
import sounddevice as sd

RATE = 48000
F = 660.0
amp = float(sys.argv[1]) if len(sys.argv) > 1 else 0.2


def find(name, kind):
    for i, d in enumerate(sd.query_devices()):
        if name in d["name"] and d[f"max_{kind}_channels"] > 0 and "WASAPI" in sd.query_hostapis(d["hostapi"])["name"]:
            return i
    raise SystemExit(f"{name} not found")


def band_db(x):
    """Level at 660 Hz (dBFS, sine-equivalent) and overall RMS (dBFS)."""
    w = np.hanning(len(x))
    spec = np.abs(np.fft.rfft(x * w)) / (w.sum() / 2)
    freqs = np.fft.rfftfreq(len(x), 1 / RATE)
    k = np.argmin(np.abs(freqs - F))
    tone = spec[max(0, k - 2):k + 3].max()
    rms = np.sqrt(np.mean(x ** 2))
    return 20 * np.log10(tone + 1e-9), 20 * np.log10(rms + 1e-9)


cable = find("CABLE Output", "input")
default_out = sd.default.device[1]
rec = []


def record(seconds):
    with sd.InputStream(device=cable, samplerate=RATE, channels=1, dtype="float32",
                        extra_settings=sd.WasapiSettings(auto_convert=True)) as s:
        x, _ = s.read(int(RATE * seconds))
        rec.append(x[:, 0])


print("quiet: recording 4 s with nothing playing on the PC…")
record(4)
quiet_tone, quiet_rms = band_db(rec[-1])

print(f"tone: playing 660 Hz at amplitude {amp} on the PC for 6 s while recording…")
t = np.arange(int(RATE * 6.5)) / RATE
tone = (amp * np.sin(2 * np.pi * F * t)).astype(np.float32)
th = threading.Thread(target=lambda: sd.play(tone, RATE, blocking=True))
th.start()
time.sleep(1.0)                    # let the phone's jitter buffer and AEC settle
record(4.5)
th.join()
on_tone, on_rms = band_db(rec[-1])

print(f"quiet : 660 Hz {quiet_tone:6.1f} dBFS   overall {quiet_rms:6.1f} dBFS")
print(f"tone  : 660 Hz {on_tone:6.1f} dBFS   overall {on_rms:6.1f} dBFS")
rise = on_tone - quiet_tone
print(f"660 Hz rose by {rise:.1f} dB; the tone sent to the phone was {20 * np.log10(amp / np.sqrt(2)):.1f} dBFS rms")
print("RESULT:", "no audible return (< 6 dB rise)" if rise < 6 else "the PC's sound comes back through the mic")


def peaks(x, n=6):
    w = np.hanning(len(x))
    spec = np.abs(np.fft.rfft(x * w)) / (w.sum() / 2)
    freqs = np.fft.rfftfreq(len(x), 1 / RATE)
    idx = np.argsort(spec)[::-1]
    out, seen = [], []
    for i in idx:
        if all(abs(freqs[i] - s) > 30 for s in seen):
            seen.append(freqs[i])
            out.append(f"{freqs[i]:.0f} Hz {20 * np.log10(spec[i] + 1e-9):.1f} dB")
        if len(out) == n:
            break
    return ", ".join(out)


print("strongest components, quiet:", peaks(rec[0]))
print("strongest components, tone :", peaks(rec[1]))
if "--save" in sys.argv:
    np.save("tests/.echo_quiet.npy", rec[0])
    np.save("tests/.echo_tone.npy", rec[1])

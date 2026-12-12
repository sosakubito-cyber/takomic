"""End-to-end check: record from 'CABLE Output' while fake_iphone.py streams a tone.

Run legacy/server.py first, then:  python tests/loopback_check.py [ws_url]
Passes if the recording's dominant frequency is ~440 Hz.
"""

import subprocess
import sys
from pathlib import Path

import numpy as np
import sounddevice as sd

RATE = 48000
url = sys.argv[1] if len(sys.argv) > 1 else "ws://127.0.0.1:18765/ws"

dev = next(i for i, d in enumerate(sd.query_devices())
           if "CABLE Output" in d["name"] and d["max_input_channels"] > 0
           and "WASAPI" in sd.query_hostapis(d["hostapi"])["name"])
print("recording from:", sd.query_devices(dev)["name"])

rec = sd.rec(int(RATE * 5), samplerate=RATE, channels=1, dtype="float32", device=dev,
             extra_settings=sd.WasapiSettings(auto_convert=True))
subprocess.run([sys.executable, str(Path(__file__).resolve().parents[1] / "legacy" / "fake_iphone.py"), url, "4"], check=True)
sd.wait()

x = rec[:, 0]
active = x[np.abs(x) > 1e-4]
spec = np.abs(np.fft.rfft(x * np.hanning(len(x))))
peak_hz = np.argmax(spec) * RATE / len(x)
print(f"peak amplitude={np.abs(x).max():.4f}  active={len(active) / RATE:.2f}s  dominant={peak_hz:.1f} Hz")
if abs(peak_hz - 440) >= 5 or len(active) <= RATE * 2:
    raise SystemExit("FAIL")
print("PASS")

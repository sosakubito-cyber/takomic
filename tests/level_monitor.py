"""Print the input level of 'CABLE Output' once per second (to see whether the
phone's audio is arriving). Usage: python tests/level_monitor.py [seconds]"""

import sys
import time

import numpy as np
import sounddevice as sd

RATE = 48000
secs = int(sys.argv[1]) if len(sys.argv) > 1 else 60
dev = next(i for i, d in enumerate(sd.query_devices())
           if "CABLE Output" in d["name"] and d["max_input_channels"] > 0
           and "WASAPI" in sd.query_hostapis(d["hostapi"])["name"])

with sd.InputStream(device=dev, samplerate=RATE, channels=1, dtype="float32",
                    extra_settings=sd.WasapiSettings(auto_convert=True)) as s:
    for _ in range(secs):
        x, _ = s.read(RATE)
        rms = float(np.sqrt(np.mean(np.square(x)))) + 1e-9
        peak = float(np.abs(x).max())
        bar = "#" * max(0, int((20 * np.log10(rms) + 70) / 2))
        print(f"{time.strftime('%H:%M:%S')}  rms {20 * np.log10(rms):6.1f} dBFS  peak {peak:.3f}  {bar}",
              flush=True)

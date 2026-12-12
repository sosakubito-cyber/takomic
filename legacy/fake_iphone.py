"""Simulate the iPhone page: stream a 440 Hz tone for N seconds, then report status.

Usage: python legacy/fake_iphone.py [ws_url] [seconds] [sample_rate]
"""

import asyncio
import json
import sys
import time
import urllib.request

import numpy as np
import websockets


def status(url: str) -> str:
    with urllib.request.urlopen(url) as response:
        return response.read().decode()


async def main(url: str, seconds: float, rate: int) -> None:
    chunk = 960 * rate // 48000
    t = 0
    async with websockets.connect(url) as ws:
        await ws.send(json.dumps({"type": "hello", "sampleRate": rate}))
        start = time.perf_counter()
        sent = 0
        while time.perf_counter() - start < seconds:
            n = np.arange(t, t + chunk)
            pcm = (0.03 * np.sin(2 * np.pi * 440 * n / rate) * 32767).astype("<i2")
            await ws.send(pcm.tobytes())
            t += chunk
            sent += 1
            # pace like a real mic (20 ms per chunk), with a little jitter
            target = start + sent * chunk / rate
            await asyncio.sleep(max(0, target - time.perf_counter() + np.random.uniform(-0.005, 0.005)))
        await ws.send(json.dumps({"type": "ping", "t": 1}))
        print("pong:", await ws.recv())
        status_url = url.replace("ws://", "http://").replace("wss://", "https://").rsplit("/ws", 1)[0] + "/status"
        print("status:", await asyncio.to_thread(status, status_url))


if __name__ == "__main__":
    url = sys.argv[1] if len(sys.argv) > 1 else "ws://127.0.0.1:18765/ws"
    secs = float(sys.argv[2]) if len(sys.argv) > 2 else 5
    rate = int(sys.argv[3]) if len(sys.argv) > 3 else 48000
    asyncio.run(main(url, secs, rate))

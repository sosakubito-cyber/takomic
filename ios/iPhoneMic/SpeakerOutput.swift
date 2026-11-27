import AVFoundation
import os

/// Speaker mode: plays the PC's sound (48 kHz stereo s16le, 20 ms frames from the host).
/// A small jitter buffer absorbs Wi-Fi hiccups: it waits for ~80 ms before playing and drops
/// the oldest audio if more than ~300 ms piles up, so the delay never grows.
final class SpeakerOutput {
    static let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!

    private static let capacity = 48000 * 2                 // 1 s of interleaved stereo samples
    private static let target = 48000 * 2 * 80 / 1000       // start playing at 80 ms
    private static let maxFill = 48000 * 2 * 300 / 1000     // never hold more than 300 ms

    private struct State {
        var ring = [Float](repeating: 0, count: SpeakerOutput.capacity)
        var read = 0
        var count = 0
        var priming = true
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    /// A new source node for an engine (a node can belong to one engine only).
    func makeNode() -> AVAudioSourceNode {
        AVAudioSourceNode(format: Self.format) { [weak self] _, _, frames, abl in
            self?.render(Int(frames), abl)
            return noErr
        }
    }

    /// Adds one frame of interleaved little-endian Int16 stereo samples.
    func push(_ data: Data) {
        let n = data.count / 4 * 2           // whole stereo pairs only
        guard n > 0 else { return }
        data.withUnsafeBytes { raw in
            let p = raw.bindMemory(to: Int16.self)
            state.withLockUnchecked { s in
                let cap = Self.capacity
                for i in 0..<n {
                    if s.count == cap {      // full: drop the oldest pair
                        s.read = (s.read + 2) % cap
                        s.count -= 2
                    }
                    s.ring[(s.read + s.count) % cap] = Float(Int16(littleEndian: p[i])) / 32768
                    s.count += 1
                }
                if s.count > Self.maxFill {
                    let drop = (s.count - Self.target) & ~1
                    s.read = (s.read + drop) % cap
                    s.count -= drop
                }
            }
        }
    }

    func reset() {
        state.withLock { s in
            s.read = 0
            s.count = 0
            s.priming = true
        }
    }

    var bufferedMs: Double { state.withLock { Double($0.count) / 96 } }

    private func render(_ frames: Int, _ abl: UnsafeMutablePointer<AudioBufferList>) {
        let bufs = UnsafeMutableAudioBufferListPointer(abl)
        guard bufs.count >= 2,
              let l = bufs[0].mData?.assumingMemoryBound(to: Float.self),
              let r = bufs[1].mData?.assumingMemoryBound(to: Float.self) else {
            for b in bufs { if let d = b.mData { memset(d, 0, Int(b.mDataByteSize)) } }
            return
        }
        state.withLockUnchecked { s in
            if s.priming {
                if s.count >= Self.target {
                    s.priming = false
                } else {
                    for i in 0..<frames { l[i] = 0; r[i] = 0 }
                    return
                }
            }
            let cap = Self.capacity
            for i in 0..<frames {
                if s.count >= 2 {
                    l[i] = s.ring[s.read]
                    r[i] = s.ring[(s.read + 1) % cap]
                    s.read = (s.read + 2) % cap
                    s.count -= 2
                } else {
                    l[i] = 0
                    r[i] = 0
                    s.priming = true         // ran dry: wait for a cushion again
                }
            }
        }
    }
}

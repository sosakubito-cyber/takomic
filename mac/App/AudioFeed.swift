import CoreAudio
import Foundation
import os

/// Plays the phone's audio (48 kHz s16le mono) into the hidden "Takomic Feed" device of the
/// TakomicAudio HAL plug-in, which loops it back out of "Takomic Microphone".
final class AudioFeed {
    static let feedUID = "TakomicFeed_UID"
    static let micUID = "TakomicMicrophone_UID"
    static let sampleRate = 48000.0

    private static let capacity = 48000 * 2         // 2 s ring
    private static let maxLatency = 48000 / 4       // like Windows: never more than 250 ms behind
    private static let trimTo = 48000 * 8 / 100     // after a trim, keep 80 ms
    private static let primeAt = 48000 * 4 / 100    // start (or restart after underrun) at 40 ms

    private var lock = os_unfair_lock()
    private var ring = [Float](repeating: 0, count: AudioFeed.capacity)
    private var readPos = 0
    private var count = 0
    private var primed = false

    // Diagnostics, logged every 5 s while the feed runs.
    private var statIn = 0, statOut = 0, statSilent = 0, statCalls = 0
    private var statPeakIn: Float = 0, statPeakOut: Float = 0
    private var statTimer: DispatchSourceTimer?

    private var device = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private var running = false
    private let control = DispatchQueue(label: "takomic.feed")

    /// The plug-in is installed and the feed device runs.
    var isReady: Bool { control.sync { running } }
    var isInstalled: Bool { Self.deviceID(uid: Self.micUID) != kAudioObjectUnknown }

    var bufferedMs: Double {
        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }
        return Double(count) * 1000 / Self.sampleRate
    }

    func clear() {
        os_unfair_lock_lock(&lock)
        readPos = 0
        count = 0
        primed = false
        os_unfair_lock_unlock(&lock)
    }

    /// Adds 16-bit little-endian mono PCM from the phone.
    func write(pcm16 data: Data) {
        let n = data.count / 2
        guard n > 0 else { return }
        data.withUnsafeBytes { raw in
            os_unfair_lock_lock(&lock)
            defer { os_unfair_lock_unlock(&lock) }
            for i in 0..<n {
                let lo = UInt16(raw[2 * i]), hi = UInt16(raw[2 * i + 1])
                let s = Int16(bitPattern: lo | hi << 8)
                if count == Self.capacity { // full: drop the oldest sample
                    readPos = (readPos + 1) % Self.capacity
                    count -= 1
                }
                let f = Float(s) / 32768
                ring[(readPos + count) % Self.capacity] = f
                count += 1
                statPeakIn = max(statPeakIn, abs(f))
            }
            statIn += n
            if count > Self.maxLatency { // fell behind (clock drift, a burst after a stall)
                let drop = count - Self.trimTo
                readPos = (readPos + drop) % Self.capacity
                count -= drop
            }
        }
    }

    /// Real-time render: fills `frames` samples per channel.
    private func render(_ list: UnsafeMutableAudioBufferListPointer, frames: Int) {
        os_unfair_lock_lock(&lock)
        if !primed && count >= Self.primeAt { primed = true }
        let take = primed ? min(frames, count) : 0
        for buf in list {
            guard let data = buf.mData else { continue }
            let ch = max(Int(buf.mNumberChannels), 1)
            let out = data.assumingMemoryBound(to: Float.self)
            let n = min(frames, Int(buf.mDataByteSize) / (4 * ch))
            for i in 0..<n {
                let v = i < take ? ring[(readPos + i) % Self.capacity] : 0
                for c in 0..<ch { out[i * ch + c] = v }
                statPeakOut = max(statPeakOut, abs(v))
            }
        }
        statOut += take
        statSilent += frames - take
        statCalls += 1
        readPos = (readPos + take) % Self.capacity
        count -= take
        if primed && take < frames { primed = false } // underrun: wait for 40 ms again
        os_unfair_lock_unlock(&lock)
    }

    func start() {
        control.async { self.startLocked() }
    }

    func stop() {
        control.async { self.stopLocked() }
    }

    private func startLocked() {
        if running { return }
        device = Self.deviceID(uid: Self.feedUID)
        guard device != kAudioObjectUnknown else {
            Log.warn("Takomic Feed device not found: is TakomicAudio.driver installed?")
            return
        }
        var proc: AudioDeviceIOProcID?
        var st = AudioDeviceCreateIOProcIDWithBlock(&proc, device, nil) { [weak self] _, _, _, outData, outTime in
            guard let self else { return }
            let list = UnsafeMutableAudioBufferListPointer(outData)
            let first = list.first
            let ch = max(Int(first?.mNumberChannels ?? 1), 1)
            let frames = Int(first?.mDataByteSize ?? 0) / (4 * ch)
            _ = outTime
            self.render(list, frames: frames)
        }
        guard st == noErr, let proc else {
            Log.error("feed: could not create the IO proc (\(st))")
            return
        }
        st = AudioDeviceStart(device, proc)
        guard st == noErr else {
            Log.error("feed: could not start (\(st))")
            AudioDeviceDestroyIOProcID(device, proc)
            return
        }
        procID = proc
        running = true
        Log.info("feed: playing into Takomic Microphone (\(Self.describe(device)))")
        let t = DispatchSource.makeTimerSource(queue: control)
        t.schedule(deadline: .now() + 5, repeating: 5)
        t.setEventHandler { [weak self] in self?.logStats() }
        t.resume()
        statTimer = t
    }

    private func stopLocked() {
        guard running, let proc = procID else { return }
        statTimer?.cancel()
        statTimer = nil
        AudioDeviceStop(device, proc)
        AudioDeviceDestroyIOProcID(device, proc)
        procID = nil
        running = false
        clear()
        Log.info("feed: stopped")
    }

    private func logStats() {
        os_unfair_lock_lock(&lock)
        let s = (statIn, statPeakIn, statOut, statPeakOut, statSilent, statCalls, count)
        statIn = 0; statOut = 0; statSilent = 0; statCalls = 0; statPeakIn = 0; statPeakOut = 0
        os_unfair_lock_unlock(&lock)
        Log.info(String(format: "feed: 5 s in %d samples (peak %.3f), out %d samples (peak %.3f), silence %d, %d IO calls, buffered %d",
                        s.0, s.1, s.2, s.3, s.4, s.5, s.6))
    }

    private static func describe(_ dev: AudioObjectID) -> String {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreamFormat,
                                              mScope: kAudioObjectPropertyScopeOutput,
                                              mElement: kAudioObjectPropertyElementMain)
        var f = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &f)
        var frames: UInt32 = 0
        var faddr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyBufferFrameSize,
                                               mScope: kAudioObjectPropertyScopeGlobal,
                                               mElement: kAudioObjectPropertyElementMain)
        size = 4
        AudioObjectGetPropertyData(dev, &faddr, 0, nil, &size, &frames)
        return "\(Int(f.mSampleRate)) Hz, \(f.mChannelsPerFrame) ch, \(f.mBitsPerChannel) bit, \(frames) frames per IO"
    }

    static func deviceID(uid: String) -> AudioObjectID {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslateUIDToDevice,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        var cfUID = uid as CFString
        var id = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let st = withUnsafeMutablePointer(to: &cfUID) { q in
            AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr,
                                       UInt32(MemoryLayout<CFString>.size), q, &size, &id)
        }
        return st == noErr ? id : AudioObjectID(kAudioObjectUnknown)
    }
}

import AVFoundation
import CoreAudio
import Foundation

/// "Hear the PC" (docs/protocol.md §4.1): captures what the Mac plays with a Core Audio process
/// tap (macOS 14.2+) and hands out 20 ms frames of 48 kHz s16le stereo (3840 bytes).
/// Takomic's own process is excluded. Frames that are exact digital silence are not sent,
/// like the Windows host, where WASAPI loopback delivers nothing while the PC is silent.
final class SystemAudioTap {
    private struct Subscriber {
        let queue: DispatchQueue
        let frame: (Data) -> Void
        let state: () -> Void
    }

    private let ctl = DispatchQueue(label: "takomic.tap")
    private let lock = NSLock()
    private var subscribers: [ObjectIdentifier: Subscriber] = [:]
    private var _problem: String?
    private var _deviceName: String?
    private var capture: AnyObject?
    private var watchingDefault = false

    /// nil while capturing works; otherwise a `listen_error` code.
    var problem: String? { lock.locked { _problem } }
    /// The output device whose sound is captured.
    var deviceName: String? { lock.locked { _deviceName } }
    var isActive: Bool { lock.locked { !subscribers.isEmpty } }

    /// Starts capturing for this subscriber. Never blocks the caller: creating the first tap can
    /// wait for the system's permission prompt. `state` is called (on `queue`) once capturing
    /// started or failed, and again whenever the captured device changes.
    func subscribe(_ key: ObjectIdentifier, queue: DispatchQueue, frame: @escaping (Data) -> Void,
                   state: @escaping () -> Void) {
        lock.locked { subscribers[key] = Subscriber(queue: queue, frame: frame, state: state) }
        ctl.async {
            guard self.lock.locked({ self.subscribers[key] != nil }) else { return }
            if self.capture == nil { self.startLocked() }
            queue.async { state() }
        }
    }

    func unsubscribe(_ key: ObjectIdentifier) {
        let last = lock.locked { () -> Bool in
            subscribers.removeValue(forKey: key) != nil && subscribers.isEmpty
        }
        if last {
            ctl.async {
                if self.lock.locked({ self.subscribers.isEmpty }) { self.stopLocked() }
            }
        }
    }

    private func startLocked() {
        guard #available(macOS 14.2, *) else {
            Log.warn("speaker: process taps need macOS 14.2 or later")
            lock.locked { _problem = "capture_failed" }
            return
        }
        watchDefaultOutput()
        do {
            let c = try TapCapture { [weak self] frame in self?.deliver(frame) }
            capture = c
            lock.locked {
                _problem = nil
                _deviceName = c.deviceName
            }
            Log.info("speaker: capturing \(c.deviceName) (\(c.formatDescription))")
        } catch {
            Log.error("speaker: capture failed: \(error)")
            lock.locked { _problem = "capture_failed" }
        }
    }

    private func stopLocked() {
        guard capture != nil else { return }
        if #available(macOS 14.2, *), let c = capture as? TapCapture { c.stop() }
        capture = nil
        Log.info("speaker: capture stopped")
    }

    private func deliver(_ frame: Data) {
        let subs = lock.locked { Array(subscribers.values) }
        for s in subs { s.queue.async { s.frame(frame) } }
    }

    /// When the default output changes, capture again and tell the listeners (like Windows).
    private func watchDefaultOutput() {
        guard !watchingDefault else { return }
        watchingDefault = true
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, ctl) { [weak self] _, _ in
            guard let self else { return }
            guard self.isActive else { return }
            Log.info("speaker: default output changed; capturing again")
            self.stopLocked()
            self.startLocked()
            let subs = self.lock.locked { Array(self.subscribers.values) }
            for s in subs { s.queue.async { s.state() } }
        }
    }
}

enum CoreAudioHelp {
    static func get<T>(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector,
                       scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal, _ value: inout T) -> OSStatus {
        var addr = AudioObjectPropertyAddress(mSelector: sel, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(MemoryLayout<T>.size)
        return withUnsafeMutableBytes(of: &value) { AudioObjectGetPropertyData(obj, &addr, 0, nil, &size, $0.baseAddress!) }
    }

    static func string(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector) -> String? {
        var addr = AudioObjectPropertyAddress(mSelector: sel, mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        var s: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(obj, &addr, 0, nil, &size, &s) == noErr, let s else { return nil }
        return s.takeRetainedValue() as String
    }

    static func defaultOutput() -> AudioObjectID {
        var id = AudioObjectID(kAudioObjectUnknown)
        _ = get(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice, &id)
        return id
    }
}

struct TapError: Error, CustomStringConvertible {
    let description: String
}

@available(macOS 14.2, *)
private final class TapCapture {
    let deviceName: String
    let formatDescription: String
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private let io = DispatchQueue(label: "takomic.tap.io", qos: .userInteractive)
    private let inFormat: AVAudioFormat
    private let outFormat = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 48000, channels: 2,
                                          interleaved: true)!
    private let converter: AVAudioConverter
    private var pending = Data()
    private let emit: (Data) -> Void

    static let frameBytes = 3840 // 20 ms of 48 kHz s16 stereo

    init(emit: @escaping (Data) -> Void) throws {
        self.emit = emit
        let output = CoreAudioHelp.defaultOutput()
        guard output != kAudioObjectUnknown, let outputUID = CoreAudioHelp.string(output, kAudioDevicePropertyDeviceUID)
        else { throw TapError(description: "no default output device") }
        deviceName = CoreAudioHelp.string(output, kAudioObjectPropertyName) ?? "Mac"

        // Everything the Mac plays, except Takomic itself.
        var exclude: [AudioObjectID] = []
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        var pid = getpid()
        var me = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        if AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr,
                                      UInt32(MemoryLayout<pid_t>.size), &pid, &size, &me) == noErr,
           me != kAudioObjectUnknown {
            exclude.append(me)
        }
        let desc = CATapDescription(stereoGlobalTapButExcludeProcesses: exclude)
        desc.uuid = UUID()
        desc.name = "Takomic"
        desc.isPrivate = true
        desc.muteBehavior = .unmuted
        var st = AudioHardwareCreateProcessTap(desc, &tapID)
        guard st == noErr else { throw TapError(description: "AudioHardwareCreateProcessTap \(st)") }

        var asbd = AudioStreamBasicDescription()
        st = CoreAudioHelp.get(tapID, kAudioTapPropertyFormat, &asbd)
        guard st == noErr, let f = AVAudioFormat(streamDescription: &asbd) else {
            AudioHardwareDestroyProcessTap(tapID)
            throw TapError(description: "tap format \(st)")
        }
        inFormat = f
        formatDescription = "\(Int(asbd.mSampleRate)) Hz, \(asbd.mChannelsPerFrame) ch"
        guard let conv = AVAudioConverter(from: inFormat, to: outFormat) else {
            AudioHardwareDestroyProcessTap(tapID)
            throw TapError(description: "no converter for \(inFormat)")
        }
        converter = conv

        let agg: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Takomic Hear the PC",
            kAudioAggregateDeviceUIDKey: "jp.shibehasu.takomic.tap.\(UUID().uuidString)",
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapDriftCompensationKey: true,
                                               kAudioSubTapUIDKey: desc.uuid.uuidString]],
        ]
        st = AudioHardwareCreateAggregateDevice(agg as CFDictionary, &aggregateID)
        guard st == noErr else {
            AudioHardwareDestroyProcessTap(tapID)
            throw TapError(description: "AudioHardwareCreateAggregateDevice \(st)")
        }
        var proc: AudioDeviceIOProcID?
        st = AudioDeviceCreateIOProcIDWithBlock(&proc, aggregateID, io) { [weak self] _, inData, _, _, _ in
            self?.process(UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inData)))
        }
        guard st == noErr, let proc else {
            cleanup()
            throw TapError(description: "AudioDeviceCreateIOProcIDWithBlock \(st)")
        }
        procID = proc
        st = AudioDeviceStart(aggregateID, proc)
        guard st == noErr else {
            cleanup()
            throw TapError(description: "AudioDeviceStart \(st)")
        }
    }

    func stop() {
        if let procID { AudioDeviceStop(aggregateID, procID) }
        io.sync {}
        cleanup()
    }

    private func cleanup() {
        if let procID { AudioDeviceDestroyIOProcID(aggregateID, procID) }
        procID = nil
        if aggregateID != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(aggregateID) }
        aggregateID = AudioObjectID(kAudioObjectUnknown)
        if tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID) }
        tapID = AudioObjectID(kAudioObjectUnknown)
    }

    /// Runs on `io`: the tap's buffers are the last ones in the list (after any inputs of the
    /// output device itself).
    private func process(_ list: UnsafeMutableAudioBufferListPointer) {
        let need = inFormat.isInterleaved ? 1 : Int(inFormat.channelCount)
        guard list.count >= need else { return }
        let bytesPerFrame = Int(inFormat.streamDescription.pointee.mBytesPerFrame)
        guard bytesPerFrame > 0 else { return }
        let tapBuffers = Array(list.suffix(need))
        let frames = Int(tapBuffers[0].mDataByteSize) / bytesPerFrame
        guard frames > 0, let inBuf = AVAudioPCMBuffer(pcmFormat: inFormat, frameCapacity: AVAudioFrameCount(frames))
        else { return }
        inBuf.frameLength = AVAudioFrameCount(frames)
        let dst = UnsafeMutableAudioBufferListPointer(inBuf.mutableAudioBufferList)
        for (i, src) in tapBuffers.enumerated() where i < dst.count {
            guard let s = src.mData, let d = dst[i].mData else { continue }
            memcpy(d, s, Int(min(src.mDataByteSize, dst[i].mDataByteSize)))
        }
        let ratio = outFormat.sampleRate / inFormat.sampleRate
        let capacity = AVAudioFrameCount(Double(frames) * ratio + 64)
        guard let outBuf = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: capacity) else { return }
        var given = false
        var error: NSError?
        converter.convert(to: outBuf, error: &error) { _, status in
            if given {
                status.pointee = .noDataNow
                return nil
            }
            given = true
            status.pointee = .haveData
            return inBuf
        }
        guard error == nil, outBuf.frameLength > 0, let p = outBuf.int16ChannelData?[0] else { return }
        pending.append(Data(bytes: p, count: Int(outBuf.frameLength) * 4))
        while pending.count >= Self.frameBytes {
            let frame = pending.prefix(Self.frameBytes)
            pending.removeFirst(Self.frameBytes)
            if frame.contains(where: { $0 != 0 }) { emit(Data(frame)) }
        }
    }
}

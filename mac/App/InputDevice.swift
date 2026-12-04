import CoreAudio
import Foundation

/// The Mac's default input (System Settings > Sound > Input) and whether any app records from
/// Takomic Microphone. Reading these needs no microphone permission.
enum InputDevice {
    static var micID: AudioObjectID { AudioFeed.deviceID(uid: AudioFeed.micUID) }

    /// True while at least one app runs audio input on Takomic Microphone.
    static var micInUse: Bool {
        let id = micID
        guard id != kAudioObjectUnknown else { return false }
        var running: UInt32 = 0
        return CoreAudioHelp.get(id, kAudioDevicePropertyDeviceIsRunningSomewhere, &running) == noErr && running != 0
    }

    static var defaultInput: AudioObjectID {
        var id = AudioObjectID(kAudioObjectUnknown)
        _ = CoreAudioHelp.get(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultInputDevice, &id)
        return id
    }

    static var defaultIsTakomic: Bool {
        let mic = micID
        return mic != kAudioObjectUnknown && defaultInput == mic
    }

    static func name(_ id: AudioObjectID) -> String? { CoreAudioHelp.string(id, kAudioObjectPropertyName) }
    static func uid(_ id: AudioObjectID) -> String? { CoreAudioHelp.string(id, kAudioDevicePropertyDeviceUID) }

    /// Makes `id` the Mac's default input. Returns false when macOS refuses.
    @discardableResult
    static func setDefaultInput(_ id: AudioObjectID) -> Bool {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        var value = id
        return AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil,
                                          UInt32(MemoryLayout<AudioObjectID>.size), &value) == noErr
    }
}

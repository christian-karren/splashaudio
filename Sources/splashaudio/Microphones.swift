import CoreAudio
import Foundation

struct Microphone: Equatable {
    let uid: String
    let name: String
}

enum Microphones {
    /// The chosen microphone; nil follows the system default.
    static func selected(in defaults: UserDefaults = .standard) -> Microphone? {
        guard let uid = defaults.string(forKey: "MicrophoneUID") else { return nil }
        return Microphone(uid: uid, name: defaults.string(forKey: "MicrophoneName") ?? "Chosen microphone")
    }

    static func select(_ microphone: Microphone?, in defaults: UserDefaults = .standard) {
        defaults.set(microphone?.uid, forKey: "MicrophoneUID")
        defaults.set(microphone?.name, forKey: "MicrophoneName")
    }

    static var hasDefaultInput: Bool {
        var address = address(kAudioHardwarePropertyDefaultInputDevice)
        var device = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        return AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr
            && device != kAudioObjectUnknown
    }

    static func available() -> [Microphone] {
        var address = address(kAudioHardwarePropertyDevices)
        let system = AudioObjectID(kAudioObjectSystemObject)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return [] }
        var devices = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &devices) == noErr else { return [] }
        return devices.compactMap { device in
            var streams = self.address(kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeInput)
            var streamsSize: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(device, &streams, 0, nil, &streamsSize) == noErr, streamsSize > 0,
                  let uid = string(kAudioDevicePropertyDeviceUID, of: device),
                  // AVAudioEngine creates these for itself.
                  !uid.hasPrefix("CADefaultDeviceAggregate"),
                  let name = string(kAudioObjectPropertyName, of: device) else { return nil }
            return Microphone(uid: uid, name: name)
        }
    }

    static func deviceID(forUID uid: String) -> AudioDeviceID? {
        var address = address(kAudioHardwarePropertyTranslateUIDToDevice)
        var uid = uid as CFString
        var device = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = withUnsafeMutablePointer(to: &uid) {
            AudioObjectGetPropertyData(
                AudioObjectID(kAudioObjectSystemObject), &address,
                UInt32(MemoryLayout<CFString>.size), $0, &size, &device
            )
        }
        return status == noErr && device != kAudioObjectUnknown ? device : nil
    }

    private static func address(
        _ selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static func string(_ selector: AudioObjectPropertySelector, of device: AudioDeviceID) -> String? {
        var address = address(selector)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }
}

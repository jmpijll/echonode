import CoreAudio
import Foundation

/// One system audio input device, as seen by Core Audio.
///
/// `uid` (not `id`) is what gets persisted (`SettingsStore.preferredInputDeviceUID`)
/// — a device's `AudioDeviceID` is only stable for the current hardware
/// session and can change across reconnects/reboots, while its UID is a
/// stable hardware identifier.
nonisolated struct AudioInputDevice: Identifiable, Equatable {
    let id: AudioDeviceID
    let uid: String
    let name: String
    let isBuiltIn: Bool
    /// A software device (Krisp, NVIDIA Broadcast, BlackHole, an aggregate):
    /// never picked for the user, only used when they rank it themselves.
    let isVirtual: Bool
}

/// Enumerates system audio input devices via Core Audio (`AudioObjectGetPropertyData`).
///
/// Deliberately not `AVCaptureDevice.DiscoverySession` — that API doesn't
/// expose the `AudioDeviceID` `kAudioOutputUnitProperty_CurrentDevice` needs
/// to actually redirect `AVAudioEngine`'s input, so this goes straight to
/// the same Core Audio layer `AudioCaptureService` needs to talk to anyway.
nonisolated enum AudioInputDeviceDirectory {
    private static let virtualTransports: Set<UInt32> = [
        kAudioDeviceTransportTypeVirtual, kAudioDeviceTransportTypeAggregate, kAudioDeviceTransportTypeAutoAggregate
    ]

    /// All devices Core Audio reports with at least one input stream.
    static func availableInputDevices() -> [AudioInputDevice] {
        allDeviceIDs().compactMap { deviceID in
            guard hasInputStreams(deviceID), let name = stringProperty(deviceID, selector: kAudioObjectPropertyName),
                  let uid = stringProperty(deviceID, selector: kAudioDevicePropertyDeviceUID)
            else { return nil }
            let transport = transportType(deviceID)
            return AudioInputDevice(
                id: deviceID, uid: uid, name: name,
                isBuiltIn: transport == kAudioDeviceTransportTypeBuiltIn,
                isVirtual: transport.map(virtualTransports.contains) ?? false
            )
        }
    }

    /// Resolves a persisted UID back to a live device, if it's still connected.
    static func device(forUID uid: String) -> AudioInputDevice? {
        availableInputDevices().first { $0.uid == uid }
    }

    /// The Mac's own built-in microphone, if present (external-display-only
    /// or Mac-mini-with-no-mic configurations may have none).
    static func builtInDevice() -> AudioInputDevice? {
        availableInputDevices().first { $0.isBuiltIn }
    }

    /// The device the system would record from when nothing overrides it.
    static func systemDefaultDevice() -> AudioInputDevice? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var deviceID = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &deviceID) == noErr,
              deviceID != kAudioObjectUnknown
        else { return nil }
        return availableInputDevices().first { $0.id == deviceID }
    }

    private static func allDeviceIDs() -> [AudioDeviceID] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let systemObject = AudioObjectID(kAudioObjectSystemObject)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(systemObject, &address, 0, nil, &size) == noErr, size > 0 else {
            return []
        }
        let count = Int(size) / MemoryLayout<AudioDeviceID>.size
        var deviceIDs = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(systemObject, &address, 0, nil, &size, &deviceIDs) == noErr else {
            return []
        }
        return deviceIDs
    }

    private static func hasInputStreams(_ deviceID: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams,
            mScope: kAudioDevicePropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(deviceID, &address, 0, nil, &size) == noErr else { return false }
        return size > 0
    }

    private static func transportType(_ deviceID: AudioDeviceID) -> UInt32? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var transportType: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &transportType) == noErr else {
            return nil
        }
        return transportType
    }

    /// Core Audio hands CFString-typed properties back via the "Get Rule"
    /// (`Unmanaged<CFString>`, +1 owned reference) — `takeRetainedValue()`
    /// is load-bearing here, not decorative: using `takeUnretainedValue()`
    /// (or skipping `Unmanaged` altogether) leaks or double-frees depending
    /// on what the caller does next.
    private static func stringProperty(_ deviceID: AudioDeviceID, selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = withUnsafeMutablePointer(to: &value) { pointer in
            AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, pointer)
        }
        guard status == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }
}

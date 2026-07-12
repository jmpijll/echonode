import CoreAudio
import Foundation

/// Mutes the default system output device while dictating (M8), so
/// background music/video doesn't bleed into the microphone recording.
///
/// Unlike sound feedback, this reaches into system-wide audio state outside
/// the app's own boundary, so `SettingsStore.muteSystemAudioWhileDictating`
/// defaults to off. Uses Core Audio directly — `kAudioDevicePropertyMute` on
/// the default output device — rather than shelling out to
/// `osascript "set volume"`, which would need its own Apple Events grant for
/// something this small. Every Core Audio call fails open (logged, never
/// thrown): a device that doesn't support muting, or a read/write error,
/// just means dictation proceeds without muting anything.
@MainActor final class SystemAudioMuter {
    private let settings: SettingsStore
    /// Set only while this instance is the one holding the mute, so
    /// `unmute()` always targets the exact device `mute()` muted — even if
    /// the system default output device changes mid-recording.
    private var mutedDeviceID: AudioDeviceID?

    init(settings: SettingsStore) {
        self.settings = settings
    }

    func mute() {
        guard settings.muteSystemAudioWhileDictating, mutedDeviceID == nil, let deviceID = Self.defaultOutputDevice() else {
            return
        }
        guard Self.isMutable(deviceID), Self.isMuted(deviceID) == false else { return }
        guard Self.setMuted(true, for: deviceID) else { return }
        mutedDeviceID = deviceID
    }

    func unmute() {
        guard let deviceID = mutedDeviceID else { return }
        mutedDeviceID = nil
        Self.setMuted(false, for: deviceID)
    }

    private static func defaultOutputDevice() -> AudioDeviceID? {
        var deviceID = AudioDeviceID()
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &deviceID)
        guard status == noErr else {
            Log.audio.warning("Could not read the default output device (status \(status))")
            return nil
        }
        return deviceID
    }

    private static func muteAddress() -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
    }

    private static func isMutable(_ deviceID: AudioDeviceID) -> Bool {
        var address = muteAddress()
        guard AudioObjectHasProperty(deviceID, &address) else { return false }
        var settable: DarwinBoolean = false
        let status = AudioObjectIsPropertySettable(deviceID, &address, &settable)
        return status == noErr && settable.boolValue
    }

    private static func isMuted(_ deviceID: AudioDeviceID) -> Bool? {
        var address = muteAddress()
        var muted: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &muted)
        guard status == noErr else { return nil }
        return muted != 0
    }

    @discardableResult
    private static func setMuted(_ muted: Bool, for deviceID: AudioDeviceID) -> Bool {
        var address = muteAddress()
        var value: UInt32 = muted ? 1 : 0
        let size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectSetPropertyData(deviceID, &address, 0, nil, size, &value)
        if status != noErr {
            Log.audio.warning("Could not \(muted ? "mute" : "unmute") the output device (status \(status))")
        }
        return status == noErr
    }
}

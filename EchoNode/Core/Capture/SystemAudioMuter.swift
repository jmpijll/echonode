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
    /// Set only while this instance believes it still owes a device an
    /// unmute — cleared only once that's *confirmed* (M28), not merely
    /// attempted. So `unmute()` always targets the exact device `mute()`
    /// muted, even if the system default output device changes mid-recording,
    /// and a failed unmute is never silently forgotten.
    private var mutedDeviceID: AudioDeviceID?
    /// The device's volume level captured just before muting it, if the
    /// device exposes one — see `attemptUnmute`'s doc comment for why.
    private var preMuteVolume: Float32?

    init(settings: SettingsStore) {
        self.settings = settings
    }

    func mute() {
        guard settings.muteSystemAudioWhileDictating else { return }
        // A previous unmute() may have failed to actually clear the
        // device's mute state (M28 research: real bug reports against
        // this exact feature class in a competitor — a mute-tracking flag
        // reset even when the underlying unmute call failed, permanently
        // losing track of a device stuck muted). Retry it now, before this
        // dictation adds a second mute on top of state that isn't
        // confirmed clean, rather than only ever trying once.
        if let staleDeviceID = mutedDeviceID {
            attemptUnmute(staleDeviceID)
        }
        guard mutedDeviceID == nil, let deviceID = Self.defaultOutputDevice() else { return }
        guard Self.isMutable(deviceID), Self.isMuted(deviceID) == false else { return }
        preMuteVolume = Self.volume(for: deviceID)
        guard Self.setMuted(true, for: deviceID) else { return }
        mutedDeviceID = deviceID
    }

    func unmute() {
        guard let deviceID = mutedDeviceID else { return }
        attemptUnmute(deviceID)
    }

    /// Only clears `mutedDeviceID` once the device is *confirmed* unmuted —
    /// reading the property back, not just trusting `setMuted`'s return
    /// value — so a failure here leaves state that `mute()`'s own retry
    /// (above) will attempt again next time, instead of losing track of it
    /// forever (the exact cascading failure class this milestone's research
    /// found reported against a competitor's identical feature).
    ///
    /// Also restores the captured pre-mute volume level directly if it's
    /// come back lower than it was — a second, independent lever alongside
    /// the discrete mute flag. Some device drivers (a real, reported root
    /// cause for this failure class, though not reproducible on this
    /// machine's own well-behaved built-in output — see
    /// `docs/RESEARCH.md`'s M28 entry) implement "mute" by zeroing the
    /// volume level rather than toggling a true mute state, so a driver
    /// like that could report `setMuted(false)` as successful while the
    /// device stays silent.
    private func attemptUnmute(_ deviceID: AudioDeviceID) {
        let setMutedSucceeded = Self.setMuted(false, for: deviceID)
        if let preMuteVolume, let currentVolume = Self.volume(for: deviceID), currentVolume < preMuteVolume {
            Self.setVolume(preMuteVolume, for: deviceID)
        }
        guard setMutedSucceeded, Self.isMuted(deviceID) != true else {
            Log.audio.warning("Could not confirm the output device unmuted — will retry before the next dictation")
            return
        }
        mutedDeviceID = nil
        preMuteVolume = nil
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

    private static func volumeAddress() -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyVolumeScalar,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
    }

    /// `nil` when the device doesn't expose a master volume scalar at all
    /// (some devices only have per-channel volume, or none) — the M28
    /// volume-restore path simply no-ops in that case, same "fail open"
    /// philosophy as every other Core Audio call in this file.
    private static func volume(for deviceID: AudioDeviceID) -> Float32? {
        var address = volumeAddress()
        guard AudioObjectHasProperty(deviceID, &address) else { return nil }
        var value: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &value)
        return status == noErr ? value : nil
    }

    @discardableResult
    private static func setVolume(_ volume: Float32, for deviceID: AudioDeviceID) -> Bool {
        var address = volumeAddress()
        var value = volume
        let size = UInt32(MemoryLayout<Float32>.size)
        let status = AudioObjectSetPropertyData(deviceID, &address, 0, nil, size, &value)
        if status != noErr {
            Log.audio.warning("Could not restore the output device's volume level (status \(status))")
        }
        return status == noErr
    }
}

import CoreAudio
import Foundation
import Observation

/// The live list of input devices, refreshed when Core Audio reports a device
/// arriving or leaving.
///
/// Two things watch it: the Microphone section of Settings (so a plugged-in
/// device appears without reopening the pane) and `AudioCaptureService` (so a
/// recording can move off a microphone that disappears). The Core Audio
/// listener only exists between `beginObserving()` and the matching
/// `endObserving()`, so an idle app holds none. A closed lid needs no handling
/// of its own: if it takes the built-in microphone off Core Audio's list, that
/// is the same event as unplugging a USB one.
@MainActor @Observable final class AudioInputDeviceMonitor {
    private(set) var devices: [AudioInputDevice]

    /// Called after `devices` changed. Not observed state, so it never
    /// invalidates a view.
    @ObservationIgnored var onChange: (() -> Void)?

    @ObservationIgnored private let listing: () -> [AudioInputDevice]
    @ObservationIgnored private var observers = 0
    @ObservationIgnored private var listener: AudioObjectPropertyListenerBlock?

    init(listing: @escaping () -> [AudioInputDevice] = { AudioInputDeviceDirectory.availableInputDevices() }) {
        self.listing = listing
        devices = listing()
    }

    /// Re-reads the list and, if it differs, publishes it and calls `onChange`.
    func refresh() {
        let current = listing()
        guard current != devices else { return }
        devices = current
        onChange?()
    }

    func beginObserving() {
        observers += 1
        guard observers == 1 else { return }
        refresh()
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor in self?.refresh() }
        }
        listener = block
        var address = Self.devicesAddress
        let status = AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, block)
        if status != noErr {
            Log.audio.error("Could not watch the input device list: OSStatus \(status, privacy: .public)")
        }
    }

    func endObserving() {
        guard observers > 0 else { return }
        observers -= 1
        guard observers == 0, let listener else { return }
        var address = Self.devicesAddress
        AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, listener)
        self.listener = nil
    }

    private static let devicesAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDevices,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )
}

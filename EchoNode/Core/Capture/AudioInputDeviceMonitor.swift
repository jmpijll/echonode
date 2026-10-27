import CoreAudio
import Foundation
import Observation

/// The live list of input devices and the system's default input, refreshed when
/// Core Audio reports a device arriving or leaving or the default changing.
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
    /// The device macOS has selected as the default input, if any.
    private(set) var systemDefault: AudioInputDevice?

    /// Called after `devices` changed. Not observed state, so it never
    /// invalidates a view.
    @ObservationIgnored var onChange: (() -> Void)?

    @ObservationIgnored private let listing: () -> [AudioInputDevice]
    @ObservationIgnored private let defaultListing: () -> AudioInputDevice?
    @ObservationIgnored private var observers = 0
    @ObservationIgnored private var listener: AudioObjectPropertyListenerBlock?

    init(
        listing: @escaping () -> [AudioInputDevice] = { AudioInputDeviceDirectory.availableInputDevices() },
        defaultListing: @escaping () -> AudioInputDevice? = { AudioInputDeviceDirectory.systemDefaultDevice() }
    ) {
        self.listing = listing
        self.defaultListing = defaultListing
        devices = listing()
        systemDefault = defaultListing()
    }

    /// Re-reads both and, if either differs, publishes them and calls `onChange`.
    func refresh() {
        let current = listing()
        let currentDefault = defaultListing()
        guard current != devices || currentDefault != systemDefault else { return }
        devices = current
        systemDefault = currentDefault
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
        for var address in Self.watchedAddresses {
            let status = AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, block)
            if status != noErr {
                Log.audio.error("Could not watch the input devices: OSStatus \(status, privacy: .public)")
            }
        }
    }

    func endObserving() {
        guard observers > 0 else { return }
        observers -= 1
        guard observers == 0, let listener else { return }
        for var address in Self.watchedAddresses {
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, listener)
        }
        self.listener = nil
    }

    /// Devices arriving or leaving, and the default input changing.
    private static let watchedAddresses = [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultInputDevice].map {
        AudioObjectPropertyAddress(
            mSelector: $0,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
    }
}

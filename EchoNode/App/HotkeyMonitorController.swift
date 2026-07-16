import Observation

/// Keeps the Fn and mouse-button (M15) event taps in sync with the
/// Accessibility grant and their settings toggles.
///
/// Split out of `DictationCoordinator` purely to keep that file under
/// SwiftLint's length limit as M15 grew it — the same reason v1.2 split out
/// `StreamingDictationController` — not because this has any real coupling
/// to the rest of dictation's lifecycle beyond needing to know when
/// Accessibility is granted.
@MainActor final class HotkeyMonitorController {
    private let hotkeys: HotkeyService
    private let permissions: PermissionsService
    private let settings: SettingsStore

    init(hotkeys: HotkeyService, permissions: PermissionsService, settings: SettingsStore) {
        self.hotkeys = hotkeys
        self.permissions = permissions
        self.settings = settings
    }

    /// Call once at app start: installs both taps and re-arms the
    /// observation that keeps them in sync afterwards.
    func activate() {
        hotkeys.activate(accessibilityGranted: permissions.accessibility.isGranted)
        observeInputs()
    }

    /// Re-arms observation of everything that determines whether the Fn and
    /// mouse-button taps should run; fires whenever onboarding grants
    /// Accessibility or the user flips either setting (or, for the mouse
    /// button, changes which button number).
    private func observeInputs() {
        withObservationTracking {
            _ = permissions.accessibility
            _ = settings.fnKeyEnabled
            _ = settings.mouseButtonEnabled
            _ = settings.mouseButtonNumber
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                hotkeys.refreshFnMonitor(accessibilityGranted: permissions.accessibility.isGranted)
                hotkeys.refreshMouseButtonMonitor(accessibilityGranted: permissions.accessibility.isGranted)
                observeInputs()
            }
        }
    }
}

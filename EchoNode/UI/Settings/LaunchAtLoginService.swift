import Observation
import ServiceManagement

/// Registers/unregisters the app as a login item via SMAppService.
///
/// The system is the source of truth (the user can also toggle it in
/// System Settings → General → Login Items), so state is read from
/// `SMAppService.mainApp.status`, not persisted separately.
@MainActor @Observable final class LaunchAtLoginService {
    private(set) var isEnabled: Bool

    init() {
        isEnabled = SMAppService.mainApp.status == .enabled
    }

    func refresh() {
        isEnabled = SMAppService.mainApp.status == .enabled
    }

    func setEnabled(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            Log.app.error("Launch-at-login change failed: \(error.localizedDescription, privacy: .public)")
        }
        refresh()
    }
}

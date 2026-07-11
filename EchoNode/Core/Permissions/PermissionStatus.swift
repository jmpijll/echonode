import AVFoundation

/// App-level view of a TCC permission, decoupled from framework-specific enums
/// so UI and tests don't depend on AVFoundation/ApplicationServices types.
nonisolated enum PermissionStatus: Sendable, Equatable {
    /// The user has not been asked yet.
    case notDetermined
    case granted
    case denied

    var isGranted: Bool {
        self == .granted
    }
}

nonisolated extension PermissionStatus {
    /// Maps AVFoundation's microphone authorization status.
    init(microphone status: AVAuthorizationStatus) {
        switch status {
        case .authorized: self = .granted
        case .notDetermined: self = .notDetermined
        case .denied, .restricted: self = .denied
        @unknown default: self = .denied
        }
    }

    /// Maps the Accessibility trust check. AX has no "not yet asked" state —
    /// `AXIsProcessTrusted` only reports trusted or not — so untrusted maps
    /// to `.denied` (the UI treats it as "not granted yet").
    init(accessibilityTrusted trusted: Bool) {
        self = trusted ? .granted : .denied
    }
}

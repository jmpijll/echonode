import AppKit
import Observation

/// Speaks what the pill shows to VoiceOver.
///
/// The pill is a non-activating panel, so VoiceOver focus never lands on it and
/// nothing it draws would be read out. This watches the same content the pill
/// draws (`HUDPillContent`) and posts an announcement each time it changes to
/// something with words; the same content arriving again is not repeated.
@MainActor final class HUDAnnouncer {
    private let content: () -> HUDPillContent?
    private let post: @MainActor (String) -> Void
    private var lastSpoken: HUDPillContent?

    /// `content` must read the observable state it depends on, which is how the
    /// announcer learns to look again.
    init(content: @escaping () -> HUDPillContent?, post: @escaping @MainActor (String) -> Void = HUDAnnouncer.postToVoiceOver) {
        self.content = content
        self.post = post
        track()
    }

    /// Re-arms itself on every change.
    private func track() {
        let current = withObservationTracking {
            content()
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in self?.track() }
        }
        guard current != lastSpoken else { return }
        lastSpoken = current
        if let text = current?.announcement {
            post(text)
        }
    }

    static func postToVoiceOver(_ text: String) {
        NSAccessibility.post(
            element: NSApp as Any,
            notification: .announcementRequested,
            userInfo: [
                NSAccessibility.NotificationUserInfoKey.announcement: text,
                NSAccessibility.NotificationUserInfoKey.priority: NSAccessibilityPriorityLevel.high.rawValue
            ]
        )
    }
}

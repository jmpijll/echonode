import Foundation

/// The "model still downloading" status message shared by dictation and
/// Command Mode's menu-bar status lines, and by the menu bar's own
/// proactive download-progress line — kept in exactly one place so there is
/// exactly one String Catalog key to keep in sync with the runtime-generated
/// interpolation format (see AGENTS.md: interpolating an `Int` produces a
/// `%lld` key, not `%@`, which is what silently broke the Dutch translation
/// of this message through v0.10.1 — pre-formatting the percentage into a
/// `String` first keeps the key a single, unambiguous `%@`).
nonisolated enum ModelPreparingStatus {
    static func message(progress: Double) -> String {
        let percent = "\(Int(progress * 100))%"
        return String(localized: "Setting up speech recognition (\(percent)) — try again in a moment.")
    }
}

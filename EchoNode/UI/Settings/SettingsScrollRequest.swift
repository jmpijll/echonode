import Observation

/// A request to bring one part of a Settings pane into view.
///
/// `count` changes on every `request()`, so a pane that is already showing
/// (and may be scrolled elsewhere) hears a repeat of the same request; `isPending`
/// holds a request made while the pane wasn't on screen yet, for it to act on
/// when it appears.
@MainActor @Observable final class SettingsScrollRequest {
    private(set) var count = 0
    private(set) var isPending = false

    func request() {
        count += 1
        isPending = true
    }

    func consume() {
        isPending = false
    }
}

import AppKit
import ApplicationServices

/// Delivers transcribed text into the focused element of the frontmost app,
/// per ADR 0004: Accessibility direct insertion first, clipboard paste as
/// the universal fallback. Both require Accessibility trust, which the app
/// already needs for the Fn hotkey.
@MainActor final class InsertionService {
    /// Physical key positions on an ANSI keyboard — stable across layouts
    /// for positional shortcuts, so no Carbon import needed just for
    /// `kVK_ANSI_V` / `kVK_Return`.
    private static let vKeyCode: CGKeyCode = 9
    private static let returnKeyCode: CGKeyCode = 36

    /// Synthesizes a Return keystroke — used for the "press enter" spoken
    /// command after the transcript itself has been inserted.
    func pressReturnKey() {
        postKeyPress(Self.returnKeyCode)
    }

    /// `element` — the focused UI element as of when the dictation/rewrite
    /// *started* (captured once by the caller, the same "read once, thread
    /// through" pattern already used for `bundleID`), not re-read fresh
    /// here. M27 research: an `AXUIElement` reference stays writable even
    /// after focus and the frontmost app have moved on — live-verified via
    /// a real TextEdit window, switching to Finder, then writing to the
    /// still-held reference (`docs/RESEARCH.md`'s M27 entry) — so pinning it
    /// closes the gap where a slow AI-polish/rewrite call gives the user
    /// time to switch windows before insertion actually happens, the same
    /// failure class VoiceInk's users have requested a fix for and Handy
    /// documents as a real bug (wrong-app paste on a window switch).
    @discardableResult
    func insert(_ text: String, targeting bundleID: String?, element: AXUIElement?) async -> InsertionMethod? {
        for strategy in InsertionStrategySelector.strategies(forBundleID: bundleID) {
            switch strategy {
            case .accessibility:
                if insertViaAccessibility(text, into: element) {
                    return .accessibility
                }
            case .clipboardPaste:
                // Unlike the AX strategy above, a synthesized ⌘V has no way
                // to target a specific element — it always lands wherever
                // OS-level keyboard focus actually is right now. If the
                // frontmost app has changed since `bundleID` was captured,
                // that's no longer trustworthy: pasting would deliver the
                // transcript into an app/context the user never dictated
                // into. Skip rather than risk it — the text still reaches
                // History either way (see callers' doc comments).
                guard frontmostAppStillMatches(bundleID) else {
                    Log.insertion.warning("Skipping clipboard paste — the frontmost app changed since this text was captured")
                    continue
                }
                if await insertViaClipboardPaste(text) {
                    return .clipboardPaste
                }
            }
        }
        return nil
    }

    /// Replaces `element`'s selection with `text` — inserts at the caret
    /// when the selection is collapsed. Simpler and more broadly supported
    /// across app frameworks than manipulating the full field value plus a
    /// selection range. `element` is the caller's pinned reference (see
    /// `insert(_:targeting:element:)`'s doc comment) — `nil` means the
    /// caller never had one to pin (e.g. nothing was focused at capture
    /// time), in which case this strategy has nothing to target and is
    /// skipped, falling through to the paste strategy.
    private func insertViaAccessibility(_ text: String, into element: AXUIElement?) -> Bool {
        guard let element else { return false }

        var settable: DarwinBoolean = false
        guard AXUIElementIsAttributeSettable(element, kAXSelectedTextAttribute as CFString, &settable) == .success,
              settable.boolValue
        else {
            return false
        }
        return AXUIElementSetAttributeValue(element, kAXSelectedTextAttribute as CFString, text as CFTypeRef) == .success
    }

    /// `nil` `bundleID` (no app was ever captured to compare against) is
    /// treated as still matching — nothing to detect drift against, same as
    /// today's unconditional-paste behavior for that edge case.
    private func frontmostAppStillMatches(_ bundleID: String?) -> Bool {
        guard let bundleID else { return true }
        return NSWorkspace.shared.frontmostApplication?.bundleIdentifier == bundleID
    }

    /// Saves the pasteboard's string contents, places the transcript, sends
    /// ⌘V, then restores the previous string after a delay long enough for
    /// the target app to have read the paste.
    ///
    /// Only the string type is preserved — a clipboard holding rich content
    /// (an image, a file) loses that non-string data across a dictation.
    /// Documented limitation (docs/HANDOFF.md); revisit if it bites in practice.
    private func insertViaClipboardPaste(_ text: String) async -> Bool {
        let pasteboard = NSPasteboard.general
        let previousString = pasteboard.string(forType: .string)

        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)

        guard postKeyPress(Self.vKeyCode, flags: .maskCommand) else { return false }

        try? await Task.sleep(for: .milliseconds(400))
        pasteboard.clearContents()
        if let previousString {
            pasteboard.setString(previousString, forType: .string)
        }
        return true
    }

    @discardableResult
    private func postKeyPress(_ keyCode: CGKeyCode, flags: CGEventFlags = []) -> Bool {
        guard let source = CGEventSource(stateID: .combinedSessionState),
              let keyDown = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false)
        else {
            return false
        }
        keyDown.flags = flags
        keyUp.flags = flags
        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
        return true
    }
}

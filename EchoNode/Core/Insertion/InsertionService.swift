import AppKit
import ApplicationServices

/// Delivers transcribed text into the focused element of the frontmost app,
/// Accessibility direct insertion first, clipboard paste as
/// the universal fallback. Both require Accessibility trust, which the app
/// already needs for the Fn hotkey.
@MainActor final class InsertionService {
    private let platform: any InsertionPlatform
    private let inProcessSink: InProcessTextSink
    private let ownBundleID: String?
    private let scratchpadIsKey: () -> Bool
    private let ownWindowIsKey: () -> Bool

    init(
        platform: any InsertionPlatform = SystemInsertionPlatform(),
        inProcessSink: InProcessTextSink = InProcessTextSink(),
        ownBundleID: String? = Bundle.main.bundleIdentifier,
        scratchpadIsKey: @escaping () -> Bool = { NSApp.keyWindow is ScratchpadPanel },
        ownWindowIsKey: @escaping () -> Bool = { NSApp.keyWindow?.isKeyWindow == true }
    ) {
        self.platform = platform
        self.inProcessSink = inProcessSink
        self.ownBundleID = ownBundleID
        self.scratchpadIsKey = scratchpadIsKey
        self.ownWindowIsKey = ownWindowIsKey
    }

    /// Physical key positions on an ANSI keyboard — stable across layouts
    /// for positional shortcuts, so no Carbon import needed just for
    /// `kVK_ANSI_V` / `kVK_Return`.
    private static let vKeyCode: CGKeyCode = 9
    private static let returnKeyCode: CGKeyCode = 36

    /// Inserts `text` and, when `pressReturn` is set, follows it with Return
    /// (the "press enter" spoken command). Reports whether the dictation
    /// reached its target and by which method: an enter-only dictation has
    /// nothing to insert, so it is delivered with no method.
    ///
    /// Return is sent only if the transcript landed *and* the captured app is
    /// still frontmost. A synthesized Return goes wherever OS focus is right
    /// now — an AX write can succeed into a background app, and an enter-only
    /// dictation never inserts at all — so sending it unconditionally could
    /// submit a form in an app the user switched to.
    ///
    /// `ownApp` is the destination decided when the recording started
    /// (`ownAppDestination`), `nil` for a dictation that started in another
    /// app or in the scratchpad. A `.sink` goes to that registration or fails;
    /// `.refused` fails. Neither ever falls back to paste or Return.
    func deliver(
        _ text: String, pressReturn: Bool, targeting bundleID: String?, element: AXUIElement?,
        ownApp: OwnAppDestination? = nil
    ) async -> InsertionDelivery {
        switch ownApp {
        case let .sink(target):
            if text.isEmpty {
                return .delivered(via: nil)
            }
            return inProcessSink.deliver(text, to: target) ? .inProcess : .failed
        case .refused:
            return .failed
        case nil:
            break
        }
        var delivery = InsertionDelivery.delivered(via: nil)
        if !text.isEmpty {
            delivery = await insert(text, targeting: bundleID, element: element)
            guard delivery.succeeded else { return delivery }
        }
        if pressReturn {
            if canSendKeystrokes(to: bundleID) {
                if !platform.postKeyPress(Self.returnKeyCode, flags: []) {
                    Log.insertion.warning("Could not post the Return keystroke")
                }
            } else {
                Log.insertion.warning("Skipping Return — the frontmost app changed, or EchoNode is in front")
            }
        }
        return delivery
    }

    /// `element` — the focused UI element as of when the dictation/rewrite
    /// *started* (captured once by the caller, the same "read once, thread
    /// through" pattern already used for `bundleID`), not re-read fresh
    /// here. An `AXUIElement` reference stays writable even after focus and
    /// the frontmost app have moved on, so pinning it closes the gap where a
    /// slow AI-polish/rewrite call gives the user time to switch windows
    /// before insertion actually happens (a wrong-app paste).
    @discardableResult
    func insert(_ text: String, targeting bundleID: String?, element: AXUIElement?) async -> InsertionDelivery {
        for strategy in InsertionStrategySelector.strategies(forBundleID: bundleID) {
            switch strategy {
            case .accessibility:
                if let delivery = insertViaAccessibility(text, into: element) {
                    return delivery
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
                guard canSendKeystrokes(to: bundleID) else {
                    Log.insertion.warning("Skipping clipboard paste — the frontmost app changed, or EchoNode is in front")
                    continue
                }
                if await insertViaClipboardPaste(text) {
                    return .delivered(via: .clipboardPaste)
                }
            }
        }
        return .failed
    }

    /// Decides, once and as the recording starts, where a dictation that
    /// begins in one of EchoNode's own windows goes: the accepting Try-it
    /// field, or nowhere. `nil` when it begins in another app or in the
    /// scratchpad, which take the normal Accessibility/paste path.
    func ownAppDestination(frontmostBundleID bundleID: String?) -> OwnAppDestination? {
        guard !scratchpadIsKey(), ownWindowIsKey() || (ownBundleID != nil && bundleID == ownBundleID) else { return nil }
        return inProcessSink.captureTarget().map(OwnAppDestination.sink) ?? .refused
    }

    /// Replaces `element`'s selection with `text` — inserts at the caret
    /// when the selection is collapsed. Simpler and more broadly supported
    /// across app frameworks than manipulating the full field value plus a
    /// selection range. `element` is the caller's pinned reference (see
    /// `insert(_:targeting:element:)`'s doc comment) — `nil` means the
    /// caller never had one to pin (e.g. nothing was focused at capture
    /// time), in which case this strategy has nothing to target and is
    /// skipped, falling through to the paste strategy.
    private func insertViaAccessibility(_ text: String, into element: AXUIElement?) -> InsertionDelivery? {
        guard let element else { return nil }
        let before = platform.fieldSnapshot(of: element, timeout: AccessibilityRequest.readLimit)
        switch platform.setSelectedText(text, on: element) {
        case .inserted: return .delivered(via: .accessibility)
        case .unavailable: return nil
        case .uncertain:
            if confirmsInsertion(text, into: element, before: before) {
                return .delivered(via: .accessibility)
            }
            Log.insertion.notice("AX delivery unverified; copying text without posting paste or Return")
            platform.replacePasteboard(with: text)
            return .copiedToClipboard
        }
    }

    private func confirmsInsertion(_ text: String, into element: AXUIElement, before: FieldSnapshot?) -> Bool {
        guard let before, before.hasValidSelection,
              let after = platform.fieldSnapshot(of: element, timeout: AccessibilityRequest.readLimit), after.hasValidSelection,
              text.utf16.count <= Int.max - before.selection.location else { return false }
        let expected = FieldSnapshot(
            text: (before.text as NSString).replacingCharacters(in: before.selection, with: text),
            selection: NSRange(location: before.selection.location + text.utf16.count, length: 0)
        )
        return after == expected
    }

    /// Whether a synthesized keystroke (⌘V, Return) may go out right now: the
    /// captured app is still frontmost, and if that is EchoNode itself, the
    /// key window is the scratchpad — the only EchoNode window meant to
    /// receive typing. Checked immediately before every keystroke, including
    /// the Return after a paste's settle delay.
    private func canSendKeystrokes(to bundleID: String?) -> Bool {
        guard frontmostAppStillMatches(bundleID), !ownWindowIsKey() || scratchpadIsKey() else { return false }
        return ownBundleID == nil || platform.frontmostBundleID != ownBundleID || scratchpadIsKey()
    }

    /// A `nil` `bundleID` (no app was ever captured to compare against) is
    /// treated as still matching — there is nothing to detect drift against,
    /// so the frontmost-app comparison is skipped.
    private func frontmostAppStillMatches(_ bundleID: String?) -> Bool {
        guard let bundleID else { return true }
        return platform.frontmostBundleID == bundleID
    }

    /// Saves the pasteboard's string contents, places the transcript, sends
    /// ⌘V, then restores the previous string after a delay long enough for
    /// the target app to have read the paste.
    ///
    /// The previous string is put back on every exit: immediately when the
    /// paste keystroke can't be posted, and after the delay only if the
    /// pasteboard still carries this operation's write — if the user copied
    /// something in the meantime, that newer clipboard is theirs to keep.
    ///
    /// Only the string type is preserved — a clipboard holding rich content
    /// (an image, a file) loses that non-string data across a dictation.
    /// A known limitation.
    private func insertViaClipboardPaste(_ text: String) async -> Bool {
        let previousString = platform.pasteboardString

        platform.replacePasteboard(with: text)
        let ourChangeCount = platform.pasteboardChangeCount

        guard platform.postKeyPress(Self.vKeyCode, flags: .maskCommand) else {
            platform.replacePasteboard(with: previousString)
            return false
        }

        await platform.sleep(milliseconds: 400)
        if platform.pasteboardChangeCount == ourChangeCount {
            platform.replacePasteboard(with: previousString)
        }
        return true
    }
}

import AppKit
import ApplicationServices

/// Delivers transcribed text into the focused element of the frontmost app,
/// per ADR 0004: Accessibility direct insertion first, clipboard paste as
/// the universal fallback. Both require Accessibility trust, which the app
/// already needs for the Fn hotkey.
@MainActor final class InsertionService {
    private let platform: any InsertionPlatform
    private let inProcessSink: InProcessTextSink
    private let ownBundleID: String?

    init(
        platform: any InsertionPlatform = SystemInsertionPlatform(),
        inProcessSink: InProcessTextSink = InProcessTextSink(),
        ownBundleID: String? = Bundle.main.bundleIdentifier
    ) {
        self.platform = platform
        self.inProcessSink = inProcessSink
        self.ownBundleID = ownBundleID
    }

    /// Physical key positions on an ANSI keyboard — stable across layouts
    /// for positional shortcuts, so no Carbon import needed just for
    /// `kVK_ANSI_V` / `kVK_Return`.
    private static let vKeyCode: CGKeyCode = 9
    private static let returnKeyCode: CGKeyCode = 36

    /// Inserts `text` and, when `pressReturn` is set, follows it with Return
    /// (the "press enter" spoken command). Returns whether the dictation
    /// reached its target: `true` for empty text (an enter-only dictation has
    /// nothing to insert), `false` when insertion failed.
    ///
    /// Return is sent only if the transcript landed *and* the captured app is
    /// still frontmost. A synthesized Return goes wherever OS focus is right
    /// now — an AX write can succeed into a background app, and an enter-only
    /// dictation never inserts at all — so sending it unconditionally could
    /// submit a form in an app the user switched to.
    ///
    /// `target` is the in-process destination captured when the dictation
    /// ended its recording (`captureInProcessTarget`); when set, the text goes
    /// there only.
    func deliver(
        _ text: String, pressReturn: Bool, targeting bundleID: String?, element: AXUIElement?,
        inProcess target: InProcessTextSink.Target? = nil
    ) async -> Bool {
        // A dictation that started in an in-process field goes there or
        // nowhere: if that field is gone, falling back to paste (and Return)
        // would type into whatever is in front now. It also covers an
        // enter-only dictation, which has no field to press Return in.
        if let target {
            return text.isEmpty || inProcessSink.deliver(text, to: target)
        }
        if !text.isEmpty, await insert(text, targeting: bundleID, element: element) == nil {
            return false
        }
        if pressReturn {
            if frontmostAppStillMatches(bundleID) {
                if !platform.postKeyPress(Self.returnKeyCode, flags: []) {
                    Log.insertion.warning("Could not post the Return keystroke")
                }
            } else {
                Log.insertion.warning("Skipping Return — the frontmost app changed since this text was captured")
            }
        }
        return true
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

    /// The in-process destination for a dictation that is ending now, when
    /// it was aimed at an accepting field in one of EchoNode's own windows.
    /// Captured alongside the AX element and passed back to `deliver`.
    func captureInProcessTarget(bundleID: String?) -> InProcessTextSink.Target? {
        guard let bundleID, bundleID == ownBundleID else { return nil }
        return inProcessSink.captureTarget()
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
        return platform.setSelectedText(text, on: element)
    }

    /// `nil` `bundleID` (no app was ever captured to compare against) is
    /// treated as still matching — nothing to detect drift against, same as
    /// today's unconditional-paste behavior for that edge case.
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
    /// Documented limitation (docs/HANDOFF.md); revisit if it bites in practice.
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

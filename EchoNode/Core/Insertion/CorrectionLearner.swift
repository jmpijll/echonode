import ApplicationServices
import Foundation
import NaturalLanguage

/// The one clock the learner schedules on and measures its window by, over any
/// concrete clock: a manual one in tests, a continuous one in the app.
struct LearnerClock {
    let sleep: (Duration) async throws -> Void
    /// A check, fixed at the moment it is made, for whether `duration` has
    /// passed on this clock.
    let deadline: (Duration) -> () -> Bool

    init<C: Clock>(_ clock: C) where C.Duration == Duration {
        sleep = { try await clock.sleep(for: $0) }
        deadline = { duration in
            let end = clock.now.advanced(by: duration)
            return { clock.now > end }
        }
    }
}

/// "Learn words from my corrections": for about a minute after a dictation is
/// inserted, re-reads the one field it went into to see which of the inserted
/// words the user replaced, and adds the ones that look like names to the
/// Vocabulary.
///
/// What it may read, and when, is the whole privacy contract of the feature:
/// - only the `AXUIElement` the text was inserted into (the anchor `CleanupUndoer`
///   proved), never anything else on screen;
/// - only while the setting is on, for `window` after the insertion, once per
///   `pollInterval`, and only while EchoNode is idle, that app is frontmost and
///   that element focused; any other work starting (any non-idle phase) ends the session;
/// - never in an app or site where dictation is turned off, and never in a
///   secure field (those read as unreadable);
/// - the text read lives in memory for this one session; nothing is stored
///   except the words that pass the filter, and nothing leaves the Mac.
@MainActor final class CorrectionLearner {
    static let window: Duration = .seconds(60)
    static let pollInterval: Duration = .seconds(3)

    private struct Session {
        let anchor: InsertionAnchor
        let url: String?
        /// True once `window` has passed since `begin`, on the injected clock.
        let hasExpired: () -> Bool
        var lastText: String?
        var evaluatedText: String?
    }

    private let appState: AppState
    private let platform: any InsertionPlatform
    private let vocabulary: VocabularyStore
    private let filter: CorrectionCandidateFilter
    private let ownBundleID: String?
    private let ownProcessID: pid_t
    private let isEnabled: () -> Bool
    private let isDisabled: (String, String?) -> Bool
    private let clock: LearnerClock
    private var session: Session?
    private var task: Task<Void, Never>?

    init(
        appState: AppState,
        platform: any InsertionPlatform = SystemInsertionPlatform(),
        vocabulary: VocabularyStore,
        lexicon: any WordLexicon = SystemWordLexicon(),
        ownBundleID: String? = Bundle.main.bundleIdentifier,
        ownProcessID: pid_t = ProcessInfo.processInfo.processIdentifier,
        clock: LearnerClock = LearnerClock(ContinuousClock()),
        isEnabled: @escaping () -> Bool,
        isDisabled: @escaping (String, String?) -> Bool
    ) {
        self.appState = appState
        self.platform = platform
        self.vocabulary = vocabulary
        filter = CorrectionCandidateFilter(lexicon: lexicon)
        self.ownBundleID = ownBundleID
        self.ownProcessID = ownProcessID
        self.clock = clock
        self.isEnabled = isEnabled
        self.isDisabled = isDisabled
        appState.observePhase { [weak self] phase in self?.phaseDidChange(to: phase) }
    }

    var isWatching: Bool {
        session != nil
    }

    /// Whether `element` provably belongs to another app. The bundle ID of the
    /// frontmost app is not enough: with EchoNode's scratchpad holding keyboard
    /// focus another app can still be reported frontmost.
    private func belongsToAnotherApp(_ element: AXUIElement) -> Bool {
        platform.owningProcessID(of: element).map { $0 != ownProcessID } ?? false
    }

    /// Whether the field `element` of `bundleID` may be read for corrections
    /// right now: the setting is on, the app is not excluded (app or site), and
    /// the element is another app's, belongs to the frontmost app and has
    /// focus. Every read, including the one taken just before a dictation is
    /// inserted, waits for this.
    func mayWatch(bundleID: String?, url: String?, element: AXUIElement?) -> Bool {
        guard isEnabled(), let bundleID, bundleID != ownBundleID, let element,
              !isDisabled(bundleID, url), belongsToAnotherApp(element)
        else {
            return false
        }
        return platform.frontmostBundleID == bundleID && platform.isFocused(element)
    }

    /// Starts watching the field `anchor` describes, replacing any earlier
    /// session. Does nothing when the setting is off or the app is excluded.
    func begin(watching anchor: InsertionAnchor, url: String?) {
        stop()
        guard mayWatch(bundleID: anchor.bundleID, url: url, element: anchor.element) else { return }
        session = Session(anchor: anchor, url: url, hasExpired: clock.deadline(Self.window))
        task = Task { [weak self, clock] in
            // Ticks are only a schedule; `poll` checks the deadline itself, so a
            // late wake-up can never stretch the window.
            while true {
                try? await clock.sleep(Self.pollInterval)
                guard !Task.isCancelled, let self else { return }
                guard poll() else { break }
            }
            self?.stop()
        }
    }

    /// Any other work starting (a recording, Command Mode, a transform, file
    /// transcription, enrollment, recovery) ends the session for good: it does
    /// not pause and resume when the app goes idle again. A new session starts
    /// only after a new qualifying insertion. Going back to idle changes nothing.
    private func phaseDidChange(to phase: AppPhase) {
        if phase != .idle {
            stop()
        }
    }

    /// Ends the session and forgets everything read in it.
    func stop() {
        task?.cancel()
        task = nil
        session = nil
    }

    /// One look at the field. `false` ends the session.
    private func poll() -> Bool {
        guard var current = session, !current.hasExpired(), isEnabled(), !isDisabled(current.anchor.bundleID, current.url) else {
            return false
        }
        // Not our turn, or the user is elsewhere: skip the tick without reading.
        guard belongsToAnotherApp(current.anchor.element) else { return false }
        // A session starts while the insertion is still finishing (`.inserting`),
        // so only the idle phase may read; the deadline keeps running meanwhile.
        guard appState.phase == .idle, platform.frontmostBundleID == current.anchor.bundleID,
              platform.isFocused(current.anchor.element)
        else {
            return true
        }
        guard platform.secureVerdict(of: current.anchor.element).allowsReading,
              let snapshot = platform.fieldSnapshot(of: current.anchor.element), snapshot.hasValidSelection
        else {
            return false
        }
        // Learn only once an edit has settled, never from a half-typed word.
        let settled = snapshot.text == current.lastText
        current.lastText = snapshot.text
        if settled, snapshot.text != current.evaluatedText, snapshot.text != current.anchor.field.text {
            current.evaluatedText = snapshot.text
            learn(from: snapshot.text, anchor: current.anchor)
        }
        session = current
        return true
    }

    private func learn(from currentText: String, anchor: InsertionAnchor) {
        let length = anchor.insertedText.utf16.count
        let span = NSRange(location: anchor.caret - length, length: length)
        let replacements = CorrectionExtractor.replacements(before: anchor.field.text, after: currentText, span: span)
        guard !replacements.isEmpty else { return }
        let edited = CorrectionExtractor.editedText(inserted: anchor.insertedText, span: span, replacements: replacements)
        let language = NLLanguageRecognizer.dominantLanguage(for: anchor.insertedText)?.rawValue
        let candidates = filter.learnable(replacements, edited: edited, languageCode: language)
        for candidate in candidates where vocabulary.learn(candidate.word) {
            Log.ai.info("Learned a vocabulary word from a correction")
        }
    }
}

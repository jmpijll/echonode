import Foundation

/// What EchoNode does about words the Speech Engine was unsure of. Each level
/// includes the ones before it (see the capability properties below): the
/// History highlight needs the per-word confidence the later levels act on.
nonisolated enum UncertainWordsMode: String, CaseIterable {
    case off
    /// Mark uncertain words in the original transcript shown in the Library.
    case highlightInHistory
    /// Highlight, and briefly flag an uncertain dictation right after inserting it.
    case flagAfterInserting
    /// Highlight, and pause before inserting so the user can Insert Anyway or Discard.
    case reviewBeforeInserting

    var displayName: String {
        switch self {
        case .off: String(localized: "Off")
        case .highlightInHistory: String(localized: "Highlight in History")
        case .flagAfterInserting: String(localized: "Flag after inserting")
        case .reviewBeforeInserting: String(localized: "Review before inserting")
        }
    }

    var explanation: String {
        switch self {
        case .off:
            String(localized: "Uncertain words aren't tracked.")
        case .highlightInHistory:
            String(localized: "Words the Speech Engine was unsure about are highlighted in the original transcript in the Library.")
        case .flagAfterInserting:
            String(
                localized: """
                Also shows a brief warning right after a dictation with uncertain words is inserted. It never delays \
                or blocks the insertion.
                """
            )
        case .reviewBeforeInserting:
            String(
                localized: """
                Also pauses a dictation with uncertain words so you can choose Insert Anyway or Discard before \
                anything is typed. Trades hands-free speed for a safety net.
                """
            )
        }
    }

    // What each level does. They nest — a higher level does everything the
    // lower ones do — so every call site asks for a capability rather than
    // comparing against a case.

    /// Mark uncertain words in the original transcript in the Library.
    var highlightsInHistory: Bool {
        self != .off
    }

    /// Briefly flag an uncertain dictation right after it is inserted.
    var flagsAfterInserting: Bool {
        self == .flagAfterInserting || self == .reviewBeforeInserting
    }

    /// Pause an uncertain dictation for an Insert Anyway / Discard choice.
    var reviewsBeforeInserting: Bool {
        self == .reviewBeforeInserting
    }

    /// Whether per-word confidence has to be computed and stored at all.
    var tracksWordConfidence: Bool {
        highlightsInHistory || flagsAfterInserting || reviewsBeforeInserting
    }

    /// The closest level to the three independent toggles this setting replaced.
    /// The strictest behavior the user had on wins, since the levels nest.
    static func closest(highlight: Bool, flag: Bool, review: Bool) -> UncertainWordsMode {
        if review {
            return .reviewBeforeInserting
        }
        if flag {
            return .flagAfterInserting
        }
        if highlight {
            return .highlightInHistory
        }
        return .off
    }

    /// Replaces the three legacy toggles with `key` (once): the first launch
    /// that finds no value under `key` derives one from them and removes
    /// them, so later launches skip this and a change made since is never
    /// overwritten. A fresh install has no legacy toggles and lands on `.off`.
    static func migrateLegacyToggles(in defaults: UserDefaults, key: String) {
        guard defaults.object(forKey: key) == nil else { return }
        let legacy = LegacyKeys.self
        let mode = closest(
            highlight: defaults.bool(forKey: legacy.highlight),
            flag: defaults.bool(forKey: legacy.flag),
            review: defaults.bool(forKey: legacy.review)
        )
        defaults.set(mode.rawValue, forKey: key)
        for legacyKey in [legacy.highlight, legacy.flag, legacy.review] {
            defaults.removeObject(forKey: legacyKey)
        }
    }

    enum LegacyKeys {
        static let highlight = "confidenceHighlightingEnabled"
        static let flag = "insertionConfidenceMarkerEnabled"
        static let review = "reviewLowConfidenceBeforeInsertEnabled"
        static let all = [highlight, flag, review]
    }
}

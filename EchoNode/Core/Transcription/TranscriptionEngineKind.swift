/// The selectable ASR backends (ADR 0002; `.nemotronStreaming` added v1.2;
/// `.appleSpeech` added M23; `.appleSpeechStreaming` added M39).
nonisolated enum TranscriptionEngineKind: String, CaseIterable {
    case parakeet
    case whisper
    /// Live streaming transcription (v1.2) — opt-in, not the default:
    /// Parakeet stays the out-of-the-box choice. See `docs/RESEARCH.md`'s
    /// v1.2 entry for why this engine and not FluidAudio's sliding-window
    /// pseudo-streamer.
    case nemotronStreaming
    /// Apple's on-device `DictationTranscriber` (M23) — built into macOS 26,
    /// no EchoNode-managed download. See `AppleSpeechTranscriptionEngine`'s
    /// doc comment for why this is `DictationTranscriber`, not the more
    /// commonly-discussed `SpeechTranscriber` (which has no Dutch support).
    case appleSpeech
    /// The same `DictationTranscriber`, fed live via `SpeechAnalyzer`'s
    /// buffer-sequence path instead of a finished file (M39) — a second,
    /// independent streaming engine alongside `nemotronStreaming`. See
    /// `AppleSpeechStreamingTranscriptionEngine`'s doc comment and
    /// `docs/RESEARCH.md`'s M39 entry for why this needed its own case
    /// rather than folding into `.appleSpeech`.
    case appleSpeechStreaming

    /// A clean, user-facing version of the underlying model's identity —
    /// deliberately *not* a vague adjective ("Fast", "Instant", "Live") now
    /// that there are five engines and two share the same vendor: a name is
    /// what tells two options apart, `EngineFeature` badges are what tell
    /// the user *why* they'd pick one over the other. `technicalName`
    /// carries the precise model string for anyone curious enough to look.
    var displayName: String {
        switch self {
        case .parakeet: String(localized: "Parakeet")
        case .whisper: String(localized: "Whisper")
        case .nemotronStreaming: String(localized: "Nemotron")
        case .appleSpeech: String(localized: "Apple Speech")
        case .appleSpeechStreaming: String(localized: "Apple Speech (Streaming)")
        }
    }

    /// One-line summary of what actually differs — shown as secondary text
    /// next to `displayName`, not instead of it. Capability differences that
    /// are also `EngineFeature`s (live text, no download, ...) aren't
    /// repeated here — the badge row already shows those; this is for
    /// whatever the badges can't (language breadth, recommendation,
    /// maturity). Deliberately standalone, never comparative ("...than X",
    /// "the same as X") — a card should make sense read on its own, in any
    /// order, not only when read directly after a specific other one.
    var summary: String {
        switch self {
        case .parakeet:
            String(localized: """
            Fast, accurate on-device speech recognition covering 25 languages including Dutch. The recommended \
            default for everyday dictation.
            """)
        case .whisper:
            String(localized: """
            Broad language coverage — 99+ languages — with a modest speed tradeoff. Pick this for a language \
            the other engines don't cover.
            """)
        case .nemotronStreaming:
            String(localized: """
            Streams your words onto the screen as you speak, across 100+ languages including Dutch. Still \
            being refined — expect occasional rough edges.
            """)
        case .appleSpeech:
            String(localized: """
            Apple's built-in on-device speech engine. Nothing to download — ready the moment you install EchoNode.
            """)
        case .appleSpeechStreaming:
            String(localized: """
            Apple's built-in speech engine, streamed live so your words appear as you speak. New — not yet \
            tested with real speech.
            """)
        }
    }

    /// The underlying model — shown only as small print for anyone curious,
    /// never as the primary label.
    var technicalName: String {
        switch self {
        case .parakeet: "Parakeet TDT v3"
        case .whisper: "Whisper large-v3-turbo"
        case .nemotronStreaming: "Nemotron 3.5 Streaming Multilingual"
        case .appleSpeech: "Apple Speech (on-device)"
        case .appleSpeechStreaming: "Apple Speech (on-device, streaming)"
        }
    }

    /// Whether this engine drives its own live session
    /// (`beginSession`/`appendSamples`/`finishSession`) instead of the plain
    /// batch `transcribe(...)` call — `DictationCoordinator` branches on
    /// this rather than naming a specific engine, so a future streaming
    /// engine doesn't need a change there too.
    var isStreaming: Bool {
        self == .nemotronStreaming || self == .appleSpeechStreaming
    }

    /// Whether this engine supports a given `EngineFeature` today — drives
    /// the dimmed/lit state of that feature's badge in every
    /// engine-comparison UI. See `EngineFeature`'s own doc comment.
    func supports(_ feature: EngineFeature) -> Bool {
        switch feature {
        case .live: isStreaming
        case .noDownload: self == .appleSpeech || self == .appleSpeechStreaming
        // Every engine has some form of this today (M22/M38 extended
        // vocabulary boosting to all four original engines; M34 extended
        // per-word confidence the same way) — genuinely universal, not an
        // oversight. `supports` still exists as a real per-feature check
        // (not a constant `true`) so a future engine that lacks one of
        // these renders correctly without touching any UI code.
        case .vocabulary, .confidence: true
        }
    }
}

/// A capability that varies across `TranscriptionEngineKind`s, rendered as a
/// small SF Symbol badge next to each engine in every comparison UI
/// (Settings → Transcription, onboarding) — dimmed with a `.help()` tooltip
/// when `TranscriptionEngineKind.supports(_:)` says an engine doesn't have
/// it (yet). Replaces baking a feature like "live" into the engine's own
/// name (M39) — a name should tell two engines apart, not double as the
/// only place a capability is documented.
nonisolated enum EngineFeature: CaseIterable, Hashable {
    case live
    case vocabulary
    case confidence
    case noDownload

    var symbolName: String {
        switch self {
        case .live: "waveform"
        case .vocabulary: "character.book.closed"
        case .confidence: "checkmark.seal"
        case .noDownload: "bolt.fill"
        }
    }

    /// Short label — used as the badge's accessibility label, not shown as
    /// visible text (the row is icons-only; `tooltip` is the full text on
    /// hover).
    var label: String {
        switch self {
        case .live: String(localized: "Live text")
        case .vocabulary: String(localized: "Custom vocabulary")
        case .confidence: String(localized: "Confidence signal")
        case .noDownload: String(localized: "No download")
        }
    }

    /// The hover tooltip (`.help(...)`) explaining what the badge means —
    /// worded to make sense on its own regardless of whether the engine in
    /// front of the user supports it; the dimmed/lit state is what
    /// communicates support, not the wording.
    var tooltip: String {
        switch self {
        case .live: String(localized: "See your words appear as you speak, instead of waiting until you stop.")
        case .vocabulary: String(localized: "Corrects names and jargon you've added in Settings → Vocabulary.")
        case .confidence: String(localized: "Flags words it wasn't confident about, visible in History.")
        case .noDownload: String(localized: "Built into macOS — nothing to download before first use.")
        }
    }
}

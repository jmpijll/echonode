/// The selectable ASR backends (ADR 0002; `.nemotronStreaming` added v1.2;
/// `.appleSpeech` added M23). **M47 (2026-07-24)** merged the two former
/// Apple Speech engines — a batch `.appleSpeech` and a streaming
/// `.appleSpeechStreaming` — into this single `.appleSpeech`, which now
/// streams for live dictation (`isStreaming`) and uses the batch path for
/// file transcription; a persisted `"appleSpeechStreaming"` selection
/// migrates forward via `init(persisted:)`.
nonisolated enum TranscriptionEngineKind: String, CaseIterable {
    case parakeet
    /// Parakeet Ultra: a post-training of the same TDT v3 architecture (same
    /// languages, tokenizer and 15 s window), served by the same FluidAudio
    /// engine type. Experimental because it is a newer, int8-quantised
    /// release — the harness audition (`docs/archive/reports/`) shows it
    /// ahead of v3 on real speech in all five checked languages, but the
    /// default stays an owner decision.
    case parakeetUltra
    case whisper
    /// Nemotron 3.5 Multilingual streaming (v1.2). **Demoted to an
    /// experimental tier in M47** (`isExperimental`) now that Apple Speech
    /// also streams — kept, not dropped, for non-Apple multilingual
    /// streaming. See `docs/RESEARCH.md`'s v1.2 entry for why this engine
    /// and not FluidAudio's sliding-window pseudo-streamer.
    case nemotronStreaming
    /// Apple's on-device `DictationTranscriber` (M23) — built into macOS 26,
    /// no EchoNode-managed download. Streams live via `SpeechAnalyzer`'s
    /// buffer-sequence path (the former `.appleSpeechStreaming`, M39, folded
    /// in here by M47) and transcribes files via the batch path. See
    /// `AppleSpeechTranscriptionEngine`'s doc comment for why this is
    /// `DictationTranscriber`, not the more commonly-discussed
    /// `SpeechTranscriber` (which has no Dutch support).
    case appleSpeech

    /// Raw values of cases retired by a merge → their current replacement,
    /// so a persisted engine selection is migrated forward instead of
    /// silently lost (VoiceInk 2.0's own upgrade lost users' modes this way).
    private static let retiredRawValues: [String: String] = [
        "appleSpeechStreaming": "appleSpeech" // M47: two Apple engines merged
    ]

    /// Decodes a persisted `rawValue`, migrating any retired case forward.
    /// Use this — not `init(rawValue:)` — everywhere an engine selection is
    /// read back from storage (`SettingsStore`, `AppOverrideStore`), so a
    /// user who selected a since-merged engine keeps a working choice.
    init?(persisted rawValue: String) {
        self.init(rawValue: Self.retiredRawValues[rawValue] ?? rawValue)
    }

    /// Engines demoted to the experimental tier (M47): shown in the main
    /// engine pickers only when the user opts in (Settings → General → Advanced)
    /// or already has one selected. Not the same as "unsupported" — an
    /// experimental engine works, it just isn't offered by default.
    var isExperimental: Bool {
        self == .nemotronStreaming || self == .parakeetUltra
    }

    /// A clean, user-facing version of the underlying model's identity —
    /// deliberately *not* a vague adjective ("Fast", "Instant", "Live") now
    /// that there are five engines and two share the same vendor: a name is
    /// what tells two options apart, `EngineFeature` badges are what tell
    /// the user *why* they'd pick one over the other. `technicalName`
    /// carries the precise model string for anyone curious enough to look.
    var displayName: String {
        switch self {
        case .parakeet: String(localized: "Parakeet")
        case .parakeetUltra: String(localized: "Parakeet Ultra")
        case .whisper: String(localized: "Whisper")
        case .nemotronStreaming: String(localized: "Nemotron")
        case .appleSpeech: String(localized: "Apple Speech")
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
        case .parakeetUltra:
            String(localized: """
            A newer take on Parakeet's 25 languages, including Dutch, that scored lower word error rates in our \
            tests on real speech. A larger download. An experimental Speech Engine — enable it in Settings → \
            General → Advanced.
            """)
        case .whisper:
            String(localized: """
            Broad language coverage — 99+ languages — with a modest speed tradeoff. Pick this for a language \
            the other Speech Engines don't cover.
            """)
        case .nemotronStreaming:
            String(localized: """
            Streams your words onto the screen as you speak, across 100+ languages including Dutch. An \
            experimental Speech Engine — enable it in Settings → General → Advanced.
            """)
        case .appleSpeech:
            String(localized: """
            Apple's built-in on-device speech recognition — nothing to download, ready the moment you install \
            EchoNode, and your words appear live as you speak.
            """)
        }
    }

    /// The single reason to pick this engine, in one line — what onboarding
    /// shows instead of a feature-badge comparison. Standalone, like
    /// `summary`: it must read right without the other engines next to it.
    var bestFor: String {
        switch self {
        case .parakeet: String(localized: "Best for everyday dictation in 25 European languages, including Dutch.")
        case .parakeetUltra: String(localized: "Best for the most accurate dictation in 25 European languages, including Dutch.")
        case .whisper: String(localized: "Best for languages the others don't cover — 99+ in total.")
        case .nemotronStreaming: String(localized: "Best for watching your words appear live in many languages.")
        case .appleSpeech: String(localized: "Best for starting right away — nothing to download, and your words appear live.")
        }
    }

    /// The underlying model — shown only as small print for anyone curious,
    /// never as the primary label.
    var technicalName: String {
        switch self {
        case .parakeet: "Parakeet TDT v3"
        case .parakeetUltra: "Parakeet Ultra (TDT v3 post-trained)"
        case .whisper: "Whisper large-v3-turbo"
        case .nemotronStreaming: "Nemotron 3.5 Streaming Multilingual"
        case .appleSpeech: "Apple Speech (on-device)"
        }
    }

    /// Whether this engine drives its own live session
    /// (`beginSession`/`appendSamples`/`finishSession`) instead of the plain
    /// batch `transcribe(...)` call — `DictationCoordinator` branches on
    /// this rather than naming a specific engine, so a future streaming
    /// engine doesn't need a change there too.
    var isStreaming: Bool {
        self == .nemotronStreaming || self == .appleSpeech
    }

    /// Whether this engine supports a given `EngineFeature` today — drives
    /// the dimmed/lit state of that feature's badge in every
    /// engine-comparison UI. See `EngineFeature`'s own doc comment.
    func supports(_ feature: EngineFeature) -> Bool {
        switch feature {
        case .live: isStreaming
        case .noDownload: self == .appleSpeech
        // Whisper's decode-time hint is not applied: see
        // `WhisperKitTranscriptionEngine.transcribe` for what still fails.
        // This reports that honestly instead of promising a hint that never
        // fires; flip it together with that call.
        case .vocabulary: self != .whisper
        // Nemotron's per-word confidence is a hardcoded 1.0 upstream, so it
        // carries no usable signal (History skips it for the same reason).
        case .confidence: self != .nemotronStreaming
        }
    }
}

/// A capability that varies across `TranscriptionEngineKind`s, rendered as a
/// small SF Symbol badge next to each engine in every comparison UI
/// (Settings → Speech Engine) — dimmed with a `.help()` tooltip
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
        case .vocabulary: String(localized: "Corrects names and jargon you've added in Settings → Text.")
        case .confidence: String(localized: "Flags words it wasn't confident about, visible in History.")
        case .noDownload: String(localized: "Built into macOS — nothing to download before first use.")
        }
    }
}

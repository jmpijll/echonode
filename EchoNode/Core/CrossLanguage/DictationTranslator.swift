@preconcurrency import Translation

/// M54 (Experimental): on-device cross-language translation via Apple's
/// `Translation` framework — "speak Dutch, insert English." Inserted
/// between the rule-pipeline cleanup and AI polish in
/// `DictationEnhancer.enhanceAndPolish`, deliberately *after* cleanup, not
/// before: filler words and disfluencies survive translation completely
/// untouched (confirmed live, `docs/M54-CROSS-LANGUAGE-REPORT.md`), so
/// translating raw ASR output would carry "um"/"uh" straight into the
/// target language instead of the cleanup pipeline removing them first.
///
/// Headless by design: `TranslationSession(installedSource:target:)`
/// works with zero SwiftUI involvement once a language pack is already
/// installed (confirmed live) — this type never touches SwiftUI. Only the
/// *first-time download* of a pack needs a SwiftUI anchor (Apple's own
/// `.translationTask` requirement), which lives entirely in
/// `CrossLanguagePreparationRow` instead — this type and that view never
/// need to know about each other beyond sharing the same source/target
/// codes.
@MainActor protocol DictationTranslating {
    func translate(_ text: String, from sourceCode: String, to targetCode: String) async -> String?
}

@MainActor final class DictationTranslator: DictationTranslating {
    /// Cached per (source, target) pair so a run of same-pair dictations
    /// reuses one session instead of re-paying its ~2.5s first-call
    /// warm-up every time (live-measured — see the M54 report's latency
    /// numbers). Recreated whenever the pair changes.
    private var session: TranslationSession?
    private var sessionPair: (source: String, target: String)?

    /// Translates `text` from `sourceCode` to `targetCode` — bare ISO
    /// 639-1 codes, the same ones `DictationLanguage.isoCode` already
    /// uses. A no-op (returns `text` unchanged, no framework call at all)
    /// when the codes match or `text` is empty — most dictations in a
    /// fixed-target-language setup never need translating at all.
    ///
    /// Never fails the dictation — ADR 0003's standing contract, same as
    /// vocabulary boosting and AI polish — but does say so: a missing
    /// language pack or a translation error returns `nil`, so the caller
    /// keeps the untranslated text *and* still knows it is in the source
    /// language rather than labelling it as the target.
    func translate(_ text: String, from sourceCode: String, to targetCode: String) async -> String? {
        guard sourceCode != targetCode, !text.isEmpty else { return text }
        let session = resolvedSession(source: sourceCode, target: targetCode)
        do {
            let response = try await session.translate(text)
            return response.targetText
        } catch {
            Log.ai.warning("Cross-language translation failed, using untranslated text: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    private func resolvedSession(source: String, target: String) -> TranslationSession {
        if let session, let sessionPair, sessionPair.source == source, sessionPair.target == target {
            return session
        }
        let newSession = TranslationSession(
            installedSource: Locale.Language(identifier: source),
            target: Locale.Language(identifier: target)
        )
        session = newSession
        sessionPair = (source, target)
        return newSession
    }
}

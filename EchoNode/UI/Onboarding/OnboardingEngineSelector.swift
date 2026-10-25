/// Applies the engine choice made in onboarding and starts its download
/// right away. The download runs in its own task, so leaving the step (or
/// closing the window) never cancels it — `ModelManager.prepare` joins an
/// already-running download for the same engine.
@MainActor struct OnboardingEngineSelector {
    let settings: SettingsStore
    let prepare: (TranscriptionEngineKind) async -> Void

    /// Picks `kind` and starts preparing it.
    @discardableResult
    func select(_ kind: TranscriptionEngineKind) -> Task<Void, Never>? {
        settings.transcriptionEngine = kind
        return startPreparing(kind)
    }

    /// Starts (or retries) the download. Engines with nothing to download
    /// are left alone.
    @discardableResult
    func startPreparing(_ kind: TranscriptionEngineKind) -> Task<Void, Never>? {
        guard !kind.supports(.noDownload) else { return nil }
        return Task { await prepare(kind) }
    }
}

/// Applies the engine choice made in onboarding and starts its download.
///
/// The selector outlives the step view, so leaving the step or closing the
/// window never cancels a pending start, and `ModelManager.prepare` joins an
/// already-running download for the same engine. Starts are debounced so
/// clicking through the choices doesn't leave several large models
/// downloading at once: only a selection the user stays on, or confirms with
/// Continue (`flushPending`), starts a download.
@MainActor final class OnboardingEngineSelector {
    let settings: SettingsStore
    private let prepare: (TranscriptionEngineKind) async -> Void
    private let settle: () async -> Void
    private var pending: Task<Void, Never>?

    init(
        settings: SettingsStore,
        settle: @escaping () async -> Void = { try? await Task.sleep(for: .seconds(1)) },
        prepare: @escaping (TranscriptionEngineKind) async -> Void
    ) {
        self.settings = settings
        self.settle = settle
        self.prepare = prepare
    }

    /// Picks `kind`, replacing any start still waiting on an earlier pick.
    @discardableResult
    func select(_ kind: TranscriptionEngineKind) -> Task<Void, Never>? {
        settings.transcriptionEngine = kind
        return scheduleStart(kind)
    }

    /// Starts `kind` once the choice has settled. Engines with nothing to
    /// download are left alone.
    @discardableResult
    func scheduleStart(_ kind: TranscriptionEngineKind) -> Task<Void, Never>? {
        pending?.cancel()
        pending = nil
        guard !kind.supports(.noDownload) else { return nil }
        let task = Task {
            await settle()
            guard !Task.isCancelled else { return }
            pending = nil
            await prepare(kind)
        }
        pending = task
        return task
    }

    /// Starts (or retries) `kind` right now, dropping any pending start.
    @discardableResult
    func startNow(_ kind: TranscriptionEngineKind) -> Task<Void, Never>? {
        pending?.cancel()
        pending = nil
        guard !kind.supports(.noDownload) else { return nil }
        return Task { await prepare(kind) }
    }

    /// Continue was pressed: don't wait out the debounce for the current pick.
    @discardableResult
    func flushPending() -> Task<Void, Never>? {
        guard pending != nil else { return nil }
        return startNow(settings.transcriptionEngine)
    }
}

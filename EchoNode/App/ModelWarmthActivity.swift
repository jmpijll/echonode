#if DEBUG
    import Foundation

    /// Disposable preferences and instrumented production keep-warm lifecycle.
    /// No live app domain, stores, permissions or composition root are used.
    @MainActor final class ModelWarmthActivity {
        let warmer: PolishKeepWarm
        private let suite = "com.jmpijll.EchoNode.model-warmth.\(UUID().uuidString)"
        private let defaults: UserDefaults

        init(
            enabled: Bool, polisher: FoundationModelsPolisher, state: AppState,
            onRefresh: (@MainActor @Sendable (ContinuousClock.Instant, Date) -> Void)? = nil
        ) {
            defaults = UserDefaults(suiteName: suite)!
            let settings = SettingsStore(defaults: defaults, hasCustomShortcut: { false }, connectedDevices: { [] })
            settings.keepPolishReady = enabled
            warmer = PolishKeepWarm(
                model: Model(polisher: polisher, onRefresh: onRefresh),
                settings: settings,
                isIdle: { state.phase == .idle }
            )
        }

        isolated deinit {
            warmer.stop()
            defaults.removePersistentDomain(forName: suite)
        }

        /// Only records scheduling time; it never substitutes for model work.
        private actor Model: PolishModelKeepingWarm {
            let polisher: FoundationModelsPolisher
            let onRefresh: (@MainActor @Sendable (ContinuousClock.Instant, Date) -> Void)?
            init(
                polisher: FoundationModelsPolisher,
                onRefresh: (@MainActor @Sendable (ContinuousClock.Instant, Date) -> Void)?
            ) {
                self.polisher = polisher
                self.onRefresh = onRefresh
            }

            nonisolated var isAvailable: Bool {
                polisher.isAvailable
            }

            @MainActor func observeAvailability(_ onChange: @escaping @Sendable () -> Void) {
                polisher.observeAvailability(onChange)
            }

            func refreshWarmSession(activityID: UUID) async {
                var load = [Double](repeating: 0, count: 3)
                _ = load.withUnsafeMutableBufferPointer { getloadavg($0.baseAddress, 3) }
                await ModelWarmthRun.emit("hint_loads=\(load)")
                await ModelWarmthRun.emitPowerState()
                let before = await polisher.latencyWarmRefreshCount
                let start = ContinuousClock.now
                let wall = Date.now
                await polisher.refreshWarmSession(activityID: activityID)
                guard await polisher.latencyWarmRefreshCount == before + 1 else {
                    await ModelWarmthRun.emit("keep_warm_ineligible reason=refresh_not_issued")
                    return
                }
                await onRefresh?(start, wall)
                let elapsed = start.duration(to: .now).components
                await ModelWarmthRun.emit("hint_seconds=\(Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18)")
            }

            func releaseWarmSession(activityID: UUID) async {
                await polisher.releaseWarmSession(activityID: activityID)
            }
        }
    }
#endif

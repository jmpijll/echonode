#if DEBUG
    import Foundation

    /// Disposable preferences and instrumented production keep-warm lifecycle.
    /// No live app domain, stores, permissions or composition root are used.
    @MainActor final class ModelWarmthActivity {
        let warmer: PolishKeepWarm
        private let suite = "com.jmpijll.EchoNode.model-warmth.\(UUID().uuidString)"
        private let defaults: UserDefaults

        init(enabled: Bool, polisher: FoundationModelsPolisher, state: AppState) {
            defaults = UserDefaults(suiteName: suite)!
            let settings = SettingsStore(defaults: defaults, hasCustomShortcut: { false }, connectedDevices: { [] })
            settings.keepPolishReady = enabled
            warmer = PolishKeepWarm(model: Model(polisher: polisher), settings: settings, isIdle: { state.phase == .idle })
        }

        isolated deinit {
            warmer.stop()
            defaults.removePersistentDomain(forName: suite)
        }

        /// Only records scheduling time; it never substitutes for model work.
        private actor Model: PolishModelKeepingWarm {
            let polisher: FoundationModelsPolisher
            init(polisher: FoundationModelsPolisher) {
                self.polisher = polisher
            }

            nonisolated var isAvailable: Bool {
                polisher.isAvailable
            }

            @MainActor func observeAvailability(_ onChange: @escaping @Sendable () -> Void) {
                polisher.observeAvailability(onChange)
            }

            func refreshWarmSession(activityID: UUID) async {
                var load = [Double](repeating: 0, count: 3)
                let count = load.withUnsafeMutableBufferPointer { getloadavg($0.baseAddress, 3) }
                await ModelWarmthRun.emit("hint_loads=\(load)")
                await ModelWarmthRun.emitPowerState()
                guard count == 3, load[0] < 3 else {
                    await polisher.releaseWarmSession(activityID: activityID)
                    await ModelWarmthRun.emit("keep_warm_ineligible loads=\(load)")
                    return
                }
                let start = ContinuousClock.now
                await polisher.refreshWarmSession(activityID: activityID)
                let elapsed = start.duration(to: .now).components
                await ModelWarmthRun.emit("hint_seconds=\(Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18)")
            }

            func releaseWarmSession(activityID: UUID) async {
                await polisher.releaseWarmSession(activityID: activityID)
            }
        }
    }
#endif

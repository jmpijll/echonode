extension SettingsStore {
    /// Engines to offer in the pickers (Settings → Speech Engine, onboarding,
    /// menu bar): every non-experimental engine, plus any experimental one
    /// that's revealed or currently selected (M47 — Nemotron is experimental).
    var selectableEngines: [TranscriptionEngineKind] {
        selectableEngines(including: nil)
    }

    /// Engines to offer in an app or site override picker: `selectableEngines`
    /// plus `current` when it is an experimental engine, so a pre-existing
    /// experimental override remains selectable even when the experimental
    /// switch is off.
    func selectableEngines(including current: TranscriptionEngineKind?) -> [TranscriptionEngineKind] {
        TranscriptionEngineKind.allCases.filter { kind in
            !kind.isExperimental || showExperimentalEngines || kind == transcriptionEngine || kind == current
        }
    }

    /// `selectableEngines` split into "best quality" (transcribes after you
    /// finish) and "live text" (streams) groups, in that order. Both groups
    /// are always present; shared by every picker surface (Settings → Speech
    /// Engine, onboarding, menu bar) so grouping and order stay consistent.
    var groupedSelectableEngines: [(isLive: Bool, engines: [TranscriptionEngineKind])] {
        let live = selectableEngines.filter(\.isStreaming)
        let quality = selectableEngines.filter { !$0.isStreaming }
        return [(false, quality), (true, live)]
    }
}

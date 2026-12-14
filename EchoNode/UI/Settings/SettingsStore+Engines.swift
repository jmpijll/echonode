extension SettingsStore {
    /// Engines to offer in the pickers (Settings → Speech Engine, onboarding,
    /// menu bar): every non-experimental engine, plus any experimental one
    /// that's revealed or currently selected (M47 — Nemotron is experimental).
    var selectableEngines: [TranscriptionEngineKind] {
        TranscriptionEngineKind.allCases.filter { kind in
            !kind.isExperimental || showExperimentalEngines || kind == transcriptionEngine
        }
    }

    /// Engines to offer in an app or site override picker: non-experimental
    /// engines (plus experimental engines when `showExperimentalEngines` is on),
    /// and `assigned` only when that row already holds an experimental override
    /// — never leaking a globally selected experimental engine into unrelated
    /// override rows.
    func overrideSelectableEngines(including assigned: TranscriptionEngineKind?) -> [TranscriptionEngineKind] {
        var engines = TranscriptionEngineKind.allCases.filter { !$0.isExperimental || showExperimentalEngines }
        if let assigned, !engines.contains(assigned) {
            engines.append(assigned)
        }
        return engines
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

/// The steps of first-run onboarding, in order.
nonisolated enum OnboardingStep: Int, CaseIterable {
    case welcome
    case microphone
    case accessibility
    case engine
    case hotkey
    /// The last step: a real dictation into a text field, so setup ends with
    /// the user having seen it work.
    case tryIt
}

/// Which onboarding steps to show and how to move between them. Permission
/// steps that are already granted are skipped, so someone reopening setup
/// (or a Mac that already granted both) is not walked through them again.
nonisolated struct OnboardingFlow {
    let microphoneGranted: Bool
    let accessibilityGranted: Bool

    func isSkipped(_ step: OnboardingStep) -> Bool {
        switch step {
        case .microphone: microphoneGranted
        case .accessibility: accessibilityGranted
        case .welcome, .engine, .hotkey, .tryIt: false
        }
    }

    func next(after step: OnboardingStep) -> OnboardingStep? {
        OnboardingStep.allCases.first { $0.rawValue > step.rawValue && !isSkipped($0) }
    }

    func previous(before step: OnboardingStep) -> OnboardingStep? {
        OnboardingStep.allCases.last { $0.rawValue < step.rawValue && !isSkipped($0) }
    }

    /// 0...1 position of `step` among the steps that will be shown. The
    /// current step always counts as shown, so granting a permission while
    /// its own step is open does not make the progress bar jump.
    func progress(at step: OnboardingStep) -> Double {
        let shown = OnboardingStep.allCases.filter { $0 == step || !isSkipped($0) }
        guard shown.count > 1, let index = shown.firstIndex(of: step) else { return 0 }
        return Double(index) / Double(shown.count - 1)
    }
}

/// A shortcut must be usable before the user moves on to the dictation trial.
nonisolated enum OnboardingShortcut {
    static func canContinue(fnEnabled: Bool, accessibilityGranted: Bool, customShortcut: String?) -> Bool {
        fnEnabled ? accessibilityGranted : customShortcut != nil
    }
}

/// What the "Try it" step tells the user to do, derived from the primary
/// shortcut they chose.
nonisolated enum TryItInstruction: Equatable {
    case hold(key: String)
    case pressTwice(key: String)
    case noShortcut

    /// `Fn` wins when enabled; otherwise the recorded custom shortcut.
    /// `hybrid` starts on a tap and stops on release after a hold, so
    /// "hold" is a correct instruction for it too.
    init(fnKeyEnabled: Bool, fnKeyMode: HotkeyMode, customShortcut: String?, customShortcutMode: HotkeyMode) {
        let key: String
        let mode: HotkeyMode
        if fnKeyEnabled {
            key = "Fn"
            mode = fnKeyMode
        } else if let customShortcut {
            key = customShortcut
            mode = customShortcutMode
        } else {
            self = .noShortcut
            return
        }
        self = mode == .toggle ? .pressTwice(key: key) : .hold(key: key)
    }
}

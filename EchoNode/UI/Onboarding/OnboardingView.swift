import KeyboardShortcuts
import SwiftUI

/// Multi-step onboarding window: welcome → microphone → accessibility →
/// Speech Engine → shortcut → try it. Permission steps already granted are
/// skipped (`OnboardingFlow`).
///
/// Shown automatically on first launch and re-openable from the menu bar —
/// local source builds are ad-hoc signed and lose TCC grants on every
/// rebuild, so this flow must always be one click away.
struct OnboardingView: View {
    @Environment(AppDependencies.self) private var dependencies
    @Environment(\.dismiss) private var dismiss

    @State private var step: OnboardingStep = .welcome
    @State private var customShortcut: String? = KeyboardShortcuts.getShortcut(for: .dictation)?.description

    private var flow: OnboardingFlow {
        OnboardingFlow(
            microphoneGranted: dependencies.permissions.microphone.isGranted,
            accessibilityGranted: dependencies.permissions.accessibility.isGranted
        )
    }

    private var canContinue: Bool {
        step != .hotkey || OnboardingShortcut.canContinue(
            fnEnabled: dependencies.settings.fnKeyEnabled,
            accessibilityGranted: dependencies.permissions.accessibility.isGranted,
            customShortcut: customShortcut
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch step {
                case .welcome: WelcomeStepView()
                case .microphone: MicrophoneStepView()
                case .accessibility: AccessibilityStepView()
                case .engine: engineStep
                case .languages: LanguagesStepView(settings: dependencies.settings)
                case .hotkey:
                    HotkeyStepView(
                        settings: dependencies.settings,
                        accessibilityGranted: dependencies.permissions.accessibility.isGranted,
                        customShortcut: $customShortcut
                    )
                case .tryIt: tryItStep
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .padding(24)

            Divider()
            navigationBar
                .padding(16)
        }
        .frame(width: 540, height: 600)
        .onAppear {
            dependencies.permissions.refresh()
            WindowActivation.activateNewestWindow()
        }
        .task {
            // Live status: poll while the window is open so granting a permission
            // in System Settings is reflected without any manual refresh.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                dependencies.permissions.refresh()
            }
        }
    }

    private var engineStep: some View {
        EngineStepView(
            selector: dependencies.engineSelector,
            status: { dependencies.modelManager.status[$0] ?? .notDownloaded }
        )
    }

    private var tryItStep: some View {
        let dictation = dependencies.dictation
        return TryItStepView(
            settings: dependencies.settings,
            customShortcut: customShortcut,
            phase: dependencies.appState.phase,
            engineStatus: dependencies.modelManager.status[dependencies.settings.transcriptionEngine],
            lastOutcome: dictation.lastOutcomeIsRecent ? dictation.lastOutcome?.statusDescription : nil,
            microphone: dependencies.permissions.microphone,
            accessibility: dependencies.permissions.accessibility,
            sink: dependencies.inProcessTextSink,
            retryEngine: { dependencies.engineSelector.startNow(dependencies.settings.transcriptionEngine) }
        )
    }

    private var navigationBar: some View {
        let flow = flow
        return HStack {
            if let previous = flow.previous(before: step) {
                Button("Back") { step = previous }
            }
            Spacer()
            ProgressView(value: flow.progress(at: step))
                .frame(width: 120)
            Spacer()
            if let next = flow.next(after: step) {
                Button("Continue") {
                    if step == .engine {
                        dependencies.engineSelector.flushPending()
                    }
                    step = next
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!canContinue)
            } else {
                Button("Finish") {
                    let showPointer = OnboardingPointerPolicy.shouldShow(
                        hasCompletedOnboarding: dependencies.settings.hasCompletedOnboarding
                    )
                    let shortcut = dependencies.settings.fnKeyEnabled ? "Fn" : (customShortcut ?? "Fn")
                    if showPointer {
                        dependencies.settings.onboardingPointerPending = true
                    }
                    dependencies.settings.hasCompletedOnboarding = true
                    dismiss()
                    if showPointer {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                            OnboardingPointer.presentPending(settings: dependencies.settings, shortcut: shortcut)
                        }
                    }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
    }
}

#if DEBUG
    extension OnboardingView {
        /// Opens on a given step; the screenshot run photographs each one.
        init(initialStep: OnboardingStep) {
            self.init()
            _step = State(initialValue: initialStep)
        }
    }
#endif

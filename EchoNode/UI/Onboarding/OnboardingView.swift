import SwiftUI

/// The steps of first-launch onboarding, in order.
nonisolated enum OnboardingStep: Int, CaseIterable {
    case welcome
    case microphone
    case accessibility
    /// M32 — lets a first-time user see the engine tradeoffs and pick a
    /// default before finishing setup, instead of silently defaulting to
    /// Parakeet and only discovering the choice exists in Settings later.
    case engine
    case done

    var next: OnboardingStep? {
        OnboardingStep(rawValue: rawValue + 1)
    }

    var previous: OnboardingStep? {
        OnboardingStep(rawValue: rawValue - 1)
    }
}

/// Multi-step onboarding window: welcome → microphone → accessibility → engine → done.
///
/// Shown automatically on first launch and re-openable from the menu bar —
/// local source builds are ad-hoc signed and lose TCC grants on every
/// rebuild, so this flow must always be one click away.
struct OnboardingView: View {
    @Environment(AppDependencies.self) private var dependencies
    @Environment(\.dismiss) private var dismiss

    @State private var step: OnboardingStep = .welcome

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch step {
                case .welcome: WelcomeStepView()
                case .microphone: MicrophoneStepView()
                case .accessibility: AccessibilityStepView()
                case .engine: EngineStepView()
                case .done: DoneStepView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(24)

            Divider()
            navigationBar
                .padding(16)
        }
        // Height grew from 420 to 500 for the M32 engine step's four rows —
        // `EngineStepView`'s own `ScrollView` is the real safety net against
        // truncation, but the extra height means most of it is visible
        // without scrolling on a normal display.
        .frame(width: 520, height: 500)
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

    private var navigationBar: some View {
        HStack {
            if let previous = step.previous {
                Button("Back") { step = previous }
            }
            Spacer()
            ProgressView(value: Double(step.rawValue), total: Double(OnboardingStep.allCases.count - 1))
                .frame(width: 120)
            Spacer()
            if let next = step.next {
                Button("Continue") { step = next }
                    .keyboardShortcut(.defaultAction)
            } else {
                Button("Finish") {
                    dependencies.settings.hasCompletedOnboarding = true
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
    }
}

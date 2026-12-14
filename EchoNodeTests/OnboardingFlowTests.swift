@testable import EchoNode
import Testing

struct OnboardingFlowTests {
    @Test func commonLanguagesPutSystemFirstWithoutDuplicates() {
        #expect(OnboardingLanguages.common(systemCode: "nl") == ["nl", "en", "de", "fr", "es"])
        #expect(OnboardingLanguages.common(systemCode: "it") == ["it", "en", "nl", "de", "fr", "es"])
        #expect(OnboardingLanguages.common(systemCode: nil) == ["en", "nl", "de", "fr", "es"])
    }

    @Test func allLanguagesKeepCommonFirstAndIncludeRemainingChoicesOnce() {
        let all = OnboardingLanguages.all(systemCode: "nl", available: ["en", "it", "nl", "de", "sv"])
        #expect(all == ["nl", "en", "de", "fr", "es", "it", "sv"])
    }

    @Test func preselectsSystemLanguageAndEnglish() {
        #expect(OnboardingLanguages.preselected(systemCode: "nl") == ["nl", "en"])
        #expect(OnboardingLanguages.preselected(systemCode: "en") == ["en"])
        #expect(OnboardingLanguages.preselected(systemCode: nil) == ["en"])
    }

    @Test(arguments: ["ja", "zh", "ko", "ar"])
    func unsupportedSystemLanguageCodesAreFilteredOut(code: String) {
        let available = DictationLanguage.selectable.compactMap(\.isoCode)

        #expect(OnboardingLanguages.common(systemCode: code) == ["en", "nl", "de", "fr", "es"])
        #expect(OnboardingLanguages.preselected(systemCode: code) == ["en"])
        let all = OnboardingLanguages.all(systemCode: code, available: available)
        #expect(!all.contains(code))
        #expect(all.count == available.count)
    }

    @Test func pointerOnlyShowsWhenFinishingFirstOnboarding() {
        #expect(OnboardingPointerPolicy.shouldShow(hasCompletedOnboarding: false))
        #expect(!OnboardingPointerPolicy.shouldShow(hasCompletedOnboarding: true))
    }

    @Test func shortcutRequiresAccessibilityForFnOrARecordedCustomShortcut() {
        #expect(!OnboardingShortcut.canContinue(fnEnabled: true, accessibilityGranted: false, customShortcut: nil))
        #expect(!OnboardingShortcut.canContinue(fnEnabled: true, accessibilityGranted: false, customShortcut: "⌥Space"))
        #expect(OnboardingShortcut.canContinue(fnEnabled: true, accessibilityGranted: true, customShortcut: nil))
        #expect(!OnboardingShortcut.canContinue(fnEnabled: false, accessibilityGranted: true, customShortcut: nil))
        #expect(OnboardingShortcut.canContinue(fnEnabled: false, accessibilityGranted: false, customShortcut: "⌥Space"))
    }

    private func flow(mic: Bool, accessibility: Bool) -> OnboardingFlow {
        OnboardingFlow(microphoneGranted: mic, accessibilityGranted: accessibility)
    }

    @Test func nothingGrantedWalksEveryStepInOrder() {
        let flow = flow(mic: false, accessibility: false)
        var visited: [OnboardingStep] = [.welcome]
        var current = OnboardingStep.welcome
        while let next = flow.next(after: current) {
            visited.append(next)
            current = next
        }
        #expect(visited == OnboardingStep.allCases)
    }

    @Test func grantedPermissionStepsAreSkippedForward() {
        let flow = flow(mic: true, accessibility: true)
        #expect(flow.next(after: .welcome) == .engine)
        #expect(flow.next(after: .engine) == .languages)
        #expect(flow.next(after: .languages) == .hotkey)
        #expect(flow.next(after: .hotkey) == .tryIt)
        #expect(flow.next(after: .tryIt) == nil)
    }

    @Test func grantedPermissionStepsAreSkippedBackward() {
        let flow = flow(mic: true, accessibility: false)
        #expect(flow.previous(before: .engine) == .accessibility)
        #expect(flow.previous(before: .accessibility) == .welcome)
        #expect(flow.previous(before: .welcome) == nil)
    }

    @Test func onlyTheMissingPermissionStepRemains() {
        let flow = flow(mic: false, accessibility: true)
        #expect(flow.next(after: .welcome) == .microphone)
        #expect(flow.next(after: .microphone) == .engine)
    }

    @Test func progressSpansTheShownSteps() {
        let flow = flow(mic: true, accessibility: true)
        #expect(flow.progress(at: .welcome) == 0)
        #expect(flow.progress(at: .tryIt) == 1)
        #expect(flow.progress(at: .engine) > 0)
        #expect(flow.progress(at: .engine) < flow.progress(at: .hotkey))
    }

    @Test func currentGrantedStepStillCountsAsShown() {
        // Granting microphone access while its step is open must not shrink the bar under the user.
        let flow = flow(mic: true, accessibility: false)
        let shownCount = 7.0 // welcome, microphone (current), accessibility, engine, languages, hotkey, tryIt
        #expect(flow.progress(at: .microphone) == 1 / (shownCount - 1))
    }

    @Test func holdInstructionForFnInHoldOrHybridMode() {
        for mode in [HotkeyMode.pushToTalk, .hybrid] {
            let instruction = TryItInstruction(
                fnKeyEnabled: true, fnKeyMode: mode, customShortcut: nil, customShortcutMode: .toggle
            )
            #expect(instruction == .hold(key: "Fn"))
        }
    }

    @Test func toggleModeAsksForTwoPresses() {
        let instruction = TryItInstruction(
            fnKeyEnabled: true, fnKeyMode: .toggle, customShortcut: nil, customShortcutMode: .pushToTalk
        )
        #expect(instruction == .pressTwice(key: "Fn"))
    }

    @Test func customShortcutIsUsedWhenFnIsOff() {
        let instruction = TryItInstruction(
            fnKeyEnabled: false, fnKeyMode: .toggle, customShortcut: "⌥Space", customShortcutMode: .pushToTalk
        )
        #expect(instruction == .hold(key: "⌥Space"))
    }

    @Test func noShortcutWhenFnIsOffAndNothingRecorded() {
        let instruction = TryItInstruction(
            fnKeyEnabled: false, fnKeyMode: .pushToTalk, customShortcut: nil, customShortcutMode: .pushToTalk
        )
        #expect(instruction == .noShortcut)
    }
}

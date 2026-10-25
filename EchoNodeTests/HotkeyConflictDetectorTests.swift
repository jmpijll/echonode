@testable import EchoNode
import KeyboardShortcuts
import Testing

struct HotkeyConflictDetectorTests {
    private let optionD = KeyboardShortcuts.Shortcut(.d, modifiers: [.option])
    private let optionS = KeyboardShortcuts.Shortcut(.s, modifiers: [.option])
    private let commandD = KeyboardShortcuts.Shortcut(.d, modifiers: [.command])

    @Test func distinctCombinationsDoNotConflict() {
        let assignments: [ShortcutPurpose: KeyboardShortcuts.Shortcut] = [
            .dictation: optionD, .commandMode: optionS, .scratchpad: commandD
        ]
        for purpose in ShortcutPurpose.allCases {
            #expect(HotkeyConflictDetector.conflicts(for: purpose, in: assignments).isEmpty)
        }
    }

    @Test func aSharedCombinationIsReportedFromBothSides() {
        let assignments: [ShortcutPurpose: KeyboardShortcuts.Shortcut] = [.dictation: optionD, .commandMode: optionD]
        #expect(HotkeyConflictDetector.conflicts(for: .dictation, in: assignments) == [.commandMode])
        #expect(HotkeyConflictDetector.conflicts(for: .commandMode, in: assignments) == [.dictation])
        #expect(HotkeyConflictDetector.conflicts(for: .scratchpad, in: assignments).isEmpty)
    }

    @Test func allThreeOnOneCombinationConflictWithEachOther() {
        let assignments: [ShortcutPurpose: KeyboardShortcuts.Shortcut] = [
            .dictation: optionD, .commandMode: optionD, .scratchpad: optionD
        ]
        #expect(HotkeyConflictDetector.conflicts(for: .commandMode, in: assignments) == [.dictation, .scratchpad])
    }

    @Test func sameKeyWithDifferentModifiersIsNotAConflict() {
        let assignments: [ShortcutPurpose: KeyboardShortcuts.Shortcut] = [.dictation: optionD, .scratchpad: commandD]
        #expect(HotkeyConflictDetector.conflicts(for: .dictation, in: assignments).isEmpty)
    }

    @Test func anUnboundShortcutNeverConflicts() {
        let assignments: [ShortcutPurpose: KeyboardShortcuts.Shortcut] = [.dictation: optionD]
        #expect(HotkeyConflictDetector.conflicts(for: .commandMode, in: assignments).isEmpty)
        #expect(HotkeyConflictDetector.conflicts(for: .dictation, in: [:]).isEmpty)
    }

    // MARK: - Primary shortcut for an existing setup

    @Test func primaryDefaultsToFnForANewUser() {
        #expect(HotkeySource.initialPrimary(fnEnabled: true, customShortcutSet: false, mouseButtonEnabled: false) == .fnKey)
        #expect(HotkeySource.initialPrimary(fnEnabled: false, customShortcutSet: false, mouseButtonEnabled: false) == .fnKey)
    }

    @Test func primaryFollowsTheFirstSourceAlreadyInUse() {
        #expect(HotkeySource.initialPrimary(fnEnabled: true, customShortcutSet: true, mouseButtonEnabled: true) == .fnKey)
        #expect(HotkeySource.initialPrimary(fnEnabled: false, customShortcutSet: true, mouseButtonEnabled: true) == .keyboardShortcut)
        #expect(HotkeySource.initialPrimary(fnEnabled: false, customShortcutSet: false, mouseButtonEnabled: true) == .mouseButton)
    }
}

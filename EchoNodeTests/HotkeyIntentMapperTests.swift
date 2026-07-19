@testable import EchoNode
import Testing

struct HotkeyIntentMapperTests {
    // MARK: - Push to talk

    @Test func pushToTalkBeginsOnDownWhenIdle() {
        #expect(HotkeyIntentMapper.intent(for: .down, mode: .pushToTalk, isDictating: false) == .begin)
    }

    @Test func pushToTalkEndsOnUpWhileDictating() {
        #expect(HotkeyIntentMapper.intent(for: .up, mode: .pushToTalk, isDictating: true) == .end)
    }

    @Test func pushToTalkIgnoresRepeatedDownWhileDictating() {
        #expect(HotkeyIntentMapper.intent(for: .down, mode: .pushToTalk, isDictating: true) == nil)
    }

    @Test func pushToTalkIgnoresStrayUpWhenIdle() {
        // Happens when the key was pressed before recording could start
        // (e.g. permission missing) or after an abort.
        #expect(HotkeyIntentMapper.intent(for: .up, mode: .pushToTalk, isDictating: false) == nil)
    }

    // MARK: - Toggle

    @Test func toggleBeginsOnDownWhenIdle() {
        #expect(HotkeyIntentMapper.intent(for: .down, mode: .toggle, isDictating: false) == .begin)
    }

    @Test func toggleEndsOnDownWhileDictating() {
        #expect(HotkeyIntentMapper.intent(for: .down, mode: .toggle, isDictating: true) == .end)
    }

    @Test func toggleIgnoresUpEdges() {
        #expect(HotkeyIntentMapper.intent(for: .up, mode: .toggle, isDictating: false) == nil)
        #expect(HotkeyIntentMapper.intent(for: .up, mode: .toggle, isDictating: true) == nil)
    }

    // MARK: - Hybrid (M32)

    @Test func hybridBeginsOnDownWhenIdle() {
        #expect(HotkeyIntentMapper.intent(for: .down, mode: .hybrid, isDictating: false) == .begin)
    }

    @Test func hybridEndsOnDownWhileDictating() {
        // A second tap after a brief-press left it running (see
        // hybridBriefReleaseLeavesItRunning) flips it off, same as toggle.
        #expect(HotkeyIntentMapper.intent(for: .down, mode: .hybrid, isDictating: true) == .end)
    }

    @Test func hybridEndsOnLongHoldRelease() {
        let intent = HotkeyIntentMapper.intent(
            for: .up,
            mode: .hybrid,
            isDictating: true,
            heldDuration: HotkeyIntentMapper.hybridHoldThreshold
        )
        #expect(intent == .end)
    }

    @Test func hybridBriefReleaseLeavesItRunning() {
        let intent = HotkeyIntentMapper.intent(
            for: .up,
            mode: .hybrid,
            isDictating: true,
            heldDuration: HotkeyIntentMapper.hybridHoldThreshold - 0.1
        )
        #expect(intent == nil)
    }

    @Test func hybridIgnoresUpWhenIdle() {
        // A long-held key that was never idle-begun (e.g. permission missing).
        #expect(HotkeyIntentMapper.intent(for: .up, mode: .hybrid, isDictating: false, heldDuration: 10) == nil)
    }
}

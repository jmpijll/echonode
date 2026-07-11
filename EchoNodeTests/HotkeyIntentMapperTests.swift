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
}

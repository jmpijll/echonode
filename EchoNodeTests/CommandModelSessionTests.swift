@testable import EchoNode
import Testing

struct CommandModelSessionTests {
    @Test func aFreshProcessCanPrepareItsFirstCommand() {
        #expect(CommandModelSession.shouldPrewarm(lastResponseAt: nil, now: ContinuousClock.now))
    }

    @Test func completedResponseSkipsRepeatedWarmPreparationUntilIdle() {
        let completedAt = ContinuousClock.now
        #expect(!CommandModelSession.shouldPrewarm(lastResponseAt: completedAt, now: completedAt))
        #expect(!CommandModelSession.shouldPrewarm(lastResponseAt: completedAt, now: completedAt.advanced(by: .milliseconds(9900))))
        #expect(CommandModelSession.shouldPrewarm(lastResponseAt: completedAt, now: completedAt.advanced(by: .seconds(10))))
        #expect(CommandModelSession.shouldPrewarm(lastResponseAt: completedAt, now: completedAt.advanced(by: .seconds(120))))
    }
}

import ApplicationServices
@testable import EchoNode
import Foundation
import Testing

@MainActor struct AccessibilityRequestTests {
    @Test func securityQueriesShareOneBudgetAndDoNotMultiplyAStall() {
        var now = ContinuousClock.now
        var timeouts: [Float] = []
        var requests: [String] = []
        let request = AccessibilityRequest(element: AXUIElementCreateSystemWide(), now: { now }) { _, timeout in
            timeouts.append(timeout)
            return .success
        }
        let verdict = SecureFieldClassifier.verdict { attribute in
            var value: CFTypeRef?
            let error = request.perform {
                requests.append(attribute)
                now = now.advanced(by: .milliseconds(100))
                value = "AXTextField" as CFString
                return .success
            }
            return (error, value)
        }
        #expect(verdict == .unknown)
        #expect(requests == [kAXRoleAttribute])
        #expect(timeouts.count == 2)
        #expect(abs(timeouts[0] - 0.1) < 0.001)
        #expect(timeouts[1] == 0, "The local timeout is restored, including after an exhausted operation")
    }

    @Test func aSecondMessageGetsOnlyTheTimeRemainingAndFailureStillResetsTheTimeout() {
        var now = ContinuousClock.now
        var timeouts: [Float] = []
        let request = AccessibilityRequest(element: AXUIElementCreateSystemWide(), now: { now }) { _, timeout in
            timeouts.append(timeout)
            return .success
        }
        #expect(request.perform { now = now.advanced(by: .milliseconds(80))
            return .success
        } == .success)
        #expect(request.perform { .cannotComplete } == .cannotComplete)
        #expect(timeouts.count == 4)
        #expect(abs(timeouts[2] - 0.02) < 0.001)
        #expect(timeouts.last == 0)
    }

    @Test func aTimeoutConfigurationFailureCannotIssueTheWrite() {
        var writes = 0
        let request = AccessibilityRequest(element: AXUIElementCreateSystemWide(), configure: { _, _ in .invalidUIElement })
        #expect(request.perform { writes += 1
            return .success
        } == .invalidUIElement)
        #expect(writes == 0)
    }

    @Test func commandSelectionReadsCanRetainThePlatformDefaultWithoutChangingGlobalTimeouts() {
        var timeouts = 0
        var requests = 0
        let request = AccessibilityRequest(
            element: AXUIElementCreateSystemWide(),
            timeout: nil,
            configure: { _, _ in timeouts += 1
                return .success
            }
        )
        #expect(request.perform { requests += 1
            return .success
        } == .success)
        #expect(requests == 1)
        #expect(timeouts == 0)
    }

    @Test func setterGetsItsOwnTwoSecondsAfterTheCapabilityQuery() {
        var now = ContinuousClock.now
        var timeouts: [Float] = []
        let result = AccessibilityRequest.attemptWrite(
            element: AXUIElementCreateSystemWide(), now: { now },
            configure: { _, timeout in timeouts.append(timeout)
                return .success
            },
            isSettable: { settable in
                now = now.advanced(by: .milliseconds(1500))
                settable = true
                return .success
            }, set: {
                now = now.advanced(by: .milliseconds(1500))
                return .success
            }
        )
        #expect(result == .inserted)
        #expect(timeouts.count == 4)
        #expect(abs(timeouts[0] - 2) < 0.001)
        #expect(abs(timeouts[2] - 2) < 0.001, "The setter cannot inherit the query's remaining time")
        #expect(timeouts.last == 0)
    }

    @Test func fastCannotCompleteFallsBackButATimeoutRemainsUncertain() {
        let cases: [(Duration, AccessibilityWriteResult)] = [
            (.milliseconds(10), .unavailable), (.milliseconds(1950), .uncertain), (.seconds(2), .uncertain)
        ]
        for (elapsed, expected) in cases {
            var now = ContinuousClock.now
            let result = AccessibilityRequest.attemptWrite(
                element: AXUIElementCreateSystemWide(), now: { now }, configure: { _, _ in .success },
                isSettable: { settable in settable = true
                    now = now.advanced(by: .milliseconds(1500))
                    return .success
                },
                set: { now = now.advanced(by: elapsed)
                    return .cannotComplete
                }
            )
            #expect(result == expected)
        }
    }
}

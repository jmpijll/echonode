@testable import ModelWatch
import XCTest

final class StreamingTraceTests: XCTestCase {
    func testFinalUpdateCountsAsADisplayedRewrite() {
        let display = PartialProbe()
        display.receive("hello")
        display.receive("hello world")
        display.receive("hello there")
        display.receive("hello", final: true)
        let trace = display.trace(finishSeconds: 0.03)
        XCTAssertEqual(trace.callbacks, 3)
        XCTAssertEqual(trace.rewrites, 2)
        XCTAssertEqual(trace.liveRewrites, 1)
        XCTAssertEqual(trace.finalRemovedCharacters, 6)
        XCTAssertEqual(trace.removedCharacters, 11)
        XCTAssertEqual(trace.maximumRemovedCharacters, 6)
    }

    func testAppendingUnicodeTextDoesNotCountAsARewrite() {
        let display = PartialProbe()
        display.receive("Hé 👋")
        display.receive("Hé 👋.", final: true)
        XCTAssertEqual(display.trace(finishSeconds: 0).rewrites, 0)
    }

    func testReplayBacklogCanDrainWhileCaptureContinues() {
        let display = PartialProbe()
        display.recordWork(seconds: 0.6, audioSeconds: 0.16)
        display.recordWork(seconds: 0.02, audioSeconds: 0.32)
        XCTAssertEqual(display.trace(finishSeconds: 0.03).estimatedReleaseSeconds, 0.49, accuracy: 0.0001)
        display.recordWork(seconds: 0.02, audioSeconds: 1.2)
        XCTAssertEqual(display.trace(finishSeconds: 0.03).estimatedReleaseSeconds, 0.05, accuracy: 0.0001)
    }

    func testReplayOnLastBufferIsIncludedAfterRelease() {
        let display = PartialProbe()
        display.recordWork(seconds: 0.02, audioSeconds: 0.16)
        display.recordWork(seconds: 0.6, audioSeconds: 0.32)
        XCTAssertEqual(display.trace(finishSeconds: 0.03).estimatedReleaseSeconds, 0.63, accuracy: 0.0001)
    }
}

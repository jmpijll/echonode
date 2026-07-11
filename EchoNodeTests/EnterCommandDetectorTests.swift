@testable import EchoNode
import Testing

struct EnterCommandDetectorTests {
    @Test func detectsAndStripsPressEnter() {
        let result = EnterCommandDetector.extract(from: "Dear team press enter")
        #expect(result.shouldPressEnter)
        #expect(result.text == "Dear team")
    }

    @Test func detectsPressReturnToo() {
        let result = EnterCommandDetector.extract(from: "That's all press return")
        #expect(result.shouldPressEnter)
        #expect(result.text == "That's all")
    }

    @Test func isCaseInsensitive() {
        let result = EnterCommandDetector.extract(from: "Done Press Enter")
        #expect(result.shouldPressEnter)
        #expect(result.text == "Done")
    }

    @Test func textWithoutTheCommandIsUnaffected() {
        let result = EnterCommandDetector.extract(from: "Hello world")
        #expect(!result.shouldPressEnter)
        #expect(result.text == "Hello world")
    }
}

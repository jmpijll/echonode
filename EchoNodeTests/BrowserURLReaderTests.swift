@testable import EchoNode
import Testing

/// `currentURL(forBundleID:)` itself needs a real browser + a real
/// Automation permission grant to exercise meaningfully, so — like
/// `AudioCaptureService`/`AudioTapProcessor` elsewhere in this codebase —
/// it's deliberately not unit-tested here. What's pure and worth locking in
/// is the known-browser lookup table itself, which is exactly what decides
/// whether the Settings UI offers site rules for a given app at all.
struct BrowserURLReaderTests {
    @Test func recognizesSafariAndChrome() {
        #expect(BrowserURLReader.isKnownBrowser("com.apple.Safari"))
        #expect(BrowserURLReader.isKnownBrowser("com.google.Chrome"))
    }

    @Test func doesNotRecognizeFirefox() {
        // Confirmed empirically (not just from docs): Firefox errors out on
        // both "current tab" and "active tab" AppleScript phrasings.
        #expect(!BrowserURLReader.isKnownBrowser("org.mozilla.firefox"))
    }

    @Test func doesNotRecognizeNonBrowserApps() {
        #expect(!BrowserURLReader.isKnownBrowser("com.apple.TextEdit"))
    }

    @Test func nilBundleIDIsNotAKnownBrowser() {
        #expect(!BrowserURLReader.isKnownBrowser(nil))
    }
}

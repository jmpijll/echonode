import Foundation

/// Reads the frontmost tab's URL from a small, known set of AppleScript-
/// scriptable browsers — the mechanism per-URL overrides need to know
/// *which* site is open, not just which app.
///
/// **Empirically verified on this machine** (real Safari/Chrome, real tabs,
/// including a multi-tab window to confirm the active tab specifically is
/// read, not just the first one):
/// `tell application id "<bundleID>" to return URL of current tab of front window`
/// works for Safari; the Chromium family (Chrome, and by documented
/// convention every other Chromium-based browser sharing its scripting
/// dictionary) uses `active tab` instead of `current tab`, same otherwise.
/// **Firefox does not support this at all** — confirmed empirically, both
/// phrasings error out (`-1728`, "can't get object") — this is a permanent
/// gap, not a bug to fix; Firefox has never exposed tab URLs to AppleScript.
nonisolated enum BrowserURLReader {
    private enum Dialect {
        case safari
        case chromium
    }

    /// Only browsers actually confirmed (Safari, Chrome) or documented
    /// (the rest of the Chromium family, which shares Chrome's scripting
    /// dictionary) to answer this AppleScript. Not exhaustive by design —
    /// an app not in this list simply has no per-URL overrides available,
    /// exactly like Firefox.
    private static let knownBrowsers: [String: Dialect] = [
        "com.apple.Safari": .safari,
        "com.google.Chrome": .chromium,
        "com.google.Chrome.canary": .chromium,
        "com.brave.Browser": .chromium,
        "com.microsoft.edgemac": .chromium,
        "com.vivaldi.Vivaldi": .chromium,
        "com.operasoftware.Opera": .chromium,
        "company.thebrowser.Browser": .chromium // Arc
    ]

    static func isKnownBrowser(_ bundleID: String?) -> Bool {
        guard let bundleID else { return false }
        return knownBrowsers[bundleID] != nil
    }

    /// `nil` whenever a URL genuinely isn't available: `bundleID` isn't a
    /// recognized browser, the browser has no window open, or the script
    /// fails for any reason (Automation permission not yet granted, the
    /// browser is unresponsive, etc.). Every failure degrades to "no URL,"
    /// same as `FocusedAXElement` degrading to `nil` on any AX failure —
    /// never a crash, never a stale value.
    static func currentURL(forBundleID bundleID: String?) -> String? {
        guard let bundleID, let dialect = knownBrowsers[bundleID] else { return nil }
        let tabProperty = switch dialect {
        case .safari: "current tab"
        case .chromium: "active tab"
        }
        let script = """
        with timeout of 1 second
            tell application id "\(bundleID)" to return URL of \(tabProperty) of front window
        end timeout
        """
        guard let appleScript = NSAppleScript(source: script) else { return nil }
        var error: NSDictionary?
        let result = appleScript.executeAndReturnError(&error)
        if let error {
            Log.app.info("BrowserURLReader: no URL from \(bundleID, privacy: .public): \(error.description, privacy: .public)")
            return nil
        }
        return result.stringValue
    }
}

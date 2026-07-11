/// Pure per-app strategy selection (ADR 0004): which insertion methods to
/// try, in order, for the frontmost app's bundle identifier.
nonisolated enum InsertionStrategySelector {
    /// Bundle IDs where Accessibility insertion is known to be unreliable —
    /// go straight to clipboard paste. Empty for v1; add entries here as
    /// specific apps are found (via manual testing) that need it.
    static let pasteOnlyBundleIDs: Set<String> = []

    static func strategies(
        forBundleID bundleID: String?,
        pasteOnlyBundleIDs: Set<String> = pasteOnlyBundleIDs
    ) -> [InsertionMethod] {
        if let bundleID, pasteOnlyBundleIDs.contains(bundleID) {
            return [.clipboardPaste]
        }
        return [.accessibility, .clipboardPaste]
    }
}

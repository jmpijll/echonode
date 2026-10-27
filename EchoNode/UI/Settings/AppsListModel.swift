import Foundation

/// What the Apps pane's detail panel is showing: the per-category tone
/// defaults, or one app's settings.
nonisolated enum AppsPaneSelection: Hashable {
    case toneDefaults
    case app(String)
}

nonisolated struct AppListEntry: Identifiable, Hashable {
    let bundleID: String
    let name: String

    var id: String {
        bundleID
    }
}

/// Order and selection rules for the Apps pane's list, kept apart from the
/// view so they can be tested.
nonisolated enum AppsListModel {
    /// Sorted the way Finder sorts names ("App 2" before "App 10", case and
    /// diacritics ignored); the bundle ID breaks ties between same-named apps
    /// so the order never flickers.
    static func entries(bundleIDs: [String], name: (String) -> String) -> [AppListEntry] {
        bundleIDs
            .map { AppListEntry(bundleID: $0, name: name($0)) }
            .sorted { lhs, rhs in
                switch lhs.name.localizedStandardCompare(rhs.name) {
                case .orderedAscending: true
                case .orderedDescending: false
                case .orderedSame: lhs.bundleID < rhs.bundleID
                }
            }
    }

    /// The selection to show: the requested one if it still exists, otherwise
    /// the first app, otherwise nothing (the empty state).
    static func resolved(_ selection: AppsPaneSelection?, in entries: [AppListEntry]) -> AppsPaneSelection? {
        switch selection {
        case .toneDefaults:
            .toneDefaults
        case let .app(bundleID) where entries.contains { $0.bundleID == bundleID }:
            .app(bundleID)
        default:
            entries.first.map { .app($0.bundleID) }
        }
    }

    /// After removing `bundleID`, select the app that slides into its place,
    /// or the one before it when it was last; nothing when it was the only one.
    static func selection(afterRemoving bundleID: String, from entries: [AppListEntry]) -> AppsPaneSelection? {
        guard let index = entries.firstIndex(where: { $0.bundleID == bundleID }) else {
            return resolved(nil, in: entries)
        }
        var remaining = entries
        remaining.remove(at: index)
        guard !remaining.isEmpty else { return nil }
        return .app(remaining[min(index, remaining.count - 1)].bundleID)
    }
}

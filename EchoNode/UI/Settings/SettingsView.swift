import SwiftData
import SwiftUI

/// The Settings panes, in sidebar order. Persisted by raw value so the window
/// reopens on the pane last used; menu bar actions like "History…" select one
/// directly.
nonisolated enum SettingsTab: String, Hashable, CaseIterable {
    case general, dictation, cleanup, words, apps, library

    /// The pane saved under `rawValue`, including the one from before Text was
    /// split into Cleanup and Words (every control that was in it now lives in
    /// one of the two; Cleanup is the first).
    init?(savedValue rawValue: String) {
        self.init(rawValue: rawValue == "text" ? Self.cleanup.rawValue : rawValue)
    }

    /// Raw literal shared by both `title` (wrapped for display) and the
    /// sidebar search index (resolved via `String(localized:)`) — a single
    /// source so the two can never drift apart.
    var rawTitle: String {
        switch self {
        case .general: "General"
        case .dictation: "Dictation"
        case .cleanup: "Cleanup"
        case .words: "Words"
        case .apps: "Apps"
        case .library: "Library"
        }
    }

    var title: LocalizedStringKey {
        LocalizedStringKey(rawTitle)
    }

    var systemImage: String {
        switch self {
        case .general: "gearshape"
        case .dictation: "mic"
        case .cleanup: "wand.and.stars"
        case .words: "character.book.closed"
        case .apps: "app.badge"
        case .library: "clock.arrow.circlepath"
        }
    }

    /// Colored icon-tile tint, matching System Settings' own per-row colored
    /// squares; purely cosmetic.
    var tint: Color {
        switch self {
        case .general: .gray
        case .dictation: .red
        case .cleanup: .purple
        case .words: .indigo
        case .apps: .cyan
        case .library: .brown
        }
    }
}

/// One sidebar row's icon: a colored rounded-square tile behind the SF
/// Symbol — matches System Settings' own row style. `Tab`'s built-in label
/// doesn't support per-row tinting, and `TabView`'s `.sidebarAdaptable` style
/// ignores `.navigationSplitViewColumnWidth`, so the sidebar is a plain
/// `List` inside a hand-built `NavigationSplitView`.
private struct SettingsSidebarIcon: View {
    let tab: SettingsTab

    var body: some View {
        RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(tab.tint.gradient)
            .frame(width: 24, height: 24)
            .overlay {
                Image(systemName: tab.systemImage)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white)
            }
    }
}

/// Settings window (SwiftUI `Settings` scene): a native, non-collapsible
/// sidebar with inline search over six panes. Each pane's content lives in
/// its own file alongside this one.
struct SettingsView: View {
    @Environment(AppDependencies.self) private var dependencies
    @State private var searchQuery = ""
    @State private var installedApps: [InstalledApplication] = InstalledApplicationDirectory.cachedAll()
    @Query private var appOverrides: [AppOverride]

    /// A single static window size — a per-pane height would resize (and
    /// visibly stutter) the window on every switch. Panes taller than this
    /// scroll inside their own `Form`.
    private static let windowSize = CGSize(width: 800, height: 640)

    static let searchIndex: [SearchableSetting] = SettingsSearchIndex.entries

    /// `List(selection:)` needs an optional binding; the underlying
    /// `selectedSettingsTab` stays non-optional (menu bar shortcuts like
    /// "Open History" assign it directly) — a `nil` write from the list
    /// (no row selected) is simply ignored, keeping whatever was selected.
    private var selection: Binding<SettingsTab?> {
        Binding(
            get: { dependencies.selectedSettingsTab },
            set: { newValue in
                if let newValue {
                    dependencies.selectedSettingsTab = newValue
                }
            }
        )
    }

    var body: some View {
        @Bindable var dependencies = dependencies
        let installedNames = Dictionary(
            installedApps.map { ($0.bundleID, $0.displayName) },
            uniquingKeysWith: { first, _ in first }
        )
        let results = SettingsSearchIndex.results(
            for: searchQuery,
            appBundleIDs: appOverrides.map(\.bundleID),
            displayName: { installedNames[$0] ?? InstalledApplicationDirectory.cachedDisplayName(forBundleID: $0) }
        )

        NavigationSplitView(columnVisibility: .constant(.all)) {
            List(selection: selection) {
                if searchQuery.isEmpty {
                    ForEach(SettingsTab.allCases, id: \.self) { tab in
                        sidebarRow(tab).tag(tab)
                    }
                } else if results.isEmpty {
                    ContentUnavailableView {
                        Label("No Results", systemImage: "magnifyingglass")
                    } description: {
                        Text("Saved data is searched in the Library.")
                    }
                } else {
                    ForEach(results, id: \.tab) { result in
                        sidebarRow(result.tab, matchedLabels: result.matchedLabels).tag(result.tab)
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 260)
            .searchable(text: $searchQuery, placement: .sidebar, prompt: Text("Search Settings"))
            // Locked open, per the owner's direct feedback — a collapsible
            // sidebar adds a visible toggle control to the toolbar and
            // grows the header for no benefit in a window this size. The
            // `columnVisibility` binding above is a permanently-`.all`
            // constant; this additionally removes the toggle button
            // itself so there's no dead control left sitting in the
            // toolbar either.
            .toolbar(removing: .sidebarToggle)
        } detail: {
            ScrollViewReader { proxy in
                tabContent(for: dependencies.selectedSettingsTab)
                    .onAppear { prepareScroll(proxy) }
                    .onChange(of: dependencies.microphoneSectionRequest.count) { prepareScroll(proxy) }
                    .onChange(of: dependencies.microphoneSectionRequest.readyCount) { scrollIfReady(proxy) }
                    .onChange(of: dependencies.selectedSettingsTab) { prepareScroll(proxy) }
            }
            .scenePadding()
            .navigationTitle(dependencies.selectedSettingsTab.title)
        }
        .frame(width: Self.windowSize.width, height: Self.windowSize.height)
        .task {
            installedApps = await InstalledApplicationDirectory.loadAll()
        }
    }

    private func sidebarRow(_ tab: SettingsTab, matchedLabels: [SearchableSetting] = []) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Label {
                Text(tab.title)
            } icon: {
                SettingsSidebarIcon(tab: tab)
            }
            ForEach(matchedLabels, id: \.self) { label in
                Button {
                    dependencies.selectedSettingsTab = tab
                    dependencies.microphoneSectionRequest.request(
                        SettingsAnchor(tab: tab, label: label.appBundleID == nil ? label.label : "App detail"),
                        appBundleID: label.appBundleID
                    )
                } label: {
                    Text(label.appBundleID == nil ? SettingsSearchIndex.localized(label.label) : label.label)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.leading, 32)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func prepareScroll(_ proxy: ScrollViewProxy) {
        let request = dependencies.microphoneSectionRequest
        guard request.isPending, request.target.tab == dependencies.selectedSettingsTab else { return }
        let count = request.count
        let target = request.target
        Task { @MainActor in
            await Task.yield()
            guard request.isPending, request.count == count else { return }
            proxy.scrollTo(target, anchor: .center)
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(15))
            request.expire(count)
        }
        scrollIfReady(proxy)
    }

    private func scrollIfReady(_ proxy: ScrollViewProxy) {
        let request = dependencies.microphoneSectionRequest
        guard request.isPending, request.target.tab == dependencies.selectedSettingsTab,
              request.readyCount == request.count else { return }
        let target = request.target
        let count = request.count
        Task { @MainActor in
            await Task.yield()
            guard request.isPending, request.count == count, request.readyCount == count else { return }
            withAnimation { proxy.scrollTo(target, anchor: .center) }
            request.consume()
        }
    }

    @ViewBuilder
    private func tabContent(for tab: SettingsTab) -> some View {
        switch tab {
        case .apps: AppsSettingsTab()
        case .library: LibrarySettingsTab()
        case .general, .dictation, .cleanup, .words: SettingsPane(tab: tab)
        }
    }
}

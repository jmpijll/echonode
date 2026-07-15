import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// A dropdown-style app picker (M13.1) — replaces free-text bundle ID
/// entry. A raw bundle identifier ("com.apple.mail") is a technical concept
/// this app's target user was never expected to know; this shows only the
/// app's own icon and name, everywhere. The button opens a small popover: a
/// live-filtered search field on top of the full list of installed apps,
/// plus a "Browse for App…" fallback (a real Finder-style open panel) for
/// the rare app that lives outside the standard scanned directories —
/// the same pattern several other Mac apps use for this exact situation.
struct AppPickerField: View {
    @Binding var bundleID: String
    @State private var isPresented = false
    @State private var searchText = ""

    private var selectedApp: InstalledApplication? {
        InstalledApplicationDirectory.all().first { $0.bundleID == bundleID }
    }

    private var filteredApps: [InstalledApplication] {
        let all = InstalledApplicationDirectory.all()
        guard !searchText.isEmpty else { return all }
        return all.filter { $0.displayName.localizedCaseInsensitiveContains(searchText) }
    }

    var body: some View {
        Button {
            isPresented = true
        } label: {
            HStack(spacing: 6) {
                selectedIcon
                Text(selectedApp?.displayName ?? String(localized: "Choose an App…"))
                    .foregroundStyle(selectedApp == nil ? .secondary : .primary)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
        }
        .buttonStyle(.bordered)
        .frame(maxWidth: .infinity)
        .popover(isPresented: $isPresented) {
            pickerContent
        }
    }

    @ViewBuilder
    private var selectedIcon: some View {
        if let selectedApp {
            Image(nsImage: NSWorkspace.shared.icon(forFile: selectedApp.bundlePath))
                .resizable()
                .frame(width: 16, height: 16)
        } else {
            Image(systemName: "app.dashed")
                .foregroundStyle(.secondary)
        }
    }

    private var pickerContent: some View {
        VStack(spacing: 0) {
            TextField("Search apps…", text: $searchText)
                .textFieldStyle(.plain)
                .padding(8)

            Divider()

            if filteredApps.isEmpty {
                Text("No matching apps")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(filteredApps) { app in
                            appRow(app)
                        }
                    }
                }
            }

            Divider()

            Button(action: browseForApp) {
                Label("Browse for App…", systemImage: "folder")
            }
            .buttonStyle(.plain)
            .foregroundStyle(.tint)
            .padding(8)
        }
        .frame(width: 280, height: 320)
    }

    private func appRow(_ app: InstalledApplication) -> some View {
        Button {
            bundleID = app.bundleID
            searchText = ""
            isPresented = false
        } label: {
            HStack(spacing: 8) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: app.bundlePath))
                    .resizable()
                    .frame(width: 20, height: 20)
                Text(app.displayName)
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
        }
        .buttonStyle(.plain)
    }

    private func browseForApp() {
        let panel = NSOpenPanel()
        panel.title = String(localized: "Choose an App")
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false

        isPresented = false
        guard panel.runModal() == .OK, let url = panel.url,
              let app = InstalledApplicationDirectory.makeApplication(at: url)
        else { return }
        InstalledApplicationDirectory.register(app)
        bundleID = app.bundleID
    }
}

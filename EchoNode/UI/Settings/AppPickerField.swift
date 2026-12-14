import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// A dropdown-style app picker — replaces free-text bundle ID
/// entry. A raw bundle identifier ("com.apple.mail") is a technical concept
/// this app's target user was never expected to know; this shows only the
/// app's own icon and name, everywhere. The button opens a small popover: a
/// live-filtered search field on top of the full list of installed apps,
/// plus a "Browse for App…" fallback (a real Finder-style open panel) for
/// the rare app that lives outside the standard scanned directories —
/// the same pattern several other Mac apps use for this exact situation.
struct AppPickerField: View {
    @Binding var bundleID: String
    let placeholder: String
    @State private var isPresented = false
    @State private var searchText = ""
    @State private var installedApps: [InstalledApplication] = InstalledApplicationDirectory.cached ?? []

    private var selectedApp: InstalledApplication? {
        installedApps.first { $0.bundleID == bundleID }
    }

    private var filteredApps: [InstalledApplication] {
        guard !searchText.isEmpty else { return installedApps }
        return installedApps.filter { $0.displayName.localizedCaseInsensitiveContains(searchText) }
    }

    var body: some View {
        Button {
            isPresented = true
        } label: {
            HStack(spacing: 6) {
                selectedIcon
                Text(selectedApp?.displayName ?? placeholder)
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
        .task {
            installedApps = await InstalledApplicationDirectory.loadAll()
        }
        .popover(isPresented: $isPresented) {
            pickerContent
        }
    }

    @ViewBuilder
    private var selectedIcon: some View {
        if let selectedApp {
            AppIconView(bundleID: selectedApp.bundleID, size: 16)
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
        .task {
            installedApps = await InstalledApplicationDirectory.loadAll()
        }
    }

    private func appRow(_ app: InstalledApplication) -> some View {
        Button {
            bundleID = app.bundleID
            searchText = ""
            isPresented = false
        } label: {
            HStack(spacing: 8) {
                AppIconView(bundleID: app.bundleID, size: 20)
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
        installedApps = InstalledApplicationDirectory.cached ?? installedApps
        bundleID = app.bundleID
    }
}

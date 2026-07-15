import AppKit
import SwiftUI

/// A bundle-identifier text field with inline app suggestions (M13) —
/// replaces a bare free-text field that required the user to already know
/// (or go look up) an app's exact identifier. Stays a plain, directly
/// editable `TextField` throughout (so pasting/typing a known identifier
/// still works exactly as before); matching apps just appear as clickable
/// suggestions below it as the user types, filling in the correct ID.
struct AppIdentifierField: View {
    let placeholder: String
    @Binding var bundleID: String

    private var suggestions: [InstalledApplication] {
        guard !bundleID.isEmpty else { return [] }
        return InstalledApplicationDirectory.all()
            .filter {
                $0.bundleID.caseInsensitiveCompare(bundleID) != .orderedSame
                    && ($0.displayName.localizedCaseInsensitiveContains(bundleID)
                        || $0.bundleID.localizedCaseInsensitiveContains(bundleID))
            }
            .prefix(6)
            .map(\.self)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            TextField(placeholder, text: $bundleID)
                .textFieldStyle(.roundedBorder)
                .help("Find this in Finder: right-click the app → Get Info, or search “[app name] bundle identifier.”")

            ForEach(suggestions) { app in
                Button {
                    bundleID = app.bundleID
                } label: {
                    HStack(spacing: 6) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: app.bundlePath))
                            .resizable()
                            .frame(width: 16, height: 16)
                        Text(app.displayName)
                        Spacer()
                        Text(app.bundleID)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

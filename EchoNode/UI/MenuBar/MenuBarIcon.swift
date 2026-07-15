import SwiftUI

/// The menu bar's own icon (M13) — previously a static glyph that gave no
/// indication the app was actively recording or processing. Pulses while
/// anything other than idle, using the same monochrome waveform glyph
/// (never a custom color) so it stays a normal, native menu bar icon.
struct MenuBarIcon: View {
    let appState: AppState

    var body: some View {
        Image(systemName: "waveform")
            .symbolEffect(.pulse, isActive: appState.phase != .idle)
    }
}

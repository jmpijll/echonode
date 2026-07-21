import SwiftUI

/// A row of small `EngineFeature` badges for one `TranscriptionEngineKind` —
/// lit and tinted when supported, dimmed to `.quaternary` when not (M39).
/// Shared between `ModelsSettingsTab` (Settings → Transcription) and
/// `EngineChoiceRow` (onboarding) so both comparison surfaces render engine
/// capabilities identically rather than duplicating this per screen.
struct EngineFeatureBadgeRow: View {
    let kind: TranscriptionEngineKind

    var body: some View {
        HStack(spacing: 10) {
            ForEach(EngineFeature.allCases, id: \.self) { feature in
                let isSupported = kind.supports(feature)
                // A plain `Image` doesn't reliably show a `.help()` tooltip
                // on hover in SwiftUI on macOS — every working precedent in
                // this codebase (e.g. HistorySettingsTab's copy buttons)
                // attaches `.help()` to a real `Button` instead, which gets
                // a proper hoverable NSView region. No action: this button
                // exists only to make the tooltip register.
                Button {} label: {
                    Image(systemName: feature.symbolName)
                        .font(.callout)
                        .foregroundStyle(isSupported ? Color.accentColor : Color(nsColor: .quaternaryLabelColor))
                }
                .buttonStyle(.plain)
                .help(feature.tooltip)
                .accessibilityLabel(feature.label)
                .accessibilityValue(isSupported ? String(localized: "Supported") : String(localized: "Not supported"))
            }
        }
    }
}

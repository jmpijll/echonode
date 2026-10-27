import SwiftUI

/// The two review cards: a warning, a preview of what would be inserted, and an
/// explicit Discard / Insert Anyway choice. Mouse-only by design — the panel
/// deliberately never becomes key (see `HUDPanelController.showReview`'s doc
/// comment), so there is no reliable way to wire a keyboard shortcut here
/// without risking the focus-stealing the HUD is built to avoid.
struct HUDReviewContent: View {
    enum Kind {
        /// The raw transcript with its uncertain words highlighted (the same
        /// highlight History uses).
        case lowConfidence
        /// This dictation's voice doesn't match the enrolled speaker; there is
        /// nothing wrong with the words themselves, so no highlight.
        case voiceMismatch
    }

    let appState: AppState
    let kind: Kind

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label {
                Text(title)
                    .font(.callout)
            } icon: {
                Image(systemName: symbol)
                    .foregroundStyle(.orange)
            }
            ScrollView {
                preview
                    .font(.callout)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: .infinity)
            HStack {
                Spacer()
                Button("Discard") {
                    appState.reviewDecisionHandler?(false)
                }
                .buttonStyle(.bordered)
                // The panel is never key, so `.borderedProminent` would draw grey.
                Button("Insert Anyway") {
                    appState.reviewDecisionHandler?(true)
                }
                .buttonStyle(HUDProminentButtonStyle())
            }
        }
    }

    private var title: LocalizedStringKey {
        switch kind {
        case .lowConfidence: "Some words may be wrong — review before inserting"
        case .voiceMismatch: "This doesn't sound like your enrolled voice"
        }
    }

    private var symbol: String {
        switch kind {
        case .lowConfidence: "exclamationmark.triangle.fill"
        case .voiceMismatch: "person.crop.circle.badge.exclamationmark"
        }
    }

    @ViewBuilder
    private var preview: some View {
        switch kind {
        case .lowConfidence:
            Text(ConfidenceHighlighter.highlighted(appState.reviewRawTranscript, tokenTimings: appState.reviewTokenTimings))
        case .voiceMismatch:
            Text(appState.voiceMismatchTranscript)
        }
    }
}

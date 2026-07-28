import SwiftUI

/// M34 — a home for capabilities the owner doesn't yet fully trust: new,
/// real, but not yet run through a proper validation pass. Each toggle here
/// is meant to graduate out to its natural home tab (or just become always-on
/// with no toggle at all) once that validation concludes it's solid — not to
/// live here permanently. See `docs/ROADMAP.md`'s M43 (the planned 100-sample
/// synthetic validation gate) for what "graduating" actually depends on.
struct ExperimentalSettingsTab: View {
    @Environment(AppDependencies.self) private var dependencies

    var body: some View {
        @Bindable var settings = dependencies.settings

        Form {
            Section {
                Text(
                    """
                    Features here are real, but newer and less tested than the rest of EchoNode. Turn one on to \
                    try it — expect rough edges, and expect this list to shrink as each feature either graduates \
                    to its normal home or gets reworked.
                    """
                )
                .font(.callout)
                .foregroundStyle(.secondary)
            }

            Section {
                Toggle("Highlight uncertain words in History", isOn: $settings.confidenceHighlightingEnabled)
                Text(
                    """
                    Most engines can report how confident they were about each word they heard. When this is on, \
                    words an engine was unsure about are highlighted in the original transcript shown in \
                    Settings → History — useful for spotting real recognition problems. Whisper and Apple Speech \
                    do a small amount of extra work to compute this; Parakeet already computes it for other \
                    reasons. Nemotron doesn't currently report a reliable per-word signal, so its transcripts \
                    won't show highlights.
                    """
                )
                .font(.callout)
                .foregroundStyle(.secondary)
            }

            Section {
                Toggle("Flag uncertain words after inserting", isOn: $settings.insertionConfidenceMarkerEnabled)
                Text(
                    """
                    When a dictation has uncertain words, you'll see a brief warning right after it's inserted — \
                    purely informational, never delays or blocks insertion itself.
                    """
                )
                .font(.callout)
                .foregroundStyle(.secondary)

                Toggle("Review uncertain dictations before inserting", isOn: $settings.reviewLowConfidenceBeforeInsertEnabled)
                Text(
                    """
                    When a dictation has uncertain words, insertion pauses so you can review the uncertain words \
                    and choose Insert Anyway or Discard before anything is typed. Trades hands-free speed for a \
                    safety net, so it's off by default.
                    """
                )
                .font(.callout)
                .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

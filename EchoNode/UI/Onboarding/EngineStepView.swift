import SwiftUI

/// Picks the Speech Engine and starts its download right away, with live
/// progress, so the first real dictation doesn't stall on a model download.
/// Selection writes the same `settings.transcriptionEngine` Settings uses,
/// and the download goes through `ModelManager.prepare` like every other
/// caller — this view only starts it and shows its status.
struct EngineStepView: View {
    let selector: OnboardingEngineSelector
    let status: (TranscriptionEngineKind) -> ModelStatus

    private var settings: SettingsStore {
        selector.settings
    }

    /// A fixed, short order — the default first.
    private static let order: [TranscriptionEngineKind] = [
        .parakeetUltra, .parakeet, .appleSpeech, .whisper, .nemotronStreaming
    ]

    /// The offered engines in onboarding order: exactly the ones the Settings
    /// picker offers, so an experimental engine that is revealed or already
    /// selected is shown (with its selection and download status) too.
    static func engines(offering selectable: [TranscriptionEngineKind]) -> [TranscriptionEngineKind] {
        order.filter { selectable.contains($0) }
    }

    private var engines: [TranscriptionEngineKind] {
        Self.engines(offering: settings.selectableEngines)
    }

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "waveform.badge.mic")
                .font(.system(size: 36, weight: .medium))
                .frame(height: 44)
                .foregroundStyle(.tint)
            Text("Choose a Speech Engine")
                .font(.title2.bold())
            Text(
                """
                This is the part of EchoNode that turns your voice into text, entirely on this Mac. It downloads \
                once; you can change it anytime in Settings, or per app.
                """
            )
            .multilineTextAlignment(.center)
            .foregroundStyle(.secondary)
            .frame(maxWidth: 420)

            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(engines, id: \.self) { kind in
                        EngineChoiceRow(
                            kind: kind, isSelected: settings.transcriptionEngine == kind, status: status(kind),
                            retry: { selector.startNow(kind) },
                            select: { selector.select(kind) }
                        )
                    }
                }
                .frame(maxWidth: 440)
            }
            .frame(maxWidth: 440)
        }
        .onAppear { selector.scheduleStart(settings.transcriptionEngine) }
    }
}

private struct EngineChoiceRow: View {
    let kind: TranscriptionEngineKind
    let isSelected: Bool
    let status: ModelStatus
    let retry: () -> Void
    let select: () -> Void

    var body: some View {
        // The status sits beside the selection button, not inside it, so its
        // own "Try Again" button works (SwiftUI buttons don't nest).
        VStack(alignment: .leading, spacing: 4) {
            Button(action: select) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(kind.displayName)
                            .fontWeight(.semibold)
                        Text(kind.bestFor)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            if isSelected {
                EngineDownloadStatus(kind: kind, status: status, retry: retry)
                    .padding(.leading, 26)
            }
        }
        .padding(10)
        .background(isSelected ? Color.accentColor.opacity(0.1) : Color.clear, in: RoundedRectangle(cornerRadius: 8))
    }
}

/// The selected engine's download state, from `ModelManager`.
private struct EngineDownloadStatus: View {
    let kind: TranscriptionEngineKind
    let status: ModelStatus
    let retry: () -> Void

    var body: some View {
        if kind.supports(.noDownload) {
            Label("Built into macOS — nothing to download", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .font(.callout)
        } else {
            switch status {
            case .notDownloaded:
                Text("Not downloaded yet")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            case let .downloading(progress):
                if progress >= 0.999 {
                    Label("Finishing setup…", systemImage: "gearshape")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            ProgressView(value: progress)
                                .frame(width: 160)
                            Text(verbatim: "\(Int(progress * 100))%")
                                .font(.callout.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Text("You can carry on — the download continues in the background.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            case .ready:
                Label("Ready", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .font(.callout)
            case let .failed(message):
                VStack(alignment: .leading, spacing: 4) {
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Try Again", action: retry)
                }
            }
        }
    }
}

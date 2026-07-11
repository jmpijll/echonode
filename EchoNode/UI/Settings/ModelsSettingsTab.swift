import SwiftUI

/// Transcription engine selection and model downloads.
struct ModelsSettingsTab: View {
    @Environment(AppDependencies.self) private var dependencies

    var body: some View {
        @Bindable var settings = dependencies.settings

        Form {
            Section {
                Picker("Engine", selection: $settings.transcriptionEngine) {
                    ForEach(TranscriptionEngineKind.allCases, id: \.self) { kind in
                        Text(kind.displayName).tag(kind)
                    }
                }
                .pickerStyle(.radioGroup)
                Text(
                    "Parakeet v3 covers 25 European languages (incl. Dutch) and is faster; "
                        + "Whisper large-v3-turbo covers 99+ languages."
                )
                .font(.callout)
                .foregroundStyle(.secondary)
            }

            Section {
                ForEach(TranscriptionEngineKind.allCases, id: \.self) { kind in
                    EngineStatusRow(kind: kind)
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct EngineStatusRow: View {
    let kind: TranscriptionEngineKind
    @Environment(AppDependencies.self) private var dependencies

    var body: some View {
        let status = dependencies.modelManager.status[kind] ?? .notDownloaded

        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(kind.displayName)
                statusDetail(status)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            actionButton(status)
        }
    }

    @ViewBuilder
    private func statusDetail(_ status: ModelStatus) -> some View {
        switch status {
        case .notDownloaded:
            Text("Not downloaded")
        case let .downloading(progress):
            ProgressView(value: progress)
                .frame(width: 160)
        case .ready:
            Label("Ready", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case let .failed(message):
            Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
        }
    }

    @ViewBuilder
    private func actionButton(_ status: ModelStatus) -> some View {
        switch status {
        case .notDownloaded, .failed:
            Button("Download") {
                Task { await dependencies.modelManager.prepare(kind) }
            }
        case .downloading:
            EmptyView()
        case .ready:
            EmptyView()
        }
    }
}

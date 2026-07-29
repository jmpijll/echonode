import SwiftUI
@preconcurrency import Translation

/// M54: the one place in this app that touches SwiftUI's `.translationTask`
/// modifier — Apple's own documented, and only, path to prompt the user
/// for a language-pack download (`docs/M54-CROSS-LANGUAGE-REPORT.md` §3:
/// there is no headless way to trigger that first-time download).
/// `DictationTranslator`'s own runtime translate calls are otherwise fully
/// headless; this view exists purely to anchor that one system UI, and to
/// show whether the current source/target pair is ready.
///
/// `configuration` starts `nil` (task inactive) and is only set when the
/// user taps Prepare — checking status alone (the `.task(id:)` below)
/// never triggers a download on its own, so opening Settings never
/// surprises the user with a system download prompt they didn't ask for.
struct CrossLanguagePreparationRow: View {
    let sourceCode: String
    let targetCode: String

    @State private var configuration: TranslationSession.Configuration?
    @State private var status: LanguageAvailability.Status?

    var body: some View {
        HStack {
            statusLabel
            Spacer()
            if status != .installed {
                Button("Prepare") {
                    configuration = TranslationSession.Configuration(
                        source: Locale.Language(identifier: sourceCode),
                        target: Locale.Language(identifier: targetCode)
                    )
                }
            }
        }
        .translationTask(configuration) { session in
            try? await session.prepareTranslation()
            let resolvedSource = session.sourceLanguage ?? Locale.Language(identifier: sourceCode)
            status = await LanguageAvailability().status(from: resolvedSource, to: session.targetLanguage)
            configuration = nil
        }
        .task(id: "\(sourceCode)-\(targetCode)") {
            status = await LanguageAvailability().status(
                from: Locale.Language(identifier: sourceCode), to: Locale.Language(identifier: targetCode)
            )
        }
    }

    private var statusLabel: some View {
        Group {
            if let status {
                switch status {
                case .installed:
                    Label("Ready", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                case .supported:
                    Text("Language pack not downloaded yet")
                        .foregroundStyle(.secondary)
                case .unsupported:
                    Text("This language pair isn't supported")
                        .foregroundStyle(.secondary)
                @unknown default:
                    Text("Checking…")
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("Checking…")
                    .foregroundStyle(.secondary)
            }
        }
        .font(.callout)
    }
}

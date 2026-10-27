import SwiftUI

/// The newer, less-tested features: uncertain-word handling, voice lock,
/// cross-language translation and the experimental Speech Engines. Each is
/// meant to move into its natural home (or become always-on) once it has been
/// validated, rather than live here permanently.
struct AdvancedSettingsSections: View {
    @Environment(AppDependencies.self) private var dependencies
    @State private var enrollmentRecorder: VoiceEnrollmentRecorder?
    @State private var isConfirmingClearEnrollment = false

    var body: some View {
        @Bindable var settings = dependencies.settings

        Section("Advanced") {
            Text("Newer features that are less tested than the rest of EchoNode — expect rough edges.")
                .font(.callout)
                .foregroundStyle(.secondary)
            Toggle("Show experimental Speech Engines", isOn: $settings.showExperimentalEngines)
                .settingsAnchor(.general, "Show experimental Speech Engines")
            Text(
                """
                Experimental Speech Engines work but aren't offered by default while they're still being evaluated. \
                Nemotron (live multilingual streaming) is one.
                """
            )
            .font(.callout)
            .foregroundStyle(.secondary)
        }
        .settingsAnchor(.general, "Advanced")

        Section {
            Picker("Uncertain words", selection: $settings.uncertainWordsMode) {
                ForEach(UncertainWordsMode.allCases, id: \.self) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }
            .settingsAnchor(.general, "Uncertain words")
            Text(settings.uncertainWordsMode.explanation)
                .font(.callout)
                .foregroundStyle(.secondary)
        }

        Section {
            Toggle("Only transcribe my voice", isOn: $settings.voiceLockEnabled)
                .settingsAnchor(.general, "Only transcribe my voice")
            Text(
                """
                When a dictation doesn't sound like your enrolled voice — a TV, a colleague, someone else in \
                the room — insertion pauses so you can choose Insert Anyway or Discard before anything is \
                typed. Needs a one-time voice enrollment below; does nothing until you've enrolled. A small \
                one-time model download (well under any Speech Engine's size) happens the first time \
                you enroll.
                """
            )
            .font(.callout)
            .foregroundStyle(.secondary)
            voiceEnrollmentRow
        }
        .sheet(item: $enrollmentRecorder) { recorder in
            VoiceEnrollmentSheet(recorder: recorder)
        }

        Section {
            Toggle("Translate dictation to another language", isOn: $settings.crossLanguageTranslationEnabled)
                .settingsAnchor(.general, "Translate dictation to another language")
                .settingsAnchor(.general, settings.crossLanguageTranslationEnabled ? "Translation fallback" : "Translate into")
            Text(
                """
                Speak in whatever language comes naturally, and EchoNode inserts it translated into the \
                language below — fully on-device via Apple's Translation framework. Does nothing when you're \
                already dictating in the target language. The first time you use a new language pair, it \
                needs to download — tap Prepare below to do that ahead of time instead of during a dictation.
                """
            )
            .font(.callout)
            .foregroundStyle(.secondary)
            if settings.crossLanguageTranslationEnabled {
                Picker("Translate into", selection: $settings.crossLanguageTargetLanguage) {
                    ForEach(DictationLanguage.crossLanguageTargets) { language in
                        Text(language.displayName).tag(language)
                    }
                }
                .settingsAnchor(.general, "Translate into")
                if let sourceCode = settings.dictationLanguage.isoCode {
                    CrossLanguagePreparationRow(
                        sourceCode: sourceCode, targetCode: settings.crossLanguageTargetLanguage.isoCode ?? "en"
                    )
                } else {
                    Text("Set a specific Dictation Language (not Auto-detect) to check or prepare this language pair.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var voiceEnrollmentRow: some View {
        HStack {
            if dependencies.voiceEnrollment.isEnrolled {
                Label("Voice enrolled", systemImage: "checkmark.circle.fill")
                    .font(.callout)
                    .foregroundStyle(.green)
            } else {
                Text("Not enrolled yet")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button(dependencies.voiceEnrollment.isEnrolled ? String(localized: "Re-enroll") : String(localized: "Enroll Voice")) {
                enrollmentRecorder = VoiceEnrollmentRecorder(
                    audio: dependencies.audioCapture, model: dependencies.voiceLockModel, store: dependencies.voiceEnrollment,
                    appState: dependencies.appState
                )
            }
            if dependencies.voiceEnrollment.isEnrolled {
                Button("Clear", role: .destructive) {
                    isConfirmingClearEnrollment = true
                }
                .confirmationDialog(
                    "Clear your enrolled voice?", isPresented: $isConfirmingClearEnrollment, titleVisibility: .visible
                ) {
                    Button("Clear", role: .destructive) {
                        dependencies.voiceEnrollment.clear()
                    }
                    Button("Cancel", role: .cancel) {}
                }
            }
        }
        .settingsAnchor(.general, "Enroll Voice")
        .settingsAnchor(.general, "Re-enroll")
    }
}

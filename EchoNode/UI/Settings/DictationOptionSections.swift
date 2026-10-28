import SwiftUI

/// How a dictation with uncertain words is handled.
struct UncertainWordsSection: View {
    @Environment(AppDependencies.self) private var dependencies

    var body: some View {
        @Bindable var settings = dependencies.settings

        Section {
            Picker(selection: $settings.uncertainWordsMode) {
                ForEach(UncertainWordsMode.allCases, id: \.self) { mode in
                    Text(mode.displayName).tag(mode)
                }
            } label: {
                InfoLabel("Uncertain words", Text(verbatim: settings.uncertainWordsMode.explanation))
            }
            .settingsAnchor(.dictation, "Uncertain words")
        }
    }
}

/// Voice lock: only transcribe the enrolled voice.
struct VoiceLockSection: View {
    @Environment(AppDependencies.self) private var dependencies
    @State private var enrollmentRecorder: VoiceEnrollmentRecorder?
    @State private var isConfirmingClearEnrollment = false

    var body: some View {
        @Bindable var settings = dependencies.settings
        let note = Text(
            """
            When a dictation doesn't sound like your enrolled voice — a TV, a colleague, someone else in \
            the room — insertion pauses so you can choose Insert Anyway or Discard before anything is \
            typed. Needs a one-time voice enrollment below; does nothing until you've enrolled. A small \
            one-time model download (well under any Speech Engine's size) happens the first time \
            you enroll.
            """
        )

        Section {
            Toggle(isOn: $settings.voiceLockEnabled) {
                InfoLabel("Only transcribe my voice", note)
            }
            .settingsAnchor(.dictation, "Only transcribe my voice")
            voiceEnrollmentRow
        }
        .sheet(item: $enrollmentRecorder) { recorder in
            VoiceEnrollmentSheet(recorder: recorder)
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
        .settingsAnchor(.dictation, "Enroll Voice")
        .settingsAnchor(.dictation, "Re-enroll")
    }
}

/// On-device translation of what was dictated into another language.
struct TranslationSection: View {
    @Environment(AppDependencies.self) private var dependencies

    var body: some View {
        @Bindable var settings = dependencies.settings
        let note = Text(
            """
            Speak in whatever language comes naturally, and EchoNode inserts it translated into the \
            language below — fully on-device via Apple's Translation framework. Does nothing when you're \
            already dictating in the target language. The first time you use a new language pair, it \
            needs to download — tap Prepare below to do that ahead of time instead of during a dictation.
            """
        )

        Section {
            Toggle(isOn: $settings.crossLanguageTranslationEnabled) {
                InfoLabel("Translate dictation to another language", note)
            }
            .settingsAnchor(.dictation, "Translate dictation to another language")
            .settingsAnchor(.dictation, settings.crossLanguageTranslationEnabled ? "Translation fallback" : "Translate into")
            if settings.crossLanguageTranslationEnabled {
                Picker("Translate into", selection: $settings.crossLanguageTargetLanguage) {
                    ForEach(DictationLanguage.crossLanguageTargets) { language in
                        Text(language.displayName).tag(language)
                    }
                }
                .settingsAnchor(.dictation, "Translate into")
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
}

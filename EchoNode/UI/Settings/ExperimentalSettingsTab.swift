import SwiftUI

/// M34 — a home for capabilities the owner doesn't yet fully trust: new,
/// real, but not yet run through a proper validation pass. Each toggle here
/// is meant to graduate out to its natural home tab (or just become always-on
/// with no toggle at all) once that validation concludes it's solid — not to
/// live here permanently. See `docs/ROADMAP.md`'s M43 (the planned 100-sample
/// synthetic validation gate) for what "graduating" actually depends on.
struct ExperimentalSettingsTab: View {
    @Environment(AppDependencies.self) private var dependencies
    @State private var enrollmentRecorder: VoiceEnrollmentRecorder?
    @State private var isConfirmingClearEnrollment = false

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
                    Most Speech Engines can report how confident they were about each word they heard. When this is on, \
                    words the Speech Engine was unsure about are highlighted in the original transcript shown in \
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

            Section {
                Toggle("Only transcribe my voice", isOn: $settings.voiceLockEnabled)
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

            Section {
                Toggle("Translate dictation to another language", isOn: $settings.crossLanguageTranslationEnabled)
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
        .formStyle(.grouped)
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
    }
}

import Foundation

@MainActor enum MeetingNotesServices {
    static func makeWindow(
        appState: AppState, models: ModelManager, settings: SettingsStore, history: HistoryStore
    ) -> MeetingNotesWindowController {
        MeetingNotesWindowController(coordinator: make(appState: appState, models: models, settings: settings), history: history)
    }

    static func make(appState: AppState, models: ModelManager, settings: SettingsStore) -> MeetingNotesCoordinator {
        let transcription = MeetingTranscription(models: models)
        let diarizer = MeetingDiarizer()
        let notes = MeetingNotesGenerator()
        return MeetingNotesCoordinator(
            appState: appState,
            canStart: { !TranscriptionEngineKind.allCases.contains { models.isInUse($0) } },
            transcribe: { url in
                guard models.beginMeetingProcessing() else { throw TranscriptionError.notReady }
                return try await transcription.transcribe(
                    fileURL: url, engine: settings.transcriptionEngine, language: settings.dictationLanguage
                )
            },
            releaseSpeechModel: { await models.releaseMeetingModels() },
            diarize: { url, progress in try await diarizer.diarize(fileURL: url, progress: progress) },
            summarize: { text, progress in try await notes.generate(transcript: text, progress: progress) },
            finish: {
                await models.releaseMeetingModels()
                models.endMeetingProcessing()
            },
            cancelPreparation: { models.cancelMeetingPreparation() }
        )
    }
}

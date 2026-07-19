import AppIntents

/// M30 — symmetric with `StartDictationIntent`; see that type's doc comment
/// for why `.background` matters here too.
struct StopDictationIntent: AppIntent {
    static let title: LocalizedStringResource = "Stop Dictation"
    static let description = IntentDescription("Stops an EchoNode dictation started with Start Dictation.")
    static var supportedModes: IntentModes {
        .background
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let dependencies = AppDependencies.shared else {
            throw EchoNodeIntentError.appNotReady
        }
        await dependencies.dictation.stopDictation()
        return .result()
    }
}

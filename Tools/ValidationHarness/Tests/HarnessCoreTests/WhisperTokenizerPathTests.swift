import Foundation
@testable import HarnessCore
import Testing

struct WhisperTokenizerPathTests {
    @Test func configurationUsesModelsRelativeTokenizerAndDisablesWeightDownloads() {
        let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let models = home.appending(path: "Library/Application Support/EchoNode/Models")
        let config = harnessWhisperConfiguration(modelFolder: models.appending(path: "weights"), modelsRoot: models)
        #expect(config.tokenizerFolder == models.appending(path: "whisper-tokenizer", directoryHint: .isDirectory))
        #expect(config.tokenizerFolder?.path.hasPrefix(home.appending(path: "Documents").path + "/") == false)
        #expect(config.download == false)
    }
}

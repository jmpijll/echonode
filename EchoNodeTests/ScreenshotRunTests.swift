#if DEBUG
    @testable import EchoNode
    import Foundation
    import SwiftData
    import Testing

    /// The screenshot run swaps the app's real startup for fixture data, so what
    /// matters is that it only ever starts when asked, never as the installed app,
    /// and that its fixture can't reach the network or real state.
    @MainActor
    struct ScreenshotRunTests {
        @Test func theTestHostIsNotAScreenshotRun() {
            #expect(AppInfo.isHostedByTests)
            #expect(ScreenshotRun.fromLaunchArguments() == nil)
        }

        @Test func theOutputDirectoryFollowsTheLaunchFlag() {
            let arguments = ["EchoNode", "-AppleLanguages", "(en)", ScreenshotRun.launchArgument, "/tmp/shots"]

            #expect(ScreenshotRun.outputDirectory(in: arguments)?.path == "/tmp/shots")
        }

        @Test func aMissingFlagOrValueIsNotARun() {
            #expect(ScreenshotRun.outputDirectory(in: ["EchoNode"]) == nil)
            #expect(ScreenshotRun.outputDirectory(in: ["EchoNode", ScreenshotRun.launchArgument]) == nil)
        }

        @Test func theInstalledAppIsRefusedAndTheThrowawayCopyIsNot() {
            #expect(ScreenshotRun.isInstalledApp(bundleID: ScreenshotRun.installedAppBundleID))
            #expect(ScreenshotRun.isInstalledApp(bundleID: nil))
            #expect(!ScreenshotRun.isInstalledApp(bundleID: "com.jmpijll.EchoNode.screenshots"))
        }

        @Test func theFixtureShowsAFinishedSetupOnTheDefaultEngineWithoutDownloads() throws {
            let suiteName = "test.\(UUID().uuidString)"
            let defaults = try #require(UserDefaults(suiteName: suiteName))
            defaults.removePersistentDomain(forName: suiteName)
            defer { defaults.removePersistentDomain(forName: suiteName) }

            ScreenshotRun.Fixture.seedDefaults(defaults)
            let settings = SettingsStore(defaults: defaults, hasCustomShortcut: { false })

            #expect(settings.hasCompletedOnboarding)
            #expect(settings.transcriptionEngine == .parakeetUltra)
            #expect(settings.isModelReady(for: .parakeetUltra))
            // Turning boosting on would make the Text pane download its model.
            #expect(!settings.vocabularyBoostingEnabled)
        }

        @Test func theFixtureFillsEveryListTheScreenshotsShow() throws {
            let container = AppDependencies.makeModelContainer(inMemory: true)
            let context = container.mainContext

            ScreenshotRun.Fixture.seedStores(context)

            #expect(try context.fetchCount(FetchDescriptor<DictationHistoryEntry>()) >= 10)
            #expect(try context.fetchCount(FetchDescriptor<VocabularyTerm>()) > 0)
            #expect(try context.fetchCount(FetchDescriptor<DictionaryEntry>()) > 0)
            #expect(try context.fetchCount(FetchDescriptor<VoiceSnippet>()) > 0)
            #expect(try context.fetchCount(FetchDescriptor<TransformPreset>()) > 0)
            #expect(try context.fetchCount(FetchDescriptor<AppCategoryAssignment>()) > 0)
            #expect(try context.fetchCount(FetchDescriptor<AppOverride>()) > 0)
            #expect(try context.fetchCount(FetchDescriptor<URLOverride>()) > 0)
        }
    }
#endif

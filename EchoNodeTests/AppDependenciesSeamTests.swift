@testable import EchoNode
import Foundation
import Testing

@MainActor
struct AppDependenciesSeamTests {
    @Test func startsServicesFalseSkipsModelMonitoringAndSharesRecoveryInstance() throws {
        let suiteName = "test.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempDirectory = FileManager.default.temporaryDirectory
            .appending(path: "echonode-deps-seam-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDirectory) }

        // Seed an orphaned spool file in the isolated temp directory so we can
        // confirm `startsServices: false` does not claim it at init time while
        // still wiring this exact `RecordingRecovery` into `audioCapture`.
        let recovery = RecordingRecovery(baseDirectory: tempDirectory)
        let samples = Array(repeating: Float(0.25), count: SpeechTrimming.minimumTranscribableSamples)
        let spoolURL = tempDirectory.appending(path: "recovery.raw", directoryHint: .notDirectory)
        try samples.withUnsafeBytes { raw in
            try Data(raw).write(to: spoolURL)
        }

        let settings = SettingsStore(defaults: defaults, hasCustomShortcut: { false })
        let permissions = PermissionsService { (.notDetermined, .notDetermined) }
        let container = AppDependencies.makeModelContainer(inMemory: true)
        let enrollment = VoiceEnrollmentStore(fileURL: tempDirectory.appending(path: "enrollment.f32"))
        let recordings = RecordingFiles(directory: tempDirectory.appending(path: "Recordings", directoryHint: .isDirectory))

        let dependencies = AppDependencies(
            settings: settings,
            permissions: permissions,
            modelContainer: container,
            voiceEnrollment: enrollment,
            recordings: recordings,
            recordingRecovery: recovery,
            startsServices: false
        )

        #expect(AppDependencies.shared == nil)
        #expect(dependencies.modelManager.memoryPressureSource == nil)
        #expect(dependencies.audioCapture.recovery === recovery)
        #expect(dependencies.dictation.cleanupUndo.shortcut is NoOpUndoShortcut)
        dependencies.shortcutConflicts.refresh()
        #expect(dependencies.shortcutConflicts.assignments.isEmpty)
        #expect(FileManager.default.fileExists(atPath: spoolURL.path))

        let claimed = try #require(dependencies.audioCapture.recovery.claimOrphanedRecording())
        #expect(claimed.samples == samples)
        #expect(!FileManager.default.fileExists(atPath: spoolURL.path))
        #expect(FileManager.default.fileExists(atPath: dependencies.audioCapture.recovery.claimedURL.path))
        #expect(claimed.acknowledge())
        #expect(!FileManager.default.fileExists(atPath: dependencies.audioCapture.recovery.claimedURL.path))
    }

    @Test func shortcutConflictMonitorUsesInjectedReaderInsteadOfLiveDefaults() {
        var readNames: [String] = []
        let monitor = ShortcutConflictMonitor { name in
            readNames.append(name.rawValue)
            return nil
        }

        #expect(monitor.assignments.isEmpty)
        #expect(readNames.count == 4)
    }
}

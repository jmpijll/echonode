@testable import EchoNode
import Foundation
import SwiftData

/// The fixture the recording-history tests share: an in-memory store, a
/// temporary recordings folder, and a clock and a "Keep recordings" switch the
/// tests move by hand.
@MainActor
struct KeptRecordingsRig {
    final nonisolated class Clock: @unchecked Sendable {
        var date = Date(timeIntervalSince1970: 1_800_000_000)
    }

    final class Keeps {
        var isOn: Bool

        init(isOn: Bool = true) {
            self.isOn = isOn
        }
    }

    /// A short tone, long enough to encode and decode.
    static let audio = (0 ..< 8000).map { 0.3 * Float(sin(Double($0) / 20)) }

    let store: HistoryStore
    let container: ModelContainer
    let files: RecordingFiles
    let clock: Clock
    let keeps: Keeps

    /// - Parameter beforeSweep: passed to `HistoryStore`; a test holds a folder
    ///   sweep open with it (see `SweepGate`).
    init(keeping: Bool = true, beforeSweep: @escaping @Sendable () async -> Void = {}) throws {
        let container = try ModelContainer(
            for: DictationHistoryEntry.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let clock = Clock()
        let keeps = Keeps(isOn: keeping)
        let directory = try GeneratedAudioFile.makeDirectory().appending(path: "Recordings", directoryHint: .isDirectory)
        let files = RecordingFiles(directory: directory) { clock.date }
        self.container = container
        self.clock = clock
        self.keeps = keeps
        self.files = files
        store = HistoryStore(
            context: container.mainContext, recordings: files, keepsRecordings: { keeps.isOn }, beforeSweep: beforeSweep
        )
    }

    func entries() throws -> [DictationHistoryEntry] {
        try container.mainContext.fetch(FetchDescriptor<DictationHistoryEntry>())
    }

    func recordingNames() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: files.directory.path).sorted()
    }

    @discardableResult
    func record(_ text: String = "hello", audio: [Float]? = nil) -> DictationHistoryEntry {
        store.record(
            text: text, rawText: text, targetAppBundleID: nil, duration: 1, engine: "parakeet", audio: audio ?? Self.audio
        )
    }

    /// Puts `count` files named like recordings in the folder without encoding
    /// any audio, for the sweeps that only care about the listing.
    func addFiles(count: Int) throws {
        try FileManager.default.createDirectory(at: files.directory, withIntermediateDirectories: true)
        for index in 0 ..< count {
            let name = String(format: "1800000000-%08X-0000-0000-0000-000000000000.m4a", index)
            try Data([1]).write(to: files.directory.appending(path: name))
        }
    }
}

/// Counts main-actor turns; see `HistoryClearTests.clearingTheHistoryDeletesTheFilesOffTheMainActor`.
final nonisolated class Ticks: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    var value: Int {
        lock.withLock { count }
    }

    func bump() {
        lock.withLock { count += 1 }
    }
}

/// Holds folder sweeps open until the test lets them go, so a dictation can be
/// recorded *while* History is being cleared.
@MainActor
final class SweepGate {
    private let holds: Int
    private var holdsLeft: Int
    private var isHeld = false
    private var resumeSweep: CheckedContinuation<Void, Never>?
    private var waiters: [CheckedContinuation<Void, Never>] = []

    /// - Parameter holds: how many sweeps pause; later ones pass straight
    ///   through, so tests can run two purges in sequence.
    init(holds: Int = 1) {
        self.holds = holds
        holdsLeft = holds
    }

    /// The sweep's side: pauses before the folder is listed.
    func hold() async {
        guard holdsLeft > 0 else { return }
        holdsLeft -= 1
        isHeld = true
        for waiter in waiters {
            waiter.resume()
        }
        waiters = []
        await withCheckedContinuation { resumeSweep = $0 }
    }

    func waitUntilHeld() async {
        guard !isHeld else { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func release() {
        resumeSweep?.resume()
        resumeSweep = nil
        isHeld = false
    }
}

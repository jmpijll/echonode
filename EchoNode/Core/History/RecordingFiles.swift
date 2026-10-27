import AVFoundation
import Foundation

/// The on-disk side of "Keep recordings for 7 days": compressed (AAC in an
/// m4a, mono) copies of dictations, one file each, in a directory of their own.
///
/// The directory and the clock are injected, so tests exercise writing,
/// expiry and deletion against a temporary folder and a fixed date. Nothing
/// here knows about History: `HistoryStore` links a file to its entry by name
/// and owns the cascade.
///
/// A file name is `<epoch seconds>-<uuid>.m4a`. The age of a recording is read
/// from its name rather than the file's dates, so expiry follows the injected
/// clock and survives a copy or restore that rewrites modification dates.
///
/// Only names in exactly that format (or its `.part` form while being written)
/// are ever read, deleted or listed: a name with a path component, or any
/// other file that happens to sit in the folder, is not a recording.
nonisolated struct RecordingFiles: Sendable {
    static let retention: TimeInterval = 7 * 24 * 60 * 60
    static let sampleRate = 16000.0
    private static let fileExtension = "m4a"
    private static let partialSuffix = ".part"
    /// A recording dated further ahead than this (a clock that was wrong when
    /// it was written) is treated as expired rather than trusted: its real age
    /// is unknowable, and keeping audio longer than promised is the worse error.
    private static let futureTolerance: TimeInterval = 60 * 60

    let directory: URL
    let now: @Sendable () -> Date
    let retention: TimeInterval

    init(directory: URL, retention: TimeInterval = Self.retention, now: @escaping @Sendable () -> Date = { Date() }) {
        self.directory = directory
        self.retention = retention
        self.now = now
    }

    /// Where the app keeps recordings: its own folder next to the models and
    /// the crash-recovery spool.
    static var defaultDirectory: URL {
        ModelStorage.appSupportDirectory.appending(path: "Recordings", directoryHint: .isDirectory)
    }

    /// Where the recording called `name` lives, or `nil` if `name` is not one
    /// this type could have written (including anything with a path component).
    func url(for name: String) -> URL? {
        guard Self.isRecordingName(name) else { return nil }
        return directory.appending(path: name, directoryHint: .notDirectory)
    }

    func contains(_ name: String) -> Bool {
        url(for: name).map { FileManager.default.fileExists(atPath: $0.path) } ?? false
    }

    /// Encodes 16 kHz mono `samples` and returns the new file's name. Written
    /// under a temporary name and moved into place, so a crash mid-write can't
    /// leave a half-written recording that looks playable.
    func write(_ samples: [Float]) throws -> String {
        let name = "\(Int(now().timeIntervalSince1970))-\(UUID().uuidString).\(Self.fileExtension)"
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let final = directory.appending(path: name, directoryHint: .notDirectory)
        let partial = directory.appending(path: name + Self.partialSuffix, directoryHint: .notDirectory)
        do {
            try Self.encode(samples, to: partial)
            try FileManager.default.moveItem(at: partial, to: final)
        } catch {
            try? FileManager.default.removeItem(at: partial)
            throw error
        }
        return name
    }

    private static func encode(_ samples: [Float], to url: URL) throws {
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 32000
        ]
        // The file is finalized when this reference goes away, so it must be
        // released before the caller moves or reads the result.
        let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        let chunkFrames = 1 << 16
        var offset = 0
        while offset < samples.count {
            let frames = min(chunkFrames, samples.count - offset)
            guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(frames)),
                  let channel = buffer.floatChannelData?[0]
            else {
                throw CocoaError(.fileWriteUnknown)
            }
            buffer.frameLength = AVAudioFrameCount(frames)
            samples.withUnsafeBufferPointer { source in
                channel.update(from: source.baseAddress! + offset, count: frames)
            }
            try file.write(from: buffer)
            offset += frames
        }
    }

    /// Deletes one recording. Anything that isn't a recording name is ignored,
    /// and the target must sit directly in the canonical recordings folder, so
    /// a symlinked folder or file can't redirect the delete elsewhere.
    func remove(_ name: String) {
        guard let url = url(for: name), isContained(url) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    /// `url`'s own entry (a symlink is removed itself, never followed) lies in
    /// this folder once symlinks in the folder path are resolved.
    private func isContained(_ url: URL) -> Bool {
        let folder = directory.resolvingSymlinksInPath().standardizedFileURL
        let parent = url.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
        return parent == folder
    }

    /// Deletes every kept recording (including leftovers of an interrupted
    /// write), except the ones named in `keeping`.
    func removeAll(except keeping: Set<String> = []) {
        for name in allNames() where !keeping.contains(name) {
            remove(name)
        }
    }

    /// Deletes recordings older than the retention period; returns how many.
    @discardableResult
    func purgeExpired() -> Int {
        let cutoff = now().addingTimeInterval(-retention)
        var removed = 0
        let latest = now().addingTimeInterval(Self.futureTolerance)
        for name in allNames() {
            guard let created = Self.creationDate(fromName: name), created < cutoff || created > latest else { continue }
            remove(name)
            removed += 1
        }
        return removed
    }

    /// Bytes on disk, for the "space used" line.
    func totalBytes() -> Int64 {
        allNames().reduce(into: Int64(0)) { total, name in
            let size = (try? url(for: name)?.resourceValues(forKeys: [.fileSizeKey]))??.fileSize ?? 0
            total += Int64(size)
        }
    }

    /// The recordings in the directory (and leftovers of interrupted writes).
    /// Anything else in there is invisible to this type, so a misconfigured
    /// directory can't cost the user other files.
    func allNames() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).filter(Self.isRecordingName)
    }

    static func isRecordingName(_ name: String) -> Bool {
        creationDate(fromName: name) != nil
    }

    /// The date in a recording's name, or `nil` if `name` isn't exactly
    /// `<epoch seconds>-<uuid>.m4a` (optionally with the `.part` suffix).
    static func creationDate(fromName name: String) -> Date? {
        let pattern = /^(?<seconds>[0-9]{1,12})-[0-9A-Fa-f]{8}(-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}\.m4a(\.part)?$/
        guard let match = name.wholeMatch(of: pattern), let seconds = TimeInterval(match.output.seconds) else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }
}

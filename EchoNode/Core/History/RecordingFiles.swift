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
nonisolated struct RecordingFiles: Sendable {
    static let retention: TimeInterval = 7 * 24 * 60 * 60
    static let sampleRate = 16000.0
    private static let fileExtension = "m4a"
    private static let partialSuffix = ".part"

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

    func url(for name: String) -> URL {
        directory.appending(path: name, directoryHint: .notDirectory)
    }

    func contains(_ name: String) -> Bool {
        FileManager.default.fileExists(atPath: url(for: name).path)
    }

    /// Encodes 16 kHz mono `samples` and returns the new file's name. Written
    /// under a temporary name and moved into place, so a crash mid-write can't
    /// leave a half-written recording that looks playable.
    func write(_ samples: [Float]) throws -> String {
        let name = "\(Int(now().timeIntervalSince1970))-\(UUID().uuidString).\(Self.fileExtension)"
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let partial = url(for: name + Self.partialSuffix)
        do {
            try Self.encode(samples, to: partial)
            try FileManager.default.moveItem(at: partial, to: url(for: name))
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

    func remove(_ name: String) {
        try? FileManager.default.removeItem(at: url(for: name))
    }

    /// Deletes every kept recording (including leftovers of an interrupted write).
    func removeAll() {
        for name in allNames() where Self.creationDate(fromName: name) != nil {
            remove(name)
        }
    }

    /// Deletes recordings older than the retention period; returns how many.
    @discardableResult
    func purgeExpired() -> Int {
        let cutoff = now().addingTimeInterval(-retention)
        var removed = 0
        for name in allNames() {
            guard let created = Self.creationDate(fromName: name), created < cutoff else { continue }
            remove(name)
            removed += 1
        }
        return removed
    }

    /// Bytes on disk, for the "space used" line.
    func totalBytes() -> Int64 {
        allNames().filter { Self.creationDate(fromName: $0) != nil }.reduce(into: Int64(0)) { total, name in
            let size = (try? url(for: name).resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            total += Int64(size)
        }
    }

    /// Every file in the directory. Only names this type wrote (they parse as
    /// `creationDate(fromName:)`) are ever deleted, so a misconfigured
    /// directory can't cost anything else.
    private func allNames() -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
    }

    static func creationDate(fromName name: String) -> Date? {
        guard let prefix = name.split(separator: "-", maxSplits: 1).first, let seconds = TimeInterval(prefix) else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }
}

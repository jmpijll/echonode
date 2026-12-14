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
    private let removeItem: @Sendable (URL) throws -> Void

    init(
        directory: URL,
        retention: TimeInterval = Self.retention,
        now: @escaping @Sendable () -> Date = { Date() },
        removeItem: @escaping @Sendable (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) }
    ) {
        self.directory = directory
        self.retention = retention
        self.now = now
        self.removeItem = removeItem
    }

    /// Where the app keeps recordings: its own folder next to the models and
    /// the crash-recovery spool.
    static var defaultDirectory: URL {
        ModelStorage.appSupportDirectory.appending(path: "Recordings", directoryHint: .isDirectory)
    }

    /// Where the recording called `name` lives, or `nil` if `name` is not one
    /// this type could have written (including anything with a path component).
    func url(for name: String) -> URL? {
        guard Self.isRecordingName(name), !directoryIsSymbolicLink else { return nil }
        return directory.appending(path: name, directoryHint: .notDirectory)
    }

    /// A `Recordings` that is itself a symlink is never operated on: resolving
    /// it would make "inside the folder" mean wherever the link points. Checked
    /// with `lstat` semantics, so only the folder's own entry is looked at.
    private var directoryIsSymbolicLink: Bool {
        (try? FileManager.default.attributesOfItem(atPath: directory.path))?[.type] as? FileAttributeType == .typeSymbolicLink
    }

    func contains(_ name: String) -> Bool {
        url(for: name).map { FileManager.default.fileExists(atPath: $0.path) } ?? false
    }

    /// The name of the recording written at `date` by the write called `id`.
    /// Exposed so a caller can reserve the name before the (slow) encode
    /// starts: `HistoryStore` protects a name that way so a folder sweep
    /// already running cannot unlink the file while it is still being written.
    static func fileName(date: Date, id: UUID) -> String {
        "\(Int(date.timeIntervalSince1970))-\(id.uuidString).\(fileExtension)"
    }

    /// The temporary name `name` is written under before it is moved into
    /// place. A sweep has to leave this alone as well as the finished file.
    static func partialFileName(for name: String) -> String {
        name + partialSuffix
    }

    /// Encodes 16 kHz mono `samples` and returns the new file's name. Written
    /// under a temporary name and moved into place, so a crash mid-write can't
    /// leave a half-written recording that looks playable.
    func write(_ samples: [Float]) throws -> String {
        try write(samples, named: Self.fileName(date: now(), id: UUID()))
    }

    /// Encodes `samples` as the recording called `name` — the same write, for a
    /// caller that reserved the name in advance.
    @discardableResult
    func write(_ samples: [Float], named name: String) throws -> String {
        guard !directoryIsSymbolicLink, Self.isRecordingName(name) else { throw CocoaError(.fileWriteInvalidFileName) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let final = directory.appending(path: name, directoryHint: .notDirectory)
        let partial = directory.appending(path: Self.partialFileName(for: name), directoryHint: .notDirectory)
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
    ///
    /// Returns `true` when the file is removed (or was already absent), and
    /// `false` when the name is invalid or the unlink fails (logged so the
    /// remaining file stays retryable on a later reconcile).
    @discardableResult
    func remove(_ name: String) -> Bool {
        guard let url = url(for: name), isContained(url) else { return false }
        do {
            try removeItem(url)
            return true
        } catch {
            if Self.isMissingFileError(error) {
                return true
            }
            Log.audio.error("Failed to remove recording \(name, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    private static func isMissingFileError(_ error: any Error) -> Bool {
        if let cocoaError = error as? CocoaError, cocoaError.code == .fileNoSuchFile {
            return true
        }
        let nsError = error as NSError
        return (nsError.domain == NSCocoaErrorDomain && nsError.code == NSFileNoSuchFileError)
            || (nsError.domain == NSPOSIXErrorDomain && nsError.code == Int(ENOENT))
    }

    /// `url`'s own entry (a symlink is removed itself, never followed) lies in
    /// this folder once symlinks in the folder path are resolved.
    private func isContained(_ url: URL) -> Bool {
        let folder = directory.resolvingSymlinksInPath().standardizedFileURL
        let parent = url.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
        return parent == folder
    }

    /// Deletes every kept recording (including leftovers of an interrupted
    /// write), except the ones named in `keeping` and the ones `excluding`
    /// claims. `excluding` is asked immediately before each file is unlinked,
    /// so a recording that was reserved after the folder was listed — a
    /// dictation recorded while this sweep runs — is left alone. `shouldContinue`
    /// is asked before each delete, so a caller sweeping in the background can
    /// stop the moment something else starts writing.
    ///
    /// Returns the names whose unlink failed so callers can surface or retry
    /// them on the next reconcile.
    @discardableResult
    func removeAll(
        except keeping: Set<String> = [],
        while shouldContinue: () -> Bool = { true },
        excluding excluded: @Sendable (String) -> Bool = { _ in false }
    ) -> [String] {
        var failed: [String] = []
        for name in allNames() where !keeping.contains(name) {
            guard shouldContinue() else { return failed }
            guard !excluded(name) else { continue }
            if !remove(name) {
                failed.append(name)
            }
        }
        return failed
    }

    /// Deletes recordings older than the retention period; returns how many.
    @discardableResult
    func purgeExpired() -> Int {
        let cutoff = now().addingTimeInterval(-retention)
        var removed = 0
        let latest = now().addingTimeInterval(Self.futureTolerance)
        for name in allNames() {
            guard let created = Self.creationDate(fromName: name), created < cutoff || created > latest else { continue }
            if remove(name) {
                removed += 1
            }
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
        guard !directoryIsSymbolicLink else { return [] }
        return ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).filter(Self.isRecordingName)
    }

    static func isRecordingName(_ name: String) -> Bool {
        creationDate(fromName: name) != nil
    }

    /// The date in a recording's name, or `nil` if `name` isn't exactly
    /// `<epoch seconds>-<uuid>.m4a` (optionally with the `.part` suffix).
    /// Scanned by hand: it runs once per file in the folder, and a regex built
    /// per call made a 1,000-file sweep ten times slower.
    static func creationDate(fromName name: String) -> Date? {
        let bytes = Array(name.utf8)
        var index = 0
        var seconds: TimeInterval = 0
        while index < bytes.count, let digit = decimalValue(bytes[index]) {
            seconds = seconds * 10 + TimeInterval(digit)
            index += 1
        }
        guard (1 ... 12).contains(index), index < bytes.count, bytes[index] == UInt8(ascii: "-") else { return nil }
        index += 1
        let uuidLength = 36
        guard bytes.count >= index + uuidLength else { return nil }
        for offset in 0 ..< uuidLength {
            let byte = bytes[index + offset]
            let isDash = [8, 13, 18, 23].contains(offset)
            guard isDash ? byte == UInt8(ascii: "-") : isHexDigit(byte) else { return nil }
        }
        let suffix = bytes[(index + uuidLength)...]
        guard suffix.elementsEqual(Array(".m4a".utf8)) || suffix.elementsEqual(Array(".m4a.part".utf8)) else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }

    private static func decimalValue(_ byte: UInt8) -> Int? {
        (UInt8(ascii: "0") ... UInt8(ascii: "9")).contains(byte) ? Int(byte - UInt8(ascii: "0")) : nil
    }

    private static func isHexDigit(_ byte: UInt8) -> Bool {
        decimalValue(byte) != nil || (UInt8(ascii: "a") ... UInt8(ascii: "f")).contains(byte)
            || (UInt8(ascii: "A") ... UInt8(ascii: "F")).contains(byte)
    }
}

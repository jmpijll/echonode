import AVFoundation
import Foundation
import Observation

/// One playing recording; the seam tests replace so no audio device is needed.
@MainActor protocol RecordingPlayback: AnyObject {
    /// Called on the main actor when playback reaches the end on its own.
    var onFinish: (@MainActor () -> Void)? { get set }
    /// `false` when the recording could not start.
    func play() -> Bool
    func stop()
}

/// `AVAudioPlayer` behind `RecordingPlayback`.
@MainActor final class AVRecordingPlayback: NSObject, RecordingPlayback, AVAudioPlayerDelegate {
    var onFinish: (@MainActor () -> Void)?
    private let player: AVAudioPlayer

    init(url: URL) throws {
        player = try AVAudioPlayer(contentsOf: url)
        super.init()
        player.delegate = self
    }

    func play() -> Bool {
        player.play()
    }

    func stop() {
        player.stop()
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in onFinish?() }
    }
}

/// Plays kept recordings from the Library, one at a time: starting another
/// stops the current one, and `playingName` says which row shows "Stop".
@MainActor @Observable final class RecordingPlayer {
    typealias Factory = @MainActor (URL) throws -> any RecordingPlayback

    private(set) var playingName: String?
    @ObservationIgnored private var playback: (any RecordingPlayback)?
    @ObservationIgnored private let makePlayback: Factory

    init(makePlayback: @escaping Factory = { try AVRecordingPlayback(url: $0) }) {
        self.makePlayback = makePlayback
    }

    /// Plays the recording at `url`, or stops it if it is the one playing.
    func toggle(name: String, url: URL) {
        if playingName == name {
            stop()
            return
        }
        stop()
        do {
            let next = try makePlayback(url)
            next.onFinish = { [weak self] in
                guard self?.playingName == name else { return }
                self?.stop()
            }
            guard next.play() else { return }
            playback = next
            playingName = name
        } catch {
            Log.audio.error("Could not play the recording: \(error.localizedDescription, privacy: .public)")
        }
    }

    func stop() {
        playback?.onFinish = nil
        playback?.stop()
        playback = nil
        playingName = nil
    }
}

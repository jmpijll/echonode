@testable import EchoNode
import Foundation
import Testing

@MainActor
struct RecordingPlayerTests {
    @MainActor
    private final class FakePlayback: RecordingPlayback {
        var onFinish: (@MainActor () -> Void)?
        private(set) var isPlaying = false
        var canPlay = true

        func play() -> Bool {
            isPlaying = canPlay
            return canPlay
        }

        func stop() {
            isPlaying = false
        }
    }

    private final class Made {
        var playbacks: [FakePlayback] = []
        var canPlay = true
    }

    private func makePlayer(_ made: Made) -> RecordingPlayer {
        RecordingPlayer { _ in
            let playback = FakePlayback()
            playback.canPlay = made.canPlay
            made.playbacks.append(playback)
            return playback
        }
    }

    private let url = URL(fileURLWithPath: "/dev/null")

    @Test func playingARecordingMarksItAsPlaying() {
        let made = Made()
        let player = makePlayer(made)

        player.toggle(name: "a", url: url)

        #expect(player.playingName == "a")
        #expect(made.playbacks.last?.isPlaying == true)
    }

    @Test func onlyOneRecordingPlaysAtATime() {
        let made = Made()
        let player = makePlayer(made)

        player.toggle(name: "a", url: url)
        player.toggle(name: "b", url: url)

        #expect(player.playingName == "b")
        #expect(made.playbacks[0].isPlaying == false)
        #expect(made.playbacks[1].isPlaying == true)
    }

    @Test func togglingThePlayingRecordingStopsIt() {
        let made = Made()
        let player = makePlayer(made)

        player.toggle(name: "a", url: url)
        player.toggle(name: "a", url: url)

        #expect(player.playingName == nil)
        #expect(made.playbacks.count == 1)
        #expect(made.playbacks[0].isPlaying == false)
    }

    @Test func aRecordingThatEndsOnItsOwnClearsThePlayingState() {
        let made = Made()
        let player = makePlayer(made)
        player.toggle(name: "a", url: url)

        made.playbacks[0].onFinish?()

        #expect(player.playingName == nil)
    }

    @Test func aRecordingThatCannotStartIsNotMarkedPlaying() {
        let made = Made()
        made.canPlay = false
        let player = makePlayer(made)

        player.toggle(name: "a", url: url)

        #expect(player.playingName == nil)
    }

    @Test func aFactoryErrorLeavesNothingPlaying() {
        struct Boom: Error {}
        let player = RecordingPlayer { _ in throw Boom() }

        player.toggle(name: "a", url: url)

        #expect(player.playingName == nil)
    }

    @Test func stopSilencesWhatIsPlaying() {
        let made = Made()
        let player = makePlayer(made)
        player.toggle(name: "a", url: url)

        player.stop()

        #expect(player.playingName == nil)
        #expect(made.playbacks[0].isPlaying == false)
    }
}

import Foundation
import Synchronization

/// Audio-clock observations, including the final displayed update. Retaining
/// these lets threshold experiments use the same measured partials.
struct StreamingTrace: Codable {
    struct Event: Codable {
        let audioSeconds: Double
        let text: String
        let final: Bool
        let language: String?
        let confidence: Double?
    }

    let events: [Event]
    let callbacks: Int
    let rewrites: Int
    let removedCharacters: Int
    let maximumRemovedCharacters: Int
    let finishSeconds: Double
}

final class PartialProbe: Sendable {
    private struct State {
        var text = ""
        var count = 0
        var rewrites = 0
        var removedCharacters = 0
        var maximumRemovedCharacters = 0
        var audioSeconds = 0.0
        var events: [StreamingTrace.Event] = []
    }

    private let state = Mutex(State())
    private let tracing: Bool

    init(tracing: Bool = false) {
        self.tracing = tracing
    }

    var count: Int {
        state.withLock { $0.count }
    }

    var rewrites: Int {
        state.withLock { $0.rewrites }
    }

    var text: String {
        state.withLock { $0.text }
    }

    func setAudioSeconds(_ seconds: Double) {
        state.withLock { $0.audioSeconds = max(0, seconds) }
    }

    func receive(_ text: String, final: Bool = false) {
        let hypothesis = tracing ? TranscriptLanguageDetector.hypothesis(text) : nil
        state.withLock {
            let prefix = zip($0.text, text).prefix { $0 == $1 }.count
            let removed = $0.text.count - prefix
            if removed > 0 {
                $0.rewrites += 1
                $0.removedCharacters += removed
                $0.maximumRemovedCharacters = max($0.maximumRemovedCharacters, removed)
            }
            $0.text = text
            if !final {
                $0.count += 1
            }
            if tracing {
                $0.events.append(.init(
                    audioSeconds: $0.audioSeconds, text: text, final: final,
                    language: hypothesis?.languageCode, confidence: hypothesis?.confidence
                ))
            }
        }
    }

    func trace(finishSeconds: Double) -> StreamingTrace {
        state.withLock {
            StreamingTrace(
                events: $0.events, callbacks: $0.count, rewrites: $0.rewrites,
                removedCharacters: $0.removedCharacters, maximumRemovedCharacters: $0.maximumRemovedCharacters,
                finishSeconds: finishSeconds
            )
        }
    }
}

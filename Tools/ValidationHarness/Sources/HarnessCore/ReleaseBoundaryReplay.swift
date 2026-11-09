import FluidAudio
import Foundation

/// Best-case audio-segmentation control: decode the same cached FLEURS audio
/// whole and at its known original clip boundaries, always with Auto language.
/// This experiment never changes the app's authoritative whole-clip decoder.
func runReleaseBoundaryReplay(arguments: [String]) async throws {
    guard (1 ... 2).contains(arguments.count) else { throw BoundaryReplayFailure.arguments }
    let idle: Double
    if arguments.count == 2 {
        guard arguments[1].hasPrefix("--idle-seconds="), let value = Double(arguments[1].dropFirst("--idle-seconds=".count)),
              value.isFinite, (0 ... 1800).contains(value) else { throw BoundaryReplayFailure.arguments }
        idle = value
    } else {
        idle = 0
    }
    let cases = try JSONDecoder().decode([BoundaryReplayCase].self, from: Data(contentsOf: URL(fileURLWithPath: arguments[0])))
    guard !cases.isEmpty, Set(cases.map(\.id)).count == cases.count else { throw BoundaryReplayFailure.manifest }
    let files = try latencyModelFiles()
    let directory = try files.require(Repo.parakeetUltra.folderName)
    guard AsrModels.modelsExist(at: directory, version: .ultra) else { throw BoundaryReplayFailure.model }
    let (models, load) = try await timed { try AsrModels.loadLocal(from: directory, version: .ultra) }
    let manager = AsrManager(config: .default, models: models)
    print("boundary_model_load_seconds=\(load)")
    for item in cases {
        let samples = try loadSamples(from: URL(fileURLWithPath: item.audio))
        guard !samples.isEmpty, !item.segments.isEmpty else { throw BoundaryReplayFailure.manifest }
        let whole = try await boundaryDecode(manager, samples)
        var parts: [String] = []
        var previousEnd = 0
        for segment in item.segments {
            guard segment.start.isFinite, segment.seconds.isFinite, segment.start >= 0, segment.seconds > 0,
                  segment.start + segment.seconds <= Double(samples.count) / 16000 + 0.00001
            else { throw BoundaryReplayFailure.manifest }
            let start = Int((segment.start * 16000).rounded())
            let end = start + Int((segment.seconds * 16000).rounded())
            guard start >= previousEnd, end > start, end <= samples.count else { throw BoundaryReplayFailure.manifest }
            try await parts.append(boundaryDecode(manager, Array(samples[start ..< end])))
            previousEnd = end
        }
        let split = parts.joined(separator: " ")
        let row = BoundaryReplayResult(
            id: item.id, language: item.language, boundaries: item.segments.count - 1,
            words: WER.tokens(item.reference).count, wholeWER: WER.compute(reference: item.reference, hypothesis: whole),
            segmentedWER: WER.compute(reference: item.reference, hypothesis: split), whole: whole, segmented: split
        )
        let data = try JSONEncoder().encode(row)
        print(String(decoding: data, as: UTF8.self))
    }
    if idle > 0, let item = cases.last {
        let samples = try loadSamples(from: URL(fileURLWithPath: item.audio))
        print("boundary_idle_begin_seconds=\(idle) at=\(Date.now.ISO8601Format())")
        fflush(stdout)
        try await Task.sleep(for: .seconds(idle), tolerance: .zero)
        let start = ContinuousClock.now
        let result = try await boundaryDecode(manager, samples)
        let duration = start.duration(to: .now).components
        let seconds = Double(duration.seconds) + Double(duration.attoseconds) / 1e18
        print("boundary_after_idle_asr_seconds=\(seconds) at=\(Date.now.ISO8601Format())")
        print("boundary_after_idle_wer=\(WER.compute(reference: item.reference, hypothesis: result))")
    }
}

private func boundaryDecode(_ manager: AsrManager, _ samples: [Float]) async throws -> String {
    let run = await runParakeet(manager: manager, samples: samples, language: nil)
    guard run.error == nil else { throw BoundaryReplayFailure.recognition(run.error ?? "unknown") }
    let text = UnknownTokenFilter.strip(run.transcript)
    guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw BoundaryReplayFailure.recognition("empty") }
    return text
}

private struct BoundaryReplayCase: Decodable {
    let id: String
    let language: String
    let audio: String
    let reference: String
    let segments: [Segment]

    struct Segment: Decodable {
        let start: Double
        let seconds: Double
    }
}

private struct BoundaryReplayResult: Encodable {
    let id: String
    let language: String
    let boundaries: Int
    let words: Int
    let wholeWER: Double
    let segmentedWER: Double
    let whole: String
    let segmented: String
}

private enum BoundaryReplayFailure: Error {
    case arguments, manifest, model, recognition(String)
}

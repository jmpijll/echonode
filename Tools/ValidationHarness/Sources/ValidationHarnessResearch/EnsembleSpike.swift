import FluidAudio
import Foundation
import HarnessCore
import WhisperKit

// M50's research-first spike: "where confidence dips on a segment, re-run
// just that segment through a second engine and reconcile." Parakeet (the
// app's shipped default) is the baseline; Whisper (the app's shipped
// second-strongest engine, per M46's FLEURS table) is the second opinion.
// Real WER delta + real latency cost decide go/no-go — build only if the
// data pays, the same discipline M40–M42 and M47's Cohere round two used.
//
// Run: `swift run -c release ValidationHarnessResearch ensemble --sample 30`
// Output: ./m50-ensemble-report.json (overwritten each run)

/// Same cutoff as `ConfidenceHighlighter.lowConfidenceThreshold` in the main
/// app (`EchoNode/Core/History/ConfidenceHighlighter.swift`) — this package
/// can't import that type directly (separate SPM package, no app-target
/// dependency), so the constant is duplicated with this note as the
/// keep-in-sync marker.
let ensembleLowConfidenceThreshold: Float = 0.7

/// Padding added on each side of a flagged segment's own time range before
/// re-transcribing it — ASR models need surrounding acoustic context to
/// transcribe well; handing them the bare word-length clip a TokenTiming
/// reports would starve them of it.
///
/// 0.75s each side (≥1.5s total even for a single-token segment) — found to
/// be load-bearing, not just generous, while building this spike: WhisperKit
/// `DecodingOptions.windowClipTime` defaults to 1.0s (an anti-hallucination
/// trim off the end of the decode window), and its decode loop's own guard
/// (`seek < seekClipEnd - windowPadding` in `TranscribeTask.run`) never
/// executes at all for a clip at or under that length — no error, no
/// exception, just a silently empty transcript back in ~1ms. A shorter
/// padding (0.3s tried first) reproduced exactly that: 0/6 triggered
/// segments in a first smoke run got a real second opinion.
let ensembleSegmentPadding: TimeInterval = 0.75

/// Adjacent low-confidence tokens within this many seconds of each other
/// merge into one segment (and one second-opinion call) rather than firing
/// a separate re-transcription per token — avoids many tiny, context-starved
/// clips for a run of several low-confidence subword pieces in the same word
/// or short phrase.
let ensembleSegmentMergeGap: TimeInterval = 1.0

struct EnsembleSegment {
    let tokens: [TokenTiming]
    var startTime: TimeInterval {
        tokens.first!.startTime
    }

    var endTime: TimeInterval {
        tokens.map(\.endTime).max()!
    }
}

/// Groups flagged tokens by time-adjacency, then extends every group
/// outward to whole-word boundaries (via FluidAudio's own `isWordBoundary`)
/// before returning. The extension is load-bearing, not cosmetic — a real
/// bug found while building this spike: a flagged run that starts mid-word
/// (a continuation token, e.g. the tail of a mis-heard "Cochamó" split into
/// a confident "Ch" + a low-confidence continuation) left that confident
/// prefix already emitted by the time reconstruction reached the segment,
/// while the second opinion independently re-transcribes the *whole* word
/// from raw audio — prefix included — producing visible duplication
/// ("Ch Chicamoamo", "l'ass l'assouplissementplissement"). Extending every
/// segment to cover whichever whole word(s) it touches means the second
/// opinion always replaces a complete set of words, never a word fragment.
func ensembleSegments(from tokens: [TokenTiming]) -> [EnsembleSegment] {
    let flaggedIndices = tokens.indices.filter { tokens[$0].confidence < ensembleLowConfidenceThreshold }
    guard !flaggedIndices.isEmpty else { return [] }

    var groups: [[Int]] = [[flaggedIndices[0]]]
    for index in flaggedIndices.dropFirst() {
        let lastIndexInGroup = groups[groups.count - 1].last!
        if tokens[index].startTime - tokens[lastIndexInGroup].endTime <= ensembleSegmentMergeGap {
            groups[groups.count - 1].append(index)
        } else {
            groups.append([index])
        }
    }

    var ranges: [ClosedRange<Int>] = groups.map { group in
        var start = group.first!
        var end = group.last!
        while start > 0, !isWordBoundary(tokens[start].token) {
            start -= 1
        }
        while end + 1 < tokens.count, !isWordBoundary(tokens[end + 1].token) {
            end += 1
        }
        return start ... end
    }
    // Word-boundary extension can make two originally-separate groups
    // overlap or touch (both absorb the same word) — merge those before
    // returning, so no token is ever claimed by two segments at once.
    ranges.sort { $0.lowerBound < $1.lowerBound }
    var merged: [ClosedRange<Int>] = []
    for range in ranges {
        if let last = merged.last, range.lowerBound <= last.upperBound + 1 {
            merged[merged.count - 1] = last.lowerBound ... max(last.upperBound, range.upperBound)
        } else {
            merged.append(range)
        }
    }
    return merged.map { EnsembleSegment(tokens: Array(tokens[$0])) }
}

/// A first attempt at this reused `ConfidenceHighlighter`'s own cleaning —
/// strip the "▁" SentencePiece marker, nothing else — and produced a
/// transcript with almost no spaces at all ("ChicamoamoValley-Chile's...").
/// Real cause: this app's shipped Parakeet is the TDT v3 model, whose
/// tokenizer marks a word boundary with a literal leading space character,
/// not "▁" (confirmed by reading FluidAudio's own `isWordBoundary`/
/// `stripWordBoundaryPrefix` in `VocabularyRescorer+Utilities.swift`, which
/// check *both* forms — `ConfidenceHighlighter`'s narrower cleaning has
/// never caught this because it only ever strips a marker for *display*,
/// never rebuilds word boundaries from scratch). Reusing FluidAudio's own
/// exported functions here instead of re-guessing the convention.
private func cleanedToken(_ token: String) -> String {
    stripWordBoundaryPrefix(token)
}

/// Transcribes a padded clip and returns only the second opinion's own
/// words that fall inside the *original, unpadded* flagged span — not its
/// transcription of the whole padded clip.
///
/// This split exists because of a real bug found while building this spike:
/// the second-opinion engine necessarily transcribes the full padded clip
/// (it needs that context to produce anything at all — see
/// `ensembleSegmentPadding`'s doc comment), so splicing its *entire* output
/// over the flagged span duplicated whatever correct words the padding also
/// covered, making every reconciled transcript measurably worse than the
/// untouched baseline. WhisperKit already returns clip-relative
/// `WordTiming.start/.end` (via `wordTimestamps = true`); filtering to only
/// the words overlapping `[flaggedStart, flaggedEnd]` (clip-relative) is
/// what actually isolates a targeted correction.
///
/// Overlap is a *midpoint* test, not "any overlap at all" — a second real
/// bug found here: Whisper's own word-boundary timestamps don't line up
/// exactly with Parakeet's, so even a few tens of milliseconds of edge
/// overlap with a neighboring (already-correct) word pulled that whole
/// neighboring word into the second opinion too, duplicating it once the
/// splice landed ("de de sociaalste katten. katten en", "with with a
/// heel"). Requiring a word's *center* to fall inside the flagged span is
/// far less sensitive to that boundary jitter.
func secondOpinionForFlaggedSpan(
    pipe: WhisperKit, clip: [Float], language: String, clipStartTime: TimeInterval, flaggedStart: TimeInterval, flaggedEnd: TimeInterval
) async -> (text: String, elapsedSeconds: Double, error: String?) {
    var options = DecodingOptions(language: language, detectLanguage: false)
    options.wordTimestamps = true
    do {
        let (results, elapsed) = try await timed { try await pipe.transcribe(audioArray: clip, decodeOptions: options) }
        let words = results.flatMap(\.segments).compactMap(\.words).flatMap(\.self)
        let relStart = Float(flaggedStart - clipStartTime)
        let relEnd = Float(flaggedEnd - clipStartTime)
        let overlapping = words.filter { word in
            let midpoint = (word.start + word.end) / 2
            return midpoint >= relStart && midpoint < relEnd
        }
        let text = overlapping.map(\.word).joined().trimmingCharacters(in: .whitespacesAndNewlines)
        return (text, elapsed, nil)
    } catch {
        return ("", 0, "\(error)")
    }
}

/// Rebuilds the transcript by walking Parakeet's own ordered token array —
/// not by searching for token text inside the already-detokenized string.
///
/// A real bug found while building this spike is why: text search doesn't
/// work here because subword tokenization means many individually-flagged
/// low-confidence tokens are single-character or punctuation fragments
/// (e.g. "h" as the piece a mis-heard "herstellen" split into) — searching
/// for `"h"` inside a full transcript matches the *first* "h" anywhere
/// (often the "H" starting the sentence), silently corrupting the wrong
/// spot. Since Parakeet's tokens already carry a well-defined order and a
/// word-boundary marker (see `cleanedToken`'s doc comment for which one,
/// found the hard way), walking that array directly and substituting whole
/// flagged segments in place sidesteps text search — and therefore this
/// class of bug — entirely. Word-level readability (exact spacing/casing/punctuation
/// around a substituted segment) is not preserved perfectly, but this
/// reconstruction only needs to be accurate enough for `WER.compute` (which
/// itself lowercases and strips punctuation before comparing) to measure
/// real content correctness, not to be shippable output.
func reconstruct(tokens: [TokenTiming], segments: [EnsembleSegment], secondOpinions: [String]) -> String {
    let segmentStartTimes = Set(segments.map(\.startTime))
    var secondOpinionByStart: [TimeInterval: String] = [:]
    for (segment, opinion) in zip(segments, secondOpinions) {
        secondOpinionByStart[segment.startTime] = opinion
    }

    var words: [String] = []
    var index = 0
    while index < tokens.count {
        let token = tokens[index]
        if segmentStartTimes.contains(token.startTime), let segment = segments.first(where: { $0.startTime == token.startTime }) {
            let opinion = (secondOpinionByStart[token.startTime] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !opinion.isEmpty {
                words.append(opinion)
            } else {
                // No usable second opinion (e.g. the clip produced no
                // overlapping words) — fall back to the original tokens
                // rather than dropping content silently.
                words.append(segment.tokens.map { cleanedToken($0.token) }.joined())
            }
            index += segment.tokens.count
        } else {
            let cleaned = cleanedToken(token.token)
            if isWordBoundary(token.token) || words.isEmpty {
                words.append(cleaned)
            } else {
                words[words.count - 1] += cleaned
            }
            index += 1
        }
    }
    return words.joined(separator: " ")
}

struct EnsembleRecord: Codable {
    let id: String
    let language: String
    let reference: String
    let baselineTranscript: String
    let baselineWER: Double
    let segmentCount: Int
    let reconciledTranscript: String
    let reconciledWER: Double
    let baselineElapsedSeconds: Double
    let secondOpinionElapsedSeconds: Double
}

struct EnsembleReport: Codable {
    let generatedAtISO8601: String
    let itemCount: Int
    let triggeredCount: Int
    let meanBaselineWERAll: Double
    let meanReconciledWERAll: Double
    let meanBaselineWERTriggered: Double
    let meanReconciledWERTriggered: Double
    let meanSecondOpinionSecondsPerTriggeredItem: Double
    let meanSecondOpinionSecondsAmortizedAcrossAllItems: Double
    let records: [EnsembleRecord]
}

func runEnsembleSpike(samplePerLanguage: Int) async throws {
    try await Fleurs.fetch(languages: ["en", "nl", "de", "fr", "es"])
    print("Loading Parakeet + Whisper…")
    let parakeet = try await loadParakeet()
    let whisper = try await loadWhisper()

    var records: [EnsembleRecord] = []
    for language in ["en", "nl", "de", "fr", "es"] {
        let items = try Fleurs.manifest(language: language, sample: samplePerLanguage, seed: 50)
        print("\n=== \(language): \(items.count) items ===")
        for item in items {
            let samples = try loadSamples(from: item.audioURL)
            var state = try await TdtDecoderState(decoderLayers: parakeet.decoderLayerCount)
            let hint = Language(rawValue: language)
            let (result, baselineElapsed) = try await timed {
                try await parakeet.transcribe(samples, decoderState: &state, language: hint)
            }
            let baselineTranscript = result.text
            let baselineWER = WER.compute(reference: item.reference, hypothesis: baselineTranscript)
            let timings = result.tokenTimings ?? []
            let segments = ensembleSegments(from: timings)

            guard !segments.isEmpty else {
                records.append(EnsembleRecord(
                    id: item.id, language: language, reference: item.reference,
                    baselineTranscript: baselineTranscript, baselineWER: baselineWER, segmentCount: 0,
                    reconciledTranscript: baselineTranscript, reconciledWER: baselineWER,
                    baselineElapsedSeconds: baselineElapsed, secondOpinionElapsedSeconds: 0
                ))
                continue
            }

            var secondOpinions: [String] = []
            var secondOpinionElapsed = 0.0
            for segment in segments {
                let padStart = max(0, segment.startTime - ensembleSegmentPadding)
                let padEnd = segment.endTime + ensembleSegmentPadding
                let startIdx = Int(padStart * sampleRate)
                let endIdx = min(samples.count, Int(padEnd * sampleRate))
                guard startIdx < endIdx else {
                    secondOpinions.append("")
                    continue
                }
                let clip = Array(samples[startIdx ..< endIdx])
                let (text, elapsed, error) = await secondOpinionForFlaggedSpan(
                    pipe: whisper, clip: clip, language: language, clipStartTime: padStart,
                    flaggedStart: segment.startTime, flaggedEnd: segment.endTime
                )
                if let error {
                    print("    [debug] \(item.id) second-opinion error: \(error)")
                }
                secondOpinionElapsed += elapsed
                secondOpinions.append(text)
            }

            let reconciledTranscript = reconstruct(tokens: timings, segments: segments, secondOpinions: secondOpinions)
            let reconciledWER = WER.compute(reference: item.reference, hypothesis: reconciledTranscript)

            print(
                "  \(item.id): baseline \(String(format: "%.1f%%", baselineWER * 100)) → "
                    + "reconciled \(String(format: "%.1f%%", reconciledWER * 100)) "
                    + "(\(segments.count) segment(s), +\(String(format: "%.2fs", secondOpinionElapsed)))"
            )

            records.append(EnsembleRecord(
                id: item.id, language: language, reference: item.reference,
                baselineTranscript: baselineTranscript, baselineWER: baselineWER, segmentCount: segments.count,
                reconciledTranscript: reconciledTranscript, reconciledWER: reconciledWER,
                baselineElapsedSeconds: baselineElapsed, secondOpinionElapsedSeconds: secondOpinionElapsed
            ))
        }
    }

    let triggered = records.filter { $0.segmentCount > 0 }
    func mean(_ values: [Double]) -> Double {
        values.isEmpty ? 0 : values.reduce(0, +) / Double(values.count)
    }

    let report = EnsembleReport(
        generatedAtISO8601: ISO8601DateFormatter().string(from: Date()),
        itemCount: records.count,
        triggeredCount: triggered.count,
        meanBaselineWERAll: mean(records.map(\.baselineWER)),
        meanReconciledWERAll: mean(records.map(\.reconciledWER)),
        meanBaselineWERTriggered: mean(triggered.map(\.baselineWER)),
        meanReconciledWERTriggered: mean(triggered.map(\.reconciledWER)),
        meanSecondOpinionSecondsPerTriggeredItem: mean(triggered.map(\.secondOpinionElapsedSeconds)),
        meanSecondOpinionSecondsAmortizedAcrossAllItems: mean(records.map(\.secondOpinionElapsedSeconds)),
        records: records
    )

    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    let outputURL = URL(fileURLWithPath: "m50-ensemble-report.json")
    try encoder.encode(report).write(to: outputURL)

    print("\n=== M50 ensemble spike summary ===")
    print(
        "Items: \(report.itemCount), triggered ensemble: \(report.triggeredCount) (\(String(format: "%.0f%%", Double(report.triggeredCount) / Double(max(report.itemCount, 1)) * 100)))"
    )
    print(
        "Mean WER, ALL items:       baseline \(String(format: "%.2f%%", report.meanBaselineWERAll * 100)) → reconciled \(String(format: "%.2f%%", report.meanReconciledWERAll * 100))"
    )
    print(
        "Mean WER, TRIGGERED items: baseline \(String(format: "%.2f%%", report.meanBaselineWERTriggered * 100)) → reconciled \(String(format: "%.2f%%", report.meanReconciledWERTriggered * 100))"
    )
    print("Mean second-opinion latency per triggered item: \(String(format: "%.2fs", report.meanSecondOpinionSecondsPerTriggeredItem))")
    print(
        "Mean second-opinion latency amortized across ALL items: \(String(format: "%.3fs", report.meanSecondOpinionSecondsAmortizedAcrossAllItems))"
    )
    print("Full report: \(outputURL.path)")
}

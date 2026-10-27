import FluidAudio
import Foundation

// MeetingSpike selftest
// MeetingSpike fm-info
// MeetingSpike asr <audio.wav> <words.json>
// MeetingSpike diarize <audio.wav> <reference.rttm> <turns.json> [clusteringThreshold]
// MeetingSpike merge <words.json> <turns.json> <transcript.txt>
// MeetingSpike summarize <transcript.txt> <summary.md> [chunkTokens]

let arguments = CommandLine.arguments
guard arguments.count >= 2 else {
    print("usage: MeetingSpike <fm-info|asr|diarize|merge|summarize> ...")
    exit(64)
}

do {
    switch arguments[1] {
    case "selftest":
        print(runSelfTest() ? "selftest passed" : "selftest FAILED")
        exit(runSelfTest() ? 0 : 1)
    case "fm-info":
        try await runFoundationModelsInfo()
    case "asr":
        try await runASR(audio: arguments[2], out: arguments[3])
    case "diarize":
        let threshold = arguments.count > 5 ? Double(arguments[5]) : nil
        try await runDiarization(audio: arguments[2], rttm: arguments[3], out: arguments[4], threshold: threshold)
    case "merge":
        try runMerge(words: arguments[2], turns: arguments[3], out: arguments[4])
    case "summarize":
        let chunk = arguments.count > 4 ? Int(arguments[4]) : nil
        try await runSummarize(transcript: arguments[2], out: arguments[3], chunkTokens: chunk)
    default:
        print("unknown command \(arguments[1])")
        exit(64)
    }
} catch {
    print("error: \(error)")
    exit(1)
}

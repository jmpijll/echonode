import FluidAudio
import Foundation

/// Measures the same Auto session helper compiled by the app and harness.
final class FinalReplayExperiment {
    private let directory: URL
    private var primary: StreamingUnifiedAsrManager?

    init(directory: URL) {
        self.directory = directory
    }

    func run(_ samples: [Float], realTime: Bool) async throws -> (String, StreamingTrace) {
        if primary == nil {
            primary = try await NemotronUnified.load(language: .auto, directory: directory, localOnly: true, progress: { _ in })
        }
        let directory = directory
        let session = NemotronAutoSession(primary: primary!, loadCandidate: { language in
            try await NemotronUnified.load(language: language, directory: directory, localOnly: true, progress: { _ in })
        })
        let display = PartialProbe(tracing: true)
        try await session.begin()
        await session.setPartialCallback { display.receive($0) }
        let captureStart = Date()
        display.startCaptureClock(captureStart)
        do {
            for start in stride(from: 0, to: samples.count, by: 2560) {
                let end = min(start + 2560, samples.count)
                let audioSeconds = Double(end) / 16000
                if realTime {
                    let remaining = audioSeconds - Date().timeIntervalSince(captureStart)
                    if remaining > 0 {
                        try await Task.sleep(for: .seconds(remaining))
                    }
                }
                display.setAudioSeconds(audioSeconds)
                let workStart = Date()
                try await session.appendSamples(Array(samples[start ..< end]))
                display.recordWork(seconds: Date().timeIntervalSince(workStart), audioSeconds: audioSeconds)
            }
            let finishStart = Date()
            let result = try await session.finish()
            let finishSeconds = Date().timeIntervalSince(finishStart)
            display.receive(result.text, final: true)
            let release = realTime ? max(0, Date().timeIntervalSince(captureStart) - Double(samples.count) / 16000) : nil
            return (result.text, display.trace(finishSeconds: finishSeconds, realTimeReleaseSeconds: release))
        } catch {
            await session.cancel()
            throw error
        }
    }
}

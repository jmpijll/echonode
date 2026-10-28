import FluidAudio
import Foundation
import WhisperKit

/// One engine per process. Repeat the process for independent cold loads;
/// each process also reports its first and subsequent inferences separately.
func runLatency(arguments: [String]) async throws {
    guard arguments.count >= 2,
          arguments.dropFirst(2)
          .allSatisfy({
              $0 == "--prepare" || $0 == "--prewarm" || $0 == "--gpu" || $0 == "--ane" || $0 == "--gpu-cpu" || $0 == "--cpu-decoder" })
    else {
        throw NSError(
            domain: "latency",
            code: 1,
            userInfo: [
                NSLocalizedDescriptionKey: "Usage: latency <parakeet|ultra|whisper|nemotron|apple|apple-streaming> <16kHz audio file> [--prepare] [--prewarm] [--gpu|--ane|--gpu-cpu|--cpu-decoder]"
            ]
        )
    }
    let engine = arguments[0]
    guard !arguments.contains("--prepare") || engine == "apple-streaming" else {
        throw NSError(domain: "latency", code: 4, userInfo: [NSLocalizedDescriptionKey: "--prepare is for apple-streaming"])
    }
    guard !arguments.contains("--prewarm") || engine == "whisper" else {
        throw NSError(domain: "latency", code: 5, userInfo: [NSLocalizedDescriptionKey: "--prewarm is for whisper"])
    }
    guard !(arguments.contains("--gpu") || arguments.contains("--ane") || arguments.contains("--gpu-cpu") || arguments
        .contains("--cpu-decoder")) || engine == "whisper" else {
        throw NSError(domain: "latency", code: 7, userInfo: [NSLocalizedDescriptionKey: "Compute modes are for whisper"])
    }
    guard arguments.filter({ ["--gpu", "--ane", "--gpu-cpu", "--cpu-decoder"].contains($0) }).count <= 1 else {
        throw NSError(domain: "latency", code: 8, userInfo: [NSLocalizedDescriptionKey: "Choose one compute mode"])
    }
    let samples = try loadSamples(from: URL(fileURLWithPath: arguments[1]))
    print("engine=\(engine) audio_seconds=\(Double(samples.count) / sampleRate)")
    switch engine {
    case "parakeet", "ultra":
        let variant: AuditionVariant = engine == "ultra" ? .ultra : .v3
        let (directory, lookup) = try await timed {
            let files = try latencyModelFiles()
            let directory = try files.require(engine == "ultra" ? Repo.parakeetUltra.folderName : Repo.parakeetV3.folderName)
            guard AsrModels.modelsExist(at: directory, version: variant.version) else {
                throw LatencyModelFiles.Failure.missingAsset(directory.lastPathComponent)
            }
            return directory
        }
        let (models, coreML) = try await timed { try AsrModels.loadLocal(from: directory, version: variant.version) }
        let manager = AsrManager(config: .default, models: models)
        print("cached_file_check_seconds=\(lookup)")
        print("coreml_load_seconds=\(coreML)")
        print("load_seconds=\(lookup + coreML)")
        for index in 0 ..< 6 {
            let result = await runParakeet(manager: manager, samples: samples, language: "en")
            try reportLatency(result, index: index)
        }
    case "whisper":
        let (model, load) = try await timed {
            let whisperModelsRoot = try latencyModelFiles().directory
            guard let folder = WhisperModelFolder.existing(
                variant: "large-v3-v20240930_turbo_632MB", downloadBase: whisperModelsRoot
            ) else {
                throw NSError(domain: "latency", code: 6, userInfo: [NSLocalizedDescriptionKey: "No complete cached Whisper model"])
            }
            guard WhisperTokenizerStorage(modelsDirectory: whisperModelsRoot).isComplete else {
                throw LatencyModelFiles.Failure.missingAsset("Whisper tokenizer")
            }
            let config = harnessWhisperConfiguration(modelFolder: folder, modelsRoot: whisperModelsRoot)
            config.prewarm = arguments.contains("--prewarm") ? true : nil
            if arguments.contains("--gpu") {
                config.computeOptions = ModelComputeOptions(
                    melCompute: .cpuAndGPU, audioEncoderCompute: .cpuAndGPU, textDecoderCompute: .cpuAndGPU
                )
            } else if arguments.contains("--gpu-cpu") {
                config.computeOptions = ModelComputeOptions(audioEncoderCompute: .cpuAndGPU, textDecoderCompute: .cpuOnly)
            } else if arguments.contains("--cpu-decoder") {
                config.computeOptions = ModelComputeOptions(textDecoderCompute: .cpuOnly)
            } else if arguments.contains("--ane") {
                config.computeOptions = ModelComputeOptions()
            }
            let compute = config.computeOptions ?? ModelComputeOptions()
            print("encoder_compute_raw=\(compute.audioEncoderCompute.rawValue) decoder_compute_raw=\(compute.textDecoderCompute.rawValue)")
            print("prewarm=\(config.prewarm == true)")
            return try await WhisperKit(config)
        }
        print("load_seconds=\(load)")
        print("decoder_load_seconds=\(model.currentTimings.decoderLoadTime)")
        print("encoder_load_seconds=\(model.currentTimings.encoderLoadTime)")
        print("prewarm_load_seconds=\(model.currentTimings.prewarmLoadTime)")
        for index in 0 ..< 6 {
            let result = await runWhisper(pipe: model, samples: samples, language: "en", terms: [])
            try reportLatency(result, index: index)
        }
    case "nemotron":
        let (manager, load) = try await timed { try await loadCachedLatencyNemotron() }
        print("load_seconds=\(load)")
        for index in 0 ..< 6 {
            let result = await runNemotron(manager: manager, samples: samples, language: "en", chunked: true)
            try reportLatency(result, index: index)
        }
    case "apple", "apple-streaming":
        for index in 0 ..< 6 {
            let (result, wall) = await timed {
                if engine == "apple" {
                    return await runAppleSpeech(samples: samples, language: "en", terms: [], installAssets: false)
                }
                return await runAppleSpeechStreaming(
                    samples: samples, language: "en", terms: [], chunked: true, prepare: arguments.contains("--prepare"),
                    installAssets: false
                )
            }
            print("total_\(index == 0 ? "first" : "warm")_seconds=\(wall)")
            try reportLatency(result, index: index)
        }
    default:
        throw NSError(domain: "latency", code: 2, userInfo: [NSLocalizedDescriptionKey: "Unknown engine: \(engine)"])
    }
}

private func reportLatency(_ result: EngineRun, index: Int) throws {
    if let error = result.error {
        throw NSError(domain: "latency", code: 3, userInfo: [NSLocalizedDescriptionKey: error])
    }
    print("inference_\(index == 0 ? "first" : "warm")_seconds=\(result.elapsedSeconds)")
}

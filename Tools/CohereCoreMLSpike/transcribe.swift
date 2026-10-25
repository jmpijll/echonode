import AVFoundation
import CoreML
import Foundation

// M47 Cohere-CoreML-adapter spike (2026-07-24) — reference code, not a build
// target. Preserved because the hard part (exact tensor shapes, the
// prompt-token template, the KV-cache decode loop) was reverse-engineered
// from `coreml_manifest.json` + live `MLModel` introspection and isn't
// documented anywhere upstream — re-deriving it would cost real time.
//
// Result (2026-07-24, see docs/M47-MODEL-LANDSCAPE.md for full detail):
// a from-scratch driver against BarathwajAnandan/cohere-transcribe-03-2026-
// CoreML-4bit (Apache-2.0 — NOT the 6/8bit/fp16 siblings, which are the
// same uploader's GPL-3.0 conversions) worked on the FIRST real end-to-end
// run: byte-perfect transcripts on en/nl/de test sentences, then validated
// against 75 real FLEURS clips (15/language, 5 languages, zero errors):
// en 4.8% / nl 7.6% / de 2.9% / fr 7.2% / es 4.2% WER — matching the
// official reference weights closely (proving the conversion + this driver
// are both faithful), and beating every other measured engine on German.
// Warm per-utterance latency ~1.2-1.3s for ~3.5-4.4s audio (~3x real-time)
// with this completely unoptimized, one-token-at-a-time Swift loop.
//
// NOT done: >30s audio chunking (manifest specifies 30s windows + 5s
// overlap for longer input — untested here), a live-streaming variant
// (the decoder_cached design's static KV buffer + explicit step counter is
// actually well-suited to genuine incremental append, arguably better than
// Qwen3's shipped StreamingASR — see that spike's own findings), and
// wrapping this as an EchoNode `TranscriptionEngine` conformance.
//
// To re-run: download BarathwajAnandan/cohere-transcribe-03-2026-CoreML-4bit
// (Apache-2.0, ~1GB, 5 .mlpackage files + coreml_manifest.json), compile
// each with `xcrun coremlcompiler compile <name>.mlpackage .`, place the
// resulting .mlmodelc directories + coreml_manifest.json next to this file,
// then `swift transcribe.swift <audio.wav> <lang>` or
// `swift transcribe.swift fleurs <manifest.json> [perLang]` (the latter
// reuses Tools/ValidationHarness's bench-manifest.json for a real WER
// check). MLModelConfiguration.computeUnits = .cpuAndGPU is required — the
// uploader's own benchmark JSON documents ANE cold-compile of palettized
// weights for this model family taking 16-50 minutes.

let base = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let manifestData = try Data(contentsOf: base.appendingPathComponent("coreml_manifest.json"))
let manifest = try JSONSerialization.jsonObject(with: manifestData) as! [String: Any]
let idToToken = manifest["id_to_token"] as! [String]
let promptIds = (manifest["prompt_ids"] as! [Int]).map { Int32($0) }
let eosId = Int32(manifest["eos_token_id"] as! Int)
let decoderMaxLen = manifest["decoder_max_len"] as! Int // 108
let defaultMaxNewTokens = manifest["default_max_new_tokens"] as! Int // 96
let maxAudioSamples = manifest["max_audio_samples"] as! Int // 480000 (30s)

func languageTokenId(_ code: String) -> Int32 {
    Int32(idToToken.firstIndex(of: "<|\(code)|>")!)
}

let config = MLModelConfiguration()
config.computeUnits = .cpuAndGPU

func load(_ name: String) throws -> MLModel {
    try MLModel(contentsOf: base.appendingPathComponent("\(name).mlmodelc"), configuration: config)
}

print("Loading 5 CoreML models (.cpuAndGPU)...")
let frontend = try load("cohere_frontend")
let encoder = try load("cohere_encoder")
let crossKV = try load("cohere_cross_kv_projector")
let decoderFullseq = try load("cohere_decoder_fullseq_masked") // loaded, unused: validation-only path per the model card
let decoderCached = try load("cohere_decoder_cached")
print("Ready.")
_ = decoderFullseq

func loadSamples(url: URL) throws -> [Float] {
    let file = try AVAudioFile(forReading: url)
    guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false),
          let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(file.length))
    else { throw NSError(domain: "cohere", code: 1) }
    if file.processingFormat.sampleRate == 16000, file.processingFormat.channelCount == 1 {
        try file.read(into: buffer)
    } else {
        guard let converter = AVAudioConverter(from: file.processingFormat, to: format) else {
            throw NSError(domain: "cohere", code: 2)
        }
        let input = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
        try file.read(into: input)
        var conversionError: NSError?
        converter.convert(to: buffer, error: &conversionError) { _, status in
            status.pointee = .haveData
            return input
        }
        if let conversionError {
            throw conversionError
        }
    }
    guard let channel = buffer.floatChannelData?[0] else { return [] }
    return Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
}

func mlArray(_ shape: [Int], _ dataType: MLMultiArrayDataType = .float16) throws -> MLMultiArray {
    try MLMultiArray(shape: shape.map { NSNumber(value: $0) }, dataType: dataType)
}

func transcribe(samples: [Float], language: String) throws -> String {
    // 1. Frontend: pad/truncate to max_audio_samples (30s), run mel extraction.
    var padded = samples
    if padded.count > maxAudioSamples {
        padded = Array(padded.prefix(maxAudioSamples))
    }
    let audioLen = Int32(padded.count)
    if padded.count < maxAudioSamples {
        padded.append(contentsOf: repeatElement(0, count: maxAudioSamples - padded.count))
    }

    let audioSamplesArr = try mlArray([1, maxAudioSamples], .float16)
    for (i, s) in padded.enumerated() {
        audioSamplesArr[i] = NSNumber(value: s)
    }
    let audioLengthArr = try mlArray([1], .int32)
    audioLengthArr[0] = NSNumber(value: audioLen)

    let frontendOut = try frontend.prediction(from: MLDictionaryFeatureProvider(dictionary: [
        "audio_samples": audioSamplesArr, "audio_length": audioLengthArr
    ]))
    let features = frontendOut.featureValue(for: "var_6916")!.multiArrayValue! // [1,128,3001] mel
    let featureLen = frontendOut.featureValue(for: "cast_2")!.multiArrayValue!

    // 2. Encoder.
    let encoderOut = try encoder.prediction(from: MLDictionaryFeatureProvider(dictionary: [
        "input_features": features, "feature_length": featureLen
    ]))
    let hiddenStates = encoderOut.featureValue(for: "var_8638")!.multiArrayValue! // [1,376,1024]
    let encoderLen = encoderOut.featureValue(for: "cast_353")!.multiArrayValue!
    let encoderFrames = hiddenStates.shape[1].intValue // 376

    // 3. Cross-KV projector — precompute cross-attention K/V once per utterance
    // (avoids recomputing it on every decode step, the whole point of the
    // "cached" decoder vs. the "fullseq_masked" one).
    let crossOut = try crossKV.prediction(from: MLDictionaryFeatureProvider(dictionary: [
        "encoder_hidden_states": hiddenStates
    ]))
    let crossK = crossOut.featureValue(for: "var_356")!.multiArrayValue! // [8,8,376,128] (layers,heads,frames,head_dim)
    let crossV = crossOut.featureValue(for: "var_359")!.multiArrayValue!

    // Cross-attention mask: [1,1,1,encoderFrames], 0 for valid frames, -1e4 for padding.
    let validEncoderFrames = encoderLen[0].intValue
    let crossMask = try mlArray([1, 1, 1, encoderFrames], .float16)
    for i in 0 ..< encoderFrames {
        crossMask[i] = NSNumber(value: Float(i < validEncoderFrames ? 0 : -1e4))
    }

    // 4. Build the language-conditioned prompt. `prompt_ids` from the
    // manifest decodes to:
    //   ▁ <|startofcontext|> <|startoftranscript|> <|emo:undefined|> <|en|> <|en|> <|pnc|> <|noitn|> <|notimestamp|> <|nodiarize|>
    // — the language token appears TWICE, at indices 4 and 5. Substituting
    // both with the target language's token id is what conditions the
    // model's output language (verified: en/nl/de all correct this way).
    let langId = languageTokenId(language)
    var promptTokens = promptIds
    promptTokens[4] = langId
    promptTokens[5] = langId

    // 5. Autoregressive decode via the *cached* decoder: a static
    // [8,8,decoderMaxLen,128] self-attention KV buffer + an explicit `step`
    // scalar (the model writes into the buffer at `step` and returns the
    // updated buffer — a fixed-size ring, not a growing array). Feed the
    // prompt tokens first to warm the cache (their own predicted-next-token
    // outputs are discarded except the very last, which is the real first
    // generated token), then greedy-decode until EOS or the token budget.
    var cacheK = try mlArray([8, 8, decoderMaxLen, 128], .float16)
    var cacheV = try mlArray([8, 8, decoderMaxLen, 128], .float16)
    for i in 0 ..< cacheK.count {
        cacheK[i] = 0
        cacheV[i] = 0
    }

    var generated: [Int32] = []
    var step = 0

    func decodeStep(inputId: Int32) throws -> Int32 {
        let inputIdArr = try mlArray([1, 1], .int32)
        inputIdArr[0] = NSNumber(value: inputId)
        let stepArr = try mlArray([1], .int32)
        stepArr[0] = NSNumber(value: Int32(step))
        let out = try decoderCached.prediction(from: MLDictionaryFeatureProvider(dictionary: [
            "input_id": inputIdArr, "step": stepArr,
            "cache_k": cacheK, "cache_v": cacheV,
            "cross_k": crossK, "cross_v": crossV,
            "cross_attention_mask": crossMask
        ]))
        cacheK = out.featureValue(for: "var_2623")!.multiArrayValue!
        cacheV = out.featureValue(for: "var_2626")!.multiArrayValue!
        let logits = out.featureValue(for: "var_2620")!.multiArrayValue! // [1, 16384]
        step += 1
        var bestId: Int32 = 0
        var bestVal = -Float.infinity
        for i in 0 ..< logits.count {
            let v = logits[i].floatValue
            if v > bestVal {
                bestVal = v
                bestId = Int32(i)
            }
        }
        return bestId
    }

    var nextToken: Int32 = 0
    for token in promptTokens {
        nextToken = try decodeStep(inputId: token)
    }
    generated.append(nextToken)

    while generated.count < defaultMaxNewTokens, step < decoderMaxLen, nextToken != eosId {
        nextToken = try decodeStep(inputId: nextToken)
        generated.append(nextToken)
    }

    return generated
        .filter { $0 != eosId && Int($0) < idToToken.count }
        .map { idToToken[Int($0)] }
        .filter { !$0.hasPrefix("<|") && $0 != "<pad>" && $0 != "<unk>" }
        .joined()
        .replacingOccurrences(of: "▁", with: " ")
        .trimmingCharacters(in: .whitespaces)
}

// MARK: - CLI

func wordTokens(_ t: String) -> [String] {
    t.lowercased().map { $0.isLetter || $0.isNumber ? $0 : " " }
        .reduce(into: "") { $0.append($1) }.split(separator: " ").map(String.init)
}

func wer(_ ref: String, _ hyp: String) -> Double {
    let r = wordTokens(ref)
    let h = wordTokens(hyp)
    if r.isEmpty, h.isEmpty {
        return 0
    }
    if r.isEmpty {
        return Double(h.count)
    }
    var prev = Array(0 ... h.count)
    var cur = [Int](repeating: 0, count: h.count + 1)
    for i in 1 ... r.count {
        cur[0] = i
        for j in 1 ... h.count {
            let cost = r[i - 1] == h[j - 1] ? 0 : 1
            cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + cost)
        }
        swap(&prev, &cur)
    }
    return Double(prev[h.count]) / Double(max(r.count, 1))
}

struct ManifestItem: Decodable {
    let id: String
    let audio: String
    let language: String
    let source: String
    let reference: String
}

let arguments = CommandLine.arguments

if arguments.count >= 2, arguments[1] == "fleurs" {
    guard arguments.count > 2 else {
        print("Usage: swift transcribe.swift fleurs <bench-manifest.json> [perLang]")
        exit(1)
    }
    let manifestPath = arguments[2]
    let perLang = arguments.count > 3 ? Int(arguments[3])! : 15
    let benchManifest = try JSONDecoder().decode([ManifestItem].self, from: Data(contentsOf: URL(fileURLWithPath: manifestPath)))
    var byLang: [String: [ManifestItem]] = [:]
    for item in benchManifest where item.source == "fleurs" {
        byLang[item.language, default: []].append(item)
    }
    var results: [String: [Double]] = [:]
    for language in ["en", "nl", "de", "fr", "es"] {
        guard let items = byLang[language]?.prefix(perLang) else { continue }
        print("\n=== \(language): \(items.count) FLEURS clips ===")
        for item in items {
            do {
                let samples = try loadSamples(url: URL(fileURLWithPath: item.audio))
                let text = try transcribe(samples: samples, language: language)
                let w = wer(item.reference, text)
                results[language, default: []].append(w)
                print("  \(item.id): wer=\(String(format: "%.1f%%", w * 100)) text=\(text.prefix(60))")
            } catch {
                print("  \(item.id): ERROR \(error)")
                results[language, default: []].append(1.0)
            }
        }
    }
    print("\n=== Cohere CoreML adapter — FLEURS WER summary ===")
    for (language, wers) in results.sorted(by: { $0.key < $1.key }) {
        let mean = wers.reduce(0, +) / Double(wers.count)
        print("\(language): \(String(format: "%.1f%%", mean * 100)) (n=\(wers.count))")
    }
} else {
    guard arguments.count >= 2, arguments.count % 2 == 1 else {
        print("Usage: swift transcribe.swift <audio1.wav> <lang1> [<audio2.wav> <lang2> ...]")
        print("       swift transcribe.swift fleurs <manifest.json> [perLang]")
        exit(1)
    }
    var pairs: [(String, String)] = []
    var i = 1
    while i < arguments.count {
        pairs.append((arguments[i], arguments[i + 1]))
        i += 2
    }

    for (path, language) in pairs {
        let samples = try loadSamples(url: URL(fileURLWithPath: path))
        print("\n--- \(path) (\(language)), \(Double(samples.count) / 16000.0)s ---")
        let start = Date()
        let text = try transcribe(samples: samples, language: language)
        print("Elapsed: \(Date().timeIntervalSince(start))s")
        print("TRANSCRIPT: \(text)")
    }
}

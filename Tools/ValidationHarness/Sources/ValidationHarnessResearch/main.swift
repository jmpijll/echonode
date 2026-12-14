// Historical research lives here so the standing validation executable stays
// focused: M44's engine gauntlet, M50's second-opinion ensemble and M52's
// ambient-vocabulary spike are reproducible evidence, not production paths.
// Run from the package directory (they read the same .corpus/ audio and models
// as the main harness):
//   swift run -c release ValidationHarnessResearch m44
//   swift run -c release ValidationHarnessResearch ensemble --sample 30
//   swift run -c release ValidationHarnessResearch ambient-vocab

let arguments = Array(CommandLine.arguments.dropFirst())

func sampleArgument(default fallback: Int) -> Int {
    guard let index = arguments.firstIndex(of: "--sample"), index + 1 < arguments.count,
          let value = Int(arguments[index + 1])
    else { return fallback }
    return value
}

switch arguments.first {
case "m44":
    try await runM44Gauntlet()
case "ensemble":
    try await runEnsembleSpike(samplePerLanguage: sampleArgument(default: 30))
case "ambient-vocab":
    try await runAmbientVocabSpike()
default:
    print("""
    ValidationHarnessResearch — parked EchoNode engine research

    Usage: swift run -c release ValidationHarnessResearch <mode>
      m44              M44 gauntlet: every corpus item through every engine, with vocabulary/chunked probes
      ensemble         M50 spike: Parakeet baseline, re-run low-confidence segments via Whisper, reconcile
        --sample N       FLEURS clips per language (default 30)
      ambient-vocab    M52 spike: extract candidate terms from document text, measure real recovery via boosting
    """)
}

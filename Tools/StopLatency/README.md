# Stop-to-text replay

This replay uses the actual DEBUG dictation outcome builder, cleanup, polish,
coverage guard and insertion service. It never starts capture, app services,
real defaults, SwiftData history, recovery or voice enrollment. Insertion uses
the existing in-memory platform; real AX/paste delivery needs the owner check.

`--owner-settings` selects Auto language, Light cleanup, Keep my words, no
vocabulary and no translation in a unique disposable defaults suite. It does
not read or change the owner's settings. `--repetitions=2` records first/warm,
then idle/warm if `--idle-seconds=300` is supplied. Ordinary probes retain their
six-run default. Request counts include every attempted Foundation Models
response, including failed generations; the raw/delivered text is FLEURS data.

Check `df -h /System/Volumes/Data` before building or creating clips; pause
below 1.5 GB. Use one DerivedData/scratch directory. Build only while no
timing series holds the shared lock. From the worktree root:

```sh
make generate
make build XCODEBUILD_FLAGS="-project EchoNode.xcodeproj -scheme EchoNode -destination platform=macOS,arch=arm64 -derivedDataPath $PWD/build/Harness"
python3 Tools/StopLatency/make_clips.py Tools/ValidationHarness/.corpus/fleurs .measurements/clips
python3 Tools/StopLatency/run.py \
  --app build/Harness/Build/Products/Debug/EchoNode.app \
  --models "$HOME/Library/Application Support/EchoNode/Models" \
  --manifest .measurements/clips/manifest.json --output .measurements/before
python3 Tools/StopLatency/analyze.py .measurements/before .measurements/clips/manifest.json
python3 -m unittest discover -s Tools/StopLatency -p 'test_*.py'
```

For the candidate, change the output directory to `.measurements/after` and
append `-- --recording-work`. That flag feeds real PCM in paced 200 ms chunks
through the shipping recording-preview path. It never supplies future text.
Without it the replay is a whole-block control. Keep binaries for each
revision fixed throughout a paired series. `analyze.py` reports generations
started while recording separately from those started after release; both
include attempted recovery generations. A response already in flight at
release can finish after release without incrementing the demand count.

Point `.corpus` at the already-fetched corpus if this is a fresh worktree; do
not fetch or duplicate the 1.2 GB corpus. `make_clips.py` joins complete clips
with 500 ms gaps, never cuts speech, and writes references, source IDs and exact
audio offsets. The selected en/nl long clips are exactly 45 seconds; the short
clips are 9.90 and 10.08 seconds. Audio remains disposable and uncommitted.
FLEURS is Google's CC-BY-4.0 corpus via FluidInference/fleurs-full.

The runner APFS-clones models and the built app into a unique `/tmp` directory,
changes the copy's bundle ID, signs it ad hoc and denies network access. It
refuses builds without the isolation-aware DEBUG entry point. Each clip gets
one `mkdir`/`rmdir` heavy-benchmark lock, including its five-minute idle gap;
peer reservations and one-minute load <3.0 are required before starting.
The shipping recording prewarm runs for the clip's real speaking duration.
Kernel memory pressure and load are sampled every second. No compilation or
other model work should run during a timed series. Copies are deleted on exit;
delete your own generated clips and build output when the investigation ends.

## Audio-boundary and long-idle control

The standalone harness's `release-boundaries` mode consumes the same absolute
manifest. With an isolated APFS model copy, network denied, the heavy lock held
and one-minute load below 3, run:

```sh
cd Tools/ValidationHarness
swift build --scratch-path ../../build/Harness -c release --product ValidationHarness -j 4
ECHONODE_VALIDATION_MODELS_DIRECTORY=/path/to/disposable/Models \
  ../../build/Harness/out/Products/Release/ValidationHarness release-boundaries \
  /absolute/path/to/manifest.json --idle-seconds=1200
```

Build before taking timings. This decodes with Ultra Auto both whole and at
the known original FLEURS clip boundaries, reports both lexical WERs, then
keeps the same model loaded across a 20-minute idle gap and times the first
long Dutch inference. It does not change the app's audio segmentation. Do not
induce memory pressure on the owner's shared machine; record naturally
observed pressure and report it. This is not an ANE-cache eviction experiment.

## Read-only OS-path probes

`AXReplay.swift` creates only its own offscreen AppKit field and tests a
600-character mutation and a deliberately delayed own-process getter. It
does not activate the app, access the clipboard, post events or request TCC.
The delayed getter demonstrates that an AX messaging timeout cannot interrupt
a same-process callback; it cannot measure a remote application's timeout.
`AudioRead.swift` times only default-output mute/volume reads, never setters or
microphone access. Compile each with `xcrun swiftc -swift-version 6
-parse-as-library -module-cache-path build/Harness/ModuleCache.noindex`, passing
the source and `-o` a disposable executable under `.measurements`. Neither
probe substitutes for an owner-run physical release/remote insertion trace.

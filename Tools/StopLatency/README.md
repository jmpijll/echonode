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

Build and run from the worktree root, with an explicit worktree DerivedData:

```sh
make generate
make build XCODEBUILD_FLAGS="-project EchoNode.xcodeproj -scheme EchoNode -destination platform=macOS,arch=arm64 -derivedDataPath $PWD/build/Latency"
python3 Tools/StopLatency/make_clips.py Tools/ValidationHarness/.corpus/fleurs .measurements/clips
python3 Tools/StopLatency/run.py \
  --app build/Latency/Build/Products/Debug/EchoNode.app \
  --models "$HOME/Library/Application Support/EchoNode/Models" \
  --manifest .measurements/clips/manifest.json --output .measurements/before
python3 Tools/StopLatency/analyze.py .measurements/before .measurements/clips/manifest.json
python3 -m unittest discover -s Tools/StopLatency -p 'test_*.py'
```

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

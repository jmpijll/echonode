#!/usr/bin/env python3
"""Join complete, existing FLEURS clips; never download or cut spoken words."""
import argparse
import itertools
import json
from pathlib import Path
import wave


def build(corpus, output):
    output.mkdir(parents=True, exist_ok=True)
    manifest = []
    for language, directory in [('en', 'en_us'), ('nl', 'nl_nl')]:
        base = corpus / directory
        references = dict(line.split(' ', 1) for line in (base / f'{directory}.trans.txt').read_text().splitlines())
        candidates = []
        for path in sorted(base.glob('*.wav'))[:80]:
            with wave.open(str(path)) as audio:
                assert (audio.getframerate(), audio.getnchannels(), audio.getsampwidth()) == (16000, 1, 2)
                candidates.append((path, audio.getnframes() / 16000))
        for target, count in [(10, 1), (45, 4)]:
            selected = min(itertools.combinations(candidates[:35], count),
                           key=lambda items: abs(sum(item[1] for item in items) + .5 * (count - 1) - target))
            path = output / f'{language}-{target}.wav'
            segments = []
            offset = 0
            with wave.open(str(path), 'wb') as joined:
                joined.setparams((1, 2, 16000, 0, 'NONE', 'not compressed'))
                for index, (source, duration) in enumerate(selected):
                    if index:
                        joined.writeframes(bytes(16000))  # 500 ms at 16 kHz, PCM16
                        offset += .5
                    with wave.open(str(source)) as audio:
                        joined.writeframes(audio.readframes(audio.getnframes()))
                    segments.append(dict(id=source.stem, start=offset, seconds=duration,
                                         reference=references[source.stem]))
                    offset += duration
            manifest.append(dict(id=path.stem, language=language, audio=str(path.resolve()),
                                 seconds=offset, reference=' '.join(s['reference'] for s in segments), segments=segments))
    (output / 'manifest.json').write_text(json.dumps(manifest, indent=2) + '\n')
    print(json.dumps(manifest, indent=2))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('corpus', type=Path)
    parser.add_argument('output', type=Path)
    args = parser.parse_args()
    build(args.corpus, args.output)

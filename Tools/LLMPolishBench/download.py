#!/usr/bin/env python3
"""Download one revision-pinned candidate, without the global Hugging Face cache."""
import argparse
import hashlib
import json
from pathlib import Path
import shutil
import urllib.request

ROOT = Path(__file__).resolve().parent
CACHE = Path('/tmp/echonode-llm-polish-models')
CANDIDATES = {
    'qwen3508': ('mlx-community/Qwen3.5-0.8B-4bit', 'da28692b5f139cb0ec58a356b437486b7dac7462'),
    'qwen3': ('mlx-community/Qwen3-1.7B-4bit', '3b1b1768f8f8cf8351c712464f906e86c2b8269e'),
    'qwen35': ('bobkitchen/Qwen3.5-2B-Text-4bit', 'd72a43eff6c8c52e805e7b9a5c84e349baf78a5f'),
    'qwen354': ('bobkitchen/Qwen3.5-4B-Text-4bit', 'bbad837ea6c860d8258fdee0cf31ed48165d64fd'),
    'phi4': ('mlx-community/Phi-4-mini-instruct-4bit', 'ac1c269cb4222a4e136a3d09edad301056c1f36a'),
}


def download(candidate):
    repo, revision = CANDIDATES[candidate]
    destination = CACHE / candidate
    CACHE.mkdir(exist_ok=True)
    if any(p.is_dir() and p != destination for p in CACHE.iterdir()):
        raise RuntimeError('Remove the previous candidate with --delete before downloading another')
    info = json.load(urllib.request.urlopen(f'https://huggingface.co/api/models/{repo}/revision/{revision}?blobs=true'))
    allowed = {'.safetensors', '.json', '.jinja', '.txt', '.md'}
    files = [f for f in info['siblings'] if '/' not in f['rfilename']
             and (Path(f['rfilename']).suffix in allowed or f['rfilename'] in ('LICENSE', 'NOTICE'))]
    total = sum(f['size'] for f in files)
    if total > 2_500_000_000:
        raise RuntimeError(f'Download exceeds limit: {total}')
    if shutil.disk_usage(CACHE).free < total + 1_000_000_000:
        raise RuntimeError('Need candidate size plus 1 GB disk reserve')
    destination.mkdir(exist_ok=True)
    manifest = dict(repo=repo, revision=revision, selectedBytes=total, files=[])
    for file in files:
        name, size = file['rfilename'], file['size']
        target = destination / name
        digest = hashlib.sha256()
        if not target.exists() or target.stat().st_size != size:
            temporary = target.with_name(target.name + '.partial')
            with urllib.request.urlopen(f'https://huggingface.co/{repo}/resolve/{revision}/{name}', timeout=60) as source:
                with temporary.open('wb') as output:
                    while True:
                        block = source.read(1024 * 1024)
                        if not block:
                            break
                        output.write(block)
            if temporary.stat().st_size != size:
                raise RuntimeError(f'Incomplete download: {name}')
            temporary.replace(target)
        with target.open('rb') as handle:
            for block in iter(lambda: handle.read(1024 * 1024), b''):
                digest.update(block)
        expected = file.get('lfs', {}).get('sha256')
        if expected and digest.hexdigest() != expected:
            raise RuntimeError(f'Checksum mismatch: {name}')
        manifest['files'].append(dict(name=name, bytes=size, sha256=digest.hexdigest()))
        print(candidate, name, size, flush=True)
    results = ROOT / 'results'
    results.mkdir(exist_ok=True)
    (results / f'{candidate}-download.json').write_text(json.dumps(manifest, indent=2) + '\n')
    return destination


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('candidate', choices=CANDIDATES)
    parser.add_argument('--delete', action='store_true')
    args = parser.parse_args()
    if args.delete:
        destination = CACHE / args.candidate
        if destination.is_symlink():
            raise RuntimeError('Refusing a symlink')
        if destination.exists():
            shutil.rmtree(destination)
    else:
        print(download(args.candidate))


if __name__ == '__main__':
    main()

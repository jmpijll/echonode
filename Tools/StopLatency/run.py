#!/usr/bin/env python3
"""Run the isolated DEBUG pipeline on cached FLEURS, one locked series at a time."""
import argparse
import json
import os
from pathlib import Path
import subprocess
import tempfile
import time

LOCK = Path('/tmp/echonode-heavy-bench.lock')
RESERVATION = Path('/tmp/echonode-heavy-bench.next')


def run(args):
    app = args.app.resolve(strict=True)
    entry = app / 'Contents/MacOS/EchoNode.debug.dylib'
    if not entry.exists():
        entry = app / 'Contents/MacOS/EchoNode'
    binary = entry.read_bytes()
    for marker in (b'-EchoNodeLatency', b'Timing requires ECHONODE_VALIDATION_MODELS_DIRECTORY', b'polish_requests='):
        if marker not in binary:
            raise ValueError('An isolation-aware DEBUG timing build with request counts is required')
    manifest = json.loads(args.manifest.read_text())
    args.output.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix='echonode-stop-latency-', dir='/tmp') as work:
        root = Path(work)
        subprocess.run(['cp', '-cR', str(args.models), str(root / 'Models')], check=True)
        subprocess.run(['cp', '-cR', str(app), str(root / 'EchoNode.app')], check=True)
        subprocess.run(['/usr/libexec/PlistBuddy', '-c', 'Set :CFBundleIdentifier com.jmpijll.EchoNode.stoplatency',
                        str(root / 'EchoNode.app/Contents/Info.plist')], check=True)
        subprocess.run(['codesign', '--force', '--deep', '--sign', '-', str(root / 'EchoNode.app')],
                       check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        env = dict(os.environ, ECHONODE_VALIDATION_MODELS_DIRECTORY=str(root / 'Models'))
        for clip in manifest:
            if args.ids and clip['id'] not in args.ids:
                continue
            while (RESERVATION.exists() and RESERVATION.read_text().strip() != 'polish') or os.getloadavg()[0] >= 3 or LOCK.exists():
                print(f"waiting: load={os.getloadavg()} lock={LOCK.exists()} reservation={RESERVATION.exists()}", flush=True)
                time.sleep(30)
            LOCK.mkdir()
            owner = LOCK / 'owner'
            owner.write_text(f'stop-latency pid={os.getpid()} clip={clip["id"]}\n')
            if RESERVATION.exists() and RESERVATION.read_text().strip() == 'polish':
                RESERVATION.unlink()
            try:
                command = ['sandbox-exec', '-p', '(version 1)(allow default)(deny network*)',
                           str(root / 'EchoNode.app/Contents/MacOS/EchoNode'), '-EchoNodeLatency', 'parakeetUltra',
                           clip['audio'], '--owner-settings', '--preload-vad',
                           f'--recording-seconds={clip["seconds"]}', '--repetitions=2',
                           f'--idle-seconds={args.idle}', '--polish', '--prewarm-model', *args.flags]
                print(f'starting {clip["id"]} at load={os.getloadavg()}', flush=True)
                with (args.output / f'{clip["id"]}.log').open('w') as log, \
                     (args.output / f'{clip["id"]}-pressure.jsonl').open('w') as pressure:
                    log.write('command=' + json.dumps(command) + '\n')
                    log.flush()
                    process = subprocess.Popen(command, env=env, stdout=log, stderr=subprocess.STDOUT)
                    try:
                        while process.poll() is None:
                            value = subprocess.check_output(['sysctl', '-n', 'kern.memorystatus_vm_pressure_level'], text=True).strip()
                            pressure.write(json.dumps(dict(at=time.time(), level=value, load=os.getloadavg())) + '\n')
                            pressure.flush()
                            time.sleep(1)
                    finally:
                        if process.poll() is None:
                            process.terminate()
                            process.wait()
                    if process.returncode:
                        raise RuntimeError(f'{clip["id"]}: exit {process.returncode}; see {log.name}')
                print(f'finished {clip["id"]}', flush=True)
            finally:
                owner.unlink()
                LOCK.rmdir()


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--app', type=Path, required=True)
    parser.add_argument('--models', type=Path, required=True)
    parser.add_argument('--manifest', type=Path, required=True)
    parser.add_argument('--output', type=Path, required=True)
    parser.add_argument('--idle', type=int, default=300)
    parser.add_argument('--ids', nargs='*')
    parser.add_argument('flags', nargs=argparse.REMAINDER)
    run(parser.parse_args())

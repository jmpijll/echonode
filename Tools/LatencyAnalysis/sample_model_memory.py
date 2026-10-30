#!/usr/bin/env python3
"""Read OS-reported model-worker RSS and global VM state without task ports."""
import argparse
import datetime
import json
import os
import re
import subprocess
import time
from pathlib import Path


def parse_processes(rows, current_uid):
    parsed = [row.strip().split(None, 3) for row in rows]
    parsed = [row for row in parsed if len(row) == 4]
    model_uids = {int(uid) for _, uid, _, command in parsed
                  if command.endswith("/modelmanagerd") and int(uid) not in [0, current_uid]}
    processes = []
    for pid, uid, rss, command in parsed:
        if int(uid) in model_uids or any(name in command for name in [
            "modelmanagerd", "InferenceProvider", "IntelligencePlatformComputeService",
            "siriinferenced", "generativeexperiencesd", "ANECompilerService", "/aned", "/aneuserd",
            "/echonode-model-warmth.",
        ]):
            processes.append({"pid": int(pid), "uid": int(uid), "rss_bytes": int(rss) * 1024, "executable": command})
    return processes


_top_at = float('-inf')
_top_cache = []
_top_interval = 15


def top_bytes(value):
    value = value.rstrip('+-')
    match = re.fullmatch(r'([0-9.]+)([BKMGTP]?)', value)
    if not match:
        raise ValueError(f'Invalid top memory value: {value}')
    return float(match[1]) * 1024 ** ('BKMGTP'.index(match[2]) if match[2] else 0)


def parse_top(text):
    result = []
    for line in text.splitlines():
        fields = line.split()
        if len(fields) == 3 and fields[0].isdigit():
            result.append({'pid': int(fields[0]), 'footprint_bytes': top_bytes(fields[1]),
                           'compressed_bytes': top_bytes(fields[2])})
    return result


def top_snapshot(processes):
    global _top_at, _top_cache
    if time.monotonic() - _top_at >= _top_interval:
        targets = processes
        arguments = ['top', '-l', '1', '-F', '-R', '-stats', 'pid,mem,cmprs']
        for row in targets:
            arguments.extend(['-pid', str(row['pid'])])
        text = subprocess.check_output(arguments, text=True)
        uids = {row['pid']: row['uid'] for row in targets}
        _top_cache = [dict(row, uid=uids[row['pid']]) for row in parse_top(text) if row['pid'] in uids]
        _top_at = time.monotonic()
    return {'age_seconds': time.monotonic() - _top_at, 'workers': _top_cache}


def snapshot():
    rows = subprocess.check_output(["ps", "-axo", "pid=,uid=,rss=,comm="], text=True).splitlines()
    processes = parse_processes(rows, os.getuid())
    vm = subprocess.check_output(["vm_stat"], text=True)
    page_size = int(re.search(r"page size of (\d+) bytes", vm)[1])
    pages = {match[1]: int(match[2]) for match in re.finditer(r"^([^:\n]+):\s+(\d+)\.", vm, re.MULTILINE)}
    swap = subprocess.check_output(["sysctl", "-n", "vm.swapusage"], text=True)
    swap_used = float(re.search(r"used = ([0-9.]+)M", swap)[1]) * 1024**2
    pressure = int(subprocess.check_output(["sysctl", "-n", "kern.memorystatus_vm_pressure_level"], text=True))
    return {"at": datetime.datetime.now(datetime.timezone.utc).isoformat(), "monotonic": time.monotonic(),
            "model_processes": processes, "vm_page_size": page_size, "vm_pages": pages,
            "swap_used_bytes": swap_used, "pressure_level": pressure,
            "load_average": os.getloadavg(), "top": top_snapshot(processes)}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--stop-file", type=Path, required=True)
    parser.add_argument("--abort-file", type=Path)
    parser.add_argument("--interval", type=float, default=5)
    parser.add_argument("--footprint-interval", type=float, default=15)
    args = parser.parse_args()
    if not 0.5 <= args.interval <= 60 or not 1 <= args.footprint_interval <= 60:
        parser.error("Sampling intervals are out of bounds")
    global _top_interval
    _top_interval = args.footprint_interval
    with args.output.open("w") as output:
        while not args.stop_file.exists():
            row = snapshot()
            if args.abort_file and not args.abort_file.exists() and (
                    row['pressure_level'] != 1 or row['load_average'][0] >= 3):
                args.abort_file.write_text(json.dumps(row))
            output.write(json.dumps(row) + "\n")
            output.flush()
            time.sleep(args.interval)


if __name__ == "__main__":
    main()

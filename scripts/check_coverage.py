#!/usr/bin/env python3
"""Per-layer line coverage report for EchoNode's test suite.

Parses `xcrun xccov view --report --json <xcresult>` and prints line coverage
for the app's Core/, App/ and UI/ layers (plus anything else the app target
compiles). With `--min-core` / `--min-app` it fails closed when a layer is
below its floor or has no executable lines to measure.

Usage:
    python3 -I scripts/check_coverage.py --xcresult /path/to/coverage.xcresult
    python3 -I scripts/check_coverage.py --xcresult ... --min-core 80 --min-app 70
    python3 -I scripts/check_coverage.py --self-test
"""

from __future__ import annotations

import argparse
import json
import subprocess
import sys

LAYERS = ("Core", "App", "UI")
OTHER = "Other"
APP_TARGET = "EchoNode.app"


class ReportError(Exception):
    """The report is malformed and cannot be trusted."""


def normalize_path(path: str) -> str:
    return path.replace("\\", "/")


def layer_for(path: str) -> str:
    normalized = normalize_path(path)
    for layer in LAYERS:
        marker = f"/EchoNode/{layer}/"
        if marker in normalized or normalized.startswith(marker.lstrip("/")):
            return layer
    return OTHER


def _line_count(entry: dict, key: str, path: str) -> int:
    value = entry.get(key)
    if isinstance(value, bool) or not isinstance(value, (int, float)) or value < 0:
        raise ReportError(f"{path or '<unknown file>'}: invalid {key}: {value!r}")
    if int(value) != value:
        raise ReportError(f"{path or '<unknown file>'}: non-integer {key}: {value!r}")
    return int(value)


def aggregate(report: dict) -> dict[str, dict[str, int]]:
    """Sums covered/executable lines per layer from an xccov report."""
    if not isinstance(report, dict):
        raise ReportError("report is not a JSON object")
    targets = report.get("targets")
    if not isinstance(targets, list):
        raise ReportError("report has no targets array")

    totals = {layer: {"covered": 0, "executable": 0} for layer in (*LAYERS, OTHER)}
    seen_paths: set[str] = set()
    for target in targets:
        if not isinstance(target, dict):
            raise ReportError("target entry is not a JSON object")
        name = target.get("name")
        if not isinstance(name, str) or not name:
            raise ReportError("target entry has no name")
        # Only the app target ships; test bundles and package targets are out of
        # scope for these layer floors.
        if name != APP_TARGET:
            continue
        files = target.get("files", [])
        if not isinstance(files, list):
            raise ReportError(f"target {name!r} has no files array")
        for entry in files:
            if not isinstance(entry, dict):
                raise ReportError("file entry is not a JSON object")
            path = entry.get("path")
            if not isinstance(path, str) or not path:
                raise ReportError(f"file entry has no path: {entry.get('name')!r}")
            if path in seen_paths:
                continue
            seen_paths.add(path)
            covered = _line_count(entry, "coveredLines", path)
            executable = _line_count(entry, "executableLines", path)
            if covered > executable:
                raise ReportError(f"{path}: coveredLines {covered} exceeds executableLines {executable}")
            bucket = totals[layer_for(path)]
            bucket["covered"] += covered
            bucket["executable"] += executable
    return totals


def percentage(totals: dict[str, int]) -> float:
    executable = totals["executable"]
    return (totals["covered"] / executable * 100) if executable else 0.0


def evaluate(
    totals: dict[str, dict[str, int]],
    min_core: float | None = None,
    min_app: float | None = None,
) -> list[str]:
    """Returns gate failures; an empty list means every floor is met."""
    failures: list[str] = []
    for layer, minimum in (("Core", min_core), ("App", min_app)):
        if minimum is None:
            continue
        flag = f"--min-{layer.lower()}"
        bucket = totals[layer]
        if bucket["executable"] == 0:
            failures.append(f"{layer}/ has no executable lines to compare against {flag} {minimum:g}%")
            continue
        actual = percentage(bucket)
        if actual + 1e-9 < minimum:
            failures.append(f"{layer}/ line coverage {actual:.2f}% is below {flag} {minimum:g}%")
    return failures


def format_report(totals: dict[str, dict[str, int]]) -> str:
    lines = [f"{'Layer':<7} {'Covered':>9} {'Lines':>9} {'Coverage':>9}"]
    for layer in (*LAYERS, OTHER):
        bucket = totals[layer]
        # Only show `Other` when the app target really has files outside the
        # three layers, rather than an empty row on every run.
        if layer == OTHER and bucket["executable"] == 0:
            continue
        label = layer if layer == OTHER else f"{layer}/"
        lines.append(
            f"{label:<7} {bucket['covered']:>9} {bucket['executable']:>9} {percentage(bucket):>8.1f}%"
        )
    return "\n".join(lines)


def fetch_report(xcresult: str) -> dict:
    command = ["xcrun", "xccov", "view", "--report", "--json", xcresult]
    try:
        completed = subprocess.run(command, capture_output=True, text=True, check=False)
    except OSError as error:
        raise ReportError(f"could not run xcrun xccov: {error}") from error
    if completed.returncode != 0:
        detail = completed.stderr.strip() or completed.stdout.strip() or f"exit {completed.returncode}"
        raise ReportError(f"xcrun xccov failed for {xcresult}: {detail}")
    try:
        return json.loads(completed.stdout)
    except json.JSONDecodeError as error:
        raise ReportError(f"xccov returned invalid JSON: {error}") from error


def check_report(
    report: dict,
    min_core: float | None = None,
    min_app: float | None = None,
) -> tuple[str, list[str]]:
    totals = aggregate(report)
    return format_report(totals), evaluate(totals, min_core=min_core, min_app=min_app)


def _file(path: str, covered: int, executable: int) -> dict:
    return {"name": path.rsplit("/", 1)[-1], "path": path, "coveredLines": covered, "executableLines": executable}


def self_test() -> None:
    assert layer_for("/repo/EchoNode/Core/Apps/AppIconCache.swift") == "Core"
    assert layer_for("/repo/EchoNode/App/AppState.swift") == "App"
    assert layer_for("/repo/EchoNode/UI/Settings/AppIconView.swift") == "UI"
    assert layer_for("EchoNode/Core/Apps/AppIconCache.swift") == "Core"
    assert layer_for("/repo/EchoNodeTests/AppStateTests.swift") == OTHER
    assert layer_for("/repo/EchoNode/CoreX/AppState.swift") == OTHER
    assert layer_for("C:/repo/EchoNode/UI/Settings/AppIconView.swift") == "UI"

    report = {
        "coveredLines": 0,
        "executableLines": 0,
        "targets": [
            {
                "name": "EchoNode.app",
                "files": [
                    _file("/repo/EchoNode/Core/Apps/AppIconCache.swift", 80, 100),
                    _file("/repo/EchoNode/Core/Apps/InstalledApplication.swift", 20, 100),
                    # The same source reported twice must count once.
                    _file("/repo/EchoNode/Core/Apps/AppIconCache.swift", 80, 100),
                    _file("/repo/EchoNode/App/AppState.swift", 3, 4),
                    _file("/repo/EchoNode/UI/Settings/AppIconView.swift", 1, 2),
                    _file("/repo/EchoNode/Generated.swift", 5, 10),
                ],
            },
            {
                "name": "EchoNodeTests.xctest",
                "files": [_file("/repo/EchoNodeTests/AppStateTests.swift", 0, 50)],
            },
            {
                "name": "SomePackage",
                "files": [_file("/repo/.build/checkouts/SomePackage/Sources/Lib.swift", 10, 10)],
            },
        ],
    }

    totals = aggregate(report)
    assert totals["Core"] == {"covered": 100, "executable": 200}, totals["Core"]
    assert totals["App"] == {"covered": 3, "executable": 4}, totals["App"]
    assert totals["UI"] == {"covered": 1, "executable": 2}, totals["UI"]
    assert totals[OTHER] == {"covered": 5, "executable": 10}, totals[OTHER]

    formatted, failures = check_report(report, min_core=50, min_app=75)
    assert failures == [], failures
    core_line = next(line for line in formatted.splitlines() if line.startswith("Core/"))
    assert "50.0%" in core_line, formatted
    assert "100" in core_line and "200" in core_line, formatted

    _, failures = check_report(report, min_core=50.01)
    assert len(failures) == 1 and "Core/ line coverage 50.00%" in failures[0], failures
    _, failures = check_report(report, min_app=75.01)
    assert len(failures) == 1 and "App/ line coverage 75.00%" in failures[0], failures
    _, failures = check_report(report)
    assert failures == [], failures

    empty_core = {"targets": [{"name": "EchoNode.app", "files": []}]}
    totals = aggregate(empty_core)
    assert percentage(totals["Core"]) == 0.0
    failures = evaluate(totals, min_core=0)
    assert len(failures) == 1 and "no executable lines" in failures[0], failures
    assert evaluate(totals) == []

    malformed_reports = [
        {},
        {"targets": "nope"},
        {"targets": [{"name": "EchoNode.app", "files": "nope"}]},
        {"targets": [{"name": "EchoNode.app", "files": [{"name": "A.swift"}]}]},
        {"targets": [{"name": "EchoNode.app", "files": [_file("/repo/EchoNode/Core/A.swift", 5, 4)]}]},
        {"targets": [{"name": "EchoNode.app", "files": [_file("/repo/EchoNode/Core/A.swift", -1, 4)]}]},
        {"targets": [{"name": "EchoNode.app", "files": [_file("/repo/EchoNode/Core/A.swift", 1.5, 4)]}]},
        {"targets": [{"name": "EchoNode.app", "files": [_file("/repo/EchoNode/Core/A.swift", True, 4)]}]},
    ]
    for malformed in malformed_reports:
        try:
            aggregate(malformed)
        except ReportError:
            continue
        raise AssertionError(f"expected ReportError for {malformed!r}")

    print("check_coverage self-test passed")


def parse_args(argv: list[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--xcresult", help="path to an .xcresult bundle produced with code coverage enabled")
    parser.add_argument("--min-core", type=float, default=None, metavar="PERCENT", help="minimum Core/ line coverage")
    parser.add_argument("--min-app", type=float, default=None, metavar="PERCENT", help="minimum App/ line coverage")
    parser.add_argument("--self-test", action="store_true", help="run the parser and gate checks against fixtures")
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    args = parse_args(sys.argv[1:] if argv is None else argv)
    if args.self_test:
        self_test()
        return 0
    if not args.xcresult:
        print("error: --xcresult is required (or pass --self-test)", file=sys.stderr)
        return 2
    try:
        report = fetch_report(args.xcresult)
        formatted, failures = check_report(report, min_core=args.min_core, min_app=args.min_app)
    except ReportError as error:
        print(f"error: {error}", file=sys.stderr)
        return 2
    print(formatted)
    for failure in failures:
        print(f"coverage gate failed: {failure}", file=sys.stderr)
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())

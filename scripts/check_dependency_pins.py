#!/usr/bin/env python3
"""Checks that the app and the validation harness use the same pinned SDKs.

Fails closed: anything it cannot parse is an error, never a skipped entry.

  check_dependency_pins.py                 compare project.yml with the harness
  check_dependency_pins.py --generated     compare project.yml's traits with the
                                           generated EchoNode.xcodeproj
  check_dependency_pins.py --self-test     run the negative probes against copies

The harness manifest is read through `swift package dump-package` (so multi-line
and reformatted declarations are seen as SwiftPM sees them); project.yml is read
by a deliberately strict reader for the `packages:` section. Set PINS_ROOT to
check another checkout; the self-test uses it on mutated copies.
"""
import contextlib
import io
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

# Packages both sides must declare, and packages only the app declares.
SHARED = ("fluidaudio", "argmax-oss-swift")
APP_ONLY = ("keyboardshortcuts",)
DEFAULT_TRAITS = ["default"]
ROOT = Path(os.environ.get("PINS_ROOT") or Path(__file__).resolve().parent.parent)
HARNESS = Path("Tools/ValidationHarness")


class PinError(Exception):
    pass


def package_name(url):
    name = url.rstrip("/").rsplit("/", 1)[-1]
    return (name[:-4] if name.endswith(".git") else name).lower()


def scalar(text):
    text = re.sub(r"\s+#.*$", "", text).strip()
    if len(text) >= 2 and text[0] == text[-1] and text[0] in "\"'":
        text = text[1:-1]
    return text


def parse_project_packages(path):
    """Returns {name: {"url", "requirement", "traits"}} from project.yml."""
    lines = path.read_text().splitlines()
    try:
        start = lines.index("packages:")
    except ValueError:
        raise PinError(f"{path}: no top-level `packages:` section")
    entries, current, list_key = {}, None, None
    for number, raw in enumerate(lines[start + 1 :], start + 2):
        if not raw.strip() or raw.lstrip().startswith("#"):
            continue
        if not raw.startswith(" "):
            break  # next top-level key
        where = f"{path}:{number}"
        if "\t" in raw:
            raise PinError(f"{where}: tab in the packages section")
        if match := re.fullmatch(r"  ([A-Za-z0-9_.-]+):\s*(#.*)?", raw):
            current, list_key = {"keys": {}}, None
            entries[match.group(1)] = current
        elif current is not None and (match := re.fullmatch(r"    ([A-Za-z]+):(.*)", raw)):
            key, value = match.group(1), scalar(match.group(2))
            list_key = key if value == "" else None
            if key in current["keys"]:
                raise PinError(f"{where}: duplicate key `{key}`")
            current["keys"][key] = [] if value == "" else value
        elif current is not None and list_key and (match := re.fullmatch(r"      - (.+)", raw)):
            current["keys"][list_key].append(scalar(match.group(1)))
        else:
            raise PinError(f"{where}: cannot parse `{raw.strip()}`")
    if not entries:
        raise PinError(f"{path}: empty `packages:` section")
    packages = {}
    for label, entry in entries.items():
        keys = entry["keys"]
        if "path" in keys:
            raise PinError(f"{path}: package {label} is a local path, which cannot be pinned")
        url = keys.get("url") or (f"https://github.com/{keys['github']}" if "github" in keys else None)
        if not url:
            raise PinError(f"{path}: package {label} has no url")
        requirement = [k for k in keys if k in ("exactVersion", "version", "from", "majorVersion", "minorVersion",
                                                 "minVersion", "maxVersion", "branch", "revision")]
        if requirement in (["exactVersion"], ["version"]):
            requirement = ("exact", keys[requirement[0]])
        elif requirement:
            requirement = ("range", ",".join(requirement))
        else:
            raise PinError(f"{path}: package {label} has no version requirement")
        traits = keys.get("traits")
        if isinstance(traits, str):
            traits = [t.strip() for t in traits.strip("[]").split(",") if t.strip()]
        packages[package_name(url)] = {
            "label": label, "requirement": requirement,
            "traits": sorted(DEFAULT_TRAITS if traits is None else traits),
        }
    return packages


def parse_harness_packages(directory):
    result = subprocess.run(
        ["swift", "package", "dump-package"], cwd=directory, capture_output=True, text=True, timeout=120
    )
    if result.returncode != 0:
        raise PinError(f"{directory}/Package.swift: `swift package dump-package` failed: {result.stderr.strip()[:300]}")
    packages = {}
    for dependency in json.loads(result.stdout)["dependencies"]:
        if set(dependency) != {"sourceControl"} or len(dependency["sourceControl"]) != 1:
            raise PinError(f"{directory}/Package.swift: only source-control dependencies are supported")
        source = dependency["sourceControl"][0]
        remote = source["location"].get("remote")
        if not remote:
            raise PinError(f"{directory}/Package.swift: dependency {source['identity']} has no remote URL")
        requirement = source["requirement"]
        if list(requirement) == ["exact"] and len(requirement["exact"]) == 1:
            requirement = ("exact", requirement["exact"][0])
        else:
            requirement = ("range", ",".join(requirement))
        traits = sorted(t["name"] for t in source.get("traits") or [])
        packages[package_name(remote[0]["urlString"])] = {"requirement": requirement, "traits": traits}
    return packages


def locked_versions(path):
    try:
        pins = json.loads(path.read_text())["pins"]
    except (OSError, ValueError, KeyError) as error:
        raise PinError(f"{path}: cannot read the resolved pins ({error})")
    return {pin["identity"].lower(): pin["state"].get("version") for pin in pins}


def check_pins():
    errors = []
    app = parse_project_packages(ROOT / "project.yml")
    harness = parse_harness_packages(ROOT / HARNESS)
    locked = locked_versions(ROOT / HARNESS / "Package.resolved")
    for name in SHARED + APP_ONLY:
        if name not in app:
            errors.append(f"project.yml does not declare {name}")
    for name in SHARED:
        if name not in harness:
            errors.append(f"{HARNESS}/Package.swift does not declare {name}")
    for name, entry in app.items():
        if entry["requirement"][0] != "exact":
            errors.append(f"project.yml: {name} is not pinned with exactVersion ({entry['requirement'][1]})")
    for name, entry in harness.items():
        if entry["requirement"][0] != "exact":
            errors.append(f"{HARNESS}/Package.swift: {name} is not pinned with exact: ({entry['requirement'][1]})")
        if name not in app:
            errors.append(f"{HARNESS}/Package.swift: {name} is not a dependency of the app in project.yml")
            continue
        if app[name]["requirement"] != entry["requirement"]:
            errors.append(f"{name}: project.yml pins {app[name]['requirement'][1]} but the harness pins {entry['requirement'][1]}")
        if app[name]["traits"] != entry["traits"]:
            errors.append(f"{name}: project.yml enables traits {app[name]['traits']} but the harness enables {entry['traits']}")
        if locked.get(name) != entry["requirement"][1]:
            errors.append(f"{name}: Package.resolved records {locked.get(name)} but the harness pins {entry['requirement'][1]}")
    if errors:
        raise PinError("\n".join(errors))
    print("dependency pins agree (name version traits):")
    for name in sorted(harness):
        print(f"  {name} {harness[name]['requirement'][1]} {harness[name]['traits']}")


def check_generated():
    """The generated project must carry every `traits:` that project.yml declares."""
    pbxproj = ROOT / "EchoNode.xcodeproj/project.pbxproj"
    try:
        text = pbxproj.read_text()
    except OSError as error:
        raise PinError(f"{pbxproj}: {error}")
    errors = []
    for name, entry in parse_project_packages(ROOT / "project.yml").items():
        if entry["traits"] == DEFAULT_TRAITS:
            continue
        blocks = {package_name(m.group(1)): m.group(2) for m in re.finditer(
            r'XCRemoteSwiftPackageReference "([^"]+)" \*/ = \{(.*?)\n\t\t\};', text, re.S)}
        match = re.search(r"traits = \((.*?)\);", blocks.get(name, ""), re.S)
        if not match:
            errors.append(
                f"project.yml sets traits for {entry['label']} but the generated project has none: "
                "XcodeGen is older than 2.46.0 and dropped them (`brew upgrade xcodegen`)"
            )
            continue
        generated = sorted(scalar(item.rstrip(",")) for item in match.group(1).split() if item.strip(","))
        if generated != entry["traits"]:
            errors.append(
                f"{entry['label']}: project.yml enables traits {entry['traits']} "
                f"but the generated project enables {generated}"
            )
    if errors:
        raise PinError("\n".join(errors))


def self_test():
    """Mutates copies of the real manifests; every mutation must be rejected."""
    global ROOT
    real = ROOT
    failures = []

    def sandbox(name, project=None, package=None, resolved=None):
        directory = Path(tempfile.mkdtemp(prefix=f"pins-{name}-"))
        (directory / HARNESS).mkdir(parents=True)
        for relative, change in (("project.yml", project), (HARNESS / "Package.swift", package),
                                 (HARNESS / "Package.resolved", resolved)):
            original = (real / relative).read_text()
            changed = change(original) if change else original
            if change and changed == original:
                raise SystemExit(f"self-test bug: mutation `{name}` changed nothing")
            (directory / relative).write_text(changed)
        return directory

    def replace(old, new):
        def apply(text):
            if old not in text:
                raise SystemExit(f"self-test bug: `{old}` not found")
            return text.replace(old, new, 1)
        return apply

    multiline_from = (
        '.package(\n            url: "https://github.com/FluidInference/FluidAudio",\n'
        '            from: "0.18.7",\n            traits: ["Diarizer"]\n        )'
    )
    fluidaudio_declaration = '.package(url: "https://github.com/FluidInference/FluidAudio", exact: "0.18.7", traits: ["Diarizer"])'
    cases = {
        "project-range": ("fluidaudio is not pinned with exactVersion",
                          dict(project=replace("exactVersion: 0.18.7", "from: 0.18.7"))),
        "project-keyboard-range": ("keyboardshortcuts is not pinned with exactVersion",
                                   dict(project=replace("exactVersion: 3.1.0", "from: 3.1.0"))),
        "project-version-differs": ("project.yml pins 0.17.6",
                                    dict(project=replace("exactVersion: 0.18.7", "exactVersion: 0.17.6"))),
        "project-traits-dropped": ("project.yml enables traits", dict(project=replace("    traits: [Diarizer]\n", ""))),
        "project-missing-fluidaudio": ("project.yml does not declare fluidaudio", dict(
            project=lambda s: re.sub(r"  FluidAudio:\n(    .*\n)+", "", s, count=1))),
        "project-unparseable": ("cannot parse",
                                dict(project=replace("    exactVersion: 0.18.7", "   exactVersion: 0.18.7"))),
        "harness-multiline-from": ("fluidaudio is not pinned with exact:",
                                   dict(package=replace(fluidaudio_declaration, multiline_from))),
        "harness-range-helper": ("argmax-oss-swift is not pinned with exact:",
                                 dict(package=replace('exact: "1.1.1"', '.upToNextMajor(from: "1.1.1")'))),
        "harness-version-differs": ("harness pins 1.1.0", dict(package=replace('exact: "1.1.1"', 'exact: "1.1.0"'))),
        "harness-missing-dependency": ("does not declare argmax-oss-swift", dict(package=lambda s: re.sub(
            r',\n\s*\.package\(url: "https://github.com/argmaxinc/argmax-oss-swift", exact: "1.1.1"\)', "", s, count=1
        ).replace('.product(name: "WhisperKit", package: "argmax-oss-swift")', '"HarnessGate"'))),
        "harness-traits-differ": ("harness enables", dict(package=replace(', traits: ["Diarizer"]', ""))),
        "harness-unparseable": ("dump-package", dict(package=lambda s: s + "\nthis is not swift (")),
        "resolved-stale": ("Package.resolved records 0.15.5",
                           dict(resolved=replace('"version" : "0.18.7"', '"version" : "0.15.5"'))),
    }
    for name, (expected, mutations) in cases.items():
        ROOT = sandbox(name, **mutations)
        try:
            check_pins()
            failures.append(f"{name}: accepted")
        except PinError as error:
            if expected not in str(error):
                failures.append(f"{name}: rejected for another reason: {error}")
        finally:
            shutil.rmtree(ROOT, ignore_errors=True)
    ROOT = sandbox("clean")
    try:
        with contextlib.redirect_stdout(io.StringIO()):
            check_pins()
    except PinError as error:
        failures.append(f"clean copy rejected: {error}")
    # The generated-project check: a project with and without the trait.
    project = ROOT / "EchoNode.xcodeproj"
    project.mkdir()
    block = 'XCRemoteSwiftPackageReference "FluidAudio" */ = {\n\t\t\tisa = XCRemoteSwiftPackageReference;\n%s\t\t};'
    generated_cases = (
        ("\t\t\ttraits = (\n\t\t\t\tDiarizer,\n\t\t\t);\n", True),
        ("", False),
        ("\t\t\ttraits = (\n\t\t\t\tdefault,\n\t\t\t);\n", False),
        ("\t\t\ttraits = (\n\t\t\t\tSomeTrait,\n\t\t\t);\n", False),
    )
    for traits, ok in generated_cases:
        keyboard = block.replace("FluidAudio", "KeyboardShortcuts") % ""
        (project / "project.pbxproj").write_text(f"/* x */\n\t\t1 /* {block % traits}\n\t\t2 /* {keyboard}\n")
        try:
            check_generated()
            accepted = True
        except PinError:
            accepted = False
        if accepted != ok:
            failures.append(f"generated project with traits {traits!r}: accepted={accepted}")
    shutil.rmtree(ROOT, ignore_errors=True)
    ROOT = real
    if failures:
        raise PinError("self-test failed:\n" + "\n".join(failures))
    print(f"pin checker self-test passed ({len(cases)} rejected mutations, clean copy and 4 generated-project cases)")


if __name__ == "__main__":
    try:
        {"--generated": check_generated, "--self-test": self_test}.get(
            sys.argv[1] if len(sys.argv) > 1 else "", check_pins)()
    except (PinError, subprocess.SubprocessError, KeyError, ValueError) as error:
        print(f"error: {error}", file=sys.stderr)
        sys.exit(1)

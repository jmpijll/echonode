#!/usr/bin/env python3
"""Checks the app's dependency pins and bundled license notices.

Fails closed: anything it cannot parse is an error, never a skipped entry.

  check_dependency_pins.py                 compare project.yml with the harness and
                                           the Sparkle tools script
  check_dependency_pins.py --generated     compare project.yml's traits with the
                                           generated EchoNode.xcodeproj
  check_dependency_pins.py --self-test     run the negative probes against copies
  check_dependency_pins.py --notices       check notices against the resolved app pins
  check_dependency_pins.py --notices-self-test  run the notice regression probes

The harness manifest is read through `swift package dump-package` (so multi-line
and reformatted declarations are seen as SwiftPM sees them); project.yml is read
by a deliberately strict reader for the `packages:` section. Set PINS_ROOT to
check another checkout; the self-test uses it on mutated copies.
"""
import contextlib
import hashlib
import io
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

# Packages both sides must declare, and packages only the app declares. The
# validation harness measures speech engines; it has no UI or updater, so
# KeyboardShortcuts and Sparkle (in-app updates) are app-only on purpose. They
# must still be declared and exactly pinned in project.yml, and a harness
# dependency that is not in the app is still an error.
SHARED = ("fluidaudio", "argmax-oss-swift")
APP_ONLY = ("keyboardshortcuts", "sparkle")
DEFAULT_TRAITS = ["default"]
ROOT = Path(os.environ.get("PINS_ROOT") or Path(__file__).resolve().parent.parent)
HARNESS = Path("Tools/ValidationHarness")
SPARKLE_TOOLS = Path("scripts/sparkle-tools.sh")
APP_RESOLVED = Path("EchoNode.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved")
NOTICES = Path("EchoNode/Resources/ThirdPartyNotices.txt")
NOTICE_SEPARATOR = "\n\n" + "=" * 72 + "\n"

# SwiftPM resolves ArgumentParser for ArgmaxCLI. EchoNode links WhisperKit and
# ArgmaxCore, whose targets do not depend on it. Direct app pins always need a notice.
UNLINKED_APP_PACKAGES = {"swift-argument-parser"}

# SHA-256 of each pin's whole notice section: the header (name, version, license
# label, source URL) and its verified license and NOTICE block, including file
# labels. For each new pin, compare the section to the pinned checkout before
# recording its digest.
NOTICE_DIGESTS = {
    ("argmax-oss-swift", "1.2.0"): "c5de14b3e1af048132e2e872ecbd81a911e3f46d502886784949a3d7e4c8406e",
    ("fluidaudio", "0.18.8"): "05c0751f31d6ae53751595ea63636c096088390000f4610c3bdfa1937261b5f6",
    ("keyboardshortcuts", "3.1.0"): "098c5c10a2452d08f1bd2acfe291778ee60c600470e65459fd42d60e7f56635c",
    ("sparkle", "2.11.0"): "40fa85d580b749e90318d2d88e11d057632dcb912d17d0e593a3b40ee65c97b3",
}


# SHA-256 of the "Models downloaded at runtime" section. Update it only after
# checking each attribution against the model's current card.
MODEL_ATTRIBUTIONS_HEADING = "Models downloaded at runtime\n"
MODEL_ATTRIBUTIONS_DIGEST = "cb81b2f6bfc9ecdb8689f0711123298a11c7b08832290c3dab1533e388bdcc7a"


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


def validate_notices(app, resolved, document):
    for name, entry in app.items():
        kind, version = entry["requirement"]
        if kind != "exact" or resolved.get(name) != version:
            raise PinError(f"{name}: the app lockfile must match the exact project pin ({version})")

    sections = {}
    model_sections = [s for s in document.split(NOTICE_SEPARATOR) if s.startswith(MODEL_ATTRIBUTIONS_HEADING)]
    if len(model_sections) != 1:
        raise PinError("model attributions: expected exactly one 'Models downloaded at runtime' section")
    model_digest = hashlib.sha256(model_sections[0].encode("utf-8")).hexdigest()
    if model_digest != MODEL_ATTRIBUTIONS_DIGEST:
        raise PinError(f"model attributions do not match the verified section (SHA-256 {model_digest})")
    for section in document.split(NOTICE_SEPARATOR):
        if not section.startswith("Package: "):
            continue
        header, _, body = section.partition("\n\n")
        heading = header.splitlines()[0]
        match = re.fullmatch(r"Package: ([\w.-]+) (\S+) \([^\n]+\)", heading)
        if not match:
            raise PinError(f"invalid package notice header: {heading}")
        name, version = match.groups()
        name = name.lower()
        if name in sections:
            raise PinError(f"{name}: duplicate package notice")
        sections[name] = (version, section)

    expected = (resolved.keys() - UNLINKED_APP_PACKAGES) | app.keys()
    for name in sorted(expected):
        version = resolved[name]
        if not version:
            raise PinError(f"{name}: the app lockfile has no resolved version")
        if name not in sections:
            raise PinError(f"{name}: missing package notice for {version}")
        notice_version, section = sections[name]
        if notice_version != version:
            raise PinError(f"{name}: notice version {notice_version} differs from resolved version {version}")
        digest = hashlib.sha256(section.encode("utf-8")).hexdigest()
        if digest != NOTICE_DIGESTS.get((name, version)):
            raise PinError(f"{name} {version}: license and NOTICE text does not match the verified block (SHA-256 {digest})")
    if extra := sorted(sections.keys() - expected):
        raise PinError(f"package notices have no corresponding app dependency: {', '.join(extra)}")


def notice_inputs():
    return (
        parse_project_packages(ROOT / "project.yml"),
        locked_versions(ROOT / APP_RESOLVED),
        (ROOT / NOTICES).read_bytes().decode("utf-8"),
    )


def check_notices():
    validate_notices(*notice_inputs())
    print("package notices match the app's resolved dependency versions and verified license texts")


def notices_self_test():
    app, resolved, document = notice_inputs()
    validate_notices(app, resolved, document)

    def rejects(expected, project, pins, notices):
        try:
            validate_notices(project, pins, notices)
        except PinError as error:
            if expected in str(error):
                return
            raise PinError(f"notice probe expected {expected!r}, got {error}") from error
        raise PinError(f"notice probe was accepted, expected {expected!r}")

    project_source = (ROOT / "project.yml").read_text()
    version = resolved["keyboardshortcuts"]
    with tempfile.TemporaryDirectory(prefix="notice-probes-") as directory:
        project = Path(directory) / "project.yml"
        project.write_text(project_source.replace("\ntargets:", (
            "\n# A top-level comment between two package declarations.\n"
            "  NoticesProbe:\n"
            "    url: https://example.com/notices-probe\n"
            "    exactVersion: 1.0.0\n"
            "\ntargets:"
        ), 1))
        with_new_package = parse_project_packages(project)
        rejects("notices-probe: the app lockfile must match", with_new_package, resolved, document)
        rejects("notices-probe: missing package notice", with_new_package,
                {**resolved, "notices-probe": "1.0.0"}, document)
        project.write_text(project_source.replace(f"exactVersion: {version}", "exactVersion: 999.0.0", 1))
        upgraded_app = parse_project_packages(project)
        upgraded_pins = {**resolved, "keyboardshortcuts": "999.0.0"}
        rejects("keyboardshortcuts: notice version", upgraded_app, upgraded_pins, document)
        updated_header = document.replace(f"Package: KeyboardShortcuts {version} ", "Package: KeyboardShortcuts 999.0.0 ", 1)
        rejects("keyboardshortcuts 999.0.0: license and NOTICE text", upgraded_app, upgraded_pins, updated_header)

    headers_only = NOTICE_SEPARATOR.join(
        section.partition("\n\n")[0] if section.startswith("Package: ") else section
        for section in document.split(NOTICE_SEPARATOR)
    )
    rejects("license and NOTICE text does not match", app, resolved, headers_only)
    rejects("transitive-probe: missing package notice", app, {**resolved, "transitive-probe": "1.0.0"}, document)
    relabeled = document.replace("Package: KeyboardShortcuts 3.1.0 (MIT)", "Package: KeyboardShortcuts 3.1.0 (GPL-3.0)", 1)
    rejects("keyboardshortcuts 3.1.0: license and NOTICE text", app, resolved, relabeled)
    sparkle_relabeled = document.replace("Package: Sparkle 2.11.0 (MIT)", "Package: Sparkle 2.11.0 (GPL-3.0)", 1)
    rejects("sparkle 2.11.0: license and NOTICE text", app, resolved, sparkle_relabeled)
    sparkle_without_externals = document.replace("bspatch.c and bsdiff.c", "bspatch.c removed", 1)
    rejects("sparkle 2.11.0: license and NOTICE text", app, resolved, sparkle_without_externals)
    forked = document.replace("https://github.com/sindresorhus/KeyboardShortcuts", "https://github.com/example/KeyboardShortcuts", 1)
    rejects("keyboardshortcuts 3.1.0: license and NOTICE text", app, resolved, forked)
    models = next(s for s in document.split(NOTICE_SEPARATOR) if s.startswith(MODEL_ATTRIBUTIONS_HEADING))
    without_models = document.replace(NOTICE_SEPARATOR + models, "", 1)
    rejects("model attributions: expected exactly one", app, resolved, without_models)
    without_tokenizer = document.replace("whisper-large-v3\n", "whisper-large-v3-removed\n", 1)
    rejects("model attributions do not match", app, resolved, without_tokenizer)
    print("notice checker self-test passed (new direct and transitive pins, changed version, missing license bodies, "
          "license label, source URL, model attributions)")


def parse_sparkle_tools(path):
    """Returns (version, sha256) of the Sparkle command-line tools scripts/sparkle-tools.sh installs."""
    text = path.read_text()
    found = {}
    for name, pattern in (("SPARKLE_VERSION", r"[0-9]+\.[0-9]+\.[0-9]+"), ("SPARKLE_SHA256", r"[0-9a-f]{64}")):
        matches = re.findall(rf"^{name}=({pattern})$", text, re.MULTILINE)
        if len(matches) != 1:
            raise PinError(f"{path}: expected exactly one `{name}=<value>` line, found {len(matches)}")
        found[name] = matches[0]
    return found["SPARKLE_VERSION"], found["SPARKLE_SHA256"]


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
    tools_version, _ = parse_sparkle_tools(ROOT / SPARKLE_TOOLS)
    sparkle = app.get("sparkle")
    if sparkle and sparkle["requirement"] != ("exact", tools_version):
        errors.append(
            f"{SPARKLE_TOOLS} installs the Sparkle {tools_version} tools but project.yml pins Sparkle "
            f"{sparkle['requirement'][1]}; bump SPARKLE_VERSION and SPARKLE_SHA256 together with the framework"
        )
    if errors:
        raise PinError("\n".join(errors))
    print("dependency pins agree (name version traits):")
    for name in sorted(harness):
        print(f"  {name} {harness[name]['requirement'][1]} {harness[name]['traits']}")
    print("app only (not in the validation harness): " + ", ".join(
        f"{name} {app[name]['requirement'][1]}" for name in APP_ONLY))
    print(f"sparkle command-line tools {tools_version} (scripts/sparkle-tools.sh)")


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

    def sandbox(name, project=None, package=None, resolved=None, tools=None):
        directory = Path(tempfile.mkdtemp(prefix=f"pins-{name}-"))
        (directory / HARNESS).mkdir(parents=True)
        (directory / SPARKLE_TOOLS).parent.mkdir(parents=True)
        for relative, change in (("project.yml", project), (HARNESS / "Package.swift", package),
                                 (HARNESS / "Package.resolved", resolved), (SPARKLE_TOOLS, tools)):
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
        '            from: "0.18.8",\n            traits: ["Diarizer"]\n        )'
    )
    fluidaudio_declaration = '.package(url: "https://github.com/FluidInference/FluidAudio", exact: "0.18.8", traits: ["Diarizer"])'
    cases = {
        "project-range": ("fluidaudio is not pinned with exactVersion",
                          dict(project=replace("exactVersion: 0.18.8", "from: 0.18.8"))),
        "project-keyboard-range": ("keyboardshortcuts is not pinned with exactVersion",
                                   dict(project=replace("exactVersion: 3.1.0", "from: 3.1.0"))),
        "project-sparkle-range": ("sparkle is not pinned with exactVersion",
                                  dict(project=replace("exactVersion: 2.11.0", "from: 2.11.0"))),
        "project-missing-sparkle": ("project.yml does not declare sparkle", dict(
            project=lambda s: re.sub(r"  Sparkle:\n(    .*\n)+", "", s, count=1))),
        "project-version-differs": ("project.yml pins 0.17.6",
                                    dict(project=replace("exactVersion: 0.18.8", "exactVersion: 0.17.6"))),
        "project-traits-dropped": ("project.yml enables traits", dict(project=replace("    traits: [Diarizer]\n", ""))),
        "project-missing-fluidaudio": ("project.yml does not declare fluidaudio", dict(
            project=lambda s: re.sub(r"  FluidAudio:\n(    .*\n)+", "", s, count=1))),
        "project-unparseable": ("cannot parse",
                                dict(project=replace("    exactVersion: 0.18.8", "   exactVersion: 0.18.8"))),
        "harness-multiline-from": ("fluidaudio is not pinned with exact:",
                                   dict(package=replace(fluidaudio_declaration, multiline_from))),
        "harness-range-helper": ("argmax-oss-swift is not pinned with exact:",
                                 dict(package=replace('exact: "1.2.0"', '.upToNextMajor(from: "1.2.0")'))),
        "harness-version-differs": ("harness pins 1.1.0", dict(package=replace('exact: "1.2.0"', 'exact: "1.1.0"'))),
        "harness-missing-dependency": ("does not declare argmax-oss-swift", dict(package=lambda s: re.sub(
            r',\n\s*\.package\(url: "https://github.com/argmaxinc/argmax-oss-swift", exact: "1.2.0"\)', "", s, count=1
        ).replace('.product(name: "WhisperKit", package: "argmax-oss-swift")', '"HarnessGate"'))),
        "harness-traits-differ": ("harness enables", dict(package=replace(', traits: ["Diarizer"]', ""))),
        "harness-unparseable": ("dump-package", dict(package=lambda s: s + "\nthis is not swift (")),
        "resolved-stale": ("Package.resolved records 0.15.5",
                           dict(resolved=replace('"version" : "0.18.8"', '"version" : "0.15.5"'))),
        "tools-behind-framework": ("installs the Sparkle 2.10.0 tools but project.yml pins Sparkle 2.11.0",
                                   dict(tools=replace("SPARKLE_VERSION=2.11.0", "SPARKLE_VERSION=2.10.0"))),
        "framework-ahead-of-tools": ("installs the Sparkle 2.11.0 tools but project.yml pins Sparkle 2.12.0",
                                     dict(project=replace("exactVersion: 2.11.0", "exactVersion: 2.12.0"))),
        "tools-version-missing": ("exactly one `SPARKLE_VERSION=<value>` line, found 0",
                                  dict(tools=replace("SPARKLE_VERSION=2.11.0", "SPARKLE_VERSION=latest"))),
        "tools-checksum-malformed": ("exactly one `SPARKLE_SHA256=<value>` line, found 0",
                                     dict(tools=lambda s: re.sub(r"^SPARKLE_SHA256=[0-9a-f]+$", "SPARKLE_SHA256=abc", s,
                                                                 count=1, flags=re.MULTILINE))),
        "tools-version-twice": ("exactly one `SPARKLE_VERSION=<value>` line, found 2",
                                dict(tools=lambda s: s + "\nSPARKLE_VERSION=2.11.0\n")),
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
        {"--generated": check_generated, "--self-test": self_test,
         "--notices": check_notices, "--notices-self-test": notices_self_test}.get(
            sys.argv[1] if len(sys.argv) > 1 else "", check_pins)()
    except (PinError, subprocess.SubprocessError, OSError, KeyError, ValueError) as error:
        print(f"error: {error}", file=sys.stderr)
        sys.exit(1)

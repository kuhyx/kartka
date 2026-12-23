#!/usr/bin/env python3
"""Run test files as one compiled bundle, then the ones that need it alone.

`flutter test` compiles every test file on its own, which is most of a shard's
time. Here one generated file imports them all and is compiled once. A file
runs alone after that, as before, when it
  - has a library annotation or a flutter_test_config.dart (a bundle drops
    both),
  - failed in the bundle (tests of one process share their statics), or
  - reported no finished test there (the bundle did not compile, or hung).
So only a run alone can fail the shard. CI never bundles: it is what notices
a file that passes only next to others.

Usage: test_bundle.py <name> <flutter test command...> -- <test path...>
"""

from __future__ import annotations

import json
import re
import subprocess
import sys
import time
from pathlib import Path

ANNOTATION = re.compile(r"^@(TestOn|Skip|Tags|Timeout|OnPlatform|Retry)\b", re.M)
OUT = Path("build/test_bundles")
NO_TESTS_RAN = 79  # `flutter test`'s exit code for it


def test_files(paths: list[str]) -> list[Path]:
    """The test files under paths, each once, in a stable order."""
    found: set[Path] = set()
    for path in map(Path, paths):
        found.update(path.rglob("*_test.dart") if path.is_dir() else [path])
    return sorted(found)


def can_bundle(file: Path) -> bool:
    """Whether the file means the same when another file calls its main()."""
    if ANNOTATION.search(file.read_text(encoding="utf-8")):
        return False
    return not any((d / "flutter_test_config.dart").exists() for d in file.parents)


def bundle_source(files: list[Path]) -> str:
    """A test file with one group per file, named after it."""
    lines = ["import 'package:flutter_test/flutter_test.dart';", ""]
    lines += [f"import '../../{f}' as t{i};" for i, f in enumerate(files)]
    lines += ["", "void main() {"]
    lines += [f"  group('{f}', t{i}.main);" for i, f in enumerate(files)]
    return "\n".join([*lines, "}", ""])


def passed_files(report: str, files: list[Path]) -> set[Path]:
    """The files whose tests all finished well, by `flutter test`'s JSON."""
    running: dict[int, str] = {}
    results: dict[str, set[bool]] = {str(f): set() for f in files}
    for line in report.splitlines():
        try:
            event = json.loads(line)
        except ValueError:  # cut off mid-line by a kill
            continue
        if not isinstance(event, dict):
            continue
        if event.get("type") == "testStart":
            test = event["test"]
            running[test["id"]] = test["name"].split(" ", 1)[0]
        elif event.get("type") == "testDone":
            name, ok = running.pop(event["testID"], ""), event["result"] == "success"
            # Hidden: a setUpAll or tearDownAll, which proves no test ran.
            if name in results and not (ok and event.get("hidden")):
                results[name].add(ok)
    for name in running.values():  # started, never finished: hung or killed
        if name in results:
            results[name].add(False)
    return {Path(name) for name, oks in results.items() if oks == {True}}


def run_bundle(name: str, command: list[str], files: list[Path]) -> set[Path]:
    """Compile and run files as one; returns those that passed."""
    OUT.mkdir(parents=True, exist_ok=True)
    entry, report = OUT / f"{name}_test.dart", OUT / f"{name}.json"
    entry.write_text(bundle_source(files), encoding="utf-8")
    started = time.time()
    code = subprocess.run(
        [*command, f"--file-reporter=json:{report}", str(entry)], check=False
    ).returncode
    # An older report is the last run's: this one never got to write its own.
    if not report.exists() or report.stat().st_mtime < started:
        return set()
    passed = passed_files(report.read_text(encoding="utf-8"), files)
    # Failed, yet no test did: trust none of it.
    return set() if code != 0 and len(passed) == len(files) else passed


def main(argv: list[str]) -> int:
    """Run the bundle, then what is left; the exit code is the latter's."""
    cut = argv.index("--") if "--" in argv else 0
    if cut < 2 or cut == len(argv) - 1:
        print(__doc__, file=sys.stderr)
        return 2
    name, command, files = argv[0], argv[1:cut], test_files(argv[cut + 1 :])
    bundled = [f for f in files if can_bundle(f)]
    passed = run_bundle(name, command, bundled) if len(bundled) > 1 else set()
    alone = [str(f) for f in files if f not in passed]
    print(f"test_bundle: {len(passed)} files passed as one, {len(alone)} run alone")
    print("".join(f"  alone: {f}\n" for f in alone), end="", flush=True)
    if not alone:
        return 0
    code = subprocess.run([*command, *alone], check=False).returncode
    # Only browser tests were left, which the whole shard skips in silence.
    if code == NO_TESTS_RAN and passed == set(bundled) and passed:
        return 0
    return code


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))

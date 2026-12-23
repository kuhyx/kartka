#!/usr/bin/env python3
"""Run test files as one compiled bundle, then the ones that need it alone.

`flutter test` compiles every test file on its own, which is most of a shard's
time. Here one generated file imports them all and is compiled once. A file
runs alone after that, as before, when it
  - has a library annotation (a bundle drops it),
  - failed in the bundle (tests of one process share their statics), or
  - reported no finished test there (the bundle did not compile, or hung).
So only a run alone can fail the shard. CI never bundles: it is what notices
a file that passes only next to others. A file that passed before on the same
code is left out (test_receipts.py), also when the 60 s cap ended that run.

Usage: test_bundle.py <name> <flutter test command...> -- <test path...>
"""

from __future__ import annotations

import json
import re
import shutil
import signal
import subprocess
import sys
import time
from collections.abc import Callable, Iterable
from pathlib import Path

from test_receipts import Receipts

ANNOTATION = re.compile(r"^@(TestOn|Skip|Tags|Timeout|OnPlatform|Retry)\b", re.MULTILINE)
OUT = Path("build/test_bundles")
CACHE = Path("build/test_cache")  # `flutter test`'s
CAP_S = 60  # when capped.sh ends a run
NO_TESTS_RAN = 79  # `flutter test`'s exit code for it


def test_files(paths: list[str]) -> list[Path]:
    """The test files under paths, each once, in a stable order."""
    found: set[Path] = set()
    for path in map(Path, paths):
        found.update(path.rglob("*_test.dart") if path.is_dir() else [path])
    return sorted(found)


def can_bundle(file: Path) -> bool:
    """Whether the file means the same when another file calls its main()."""
    return not ANNOTATION.search(file.read_text(encoding="utf-8"))


def config_of(file: Path) -> Path | None:
    """The flutter_test_config.dart the runner would wrap file's main() in."""
    found = (d / "flutter_test_config.dart" for d in file.parents)
    return next((c for c in found if c.exists()), None)


def bundle_source(files: list[Path]) -> str:
    """A test file with one group per file, named after it, in its config."""
    configs = sorted({c for f in files if (c := config_of(f))})
    lines = ["import 'package:flutter_test/flutter_test.dart';", ""]
    lines += [f"import '../../{c}' as c{i};" for i, c in enumerate(configs)]
    lines += [f"import '../../{f}' as t{i};" for i, f in enumerate(files)]
    lines += ["", "Future<void> main() async {"]
    for config in (None, *configs):
        lines += [f"  await c{configs.index(config)}.testExecutable(() {{"] if config else []
        lines += [
            f"  group('{f}', t{i}.main);" for i, f in enumerate(files) if config_of(f) == config
        ]
        lines += ["  });"] if config else []
    return "\n".join([*lines, "}", ""])


def passed_files(report: str, files: list[Path]) -> set[Path]:
    """The files whose tests all finished well, by `flutter test`'s JSON."""
    running: dict[int, str] = {}
    results: dict[str, set[bool]] = {str(f): set() for f in files}
    latest, ended = "", False
    for line in report.splitlines():
        try:
            event = json.loads(line)
        except ValueError:  # cut off mid-line by a kill
            continue
        if not isinstance(event, dict):
            continue
        if event.get("type") == "testStart":
            test = event["test"]
            latest = running[test["id"]] = test["name"].split(" ", 1)[0]
        elif event.get("type") == "testDone":
            name, ok = running.pop(event["testID"], ""), event["result"] == "success"
            # Hidden: a setUpAll or tearDownAll, which proves no test ran.
            if name in results and not (ok and event.get("hidden")):
                results[name].add(ok)
        ended = ended or event.get("type") == "done"
    # Killed: the files run in order, so only the latest may have tests left.
    for name in [*running.values(), *([] if ended else [latest])]:
        if name in results:
            results[name].add(False)
    return {Path(name) for name, oks in results.items() if oks == {True}}


def run_bundle(
    name: str, command: list[str], files: list[Path], record: Callable[[Iterable[Path]], None]
) -> set[Path]:
    """Compile and run files as one; records and returns those that passed."""
    OUT.mkdir(parents=True, exist_ok=True)
    entry, report = OUT / f"{name}_test.dart", OUT / f"{name}.json"
    entry.write_text(bundle_source(files), encoding="utf-8")
    report.unlink(missing_ok=True)  # the last run's: this one may write none
    code, started, signalled = 0, time.monotonic(), False
    try:
        code = subprocess.run(
            [*command, f"--file-reporter=json:{report}", str(entry)], check=False
        ).returncode
    except SystemExit:  # from stop()
        signalled = True
        raise
    finally:
        text = report.read_text(encoding="utf-8") if report.exists() else ""
        passed = passed_files(text, files)
        # Failed, yet no test did: trust none of it.
        if code != 0 and len(passed) == len(files):
            passed = set()
        record(passed)
        # Out of memory before any test: a killed run left half a compile
        # cache, on which the compiler grows until the memory cap.
        if signalled and not passed and time.monotonic() - started < CAP_S - 10:
            shutil.rmtree(CACHE, ignore_errors=True)
    return passed


def stop(*_: object) -> None:
    """On the cap's SIGTERM: end the run, keeping what passed so far."""
    raise SystemExit(128 + signal.SIGTERM)


def main(argv: list[str]) -> int:
    """Run the bundle, then what is left; the exit code is the latter's."""
    cut = argv.index("--") if "--" in argv else 0
    if cut < 2 or cut == len(argv) - 1:
        print(__doc__, file=sys.stderr)
        return 2
    name, command, every = argv[0], argv[1:cut], test_files(argv[cut + 1 :])
    receipts = Receipts()
    digests = receipts.digests(every)
    files = [f for f in every if digests.get(f) not in receipts.kept]
    if len(files) < len(every):
        print(f"test_bundle: {len(every) - len(files)} files unchanged since they passed")
    if not files:
        return 0
    return run(
        name,
        command,
        files,
        lambda ok: receipts.record({f: digests[f] for f in ok if f in digests}),
        some_passed=len(files) < len(every),
    )


def run(
    name: str,
    command: list[str],
    files: list[Path],
    record: Callable[[Iterable[Path]], None],
    *,
    some_passed: bool,
) -> int:
    """Run files, telling record which passed; the exit code of the shard.

    some_passed: other files of the shard passed before on the same code.
    """
    bundled = [f for f in files if can_bundle(f)]
    passed = run_bundle(name, command, bundled, record) if len(bundled) > 1 else set()
    alone = [str(f) for f in files if f not in passed]
    print(f"test_bundle: {len(passed)} files passed as one, {len(alone)} run alone")
    print("".join(f"  alone: {f}\n" for f in alone), end="", flush=True)
    if not alone:
        return 0
    code = subprocess.run([*command, *alone], check=False).returncode
    # Only browser tests were left, which the whole shard skips in silence.
    if code == NO_TESTS_RAN and passed == set(bundled) and (passed or some_passed):
        code = 0
    if code == 0:
        record(f for f in files if f not in passed)
    return code


if __name__ == "__main__":
    signal.signal(signal.SIGTERM, stop)
    sys.exit(main(sys.argv[1:]))

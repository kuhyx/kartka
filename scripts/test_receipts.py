#!/usr/bin/env python3
"""Which test files already passed on exactly the code they run.

The gate ran all 509 test files for every commit, though a commit touches the
code of a few. A test file's digest covers what decides its result: the file,
every Dart file it imports (through others too), the locked packages, the
Flutter version and the assets. Test code that reads files itself (`File(`,
`Directory(`, `Process.`) names them: its digest also covers every path of
this repo it spells out, up to the first variable part. A digest that passed is kept in the git folder all worktrees
share, and test_bundle.py leaves that file out. CI has no receipts and runs
everything; KARTKA_TEST_ALL=1 does so here.
"""

from __future__ import annotations

import hashlib
import os
import re
import subprocess
import sys
from functools import cache
from pathlib import Path

DIRECTIVE = re.compile(r"^\s*(?:import|export|part)\b([^;]*);", re.MULTILINE)
QUOTED = re.compile(r"""['"]([^'"]+\.dart)['"]""")
READS_FILES = re.compile(r"\b(?:File|Directory|Link|Process)\b(?:\.\w+)?\(")
OWN_PACKAGES = {"package:kartka/": "lib", "package:kartka_desktop/": "desktop/lib"}
ALWAYS = ("pubspec.yaml", "pubspec.lock", ".fvmrc", "dart_test.yaml", "assets")
KEEP = 20000  # receipts, newest last: 40 commits that each touch every file


def _git(*args: str) -> str | None:
    done = subprocess.run(["git", *args], capture_output=True, text=True, check=False)
    return done.stdout if done.returncode == 0 else None


def _sha(parts: list[str]) -> str:
    return hashlib.sha256("\n".join(parts).encode()).hexdigest()[:32]


def imported(file: Path, text: str) -> set[Path]:
    """The files of this repo that file names in a directive."""
    found: set[Path] = set()
    for directive in DIRECTIVE.findall(text):
        for uri in QUOTED.findall(directive):
            own = next((p for p in OWN_PACKAGES if uri.startswith(p)), None)
            if own:
                found.add(Path(OWN_PACKAGES[own], uri.removeprefix(own)))
            elif ":" not in uri:
                found.add(Path(os.path.normpath(file.parent / uri)))
    return found


class Receipts:
    """Digests of the working tree's test files against the kept ones."""

    def __init__(self) -> None:
        """Reads the kept digests; none outside git, in CI or when told so."""
        common = _git("rev-parse", "--git-common-dir")
        off = os.environ.get("CI") or os.environ.get("KARTKA_TEST_ALL")
        self.store = Path(common.strip(), "test-receipts") if common and not off else None
        self.kept: set[str] = set()
        if self.store and self.store.exists():
            self.kept = set(self.store.read_text(encoding="utf-8").split())
        self._read = cache(self._read_once)
        names = _git("ls-files", "-co", "--exclude-standard") if self.store else ""
        self.files = sorted(set((names or "").splitlines()))
        tops = "|".join(sorted({re.escape(n.split("/")[0]) for n in self.files}, key=len)[::-1])
        self.named = re.compile(rf"(?<=['\"/])(?:{tops})(?![\w.-])(?:/[\w./-]*)?")
        self._listing = cache(self._list_once)

    def _read_once(self, file: Path) -> tuple[str, frozenset[Path], frozenset[str]]:
        """The file's hash, what it imports and the paths it may read."""
        if not file.is_file():
            return "missing", frozenset(), frozenset()
        text = file.read_text(encoding="utf-8")
        reads: list[str] = []
        if file.parts[0] == "test" and READS_FILES.search(text):
            reads = self.named.findall(DIRECTIVE.sub("", text))
        return _sha([text]), frozenset(imported(file, text)), frozenset(reads)

    def _list_once(self, start: str) -> str:
        """A hash over every file whose path begins with start."""
        return _sha([
            f"{name} {hashlib.sha256(Path(name).read_bytes()).hexdigest()}"
            for name in self.files
            if name.startswith(start) and Path(name).is_file()
        ])

    def digest(self, test: Path) -> str:
        """What decides the result of the test file, as one hash."""
        code, paths = self.inputs(test)
        parts = [f"{file} {self._read(file)[0]}" for file in sorted(code)]
        parts += [f"{path} {self._listing(path)}" for path in sorted(paths)]
        return _sha([str(test), *parts])

    def inputs(self, test: Path) -> tuple[set[Path], set[str]]:
        """The Dart files the test file runs and the path starts it reads."""
        # The runner loads a config for the tests of its folder, imported by none.
        seen = {test} | {
            c for d in test.parents if (c := d / "flutter_test_config.dart").exists()
        }
        todo, paths = list(seen), set(ALWAYS)
        while todo:
            _, imports, reads = self._read(todo.pop())
            paths |= reads
            new = imports - seen
            seen |= new
            todo += new
        return seen, paths

    def digests(self, tests: list[Path]) -> dict[Path, str]:
        """The digest of each of tests; empty when receipts are off."""
        return {t: self.digest(t) for t in tests} if self.store else {}

    def record(self, passed: dict[Path, str]) -> None:
        """Keeps the digests of passed, but for files edited meanwhile."""
        now = Receipts()
        new = {d for t, d in passed.items() if now.digest(t) == d} - now.kept
        if not self.store or not new:
            return
        with self.store.open("a", encoding="utf-8") as out:
            out.write("".join(f"{d}\n" for d in sorted(new)))
        lines = self.store.read_text(encoding="utf-8").splitlines(keepends=True)
        if len(lines) > 2 * KEEP:
            part = self.store.with_suffix(f".{os.getpid()}")
            part.write_text("".join(lines[-KEEP:]), encoding="utf-8")
            part.replace(self.store)


def main(command: list[str]) -> int:
    """Run the whole suite as command; when green, keep every test's receipt.

    The gate's shards then skip flutter, and so the build queue, whose wait
    counts against their 60 s cap.
    """
    receipts = Receipts()
    every = [Path(f) for f in receipts.files if re.match(r"test/.*_test\.dart$", f)]
    digests = receipts.digests([f for f in every if f.is_file()])
    code = subprocess.run(command, check=False).returncode
    if code == 0:
        receipts.record(digests)
    return code


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))

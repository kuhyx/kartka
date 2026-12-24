#!/usr/bin/env python3
"""Tests of test_receipts.py on a throwaway repo. Run by gate_static.sh."""

from __future__ import annotations

import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

import test_bundle
from test_receipts import Receipts, main

A = Path("test/a_test.dart")
FILES = {
    "lib/one.dart": "import 'src/two.dart'\n    if (dart.library.io) 'src/two_io.dart';\n",
    "lib/src/two.dart": "part 'two.g.dart';\n",
    "lib/src/two_io.dart": "",
    "lib/src/two.g.dart": "part of 'two.dart';\n",
    "lib/other.dart": "",
    "test/a_test.dart": "import 'package:kartka/one.dart';\n",
    "test/reads_test.dart": "final f = File('test/fixtures/x/$name.json'); // see docs\n",
    "test/walks_test.dart": "final d = Directory('lib');\n",
    "test/fixtures/x/1.json": "{}",
    "docs/a.md": "",
    "pubspec.lock": "",
}


class ReceiptsTest(unittest.TestCase):
    """Which edits make which test file run again."""

    def setUp(self) -> None:
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.addCleanup(os.chdir, Path.cwd())
        os.chdir(tmp.name)
        env = mock.patch.dict(os.environ)
        env.start()
        self.addCleanup(env.stop)
        for name in ("CI", "KARTKA_TEST_ALL", "GIT_DIR", "GIT_INDEX_FILE", "GIT_WORK_TREE"):
            os.environ.pop(name, None)
        subprocess.run(["git", "init", "-q"], check=True)
        for name, text in FILES.items():
            self._write(name, text)

    @staticmethod
    def _write(name: str, text: str) -> None:
        Path(name).parent.mkdir(parents=True, exist_ok=True)
        Path(name).write_text(text, encoding="utf-8")

    def _rerun_after(self, name: str) -> set[str]:
        """The test files whose digest an edit of name changes."""
        tests = test_bundle.test_files(["test"])
        before = Receipts().digests(tests)
        self._write(name, "// edited\n")
        after = Receipts().digests(tests)
        self._write(name, FILES.get(name, ""))
        return {t.stem.removesuffix("_test") for t in tests if before[t] != after[t]}

    def test_an_import_counts_through_others_parts_and_conditions(self) -> None:
        for name in ("lib/one.dart", "lib/src/two_io.dart", "lib/src/two.g.dart"):
            self.assertEqual(self._rerun_after(name), {"a", "walks"}, name)
        self.assertEqual(self._rerun_after("lib/other.dart"), {"walks"})

    def test_a_test_that_reads_files_counts_the_paths_it_names(self) -> None:
        self.assertEqual(self._rerun_after("test/fixtures/x/1.json"), {"reads"})
        self.assertEqual(self._rerun_after("test/fixtures/x/new.json"), {"reads"})
        self.assertEqual(self._rerun_after("docs/a.md"), set())

    def test_packages_and_a_test_config_count_for_all(self) -> None:
        for name in ("pubspec.lock", "assets/a.js", "test/flutter_test_config.dart"):
            self.assertEqual(self._rerun_after(name), {"a", "reads", "walks"}, name)

    def test_only_code_unchanged_during_the_run_is_recorded(self) -> None:
        old = Receipts().digests([A])
        self._write("lib/one.dart", "// edited\n")
        Receipts().record(old)
        self.assertEqual(Receipts().kept, set())
        now = Receipts().digests([A])
        Receipts().record(now)
        self.assertEqual(Receipts().kept, set(now.values()))

    def test_the_shard_runs_only_what_has_no_receipt(self) -> None:
        self._write("flutter", '#!/bin/bash\necho "$*" >>calls\n')
        Path("flutter").chmod(0o755)
        command = ["s", "./flutter", "--", "test"]
        self.assertEqual(test_bundle.main(command), 0)
        self.assertIn("reads_test.dart", Path("calls").read_text(encoding="utf-8"))
        Path("calls").unlink()
        self.assertEqual(test_bundle.main(command), 0)
        self.assertFalse(Path("calls").exists())
        self._write("lib/src/two.dart", "// edited\n")
        Receipts().record(Receipts().digests([Path("test/walks_test.dart")]))
        self.assertEqual(test_bundle.main(command), 0)
        self.assertEqual(Path("calls").read_text(encoding="utf-8"), "test/a_test.dart\n")
        with mock.patch.dict(os.environ, {"KARTKA_TEST_ALL": "1"}):
            self.assertEqual(test_bundle.main(command), 0)
        self.assertIn("walks_test.dart", Path("calls").read_text(encoding="utf-8"))

    def test_a_green_suite_keeps_every_receipt(self) -> None:
        tests = test_bundle.test_files(["test"])
        for code, kept in ((1, False), (0, True)):
            self.assertEqual(main([sys.executable, "-c", f"raise SystemExit({code})"]), code)
            receipts = Receipts()
            self.assertEqual(set(receipts.digests(tests).values()) <= receipts.kept, kept)


if __name__ == "__main__":
    unittest.main()

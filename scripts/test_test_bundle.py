#!/usr/bin/env python3
"""Tests of test_bundle.py with a fake `flutter test`. Run by gate_static.sh."""

from __future__ import annotations

import contextlib
import io
import json
import os
import signal
import tempfile
import unittest
from pathlib import Path

import test_bundle

# Stands in for `flutter test`: logs its arguments, and for a bundle copies
# the prepared report to where --file-reporter points.
FAKE = """\
#!/bin/bash
echo "$*" >> calls
[[ "$1" == --file-reporter=json:* ]] || exit "$(cat alone.rc)"
[[ ! -f report ]] || cp report "${1#--file-reporter=json:}"
exit "$(cat bundle.rc)"
"""


DONE = '{"type": "done", "success": true}\n'


def _done(number: int, name: str, result: str = "success", *, hidden: bool = False) -> str:
    start = {"type": "testStart", "test": {"id": number, "name": name}}
    done = {"type": "testDone", "testID": number, "result": result, "hidden": hidden}
    return f"{json.dumps(start)}\n{json.dumps(done)}\n"


class BundleTest(unittest.TestCase):
    """main() against the fake, in a throwaway folder."""

    def setUp(self) -> None:
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.addCleanup(os.chdir, Path.cwd())
        os.chdir(tmp.name)
        Path("flutter").write_text(FAKE, encoding="utf-8")
        Path("flutter").chmod(0o755)
        Path("test/cfg").mkdir(parents=True)
        Path("test/cfg/flutter_test_config.dart").touch()
        for name in ("a", "b", "c"):
            Path(f"test/{name}_test.dart").write_text("void main() {}\n", encoding="utf-8")

    def _run(self, report: str | None, bundle_rc: int, alone_rc: int = 0) -> tuple[int, list[str]]:
        if report is not None:
            Path("report").write_text(report, encoding="utf-8")
        Path("bundle.rc").write_text(str(bundle_rc), encoding="utf-8")
        Path("alone.rc").write_text(str(alone_rc), encoding="utf-8")
        with contextlib.redirect_stdout(io.StringIO()):
            code = test_bundle.main(["s", "./flutter", "--", "test"])
        return code, Path("calls").read_text(encoding="utf-8").splitlines()[1:]

    @staticmethod
    def _all_pass() -> str:
        return "".join(_done(i, f"test/{n}_test.dart works") for i, n in enumerate("abc")) + DONE

    def test_a_green_bundle_is_the_whole_run(self) -> None:
        self.assertEqual(self._run(self._all_pass(), 0), (0, []))
        source = Path("build/test_bundles/s_test.dart").read_text(encoding="utf-8")
        self.assertIn("group('test/b_test.dart', t1.main);", source)

    def test_only_a_run_alone_fails_the_shard(self) -> None:
        report = self._all_pass() + _done(9, "test/b_test.dart leaks", "failure")
        self.assertEqual(self._run(report, 1), (0, ["test/b_test.dart"]))
        self.assertEqual(self._run(report, 1, 1)[0], 1)

    def test_a_file_without_a_finished_test_runs_alone(self) -> None:
        hung = json.dumps({"type": "testStart", "test": {"id": 5, "name": "test/c_test.dart x"}})
        report = _done(1, "test/a_test.dart x") + _done(2, "test/b_test.dart (setUpAll)", hidden=True)
        self.assertEqual(
            self._run(report + hung + '\n{"type": "te', 1), (0, ["test/b_test.dart test/c_test.dart"])
        )

    def test_a_bundle_that_fails_outside_a_test_proves_nothing(self) -> None:
        everything = ["test/a_test.dart test/b_test.dart test/c_test.dart"]
        self.assertEqual(self._run(self._all_pass(), 1), (0, everything))

    def test_a_killed_bundle_vouches_for_all_but_its_latest_file(self) -> None:
        files = [Path(f"test/{n}_test.dart") for n in "abc"]
        two = _done(1, "test/a_test.dart x") + _done(2, "test/b_test.dart first of two")
        self.assertEqual(test_bundle.passed_files(two, files), {files[0]})
        self.assertEqual(test_bundle.passed_files(two + DONE, files), set(files[:2]))
        Path("report").write_text(two, encoding="utf-8")
        Path("flutter").write_text(FAKE.replace('exit "$(cat bundle.rc)"', "kill $PPID; sleep 5"))
        kept: list[Path] = []
        old = signal.signal(signal.SIGTERM, test_bundle.stop)
        self.addCleanup(signal.signal, signal.SIGTERM, old)
        with self.assertRaises(SystemExit) as end:
            test_bundle.run_bundle("s", ["./flutter"], files, kept.extend)
        self.assertEqual((end.exception.code, kept), (143, files[:1]))
        # The cache is fine when tests ran on it, else dropped.
        test_bundle.CACHE.mkdir(parents=True)
        for report, left in ((two, True), ("", False)):
            Path("report").write_text(report, encoding="utf-8")
            with self.assertRaises(SystemExit):
                test_bundle.run_bundle("s", ["./flutter"], files, kept.extend)
            self.assertEqual(test_bundle.CACHE.exists(), left)

    def test_an_older_report_is_not_read(self) -> None:
        old = Path("build/test_bundles/s.json")
        old.parent.mkdir(parents=True)
        old.write_text(self._all_pass(), encoding="utf-8")
        os.utime(old, (1, 1))
        everything = ["test/a_test.dart test/b_test.dart test/c_test.dart"]
        self.assertEqual(self._run(None, 1), (0, everything))

    def test_annotated_files_run_alone_and_configured_ones_in_their_config(self) -> None:
        Path("test/c_test.dart").write_text("@TestOn('vm')\nlibrary;\n", encoding="utf-8")
        Path("test/cfg/d_test.dart").touch()
        report = self._all_pass() + _done(8, "test/cfg/d_test.dart works") + DONE
        self.assertEqual(self._run(report, 0), (0, ["test/c_test.dart"]))
        source = Path("build/test_bundles/s_test.dart").read_text(encoding="utf-8")
        self.assertIn("import '../../test/cfg/flutter_test_config.dart' as c0;", source)
        wrapped = source.split("await c0.testExecutable(() {")[1]
        self.assertIn("group('test/cfg/d_test.dart', t2.main);", wrapped)
        self.assertNotIn("test/a_test.dart", wrapped)

    def test_no_test_left_to_run_is_fine_only_after_a_green_bundle(self) -> None:
        Path("test/c_test.dart").write_text("@TestOn('browser')\nlibrary;\n", encoding="utf-8")
        self.assertEqual(self._run(self._all_pass(), 0, 79)[0], 0)
        self.assertEqual(self._run(_done(1, "test/a_test.dart x"), 1, 79)[0], 79)


if __name__ == "__main__":
    unittest.main()

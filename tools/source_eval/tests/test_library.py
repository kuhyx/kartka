# Copyright (c) 2026 Krzysztof Rudnicki
from __future__ import annotations

import json
from typing import cast
lazy from pathlib import Path

from source_eval import cli, library
from source_eval.app import MORE_WORK
from source_eval.budget import BudgetExhausted
from source_eval.models import RefTitle
from source_eval.reference import anilist
from source_eval.report import META_PATH
from tests.app_helpers import make_app
from tests.fakes import FakeTransport, resp
lazy from source_eval.polite import PoliteClient

_SUWA_ID = "suwayomi:4709139914729853090"


def _backup(
    path: Path, titles: list[str], *, extra: list[object] | None = None
) -> Path:
    library_items: list[object] = [
        {"key": f"mangadex|/{i}", "title": t, "sourceId": "mangadex"}
        for i, t in enumerate(titles)
    ]
    path.write_text(json.dumps({"library": [*library_items, *(extra or [])]}))
    return path


class _Writer:
    def __init__(self) -> None:
        self.calls: list[tuple[str, dict[str, object]]] = []

    def patch(self, path: str, data: dict[str, object]) -> None:
        self.calls.append((path, data))


def _report(path: Path, run_id: str, keep: list[str]) -> Path:
    sources = [{"id": i, "verdict": "keep"} for i in keep]
    sources.append({"id": "plugin:legacy-x", "verdict": "cut"})
    path.write_text(json.dumps({"runId": run_id, "sources": sources}))
    return path


def test_import_keeps_live_titled_entries_once(tmp_path: Path) -> None:
    state = tmp_path / "state"
    assert library.load_entries(state) == []
    extra: list[object] = [
        {"key": "a|/x", "title": "Gone", "removed": True},
        {"key": "a|/y", "title": "  "},
        {"key": "a|/z"},
        {"key": "mangadex|/0", "title": "Yotsuba to!", "sourceId": "mangadex"},
    ]
    backup = _backup(tmp_path / "b.json", ["Yotsuba to!"], extra=extra)
    assert library.import_backup(backup, state) == 1
    assert library.load_entries(state) == [
        library.Entry("mangadex|/0", "Yotsuba to!", "mangadex")
    ]


def test_library_ref_puts_the_entry_title_first() -> None:
    entry = library.Entry("k", "Yotsubato", "s")
    assert library.library_ref(entry, None) == RefTitle(
        key="k", titles=("Yotsubato",), origins=("library",)
    )
    found = RefTitle(
        key="anilist:1",
        titles=("Yotsuba&!", "Yotsubato"),
        anilist_id=1,
        native="よつばと",
        country="JP",
    )
    ref = library.library_ref(entry, found)
    assert ref.titles == ("Yotsubato", "Yotsuba&!")
    assert (ref.key, ref.anilist_id) == ("k", 1)
    assert (ref.native, ref.country) == ("よつばと", "JP")


def test_resolve_retries_after_an_anilist_error(tmp_path: Path) -> None:
    app, _, _, _ = make_app(tmp_path)
    t = FakeTransport()
    t.add(anilist.ENDPOINT, resp(500, "x"))
    app.transport = t
    entries = [library.Entry("k", "Yotsuba to!", "s")]
    deadline, per_request = app.limits(None)
    client = app.client(budget=per_request)
    assert library.resolve(client, app.s.state_dir, entries, deadline) is None


class _PacedOut:
    """A client whose pace wait would pass the deadline."""

    def fetch(self, *_args: object, **_kwargs: object) -> object:
        raise BudgetExhausted


def test_resolve_stops_when_the_pace_wait_passes_the_deadline(
    tmp_path: Path,
) -> None:
    app, _, _, _ = make_app(tmp_path)
    entries = [library.Entry("k", "Yotsuba to!", "s")]
    deadline, _ = app.limits(None)
    client = cast("PoliteClient", _PacedOut())
    assert library.resolve(client, app.s.state_dir, entries, deadline) is None


def test_summary_counts_found_missing_and_unsure() -> None:
    entries = [
        library.Entry("a", "Alpha", "old"),
        library.Entry("b", "beta", "old"),
        library.Entry("c", "Gamma", "dead"),
        library.Entry("d", "Delta", "old"),
    ]
    results: dict[str, dict[str, dict[str, object]]] = {
        "s1": {
            "a": {"status": "found"},
            "b": {"status": "missing"},
            "c": {"status": "error"},
            "d": {"status": "missing"},
        },
        "s2": {"a": {"status": "missing"}, "b": {"status": "missing"}},
    }
    got = library.summarize("R", entries, ["s1", "s2"], results)
    assert got == {
        "runId": "R",
        "entries": 4,
        "covered": 1,
        "ratio": 0.25,
        "unsure": 2,
        "keptSources": {"s1": 1, "s2": 0},
        "uncovered": [
            {"title": "Gamma", "sourceId": "dead", "unsure": True},
            {"title": "beta", "sourceId": "old", "unsure": False},
            {"title": "Delta", "sourceId": "old", "unsure": True},
        ],
    }
    assert library.summarize("R", [], [], {})["ratio"] is None


def test_kept_ids() -> None:
    report: dict[str, object] = {
        "sources": [{"id": "a", "verdict": "keep"}, {"id": "b", "verdict": "cut"}]
    }
    assert library.kept_ids(report) == ["a"]
    assert library.kept_ids({}) == []


def test_run_resolves_searches_kept_sources_and_publishes(tmp_path: Path) -> None:
    app, _, _, lines = make_app(tmp_path)
    assert app.cmd_candidates() == 0
    out = tmp_path / "out" / "library.json"
    state = app.s.state_dir
    rep = tmp_path / "report.json"
    assert library.library_cmd(app, "R", rep, out, None, None) == 0
    assert "no entries" in lines[-1]

    library.import_backup(
        _backup(tmp_path / "b.json", ["Yotsuba to!", "Totally different"]), state
    )
    assert library.library_cmd(app, "R", rep, out, None, 0) == MORE_WORK
    assert library.library_cmd(app, "R", rep, out, None, None) == 1
    assert "report' first" in lines[-1]

    _report(rep, "R", ["mangadex", _SUWA_ID])
    assert library.library_cmd(app, "R", rep, out, None, 0) == MORE_WORK
    writer = _Writer()
    assert library.library_cmd(app, "R", rep, out, writer, None) == 0
    summary = json.loads(out.read_text())
    assert (summary["entries"], summary["covered"]) == (2, 1)
    assert summary["keptSources"] == {"mangadex": 1, _SUWA_ID: 0}
    assert summary["uncovered"] == [
        {"title": "Totally different", "sourceId": "mangadex", "unsure": True}
    ]
    assert writer.calls == [(META_PATH, {"library": summary})]
    assert library.library_cmd(app, "R", rep, out, None, None) == 0  # resumes
    assert json.loads(out.read_text()) == summary
    refs = json.loads((state / "library" / "refs.json").read_text())
    assert refs["mangadex|/0"]["anilistId"] == 30104
    assert refs["mangadex|/1"]["titles"] == ["Totally different"]


def test_a_source_that_keeps_failing_stops(tmp_path: Path) -> None:
    app, _, _, _ = make_app(tmp_path)
    assert app.cmd_candidates() == 0
    state = app.s.state_dir
    titles = [f"Totally different {i}" for i in range(7)]
    library.import_backup(_backup(tmp_path / "b.json", titles), state)
    rep = _report(tmp_path / "report.json", "R", [_SUWA_ID])
    out = tmp_path / "out.json"
    assert library.library_cmd(app, "R", rep, out, None, None) == 0
    got = library.load_results(state, "R", _SUWA_ID)
    assert got["stopped"] is True
    assert len(got["results"]) == library.ERRORS_IN_A_ROW  # type: ignore[arg-type]
    assert json.loads(out.read_text())["unsure"] == len(titles)


def test_cli_library_import_and_run(tmp_path: Path) -> None:
    app, _, _, lines = make_app(tmp_path)
    parser = cli._parser()
    writer = _Writer()

    def call(*argv: str) -> int:
        return cli.dispatch(app, parser.parse_args(argv), lambda: writer)  # type: ignore[arg-type,return-value]

    assert app.cmd_candidates() == 0
    assert call("library", "import") == 2
    backup = _backup(tmp_path / "b.json", ["Yotsuba to!"])
    assert call("library", "import", "--backup", str(backup)) == 0
    assert lines[-1] == "library: 1 entries imported"
    assert call("library", "run", "--run", "R") == 1
    rep = _report(tmp_path / "r.json", "R", [])
    out = tmp_path / "l.json"
    argv = ["library", "run", "--run", "R", "--report", str(rep), "--out", str(out)]
    assert call(*argv, "--publish") == 0
    assert json.loads(out.read_text())["covered"] == 0
    assert writer.calls[0][0] == META_PATH
    ids = ["library", "run", "--run", "Z", "--out", str(out), "--ids", "mangadex"]
    assert call(*ids) == 0
    assert json.loads(out.read_text())["keptSources"] == {"mangadex": 1}

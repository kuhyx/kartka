# Copyright (c) 2026 Krzysztof Rudnicki
"""``library``: the share of kuhy's library the kept sources hold.

The weekly ranking scores each source on a reference sample (AniList's top
Japanese titles), never on the library itself, so a cut can leave library
entries with no kept source (2026-12-07: 62 entries only on cut sources).
This step measures that gap directly:

1. ``library import --backup F`` stores the entries of a Kartka backup
   (``library``, minus removed ones) as ``library/entries.json`` in the
   state dir (kuhy's titles stay out of the repository).
2. ``library run --run R`` looks each title up on AniList once (its other
   names: a library title is often romaji, a source's English), then
   searches every entry on each source the run's report keeps, resumably
   (``library/runs/<run>/<sha1(id)>.json``), and writes the summary
   (``out/library.json``); ``--publish`` adds it to the run meta in RTDB
   as ``library``.

An entry is covered when any kept source finds it.
"""

from __future__ import annotations

from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
from functools import partial
import threading
from typing import TYPE_CHECKING, cast

from source_eval.budget import MORE_WORK, BudgetExhausted, within
from source_eval.candidates import catalog
from source_eval.evaluate import search_one
from source_eval.fsio import read_json, write_json_atomic
from source_eval.models import RefTitle
from source_eval.reference import anilist
from source_eval.report import META_PATH
from source_eval.runner import by_host
from source_eval.state import sha1

if TYPE_CHECKING:
    from pathlib import Path

    from source_eval.app import App
    from source_eval.budget import Deadline, RequestBudget
    from source_eval.models import Candidate
    from source_eval.polite import PoliteClient
    from source_eval.report import RtdbWriter

LIBRARY_DIR = "library"
#: Stop searching a source after this many errors in a row: it is down, and
#: its entries count as not searched.
ERRORS_IN_A_ROW = 5
#: The meta child the summary is published as.
META_CHILD = "library"


@dataclass(frozen=True, slots=True)
class Entry:
    """One library entry: its Kartka key, title and source."""

    key: str
    title: str
    source_id: str


def _dir(state_dir: Path) -> Path:
    return state_dir / LIBRARY_DIR


def import_backup(backup: Path, state_dir: Path) -> int:
    """Store the live entries of the Kartka backup ``backup``; their count."""
    data = cast("dict[str, object]", read_json(backup, {}))
    entries: dict[str, dict[str, str]] = {}
    for item in cast("list[dict[str, object]]", data.get("library", [])):
        title, key = item.get("title"), item.get("key")
        if item.get("removed") or not isinstance(title, str) or not title.strip():
            continue
        entries[str(key)] = {
            "key": str(key),
            "title": title.strip(),
            "sourceId": str(item.get("sourceId", "")),
        }
    write_json_atomic(_dir(state_dir) / "entries.json", list(entries.values()))
    return len(entries)


def load_entries(state_dir: Path) -> list[Entry]:
    """The imported entries (none before an import)."""
    raw = cast("list[dict[str, str]]", read_json(_dir(state_dir) / "entries.json", []))
    return [Entry(e["key"], e["title"], e["sourceId"]) for e in raw]


def library_ref(entry: Entry, found: RefTitle | None) -> RefTitle:
    """``entry`` as a reference title: its own title first, then AniList's."""
    if found is None:
        return RefTitle(key=entry.key, titles=(entry.title,), origins=("library",))
    titles = tuple(dict.fromkeys((entry.title, *found.titles)))
    return RefTitle(
        key=entry.key,
        titles=titles,
        anilist_id=found.anilist_id,
        origins=("library",),
        native=found.native,
        country=found.country,
    )


def resolve(
    client: PoliteClient, state_dir: Path, entries: list[Entry], deadline: Deadline
) -> dict[str, RefTitle] | None:
    """Every entry with its AniList names; None until all are looked up.

    One lookup per entry ever (``library/refs.json``); an AniList error, or
    a pace wait past the deadline, stops the call, to go on next time.
    """
    path = _dir(state_dir) / "refs.json"
    raw = cast("dict[str, dict[str, object]]", read_json(path, {}))
    try:
        for entry in entries:
            if entry.key in raw:
                continue
            if deadline.expired():
                return None
            ref = library_ref(entry, anilist.search(client, entry.title))
            raw[entry.key] = ref.to_json()
            write_json_atomic(path, raw)
    except anilist.AniListError, BudgetExhausted:
        return None
    return {e.key: RefTitle.from_json(raw[e.key]) for e in entries}


def kept_ids(report: dict[str, object]) -> list[str]:
    """The ids the report keeps."""
    sources = cast("list[dict[str, object]]", report.get("sources", []))
    return [str(r["id"]) for r in sources if r.get("verdict") == "keep"]


def _results_path(state_dir: Path, run_id: str, source_id: str) -> Path:
    return _dir(state_dir) / "runs" / run_id / f"{sha1(source_id)}.json"


def load_results(state_dir: Path, run_id: str, source_id: str) -> dict[str, object]:
    """``{"id", "results": {entry key: search result}, "stopped"}`` so far."""
    path = _results_path(state_dir, run_id, source_id)
    data = read_json(path, None)
    if isinstance(data, dict):
        return cast("dict[str, object]", data)
    return {"id": source_id, "results": {}, "stopped": False}


@dataclass(frozen=True, slots=True)
class _Pass:
    """What every source of one ``library run`` call shares."""

    app: App
    run_id: str
    refs: dict[str, RefTitle]
    deadline: Deadline
    per_request: RequestBudget
    slots: threading.Semaphore


def _search_source(job: _Pass, cand: Candidate) -> bool:
    """Search every entry on ``cand``; True when nothing is left."""
    app, run_id, refs, deadline = job.app, job.run_id, job.refs, job.deadline
    slots, per_request = job.slots, job.per_request
    state = load_results(app.s.state_dir, run_id, cand.id)
    results = cast("dict[str, dict[str, object]]", state["results"])
    backend = app.backend(cand, app.client(budget=per_request, inflight=slots))
    for key, ref in refs.items():
        if state["stopped"]:
            break
        if key in results:
            continue
        if deadline.expired():
            return False
        results[key] = search_one(backend, cand, ref)
        tail = list(results.values())[-ERRORS_IN_A_ROW:]
        state["stopped"] = len(tail) == ERRORS_IN_A_ROW and all(
            r["status"] == "error" for r in tail
        )
        write_json_atomic(_results_path(app.s.state_dir, run_id, cand.id), state)
    return True


def search_kept(
    app: App,
    run_id: str,
    cands: list[Candidate],
    refs: dict[str, RefTitle],
    limits: tuple[Deadline, RequestBudget],
) -> bool:
    """Search every entry on every kept source, one lane per host."""
    slots = threading.Semaphore(max(1, len(cands)))
    job = _Pass(app, run_id, refs, *limits, slots)

    def lane(group: list[Candidate]) -> bool:
        return all(within(partial(_search_source, job, c)) for c in group)

    groups = by_host(cands)
    with ThreadPoolExecutor(max_workers=max(1, len(groups))) as pool:
        done = list(pool.map(lane, groups))
    app.gate.flush()
    return all(done)


def summarize(
    run_id: str,
    entries: list[Entry],
    kept: list[str],
    results: dict[str, dict[str, dict[str, object]]],
) -> dict[str, object]:
    """Coverage of ``entries`` by the ``kept`` sources' search ``results``.

    ``unsure`` counts uncovered entries some kept source could not search
    (an error, or a source that stopped): they may still be there.
    """
    by_source = {
        sid: sum(1 for r in results.get(sid, {}).values() if r["status"] == "found")
        for sid in kept
    }
    uncovered: list[dict[str, object]] = []
    for entry in entries:
        seen = [results.get(sid, {}).get(entry.key) for sid in kept]
        if any(r is not None and r["status"] == "found" for r in seen):
            continue
        unsure = any(r is None or r["status"] == "error" for r in seen)
        uncovered.append(
            {"title": entry.title, "sourceId": entry.source_id, "unsure": unsure}
        )
    uncovered.sort(key=lambda u: (str(u["sourceId"]), str(u["title"]).casefold()))
    covered = len(entries) - len(uncovered)
    return {
        "runId": run_id,
        "entries": len(entries),
        "covered": covered,
        "ratio": round(covered / len(entries), 4) if entries else None,
        "unsure": sum(1 for u in uncovered if u["unsure"]),
        "keptSources": by_source,
        "uncovered": uncovered,
    }


def library_cmd(  # noqa: PLR0913, PLR0917 -- one argument per input it joins
    app: App,
    run_id: str,
    report_path: Path,
    out: Path,
    writer: RtdbWriter | None,
    budget: float | None,
    ids: list[str] | None = None,
) -> int:
    """``library run``: resolve, search the kept sources, summarise, publish.

    ``ids`` names the sources to search instead of the report's kept ones
    (no report is read then).
    """
    entries = load_entries(app.s.state_dir)
    if not entries:
        app.out("library: no entries; run 'library import --backup F' first")
        return 0
    deadline, per_request = app.limits(budget)
    refs = resolve(app.client(budget=per_request), app.s.state_dir, entries, deadline)
    if refs is None:
        app.out(f"library: looking up names on AniList ({len(entries)} entries)")
        return MORE_WORK
    report = cast("dict[str, object]", read_json(report_path, {}))
    if not ids and report.get("runId") != run_id:
        app.out(f"library: {report_path} is not run {run_id}; run 'report' first")
        return 1
    kept = ids or kept_ids(report)
    cands = [c for c in catalog.load(app.candidates_path) if c.id in kept]
    if not search_kept(app, run_id, cands, refs, (deadline, per_request)):
        app.out(f"library: searching {len(entries)} entries on {len(cands)} sources")
        return MORE_WORK
    results = {
        c.id: cast(
            "dict[str, dict[str, object]]",
            load_results(app.s.state_dir, run_id, c.id)["results"],
        )
        for c in cands
    }
    summary = summarize(run_id, entries, [c.id for c in cands], results)
    write_json_atomic(out, summary)
    app.out(
        f"library: {summary['covered']} of {summary['entries']} entries on a kept"
        f" source ({summary['unsure']} not searched everywhere) -> {out}"
    )
    if writer is not None:
        writer.patch(META_PATH, {META_CHILD: summary})
        app.out("library: published")
    return 0

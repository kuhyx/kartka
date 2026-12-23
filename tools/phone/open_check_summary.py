#!/usr/bin/env python3
"""Reads the phone's open-check report (lib/open_check/) for check_all_manga.sh.

    open_check_summary.py REPORT                    what failed; exit 1 if any did
    open_check_summary.py --progress REPORT LINES   one line: how far the run is
    open_check_summary.py --request ID NEWEST [--failed REPORT]
                                                    a request; exit 1 if none failed
"""

from __future__ import annotations

import json
import re
import sys
from collections import defaultdict
from pathlib import Path


def results(report: str) -> tuple[int, dict[str, dict]]:
    """Gives the run's total and each manga's last line, by key."""
    total, last = 0, {}
    for raw in Path(report).read_text(encoding="utf-8").splitlines():
        line = json.loads(raw)
        total = line.get("total", total)
        if "key" in line:
            last[line["key"]] = line
    return total, last


def failed(last: dict[str, dict]) -> list[dict]:
    """Gives the lines of the manga that did not open."""
    return [line for line in last.values() if line.get("stage")]


def cause(line: dict) -> str:
    """Names a failure without its ids and addresses, so equal ones group."""
    text = re.sub(r"https?://\S+|/\S+|\b[0-9a-f-]{8,}\b", "…", line["error"])
    return f"{line['stage']}: {text[:140]}"


def summary(report: str) -> int:
    """Prints the counts, then every failed manga under its cause."""
    total, last = results(report)
    bad = failed(last)
    elsewhere = sum(1 for line in last.values() if line.get("standIn") and not line.get("stage"))
    print(f"{len(last) - len(bad)} of {total} manga open ({elsewhere} from another source), {len(bad)} do not")
    for line in last.values():
        if line.get("note") and not line.get("stage"):
            print(f"  {line['title']}: {line['note']}")
    groups = defaultdict(list)
    for line in bad:
        groups[cause(line)].append(line)
    for name, lines in sorted(groups.items(), key=lambda g: -len(g[1])):
        print(f"\n{len(lines)} x {name}")
        for line in lines:
            print(f"  {line['title']}  [{line['key']}]")
            for why in line.get("elsewhere", "").splitlines():
                print(f"      {why}")
    return 1 if bad or len(last) < total else 0


def main(args: list[str]) -> int:
    """Runs one of the forms in the module docstring."""
    if args[0] == "--progress":
        if args[2] == "0":
            print("waiting for the app", flush=True)
            return 0
        total, last = results(args[1])
        print(f"{len(last)} of {total} opened, {len(failed(last))} failed so far", flush=True)
        return 0
    if args[0] == "--request":
        request = {"id": args[1], "newest": args[2] == "true", "offScreen": True}
        if len(args) > 3:
            request["keys"] = [line["key"] for line in failed(results(args[4])[1])]
        print(json.dumps(request))
        return 1 if request.get("keys") == [] else 0
    return summary(args[0])


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))

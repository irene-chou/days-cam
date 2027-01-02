#!/usr/bin/env python3
"""Pack the UI test classes into CI shards and print their `-only-testing:` arguments.

Usage:
  ui-test-shard.py [--timings <path>] <shard index, 0-based> <shard count>
      Print one shard's `-only-testing:` arguments.
  ui-test-shard.py [--timings <path>] --plan <shard count>
      Print every shard at once as JSON:
      {"shards": [{"index", "estimate", "classes", "selection"}, ...], "missing": [...]}
      (`missing` = classes that had no timing and were counted as the median).
      Exits non-zero unless the shards cover every class exactly once.
  ui-test-shard.py --list-classes
      Print the UI test class names, one per line.

Classes are found by scanning DaysCamUITests/ for XCTestCase subclasses and
packed by their last measured duration, longest first onto the lightest shard.
A class missing from the timings (e.g. newly added) counts as the median, so it
still lands somewhere.

In CI the `plan` job of the Swift workflow calls `--plan` once per run and hands
each shard its list; `--timings` points at the `ui-test-timings` artifact of the
previous run, which every run refreshes (scripts/ui-test-merge-timings.py).
Without `--timings` the committed scripts/ui-test-timings.json is read: it is
only the fallback for when no artifact is available, and for local use.
"""

import argparse
import json
import re
import statistics
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DEFAULT_TIMINGS = ROOT / "scripts" / "ui-test-timings.json"
CLASS_PATTERN = re.compile(r"^\s*(?:final\s+)?class\s+(\w+)\s*:\s*XCTestCase\b", re.MULTILINE)


def ui_test_classes() -> list[str]:
    """Return the sorted names of the XCTestCase subclasses in DaysCamUITests/."""
    return sorted(
        {name for path in (ROOT / "DaysCamUITests").glob("*.swift")
         for name in CLASS_PATTERN.findall(path.read_text(encoding="utf-8"))}
    )


def load_timings(path: Path) -> dict[str, float]:
    """Read `{class: seconds}`; anything that is not a positive number is dropped."""
    raw = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(raw, dict):
        raise ValueError(f"{path}: expected a JSON object")
    return {
        name: float(value) for name, value in raw.items()
        if isinstance(name, str) and isinstance(value, (int, float))
        and not isinstance(value, bool) and value > 0
    }


def pack(classes: list[str], timings: dict[str, float], count: int) -> tuple[list[list[str]], list[float]]:
    """Greedy packing: longest class first onto the currently lightest shard."""
    fallback = statistics.median(timings.values()) if timings else 1
    loads = [0.0] * count
    shards: list[list[str]] = [[] for _ in range(count)]
    for name in sorted(classes, key=lambda c: (-timings.get(c, fallback), c)):
        lightest = loads.index(min(loads))
        shards[lightest].append(name)
        loads[lightest] += timings.get(name, fallback)
    return shards, loads


def selection(names: list[str]) -> str:
    return " ".join(f"-only-testing:DaysCamUITests/{name}" for name in names)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--timings", type=Path, default=DEFAULT_TIMINGS)
    parser.add_argument("--plan", type=int, metavar="COUNT")
    parser.add_argument("--list-classes", action="store_true")
    parser.add_argument("shard", nargs="*", type=int, metavar="INDEX COUNT")
    args = parser.parse_args()

    classes = ui_test_classes()
    if not classes:
        sys.exit("No UI test classes found")
    if args.list_classes:
        print("\n".join(classes))
        return

    index = 0
    if args.plan is not None:
        count = args.plan
    elif len(args.shard) == 2:
        index, count = args.shard
        if not 0 <= index < count:
            sys.exit(f"Shard index {index} is outside 0..{count - 1}")
    else:
        parser.error("give <shard index> <shard count>, --plan <shard count> or --list-classes")
    if count < 1:
        sys.exit("Shard count must be at least 1")

    timings = load_timings(args.timings)
    shards, loads = pack(classes, timings, count)

    if args.plan is None:
        print(f"Shard {index + 1}/{count}: ~{loads[index]:.0f}s, {len(shards[index])} classes", file=sys.stderr)
        print(selection(shards[index]))
        return

    assigned = [name for shard in shards for name in shard]
    if sorted(assigned) != classes:
        duplicated = sorted({name for name in assigned if assigned.count(name) > 1})
        dropped = sorted(set(classes) - set(assigned))
        sys.exit(f"Shards do not cover every class exactly once: duplicated {duplicated}, missing {dropped}")
    print(json.dumps({
        "shards": [
            {"index": i, "estimate": round(loads[i]), "classes": shards[i], "selection": selection(shards[i])}
            for i in range(count)
        ],
        "missing": [name for name in classes if name not in timings],
    }, ensure_ascii=False))


if __name__ == "__main__":
    main()

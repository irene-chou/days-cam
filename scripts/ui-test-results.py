#!/usr/bin/env python3
"""Read one CI shard's result bundle: per-class durations and tests that passed only on retry.

Usage:
  ui-test-results.py (--xcresult <bundle> | --json <file>) [--timings-out <path>] [--summary <path>]

Source: `xcrun xcresulttool get test-results tests --path <bundle>` (`--json` takes a saved
copy of that output). Fields used, per node of `testNodes` (recursive `children`):
`nodeType` ("Test Suite", "Test Case", "Repetition"), `name`, `result`,
`durationInSeconds` (falls back to the human-readable `duration`, e.g. "1m 4s").

A test run with `-retry-tests-on-failure` has one "Repetition" child per attempt; only the
last attempt counts, for both its result and its duration.

--timings-out  writes {"<Class>": <seconds>} (tests of a class summed, one decimal).
The「重試後通過」list (class and test name, or「無」) is printed as Markdown;
--summary      also appends it to that file.
"""

import argparse
import json
import re
import subprocess
import sys
from pathlib import Path

DURATION_PART = re.compile(r"(\d+(?:[.,]\d+)?)\s*([dhms])")
UNIT_SECONDS = {"d": 86400, "h": 3600, "m": 60, "s": 1}


def seconds(node: dict) -> float:
    """Duration of a node in seconds (0 when the node has none)."""
    value = node.get("durationInSeconds")
    if isinstance(value, (int, float)) and not isinstance(value, bool):
        return float(value)
    return sum(
        float(amount.replace(",", ".")) * UNIT_SECONDS[unit]
        for amount, unit in DURATION_PART.findall(str(node.get("duration", "")))
    )


def repetitions(node: dict) -> list[dict]:
    """The "Repetition" nodes below a test case, in run order (they may sit under a "Device" node)."""
    found: list[dict] = []
    for child in node.get("children", []):
        if child.get("nodeType") == "Repetition":
            found.append(child)
        elif child.get("nodeType") in ("Device", "Test Plan Configuration", "Arguments"):
            found.extend(repetitions(child))
    return found


def collect(nodes: list[dict], suite: str, timings: dict[str, float], retried: list[tuple[str, str]]) -> None:
    for node in nodes:
        kind = node.get("nodeType")
        if kind == "Test Case":
            runs = repetitions(node)
            last = runs[-1] if runs else node
            timings[suite] = timings.get(suite, 0.0) + seconds(last)
            earlier_failure = any(run.get("result") == "Failed" for run in runs[:-1])
            if earlier_failure and last.get("result") == "Passed":
                retried.append((suite, str(node.get("name", "?"))))
        else:
            inner = str(node.get("name", suite)) if kind == "Test Suite" else suite
            collect(node.get("children", []), inner, timings, retried)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    source = parser.add_mutually_exclusive_group(required=True)
    source.add_argument("--xcresult", type=Path)
    source.add_argument("--json", type=Path)
    parser.add_argument("--timings-out", type=Path)
    parser.add_argument("--summary", type=Path)
    args = parser.parse_args()

    if args.json:
        text = args.json.read_text(encoding="utf-8")
    else:
        text = subprocess.run(
            ["xcrun", "xcresulttool", "get", "test-results", "tests", "--path", str(args.xcresult)],
            check=True, capture_output=True, text=True,
        ).stdout
    report = json.loads(text)

    timings: dict[str, float] = {}
    retried: list[tuple[str, str]] = []
    collect(report.get("testNodes", []), "", timings, retried)
    timings.pop("", None)
    if not timings:
        sys.exit("No test cases found in the result bundle")

    rounded = {name: round(value, 1) for name, value in sorted(timings.items())}
    if args.timings_out:
        args.timings_out.write_text(json.dumps(rounded, indent=2) + "\n", encoding="utf-8")
    print(f"{len(rounded)} classes, {sum(rounded.values()):.0f}s; {len(retried)} test(s) passed on retry", file=sys.stderr)

    lines = ["### 重試後通過", ""]
    lines += [f"- `{suite}` `{test}`" for suite, test in sorted(retried)] or ["無"]
    # Also printed, so the list is in the job log (job summaries cannot be read through the API).
    print("\n".join(lines))
    if args.summary:
        with args.summary.open("a", encoding="utf-8") as handle:
            handle.write("\n".join(lines) + "\n\n")


if __name__ == "__main__":
    main()

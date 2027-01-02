#!/usr/bin/env python3
"""Merge this run's per-shard UI test timings into the timings the run was planned with.

Usage:
  ui-test-merge-timings.py --base <timings.json> --plan <plan.json> --measured-dir <dir>
                           --out <merged.json> [--summary <path>]

--base          the timings the `plan` job used (artifact of the previous run, or the committed fallback)
--plan          output of `ui-test-shard.py --plan`
--measured-dir  directory holding `ui-timings-<suite>.json` files, one per shard that produced results
--out           merged `{class: seconds}`; not written when no shard produced results
--summary       appends a Markdown table (estimate vs measured per shard) and the untimed classes

Merge rule: a class measured in this run takes the new value; a class that did not run
(its shard was cancelled or died) keeps its old value; a class that no longer exists in
DaysCamUITests/ is dropped. Prints `shards_with_data=<n>` on stdout.
"""

import argparse
import importlib.util
import json
from pathlib import Path

HERE = Path(__file__).resolve().parent


def load_shard_module():
    """Import ui-test-shard.py (its file name is not a valid module name)."""
    spec = importlib.util.spec_from_file_location("ui_test_shard", HERE / "ui-test-shard.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--base", type=Path, required=True)
    parser.add_argument("--plan", type=Path, required=True)
    parser.add_argument("--measured-dir", type=Path, required=True)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--summary", type=Path)
    args = parser.parse_args()

    shard_module = load_shard_module()
    classes = shard_module.ui_test_classes()
    base = shard_module.load_timings(args.base)
    plan = json.loads(args.plan.read_text(encoding="utf-8"))

    measured: dict[str, float] = {}
    rows = []
    shards_with_data = 0
    for shard in plan["shards"]:
        suite = f"ui-{shard['index'] + 1}"
        path = args.measured_dir / f"ui-timings-{suite}.json"
        shard_timings: dict[str, float] = {}
        if path.is_file():
            try:
                shard_timings = shard_module.load_timings(path)
            except (ValueError, OSError) as error:
                print(f"Ignoring {path}: {error}")
        # Only classes the plan gave this shard count, so a stray file cannot overwrite another shard.
        shard_timings = {name: value for name, value in shard_timings.items() if name in shard["classes"]}
        if shard_timings:
            shards_with_data += 1
            measured.update(shard_timings)
            total = sum(shard_timings.values())
            estimate = shard["estimate"]
            difference = f"{(total - estimate) / estimate * 100:+.0f}%" if estimate else "—"
            not_run = len(shard["classes"]) - len(shard_timings)
            note = f"（{not_run} 個 class 沒有結果）" if not_run else ""
            rows.append(f"| {suite} | {estimate} | {total:.0f}{note} | {difference} |")
        else:
            rows.append(f"| {suite} | {shard['estimate']} | 沒有資料 | — |")

    merged = {name: base[name] for name in classes if name in base}
    merged.update({name: value for name, value in measured.items() if name in classes})
    merged = {name: round(merged[name], 1) for name in sorted(merged)}
    kept = sorted(name for name in merged if name not in measured)
    dropped = sorted(name for name in base if name not in classes)
    untimed = sorted(name for name in classes if name not in merged)

    if shards_with_data:
        args.out.write_text(json.dumps(merged, indent=2) + "\n", encoding="utf-8")

    if args.summary:
        lines = [
            "### UI 分片：預估與實測",
            "",
            "| 分片 | 預估秒數 | 實測秒數（各 class 相加） | 差距 |",
            "|---|---|---|---|",
            *rows,
            "",
            f"排分片時計時裡沒有的 class（以中位數估）：{'、'.join(plan.get('missing', [])) or '無'}",
            "",
            f"本次沒跑到、保留舊值的 class：{'、'.join(kept) or '無'}",
            "",
            f"已不存在、從計時拿掉的 class：{'、'.join(dropped) or '無'}",
            "",
            f"合併後仍沒有計時的 class：{'、'.join(untimed) or '無'}",
            "",
            f"合併後共 {len(merged)} 個 class（`DaysCamUITests/` 有 {len(classes)} 個）。"
            if shards_with_data else "沒有任何分片產出計時，不更新 `ui-test-timings`。",
        ]
        with args.summary.open("a", encoding="utf-8") as handle:
            handle.write("\n".join(lines) + "\n\n")

    print(f"shards_with_data={shards_with_data}")


if __name__ == "__main__":
    main()

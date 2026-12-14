#!/usr/bin/env python3
"""Move a Noctalia bar widget one slot left or right across start/center/end lanes."""

import ast
import json
import subprocess
import sys

LANES = ("start", "center", "end")


def get_lane(bar: str, lane: str) -> list[str]:
    out = subprocess.check_output(
        ["noctalia", "msg", "config-get", f"bar.{bar}.{lane}"], text=True
    ).strip()
    if not out or out == "[]":
        return []
    val = ast.literal_eval(out)
    return [str(x) for x in val] if isinstance(val, list) else []


def set_lane(bar: str, lane: str, items: list[str]) -> None:
    # JSON array of strings is valid TOML inline array syntax.
    subprocess.run(
        ["noctalia", "msg", "config-set", f"bar.{bar}.{lane}", json.dumps(items)],
        check=True,
        stdout=subprocess.DEVNULL,
    )


def main() -> int:
    if len(sys.argv) != 4 or sys.argv[3] not in ("left", "right"):
        print("Usage: move-bar-widget.py <bar> <widget-id> <left|right>", file=sys.stderr)
        return 2

    bar, widget_id, direction = sys.argv[1], sys.argv[2], sys.argv[3]
    lanes = {lane: get_lane(bar, lane) for lane in LANES}

    loc = None
    for lane_idx, lane in enumerate(LANES):
        if widget_id in lanes[lane]:
            loc = (lane_idx, lanes[lane].index(widget_id))
            break
    if loc is None:
        return 1

    lane_idx, pos = loc
    lane = LANES[lane_idx]
    changed = set()

    if direction == "left":
        if pos > 0:
            items = lanes[lane]
            items[pos - 1], items[pos] = items[pos], items[pos - 1]
            changed.add(lane)
        elif lane_idx > 0:
            prev_lane = LANES[lane_idx - 1]
            lanes[lane].pop(pos)
            lanes[prev_lane].append(widget_id)
            changed.update((lane, prev_lane))
    else:
        items = lanes[lane]
        if pos + 1 < len(items):
            items[pos], items[pos + 1] = items[pos + 1], items[pos]
            changed.add(lane)
        elif lane_idx + 1 < len(LANES):
            next_lane = LANES[lane_idx + 1]
            items.pop(pos)
            lanes[next_lane].insert(0, widget_id)
            changed.update((lane, next_lane))

    for l in changed:
        set_lane(bar, l, lanes[l])
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

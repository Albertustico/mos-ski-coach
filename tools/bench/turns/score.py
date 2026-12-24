"""Compares what TurnBenchTests wrote with the known turns. Usage: python3 score.py <rides> <results> [<results of another version>]

found     a turn in the same direction that covers at least half of the longer of the two (or, if only the middle of the turn was
          timed, contains it)
rated     found and trusted by the app, so that it can count for the score
double    a further turn inside one that was found already
extra     a turn where nobody turned
right     share of the turns of the app that were found ones, so without double, wrong and extra. The number of turns alone
          proves nothing: a missed and an invented one cancel each other
"""
import json, pathlib, sys
from collections import defaultdict
import numpy as np


def overlap(a, b): return max(0.0, min(a["end"], b["end"]) - max(a["start"], b["start"]))


def judge(label, result, part=None):
    """One ride. Every count is a plain number, so that rides can be added."""
    real = [t for t in label["turns"] if part is None or t.get("part") == part]
    seen = result["turns"]
    r = defaultdict(float)
    r["rides"], r["turns"] = 1, len(real)
    first = [min(v) for v in result["calibrated"].values()] if len(result["calibrated"]) == 2 else []
    r["calibrated"] = len(first) == 2
    if first: r["calibrated_at"] = max(first)
    r["slips"], r["doubt"] = result["slips"], result["doubt"]
    starts, ends, edges, late, used, styles = [], [], [], [], {}, []
    if real and "apex" in real[0]:
        lo = real[0]["apex"] - 1.5; hi = real[-1]["apex"] + 1.5
        hit = lambda t: [i for i, s in enumerate(seen) if s["right"] == t["right"] and s["start"] <= t["apex"] <= s["end"]]
    else:
        lo, hi = -1e9, 1e9
        hit = lambda t: sorted((i for i, s in enumerate(seen) if s["right"] == t["right"]
                                and overlap(s, t) >= .5 * max(s["end"] - s["start"], t["end"] - t["start"])), key=lambda i: -overlap(seen[i], t))
    for k, t in enumerate(real):
        m = [i for i in hit(t) if i not in used]
        after = bool(first) and t.get("start", t.get("apex", 0)) >= max(first)
        r["open"] += after
        if not m: continue
        s = seen[m[0]]; used[m[0]] = k
        r["found"] += 1; r["rated"] += s["reliable"]
        r["found_open"] += after; r["rated_open"] += after and s["reliable"]
        late.append(s["seen"] - s["end"])
        if "start" in t:
            starts.append(s["start"] - t["start"]); ends.append(s["end"] - t["end"])
        if "edge" in t: edges.append(s["edge"] - t["edge"])
        if s["reliable"]: styles.append((t.get("style"), s.get("style")))
    where = defaultdict(int)
    for i, s in enumerate(seen):
        if i in used or not lo <= (s["start"] + s["end"]) / 2 <= hi: continue
        length = s["end"] - s["start"]
        inside = [t for k, t in enumerate(real) if "start" in t and overlap(s, t) >= .5 * length]
        kept = any(abs(s["start"] - x) < 1e-6 for x in result["kept"])
        if inside:
            r["double" if any(used.get(j) is not None and real[used[j]] is inside[0] for j in used) else "wrong"] += 1
            continue
        o = [x["what"] for x in label["other"] if overlap(s, x) >= .5 * length]
        if o and o[0] == "glide": continue          # the bend into the first turn
        what = o[0] if o else "ride"
        r["extra"] += 1; r["extra_rated"] += s["reliable"]; r["extra_in_run"] += kept
        r[f"extra_{what}"] += 1; r[f"extra_run_{what}"] += kept; r[f"extra_rated_{what}"] += s["reliable"]
    r["lists"] = dict(start=starts, end=ends, edge=edges, late=late, style=styles)
    r["scored"] = sum(x["score"] >= 0 for x in result["runs"]); r["runs"] = len(result["runs"])
    return r


def add(rows):
    out, lists = defaultdict(float), defaultdict(list)
    for r in rows:
        for k, v in r.items():
            if k == "lists":
                for n, l in v.items(): lists[n] += l
            elif k != "calibrated_at": out[k] += v
    out["lists"] = lists
    return out


def line(name, r):
    n, f, l = r["turns"], r["found"], r["lists"]
    pc = lambda a, b: f"{100 * a / b:5.1f}" if b else "    -"
    mid = lambda v, q=50: f"{np.percentile(v, q):+.2f}" if len(v) else "  -  "
    size = lambda v, q=50: f"{np.percentile(np.abs(v), q):.2f}" if len(v) else "  - "
    return (f"{name:18s} {int(n):5d} cal {int(r['calibrated']):3d}/{int(r['rides']):<3d} found {pc(f, n)} rated {pc(r['rated'], n)} | after cal found {pc(r['found_open'], r['open'])}"
            f" rated {pc(r['rated_open'], r['open'])} | right {pc(f, f + r['double'] + r['wrong'] + r['extra'])} dbl {int(r['double']):3d} wrong {int(r['wrong']):3d} extra {int(r['extra']):3d} (run {int(r['extra_in_run'])}, rated {int(r['extra_rated'])})"
            f" | start {mid(l['start'])} {size(l['start'])}/{size(l['start'], 90)} end {mid(l['end'])} {size(l['end'])}/{size(l['end'], 90)}"
            f" late {mid(l['late'])}/{mid(l['late'], 90)} edge {mid(l['edge'])} {size(l['edge'], 90)} | slip {int(r['slips'])} doubt {r['doubt']:.0f}s runs {int(r['scored'])}/{int(r['runs'])}")


def main(rides, *versions, part=None):
    rides = pathlib.Path(rides)
    for v in versions:
        groups = defaultdict(list)
        for f in sorted(rides.glob("*.json")):
            if f.name.endswith(".out.json"): continue
            out = pathlib.Path(v) / (f.stem + ".out.json")
            label = json.loads(f.read_text())
            groups[label["group"]].append(judge(label, json.loads(out.read_text()), 0 if label["group"] == "boots" and part is None else part if label["group"] == "boots" else None))
        print(v)
        for g, rows in groups.items(): print(line(g, add(rows)))
        print(line("all", add([r for rows in groups.values() for r in rows])))
        styles = defaultdict(lambda: defaultdict(int))
        for rows in groups.values():
            for r in rows:
                for a, b in r["lists"]["style"]: styles[a][b] += 1
        for a, m in styles.items():
            if a: print("   style", a, dict(m))
        total = add([r for rows in groups.values() for r in rows])
        print("   extra", {k[6:]: int(x) for k, x in total.items() if k.startswith("extra_") and x})


if __name__ == "__main__": main(*[a for a in sys.argv[1:] if not a.startswith("--")], part=1 if "--held-back" in sys.argv else None)

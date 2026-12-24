"""Compares the turns in an export of the app with turns that a person marked in a film. How to use it: README.md, "Mit einem Film prüfen".

python3 film_check.py <export.json> <marks.csv> --film S --app S --tolerance S

marks.csv   film_s,side     film_s: second in the film at which the skis are flat between two turns
                            side:   L or R, the way the turn goes that begins there, or ? if the film does not show it
--film/--app  one moment that is known on both clocks, in seconds of the film and seconds since the start of the run in the app
--tolerance   how far a mark and a turn may be apart. Decided before the first look at the result.

The two clocks are never moved to make the result better: a shift that fits best would hide exactly what is to be checked.
"""
import argparse, csv, json, math, sys
from pathlib import Path
from statistics import median


def number(x): return type(x) in (int, float) and math.isfinite(x)


def read_export(path):
    """(start, side, rated) of every turn, in seconds since the start of the run."""
    data = json.loads(Path(path).read_text())
    if data.get("scope"): raise ValueError("This file holds only a part of a run or several runs. Export the whole run.")
    if data["summary"].get("phone") is not None: raise ValueError("This run was recorded with the iPhone alone, not with the boot sensors.")
    begin = data["summary"]["start"]
    if not number(begin): raise ValueError("The run has no start.")
    turns = []
    for t in data["turns"]:
        if not number(t.get("start")) or type(t.get("isRight")) is not bool: raise ValueError("A turn has no time or no side.")
        turns.append((t["start"] - begin, "R" if t["isRight"] else "L", t.get("reliable") is True))
    return sorted(turns)


def read_marks(path):
    marks = []
    with open(path, newline="", encoding="utf-8-sig") as f:
        for n, row in enumerate(csv.DictReader(f), 2):
            side = (row.get("side") or "").strip().upper()
            try: t = float(row["film_s"])
            except (KeyError, TypeError, ValueError): raise ValueError(f"Line {n}: film_s is not a number.") from None
            if not math.isfinite(t) or side not in ("L", "R", "?"): raise ValueError(f"Line {n}: side has to be L, R or ?.")
            marks.append((t, side))
    if not marks: raise ValueError("There are no marks.")
    return sorted(marks)


def pair(a, b, limit):
    """As many pairs as possible, each time used once, and among these the ones with the smallest sum of distances.
    Both lists are sorted, so a best solution without crossing pairs exists."""
    best = [[(0, 0.0)] * (len(b) + 1) for _ in range(len(a) + 1)]
    for i in range(1, len(a) + 1):
        for j in range(1, len(b) + 1):
            best[i][j] = max(best[i-1][j], best[i][j-1])
            d = abs(a[i-1] - b[j-1])
            if d <= limit:
                n, cost = best[i-1][j-1]
                best[i][j] = max(best[i][j], (n + 1, cost - d))
    out, i, j = [], len(a), len(b)
    while i and j:
        if best[i][j] == best[i-1][j]: i -= 1
        elif best[i][j] == best[i][j-1]: j -= 1
        else: i -= 1; j -= 1; out.append((i, j))
    return out[::-1]


def share(a, b): return a / b if b else None


def compare(turns, marks, film, app, tolerance):
    if not number(tolerance) or tolerance <= 0: raise ValueError("The tolerance has to be above 0.")
    marks = [(t - film + app, side) for t, side in marks]
    # only what the film shows can be judged
    first, last = marks[0][0] - tolerance, marks[-1][0] + tolerance
    seen = [t for t in turns if first <= t[0] <= last]
    known = [m for m in marks if m[1] != "?"]
    pairs = []
    for side in "LR":
        a, b = [m for m in known if m[1] == side], [t for t in seen if t[1] == side]
        pairs += [(a[i], b[j]) for i, j in pair([m[0] for m in a], [t[0] for t in b], tolerance)]
    missed, extra = list(known), list(seen)
    for m, t in pairs: missed.remove(m); extra.remove(t)
    # A turn at a mark without a side is neither right nor wrong. The clear ones came first, so that none of them is lost to it.
    unknown = [m for m in marks if m[1] == "?"]
    open_turns = {j for _, j in pair([m[0] for m in unknown], [t[0] for t in extra], tolerance)}
    extra = [t for j, t in enumerate(extra) if j not in open_turns]
    swapped = pair([m[0] for m in missed], [t[0] for t in extra], tolerance)      # same time, other side
    late = [t[0] - m[0] for m, t in pairs]
    rated = [t for _, t in pairs if t[2]]
    begin = min((t[0] for t in turns if t[2]), default=None)
    after = [] if begin is None else [m for m in known if m[0] >= begin - tolerance]
    return dict(marks=len(known), unknown_marks=len(unknown), turns=len(seen), hits=len(pairs), missed=len(missed), false=len(extra),
                wrong_side=len(swapped), undecided=len(open_turns), rated=len(rated),
                recall=share(len(pairs), len(known)), precision=share(len(pairs), len(pairs) + len(extra)),
                first_rated=begin, marks_after=len(after), rated_after=sum(1 for m, t in pairs if t[2] and m in after),
                late=median(late) if late else None, off=max(map(abs, late), default=None))


def report(r, tolerance):
    part = lambda x: "-" if x is None else f"{100 * x:.0f} %"
    sec = lambda x: "-" if x is None else f"{x:+.2f} s"
    return "\n".join([
        f"marks with a side   {r['marks']}  (without: {r['unknown_marks']}, not judged)",
        f"turns of the app    {r['turns']}  (at marks without a side: {r['undecided']}, not judged)",
        f"hits                {r['hits']}  within {tolerance} s and on the same side",
        f"missed              {r['missed']}  recall {part(r['recall'])}",
        f"false               {r['false']}  precision {part(r['precision'])}",
        f"  of both           {r['wrong_side']}  at the right time on the wrong side",
        f"time, app - film    median {sec(r['late'])}, largest {'-' if r['off'] is None else format(r['off'], '.2f') + ' s'}",
        f"rated by the app    {r['rated']}  of the hits. From the first rated turn on: {r['rated_after']} of {r['marks_after']} marks",
        "One run of one rider. This says nothing about edge angles or about the score."])


def main(args):
    p = argparse.ArgumentParser()
    p.add_argument("export"); p.add_argument("marks")
    for name in ("--film", "--app", "--tolerance"): p.add_argument(name, type=float, required=True)
    a = p.parse_args(args)
    try: print(report(compare(read_export(a.export), read_marks(a.marks), a.film, a.app, a.tolerance), a.tolerance))
    except (OSError, ValueError, KeyError, TypeError) as e: sys.exit(f"Not compared: {e}")


if __name__ == "__main__": main(sys.argv[1:])

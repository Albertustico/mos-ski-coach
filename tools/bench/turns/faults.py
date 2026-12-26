"""SYNTHETIC rides with something wrong, each with a twin without it: what does the app trust that it should not?

Usage: python3 faults.py <folder> [--seed N]          writes the rides
       python3 faults.py --compare <folder> <results> [<results of another version>]

A lost turn is no error, a turn that is rated and wrong is one. So this does not count how much is left, but what of it differs from
the twin. The faults are made up from what can happen, not measured. See simulate.py for what the rides are worth.
"""
import argparse, json, pathlib, sys
from collections import defaultdict
import numpy as np
from common import G, HZ
from simulate import RAD, STYLES, Ride, rx, ry, rz

EXTRA = dict(
    plough_narrow=dict(T=3.0, E=14, A=35, v=6, flex=4, W=6, slip=0, vib=.5, bump=0, slope=11),
    plough_edgy=dict(T=2.6, E=20, A=40, v=7, flex=5, W=7, slip=4, vib=.6, bump=0, slope=14),
    # the wedge opens for the first half of the turn and closes again
    stem=dict(T=3.2, E=20, A=45, v=7, flex=5, W=9, slip=10, vib=.6, bump=0, slope=13, fan=lambda u: np.clip(1.5 - 2.5 * u, 0, 1) + np.clip(5 * u - 4, 0, 1)),
    race=dict(T=1.6, E=60, A=35, v=17, flex=8, W=0, slip=0, vib=1.0, bump=0, slope=20),
    tiny=dict(T=.7, E=22, A=16, v=7, flex=6, W=0, slip=6, vib=.7, bump=0, slope=16),
    old_school=dict(T=2.4, E=20, A=50, v=8, flex=12, W=0, slip=18, vib=.7, bump=0, slope=15),
    chopped=dict(T=2.0, E=26, A=40, v=8, flex=12, W=0, slip=14, vib=1.4, bump=.06, slope=16),
)
STYLES.update(EXTRA)


# ---- what is wrong with the data. s: side, t: s since the start of the ride, f, w: readings, ok: received
def lose(sides, share, seed):
    def harm(s, t, f, w, ok):
        if s not in sides: return
        rng = np.random.default_rng(seed + s)
        for a in np.arange(int(14 * HZ), len(t) - 16, 400 / 104 * 4):
            if rng.random() < share: ok[int(a):int(a) + 4] = 0
    return harm


def holes(sides, low, high, every, seed, together=False):
    def harm(s, t, f, w, ok):
        if s not in sides: return
        rng = np.random.default_rng(seed + (0 if together else s))
        at = 16.0
        while at < t[-1]:
            d = rng.uniform(low, high)
            ok[(t >= at) & (t < at + d)] = 0
            at += d + rng.uniform(.6, 1.4) * every
    return harm


def skips(sides, seconds, every, seed):
    """The sensor itself takes no readings for a moment, from the first turn on. A lost packet hides values, but the sensor has followed the
    turning of the boot. Here nobody has, and its attitude is wrong afterwards until gravity has corrected it."""
    def harm(s, t, f, w, ok):
        if s not in sides: return
        rng = np.random.default_rng(seed + s)
        at = 18.0
        while at < t[-1]:
            ok[(t >= at) & (t < at + seconds)] = 4
            at += seconds + rng.uniform(.6, 1.4) * every
    return harm


def restart(at):
    def harm(s, t, f, w, ok):
        if s == 1:
            ok[(t >= at) & (t < at + 3)] = 0
            return [at + 1.5], []
    return harm


def stall(sides, spans): return lambda s, t, f, w, ok: ([], spans) if s in sides else None


def turned(at, R, sides=(0,)):
    def harm(s, t, f, w, ok):
        if s in sides:
            m = t >= at
            f[m], w[m] = f[m] @ R, w[m] @ R
    return harm


def drift(size, sides=(0, 1)):
    """The offset of the gyroscope wanders while the sensor cools down, deg/s over the ride."""
    def harm(s, t, f, w, ok):
        if s in sides: w += np.outer(np.clip((t - 10) / (t[-1] - 10), 0, 1), np.array([1, -.7, .6]) * size * RAD * (1 if s else -1))
    return harm


def dead(axis, at=30):
    def harm(s, t, f, w, ok):
        if s == 1: w[t >= at, axis] = 0
    return harm


def weak(size):
    """The accelerometer reads too much on one axis."""
    def harm(s, t, f, w, ok):
        if s == 1: f[:, 1] += size * G
    return harm


# ---- rides
def sway(r, seconds, size=1.0): return {k: size * (r.wander(seconds, .13, .6) + r.wander(seconds, .5, 3)) for k in ("rollL", "rollR", "flexL", "flexR")}


def opening(r, seconds=9, size=1.0, slope=0, **pose):
    """The first standing, in which the app learns how the sensors sit."""
    s = sway(r, 9, size)
    n = int(seconds * HZ)
    r.add(seconds, "stand", blend=min(1, seconds / 2), slope=slope, **{k: v[:n] + pose.get(k, 0) for k, v in s.items()})


def standard(r, first=None, between=None):
    """Two runs with a break: where a fault of the first one ends, and whether the second one is right again."""
    (first or opening)(r)
    r.glide(3, "carve_medium"); r.ski("carve_medium", 14)
    if between: between(r)
    else: r.stand(12)
    r.glide(3, "carve_medium"); r.ski("carve_medium", 12); r.ski("short", 12, right=r.last["heading"] > 0); r.stand(6)


def turning(rate, seconds):
    def go(r):
        r.stand(3); s = sway(r, seconds)
        r.add(seconds, "stand", heading=r.last["heading"] + rate * r.time(seconds), **s); r.stand(6)
    return go


CASES = {}
def case(name, ride=standard, **how): CASES[name] = (ride, how)


for sides, word in (((1,), "one"), ((0, 1), "both")):
    for share in (.05, .15, .3): case(f"loss_{word}_{int(share * 100):02d}", harm=lambda k, x=sides, y=share: lose(x, y, k))
    case(f"holes_short_{word}", harm=lambda k, x=sides: holes(x, .08, .4, 4, k))
    case(f"holes_long_{word}", harm=lambda k, x=sides: holes(x, 1, 3, 9, k, together=True))
case("outage_12s", harm=lambda k: holes((1,), 12, 12.1, 200, k))
for ms in (10, 30, 60, 100, 200, 400): case(f"skip_{ms:03d}", harm=lambda k, x=ms: skips((1,), x / 1000, 14, k))
case("restart_riding", harm=lambda k: restart(24))
case("restart_break", harm=lambda k: restart(47))
case("stall_one", harm=lambda k: stall((1,), [(22, 22.6), (28, 29.5), (62, 63), (70, 70.3)]))
case("stall_both", harm=lambda k: stall((0, 1), [(22, 22.6), (28, 29.5), (62, 63), (70, 70.3)]))
case("slow_link", harm=None, delays=((.002, .032), (.045, .09)))
case("no_gps", harm=None, gps=False)
case("no_gps_holes", harm=lambda k: holes((1,), .5, 2, 6, k), gps=False)
case("offset_drift_1", harm=lambda k: drift(1)); case("offset_drift_3", harm=lambda k: drift(3)); case("offset_drift_one", harm=lambda k: drift(3, (1,)))
case("gyro_dead_x", harm=lambda k: dead(0)); case("gyro_dead_z", harm=lambda k: dead(2))
case("acc_offset", harm=lambda k: weak(.15))

case("cal_fidget", lambda r: standard(r, lambda r: opening(r, size=6)))
case("cal_short", lambda r: standard(r, lambda r: opening(r, 2)))
case("cal_none", lambda r: standard(r, lambda r: r.walk(12)))
case("cal_lean_both", lambda r: standard(r, lambda r: opening(r, rollL=8, rollR=8)))
case("cal_lean_one", lambda r: standard(r, lambda r: opening(r, rollL=10)))
case("cal_wedge", lambda r: standard(r, lambda r: opening(r, rollL=6, rollR=-6)))
case("cal_crouch", lambda r: standard(r, lambda r: opening(r, flexL=14, flexR=14)))
case("cal_downhill", lambda r: standard(r, lambda r: opening(r, slope=14)))
case("cal_turning", lambda r: standard(r, lambda r: (opening(r, 4), r.add(8, "stand", heading=8 * r.time(8), **sway(r, 8)), r.stand(1))))
case("spin_slow", lambda r: standard(r, between=turning(8, 7)))
case("spin_slower", lambda r: standard(r, between=turning(4, 12)))
case("bump_shaft_ride", harm=lambda k: turned(30, rz(np.array([25 * RAD]))[0]))
case("bump_shaft_break", harm=lambda k: turned(49, rz(np.array([25 * RAD]))[0]))
case("bump_side_ride", harm=lambda k: turned(30, rx(np.array([12 * RAD]))[0]))
case("bump_side_break", harm=lambda k: turned(49, rx(np.array([12 * RAD]))[0]))
case("bump_both_break", harm=lambda k: turned(49, rx(np.array([12 * RAD]))[0], (0, 1)))
case("bump_front_ride", harm=lambda k: turned(30, ry(np.array([12 * RAD]))[0]))


def ways(style, n=22): return lambda r: (opening(r), r.glide(3, style), r.ski(style, n), r.stand(6))


def warm(what):
    """Known mounting first, then something that is no linked turn, then turns again."""
    def go(r):
        opening(r); r.glide(3, "carve_medium"); r.ski("carve_medium", 12)
        what(r)
        r.glide(3, "carve_medium"); r.ski("carve_medium", 10); r.stand(6)
    return go


def one_sided(r):
    opening(r); r.glide(3, "carve_medium")
    for i in range(24): r.ski("carve_medium", 1, right=i % 2 == 0, E=26 if i % 2 else 44)
    r.stand(6)


def sideslip(r):
    t = r.time(14)
    r.add(14, "sideslip", blend=1.2, slip=-80, v=2.5, slope=18, vib=.6, roll=14 + 9 * np.sin(2 * np.pi * t / 2.3))


def hockey(r):
    for s in (1, -1, 1):
        r.add(4, "schuss", blend=1, v=9, slope=12, vib=.6, roll=r.wander(4, 1.5, 2))
        r.add(.7, "stop", blend=.7, slip=s * 80, v=6, slope=12, vib=1, roll=s * 32)
        r.add(1, "stop", blend=.9, slip=s * 80, v=0, slope=12, vib=.8, roll=s * 25)
        r.add(3, "stop", blend=2, slip=0, v=0, slope=0)


def schuss(r): r.add(25, "schuss", blend=2, v=19, slope=14, vib=1, heading=r.wander(25, 3, 4), roll=r.wander(25, 5, 2.2))


def pumping(r):
    s = 1 if r.last["heading"] < 0 else -1
    r.add(16, "traverse", blend=1, heading=r.last["heading"], v=8, slope=r.last["slope"], vib=.5, roll=s * (11 - 9 * np.cos(2 * np.pi * r.time(16) / 2.2)))


def spin(r):
    r.add(4, "schuss", blend=2, v=4, slope=6, vib=.3)
    r.add(3, "spin", slip=-360 * (1 - np.cos(np.pi * r.time(3) / 3)) / 2, v=4, slope=6, vib=.4, roll=r.wander(3, 4, 1.5))
    r.last["slip"] = 0


def fall(r):
    r.add(1.2, "fall", blend=.5, roll=95, flexL=40, flexR=-30, slip=120, v=6, slope=15, vib=2)
    r.add(3, "fall", blend=1, roll=70 + r.wander(3, 25, .8), slip=170 + r.wander(3, 40, 1), v=2, slope=15, vib=1)
    r.add(9, "fall", blend=1, rollL=r.wander(9, 25, 2), rollR=r.wander(9, 25, 2), flexL=r.wander(9, 20, 2), flexR=r.wander(9, 20, 2), v=0, vib=.1)
    r.stand(6)


def climb(r):
    a = 2 * np.pi * .5 * r.time(25)
    r.add(25, "climb", blend=1, v=.5, climb=.25, vib=.12, slip=80, rollL=-12 + 9 * np.sin(a), rollR=-12 - 9 * np.sin(a), flexL=6 * np.cos(a), flexR=-6 * np.cos(a))


def backwards(r):
    """Switch: the boots point uphill, the way turns as always and the skier leans to the inside, which is the other side of the boots."""
    keep = r.c["roll"], len(r.c["roll"])
    r.add(2, "spin", blend=2, v=8, slope=10, vib=.4, slip=180)
    a, b = len(r.c["roll"]), len(r.turns)
    r.ski("carve_medium", 10, E=24)
    for i in range(a, len(r.c["roll"])): r.c["roll"][i] = -r.c["roll"][i]; r.c["slip"][i] = r.c["slip"][i] + 180
    for t in r.turns[b:]: r.other.append(dict(start=t["start"], end=t["end"], what="switch"))
    del r.turns[b:]
    r.last["slip"] = 180
    r.add(2, "spin", blend=2, v=8, slope=10, vib=.4, slip=0, heading=r.last["heading"])


def stop_and_go(r):
    opening(r)
    for i in range(7): r.glide(2, "carve_medium"); r.ski("carve_medium", 3); r.stand(4)


for style in EXTRA: case("way_" + style, ways(style))
case("way_one_sided", one_sided); case("way_stop_and_go", stop_and_go)
for what in (sideslip, hockey, schuss, pumping, spin, fall, climb, backwards): case("no_" + what.__name__, warm(what))


def write(folder, seed, takes=3, only=""):
    for name, (ride, how) in CASES.items():
        if not name.startswith(only): continue
        for take in range(takes):
            how = dict(how); make = how.pop("harm", None) if take == 0 else make
            def play(ride, suffix, **how):
                r = Ride(seed + take * 97); ride(r)
                r.fuse(f"{name}-{take + 1}{suffix}", folder, name + suffix, **how)
            play(ride, "", harm=make(seed + take) if make else None, **{k: v for k, v in how.items()})
    for take in range(takes):
        r = Ride(seed + take * 97); standard(r); r.fuse(f"twin-{take + 1}", folder, "twin")


def compare(folder, *versions):
    folder = pathlib.Path(folder)
    for v in versions:
        print(v); out = lambda name: json.loads((pathlib.Path(v) / (name + ".out.json")).read_text())
        groups = defaultdict(list)
        for f in sorted(folder.glob("*.json")):
            if not f.name.endswith(".out.json"): groups[f.stem.rsplit("-", 1)[0]].append(f)
        for name, files in groups.items():
            n = defaultdict(float); err, iq, style, extra, scores = [], [], defaultdict(int), defaultdict(int), []
            for f in files:
                label, r = json.loads(f.read_text()), out(f.stem)
                twin = [t for t in out("twin-" + f.stem.rsplit("-", 1)[1])["turns"] if t["reliable"]]
                used = set()
                n["turns"] += len(label["turns"]); n["seen"] += len(r["turns"]); n["doubt"] += r["doubt"]; n["slip"] += r["slips"]
                scores.append("/".join(f"{x['score']:.0f}" + ("g" if x["gap"] else "") for x in r["runs"]))
                for t in r["turns"]:
                    lap = [max(0, min(t["end"], x["end"]) - max(t["start"], x["start"])) / max(t["end"] - t["start"], x["end"] - x["start"]) for x in label["turns"]]
                    i = int(np.argmax(lap)) if lap else -1
                    hit = i >= 0 and lap[i] >= .5 and i not in used and label["turns"][i]["right"] == t["right"]
                    if hit: used.add(i); n["found"] += 1
                    if not t["reliable"]: continue
                    if hit:
                        n["rated"] += 1; err.append(t["edge"] - label["turns"][i]["edge"]); style[t.get("style")] += 1
                        near = [x for x in twin if abs(x["start"] - t["start"]) < .4 and x["right"] == t["right"]]
                        if near and ("short" in {x["style"] for x in label["turns"]}): iq.append(t["values"]["iq"] - near[0]["values"]["iq"])
                    else:
                        o = [x["what"] for x in label["other"] if min(t["end"], x["end"]) - max(t["start"], x["start"]) >= .5 * (t["end"] - t["start"])]
                        extra[o[0] if o else "ride"] += 1
            q = lambda x, p: f"{np.percentile(x, p):+5.1f}" if x else "    -"
            print(f"{name:18s} turns {int(n['turns']):3d} found {int(n['found']):3d} rated {int(n['rated']):3d} | edge {q(err, 5)} {q(err, 50)} {q(err, 95)} "
                  f"| iq to twin {q(iq, 5)} {q(iq, 50)} {q(iq, 95)} | rated extra {dict(extra)} | {dict(style)} | doubt {n['doubt']:.0f}s slip {int(n['slip'])} scores {' '.join(scores)}")


if __name__ == "__main__":
    p = argparse.ArgumentParser()
    p.add_argument("folder"); p.add_argument("results", nargs="*"); p.add_argument("--compare", action="store_true"); p.add_argument("--seed", type=int, default=5000)
    p.add_argument("--only", default="", help="cases that begin with this"); p.add_argument("--takes", type=int, default=3)
    a = p.parse_args()
    compare(a.folder, *a.results) if a.compare else write(a.folder, a.seed, a.takes, a.only)

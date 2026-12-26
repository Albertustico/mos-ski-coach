"""Which sensor does Alto need? The same rides, measured by sensors with other rates, ranges, noise and clocks.

Usage: python3 rates.py <folder> [--seed N] [--boots <folder>] [--ski <folder>]    writes one folder per sensor below <folder>
       python3 rates.py --compare <folder> <results>                               <results>/<sensor>/<ride>.out.json

SIMULATED. The sensor is a model on top of simulate.py or of the public recordings of convert_real.py: vibration up to 170 Hz (the ski
recordings 200 Hz), a low pass of second order as in the data sheets, white noise. Nothing here has been measured with such a sensor.
Three rates are kept apart: `inner` (readings of the chip), `sent` (values per second over the radio) and the 104 Hz the app works with;
an adapter fills up to these by interpolation, the engine is unchanged. `where` tells who calculates the orientation: the sensor from all
its readings, or the app from what arrives. `compare` measures against the same ride with a sensor like today's ("base").
"""
import argparse, json, multiprocessing, pathlib, struct, subprocess, sys, tempfile
from collections import defaultdict
import numpy as np
import common, simulate
from common import G, HERE, FIRMWARE, HZ, later
from simulate import RAD, STYLES, Ride

APP = 104
STAND = 25          # s before the first run. After 9 s the clock of bundled data has not settled, which would hide everything else.
BASE = dict(inner=400, sent=104, where="sensor", cut=None, acc=16, gyro=2000, noise=0, shift=0, bundle=4 / 104, seed=0, late=0)
SENSORS = {"base": {}, "again": dict(seed=1, late=.0013)}         # again: the same sensor once more, shows what chance does
SENSORS["m5"] = dict(where="m5")                                   # the sampling loop of the M5 firmware itself, checks the model
for f in (20, 26, 52, 104, 208): SENSORS[f"raw{f}"] = dict(inner=f, sent=f, where="app", cut=.5)
for f in (26, 52, 104): SENSORS[f"raw{f}_nofilter"] = dict(inner=f, sent=f, where="app")
for f in (10, 20, 26, 52): SENSORS[f"fast400_sent{f}"] = dict(sent=f)
for f in (52, 104, 208): SENSORS[f"fast{f}_sent{min(f, 104)}"] = dict(inner=f, sent=min(f, 104), cut=.5)
SENSORS["fast208_sent20"] = dict(inner=208, sent=20, cut=.5)
for f in (26, 52): SENSORS[f"mean400_sent{f}"] = dict(sent=f, where="app", mean=True)      # no fusion in the sensor, but true averages
for g in (2, 4, 8): SENSORS[f"acc{g}"] = dict(acc=g)
for w in (125, 250, 500, 1000): SENSORS[f"gyro{w}"] = dict(gyro=w)
for n in (3, 10): SENSORS[f"noise{n}"] = dict(noise=n)
for ms in (10, 20, 30, 50, 100): SENSORS[f"shift{ms}"] = dict(shift=ms / 1000)
for ms in (100, 250, 500): SENSORS[f"bundle{ms}"] = dict(bundle=ms / 1000)
# two real candidates as their data sheets describe them, nobody has tried them. Verity Sense: 36 readings of six channels in one notification are assumed.
SENSORS["xiao"] = dict(inner=416, sent=104, cut=.5)
SENSORS["verity104"] = dict(inner=104, sent=104, where="app", cut=.5, bundle=36 / 104)
SENSORS["verity416"] = dict(inner=416, sent=416, where="app", cut=.5, bundle=36 / 416)
# switched on 1.5 s earlier than base and xiao, so the offset is learned from other moments of standing. `core` starts like that too.
SENSORS["early"] = dict(early=1.5)
SENSORS["xiao_early"] = SENSORS["xiao"] | dict(early=1.5)
# firmware/core416 itself behind a simulated chip. The oscillators of the two sensors are off by (left, right), the processor is up to `busy` us late.
for name, off, busy in (("core", (0, 0), 300), ("core_apart", (-.03, .03), 300), ("core_busy", (.01, -.02), 5000)):
    SENSORS[name] = dict(where="core", cut=208 / 416, inner=416, off=off, busy=busy)

_program = None
_player = None


def fusion(rows, rate):
    global _program
    if _program is None:
        _program = pathlib.Path(tempfile.mkdtemp()) / "imu"
        subprocess.run(["g++", "-std=c++17", "-O2", f"-I{FIRMWARE}", str(HERE / "imu.cpp"), "-o", str(_program)], check=True)
    out = subprocess.run([str(_program), str(rate)], input=rows.astype("<f8").tobytes(), stdout=subprocess.PIPE, check=True).stdout
    return np.frombuffer(out, "<f8").reshape(-1, 7)


def play(rows, rate, seed, busy):
    global _player
    if _player is None:
        _player = pathlib.Path(tempfile.mkdtemp()) / "play"
        subprocess.run(["g++", "-std=c++17", "-O2", str(HERE.parents[2] / "firmware/core416/tests/play.cpp"), "-o", str(_player)], check=True)
    out = subprocess.run([str(_player), repr(rate), str(seed), str(busy)], input=rows.astype("<f8").tobytes(), stdout=subprocess.PIPE, check=True).stdout
    return [(struct.unpack_from("<d", out, i)[0], out[i + 8:i + 96]) for i in range(0, len(out), 96)]


def lowpass(v, hertz):
    """Butterworth of second order with its delay."""
    s = 1j * np.fft.rfftfreq(len(v), 1 / HZ) / hertz
    return np.fft.irfft(np.fft.rfft(v - v[0], axis=0) / (s * s + np.sqrt(2) * s + 1)[:, None], len(v), axis=0) + v[0]


def between(t, x, v): return np.stack([np.interp(t, x, v[:, j]) for j in range(v.shape[1])], 1)


def measure(ride, side, c):
    """The 88 byte packets that the adapter would hand to the app."""
    t, v, mode = ride["t"][side], ride["v"][side], ride["mode"][side]
    rng = np.random.default_rng([c["seed"], side, len(t)])
    if c["where"] == "m5": return common.radio(common.fuse(np.column_stack([t, v, mode])), t, side + 4, rng)
    if side and c["shift"]:
        n = int(round(c["shift"] * HZ)); v = np.concatenate([np.repeat(v[:1], n, 0), v])[:len(t)]
    # 1x is about what the MPU6886 and the LSM6DS3 have, 100 ug and 5 mdps per root Hz
    if c["noise"]: v = v + rng.normal(0, 1, v.shape) * np.sqrt(HZ / 2) * c["noise"] * np.array([100e-6 * G] * 3 + [5e-3 * RAD] * 3)
    v = np.clip(v, *(s * np.array([c["acc"] * G] * 3 + [c["gyro"] * RAD] * 3) for s in (-1, 1)))
    if c["cut"]: v = lowpass(v, c["cut"] * c["inner"])
    if c["where"] == "core":
        rate = 416 * (1 + c["off"][side])
        at = np.arange(t[0], t[-1], 1 / rate)
        m = mode[np.minimum(((at - t[0]) * HZ).astype(int), len(t) - 1)]
        out, free = [], 0.0
        for leaves, p in play(np.column_stack([at, between(at, t, v), m]), rate, side + 1, c["busy"]):
            free = max(free, leaves + rng.uniform(.002, .032)); out.append((free, side + 4, p))
        return out
    at = np.arange(t[0] + c["late"], t[-1], 1 / c["inner"])
    m = mode[np.minimum(((at - t[0]) * HZ).astype(int), len(t) - 1)]
    if c["inner"] == HZ: at, v, m = t, v, mode
    elif c["cut"]: v = between(at, t, v)
    else: v = v[np.minimum(np.round((at - t[0]) * HZ).astype(int), len(t) - 1)]
    inside = c["where"] == "sensor"
    if inside:
        rows = np.column_stack([at, v, m]); n = int(c.get("early", 0) * c["inner"])
        f = fusion(np.concatenate([rows[n:0:-1], rows]), c["inner"])[n:]
    if c["sent"] != c["inner"]:
        got = np.arange(at[0], at[-1], 1 / c["sent"])
        i = np.minimum(np.ceil((got - at[0]) * c["inner"] - 1e-6).astype(int), len(at) - 1)
        if c["sent"] < 104 and c["inner"] > c["sent"]:            # what is no longer visible in between is averaged, not thrown away
            total = np.concatenate([np.zeros((1, 6)), np.cumsum(v, 0)])
            k = int(round(c["inner"] / c["sent"]))
            half = np.minimum(i + k // 2, len(at) - 1); low = np.maximum(half - k, 0)
            v = (total[half + 1] - total[low]) / (half + 1 - low)[:, None]
        else: v = v[i]
        at, m = at[i], m[i]
        if inside: f = f[i]
    if not inside: f = fusion(np.column_stack([at, v, m]), c["sent"])
    # up (or down) to the 104 Hz of the app
    grid = np.arange(at[0], at[-1], 1 / APP); grid = grid[:len(grid) // 4 * 4]
    if c["sent"] == APP: j = np.arange(len(grid)); q, v = f[j, :4].copy(), v[j]
    else:
        q = f[:, :4].copy()
        flip = np.cumprod(np.where((q[1:] * q[:-1]).sum(1) < 0, -1, 1)); q[1:] *= flip[:, None]
        j = np.minimum(np.searchsorted(at, grid - 1e-9), len(at) - 1)
        q, v = between(grid, at, q), between(grid, at, v)
        q /= np.linalg.norm(q, axis=1)[:, None]
    still, known, word = f[j, 4] > 0, f[j, 5] > 0, f[j, 6].astype(int)
    raw = np.concatenate([np.round(q * 16384), np.round(v[:, :3] / (G * .000488)), np.round(v[:, 3:] / (RAD * .07))], 1)
    raw = np.clip(raw, -32768, 32767).astype("<i2")
    quiet = np.linalg.norm(v[:, :3], axis=1) < .3 * G
    size = max(1, int(round(c["bundle"] * c["sent"])))            # values that travel together
    leaves = at[np.minimum((j // size + 1) * size - 1, len(at) - 1)]
    out, free = [], 0.0
    for k in range(0, len(grid), 4):
        body = raw[k:k + 4].copy()
        w = word[k + 3]
        for b in range(16): body[b // 4, b % 4] = (body[b // 4, b % 4] & ~1) | (w >> b & 1)
        flags = 128 | still[k:k + 4].all() | known[k + 3] << 1 | quiet[k:k + 4].any() << 2
        free = max(free, leaves[k + 3] + rng.uniform(.002, .032))
        out.append((free, side + 4, struct.pack("<HIBB", k // 4 & 0xFFFF, int(grid[k] * 1000), flags, 4) + body.tobytes()))
    return out


# ---- rides: the generators run as they are, only the sensor at their end is taken out
RIDES = []
def catch(module):
    parts = {}
    def boot(rows, ok, standing, lift, times, side, rng, delay=None):
        parts[side] = (np.asarray(times), rows[:, 1:7], 1 + 2. * (later(lift, 31) | later(standing, 1.5, True)))
        return [(times[-1], 99, b"")], []        # convert_real asks for the last packet
    def save(folder, name, records, labels):
        RIDES.append(dict(name=name, records=[r for r in records if r[1] != 99], labels=labels, **{k: [parts[s][i] for s in range(2)] for i, k in enumerate(("t", "v", "mode"))}))
    module.boot, module.save = boot, save


def hop(r, seconds):
    """Both skis leave the snow, fly for `seconds` and land."""
    t = r.time(seconds)
    r.add(seconds, "jump", v=11, slope=14, lift=G * t * (seconds - t) / 2, heading=r.last["heading"])
    r.last["lift"] = 0
    r.add(1.5, None, blend=.4, v=11, slope=14, vib=.7, heading=r.last["heading"])


def rides(seed):
    catch(simulate)
    k = 0
    def play(name, style, n, **change):
        nonlocal k
        k += 1
        r = Ride(seed + k); r.stand(STAND); r.glide(3, style); r.ski(style, n, right=k % 2 == 0, **change); r.stand(6, slope=0)
        r.fuse(f"{name}-{k}", None, name)
    for style in STYLES:
        for _ in range(2): play(style, style, 24 if STYLES[style]["T"] < 4 else 14)
    # twice the shaking of normal snow is an assumption
    for style in ("carve_long", "carve_medium", "short", "skidded"):
        for _ in range(2): play("hard_" + style, style, 24, vib=2 * STYLES[style]["vib"])
    for _ in range(2): play("soft_carve_medium", "carve_medium", 24, vib=.2)
    for i in range(3):
        r = Ride(seed + 90 + i); r.stand(STAND); r.glide(3, "carve_medium"); r.ski("carve_medium", 10)
        for s in (.25, .4, .6): hop(r, s); r.ski("carve_medium", 4, right=r.last["heading"] > 0)
        r.stand(6); r.fuse(f"jumps-{i}", None, "jumps")


def work(job):
    folder, i, names = job
    ride = RIDES[i]
    for name in names:
        c = BASE | SENSORS[name]
        records = sorted(ride["records"] + measure(ride, 0, c) + measure(ride, 1, c), key=lambda r: r[0])
        out = pathlib.Path(folder) / name; out.mkdir(parents=True, exist_ok=True)
        (out / f"{ride['name']}.bench").write_bytes(b"".join(struct.pack("<dB", t, kind) + body for t, kind, body in records))
        (out / f"{ride['name']}.json").write_text(json.dumps(ride["labels"]))


# ---- what is left of every function
VALUES = dict(balance=("balance", 1), edging=("edging", 1), rotary=("rotary", 1), rhythm=("rhythm", 1), iq=("iq", 1), similar=("similar", 1),
              parallel=("parallel", 1), rotation=("rotation", 1), jerk=("jerk", 1), g=("g", 1), held=("heldEdge", 1), bootTurn=("bootTurn", 1),
              sync=("sync", 1), change=("transition", 1))


def compare(folder, results, only=None):
    folder, results = pathlib.Path(folder), pathlib.Path(results)
    files = [f for f in sorted((folder / "base").glob("*.json")) if not only or any(f.name.startswith(o) for o in only)]
    read = lambda s, f: json.loads((results / s / (f.stem + ".out.json")).read_text())
    base = {f: read("base", f) for f in files}
    table = {}
    for s in [s for s in SENSORS if (results / s).exists()]:
        n, d = defaultdict(float), defaultdict(list)
        for f in files:
            label, r, b = json.loads(f.read_text()), read(s, f), base[f]
            real = [x for x in label["turns"] if "start" in x]
            used = set()
            n["turns"] += len(real)
            for x in r["turns"]:
                lap = [max(0, min(x["end"], y["end"]) - max(x["start"], y["start"])) / max(x["end"] - x["start"], y["end"] - y["start"]) for y in real]
                i = int(np.argmax(lap)) if lap else -1
                if i >= 0 and lap[i] >= .5 and i not in used and real[i]["right"] == x["right"]:
                    used.add(i); n["found"] += 1; d["late"].append(x["seen"] - real[i]["end"])
                    if x["reliable"]: d["edge"].append(x["edge"] - real[i]["edge"])
                elif real and x["reliable"]: n["extra"] += 1
                n["seen"] += 1; n["rated"] += x["reliable"]
                near = [y for y in b["turns"] if abs(y["start"] - x["start"]) < .3 and abs(y["end"] - x["end"]) < .3 and y["right"] == x["right"]]
                if not near: continue
                n["same"] += 1; y = near[0]
                d["edgeBase"].append(x["edge"] - y["edge"])
                if not (x["reliable"] and y["reliable"]): continue
                n["both"] += 1; n["style"] += x.get("style") == y.get("style")
                p, q = x["values"], y["values"]
                if q.get("snow", -1) >= 0: n["snowOf"] += 1; n["snow"] += p.get("snow") == q["snow"]
                for k, (v, _) in VALUES.items():
                    if v in p and v in q: d[k].append(p[v] - q[v])
            n["seenBase"] += len(b["turns"])
            for x, y in zip(r["runs"], b["runs"]):
                n["runs"] += 1
                if y["score"] >= 0: n["scoreOf"] += 1; n["score"] += x["score"] >= 0
                if x["score"] >= 0 and y["score"] >= 0: d["run"].append(x["score"] - y["score"])
            hops = [x for x in label["other"] if x["what"] == "jump"]
            n["hops"] += len(hops); n["jumps"] += len(r["jumps"])
            for h in hops:
                hit = [j for j in r["jumps"] if h["start"] - .2 < j[0] < h["end"]]
                if hit: n["hop"] += 1; d["air"].append(hit[0][1] - (h["end"] - h["start"]))
            if r["calibrated"]: n["calibrated"] += len(r["calibrated"]) == 2
        table[s] = n, d
    p90 = lambda x: f"{np.percentile(np.abs(x), 90):6.1f}" if x else "     -"
    med = lambda x: f"{np.median(x):+6.2f}" if x else "     -"
    share = lambda a, b: f"{100 * a / b:4.0f}" if b else "   -"
    print(f"{'':18s} found extra rated same% | edge to truth 5/50/95   | late  | 90 % of the differences to base are below: edge |" + " ".join(f"{k[:6]:>6s}" for k in VALUES)
          + " |   iq shift  run score% | style snow | hops found other  air")
    for s, (n, d) in table.items():
        e = d["edge"]
        print(f"{s:18s} {share(n['found'], n['turns'])}  {int(n['extra']):4d}  {share(n['rated'], n['seen'])}  {share(n['same'], n['seenBase'])} | "
              + (" ".join(f"{np.percentile(e, q):+6.1f}" for q in (5, 50, 95)) if e else " " * 20) + f" | {med(d['late'])} | {p90(d['edgeBase'])} "
              + " ".join(p90(d[k]) for k in VALUES) + f" | {med(d['iq'])} {p90(d['run'])} {share(n['score'], n['scoreOf'])}  | {share(n['style'], n['both'])}  {share(n['snow'], n['snowOf'])} | "
              f"{int(n['hops']):3d} {int(n['hop']):3d} {int(n['jumps'] - n['hop']):3d} {med(d['air'])}")


if __name__ == "__main__":
    p = argparse.ArgumentParser()
    p.add_argument("folder"); p.add_argument("results", nargs="?"); p.add_argument("--compare", action="store_true")
    p.add_argument("--seed", type=int, default=12000); p.add_argument("--boots"); p.add_argument("--ski"); p.add_argument("--only", nargs="*"); p.add_argument("--sensors", nargs="*")
    a = p.parse_args()
    if a.compare: sys.exit(compare(a.folder, a.results, a.only))
    if a.boots or a.ski:
        import convert_real
        convert_real.STILL = float(STAND)
        catch(convert_real)
        convert_real.reference_mount = lambda *x, **k: np.eye(3).tolist()
        if a.boots: convert_real.boots(a.boots, None, False)
        if a.ski: convert_real.ski(a.ski, None, False)
    else: rides(a.seed)
    fusion(np.zeros((1, 8)), 400); play(np.zeros((2, 8)), 416., 1, 0)       # compile once
    with multiprocessing.get_context("fork").Pool() as pool:
        pool.map(work, [(a.folder, i, a.sensors or list(SENSORS)) for i in range(len(RIDES))], chunksize=1)
    print(len(RIDES), "rides", len(a.sensors or SENSORS), "sensors")

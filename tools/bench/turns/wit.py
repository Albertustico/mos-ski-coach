"""How would Alto work with a ready-made sensor like the WitMotion WT901BLECL? The same rides as rates.py. DRAFT, no hardware decision.

Usage: python3 wit.py <folder> [--seed N] [--ski <folder>] [--boots <folder>] [--only ...]    then TurnBenchTests per folder
       python3 wit.py --compare <folder> <results>
       python3 wit.py <folder> --loss --truth <file>    also counts the values that carry a time in which nothing arrived

SIMULATED, nothing measured. From documents: 100 or 200 values per second (not 104), 16 g, 2000 deg/s, filter steps 20, 42, 98 Hz, no time and
no counter in the packets, 4 values arrive together about every 40 ms at 100 Hz, true rate about 99.3 instead of 100 and 195 to 198
instead of 200 on a related model (unknown for this one). Assumed: the filter is of second order, 8 values travel together at 200 Hz, 2 to 32 ms on the way, what is lost is a bundle.

Two questions are kept apart: what rate and filter do (time known exactly), and what it costs that the time has to be guessed (`air`).
`angle`: the sensor calculates the attitude itself, as well as the firmware of the M5 does. That is a best case, its method is not published.
"""
import argparse, json, math, multiprocessing, struct, sys
import numpy as np
import rates
from common import G, HZ
from simulate import RAD

W = {}
for f, cut in ((50, 20), (100, 20), (100, 42), (104, 42), (100, 98), (195, 98), (200, 20), (200, 42), (200, 98)): W[f"wit{f}_{cut}"] = dict(rate=f, filter=cut)
for f, cut in ((100, 42), (200, 98)):
    n = f"wit{f}_{cut}"; true = {100: 99.26, 200: 196}[f]
    W[n + "_angle"] = W[n] | dict(angle=True)
    W[n + "_air"] = W[n] | dict(true=true)
    W[n + "_air_angle"] = W[n] | dict(true=true, angle=True)
    W[n + "_air_lost02"] = W[n] | dict(true=true, lost=.002)
    W[n + "_air_lost1"] = W[n] | dict(true=true, lost=.01)
    W[n + "_air_lost1_angle"] = W[n] | dict(true=true, lost=.01, angle=True)
    W[n + "_air_naive"] = W[n] | dict(true=true, naive=True)        # counts with the rate from the data sheet
for n in ("wit100_42", "wit104_42", "wit200_98"): W[n + "_lost02"] = W[n] | dict(lost=.002)      # as if every value carried its number
# --loss: what a lost bundle costs. "each": the values are handed on one by one, so that a hole is as long as it was, and not whole packets of four.
# "carry": the attitude is turned on through the hole with the mean of the rates measured before and after it; these values are used for nothing else and not handed on.
L = {"wit200_98": W["wit200_98"], "wit200_98_air": W["wit200_98_air"], "wit100_20": W["wit100_20"]}
for n, a in (("wit200_98", {}), ("wit200_98_air", {}), ("wit100_20", {})):
    for k, share in (("20s", .002), ("60s", .04 / 60), ("180s", .04 / 180)):
        L[f"{n}_{k}"] = L[n] | dict(lost=share)
        L[f"{n}_{k}_each"] = L[n] | dict(lost=share, each=True)
        L[f"{n}_{k}_carry"] = L[n] | dict(lost=share, each=True, carry=True)
# --filters: the same rate with other filters. "calm": today's sensor on a ski that does not shake (everything above 10 Hz taken out, without delay)
F = {"calm": dict(calm=10)}
for f, cuts in ((100, (10, 20, 42, 98)), (200, (10, 20, 42, 98, 188, None))):
    for cut in cuts: F[f"wit{f}_{cut or 'none'}"] = dict(rate=f, filter=cut)
for f, cut in ((100, 20), (100, 42), (200, 98)): F[f"wit{f}_{cut}_first"] = dict(rate=f, filter=cut, order=1)
F["wit100_20_angle"] = dict(rate=100, filter=20, angle=True)
BUNDLE = .04                                                        # s
WAIT = .085                                                         # s: values are handed on evenly instead of in lumps. The app must know this constant delay, so it is
                                                                    # taken out here again; every hint would come that much later
measure_rates = rates.measure
TRUTH = None                                                        # --truth: where to write what really was lost


def truth(c, side, grid, given, told, real, lost, rate):
    """Which values were handed on for a time in which nothing arrived, and how wrong the guessed times are. Only for the judge: neither the
    clock nor the packets see any of this. A guessed time is late by the shortest way through the air, so 5 ms at both ends of a hole do not count."""
    inside = np.zeros(len(grid), bool)
    for a, b in lost: inside |= (grid > a + .005) & (grid < b - .005)
    wrong = np.abs(told - real) * 1000
    row = dict(sensor=next((k for k, x in rates.SENSORS.items() if (rates.BASE | x) == c or x == c), "?"), side=side, holes=len(lost), points=int(inside.sum()),
               false=int((inside & given).sum()), median=float(np.median(wrong)), late20=float((wrong > 20).mean()), worst=float(wrong.max()))
    with open(TRUTH, "a") as f: f.write(json.dumps(row) + "\n")


def judge(path):
    rows = [json.loads(x) for x in open(path)]
    for n in dict.fromkeys(r["sensor"] for r in rows):
        r = [x for x in rows if x["sensor"] == n]; add = lambda k: sum(x[k] for x in r)
        print(f"{n:26s} holes {add('holes'):5d}  places without a value {add('points'):6d}, handed on all the same {add('false'):6d}"
              f"  time wrong: median {np.median([x['median'] for x in r]):5.1f} ms, by more than 20 ms {100 * np.mean([x['late20'] for x in r]):5.1f} %, at most {max(x['worst'] for x in r):6.0f} ms")


class Clock:
    """Gives every value a time although none is sent. A value cannot arrive before it was measured, so the true line lies along the earliest
    arrivals. Bundles get lost without a sign: then everything is late by whole bundles from there on. So the rate is the one for which the
    delays agree up to whole bundles. Needs 16 s of data before it can say anything about losses."""
    NEED, KEEP = 32, 48                                             # looks, one per 12 bundles

    def __init__(self, rate, size):
        self.nominal = self.p = 1 / rate
        self.size, self.block, self.looks, self.line, self.known, self.lost = size, [], [], None, False, 0

    def seen(self, i, t):
        """Value i of those received (the last of its bundle) arrived at t."""
        if self.line is None: self.line = (i, t)
        late = t - self.at(i)
        if late < 0: self.line = (self.line[0], self.line[1] + late); late = 0
        self.block.append((late, i, t))
        if len(self.block) < 12: return
        _, i, t = min(self.block); self.block = []
        self.looks = (self.looks + [[i, t, self.lost]])[-self.KEEP:]
        if len(self.looks) < self.NEED: self.line = (i, t); return
        x, y, before = np.array(self.looks).T
        x0, y0 = x[-1], y[-1]
        def turns(p): return ((y - y0) - (x - x0) * p) / (self.size * p)
        tries = self.p * (1 + np.linspace(-.001, .001, 21)) if self.known else self.nominal * (1 + np.linspace(-.03, .03, 401))
        p = max(tries, key=lambda p: abs(np.exp(2j * np.pi * turns(p)).sum()))
        whole = turns(p); middle = np.angle(np.exp(2j * np.pi * whole).sum()) / (2 * np.pi)
        n = np.round(whole - middle)
        n += np.median(before[:-1] - n[:-1]) if self.known else -n[-1]
        x = x + n * self.size
        self.p = np.polyfit(x - x[-1], y - y0, 1)[0]
        self.lost, self.known = int(n[-1]), True
        for l, k in zip(self.looks, n): l[2] = k
        k = int(np.argmin(y - x * self.p))
        self.line = (x[k] - self.lost * self.size, y[k])            # counted like the values that arrive now

    def at(self, i): return self.line[1] + (i - self.line[0]) * self.p


def first(v, hertz):
    """A filter of first order."""
    s = 1j * np.fft.rfftfreq(len(v), 1 / HZ) / hertz
    return np.fft.irfft(np.fft.rfft(v - v[0], axis=0) / (s + 1)[:, None], len(v), axis=0) + v[0]


def through(told, x, m, rate):
    """The attitude also through the holes. Returns the rows of the fusion for the values that were received, and where the vibration is incomplete."""
    n = np.maximum(np.round(np.diff(told) * rate).astype(int) - 1, 0)
    n[n > .1 * rate] = 0
    where = np.arange(len(told)) + np.concatenate([[0], np.cumsum(n)])
    full = np.interp(np.arange(where[-1] + 1), where, told)
    y = rates.between(full, told, x)
    for i in np.flatnonzero(n):                                     # one value is mostly shaking, so the mean of as many before and after as are missing
        k = n[i]; before, after = x[max(0, i + 1 - k):i + 1].mean(0), x[i + 1:i + 1 + k].mean(0)
        y[where[i] + 1:where[i + 1]] = before + (after - before) * (np.arange(1, k + 1) / (k + 1))[:, None]
    f = rates.fusion(np.column_stack([full, y, m[np.searchsorted(where, np.arange(where[-1] + 1), "right") - 1]]), rate)
    window = round(rate / 4)
    made = np.ones(len(full), bool); made[where] = False
    part = np.add.reduceat(made, np.arange(0, len(full), window)) > 0
    word = (where + 1) // window - 1                                # the window the vibration word comes from
    return f[where], (word >= 0) & part[np.maximum(word, 0)]


def measure(ride, side, c):
    if c.get("calm"):                                               # there and back, so without delay
        v = rates.lowpass(rates.lowpass(ride["v"][side], c["calm"])[::-1], c["calm"])[::-1]
        return measure_rates(ride | dict(v=[v, v]), side, c)
    if "rate" not in c: return measure_rates(ride, side, c)
    t, v, mode = ride["t"][side], ride["v"][side], ride["mode"][side]
    rng = np.random.default_rng([7, side, len(t)])
    v = np.clip(v, *(s * np.array([16 * G] * 3 + [2000 * RAD] * 3) for s in (-1, 1)))
    slow = v if c["filter"] is None else first(v, c["filter"]) if c.get("order") == 1 else rates.lowpass(v, c["filter"])
    # both sensors run at a slightly different rate, 0.05 % apart
    rate = c.get("true", c["rate"]) * (1 + (.00025 if side else -.00025) * ("true" in c))
    at = np.arange(t[0], t[-1], 1 / rate)
    x = rates.between(at, t, slow)
    x = np.round(x / np.array([16 * G / 32768] * 3 + [2000 * RAD / 32768] * 3)) * np.array([16 * G / 32768] * 3 + [2000 * RAD / 32768] * 3)
    m = mode[np.minimum(((at - t[0]) * HZ).astype(int), len(t) - 1)]
    inside = rates.fusion(np.column_stack([t, slow, mode]), HZ)[np.minimum(np.round((at - t[0]) * HZ).astype(int), len(t) - 1), :4] if c.get("angle") else None
    size = max(1, round(c["rate"] * BUNDLE))
    n = len(at) // size
    at, x, m = at[:n * size], x[:n * size], m[:n * size]
    here = rng.random(n) >= c.get("lost", 0)
    arrival = np.maximum.accumulate(at[size - 1::size] + rng.uniform(.002, .032, n))
    keep = np.repeat(here, size)
    if "true" in c:                                                 # what the phone can know
        arrival = arrival[here]; clock = Clock(c["rate"], size); told = []; last = -math.inf
        for k, a in enumerate(arrival):
            i = k * size
            if c.get("naive"): told += [arrival[0] + (i + j - size + 1) / c["rate"] for j in range(size)]; continue
            clock.seen(i + size - 1, a)
            for j in range(size): last = max(last + 1e-4, clock.at(i + j)); told.append(last)
        told = np.array(told)
    else: told, arrival = at[keep], arrival[here]
    x, m = x[keep], m[keep]
    partial = np.zeros(len(told), bool)
    if c.get("carry"): f, partial = through(told, x, m, rate)
    else: f = rates.fusion(np.column_stack([told, x, m]), rate)
    q = (inside[:n * size][keep] if inside is not None else f[:, :4]).copy()
    q[1:] *= np.cumprod(np.where((q[1:] * q[:-1]).sum(1) < 0, -1, 1))[:, None]
    # to the 104 values per second that the app works with
    grid = np.arange(told[0], told[-1], 1 / rates.APP); grid = grid[:len(grid) // 4 * 4]
    j = np.minimum(np.searchsorted(told, grid - 1e-9), len(told) - 1)
    hole = (told[j] - told[np.maximum(j - 1, 0)] > 1.5 / c["rate"] + .004) & (grid < told[j] - 1e-9)
    q, y = rates.between(grid, told, q), rates.between(grid, told, x)
    q /= np.linalg.norm(q, axis=1)[:, None]
    raw = np.concatenate([np.round(q * 16384), np.round(y[:, :3] / (G * .000488)), np.round(y[:, 3:] / (RAD * .07))], 1)
    raw = np.clip(raw, -32768, 32767).astype("<i2")
    if TRUTH:
        ends = np.flatnonzero(np.diff(np.concatenate([[0], ~here, [0]]).astype(int))).reshape(-1, 2)
        whole = (~hole).reshape(-1, 4); sent = whole if c.get("each") else np.repeat(whole.all(1)[:, None], 4, 1)
        # from the last value before to the first one after
        truth(c, side, grid, sent.ravel(), told, at[keep], [(at[max(a * size - 1, 0)], at[min(b * size, len(at) - 1)]) for a, b in ends], rate)
    quiet = np.linalg.norm(y[:, :3], axis=1) < .3 * G
    out, free = [], 0.0
    for k in range(0, len(grid), 4):
        given = ~hole[k:k + 4]
        if not given.any() or not (given.all() or c.get("each")): continue                            # nothing is made up; the app may bridge one packet by its own rules
        body = raw[k:k + 4].copy(); w = int(f[j[k + 3], 6])
        for b in range(16): body[b // 4, b % 4] = (body[b // 4, b % 4] & ~1) | (w >> b & 1)
        flags = 128 | (f[j[k:k + 4], 4] > 0).all() | (f[j[k + 3], 5] > 0) << 1 | quiet[k:k + 4].any() << 2
        free = max(free, arrival[j[k + 3] // size], grid[k + 3] + WAIT)
        if c.get("each"):                                           # kinds 6 and 7 of TurnBenchTests: which values there are, 16 = the vibration is not known
            mask = int((given * (1, 2, 4, 8)).sum()) | 16 * bool(partial[j[k + 3]])
            out.append((free - WAIT + .01, side + 6, struct.pack("<HIBB", k // 4 & 0xFFFF, int(round(grid[k] * 1000)), flags, mask) + body.tobytes())); continue
        out.append((free - WAIT + .01, side + 4, struct.pack("<HIBB", k // 4 & 0xFFFF, int(round(grid[k] * 1000)), flags, 4) + body.tobytes()))
    return out


rates.measure = measure
rates.SENSORS = {k: rates.SENSORS[k] for k in ("base", "early", "m5")} | (L if "--loss" in sys.argv else F if "--filters" in sys.argv else W)

if __name__ == "__main__":
    p = argparse.ArgumentParser()
    p.add_argument("folder"); p.add_argument("results", nargs="?"); p.add_argument("--compare", action="store_true")
    p.add_argument("--seed", type=int, default=12000); p.add_argument("--ski"); p.add_argument("--boots"); p.add_argument("--only", nargs="*"); p.add_argument("--sensors", nargs="*")
    p.add_argument("--loss", action="store_true"); p.add_argument("--filters", action="store_true")
    p.add_argument("--truth", help="also write to this file what really was lost, and print it")
    a = p.parse_args()
    if a.truth: TRUTH = a.truth; open(TRUTH, "w").close()
    if a.compare: sys.exit(rates.compare(a.folder, a.results, a.only))
    if a.ski or a.boots:
        import convert_real
        convert_real.STILL = float(rates.STAND); rates.catch(convert_real)
        convert_real.reference_mount = lambda *x, **k: np.eye(3).tolist()
        if a.boots: convert_real.boots(a.boots, None, False)
        if a.ski: convert_real.ski(a.ski, None, False)
    else: rates.rides(a.seed)
    rates.fusion(np.zeros((1, 8)), 400)
    with multiprocessing.get_context("fork").Pool() as pool:
        pool.map(rates.work, [(a.folder, i, a.sensors or list(rates.SENSORS)) for i in range(len(rates.RIDES))], chunksize=1)
    print(len(rates.RIDES), "rides", len(a.sensors or rates.SENSORS), "sensors")
    if a.truth: judge(a.truth)

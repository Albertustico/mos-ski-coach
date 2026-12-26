"""How would Alto work with a ready-made sensor like the WitMotion WT901BLECL? The same rides as rates.py. DRAFT, no hardware decision.

Usage: python3 wit.py <folder> [--seed N] [--ski <folder>] [--boots <folder>] [--only ...]    then TurnBenchTests per folder
       python3 wit.py --compare <folder> <results>

SIMULATED, nothing measured. From documents: 100 or 200 values per second (not 104), 16 g, 2000 deg/s, filter steps 20, 42, 98 Hz, no time and
no counter in the packets, 4 values arrive together about every 40 ms at 100 Hz, true rate about 99.3 instead of 100 and 195 to 198
instead of 200 on a related model (unknown for this one). Assumed: the filter is of second order, 8 values travel together at 200 Hz, 2 to 32 ms on the way, what is lost is a bundle.

Two questions are kept apart: what rate and filter do (time known exactly), and what it costs that the time has to be guessed (`air`).
`angle`: the sensor calculates the attitude itself, as well as the firmware of the M5 does. That is a best case, its method is not published.
"""
import argparse, math, multiprocessing, struct, sys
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
BUNDLE = .04                                                        # s
WAIT = .085                                                         # s: values are handed on evenly instead of in lumps. The app must know this constant delay, so it is
                                                                    # taken out here again; every hint would come that much later
measure_rates = rates.measure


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


def measure(ride, side, c):
    if "rate" not in c: return measure_rates(ride, side, c)
    t, v, mode = ride["t"][side], ride["v"][side], ride["mode"][side]
    rng = np.random.default_rng([7, side, len(t)])
    v = np.clip(v, *(s * np.array([16 * G] * 3 + [2000 * RAD] * 3) for s in (-1, 1)))
    slow = rates.lowpass(v, c["filter"])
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
    f = rates.fusion(np.column_stack([told, x, m]), rate)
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
    quiet = np.linalg.norm(y[:, :3], axis=1) < .3 * G
    out, free = [], 0.0
    for k in range(0, len(grid), 4):
        if hole[k:k + 4].any(): continue                            # nothing is made up; the app may bridge one packet by its own rules
        body = raw[k:k + 4].copy(); w = int(f[j[k + 3], 6])
        for b in range(16): body[b // 4, b % 4] = (body[b // 4, b % 4] & ~1) | (w >> b & 1)
        flags = 128 | (f[j[k:k + 4], 4] > 0).all() | (f[j[k + 3], 5] > 0) << 1 | quiet[k:k + 4].any() << 2
        free = max(free, arrival[j[k + 3] // size], grid[k + 3] + WAIT)
        out.append((free - WAIT + .01, side + 4, struct.pack("<HIBB", k // 4 & 0xFFFF, int(round(grid[k] * 1000)), flags, 4) + body.tobytes()))
    return out


rates.measure = measure
rates.SENSORS = {k: rates.SENSORS[k] for k in ("base", "early", "m5")} | W

if __name__ == "__main__":
    p = argparse.ArgumentParser()
    p.add_argument("folder"); p.add_argument("results", nargs="?"); p.add_argument("--compare", action="store_true")
    p.add_argument("--seed", type=int, default=12000); p.add_argument("--ski"); p.add_argument("--boots"); p.add_argument("--only", nargs="*"); p.add_argument("--sensors", nargs="*")
    a = p.parse_args()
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

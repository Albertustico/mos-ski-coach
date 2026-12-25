"""SYNTHETIC rides with real ski dynamics, as packets of both boots, GPS and barometer. No recording.

Usage: python3 simulate.py <folder> [--holdout] [--smooth]
--smooth: the same rides without vibration. They show what the technique values ought to be.

What is modelled: a path on an inclined piste, the load of the curve, edge angle against the snow, wedge, boot flex, vibration as
strong as in the real boot data of Zenodo 17186128, crooked mounting, gyro offset, the fusion of the firmware, 2 to 32 ms radio
delay, GPS that is late and noisy. What is not: snow contact, equipment, how a person really skis. Good for comparing two
versions of the code and for faults, never for the accuracy on snow.
"""
import argparse
import numpy as np
from common import G, HZ, boot, fix, height, save

RAD = np.pi / 180
# seconds per turn, edge, heading to each side, m/s, flex, wedge half angle, slip angle, vibration g, up and down m, slope
STYLES = dict(
    carve_long=dict(T=3.2, E=50, A=45, v=14, flex=6, W=0, slip=0, vib=.8, bump=0, slope=14),
    carve_medium=dict(T=2.2, E=45, A=38, v=12, flex=7, W=0, slip=2, vib=.7, bump=0, slope=15),
    short=dict(T=1.0, E=33, A=28, v=8, flex=8, W=0, slip=8, vib=.7, bump=0, slope=18),
    skidded=dict(T=3.0, E=16, A=48, v=7, flex=6, W=0, slip=22, vib=.8, bump=0, slope=13),
    moguls=dict(T=.95, E=21, A=42, v=5, flex=14, W=0, slip=15, vib=.7, bump=.16, slope=20),
    plough=dict(T=4.2, E=7, A=35, v=4, flex=4, W=11, slip=0, vib=.45, bump=0, slope=8),
    plough_wide=dict(T=8.0, E=8, A=60, v=3.5, flex=4, W=11, slip=0, vib=.45, bump=0, slope=8),
    cruise_wide=dict(T=7.5, E=30, A=60, v=12, flex=5, W=0, slip=3, vib=.7, bump=0, slope=11),
    aframe=dict(T=2.6, E=24, A=45, v=8, flex=6, W=0, slip=14, vib=.7, bump=0, slope=14, stem=14),    # the outside ski tips more
)


def rx(a):
    c, s, o, z = np.cos(a), np.sin(a), np.ones_like(a), np.zeros_like(a)
    return np.stack([o, z, z, z, c, -s, z, s, c], -1).reshape(-1, 3, 3)


def ry(a):
    c, s, o, z = np.cos(a), np.sin(a), np.ones_like(a), np.zeros_like(a)
    return np.stack([c, z, s, z, o, z, -s, z, c], -1).reshape(-1, 3, 3)


def rz(a):
    c, s, o, z = np.cos(a), np.sin(a), np.ones_like(a), np.zeros_like(a)
    return np.stack([c, -s, z, s, c, z, z, z, o], -1).reshape(-1, 3, 3)


class Ride:
    """Channels at 400 Hz. Every method appends a stretch that begins where the last one ended."""
    names = ["heading", "slip", "roll", "wedge", "lag", "flexL", "flexR", "lift", "v", "slope", "climb", "vib", "rollL", "rollR"]

    def __init__(self, seed):
        self.rng = np.random.default_rng(seed)
        self.c = {k: [] for k in self.names}
        self.n, self.turns, self.other, self.h = 0, [], [], 0.0
        self.last = dict.fromkeys(self.names, 0.0)

    @property
    def t(self): return self.n / HZ

    def add(self, seconds, what=None, blend=0.0, **channels):
        """blend: s in which every channel moves from its last value to the new course."""
        n = int(round(seconds * HZ))
        if what: self.other.append(dict(start=self.t, end=self.t + n / HZ, what=what))
        w = np.clip(np.arange(1, n + 1) / HZ / blend, 0, 1) if blend else np.ones(n)
        w = w * w * (3 - 2 * w)
        for k in self.names:
            x = np.broadcast_to(np.asarray(channels.get(k, 0.0), float), (n,))
            x = self.last[k] + (x - self.last[k]) * w
            self.c[k].append(x)
            if n: self.last[k] = x[-1]
        self.n += n

    def time(self, seconds): return np.arange(1, int(round(seconds * HZ)) + 1) / HZ

    def wander(self, seconds, size, period):
        """Smooth random motion."""
        t, out = self.time(seconds), 0
        for k in range(4):
            out = out + np.sin(2 * np.pi * t / (period * self.rng.uniform(.6, 1.7)) + self.rng.uniform(0, 7))
        return size * out / 2

    def stand(self, seconds, slope=0.0):
        """Nobody stands like a post: about 1.3 deg/s with peaks of 4 to 5, as on the real legs at the start of the run in Zenodo."""
        sway = {k: self.wander(seconds, .13, .6) + self.wander(seconds, .5, 3) for k in ("rollL", "rollR", "flexL", "flexR")}
        self.add(seconds, "stand", blend=min(1.0, seconds / 2), slope=slope, heading=self.last["heading"], **sway)

    def glide(self, seconds, style, what="glide"):
        p = STYLES[style]
        self.add(seconds, what, blend=seconds, v=p["v"], slope=p["slope"], heading=p["A"], vib=p["vib"], wedge=p["W"], roll=0)

    def ski(self, style, n, right=True, **change):
        """n linked turns, first to the right. The heading is +A at the start of a right turn."""
        p, r = STYLES[style] | change, self.rng
        sign = 1 if right else -1
        self.h = self.last["heading"] or sign * p["A"]
        for k in range(n):
            T = p["T"] * r.uniform(.88, 1.12)
            E, A = p["E"] * r.uniform(.88, 1.12), p["A"] * r.uniform(.9, 1.1)
            t = self.time(T)
            u, skew = t / T, r.uniform(.85, 1.15)
            goal = -sign * A
            turning = (1 - np.cos(np.pi * u)) / 2
            heading = self.h + (goal - self.h) * turning
            flex = p["flex"] * r.uniform(.7, 1.3)
            phase = r.uniform(-.4, .4)
            bend = flex * np.sin(2 * np.pi * u + phase) + self.wander(T, 1.5, 1.2)
            start = self.t
            shape = np.sin(np.pi * u ** skew)
            drop = p["bump"] * np.cos(2 * np.pi * u)
            keep = 0.3 if T > .5 else 0
            self.add(T, None, heading=heading, slip=sign * p["slip"] * shape, roll=sign * E * shape, wedge=p["W"] * p.get("fan", np.ones_like)(u), lag=.03,
                     rollL=p.get("stem", 0) / 2 * shape, rollR=-p.get("stem", 0) / 2 * shape,
                     flexL=bend + sign * 3 * shape, flexR=bend - sign * 3 * shape, lift=drop, v=p["v"], slope=p["slope"],
                     vib=p["vib"] * (.7 + .5 * shape), blend=0)
            self.turns.append(dict(start=start, end=self.t, right=sign > 0, style=style, edge=E + p["W"] + p.get("stem", 0) / 2))
            self.h, sign = goal, -sign

    def traverse(self, seconds, edge=12):
        s = 1 if self.last["heading"] < 0 else -1
        self.add(seconds, "traverse", blend=1, heading=self.last["heading"], v=8, slope=self.last["slope"], vib=.5,
                 roll=s * edge + self.wander(seconds, 2.5, 2.0))

    def walk(self, seconds):
        t, f = self.time(seconds), self.rng.uniform(.8, .95)
        a, b = 2 * np.pi * f * t, 2 * np.pi * f * t + np.pi
        self.add(seconds, "walk", blend=1, v=1.1, heading=self.wander(seconds, 10, 9), vib=.12,
                 flexL=22 * np.sin(a) + 6 * np.sin(2 * a), flexR=22 * np.sin(b) + 6 * np.sin(2 * b),
                 rollL=7 * np.sin(a + .7), rollR=7 * np.sin(b + .7), lift=.03 * np.sin(2 * a))

    def skate(self, seconds):
        """Skating on the flat: pushing off alternately from both inside edges, hardly any change of direction."""
        t, f = self.time(seconds), 1 / self.rng.uniform(2.4, 3.0)
        push = np.sin(2 * np.pi * f * t)
        self.add(seconds, "skate", blend=1, v=4, heading=-6 * np.sin(2 * np.pi * f * t - .8), vib=.3, wedge=0,
                 rollL=20 * np.clip(push, 0, 1), rollR=-20 * np.clip(-push, 0, 1), flexL=10 * push, flexR=-10 * push)

    def chair(self, seconds):
        s = self.time(seconds)
        self.add(seconds, "lift", blend=2, v=4.5, climb=1.8, vib=.05, heading=self.last["heading"],
                 flexL=-8 + self.wander(seconds, 7, 1.9), flexR=-8 + self.wander(seconds, 7, 1.9),
                 rollL=self.wander(seconds, 6, 2.4), rollR=self.wander(seconds, 6, 2.4))

    def tbar(self, seconds):
        self.add(seconds, "lift", blend=2, v=2.5, climb=.8, slope=-15, vib=.3, heading=self.last["heading"] + self.wander(seconds, 4, 5),
                 roll=self.wander(seconds, 4, 3))

    def fuse(self, name, folder, group, fault=None, offset=(0, 0), skew=(0, 0), mounts=None, harm=None, delays=((.002, .032),) * 2, gps=True, **labels):
        """harm(side, t, f, w, ok): changes what one sensor measured and which readings arrive, see faults.py. t in s of the ride. It returns
        the moments at which the sensor starts again, and the stretches in which the radio holds everything back."""
        rng = self.rng
        c = {k: np.concatenate(v) for k, v in self.c.items()}
        c["slip"] = np.degrees(np.unwrap(c["slip"] * RAD))      # after a full turn it goes on from 0
        n = self.n
        t = 100 + np.arange(n) / HZ
        slope = c["slope"] * RAD
        course = (c["heading"] - c["slip"] * 0) * RAD
        # path in the plane of the piste, then in space. x points down the fall line, y to the left of it
        vx, vy = c["v"] * np.cos(course), c["v"] * np.sin(course)
        vel = np.stack([vx * np.cos(slope), vy, -vx * np.sin(slope) + c["climb"]], 1)
        normal = np.stack([np.sin(slope), 0 * slope, np.cos(slope)], 1)
        k = np.hanning(41); k /= k.sum()
        smooth = lambda x: np.convolve(np.pad(x, 20, "edge"), k, "valid")
        acc = np.stack([np.gradient(smooth(vel[:, i]), 1 / HZ) for i in range(3)], 1)
        acc += normal * np.gradient(np.gradient(smooth(smooth(c["lift"])), 1 / HZ), 1 / HZ)[:, None]
        truth, rows = [], []
        for side in range(2):
            s = 1 if side == 0 else -1
            shift = int(c["lag"].max() * HZ / 2) * s
            roll = np.roll(c["roll"], shift) if shift else c["roll"]
            roll = smooth(roll + s * c["wedge"] + c["rollL" if side == 0 else "rollR"])
            flex = smooth(c["flexL" if side == 0 else "flexR"])
            yaw = smooth(c["heading"] - c["slip"] - s * c["wedge"] * 1.6)
            R = ry(slope) @ rz(yaw * RAD) @ rx(roll * RAD) @ ry(flex * RAD)
            truth.append(np.degrees(np.arctan2(R[:, 2, 1], R[:, 2, 2])))
            dR = np.swapaxes(R[:-1], 1, 2) @ R[1:]
            w = np.stack([dR[:, 2, 1] - dR[:, 1, 2], dR[:, 0, 2] - dR[:, 2, 0], dR[:, 1, 0] - dR[:, 0, 1]], 1) * HZ / 2
            w = np.concatenate([w, w[-1:]])
            f = np.einsum("nji,nj->ni", R, acc + [0, 0, G])
            # vibration from 12 Hz up, 1.3 g and 70 deg/s together at vib = 0.8 as measured on real legs. It shakes the boot but
            # moves it nowhere: without the lower limit the angles of the fusion would drift, which they do not on snow
            def noise(size):
                f = np.fft.rfftfreq(n, 1 / HZ)
                x = np.fft.irfft(np.fft.rfft(rng.normal(0, 1, n)) * np.clip((f - 8) / 6, 0, 1) * np.clip((170 - f) / 40, 0, 1), n)
                return x / x.std() * size
            for i in range(3):
                f[:, i] += noise(c["vib"] * G) + rng.normal(0, .03, n)
                w[:, i] += noise(c["vib"] * 50 * RAD * (1.3 if i == 1 else .8)) + rng.normal(0, .002, n)
            M = mounts[side] if mounts else self.mount(side)
            bias = rng.uniform(-1.2, 1.2, 3) * RAD
            f += rng.normal(0, .025, 3) * G         # the data sheet of the MPU6886 gives a zero offset of 40 mg typical, 100 at most
            rows.append((M, f @ M, w @ M + bias))
        # the app withdraws the permission to learn the offset while both boots turn on the spot, see `turnsOnTheSpot`
        rate = np.abs(np.convolve(np.gradient(np.unwrap((c["heading"] - c["slip"]) * RAD), 1 / HZ) / RAD, np.ones(HZ) / HZ, "same"))
        standing = (c["v"] < 1.2) & (rate < 3)
        records, ok = [], [np.ones(n), np.ones(n)]
        hits = []
        if fault == "loss":
            for o in ok:
                for at in np.arange(7, n - 4, 400 / 104 * 4)[rng.random(int(np.ceil((n - 11) / (400 / 104 * 4)))) < .04]: o[int(at):int(at) + 4] = 0   # single packets
        if fault == "bursts":
            for o in ok:
                for at in rng.uniform(15, n / HZ, int(n / HZ / 12)): o[int(at * HZ):int((at + rng.uniform(.1, .3)) * HZ)] = 0
        if fault == "outage": ok[1][int(45 * HZ):int(49 * HZ)] = 0
        for side in range(2):
            M, f, w = rows[side]
            if fault == "frozen" and side == 1:
                a, b = int(45 * HZ), int(47 * HZ)
                f[a:b], w[a:b] = f[a], w[a]
            if fault == "slip" and side == 0:
                a = int(60 * HZ)
                turn = rz(np.array([18 * RAD]))[0]
                f[a:], w[a:] = f[a:] @ turn, w[a:] @ turn
            f = np.clip(f, -16 * G, 16 * G); w = np.clip(w, -2000 * RAD, 2000 * RAD)
            starts, held = harm(side, t - 100, f, w, ok[side]) or ((), ()) if harm else ((), ())
            clock = t * (1 + skew[side] * 1e-6) - 100 * skew[side] * 1e-6 + offset[side]
            cuts = [0, *(int(x * HZ) for x in starts), n]
            pieces = [boot(np.column_stack([clock, f, w])[a:b], ok[side][a:b], standing[a:b], c["climb"][a:b] > 0, t[a:b], side, rng, delays[side])
                      for a, b in zip(cuts, cuts[1:])]
            for part in ([x for p in pieces for x in p[k]] for k in range(2)):
                for a, b in held:
                    late = [i for i, x in enumerate(part) if a <= x[0] - 100 < b]
                    for k, i in enumerate(late): part[i] = (100 + b + .004 * k, *part[i][1:])
                if fault == "disorder":
                    for i in range(20, len(part) - 1, 37): part[i] = (part[i + 1][0] + .002, *part[i][1:])          # overtaken by the next one
                    part += [(a + .004, k, p) for a, k, p in part[30::41]]
                records += part
        # GPS once a second: the speed is an average of the last 1.2 s, the position wanders
        x, y = np.cumsum(vel[:, 0]) / HZ, np.cumsum(vel[:, 1]) / HZ
        alt = 2000 + np.cumsum(vel[:, 2]) / HZ
        wander = np.cumsum(rng.normal(0, .5, (int(n / HZ) + 2, 2)), 0) * .3
        for s in range(1, int(n / HZ)):
            i, j = s * HZ, max(0, s * HZ - 480)
            vx, vy = vel[j:i, 0].mean() + rng.normal(0, .15), vel[j:i, 1].mean() + rng.normal(0, .15)
            speed = np.hypot(vx, vy) if c["v"][j:i].max() > .3 else 0
            # north = down the fall line
            east, north = -y[i] + wander[s, 0], x[i] + wander[s, 1]
            if gps: records.append(fix(t[i] + .3, t[i], 47 + north / 111320, 12 + east / (111320 * np.cos(47 * RAD)), speed,
                                       np.degrees(np.arctan2(-vy, vx)) % 360))
            records.append(height(t[i] + .1, alt[i] + rng.normal(0, .15)))
        for a in self.turns + self.other: a["start"] += 100; a["end"] += 100
        save(folder, name, records, dict(set="synthetic", group=group, turns=self.turns, other=self.other,
                                         up=[r[0][:, :].tolist() for r in rows], **labels))

    def mount(self, side):
        """Rows: axes of the boot in the sensor. Up to 25 degrees turned about the shaft and 15 tilted."""
        a, b, d = self.rng.uniform(-25, 25), self.rng.uniform(-15, 15), self.rng.uniform(-15, 15)
        if side: a += 180
        r = lambda f, x: f(np.array([x * RAD]))[0]
        return r(rz, a) @ r(rx, b) @ r(ry, d)


def main(folder, holdout, smooth=False):
    if smooth:
        for p in STYLES.values(): p["vib"] = 0
    base, k = 9000 if holdout else 1000, 0
    for style in STYLES:
        for take in range(2):
            k += 1
            r = Ride(base + k)
            r.stand(9); r.glide(3, style)
            r.ski(style, 24 if STYLES[style]["T"] < 4 else 16, right=take == 0, **(dict(slope=STYLES[style]["slope"] + 3) if holdout else {}))
            r.stand(6, slope=0)
            r.fuse(f"{style}_{take + 1}", folder, style)
    for take in range(2):                       # what a day has besides turns
        k += 1
        r = Ride(base + k)
        r.stand(9); r.walk(40); r.stand(5); r.skate(25); r.stand(5); r.chair(150); r.stand(8)
        r.glide(3, "carve_medium"); r.ski("carve_medium", 14); r.traverse(7); r.ski("short", 14, right=r.last["heading"] > 0)
        r.stand(15); r.skate(20); r.stand(6); r.tbar(120); r.stand(6)
        r.glide(3, "skidded"); r.ski("skidded", 14); r.stand(8); r.walk(30); r.stand(3)
        r.fuse(f"day_{take + 1}", folder, "day")
    for fault in ["loss", "bursts", "outage", "frozen", "slip", "disorder", "clock"]:
        k += 1
        r = Ride(base + k)
        r.stand(9); r.glide(3, "carve_medium"); r.ski("carve_medium", 40); r.stand(6)
        r.fuse(f"fault_{fault}", folder, f"fault_{fault}", fault=fault,
               **(dict(offset=(.012, -.008), skew=(60, -60)) if fault == "clock" else {}))


if __name__ == "__main__":
    p = argparse.ArgumentParser()
    p.add_argument("folder"); p.add_argument("--holdout", action="store_true"); p.add_argument("--smooth", action="store_true")
    a = p.parse_args()
    main(a.folder, a.holdout, a.smooth)

"""REAL public ski recordings, as packets of both boots. Nothing measured is changed; everything that had to be assumed is listed
in "assumed" of every label file. The recordings themselves do not belong into this repository.

Usage: python3 convert_real.py phone|boots|ski <source folder> <output folder> [--holdout]

phone  github.com/skiuseranonymous/skiturndetection @4907976e (no licence: for this check only, never pass it on). 105 runs, one
       phone on one calf, 10 Hz, every turn labelled with start, end and direction.
boots  zenodo.org/records/17186128 (CC BY 4.0, A. Prochazka), run1.xlsx. A sensor on each leg, 100 Hz with gyroscope, GPS, and
       146 turns timed from video. Runs 2 and 3 have no gyroscope and cannot be used here.
ski    kaggle.com/datasets/leopoldbeuken/distributed-imu-sensors-on-an-alpine-ski, version 2 (Apache 2.0). Ten sensors on one
       ski, 711 Hz. No turns are labelled. Two sensors of the same ski must show the same angle, and run 2 has a frozen one.
"""
import argparse, csv, glob, io, json, os, pathlib, struct, zipfile
import numpy as np
from common import G, HZ, boot, fix, height, radio, reference_mount, save, stand_first

RAD = np.pi / 180
# Runs of the same day stay together. The held back ones are for the last check only.
PHONE_DEV = ["HONOR_8X/2024-02-17", "HONOR_8X/2024-02-24", "HONOR_8X/2024-03-19", "HONOR_8X/2024-03-21"]
SKI_DEV = [1, 2, 4]
STILL = 9.0     # s
# s from the first GPS point to the start of the video, not stated in the data: the value at which the middle of the turns fits
# best to the lean of the first half of the run. The second half was not used for it.
VIDEO = 0.75


def gps(t0, t1, moving, rng):
    """Assumed: 8 m/s straight down 1.6 m/s while skiing. The recordings without GPS say only that the rider was skiing."""
    out, x, alt = [], 0.0, 2000.0
    for s in np.arange(np.ceil(t0) + 1, t1, 1.0):
        on = moving(s)
        x += 8 * on; alt -= 1.6 * on
        out += [fix(s + .3, s, 47 - x / 111320, 12, 8 * on, 180), height(s + .1, alt + rng.normal(0, .1))]
    return out


def quats(m):
    """3x3 matrices to quaternions, continuous in sign."""
    q = np.empty((len(m), 4))
    q[:, 0] = np.sqrt(np.maximum(0, 1 + m[:, 0, 0] + m[:, 1, 1] + m[:, 2, 2])) / 2
    q[:, 1] = np.copysign(np.sqrt(np.maximum(0, 1 + m[:, 0, 0] - m[:, 1, 1] - m[:, 2, 2])) / 2, m[:, 2, 1] - m[:, 1, 2])
    q[:, 2] = np.copysign(np.sqrt(np.maximum(0, 1 - m[:, 0, 0] + m[:, 1, 1] - m[:, 2, 2])) / 2, m[:, 0, 2] - m[:, 2, 0])
    q[:, 3] = np.copysign(np.sqrt(np.maximum(0, 1 - m[:, 0, 0] - m[:, 1, 1] + m[:, 2, 2])) / 2, m[:, 1, 0] - m[:, 0, 1])
    return q


def phone(source, out, holdout):
    root = pathlib.Path(source) / "data"
    for f in sorted(glob.glob(str(root / "*" / "**" / "*.csv"), recursive=True)):
        group = os.path.dirname(f)[len(str(root)) + 1:]
        if (group in PHONE_DEV) == holdout: continue
        rows = list(csv.DictReader(open(f, encoding="utf-8-sig")))

        def col(k):
            v = [json.loads(r[k]) if r[k] else None for r in rows]
            n = max(len(x) for x in v if x)
            a = np.array([x if x else [np.nan] * n for x in v], float)
            i = np.arange(len(a))
            for j in range(n):
                bad = np.isnan(a[:, j])
                if bad.any(): a[bad, j] = np.interp(i[bad], i[~bad], a[~bad, j])
            return a
        q, acc, gyro, grav = col("Orientation")[:, [3, 0, 1, 2]], col("TotalAcceleration"), col("Gyroscope"), col("Gravity")
        turns, start = [], None
        for i, r in enumerate(rows):
            if r["Status"] == "START": start = (i, r["Behavior"])
            if r["Status"] == "STOP": turns.append(dict(start=start[0] / 10, end=i / 10, right=start[1] == "right"))
        # the orientation of the phone, made exact with its own gravity vector: only the heading comes from the quaternion
        q /= np.linalg.norm(q, axis=1)[:, None]
        w, x, y, z = q.T
        R = np.stack([1 - 2 * (y * y + z * z), 2 * (x * y - w * z), 2 * (x * z + w * y), 2 * (x * y + w * z), 1 - 2 * (x * x + z * z),
                      2 * (y * z - w * x), 2 * (x * z - w * y), 2 * (y * z + w * x), 1 - 2 * (x * x + y * y)], -1).reshape(-1, 3, 3)
        up = grav / np.linalg.norm(grav, axis=1)[:, None]
        ex = R[:, 0] - up * (R[:, 0] * up).sum(1)[:, None]
        ex /= np.linalg.norm(ex, axis=1)[:, None]
        R = np.stack([ex, np.cross(up, ex), up], 1)
        # standing before and after, in the mean attitude of the ride
        mid = np.median(up, 0); mid /= np.linalg.norm(mid)
        e = R[0, 0] - mid * (R[0, 0] @ mid); e /= np.linalg.norm(e)
        rest = np.stack([e, np.cross(mid, e), mid])
        n = len(R)
        times = np.concatenate([[0, STILL], STILL + 1 + np.arange(n) / 10, STILL + 2 + n / 10 + np.array([0, 6])])
        Rs = np.concatenate([[rest, rest], R, [rest, rest]])
        q = quats(Rs)
        for i in range(1, len(q)):
            if q[i] @ q[i - 1] < 0: q[i] *= -1
        flat = lambda v, s: np.concatenate([[s, s], v, [s, s]])
        t = np.arange(0, times[-1], 1 / 104)
        inter = lambda v: np.stack([np.interp(t, times, v[:, j]) for j in range(v.shape[1])], 1)
        q = inter(q); q /= np.linalg.norm(q, axis=1)[:, None]
        a, w = inter(flat(acc, mid * G)), inter(flat(gyro, np.zeros(3)))
        rng = np.random.default_rng(n)
        a += rng.normal(0, .02, a.shape); w += rng.normal(0, .002, w.shape)
        records = []
        for side in range(2):                               # the same leg twice
            packets = []
            for k in range(0, len(t) - 3, 4):
                body = struct.pack("<HIBB", k // 4 & 0xFFFF, int((100 + t[k]) * 1000), 2 | 128, 4)
                for i in range(k, k + 4):
                    v = np.concatenate([np.round(q[i] * 16384).astype(int) & ~1, np.round(a[i] / (G * .000488)), np.round(w[i] / (RAD * .07))])
                    body += struct.pack("<10h", *np.clip(v, -32768, 32767).astype(int))
                packets.append((k + 3, body))
            records += radio(packets, 100 + t, side, np.random.default_rng([n, side]))
        begin = 100 + STILL + 1
        records += gps(100, 100 + times[-1], lambda s: begin <= s <= begin + n / 10, rng)
        for x in turns: x["start"] += begin; x["end"] += begin
        name = "phone_" + f[len(str(root)) + 1:-4].replace("/", "_")
        up = [reference_mount(records, 0, begin, begin + n / 10)] * 2
        save(out, name, records, dict(set="real", up=up, group=group.split("/")[1] + ("_sp" if name.endswith("_sp") else ""), turns=turns, other=[],
             holdout=holdout, assumed=["standing pose", "speed and height", "second boot = the same leg", "10 Hz filled up to 104 Hz"]))


def boots(source, out, holdout):
    import openpyxl
    book = openpyxl.load_workbook(pathlib.Path(source) / "run1.xlsx", read_only=True, data_only=True)

    def clock(s):
        h = str(s).strip().split(" ")[-1].replace(":", ".").split(".")
        return int(h[0]) * 3600 + int(h[1]) * 60 + int(h[2]) + float("0." + h[3])
    device = {}
    for r in list(book["Acceleration"].iter_rows(values_only=True))[1:]:
        if r[0]: device.setdefault(r[1], []).append([clock(r[0]), clock(r[2])] + [float(v) for v in r[3:9]])
    way = []
    for r in list(book["Garmin"].iter_rows(values_only=True))[1:]:
        if r[0]:
            h = str(r[0]).split("T")[1].rstrip("Z").split(":")
            way.append([int(h[0]) * 3600 + int(h[1]) * 60 + float(h[2])] + [float(v) for v in (r[1], r[2], r[3], r[6])])
    video = [(str(r[0])[0] == "R", clock(r[1])) for r in list(book["VideoTurns"].iter_rows(values_only=True))[1:] if r[0]]
    zero = way[0][0]
    records, lead = [], 100 + STILL
    # in a hip-wide stance the shins lean inwards, so the one that leans to the left on average is the right one
    for side, rows in zip([1, 0], device.values()):
        d = np.array(rows)
        d[:, 0] -= zero
        # the sensors ran 1.2 % slow: their steps on the clock of the receiver
        k = np.polyfit(d[:, 1], d[:, 0], 1)
        t = np.polyval(k, d[:, 1])
        t += np.percentile(d[:, 0] - t, 1)
        grid = np.arange(t[0], t[-1], 1 / HZ)
        v = np.stack([np.interp(grid, t, d[:, j]) for j in range(2, 8)], 1)
        count = int((STILL + grid[0]) * HZ)
        v = stand_first(v, STILL + grid[0], 2)
        times = lead + grid[0] + (np.arange(len(v)) - count) / HZ
        speed = np.interp(times, [lead + b[0] - zero for b in way], [b[4] for b in way], left=0)
        for part in boot(np.column_stack([times, v[:, :3] * G, v[:, 3:] * RAD]), np.ones(len(v)), speed < 1.2, np.zeros(len(v), bool), times, side,
                         np.random.default_rng(side)): records += part
    last = max(r[0] for r in records)
    for s in range(1, 9): records += [fix(100 + s + .3, 100 + s, way[0][1], way[0][2], 0, -1), height(100 + s + .1, way[0][3])]
    for a, b in zip(way, way[1:]):
        t = lead + b[0] - zero
        e, n = (b[2] - a[2]) * np.cos(b[1] * RAD), b[1] - a[1]
        if t + .3 < last: records += [fix(t + .3, t, b[1], b[2], b[4], np.degrees(np.arctan2(e, n)) % 360), height(t + .1, b[3])]
    up = [reference_mount(records, k, lead + 9, lead + 320, centred=True) for k in range(2)]
    save(out, "boots_1", records, dict(set="real", up=up, group="boots", other=[], holdout=False,
         turns=[dict(apex=lead + VIDEO + t, right=r, part=0 if i < len(video) // 2 else 1) for i, (r, t) in enumerate(video)],
         assumed=["standing extended from 2 s to 9 s with its own readings", "which sensor is left", "one constant start of the video"]))


def ski(source, out, holdout):
    first = None
    for run in [1, 2, 4, 6, 7, 9, 10]:
        if (run in SKI_DEV) == holdout and run != 1: continue
        with zipfile.ZipFile(pathlib.Path(source) / f"run{run}.zip") as z:
            d = np.loadtxt(io.TextIOWrapper(z.open(f"run{run}.txt")), delimiter=",", usecols=range(61))
        t = (d[:, 0] - d[0, 0]) / 1e6
        grid = np.arange(0, t[-1], 1 / HZ)
        # 711 Hz to 400 Hz: mean of two readings, then between the readings
        two, mid = (d[1:] + d[:-1]) / 2, (t[1:] + t[:-1]) / 2
        v = np.stack([np.interp(grid, mid, two[:, j]) for j in range(1, 61)], 1)
        # begins with the quietest 3 s of the first minute, sensor 6 works in every run
        shake = [v[s * HZ:(s + 3) * HZ, 39:42].std(0).max() for s in range(58)]
        quiet = int(np.argmin(shake))
        still = shake[quiet] < .3
        v = stand_first(v[quiet * HZ:], STILL, 3) if still else v
        n = len(v) // HZ
        moves = v[:n * HZ, 39:42].reshape(n, HZ, 3).std(1).max(1) > 1.5
        on = lambda s: bool(0 <= s - 100 < n and moves[max(0, int(s - 100) - 4):int(s - 100) + 1].mean() > .5)
        times = 100 + np.arange(len(v)) / HZ
        for pair in ([(0, 6), (1, 5)] if run != 2 else [(0, 6)]):
            records = []
            for side, b in enumerate(pair):
                rest = ~np.array([on(s) for s in range(100, 101 + n)])[np.minimum((times - 100).astype(int), n)]
                for part in boot(np.column_stack([times, v[:, 6 * b + 3:6 * b + 6], v[:, 6 * b:6 * b + 3]]), np.ones(len(v)), rest, np.zeros(len(v), bool),
                                 times, side, np.random.default_rng([run, side])): records += part
            going = [100 + s for s in range(n) if on(100 + s)]
            records += gps(100, times[-1], on, np.random.default_rng(run))
            # run 2 has no moment of standing: the sensors sat on the ski as in run 1
            up = [reference_mount(records, k, going[0], going[-1]) for k in range(2)] if still else first
            if first is None: first = up
            if run == 1 and holdout: continue
            save(out, f"ski_{run}_{pair[0]}{pair[1]}", records, dict(set="real", up=up, group="ski" if run != 2 else "ski_stuck",
                 turns=[], other=[], holdout=holdout, assumed=["speed and height", "both boots = two sensors of the same ski",
                 "standing extended from 3 s to 12 s with its own readings" if still else "mounting from run 1"]))


if __name__ == "__main__":
    p = argparse.ArgumentParser()
    p.add_argument("kind", choices=["phone", "boots", "ski"]); p.add_argument("source"); p.add_argument("folder")
    p.add_argument("--holdout", action="store_true")
    a = p.parse_args()
    dict(phone=phone, boots=boots, ski=ski)[a.kind](a.source, a.folder, a.holdout)

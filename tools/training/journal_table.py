"""Turns an exported raw data journal into a table for training. How to use it: README.md.

python3 journal_table.py <alto-journal-....sqlite> <output folder> --rider NAME [--marks marks.csv --recording N --film S --app S --until S]

Writes one <recording>.npz for each recording and manifest.json. Never writes a position: the table holds the sensors, not where somebody was.
Nothing is filled in. A value that did not arrive is missing, and `usable` says so.
"""
import argparse, csv, hashlib, json, math, plistlib, sqlite3, struct, sys
from contextlib import closing
from pathlib import Path
import numpy as np

SIDES = ("left", "right")
HZ = 104
PACKET = 88
ACC, GYRO = 0.488e-3 * 9.80665, 0.070 * math.pi / 180      # as MosProtocol.decodeImu
FULL = 32767                                                # the largest reading: the true value may have been larger
NEAR = 0.6 / HZ                                             # a reading belongs to a step of the grid if it is at most this far away
SPAN = 1.0                                                  # s of the window that `usable` looks at
SHARE = 0.9                                                 # of it must be there on both sides


def rows_of(payload):
    """The packets of one record as (side, packet, arrival). RawPack.swift describes the packed form."""
    for row in plistlib.loads(payload):
        pack = row.get("pack")
        if pack is None:
            if isinstance(row.get("packet"), bytes): yield row.get("side"), row["packet"], row.get("arrival")
        elif pack.get("side") in SIDES:
            data, times = pack["rows"], pack.get("arrivals") or b""
            n = len(data) // PACKET
            if len(data) % PACKET or len(times) != 8 * n: raise ValueError("a pack that does not add up")
            for i, t in enumerate(struct.unpack(f"<{n}d", times)):
                yield pack["side"], data[i * PACKET:(i + 1) * PACKET], None if math.isnan(t) else t


def recordings(path):
    """All recordings with boot sensors, in order: packets, pauses, sensors."""
    path = Path(path).resolve(strict=True)
    if any(Path(f"{path}{s}").exists() for s in ("-wal", "-shm", "-journal")):
        raise ValueError("This is a journal in use. Take the file that the app exports.")
    found, open_, unreadable = [], None, 0
    with closing(sqlite3.connect(f"{path.as_uri()}?mode=ro&immutable=1", uri=True)) as db:
        for kind, payload in db.execute("SELECT kind, payload FROM log ORDER BY id"):
            if kind in ("boots", "phone", "end"):
                open_ = None
                if kind == "boots":
                    open_ = dict(start=plistlib.loads(payload)[0].isoformat(), packets={s: [] for s in SIDES}, sensors=[])
                    found.append(open_)
            elif open_ is not None and kind in ("raw", "data"):
                try: rows = list(rows_of(payload))
                except Exception: unreadable += 1; continue
                for side, packet, arrival in rows:
                    if side in SIDES and len(packet) == PACKET and packet[7] == 4: open_["packets"][side].append((packet, arrival))
                if kind == "data":
                    for row in plistlib.loads(payload):
                        if row.get("sensors"): open_["sensors"] = row["sensors"]
    return found, unreadable


def readings(packets):
    """Every reading of one boot on the clock of the app. The clock of the sensor is laid under the quickest packets: a packet can be late
    but never early. Its drift is measured in pieces of a minute. Returns None without arrival times."""
    keep = [(p, a) for p, a in packets if a is not None]
    if not keep: return None
    raw = np.frombuffer(b"".join(p for p, _ in keep), np.uint8).reshape(-1, PACKET)
    arrival = np.array([a for _, a in keep])
    seq = raw[:, 0:2].copy().view("<u2")[:, 0].astype(int)
    stamp = raw[:, 2:6].copy().view("<u4")[:, 0] / 1000.0
    flags = raw[:, 6]
    values = raw[:, 8:].copy().view("<i2").reshape(-1, 4, 10)
    lag = arrival - stamp
    offset = np.empty(len(lag))
    # a sensor that starts again or gets the time anew jumps: never one line across it
    cuts = np.flatnonzero(np.abs(np.diff(lag)) > 1) + 1
    for part in np.split(np.arange(len(lag)), cuts):
        piece = ((arrival[part] - arrival[part[0]]) // 60).astype(int)
        for k in np.unique(piece): offset[part[piece == k]] = lag[part[piece == k]].min()
    step = np.where(flags & 8, 0.1, np.where(flags & 128, 1 / HZ, 2 * 4808e-6))
    t = (stamp + offset)[:, None] + np.arange(4) * step[:, None]
    gaps = np.diff(seq) % 65536
    v = values.reshape(-1, 10).astype(np.float32)
    clipped = (np.abs(values[:, :, 4:]) >= FULL).any(2).ravel()
    v[:, :4] /= 16384; v[:, 4:7] *= ACC; v[:, 7:] *= GYRO
    per = lambda x: np.repeat(x, 4)
    return dict(t=t.ravel(), v=v, clipped=clipped, learned=per(flags & 2 > 0), slow=per(flags & 8 > 0),
                lost=int((gaps[(gaps > 1) & (gaps < 256)] - 1).sum()))


def grid(both):
    """Both boots on one time axis. A step without a reading near it stays empty (NaN)."""
    begin, end = min(b["t"].min() for b in both), max(b["t"].max() for b in both)
    t = np.arange(begin, end, 1 / HZ)
    x = np.full((len(t), 2, 10), np.nan, np.float32)
    good = np.zeros((len(t), 2), bool)
    for s, b in enumerate(both):
        order = np.argsort(b["t"], kind="stable")
        times = b["t"][order]
        i = np.clip(np.searchsorted(times, t), 1, len(times) - 1)
        i -= t - times[i - 1] < times[i] - t
        near = np.abs(times[i] - t) <= NEAR
        i = order[i]
        x[near, s] = b["v"][i[near]]
        good[:, s] = near & b["learned"][i] & ~b["slow"][i] & ~b["clipped"][i]
    n = int(SPAN * HZ)
    total = np.concatenate([[0], np.cumsum(good.all(1))])
    first = np.maximum(np.arange(len(t)) + 1 - n, 0)
    # only what lies behind, as in the app: a model must not see the future
    usable = total[1:] - total[first] >= SHARE * n
    return t, x, good, usable


def labels(t, marks, film, app, until):
    """1 turn to the left, 2 to the right, 0 no turn, -1 unknown. A turn goes from its mark to the next one. Before the first mark, after
    `until` and after a mark that the film does not show nothing is known, and it is not guessed that nobody turned there."""
    y = np.full(len(t), -1, np.int8)
    at = [(s - film + app, side) for s, side in marks]
    for (a, side), (b, _) in zip(at, at[1:] + [(until - film + app, None)]):
        if side != "?": y[(t >= a) & (t < b)] = {"L": 1, "R": 2, "-": 0}[side]
    return y


def read_marks(path):
    with open(path, newline="") as f: rows = [(float(r["film_s"]), r["side"].strip().upper()) for r in csv.DictReader(f)]
    if not rows or any(b[0] <= a[0] for a, b in zip(rows, rows[1:])): raise ValueError("The marks must be in the order of the film.")
    if any(s not in ("L", "R", "-", "?") for _, s in rows): raise ValueError("A side is L, R, - (no turn) or ?.")
    return rows


def main(args=None):
    p = argparse.ArgumentParser()
    p.add_argument("journal"); p.add_argument("out"); p.add_argument("--rider", required=True)
    p.add_argument("--marks"); p.add_argument("--recording", type=int)
    for name in ("--film", "--app", "--until"): p.add_argument(name, type=float)
    a = p.parse_args(args)
    if a.marks and None in (a.recording, a.film, a.app, a.until): sys.exit("--marks needs --recording, --film, --app and --until")
    try:
        marks = read_marks(a.marks) if a.marks else None
        found, unreadable = recordings(a.journal)
        out = Path(a.out); out.mkdir(parents=True, exist_ok=True)
        table = dict(schema="alto-training-1", domain="real_measured", rider=a.rider, unreadable_records=unreadable, hz=HZ,
                     journal_sha256=hashlib.sha256(Path(a.journal).read_bytes()).hexdigest(), recordings=[])
        for n, r in enumerate(found, 1):
            both = [readings(r["packets"][s]) for s in SIDES]
            entry = dict(recording=n, start=r["start"], day=r["start"][:10],
                         sensors=[{k: s.get(k) for k in ("side", "firmware", "rate")} for s in r["sensors"]])
            table["recordings"].append(entry)
            if None in both: entry["left_out"] = "one boot sent nothing, or the arrival times are missing"; continue
            t, x, good, usable = grid(both)
            y = np.full(len(t), -1, np.int8)
            if marks and a.recording == n: y = labels(t, marks, a.film, a.app, a.until)
            np.savez_compressed(out / f"{n:03d}.npz", t=t, x=x, good=good, usable=usable, y=y)
            entry.update(seconds=round(len(t) / HZ, 1), usable_share=round(float(usable.mean()), 4), labelled_seconds=round(float((y >= 0).sum()) / HZ, 1),
                         lost_packets={s: b["lost"] for s, b in zip(SIDES, both)}, clipped={s: int(b["clipped"].sum()) for s, b in zip(SIDES, both)})
        if marks and not 1 <= a.recording <= len(found): raise ValueError(f"There is no recording {a.recording}, only {len(found)}.")
        (out / "manifest.json").write_text(json.dumps(table, indent=2))
        print(json.dumps(table["recordings"], indent=2))
    except (OSError, ValueError, KeyError, sqlite3.Error) as e: sys.exit(f"Not converted: {e}")


if __name__ == "__main__": main()

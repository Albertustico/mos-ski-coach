"""File format and radio model shared by simulate.py and convert_real.py. See README.md."""
import copy, json, pathlib, struct, subprocess, tempfile
import numpy as np

HERE = pathlib.Path(__file__).resolve().parent
FIRMWARE = HERE.parents[2] / "firmware" / "mos_fw"
G, HZ = 9.80665, 400
_fuse = None


def fuse(rows):
    """400 Hz rows of one boot through the unchanged fusion headers of the firmware: [(index of the last step, packet)]."""
    global _fuse
    if _fuse is None:
        _fuse = pathlib.Path(tempfile.mkdtemp()) / "fuse"
        subprocess.run(["g++", "-std=c++17", "-O2", f"-I{FIRMWARE}", str(HERE / "fuse.cpp"), "-o", str(_fuse)], check=True)
    out = subprocess.run([str(_fuse)], input=rows.astype("<f8").tobytes(), stdout=subprocess.PIPE, check=True).stdout
    return [(int(np.frombuffer(out, "<f8", 1, o)[0]), out[o + 8:o + 96]) for o in range(0, len(out), 96)]


def stand_first(v, seconds, still):
    """400 Hz rows with their own readings of the first `still` s of standing repeated in front, to and fro, for `seconds`."""
    rest = v[int(.1 * HZ):int((still - .1) * HZ)]
    loop = np.concatenate([rest, rest[::-1]])
    n = int(seconds * HZ)
    return np.concatenate([np.tile(loop, (n // len(loop) + 1, 1))[-n:], v])


def later(mask, seconds, before=False):
    """A state that the app knows only some seconds later."""
    n = int(seconds * HZ)
    return np.concatenate([np.full(n, before), mask])[:len(mask)]


def boot(rows, ok, standing, lift, times, side, rng, delay=(.002, .032)):
    """All packets of one boot (rows: its clock, acceleration, gyroscope), twice: with the commands of the app up to 0aa8d76, which lets the sensor learn its offset generously
    ("lift mode") only on the lift, and as kinds 4 and 5 with those of the app since then, which also does it while the rider stands."""
    out = []
    for kind, mode in ((side, later(lift, 31)), (side + 4, later(lift, 31) | later(standing, 1.5, True))):
        out.append(radio(fuse(np.column_stack([rows, ok + 2 * mode])), times, kind, copy.deepcopy(rng), delay))
    rng.random(len(out[0]) + 1)
    return out


def radio(packets, times, side, rng, delay=(.002, .032)):
    """Packets arrive in order, 2 to 32 ms after their last reading."""
    free, out = 0.0, []
    for last, p in packets:
        free = max(free, times[last] + rng.uniform(*delay))
        out.append((free, side, p))
    return out


def fix(arrival, t, lat, lon, speed, course):
    return (arrival, 2, struct.pack("<6d", t, lat, lon, speed, course, 5.0))


def height(t, alt):
    return (t, 3, struct.pack("<2d", t, alt))


def reference_mount(records, side, t0, t1, centred=False):
    """The mounting of one boot from the whole ride, as good as the data can tell it, rows = axes of the boot in the sensor.
    Up: gravity while standing at the start. Left: where the shaft leans when the ride goes to the right, by regression.
    For playing a ride with a known mounting, so that the search for turns can be judged apart from the calibration.
    centred: up is the mean of the ride instead, for sensors that did not sit on a boot and leaned differently while standing."""
    raw = np.frombuffer(b"".join(p for _, k, p in records if k == side + (4 if any(r[1] == 4 for r in records) else 0)), np.uint8).reshape(-1, 88)
    t = raw[:, 2:6].copy().view("<u4")[:, 0] / 1000
    v = raw[:, 8:].copy().view("<i2").reshape(-1, 4, 10).mean(1)       # one packet
    q, a, w = v[:, :4] / 16384, v[:, 4:7], np.radians(v[:, 7:] * .07)
    still = (t > t[0] + 1) & (t < t[0] + 8)
    z = a[still].mean(0); z /= np.linalg.norm(z); w = w - w[still].mean(0)
    qw, x, y, zq = (q / np.linalg.norm(q, axis=1)[:, None]).T
    up = np.stack([2 * (x * zq - qw * y), 2 * (y * zq + qw * x), 1 - 2 * (x * x + y * y)], 1)
    m = (t >= t0) & (t <= t1)
    kernel = np.ones(7) / 7
    if centred: z = up[m].mean(0); z /= np.linalg.norm(z)
    right = np.convolve(-(w * up).sum(1), kernel, "same")[m]
    lean = up[m] - np.outer(up[m] @ z, z)
    left = ((lean - lean.mean(0)) * (right - right.mean())[:, None]).mean(0)
    left /= np.linalg.norm(left)
    return np.stack([np.cross(left, z), left, z]).tolist()


def save(folder, name, records, labels):
    folder = pathlib.Path(folder)
    folder.mkdir(parents=True, exist_ok=True)
    records = sorted(records, key=lambda r: r[0])
    (folder / f"{name}.bench").write_bytes(b"".join(struct.pack("<dB", t, kind) + body for t, kind, body in records))
    (folder / f"{name}.json").write_text(json.dumps(labels))
    print(f"{name}: {len(labels['turns'])} turns, {records[-1][0] - records[0][0]:.0f} s")

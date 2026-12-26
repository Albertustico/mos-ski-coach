"""The rides of simulate.py with radio delays as they were measured, instead of the even 2 to 32 ms of common.py.

Usage: python3 radio_trace.py <folder> <left.bin> <right.bin> [--seed 61000] [--times 1]

The recordings are run_006_L.bin and run_006_R.bin of github.com/danielLutziger/ski-data-project (Apache-2.0, folder lab/data): two sensors
with an ESP32 sending to one iPhone for 100 s, every packet with the clock of the sensor and the time at which the phone got it. They
are not part of this repository. Only the delays are taken from them, no motion and no code. Writes <folder>/even and <folder>/measured, the same rides twice.

What it is not: our sensor sends 26 packets a second and not 10, with another chip and firmware, and 100 s say nothing about rare events. The
smallest delay cannot be known from such a recording, it is set to 2 ms. `--times 2` doubles every delay beyond it.
"""
import argparse, pathlib, struct
import numpy as np
import common, simulate


def delays(path):
    """(send time in s, delay in s beyond the smallest) of every packet of one recording."""
    b, o, out = pathlib.Path(path).read_bytes(), 24, []
    assert b[:4] == b"SKIR" and b[4] == 1, "only the first version of the format"
    while o + 10 <= len(b):
        n, got = struct.unpack_from("<HQ", b, o)
        o += 10
        if o + n > len(b): break
        rows = (n - 4) // 42
        if rows: out.append((struct.unpack_from("<I", b, o + 4 + 42 * (rows - 1))[0], got))
        o += n
    t, got = np.array(out, float).T / 1000
    d = got - t
    return t - t[0], d - d.min()


def main(folder, files, seed, times):
    even, trace = common.radio, [delays(f) for f in files]
    length = min(t[-1] for t, _ in trace)

    def measured(packets, at, side, rng, delay=None):
        t, d = trace[side % 4]
        free, out = 0.0, []
        for last, p in packets:
            free = max(free, at[last] + .002 + times * np.interp(at[last] % length, t, d))       # both sides at the same moment of the recording
            out.append((free, side, p))
        return out

    for name, radio in (("even", even), ("measured", measured)):
        common.radio = radio
        k = 0
        for style in simulate.STYLES:
            for take in range(2):
                k += 1
                r = simulate.Ride(seed + k)
                r.stand(9); r.glide(3, style); r.ski(style, 24 if simulate.STYLES[style]["T"] < 4 else 16, right=take == 0); r.stand(6, slope=0)
                r.fuse(f"{style}_{take + 1}", pathlib.Path(folder) / name, style)


if __name__ == "__main__":
    p = argparse.ArgumentParser()
    p.add_argument("folder"); p.add_argument("files", nargs=2); p.add_argument("--seed", type=int, default=61000); p.add_argument("--times", type=float, default=1)
    a = p.parse_args()
    main(a.folder, a.files, a.seed, a.times)

"""Turns the modelled boot traces of R126 (simulation/output/replay_fixtures) into the packets the sensors would send.

SYNTHETIC: roll trajectories with noise and injected faults, not a recording and no ski physics.
Usage: python3 make.py <replay_fixtures folder> [--archived-sign]

- The archive pushes the boot outwards in a turn (+y, left, in a right turn). The centripetal force points inwards,
  so the modelled lateral acceleration is turned round here. --archived-sign keeps it as delivered.
- Before the turn: 2 s level. After it: the start of the mirrored turn, so that the edge change can be seen.
- Clock offset, mounting error, noise and loss are those of the archive. The radio delay (2-32 ms) is assumed.
"""
import json, pathlib, subprocess, sys, tempfile
import numpy as np

HERE = pathlib.Path(__file__).resolve().parent
FIRMWARE = HERE.parents[4] / "firmware" / "mos_fw"
FAULTS = ["clean", "mount", "clock", "loss", "vibration", "mixed"]
G, HZ, LEAD = 9.80665, 400, 800


def turned(roll, acc, shape):
    """acc with the lateral acceleration reversed. Least squares for its size and the mounting error of this boot."""
    ang = np.deg2rad(roll)
    ay = acc[:, 1] * np.cos(ang) - acc[:, 2] * np.sin(ang)          # level frame, still with the mounting error
    k = np.linalg.lstsq(np.stack([shape, np.ones_like(shape)], 1), ay, rcond=None)[0]
    bias = np.arcsin(np.clip(k[1] / G, -1, 1))
    pull = k[0] * shape
    out = acc.copy()
    out[:, 1] -= 2 * np.cos(ang + bias) * pull
    out[:, 2] += 2 * np.sin(ang + bias) * pull
    return out


def main(folder, archived):
    exe = pathlib.Path(tempfile.mkdtemp()) / "replay"
    subprocess.run(["g++", "-std=c++17", "-O2", f"-I{FIRMWARE}", str(HERE / "firmware_replay.cpp"), "-o", str(exe)], check=True)
    index, blob = [], bytearray()
    for f in sorted(folder.glob("*.npz"), key=lambda p: [int(x) for x in p.stem.replace("run", "").split("_turn")]):
        z = np.load(f, allow_pickle=False)
        run, turn, n = int(z["run_id"]), int(z["turn_id"]), len(z["time_s"])
        roll, acc, gyro, valid = z["true_roll_deg"], z["accel_m_s2"], z["gyro_rad_s"], z["valid"]
        offset = z["sensor_time_s"][0]
        shape = np.sin(np.pi * np.arange(n) / n) ** 1.5
        rng = np.random.default_rng([126, run, turn])
        after = int(0.4 * n) + 80
        rows = []
        for b in range(2):
            fixed = [acc[:, k] if archived else turned(roll[:, k], acc[:, k], shape) for k in range(2)]
            mirror = np.array([1, -1, 1])
            still = fixed[b][:4].mean(0) + rng.normal(0, .04, (LEAD, 3))
            a = np.concatenate([still, fixed[b], fixed[1 - b][:after] * mirror])
            w = np.concatenate([rng.normal(0, .003, (LEAD, 3)), gyro[:, b], gyro[:after, 1 - b] * np.array([-1, 1, 1])])
            ok = np.concatenate([np.ones(LEAD, bool), valid[:, b], valid[:after, 1 - b]])
            t = 100 + np.arange(len(a)) / HZ
            data = np.column_stack([t + offset[b], a, w, ok]).astype("<f8").tobytes()
            out = subprocess.run([str(exe)], input=data, stdout=subprocess.PIPE, check=True).stdout
            free = 0.0
            for o in range(0, len(out), 96):
                last = int(np.frombuffer(out, "<f8", 1, o)[0])
                free = max(free, t[last] + rng.uniform(.002, .032))
                rows.append((free, b, out[o + 8:o + 96]))
        rows.sort(key=lambda r: r[0])
        start = len(blob)
        for arrival, b, packet in rows:
            blob += np.array([arrival], "<f8").tobytes() + bytes([b]) + packet
        right = bool(roll[:, 0].sum() + roll[:, 1].sum() > 0)
        outside = np.abs(roll[:, 0 if right else 1])
        index.append(dict(run=run, turn=turn, fault=FAULTS[(run // 240) % 6], offset=start, packets=len(rows), start=100 + LEAD / HZ,
                          duration=n / HZ, right=right, maxEdge=round(float(outside.max()), 3),
                          maxMean=round(float(np.abs(roll.mean(1)).max()), 3), clockOffset=round(float(offset[1] - offset[0]), 5)))
    (HERE / "replay.bin").write_bytes(blob)
    (HERE / "replay.json").write_text("[\n" + ",\n".join(json.dumps(r) for r in index) + "\n]\n")
    print(len(index), "traces,", len(blob), "bytes")


main(pathlib.Path(sys.argv[1]), "--archived-sign" in sys.argv)

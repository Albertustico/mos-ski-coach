import json, math, plistlib, sqlite3, struct, tempfile, unittest
from datetime import datetime
from pathlib import Path
import numpy as np
import journal_table as j

FIXTURE = Path(__file__).resolve().parents[2] / "ios/Packages/MosKit/Fixtures/journal/piste-2.9.sqlite"
TURN = 0.4      # Hz


def packet(seq, stamp, roll, flags=2 | 128, acc=2049):
    """Four readings of a boot that rolls about its x axis."""
    out = struct.pack("<HIBB", seq % 65536, round(stamp * 1000), flags, 4)
    for i in range(4):
        half = math.radians(roll(stamp + i / j.HZ)) / 2
        out += struct.pack("<10h", round(math.cos(half) * 16384), round(math.sin(half) * 16384), 0, 0, 0, 0, acc, 0, 0, 0)
    return out


class Tests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.dir = Path(self.temp.name)
        self.file = self.dir / "alto-journal-1.sqlite"

    def tearDown(self): self.temp.cleanup()

    def journal(self, rows, packed=True, extra=()):
        """rows: (side, packet, arrival). As RunJournal.swift writes them, 50 to a record."""
        records = [("boots", plistlib.dumps([datetime(2027, 2, 1, 9)], fmt=plistlib.FMT_BINARY)), *extra]
        for k in range(0, len(rows), 50):
            part, out = rows[k:k + 50], []
            for side in j.SIDES:
                own = [r for r in part if r[0] == side]
                if packed and own:
                    out.append(dict(pack=dict(side=side, rows=b"".join(r[1] for r in own), arrivals=b"".join(struct.pack("<d", r[2]) for r in own))))
                elif own: out += [dict(side=side, packet=r[1], arrival=r[2]) for r in own]
            records.append(("raw", plistlib.dumps(out, fmt=plistlib.FMT_BINARY)))
        records.append(("end", b"\1"))
        with sqlite3.connect(self.file) as db:
            db.execute("CREATE TABLE log(id INTEGER PRIMARY KEY, kind TEXT, payload BLOB)")
            db.executemany("INSERT INTO log(kind, payload) VALUES (?, ?)", records)
        db.close()

    def ride(self, seconds=30, lose=lambda side, n: False, offsets=(500, -20), drift=(0, 0), **more):
        """Both boots roll alike. Their clocks start anywhere and may run wrong, packets take 5 to 35 ms."""
        rng, rows = np.random.default_rng(3), []
        for side, zero, wrong in zip(j.SIDES, offsets, drift):
            for n in range(int(seconds * 26)):
                t = 100 + n * 4 / j.HZ
                if lose(side, n): continue
                own = lambda s, t=t, begin=(t + 1000 + zero) * (1 + wrong): t + (s - begin)
                stamp = (t + 1000 + zero) * (1 + wrong)
                rows.append((side, packet(n, stamp, lambda s: self.roll(own(s)), **more), t + .03 + rng.uniform(.005, .035)))
        return sorted(rows, key=lambda r: r[2])

    @staticmethod
    def roll(t): return 40 * math.sin(2 * math.pi * TURN * t)

    def convert(self, *more):
        j.main([str(self.file), str(self.dir / "out"), "--rider", "a", *more])
        return json.loads((self.dir / "out/manifest.json").read_text()), np.load(self.dir / "out/001.npz")

    def test_both_boots_are_on_one_clock(self):
        self.journal(self.ride(seconds=200, drift=(0, 1e-4)))
        _, z = self.convert()
        roll = 2 * np.degrees(np.arctan2(z["x"][:, :, 1], z["x"][:, :, 0]))
        both = ~np.isnan(roll).any(1)
        self.assertGreater(both.mean(), .99)
        # 40 degrees at 0.4 Hz are 100 degrees/s: 2 degrees are 20 ms
        self.assertLess(np.sqrt(np.mean((roll[both, 0] - roll[both, 1]) ** 2)), 2)

    def test_packed_and_single_rows_give_the_same_table(self):
        rows = self.ride()
        self.journal(rows); a = {k: v for k, v in self.convert()[1].items()}
        self.file.unlink(); self.journal(rows, packed=False); b = self.convert()[1]
        for k in a: np.testing.assert_array_equal(a[k], b[k])

    def test_lost_packets_stay_empty_and_are_counted(self):
        self.journal(self.ride(lose=lambda side, n: side == "left" and 300 <= n < 340))
        m, z = self.convert()
        self.assertEqual(m["recordings"][0]["lost_packets"], dict(left=40, right=0))
        hole = (z["t"] > z["t"][0] + 11.7) & (z["t"] < z["t"][0] + 12.9)
        self.assertTrue(np.isnan(z["x"][hole, 0]).all())
        self.assertFalse(np.isnan(z["x"][hole, 1]).any())
        self.assertFalse(z["usable"][hole].any())

    def test_a_clipped_or_unlearned_reading_is_kept_but_not_good(self):
        self.journal(self.ride(acc=32767)); m, z = self.convert()
        self.assertFalse(z["good"].any())
        self.assertGreater(m["recordings"][0]["clipped"]["left"], 0)
        self.file.unlink(); self.journal(self.ride(flags=128))
        self.assertFalse(self.convert()[1]["good"].any())

    def test_a_restarted_sensor_does_not_bend_the_clock(self):
        rows = self.ride(seconds=20)
        again = [(s, p[:2] + struct.pack("<I", struct.unpack_from("<I", p, 2)[0] % 7000) + p[6:] if s == "left" and a > 110 else p, a) for s, p, a in rows]
        self.journal(rows); t = self.convert()[1]["t"]
        self.file.unlink(); self.journal(again); z = self.convert()[1]
        self.assertAlmostEqual(t[-1], z["t"][-1], delta=.1)
        self.assertGreater((~np.isnan(z["x"][:, 0, 0])).mean(), .98)

    def test_usable_looks_only_back(self):
        t = np.arange(100, 110, 1 / j.HZ)
        both = [dict(t=t[t < end], v=np.ones(((t < end).sum(), 10), np.float32), clipped=np.zeros((t < end).sum(), bool),
                     learned=np.ones((t < end).sum(), bool), slow=np.zeros((t < end).sum(), bool)) for end in (105, 110)]
        _, _, _, long = j.grid(both)
        _, _, _, short = j.grid([{k: v[both[1]["t"] < 107] for k, v in both[1].items()} if i else both[0] for i in (0, 1)])
        np.testing.assert_array_equal(long[:len(short)], short)

    def test_marks_become_labels_and_the_rest_is_unknown(self):
        self.journal(self.ride())
        marks = self.dir / "marks.csv"
        marks.write_text("film_s,side\n20,L\n21.5,R\n23,?\n24,-\n")
        begin = self.convert()[1]["t"][0]
        # 12 s of the film are 2 s after the beginning
        _, z = self.convert("--marks", str(marks), "--recording", "1", "--film", "12", "--app", str(begin + 2), "--until", "26")
        at = lambda s: z["y"][np.searchsorted(z["t"], begin + s)]
        self.assertEqual([at(s) for s in (9, 10.5, 12, 13.5, 15, 17)], [-1, 1, 2, -1, 0, -1])

    def test_the_position_is_never_in_the_table(self):
        point = plistlib.dumps([dict(point=dict(t=101.0, lat=47.123456, lon=12.654321))], fmt=plistlib.FMT_BINARY)
        self.journal(self.ride(), extra=[("data", point)])
        m, z = self.convert()
        self.assertEqual(set(z.files), {"t", "x", "good", "usable", "y"})
        self.assertNotIn("47.12", json.dumps(m))

    def test_a_journal_without_arrival_times_is_left_out(self):
        j.main([str(FIXTURE), str(self.dir / "old"), "--rider", "a"])
        m = json.loads((self.dir / "old/manifest.json").read_text())
        self.assertTrue(m["recordings"] and all("left_out" in r for r in m["recordings"]))

    def test_a_journal_in_use_is_refused(self):
        self.journal(self.ride(seconds=2)); Path(f"{self.file}-wal").write_bytes(b"")
        with self.assertRaises(SystemExit): self.convert()


if __name__ == "__main__": unittest.main()

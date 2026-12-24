import itertools, json, random, tempfile, unittest
from pathlib import Path
from film_check import compare, pair, read_export, read_marks, report


def ride(n=10, step=1.0): return [(i * step, "LR"[i % 2]) for i in range(n)]
def app(marks, rated=True): return [(t, s, rated) for t, s in marks]
def check(turns, marks, tolerance=.3): return compare(turns, marks, 0, 0, tolerance)


class Tests(unittest.TestCase):
    def test_equal(self):
        r = check(app(ride()), ride())
        self.assertEqual((r["hits"], r["missed"], r["false"], r["recall"], r["precision"]), (10, 0, 0, 1, 1))

    def test_the_same_number_can_be_all_wrong(self):
        r = check([(t, "R" if s == "L" else "L", True) for t, s in ride()], ride())
        self.assertEqual((r["turns"], r["marks"]), (10, 10))
        self.assertEqual((r["hits"], r["recall"], r["precision"], r["wrong_side"]), (0, 0, 0, 10))

    def test_missed_and_false_do_not_cancel(self):
        turns = [t for t in app(ride()) if t[0] != 4] + [(6.5, "L", True)]
        r = check(turns, ride())
        self.assertEqual((r["turns"], r["hits"], r["missed"], r["false"], r["wrong_side"]), (10, 9, 1, 1, 0))

    def test_one_turn_is_no_hit_for_two_marks(self):
        r = check([(1, "L", True)], [(.9, "L"), (1.1, "L")])
        self.assertEqual((r["hits"], r["missed"], r["false"]), (1, 1, 0))
        r = check([(.9, "L", True), (1.1, "L", True)], [(1, "L")])
        self.assertEqual((r["hits"], r["missed"], r["false"]), (1, 0, 1))

    def test_unknown_marks_are_counted_apart(self):
        marks = ride(); marks[3] = (3, "?")
        r = check(app(ride()), marks)
        self.assertEqual((r["marks"], r["unknown_marks"], r["hits"], r["undecided"], r["false"], r["precision"]), (9, 1, 9, 1, 0, 1))

    def test_a_shift_is_shown_and_not_removed(self):
        r = check([(t + .2, s, True) for t, s in ride()], ride())
        self.assertAlmostEqual(r["late"], .2); self.assertEqual(r["hits"], 10)
        self.assertEqual(check([(t + .4, s, True) for t, s in ride()], ride())["hits"], 0)

    def test_clocks(self):
        r = compare([(t - 12, s, True) for t, s in ride()], ride(), film=12, app=0, tolerance=.05)
        self.assertEqual(r["hits"], 10)

    def test_start_without_rating(self):
        r = check([(t, s, t >= 4) for t, s in ride()], ride())
        self.assertEqual((r["hits"], r["rated"], r["first_rated"], r["marks_after"], r["rated_after"]), (10, 6, 4, 6, 6))

    def test_outside_the_film(self):
        self.assertEqual(check(app(ride(20)), ride(10))["false"], 0)

    def test_no_turns(self):
        r = check([], ride())
        self.assertEqual((r["recall"], r["precision"], r["late"]), (0, None, None)); self.assertIn("precision -", report(r, .3))

    def test_pairs_against_all_possibilities(self):
        rng = random.Random(76)
        for _ in range(300):
            a = sorted(rng.uniform(0, 3) for _ in range(rng.randint(0, 5))); b = sorted(rng.uniform(0, 3) for _ in range(rng.randint(0, 5)))
            best = (0, 0.0)
            for n in range(1, min(len(a), len(b)) + 1):
                for x in itertools.combinations(range(len(a)), n):
                    for y in itertools.permutations(range(len(b)), n):
                        d = [abs(a[i] - b[j]) for i, j in zip(x, y)]
                        if max(d) <= .5: best = max(best, (n, -sum(d)))
            got = pair(a, b, .5)
            self.assertEqual(len(got), best[0]); self.assertAlmostEqual(-sum(abs(a[i] - b[j]) for i, j in got), best[1])
            self.assertEqual(len({i for i, _ in got}), len(got)); self.assertEqual(len({j for _, j in got}), len(got))

    def test_files(self):
        with tempfile.TemporaryDirectory() as d:
            e, m = Path(d) / "run.json", Path(d) / "marks.csv"
            data = {"version": 2, "summary": {"start": 100.0}, "turns": [{"start": 101.0, "isRight": True, "reliable": True}, {"start": 102.0, "isRight": False}]}
            e.write_text(json.dumps(data)); self.assertEqual(read_export(e), [(1.0, "R", True), (2.0, "L", False)])
            for wrong in ({"scope": {"kind": "part"}}, {"summary": {"start": 1.0, "phone": {}}}, {"turns": [{"start": None, "isRight": True}]}):
                e.write_text(json.dumps(data | wrong))
                with self.assertRaises(ValueError): read_export(e)
            m.write_text("film_s,side\n2.5,r\n1,?\n"); self.assertEqual(read_marks(m), [(1, "?"), (2.5, "R")])
            for wrong in ("film_s,side\n1,X\n", "film_s,side\nnan,L\n", "time,side\n1,L\n", "film_s,side\n"):
                m.write_text(wrong)
                with self.assertRaises(ValueError): read_marks(m)


if __name__ == "__main__": unittest.main()

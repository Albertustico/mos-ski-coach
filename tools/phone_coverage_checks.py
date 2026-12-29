"""Read-only checks on bundled map features and in-memory damaged copies."""
import unittest
from pathlib import Path
from phone_coverage import ASSETS, FILES, check_digest, probe, tile_id

SKI = Path("Maps") / FILES["ski"]
CENTRE = (47.46717, 12.24012)  # ski_index_at, SkiWelt Wilder Kaiser - Brixental


class OfflineCoverage(unittest.TestCase):
    def test_quadrants(self):
        self.assertEqual([tile_id(lat, lon, 1) for lat, lon in
                          [(10, -5), (-10, -5), (-10, 5), (10, 5)]], [1, 2, 3, 4])

    def test_skiwelt_native_zooms(self):
        for role, expected in [('base', {'roads'}), ('ski', {'runs', 'lifts'}), ('contours', {'contours'})]:
            with self.subTest(role=role):
                raw = (ASSETS/'Maps'/FILES[role]).read_bytes()
                _, _, hits = probe(raw, expected, [(*CENTRE, z) for z in [11, 12, 14]])
                self.assertEqual(hits, [expected]*3)

    def test_wrong_role(self):
        with self.assertRaisesRegex(ValueError, 'missing metadata'):
            probe((ASSETS/SKI).read_bytes(), {'contours'}, [(*CENTRE, 12)])

    def test_inside_header_without_native_data(self):
        _, (w,s,e,n), hits = probe((ASSETS/SKI).read_bytes(), {'lifts', 'runs', 'ski_areas'},
                                    [(47.37, 12.01, 14), (*CENTRE, 15)])
        self.assertTrue(w < 12.01 < e and s < 47.37 < n)
        self.assertEqual(hits, [set(), set()])

    def test_equal_length_damage(self):
        raw = bytearray((ASSETS/SKI).read_bytes())
        raw[-1] ^= 1
        with self.assertRaisesRegex(ValueError, 'differs'):
            check_digest(SKI, raw)

    def test_truncated_section(self):
        with self.assertRaisesRegex(ValueError, 'outside section'):
            probe((ASSETS/SKI).read_bytes()[:-1], {'lifts'}, [(*CENTRE, 12)])


if __name__ == '__main__':
    unittest.main()

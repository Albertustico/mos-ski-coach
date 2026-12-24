import unittest,json
from pathlib import Path
from validate_evidence import validate
def template():return json.loads(Path(__file__).with_name("BENCH_EVIDENCE_TEMPLATE.json").read_text())
def fixture():
    # Entirely synthetic test-only evidence, never actual device results.
    d=template();d.update(app_revision="TEST",firmware_revision="TEST",toolchain="TEST",room_c=20)
    for k,h in (("left","a"),("right","b")):
        d[k]={"id":k,"artifact_sha256":h*64}
        d["battery"][k]={"hours":8,"end_percent":22,"mode":"TEST","evidence":"TEST ONLY"}
    for c in d["checks"]:c.update(status="PASS",evidence="TEST ONLY")
    return d
class Tests(unittest.TestCase):
    def test_blank_not_complete(self):self.assertFalse(validate(template())["indoor_record_complete"])
    def test_fixture_only_structure(self):
        r=validate(fixture());self.assertTrue(r["indoor_record_complete"]);self.assertFalse(r["snow_release"])
    def test_frost_stops(self):
        d=fixture();d["room_c"]=-1;self.assertTrue(validate(d)["errors"])
    def test_hot_stops(self):
        d=fixture();d["room_c"]=41;self.assertTrue(validate(d)["errors"])
    def test_missing_temp_stops(self):
        d=fixture();d["room_c"]=None;self.assertFalse(validate(d)["indoor_record_complete"])
    def test_identical_sensor(self):
        d=fixture();d["right"]["id"]="left";self.assertIn("same sensor twice",validate(d)["errors"])
    def test_identical_firmware(self):
        d=fixture();d["right"]["artifact_sha256"]="a"*64;self.assertIn("same L/R hash",validate(d)["errors"])
    def test_missing_observation(self):
        d=fixture();d["checks"][0]["evidence"]="";self.assertTrue(validate(d)["errors"])
    def test_failed_check(self):
        d=fixture();d["checks"][0]["status"]="FAIL";self.assertFalse(validate(d)["indoor_record_complete"])
    def test_weak_side(self):
        d=fixture();d["battery"]["right"]["hours"]=5.5;r=validate(d);self.assertEqual(r["both_documented_hours_min"],5.5);self.assertFalse(r["both_6h_end_estimate_ge20"])
    def test_reserve_not_capacity(self):
        d=fixture();d["battery"]["right"]["end_percent"]=19;self.assertFalse(validate(d)["both_8h_end_estimate_ge20"])
    def test_duplicate_check(self):
        d=fixture();d["checks"].append(d["checks"][0]);self.assertTrue(validate(d)["errors"])
    def test_unknown_battery(self):
        d=fixture();d["battery"]["right"]["hours"]=None;self.assertIsNone(validate(d)["both_documented_hours_min"])
if __name__=="__main__":unittest.main(verbosity=2)

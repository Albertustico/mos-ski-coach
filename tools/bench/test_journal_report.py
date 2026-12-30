import unittest,tempfile,sqlite3,plistlib,struct,hashlib,json
from pathlib import Path
from journal_report import report
def row(seq,t,a,side="left",flags=128,n=4):
    p=struct.pack("<HIBB",seq,t,flags,n)+bytes(80)
    r={"side":side,"packet":p}
    if a is not None:r["arrival"]=a
    return r
def pack(rs):
    """As RawPack.swift writes them: one row for each side."""
    out=[]
    for side in ("left","right"):
        own=[r for r in rs if r["side"]==side]
        if own:out.append({"pack":{"side":side,"rows":b"".join(r["packet"] for r in own),
                                   "arrivals":b"".join(struct.pack("<d",r.get("arrival",float("nan"))) for r in own)}})
    return out
def blob(rows):return plistlib.dumps(rows,fmt=plistlib.FMT_BINARY)
class Tests(unittest.TestCase):
    def setUp(self):
        self.temp=tempfile.TemporaryDirectory();self.p=Path(self.temp.name)/"test.sqlite"
    def tearDown(self):self.temp.cleanup()
    def build(self,records):
        with sqlite3.connect(self.p) as db:
            db.execute("CREATE TABLE log(id INTEGER PRIMARY KEY,kind TEXT,payload BLOB)")
            db.executemany("INSERT INTO log(kind,payload) VALUES (?,?)",records)
        return self.p
    def runrows(self,rs):
        p=self.build([("boots",b"x"),("raw",blob(rs)),("end",b"1")])
        return report(p)
    def left(self,rs):return self.runrows(rs)["side_aggregates"]["left"]
    def test_receipt_intervals(self):
        r=self.left([row(1,100,1),row(2,138,1.039),row(3,177,1.078)])
        self.assertEqual(r["packet_rows_with_valid_shape"],3);self.assertEqual(r["high_rate_contiguous_receipt_intervals"]["mean_ms"],39)
    def test_packed_rows_give_the_same_report(self):
        rs=[row(1,100,1),row(5,100,1.01,"right"),row(2,138,1.039),row(5,215,None),row(6,253,1.155),row(6,138,1.05,"right"),row(9,300,1.2,flags=8)]
        single=self.runrows(rs);self.p.unlink();packed=self.runrows(pack(rs))
        self.assertEqual(single["side_aggregates"],packed["side_aggregates"])
        self.assertEqual(single["record_counts"],packed["record_counts"]);self.assertEqual(packed["record_counts"]["valid_packet_rows"],7)
    def test_packed_phone_rows_are_counted(self):
        p=self.build([("phone",b"x"),("raw",blob([{"pack":{"rows":struct.pack("<d9f",1,*range(9))*3}}])),("end",b"1")])
        self.assertEqual(report(p)["record_counts"]["phone_rows"],3)
    def test_damaged_pack_breaks_the_chain(self):
        bad=pack([row(2,138,1.039)]);bad[0]["pack"]["rows"]+=b"x"
        r=self.runrows([row(1,100,1)]+bad+[row(4,215,1.115)])
        self.assertEqual(r["record_counts"]["invalid_rows"],1);self.assertEqual(r["side_aggregates"]["left"]["forward_gap_candidates"],0)
    def test_wraps(self):
        r=self.left([row(65535,0xfffffff0,1),row(0,22,1.038)])
        self.assertEqual(r["seq_wraps"],1);self.assertEqual(r["stamp_wraps"],1)
    def test_candidate_hole(self):
        r=self.left([row(1,100,1),row(4,215,1.115)])
        self.assertEqual(r["forward_gap_candidates"],1);self.assertEqual(r["skipped_seq_candidates"],2)
    def test_large_sequence_jump_ambiguous(self):
        r=self.left([row(1,100,1),row(1000,138,1.038)])
        self.assertEqual(r["forward_gap_candidates"],0);self.assertEqual(r["ambiguous_transitions"],1)
    def test_reconnect_ambiguous(self):
        r=self.left([row(1,100,1),row(4,215,5)])
        self.assertEqual(r["forward_gap_candidates"],0);self.assertEqual(r["long_arrival_gaps"],1)
    def test_rate_switch_no_gap(self):
        r=self.left([row(1,100,1),row(4,215,1.115,flags=8)])
        self.assertEqual(r["rate_changes"],1);self.assertEqual(r["forward_gap_candidates"],0)
    def test_slow_intervals(self):
        r=self.left([row(1,100,1,flags=8),row(2,500,1.4,flags=8)])
        self.assertEqual(r["slow_rate_contiguous_receipt_intervals"]["mean_ms"],400)
    def test_missing_arrival(self):
        r=self.left([row(1,100,None),row(2,138,1.038)])
        self.assertEqual(r["missing_arrival"],1);self.assertEqual(r["high_rate_contiguous_receipt_intervals"]["interval_count"],0)
    def test_duplicate(self):
        r=self.left([row(1,100,1),row(1,100,1.038)])
        self.assertEqual(r["dup_candidates"],1);self.assertEqual(r["ambiguous_transitions"],1)
    def test_timestamp_reset(self):
        r=self.left([row(1,1000,1),row(2,3,1.038)])
        self.assertEqual(r["ambiguous_transitions"],1)
    def test_damaged_packet_break(self):
        r=self.runrows([row(1,100,1),row(2,138,1.038,n=3),row(3,176,1.076)])
        self.assertEqual(r["record_counts"]["invalid_packet"],1);self.assertEqual(r["side_aggregates"]["left"]["forward_gap_candidates"],0)
    def test_two_sides_independent(self):
        r=self.runrows([row(1,100,1),row(5,100,1,"right"),row(2,138,1.039)])
        self.assertEqual(r["side_aggregates"]["right"]["packet_rows_with_valid_shape"],1);self.assertEqual(r["side_aggregates"]["left"]["forward_gap_candidates"],0)
    def test_boundary_reset(self):
        p=self.build([("boots",b"x"),("raw",blob([row(1,100,1)])),("end",b"x"),("boots",b"x"),("raw",blob([row(8,138,1.039)]))])
        self.assertEqual(report(p)["side_aggregates"]["left"]["forward_gap_candidates"],0)
    def test_invalid_plist_boundary(self):
        p=self.build([("boots",b"x"),("raw",blob([row(1,100,1)])),("raw",b"bogus"),("raw",blob([row(4,138,1.039)]))])
        r=report(p);self.assertEqual(r["record_counts"]["unreadable_records"],1);self.assertEqual(r["side_aggregates"]["left"]["forward_gap_candidates"],0)
    def test_legacy_data_privacy(self):
        r=row(1,100,1);r["point"]={"lat":47.123456,"lon":11.123456,"personal":"private-marker"}
        p=self.build([("boots",b"x"),("data",blob([r])),("run",b"private-marker")])
        s=json.dumps(report(p));self.assertNotIn("private-marker",s);self.assertNotIn("47.123456",s);self.assertIn('"valid_packet_rows": 1',s)
    def test_manual_pause_breaks_the_chain(self):
        p=self.build([("boots",b"x"),("zone",b"z"),("raw",blob([row(1,100,1)])),("cut",b"1"),("raw",blob([row(4,215,1.115)])),("end",b"1")])
        r=report(p);self.assertEqual(r["record_counts"]["manual_pauses"],1);self.assertEqual(r["record_counts"]["unknown_record_kind"],0)
        self.assertEqual(r["side_aggregates"]["left"]["forward_gap_candidates"],0);self.assertEqual(r["record_counts"]["valid_packet_rows"],2)
    def test_deleted_run_note_is_no_break(self):
        p=self.build([("boots",b"x"),("raw",blob([row(1,100,1)])),("gone",b"private-marker"),("raw",blob([row(2,138,1.039)])),("end",b"1")])
        r=report(p);self.assertEqual(r["record_counts"]["deleted_run_notes"],1);self.assertNotIn("private-marker",json.dumps(r))
        self.assertEqual(r["side_aggregates"]["left"]["high_rate_contiguous_receipt_intervals"]["interval_count"],1)
    def test_notes_are_counted_and_not_shown(self):
        notes=[{"note":{"kind":"calibrated","side":"left","t":9.5,"after":210}},{"note":{"kind":"droppedRaw","count":3}}]
        p=self.build([("boots",b"x"),("raw",blob([row(1,100,1)])),("data",blob(notes)),("raw",blob([row(2,138,1.039)])),("end",b"1")])
        r=report(p);self.assertEqual(r["record_counts"]["notes"],2);self.assertEqual(r["record_counts"]["dropped_raw_records"],3)
        self.assertEqual(r["record_counts"]["invalid_rows"],0);self.assertEqual(r["side_aggregates"]["left"]["high_rate_contiguous_receipt_intervals"]["interval_count"],1)
    def test_no_scope(self):
        p=self.build([("raw",blob([row(1,100,1)]))])
        r=report(p);self.assertEqual(r["record_counts"]["packet_outside_boot_marker"],1);self.assertEqual(r["record_counts"]["valid_packet_rows"],0)
    def test_readonly_and_no_sidecars(self):
        p=self.build([("boots",b"x"),("raw",blob([row(1,100,1)]))])
        hash0=hashlib.sha256(p.read_bytes()).digest();report(p);self.assertEqual(hash0,hashlib.sha256(p.read_bytes()).digest())
        self.assertEqual(list(p.parent.iterdir()),[p])
    def test_refuse_sidecar(self):
        p=self.build([]);Path(str(p)+"-wal").touch()
        with self.assertRaises(ValueError):report(p)
    def test_empty_unknown(self):
        r=report(self.build([]));self.assertIsNone(r["side_aggregates"]["left"]["high_rate_contiguous_receipt_intervals"]["mean_ms"])
if __name__=="__main__":unittest.main(verbosity=2)

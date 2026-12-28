"""Offline diagnostic for an explicitly selected completed ALTO journal snapshot (alto-journal-....sqlite).
Record kinds: RunJournal.swift. Packet: firmware/mos_fw/gatt.h, firmware 2.2. How to use it: BENCH.md.
No network, no raw output, no mutation. Source-specific provisional compatibility.
"""
import argparse,json,math,plistlib,sqlite3,struct,sys
from pathlib import Path
from dataclasses import dataclass,field
from contextlib import closing
MAX_BLOB=8*1024*1024
PACKET,MOTION=88,44
def single(rows):
    """Rows as they came. Many packets of one side, or samples of the phone, can share one row (RawPack.swift).
    A pack that does not add up counts as one invalid row."""
    for row in rows:
        pack=row.get("pack") if isinstance(row,dict) else None
        if pack is None:
            yield row;continue
        data=pack.get("rows") if isinstance(pack,dict) else None
        side=pack.get("side") if isinstance(pack,dict) else None
        size=MOTION if side is None else PACKET
        if not isinstance(data,bytes) or len(data)%size:
            yield None;continue
        n=len(data)//size
        if side is None:
            for i in range(n):yield {"phone":struct.unpack_from("<d9f",data,i*size)}
            continue
        times=pack.get("arrivals")
        if not isinstance(times,bytes) or len(times)!=8*n:
            yield None;continue
        for i,t in enumerate(struct.unpack(f"<{n}d",times)):
            r={"side":side,"packet":data[i*size:(i+1)*size]}
            if not math.isnan(t):r["arrival"]=t
            yield r
def finite(x):return type(x) in (int,float) and math.isfinite(x)
@dataclass
class Stat:
    n:int=0; total:float=0; maximum:float|None=None; minimum:float|None=None
    def add(self,x):
        self.n+=1;self.total+=x
        self.maximum=x if self.maximum is None else max(self.maximum,x)
        self.minimum=x if self.minimum is None else min(self.minimum,x)
    def report(self):
        return {"interval_count":self.n,"mean_ms":round(1000*self.total/self.n,3) if self.n else None,
                "min_ms":round(self.minimum*1000,3) if self.n else None,
                "max_ms":round(self.maximum*1000,3) if self.n else None}
@dataclass
class Side:
    n:int=0; high:int=0; slow:int=0; still:int=0; bias_known:int=0; freefall_flag:int=0; vibration_flag:int=0
    missing_arrival:int=0; dup_candidates:int=0; ambiguous_transitions:int=0; rate_changes:int=0
    seq_wraps:int=0; stamp_wraps:int=0; forward_gap_candidates:int=0; skipped_seq_candidates:int=0
    long_arrival_gaps:int=0; nonmonotone_arrivals:int=0
    previous:tuple|None=None
    fast_interval:Stat=field(default_factory=Stat); slow_interval:Stat=field(default_factory=Stat)
    def break_chain(self):self.previous=None
    def packet(self,p,arrival):
        seq,stamp,flags,n=struct.unpack_from("<HIBB",p)
        slow=bool(flags&8)
        self.n+=1;self.slow+=slow;self.high+=not slow
        self.still+=bool(flags&1);self.bias_known+=bool(flags&2);self.freefall_flag+=bool(flags&4);self.vibration_flag+=bool(flags&128)
        if not finite(arrival) or arrival<0:
            arrival=None;self.missing_arrival+=1
        if self.previous is not None:
            old_seq,old_stamp,old_slow,old_arrival=self.previous
            delta=(seq-old_seq)&65535; dtms=(stamp-old_stamp)&0xffffffff
            dt=None if arrival is None or old_arrival is None else arrival-old_arrival
            if dt is not None:
                if dt<=0:self.nonmonotone_arrivals+=1
                elif dt>1:self.long_arrival_gaps+=1
            if slow!=old_slow:self.rate_changes+=1
            # conservative: raw stamp can resync and reconnect is not recorded.
            # Only same rate, observed receipt continuity and plausible raw elapsed stamp.
            contiguous_context=dt is not None and 0<dt<=1 and 0<dtms<=1000 and slow==old_slow
            if delta==0:self.dup_candidates+=1
            if not contiguous_context or not 0<delta<=(8 if slow else 64):self.ambiguous_transitions+=1
            elif delta==1:
                if seq<old_seq:self.seq_wraps+=1
                if stamp<old_stamp:self.stamp_wraps+=1
                (self.slow_interval if slow else self.fast_interval).add(dt)
            else:
                self.forward_gap_candidates+=1;self.skipped_seq_candidates+=delta-1
        self.previous=(seq,stamp,slow,arrival)
    def report(self):
        r={k:v for k,v in vars(self).items() if k not in ("previous","fast_interval","slow_interval")}
        r["packet_rows_with_valid_shape"]=r.pop("n")
        r["nominal_samples_in_logged_packets"]=r["packet_rows_with_valid_shape"]*4
        r["high_rate_contiguous_receipt_intervals"]=self.fast_interval.report()
        r["slow_rate_contiguous_receipt_intervals"]=self.slow_interval.report()
        return r
LIMITS=["Accepted packet journal only, not BLE sniffer. Rejected packets/status/actual IMU read times/connection epochs are absent.",
        "Forward sequence holes are candidates, not radio loss estimates; sync/rate/connection changes and journal loss may mimic them.",
        "Receipt intervals are conditional, not acquisition timing, sensor clock accuracy or score validity.",
        "A sensor falls asleep after 180 s without movement and restarts: a break in the packets is then normal.",
        "Flags are payload bits, not verified posture, jump or terrain; high rate is a flag category, not measured 104Hz.",
        "No valid packets does not mean no movement or zero loss. No physical or ski release."]
def report(path):
    p=Path(path).resolve(strict=True)
    if not p.is_file():raise ValueError("input not a file")
    if any(Path(str(p)+s).exists() for s in ("-wal","-shm","-journal")):
        raise ValueError("Use a finished exported offline copy without SQLite sidecars; not the live database.")
    sides={s:Side() for s in ("left","right")}
    counts={k:0 for k in ("records","boots_markers","phone_markers","end_markers","manual_pauses","deleted_run_notes","raw_records","legacy_data_records",
                        "unreadable_records","oversized_records","unknown_record_kind","invalid_rows","invalid_packet","missing_side",
                        "packet_outside_boot_marker","phone_rows","notes","dropped_raw_records","non_packet_rows","valid_packet_rows")}
    scope=None
    def reset():
        for s in sides.values():s.break_chain()
    # Immutable snapshot only: suppress all WAL creation/locking; reject any existing sidecars above.
    uri=p.as_uri()+"?mode=ro&immutable=1"
    with closing(sqlite3.connect(uri,uri=True)) as db:
        db.execute("PRAGMA query_only=ON")
        db.execute("PRAGMA trusted_schema=OFF")
        schema=db.execute("SELECT type FROM sqlite_master WHERE name='log'").fetchone()
        if schema!=("table",):raise ValueError("No compatible journal table.")
        for kind,n,payload in db.execute("SELECT kind,length(payload),CASE WHEN length(payload)<=? AND kind IN ('raw','data') THEN payload END FROM log ORDER BY id",(MAX_BLOB,)):
            counts["records"]+=1
            if kind in ("boots","phone","end"):
                counts[kind+"_markers"]+=1
                scope=None if kind=="end" else kind;reset();continue
            if kind=="run":continue
            # written when the rider pauses by hand: nothing is recorded until the ride goes on, so no gap may be counted across it
            if kind=="cut":counts["manual_pauses"]+=1;reset();continue
            # only the note that a run was deleted later, no break in the stream
            if kind=="gone":counts["deleted_run_notes"]+=1;continue
            if kind=="zone":continue
            if kind not in ("raw","data"):
                counts["unknown_record_kind"]+=1;reset();continue
            counts["raw_records" if kind=="raw" else "legacy_data_records"]+=1
            if n is not None and n>MAX_BLOB:
                counts["oversized_records"]+=1;reset();continue
            try:
                rows=plistlib.loads(payload) if isinstance(payload,bytes) else None
                if not isinstance(rows,list):raise ValueError
            except Exception:
                counts["unreadable_records"]+=1;reset();continue
            for row in single(rows):
                if not isinstance(row,dict):
                    counts["invalid_rows"]+=1;reset();continue
                note=row.get("note")
                if isinstance(note,dict):
                    counts["notes"]+=1
                    if note.get("kind")=="droppedRaw" and type(note.get("count")) is int:counts["dropped_raw_records"]+=note["count"]
                    continue
                if "packet" not in row:
                    counts["phone_rows" if "phone" in row else "non_packet_rows"]+=1;continue
                side=row.get("side")
                if not isinstance(side,str) or side not in sides:
                    counts["missing_side"]+=1;reset();continue
                packet=row["packet"]
                if not isinstance(packet,bytes) or len(packet)!=88 or packet[7]!=4:
                    counts["invalid_packet"]+=1;sides[side].break_chain();continue
                if scope!="boots":
                    counts["packet_outside_boot_marker"]+=1
                    # Scope cannot be attributed. Don't fold into a qualified boot-session aggregate.
                    sides[side].break_chain();continue
                counts["valid_packet_rows"]+=1
                sides[side].packet(packet,row.get("arrival"))
    return {"schema":"ALTO_TRANSPORT_DIAG_V1","source_kind":"user-selected completed snapshot; provenance unverified",
            "record_counts":counts,"side_aggregates":{k:s.report() for k,s in sides.items()},"limitations":LIMITS}
def main():
    a=argparse.ArgumentParser(description=__doc__);a.add_argument("snapshot",type=Path);args=a.parse_args()
    try: print(json.dumps(report(args.snapshot),indent=2,allow_nan=False))
    except (OSError,ValueError,sqlite3.Error,OverflowError):
        print("Snapshot unavailable or invalid; select a completed ALTO journal export, no live database.",file=sys.stderr);return 2
    return 0
if __name__=="__main__":sys.exit(main())

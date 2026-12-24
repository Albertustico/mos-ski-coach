"""Structural bench evidence validator; cannot authenticate observations or certify safety."""
import json,sys,math,re
IDS={f"A{i:02}" for i in range(1,13)}
def num(x):return type(x) in (float,int) and math.isfinite(x)
def string(x):return isinstance(x,str) and bool(x.strip())
def validate(d):
    errors=[]; incomplete=[]
    if d.get("schema")!="ALTO_BENCH_V1":errors.append("schema")
    if d.get("environment")!="indoor":errors.append("indoor only")
    if d.get("board_model")!="M5StickC PLUS2":errors.append("wrong board")
    t=d.get("room_c")
    if t is None:incomplete.append("room temperature")
    elif not num(t) or not 0<=t<=40:errors.append("room temperature outside rating / invalid")
    for k in ("app_revision","firmware_revision","toolchain"):
        if not string(d.get(k)):incomplete.append(k)
    sensors=[d.get(k,{}) for k in ("left","right")]
    for k,s in zip(("left","right"),sensors):
        if not string(s.get("id")):incomplete.append(k+" identity")
        sha=s.get("artifact_sha256")
        if not sha:incomplete.append(k+" artifact hash")
        elif not isinstance(sha,str) or not re.fullmatch(r"[a-fA-F0-9]{64}",sha):errors.append(k+" artifact hash malformed")
    if all(string(s.get("id")) for s in sensors) and sensors[0]["id"].strip()==sensors[1]["id"].strip():errors.append("same sensor twice")
    if all(string(s.get("artifact_sha256")) for s in sensors) and sensors[0]["artifact_sha256"].lower()==sensors[1]["artifact_sha256"].lower():errors.append("same L/R hash")
    ids=[]
    for c in d.get("checks",[]):
        k=c.get("id");ids.append(k)
        if c.get("status") not in {"PASS","FAIL","PENDING","BLOCKED"}:errors.append(f"{k} invalid status")
        elif c["status"] in {"PASS","FAIL"} and not string(c.get("evidence")):errors.append(f"{k} missing observation")
        if c.get("status")!="PASS":incomplete.append(f"{k}: {c.get('status')}")
    if set(ids)!=IDS or len(ids)!=len(IDS):errors.append("check IDs missing/duplicate")
    durations=[]
    for side in ("left","right"):
        b=d.get("battery",{}).get(side,{})
        h,p=b.get("hours"),b.get("end_percent")
        if h is None or p is None or not string(b.get("mode")) or not string(b.get("evidence")):incomplete.append(side+" battery evidence")
        if h is not None and (not num(h) or h<=0):errors.append(side+" duration invalid")
        if p is not None and (not num(p) or not 0<=p<=100):errors.append(side+" percent invalid")
        if num(h) and h>0 and num(p) and 0<=p<=100 and string(b.get("mode")) and string(b.get("evidence")):durations.append((h,p))
    return {"errors":errors,"incomplete":incomplete,"indoor_record_complete":not errors and not incomplete,
            "both_documented_hours_min":min(h for h,p in durations) if len(durations)==2 and not errors else None,
            "both_6h_end_estimate_ge20":all(h>=6 and p>=20 for h,p in durations) if len(durations)==2 and not errors else None,
            "both_8h_end_estimate_ge20":all(h>=8 and p>=20 for h,p in durations) if len(durations)==2 and not errors else None,
            "snow_release":False,"note":"Structural only. No observation verification, no real capacity or safety certification."}
if __name__=="__main__":
    r=validate(json.load(open(sys.argv[1])));print(json.dumps(r,indent=2));sys.exit(2 if r["errors"] else 0)

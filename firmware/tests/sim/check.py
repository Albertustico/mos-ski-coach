"""Runs firmware 2.2 and 2.3 through the same invented situations and checks 2.3.
usage: check.py <program of 2.2> <program of 2.3>   (see build.sh)"""
import re
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor

SCENES = ["ride", "stalls", "yaw 2500", "yaw 10000", "yaw 20000", "yaw 50000", "yaw 97500", "shake 90", "lift", "table", "alone",
          "gentle", "frozen", "deaf", "late", "adc", "badbias", "wrap32", "wrapms", "drop", "long",
          "fresh", "drift 1", "drift 2", "hole 30000", "hole 50000", "hole 60000", "hole 70000",
          "timeout", "stale 1", "stale 6", "noflash 4"]


def run(job):
    program, scene = job
    line = subprocess.run([program, *scene.split()], capture_output=True, text=True, timeout=120, check=True).stdout
    v = {k: x.rstrip("%msg") for k, x in re.findall(r"(\S+?)=(\S+)", line)}
    v["end"] = line[9:25].strip()
    v["spread"] = v["label"].split("+-")[1]
    return v


with ThreadPoolExecutor(4) as pool:
    rows = list(pool.map(run, [(p, s) for s in SCENES for p in sys.argv[1:3]]))
old, new = dict(zip(SCENES, rows[::2])), dict(zip(SCENES, rows[1::2]))
f = lambda v, k: float(v[k])

keys = ["end", "busy", "reads/s", "fast", "slow", "jumps", "spread", "angle99", "yaw", "az_rms", "panel", "err", "mv", "resets", "flash", "known", "hole", "over75", "loop", "kept"]
print("| Situation | FW | " + " | ".join(keys) + " |\n|" + "---|" * (len(keys) + 2))
for s in SCENES:
    for name, v in (("2.2", old[s]), ("2.3", new[s])):
        print(f"| {s} | {name} | " + " | ".join(v[k] for k in keys) + " |")

checks = {
    "same amount of data while riding": abs(f(new["ride"], "fast") - f(old["ride"], "fast")) <= 2,
    "no jump in time without a cause": f(new["ride"], "jumps") == 0 and f(new["wrap32"], "jumps") == 0 and f(new["wrapms"], "jumps") == 0,
    "time stamps not worse": f(new["ride"], "spread") <= f(old["ride"], "spread"),
    "attitude right with missing readings": f(new["stalls"], "angle99") < 1,
    "turn complete with missing readings": all(abs(f(new[s], "yaw") - 90) < .1 for s in SCENES if s.startswith("yaw")),
    "vibration arrives as with 2.2": .9 < f(new["shake 90"], "az_rms") / f(old["shake 90"], "az_rms") < 1.1,
    "holes hardly longer than with 2.2": all(f(new[s], "hole") <= f(old[s], "hole") + 2 and f(new[s], "over75") <= f(old[s], "over75") for s in SCENES if s[:4] in ("hole", "yaw ", "stal")),
    "no sleep while recording": new["lift"]["end"] == "running" and new["long"]["end"] == "running",
    "sleeps without a recording": new["table"]["end"].startswith("asleep at 18"),
    "gentle turns at the fast rate": f(new["gentle"], "slow") == 0,
    "frozen sensor is reported and comes back": new["frozen"]["err"] == "0..1" and f(new["frozen"], "resets") == 2 and f(new["frozen"], "fast") > 1500,
    "deaf sensor is reported and comes back": new["deaf"]["err"] == "0..1" and f(new["deaf"], "fast") > 1500,
    "sensor that blocks the bus is reported and comes back": new["timeout"]["err"] == "0..1" and f(new["timeout"], "fast") > 1450 and f(new["timeout"], "loop") < 1000,
    "no command outlives its connection": all(new[s]["end"] == "running" and f(new[s], "fast") + f(new[s], "slow") == 0 for s in ("stale 1", "stale 6")),
    "a value that could not be stored is stored later": f(new["noflash 4"], "kept") == 2,
    "sensor that is late at the start is found": f(new["late"], "fast") > 1000,
    "failed battery reading does not lower the value": new["adc"]["mv"] == "3900..3900" and new["adc"]["err"] == "0..0",
    "damaged offset is thrown away": f(new["badbias"], "angle99") < 1,
    "clock of the processor may wrap": f(new["wrapms"], "fast") == f(new["ride"], "fast") == f(new["wrap32"], "fast"),
    "goes on after a lost connection": f(new["drop"], "fast") >= f(old["drop"], "fast"),
    "no writing to flash while recording": all(f(new[s], "flash") == 0 for s in ("ride", "lift", "long")),
    "temperature of the motion sensor": new["ride"]["temp"] == "22" and old["ride"]["temp"] == "40",
    "offset learned when the app allows it": f(new["fresh"], "known") <= f(old["fresh"], "known") + .5 and all(f(new[s], "angle99") <= f(old[s], "angle99") + .2 for s in ("drift 1", "drift 2")),
    "less work alone": f(new["alone"], "reads/s") < 50 and new["alone"]["adv"] == "244",
}
print()
for name, ok in checks.items():
    print("ok  " if ok else "FAIL", name)
sys.exit(not all(checks.values()))

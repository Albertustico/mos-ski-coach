#!/usr/bin/env python3
"""usage: fixture.py <out folder of scenarios.sh> <a1.bin>: the ride `app` for A1ReplayTests.swift of the app.
Rows of 97 bytes: arrival in s (double), side (2 and 3: the phone sent its time to side 0 and 1), packet (88 bytes)."""
import re, struct, sys

rows = b""
for line in open(sys.argv[1] + "/app.phone.txt"):
    m = re.search(r"  ([PE]) (\d) (\d+) (.*)$", line)
    if not m: continue
    if m[1] == "P": rows += struct.pack("<dB", int(m[3]) / 1e6, int(m[2])) + bytes.fromhex(m[4])
    elif m[4].startswith("synced"): rows += struct.pack("<dB88x", int(m[3]) / 1e6, int(m[2]) + 2)
open(sys.argv[2], "wb").write(rows)
print(len(rows) // 97, "rows")

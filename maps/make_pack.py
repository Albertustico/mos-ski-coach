"""Writes alto_pack.json beside the three ski files, so the app can check them and switch to them as a whole.

python maps/make_pack.py [folder] [revision]
"""
import datetime as dt
import hashlib
import json
import sys
from pathlib import Path

NAMES = ("ski_at.pmtiles", "ski_lines_at.json", "ski_index_at.json")
folder = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).resolve().parent / "out"
revision = sys.argv[2] if len(sys.argv) > 2 else dt.date.today().isoformat()
files = [{"name": n, "size": (folder / n).stat().st_size, "sha256": hashlib.sha256((folder / n).read_bytes()).hexdigest()} for n in NAMES]
(folder / "alto_pack.json").write_text(json.dumps({"schema": 1, "revision": revision, "files": files}, indent=1), encoding="utf-8")
print(folder / "alto_pack.json")

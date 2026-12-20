"""Checks the exported STL files and the design parameters. Writes cad/out/report.json."""
import json
import math
import re
import sys
from pathlib import Path

import trimesh

HERE = Path(__file__).resolve().parent
OUT = HERE / "out"
P = {k: float(v) for k, v in re.findall(r"^(\w+) = (-?[\d.]+);", (HERE / "mos_capsule.scad").read_text("utf-8"), re.M)}
RHO_PA12 = 1.01e-3  # g/mm3
failed = []


def check(ok, text):
    print(("OK    " if ok else "FEHLER"), text)
    if not ok:
        failed.append(text)


parts = {}
for name, lo, hi in (("bottom", 15000, 60000), ("top", 4000, 20000), ("usb_flap", 300, 1200)):
    m = trimesh.load_mesh(OUT / f"{name}.stl")
    size = [round(float(v), 2) for v in m.extents]
    check(m.is_watertight and m.is_winding_consistent, f"{name}: wasserdicht und konsistent orientiert")
    check(m.body_count == 1, f"{name}: genau ein Koerper")
    check(lo < m.volume < hi, f"{name}: Volumen {m.volume:.0f} mm3 plausibel, Groesse {size}")
    parts[name] = {"size_mm": size, "volume_mm3": round(float(m.volume)), "mass_g": round(float(m.volume) * RHO_PA12, 1)}
    if name == "bottom":
        sec = m.section(plane_origin=[0, 0, 25], plane_normal=[0, 0, 1]).to_2D()[0]
        polys = sec.polygons_full
        check(len(polys) == 2, f"Klebenut trennt sauber: {len(polys)} Wandringe bei Z = 25")
        check(min(2 * p.area / p.length for p in polys) > 0.2, "Innere Nutwand ist durchgehend vorhanden")

a = trimesh.load_mesh(OUT / "assembly.stl").extents
check(all(abs(v - w) <= 0.05 for v, w in zip(a, (38.0, 90.0, 29.0))), f"Bounding-Box {a.round(3).tolist()} = 38 x 90 x 29,0")

h = P["cav_z1"] - P["cav_z0"]
check(h >= max(P["board_t"],P["batt_t"]) + 2*P["air"], f"Innenraumhoehe {h} >= Module + Luft")
check(P["cav_x"] >= 24 + 2*P["air"] and P["cav_y1"]-P["cav_y0"] >= P["atom_l"]+P["tail_l"]+2*P["air"], "Luftkammer ohne Auflager")
check(P["chan_y"] >= P["strap_w"] + 1.5, f"Kanalbreite {P['chan_y']} >= Strap {P['strap_w']} + 1,5")
check(P["chan_z"] - P["rib_h"] >= P["strap_t"] + 0.5, f"Kanalhoehe {P['chan_z']} minus Rippen >= Strap {P['strap_t']} + 0,5")
check(min(P["back_skin"], P["front_wall"], P["chan_z0"], P["depth"] - P["cav_z1"]) >= 1.5, "Mindestwand >= 1,5")
check(abs(P["cav_z0"] - P["chan_z0"] - P["chan_z"] - P["bridge"]) < 1e-9 and P["bridge"] == 2.5, "Bruecke 2,5")
check(P["usb_z_center"] + P["usb_h"] / 2 < P["split_z"] - P["groove_d"], "USB-Bohrung beruehrt die Klebenut nicht")

# cord length: rounded rectangle through the middle of the O-ring groove
w, hh, r = (P["plug_w"] - P["oring_d"], P["plug_h"] - P["oring_d"], P["usb_r"] - P["oring_d"] / 2)
mid = 2 * (w + hh) - 8 * r + 2 * math.pi * r
print(f"Schnurlaenge: {mid:.1f} + 3 = {mid + 3:.1f} mm")
(OUT / "report.json").write_text(json.dumps({"parts": parts, "cord_mm": round(mid + 3, 1), "ok": not failed}, indent=1))
print("CAD OK" if not failed else f"CAD FEHLGESCHLAGEN: {failed}")
sys.exit(bool(failed))

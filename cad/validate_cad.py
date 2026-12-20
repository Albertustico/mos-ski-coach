"""Checks the exported STL files and the design parameters. Writes cad/out/report.json."""
import json
import math
import re
import sys
from pathlib import Path

import trimesh
import numpy as np
from shapely.geometry import Polygon, box

HERE = Path(__file__).resolve().parent
OUT = HERE / "out"
P = {k: float(v) for k, v in re.findall(r"^(\w+) = (-?[\d.]+);", (HERE / "mos_capsule.scad").read_text("utf-8"), re.M)}
RHO_PA12 = 1.01e-3  # g/mm3
failed = []


def check(ok, text):
    print(("OK    " if ok else "FEHLER"), text)
    if not ok:
        failed.append(text)


def slice_xy(mesh,z):
    section = mesh.section(plane_origin=[0,0,z],plane_normal=[0,0,1])
    area = Polygon()
    if section is not None:
        for loop in section.discrete:
            area = area.symmetric_difference(Polygon(loop[:,:2]))
    return area

meshes = {}
parts = {}
for name, lo, hi in (("bottom", 15000, 60000), ("top_left", 3000, 20000), ("top_right", 3000, 20000), ("usb_flap", 300, 1200)):
    m = trimesh.load_mesh(OUT / f"{name}.stl")
    meshes[name] = m
    size = [round(float(v), 2) for v in m.extents]
    check(m.is_watertight and m.is_winding_consistent, f"{name}: geschlossen und konsistent orientiert")
    check(m.body_count == 1, f"{name}: genau ein Koerper")
    check(lo < m.volume < hi, f"{name}: Volumen {m.volume:.0f} mm3 plausibel, Groesse {size}")
    parts[name] = {"size_mm": size, "volume_mm3": round(float(m.volume)), "mass_g": round(float(m.volume) * RHO_PA12, 1)}
    if name == "bottom":
        sec = m.section(plane_origin=[0, 0, 27], plane_normal=[0, 0, 1]).to_2D()[0]
        polys = sec.polygons_full
        check(len(polys) == 2, f"Klebenut trennt sauber: {len(polys)} Wandringe bei Z = 27")
        check(min(2 * p.area / p.length for p in polys) > 0.2, "Innere Nutwand ist durchgehend vorhanden")

lid = meshes["top_left"]
def side_mark(m):
    side = m.copy()
    side.vertices = side.vertices[:,[2,1,0]]
    return box(27.61,10,29.39,14).difference(slice_xy(side,-17.35))
left, right = map(side_mark, [lid,meshes["top_right"]])
check(left.area>1 and right.area>left.area and len(right.interiors)==1, "Seitengravuren L und R")
face = slice_xy(lid,29.7)
letters = box(-5,-19.5,5,19.5).difference(face)
check(len(letters.geoms)==3, "Drei getrennte Buchstaben")
floor = lid.triangles_center
floor = floor[(abs(floor[:,0])<5) & (abs(floor[:,1])<19.5) & (floor[:,2]>29.1)]
check(abs(P["depth"]-floor[:,2].min()-0.55)<0.001 and slice_xy(lid,29.35).covers(letters), "Gravurtiefe 0,55 mm mit geschlossenem Boden")
check(all(slice_xy(lid,z).intersection(box(-0.2,y-0.2,0.2,y+0.2)).is_empty
          for z in (28.3,29.7) for y in (23.3,-23.25)), "Lichtfenster oben und unten offen")
base = meshes["bottom"]
check(slice_xy(base,18.5).covers(box(18.21,8,18.99,21)) and slice_xy(base,18.5).covers(box(12.86,14,18.9,15)), "Geschlossene Membran und Druckstift")
def empty_envelope(mesh, lower, upper):
    # Clip the entire triangle surface against the six faces of the envelope.
    # A fully buried envelope also needs a cross-section containment check.
    inside = mesh.copy()
    for axis in np.eye(3):
        for normal, origin in [(axis, lower), (-axis, upper)]:
            inside = inside.slice_plane(origin, normal)
            if inside.is_empty:
                return not slice_xy(mesh, (lower[2]+upper[2])/2).intersects(
                    box(lower[0], lower[1], upper[0], upper[1]))
    return False

check(empty_envelope(base, [-12.5,-24,11.501], [12.5,24,25.0])
      and lid.bounds[0,2] > 25.0, "Freiraum 25 x 48 x 13,5 an den Auflagen (1 Mikrometer Kontaktspiel)")
check(empty_envelope(base, [-20,-22.5,2.1], [20,22.5,7.1]), "Gurtvolumen 45 x 5 mm frei")
check(all(not slice_xy(base,z).intersects(box(-20,-22.5,20,22.5)) for z in np.linspace(2.1,7.1,21)), "Durchzug 45 x 5 mm")
check(all(slice_xy(base,z).intersection(slice_xy(lid,z)).area < 0.001 for z in (25.6,26.8,27.5)),
      "Deckel und Boden an den Pruefschnitten kollisionsfrei")
plug = meshes["usb_flap"].copy()
plug.apply_transform(np.array([[1,0,0,0],[0,0,-1,P["length"]/2],[0,1,0,P["usb_z_center"]],[0,0,0,1]]))
check(all(slice_xy(base,z).intersection(slice_xy(plug,z)).area < 0.001 for z in (17.5,18.6,20.5,21.9,24.9,26.2)),
      "USB-Stopfen an den Pruefschnitten kollisionsfrei")
a = trimesh.load_mesh(OUT / "assembly.stl").extents
check(all(abs(v - w) <= 0.05 for v, w in zip(a, (38.75, 72, 38))), f"Bounding-Box {a.round(3).tolist()} = 38,75 x 72 x 38,0")

h = P["cav_z1"] - P["cav_z0"]
check(h >= P["board_t"] + 2*P["air"], f"Innenraumhoehe {h} >= Module + Luft")
check(P["cav_x"] >= P["stick_w"] + 2*P["air"] and P["cav_y1"]-P["cav_y0"] >= P["stick_l"]+2*P["air"], "Luftkammer ohne Auflager")
check(P["chan_y"] >= P["strap_w"] + 1.5, f"Kanalbreite {P['chan_y']} >= Strap {P['strap_w']} + 1,5")
check(P["chan_z"] >= P["strap_t"] + 0.5, f"Kanalhoehe {P['chan_z']} nominal >= Strap {P['strap_t']} + 0,5")
check(min(P["back_skin"], P["front_wall"], P["chan_z0"], P["depth"] - P["cav_z1"]) >= 1.5, "Grundwaende >= 1,5 mm ohne Membran, Gravuren und Nuten")
check(abs(P["cav_z0"] - P["chan_z0"] - P["chan_z"] - P["bridge"]) < 1e-9 and P["bridge"] == 2.5, "Bruecke 2,5")
check(P["usb_z_center"] + P["usb_h"] / 2 < P["split_z"] - P["groove_d"], "USB-Bohrung beruehrt die Klebenut nicht")

# cord length: rounded rectangle through the middle of the O-ring groove
w, hh, r = (P["plug_w"] - P["oring_d"], P["plug_h"] - P["oring_d"], P["usb_r"] - P["oring_d"] / 2)
mid = 2 * (w + hh) - 8 * r + 2 * math.pi * r
print(f"Schnurlaenge: {mid:.1f} + 3 = {mid + 3:.1f} mm")
(OUT / "report.json").write_text(json.dumps({"parts": parts, "cord_mm": round(mid + 3, 1), "ok": not failed}, indent=1))
print("CAD OK" if not failed else f"CAD FEHLGESCHLAGEN: {failed}")
sys.exit(bool(failed))

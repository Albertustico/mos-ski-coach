"""Replace the M A L engraving on the two front plates with the Alto mark.

The checked print meshes in cad/ are the base, not a new OpenSCAD render, so every
other surface stays the one that was already checked. Results go to cad/alto/ only.
Requires numpy, scipy, trimesh, networkx, rtree, shapely, mapbox_earcut, manifold3d.
"""
from pathlib import Path
import hashlib, json, re, shutil, subprocess, sys, tempfile
import numpy as np
import trimesh as tm
from shapely.affinity import affine_transform
from shapely.geometry import Point, Polygon
from shapely.ops import unary_union

here = Path(__file__).resolve().parent
cad = here.parent
FACE = 30.0          # outer face, mm, same datum as mos_capsule.scad
DEPTH = 0.8          # JLC3DP minimum for engraved MJF nylon detail
MIN_DETAIL = 0.8     # same rule, applied to grooves and to the ridge between them
MIN_WALL = 1.5       # JLC3DP MJF nylon wall at 50 x 50 mm
WIDTH = 15.0         # mark width, mm
CENTRE = (0.0, 6.0)  # mark centre on the face, mm
OLD_AREA = tm.creation.box(bounds=[[-4.2, -10.0, 29.2], [4.2, 20.0, FACE]])  # holds all of M A L
UNCHANGED = "body_shell hinged_clip usb_flap light_pipe metal_latch".split()
errors = []


def check(ok, label):
    print("OK  " if ok else "FAIL", label)
    if not ok:
        errors.append(label)


def svg_polygons(path):
    """Closed outlines of the brand SVG. Handles the M L H V Q Z commands it uses."""
    polygons = []
    for d in re.findall(r'<path d="([^"]+)"', path.read_text()):
        tokens = re.findall(r"[A-Za-z]|-?[\d.]+", d)
        points, i, command = [], 0, None

        def number():
            nonlocal i
            i += 1
            return float(tokens[i - 1])

        while i < len(tokens):
            if tokens[i].isalpha():
                command = tokens[i]
                i += 1
            if command == "Z":
                polygons.append(Polygon(points))
                points = []
            elif command in "ML":
                points.append((number(), number()))
            elif command == "H":
                points.append((number(), points[-1][1]))
            elif command == "V":
                points.append((points[-1][0], number()))
            elif command == "Q":
                p0, p1 = np.array(points[-1]), np.array((number(), number()))
                p2 = np.array((number(), number()))
                for t in np.linspace(0, 1, 25)[1:]:
                    points.append(tuple((1 - t) ** 2 * p0 + 2 * t * (1 - t) * p1 + t ** 2 * p2))
            else:
                raise ValueError(f"SVG command {command} is not supported")
        if points:
            raise ValueError("open path in " + path.name)
    return polygons


def boolean(kind, meshes):
    return getattr(tm.boolean, kind)(meshes, engine="manifold", check_volume=False)


def bodies(mesh):
    """Bounds of the real parts. Subtracting identical surfaces leaves slivers near 1e-13 mm3."""
    return np.array([b.bounds for b in mesh.split(only_watertight=False) if abs(b.volume) > 1e-6])


def xor_volume(a, b):
    return sum(abs(boolean("difference", pair).volume) for pair in ([a, b], [b, a]))


# Mark in face coordinates. SVG y points down, the mark stays upright towards USB (+Y).
raw = svg_polygons(here / "ALTO_ENGRAVING_BLACK.svg")
x0, y0, x1, y1 = unary_union(raw).bounds
s = WIDTH / (x1 - x0)
mark = [affine_transform(p, [s, 0, 0, -s, CENTRE[0] - s * (x0 + x1) / 2, CENTRE[1] + s * (y0 + y1) / 2])
        for p in raw]
outline = unary_union(mark)
ridge = mark[0].distance(mark[1])
# What a round MIN_DETAIL tool cannot reach must be sharp corner tips only.
opened = outline.buffer(-MIN_DETAIL / 2).buffer(MIN_DETAIL / 2, quad_segs=64)
lost = outline.difference(opened.buffer(1e-6))
tips = list(getattr(lost, "geoms", [lost]))
corners = [Point(c) for p in mark for c in p.exterior.coords]
check(all(p.is_valid for p in raw) and len(raw) == 2, "two closed, valid logo outlines")
check(len(opened.geoms) == 2 and all(min(c.distance(t) for c in corners) < 1e-6 for t in tips),
      f"grooves at least {MIN_DETAIL} mm wide apart from corner tips ({lost.area:.3f} mm2)")
check(ridge >= MIN_DETAIL, f"ridge between the two parts {ridge:.2f} mm")

cutters = []
for p in mark:
    cutter = tm.creation.extrude_polygon(p, DEPTH + 1, engine="earcut")
    cutters.append(cutter.apply_translation([0, 0, FACE - DEPTH]))
bx = outline.bounds
new_area = tm.creation.box(bounds=[[bx[0] - .01, bx[1] - .01, FACE - DEPTH - .001],
                                   [bx[2] + .01, bx[3] + .01, FACE + .001]])
allowed = boolean("union", [OLD_AREA, new_area])
inside = [Point(x, y) for x in np.arange(bx[0], bx[2], .25) for y in np.arange(bx[1], bx[3], .25)]
inside = np.array([(p.x, p.y) for p in inside if outline.buffer(-.05).contains(p)])

report = {"mark_mm": [round(bx[2] - bx[0], 2), round(bx[3] - bx[1], 2)], "centre_mm": CENTRE,
          "depth_mm": DEPTH, "ridge_mm": round(ridge, 3), "plates": {}}
for side in ("left", "right"):
    name = f"front_plate_{side}"
    old = tm.load_mesh(cad / f"{name}.stl")
    plain = boolean("union", [old, OLD_AREA])
    new = boolean("difference", [plain, *cutters])
    file = here / f"{name}_alto.stl"
    # ASCII as in the existing set, the preview renderer reads only that.
    with file.open("w", newline="\n") as f:
        f.write(f"solid {name}_alto\n")
        for n, t in zip(new.face_normals, new.triangles):
            f.write("facet normal %.6g %.6g %.6g\nouter loop\n" % tuple(n))
            f.writelines("vertex %.9g %.9g %.9g\n" % tuple(v) for v in t)
            f.write("endloop\nendfacet\n")
        f.write(f"endsolid {name}_alto\n")

    # From here on only the written file is examined.
    new = tm.load_mesh(file)
    check(new.is_volume and new.is_winding_consistent and new.body_count == 1, f"{side}: one closed solid")
    check(np.allclose(new.bounds, old.bounds, atol=1e-6), f"{side}: same outer dimensions")
    outside = xor_volume(boolean("difference", [old, allowed]), boolean("difference", [new, allowed]))
    check(outside < 1e-3, f"{side}: difference outside both engraving areas {outside:.6f} mm3")
    added = bodies(boolean("difference", [new, old]))
    removed = bodies(boolean("difference", [old, new]))
    check(added[:, 0, 2].min() > 29.4 and removed[:, 0, 2].min() > FACE - DEPTH - 1e-3
          and max(added[:, 1, 2].max(), removed[:, 1, 2].max()) < FACE + 1e-3,
          f"{side}: all changes lie between Z {FACE - DEPTH:.2f} and {FACE:.2f}")
    expected = plain.volume - outline.area * DEPTH
    check(abs(new.volume - expected) < 1e-2, f"{side}: M A L filled, mark cut to full depth")
    # Wall left under the engraving, measured by rays from the front.
    start = np.column_stack([inside, np.full(len(inside), FACE + 1)])
    hits, rays, _ = new.ray.intersects_location(start, np.tile([0., 0., -1.], (len(start), 1)))
    walls, floors = [], []
    for i in range(len(start)):
        z = np.unique(hits[rays == i][:, 2].round(5))[::-1]
        floors.append(z[0])
        walls.append(z[0] - z[1])
    check(np.allclose(floors, FACE - DEPTH, atol=1e-3), f"{side}: engraving {DEPTH} mm deep")
    check(min(walls) >= MIN_WALL, f"{side}: wall under the engraving {min(walls):.2f} mm")
    report["plates"][name] = {
        "size_mm": new.extents.round(3).tolist(), "volume_before_mm3": round(old.volume, 3),
        "volume_after_mm3": round(new.volume, 3), "difference_outside_engraving_mm3": round(outside, 6),
        "min_wall_under_engraving_mm": round(float(min(walls)), 3),
        "sha256": hashlib.sha256(file.read_bytes()).hexdigest()}

# The existing acceptance test on the whole kit with both new plates, in a temporary copy.
with tempfile.TemporaryDirectory() as tmp:
    kit = Path(tmp) / "cad"
    (kit / "out/pro").mkdir(parents=True)
    shutil.copy(cad / "validate_cad.py", kit)
    for part in UNCHANGED:
        shutil.copy(cad / f"{part}.stl", kit)
    for side in ("left", "right"):
        shutil.copy(here / f"front_plate_{side}_alto.stl", kit / f"front_plate_{side}.stl")
    run = subprocess.run([sys.executable, kit / "validate_cad.py"], capture_output=True, text=True)
    passed = run.stdout.count("OK ")
    failed = [line[5:] for line in run.stdout.splitlines() if line.startswith("FAIL")]
# Its two checks for the 0.55 mm depth of the old letters must fail, everything else must pass.
check(failed == ["0.55 mm MAL"] * 2 and passed > 60,
      f"validate_cad.py: {passed} checks passed, {len(failed)} failed (old M A L depth) {run.stderr[-300:]}")
report["validate_cad"] = {"passed": passed, "failed": failed}
report["unchanged_parts_sha256"] = {
    p: hashlib.sha256((cad / f"{p}.stl").read_bytes()).hexdigest() for p in UNCHANGED}
report["errors"] = errors
(here / "report.json").write_text(json.dumps(report, indent=2) + "\n")
sys.exit(bool(errors))

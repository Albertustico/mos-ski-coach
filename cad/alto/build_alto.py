"""Build the Alto housing (shell, left and right front plate) from the checked print meshes in cad/.

Everything the parts touch comes unchanged from the existing meshes: cavity, seal, screws, seam
plane, hinge, catch, USB, button and light window. New is only the outer skin: a crowned front
that runs into the sides, a softer rear edge below the cavity, the Alto mark and an
L or R. The M A L letters, the hairline groove and the side letter in the seam are filled.
Results go to cad/alto/ only.

    python build_alto.py                 build and check the three parts
    python build_alto.py --raised DIR    also write the raised-mark comparison to DIR

Requires numpy, scipy, trimesh, networkx, embreex, shapely, mapbox_earcut, manifold3d.
"""
from pathlib import Path
import hashlib, json, re, shutil, subprocess, sys, tempfile
import numpy as np
import trimesh as tm
from shapely import contains_xy
from shapely.affinity import affine_transform, rotate, translate
from shapely.geometry import LineString, Point, Polygon, box
from shapely.ops import unary_union

here = Path(__file__).resolve().parent
cad = here.parent
OLD_FACE = 30.0      # outer face of the existing plate, mm, datum of mos_capsule.scad
FACE = 30.6          # new crowned face
SPLIT = 27.6         # plane where shell and plate meet
SEAM = 0.4           # existing shadow gap, kept: the parts must meet on the inner land, not on the visible rim
BACK = 4.25          # rear face of the shell
FLOOR = 10.0         # cavity floor. The rear edge is rounded only below it.
DEPTH = 0.8          # JLC3DP minimum depth for engraved MJF nylon detail
MIN_DETAIL = 0.8     # same rule for the width of grooves and ridges
MIN_WALL = 1.85      # wall the M A L plate had under its letters
MARK_WIDTH = 12.5
MARK_CENTRE = (0.0, 9.0)
SIDE_CENTRE = (0.0, -25.0)
STROKE = 0.86        # L and R
WINDOW = (0.0, -15.0, -19.0)  # x, y, rotation of the light window
UNCHANGED = "hinged_clip usb_flap light_pipe metal_latch".split()


def rounded(w, h, r):
    """w x h rectangle with corner radius r, like rr() in mos_capsule.scad."""
    return box(-w / 2 + r, -h / 2 + r, w / 2 - r, h / 2 - r).buffer(r, quad_segs=60)


def plan(inset):
    return rounded(38 - 2 * inset, 72 - 2 * inset, 12 - inset)


def window(grow):
    x, y, a = WINDOW
    return translate(rotate(rounded(2.2 + 2 * grow, 6.5 + 2 * grow, 0.7 + grow), a, origin=(0, 0)), x, y)


def prism(polygon, z0, z1):
    return tm.creation.extrude_polygon(polygon, z1 - z0, engine="earcut").apply_translation([0, 0, z0])


def skin(contours):
    """Convex solid through stacked outlines, given as (outline, z)."""
    return tm.convex.convex_hull(np.vstack([
        np.column_stack([np.array(p.exterior.coords), np.full(len(p.exterior.coords), z)]) for p, z in contours]))


def front_skin():
    """Old 3.5 mm edge, continued into a wide flat crown instead of ending at a plane face."""
    old = [(plan(3.5 * (1 - np.cos(a))), 26.5 + 3.5 * np.sin(a)) for a in np.radians(np.arange(0, 90, 1.5))]
    crown = []
    for t in np.linspace(0, 1, 25):
        # Outline shrinks towards the face while its corners get rounder.
        w, h, k = 31.4 - 9.4 * t, 65.4 - 10.4 * t, 9.5 + 1.4 * t
        crown.append((rounded(w, h, min(k, w / 2 - .01)), 29.96 + (FACE - 29.96) * np.sqrt(1 - (1 - t) ** 2)))
    return skin([(plan(0), 20.0), *old, *crown])


def rear_skin():
    """Rear edge as an ellipse, 3.6 mm in and up to the cavity floor. Side walls beside the cavity stay."""
    angles = np.radians(np.arange(0, 90.1, 1.5))
    rows = [(plan(3.6 * (1 - np.cos(a))), FLOOR - (FLOOR - BACK) * np.sin(a)) for a in angles]
    return skin([(plan(0), FLOOR + 10), *rows])


def taper(low, high, z0, z1):
    """Convex solid between two outlines."""
    points = [np.column_stack([np.array(p.exterior.coords), np.full(len(p.exterior.coords), z)])
              for p, z in ((low, z0), (high, z1))]
    return tm.convex.convex_hull(np.vstack(points))


def boolean(kind, meshes):
    return getattr(tm.boolean, kind)(meshes, engine="manifold", check_volume=False)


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


def alto_mark():
    # SVG y points down. The mark stays upright towards USB (+Y) and is never mirrored.
    raw = svg_polygons(here / "ALTO_ENGRAVING_BLACK.svg")
    x0, y0, x1, y1 = unary_union(raw).bounds
    s = MARK_WIDTH / (x1 - x0)
    cx, cy = MARK_CENTRE
    return [affine_transform(p, [s, 0, 0, -s, cx - s * (x0 + x1) / 2, cy + s * (y0 + y1) / 2]) for p in raw]


def side_letter(side):
    """L or R, 4.5 mm high, one stroke width."""
    h, s = 4.5, STROKE
    if side == "left":
        shape = LineString([(s / 2, h), (s / 2, s / 2), (3.0, s / 2)]).buffer(s / 2, cap_style="flat", join_style="mitre")
    else:
        top, mid, r = h - s / 2, 2.27, (h - s / 2 - 2.27) / 2
        arc = [(1.9 + r * np.sin(a), (top + mid) / 2 + r * np.cos(a)) for a in np.linspace(0, np.pi, 33)]
        bowl = LineString([(s / 2, top), *arc, (s / 2, mid)]).buffer(s / 2, cap_style="flat", join_style="mitre")
        leg = LineString([(1.55, mid), (3.05, -0.6)]).buffer(s / 2, cap_style="flat")
        shape = unary_union([box(0, 0, s, h), bowl, leg]).intersection(box(0, 0, 4, h))
    x0, y0, x1, y1 = shape.bounds
    return translate(shape, SIDE_CENTRE[0] - (x0 + x1) / 2, SIDE_CENTRE[1] - (y0 + y1) / 2)


def blank(old):
    """Existing plate without any lettering, under the new front skin."""
    front = front_skin()
    ring = plan(-1).difference(plan(2.5))
    land = plan(0.65).difference(plan(2.5))
    top, edge, lip = (boolean("intersection", [front, prism(p, z, 40)]) for p, z in (
        (plan(-1), 29.0), (ring, SPLIT + SEAM / 2), (land, SPLIT)))
    # The light window keeps its size at the old face and opens towards the new one.
    opening = boolean("union", [prism(window(0.01), 28.5, OLD_FACE),
                                taper(window(0.01), window(0.71), OLD_FACE, FACE + 0.1)])
    top = boolean("difference", [top, opening])
    return boolean("union", [old, top, edge, lip])


def shell(old):
    """Existing shell with the softer rear edge."""
    rim = boolean("intersection", [front_skin(), prism(plan(-1).difference(plan(0.7)), SPLIT - 0.3, SPLIT - SEAM / 2)])
    waste = boolean("difference", [prism(plan(-0.4), BACK - 0.3, FLOOR), rear_skin()])
    # Hinge ears and the catch for the steel hook keep their full footing.
    keep = [prism(Polygon([(-9.5, 20), (9.5, 20), (9.5, 33), (-9.5, 33)]), -10, 20),
            prism(Polygon([(-7.2, -40), (7.2, -40), (9.2, -30), (-9.2, -30)]), -10, 20)]
    return boolean("difference", [boolean("union", [old, rim]), boolean("difference", [waste, *keep])])


def write_stl(mesh, file):
    # ASCII as in the existing set, preview.cpp reads only that.
    with file.open("w", newline="\n") as f:
        f.write(f"solid {file.stem}\n")
        for n, t in zip(mesh.face_normals, mesh.triangles):
            f.write("facet normal %.6g %.6g %.6g\nouter loop\n" % tuple(n))
            f.writelines("vertex %.9g %.9g %.9g\n" % tuple(v) for v in t)
            f.write("endloop\nendfacet\n")
        f.write(f"endsolid {file.stem}\n")


def thickness(mesh, points):
    """Material along Z from the outside to the first inner surface, NaN where there is none."""
    start = np.column_stack([points, np.full(len(points), 40.0)])
    hits, rays, _ = mesh.ray.intersects_location(start, np.tile([0.0, 0.0, -1.0], (len(start), 1)))
    result = np.full(len(points), np.nan)
    order = np.lexsort((-hits[:, 2], rays))
    hits, rays = hits[order, 2], rays[order]
    first = np.unique(rays, return_index=True)[1]
    for a, b in zip(first, [*first[1:], len(rays)]):
        z = np.unique(hits[a:b].round(5))[::-1]
        if len(z) > 1:
            result[rays[a]] = z[0] - z[1]
    return result


def main():
    errors = []

    def check(ok, label):
        print("OK  " if ok else "FAIL", label)
        if not ok:
            errors.append(label)

    mark = alto_mark()
    ridge = mark[0].distance(mark[1])
    check(len(mark) == 2 and all(p.is_valid for p in mark), "two closed, valid logo outlines")
    check(ridge >= MIN_DETAIL, f"ridge inside the mark {ridge:.2f} mm")
    report = {"mark_mm": [round(float(np.ptp(np.array(unary_union(mark).bounds)[[i, i + 2]])), 2) for i in (0, 1)],
              "engraving_depth_mm": DEPTH, "ridge_mm": round(ridge, 3), "plates": {}}
    gx, gy = np.meshgrid(np.arange(-19, 19.01, 0.2), np.arange(-36, 36.01, 0.2))
    grid = np.column_stack([gx.ravel(), gy.ravel()])
    old = tm.load_mesh(cad / "body_shell.stl")
    file = here / "body_shell_alto.stl"
    write_stl(shell(old), file)
    new = tm.load_mesh(file)
    check(new.is_volume and new.is_winding_consistent and new.body_count == 1, "shell: one closed solid")
    check(np.allclose(new.bounds, old.bounds, atol=1e-6), "shell: same outer dimensions")
    # Everything but the outer skin: 0.7 mm inside the rim, 3.6 mm inside the rear edge, all above the floor.
    core = boolean("union", [prism(plan(0.7), FLOOR, 40), prism(plan(3.6), -10, FLOOR + .1),
                             prism(plan(-3), FLOOR, SPLIT - 0.21)])
    parts = [boolean("intersection", [m, core]) for m in (old, new)]
    change = sum(abs(boolean("difference", pair).volume) for pair in (parts, parts[::-1]))
    check(change < 1e-3, f"shell: change in cavity, seal, screws, hinge, USB and button {change:.6f} mm3")
    # Shortest distance from the cavity edge to the rounded rear edge, against the plain 4.5 mm side wall.
    edge = np.array([(sx * 14.5, y, FLOOR) for sx in (-1, 1) for y in np.arange(-24, 24.1, 1)]
                    + [(x, sy * 26.0, FLOOR) for sy in (-1, 1) for x in np.arange(-13, 13.1, 1)])
    near = float(np.abs(tm.proximity.signed_distance(rear_skin(), edge)).min())
    check(near >= 4.499, f"shell: at least {near:.2f} mm between cavity and rounded rear edge")
    report["body_shell_alto"] = {"size_mm": new.extents.round(3).tolist(), "volume_mm3": round(new.volume, 1),
                                 "volume_before_mm3": round(old.volume, 1),
                                 "min_wall_cavity_to_rear_edge_mm": round(near, 3), "seam_gap_mm": SEAM,
                                 "sha256": hashlib.sha256(file.read_bytes()).hexdigest()}
    raised = Path(sys.argv[sys.argv.index("--raised") + 1]) if "--raised" in sys.argv else None

    for side in ("left", "right"):
        name = f"front_plate_{side}"
        old = tm.load_mesh(cad / f"{name}.stl")
        plain = blank(old)
        shapes = [*mark, side_letter(side)]
        cut = unary_union(shapes)
        # A round tool of the minimum width may only miss sharp corner tips.
        lost = cut.difference(cut.buffer(-MIN_DETAIL / 2).buffer(MIN_DETAIL / 2 + 1e-6, quad_segs=64))
        corners = [Point(c) for p in shapes for c in p.exterior.coords]
        check(all(min(c.distance(t) for c in corners) < 1e-6 for t in getattr(lost, "geoms", [lost]))
              and lost.area < 0.05 * cut.area, f"{side}: strokes at least {MIN_DETAIL} mm apart from corner tips")
        new = boolean("difference", [plain, *[prism(p, FACE - DEPTH, FACE + 1) for p in shapes]])
        file = here / f"{name}_alto.stl"
        write_stl(new, file)
        if raised:
            write_stl(boolean("union", [plain, *[prism(p, FACE - 0.3, FACE + DEPTH) for p in shapes]]),
                      raised / f"{name}_raised.stl")

        # From here on only the written file is examined.
        new = tm.load_mesh(file)
        check(new.is_volume and new.is_winding_consistent and new.body_count == 1, f"{side}: one closed solid")
        check(np.abs(new.bounds[:, :2] - old.bounds[:, :2]).max() < 0.1 and np.abs(new.bounds[1, :2]).max() < 36 and abs(new.bounds[0, 2] - 22) < 1e-6
              and abs(new.bounds[1, 2] - FACE) < 1e-6, f"{side}: outline within 0.1 mm of the old one and inside the shell, face at Z {FACE}")
        under = [boolean("intersection", [m, tm.creation.box(bounds=[[-30, -50, 20], [30, 50, SPLIT]])]) for m in (old, new)]
        moved = sum(abs(boolean("difference", pair).volume) for pair in (under, under[::-1]))
        check(moved < 1e-3, f"{side}: change below the seam plane, bosses and threads {moved:.6f} mm3")
        # Old material may be missing only inside the new engraving.
        zone = prism(cut.buffer(0.001), FACE - DEPTH - 0.001, FACE + 1) if cut.geom_type == "Polygon" else \
            boolean("union", [prism(p.buffer(0.001), FACE - DEPTH - 0.001, FACE + 1) for p in shapes])
        missing = abs(boolean("difference", [old, new, zone]).volume)
        check(missing < 1e-3, f"{side}: old material removed outside the engraving {missing:.6f} mm3")
        # Below the lettering only the seam and the side letter cut through the edge may have been filled.
        inner = tm.creation.box(bounds=[[-30, -50, 20], [30, 50, 28.99]])
        rim = boolean("union", [tm.creation.box(bounds=[[-20, 9, SPLIT - .01], [-15.4, 15, 29.2]]),
                                prism(plan(-1).difference(plan(0.66)), SPLIT, 27.81)])
        added = abs(boolean("difference", [boolean("intersection", [new, inner]), old, rim]).volume)
        check(added < 1e-2, f"{side}: material added below the old lettering {added:.6f} mm3")
        t_old, t_new = thickness(old, grid), thickness(new, grid)
        solid = ~np.isnan(t_old) & ~np.isnan(t_new)
        engraved = contains_xy(cut.buffer(-0.02), grid[:, 0], grid[:, 1]) & solid
        clear = solid & ~contains_xy(cut.buffer(0.02), grid[:, 0], grid[:, 1])
        wall = float(t_new[engraved].min())
        check(wall >= MIN_WALL, f"{side}: wall under the engraving {wall:.2f} mm")
        worst = float((t_new - t_old)[clear].min())
        check(worst > -1e-3, f"{side}: nowhere else thinner than before (smallest change {worst:.4f} mm)")
        report["plates"][name + "_alto"] = {
            "size_mm": new.extents.round(3).tolist(), "volume_mm3": round(new.volume, 1),
            "volume_before_mm3": round(old.volume, 1), "min_wall_under_engraving_mm": round(wall, 3),
            "old_material_removed_outside_engraving_mm3": round(missing, 6),
            "sha256": hashlib.sha256(file.read_bytes()).hexdigest()}

    # The existing acceptance test on the whole kit with the new parts, in a temporary copy.
    with tempfile.TemporaryDirectory() as tmp:
        kit = Path(tmp) / "cad"
        (kit / "out/pro").mkdir(parents=True)
        shutil.copy(cad / "validate_cad.py", kit)
        shutil.copy(here / "body_shell_alto.stl", kit / "body_shell.stl")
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
    return bool(errors)


if __name__ == "__main__":
    sys.exit(main())

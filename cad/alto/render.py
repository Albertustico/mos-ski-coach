"""Studio renders of the Alto sensor from the print meshes. Requires bpy, trimesh, scikit-image.

    python render.py OUTDIR [--raised DIR] [shot ...]

Shell and front plates come from cad/alto/, the other four parts from cad/. PLUS2, foam, screws,
pins and pads are simplified stand-ins at the sizes the order guide names. The ski boot is
scenery only, it is modelled freely and matches no real boot.
"""
from pathlib import Path
import sys
import bpy
import numpy as np
import trimesh as tm
from mathutils import Matrix, Vector

here = Path(__file__).resolve().parent
cad = here.parent
S = 0.1  # Blender units per mm
materials = {}


# ---------- materials ----------
def material(name, color, rough=0.5, metal=0.0, grain=0.0, emit=0.0, alpha=1.0):
    if name in materials:
        return materials[name]
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    n, links = m.node_tree.nodes, m.node_tree.links
    b = n["Principled BSDF"]
    b.inputs["Base Color"].default_value = (*color, 1)
    b.inputs["Roughness"].default_value = rough
    b.inputs["Metallic"].default_value = metal
    b.inputs["Alpha"].default_value = alpha
    if emit:
        b.inputs["Emission Color"].default_value = (*color, 1)
        b.inputs["Emission Strength"].default_value = emit
    if grain:
        noise, bump = n.new("ShaderNodeTexNoise"), n.new("ShaderNodeBump")
        noise.inputs["Scale"].default_value = 28
        noise.inputs["Detail"].default_value = 3
        bump.inputs["Strength"].default_value = grain
        bump.inputs["Distance"].default_value = 0.01
        coords = n.new("ShaderNodeTexCoord")
        links.new(coords.outputs["Object"], noise.inputs["Vector"])
        links.new(noise.outputs["Fac"], bump.inputs["Height"])
        links.new(bump.outputs["Normal"], b.inputs["Normal"])
    materials[name] = m
    return m


def nylon():
    return material("PA12 black", (0.021, 0.022, 0.024), 0.55, grain=0.45)


def rubber():
    return material("TPU black", (0.014, 0.014, 0.015), 0.42)


def steel():
    return material("316L", (0.56, 0.56, 0.57), 0.33, metal=1)


def lens(on):
    return material("lens lit", (1, 1, 1), 0.3, emit=2.2) if on else \
        material("lens", (0.75, 0.86, 0.92), 0.12, alpha=0.55)


# ---------- geometry ----------
def add(mesh, mat, pose=None, smooth=False):
    data = bpy.data.meshes.new("m")
    data.from_pydata((mesh.vertices * S).tolist(), [], mesh.faces.tolist())
    data.materials.append(mat)
    if smooth:
        data.shade_smooth()
    o = bpy.data.objects.new("o", data)
    bpy.context.collection.objects.link(o)
    if pose is not None:
        m = Matrix(np.asarray(pose).tolist())
        m.translation = m.translation * S
        o.matrix_world = m
    return o


def shift(x=0, y=0, z=0):
    return tm.transformations.translation_matrix([x, y, z])


def part(name):
    return tm.load_mesh(cad / f"{name}.stl")


def plate(side, raised=None):
    return tm.load_mesh(raised / f"front_plate_{side}_raised.stl" if raised else here / f"front_plate_{side}_alto.stl")


def rounded_box(w, h, d, r=1.0):
    from shapely.geometry import box
    p = box(-w / 2 + r, -h / 2 + r, w / 2 - r, h / 2 - r).buffer(r, quad_segs=12)
    return tm.creation.extrude_polygon(p, d, engine="earcut").apply_translation([0, 0, -d / 2])


def rod(d, length, axis="z"):
    c = tm.creation.cylinder(radius=d / 2, height=length, sections=48)
    if axis == "x":
        c.apply_transform(tm.transformations.rotation_matrix(np.pi / 2, [0, 1, 0]))
    return c


def sensor(side, pose=None, front=None, lit=True, shell=None, opened=0):
    pose = np.eye(4) if pose is None else pose
    # Clip and hook turn together about the hinge pin, as in validate_cad.py.
    swing = pose @ tm.transformations.rotation_matrix(np.radians(opened), [1, 0, 0], [0, 28, 0])
    add(shell or tm.load_mesh(here / "body_shell_alto.stl"), nylon(), pose)
    add(front or plate(side), nylon(), pose)
    add(part("hinged_clip"), nylon(), swing)
    add(part("usb_flap"), rubber(), pose)
    add(part("light_pipe"), lens(lit), pose)
    add(part("metal_latch"), steel(), swing)
    add(rod(2, 20, "x"), steel(), pose @ shift(0, 28, 0))


def plus2(pose):
    """M5StickC PLUS2, 48 x 24 x 13.5 mm. Outside size from the data sheet, details schematic."""
    add(rounded_box(24, 48, 13.5, 1.5), material("PC orange", (0.80, 0.20, 0.03), 0.4), pose)
    dark = material("glass", (0.01, 0.01, 0.012), 0.12)
    add(rounded_box(21, 38, 0.3, 1), dark, pose @ shift(0, 3.5, 6.8))
    add(rounded_box(14.9, 24.9, 0.1, 0.3), material("screen", (0.05, 0.09, 0.13), 0.2), pose @ shift(0, 8, 7.0))
    add(rounded_box(9, 5, 0.8, 2), dark, pose @ shift(0, -11, 7.1))
    add(rounded_box(9, 3.2, 0.4, 1.5), dark,
        pose @ shift(0, 24.1, 0) @ tm.transformations.rotation_matrix(np.pi / 2, [1, 0, 0]))


# ---------- scene ----------
def reset(back=(2.2, 2.22, 2.25)):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    materials.clear()
    sc = bpy.context.scene
    sc.render.engine = "CYCLES"
    sc.cycles.samples = 40
    sc.cycles.adaptive_threshold = 0.03
    sc.cycles.use_denoising = True
    sc.cycles.max_bounces = 6
    sc.view_settings.view_transform = "AgX"
    sc.view_settings.look = "AgX - Medium High Contrast"
    w = bpy.data.worlds.new("w")
    sc.world = w
    w.use_nodes = True
    n, links = w.node_tree.nodes, w.node_tree.links
    # The camera sees a plain backdrop, the parts are lit by a dimmer room.
    room, seen = n["Background"], n.new("ShaderNodeBackground")
    room.inputs[0].default_value, room.inputs[1].default_value = (0.9, 0.95, 1, 1), 0.35
    seen.inputs[0].default_value = (*back, 1)
    path, mix = n.new("ShaderNodeLightPath"), n.new("ShaderNodeMixShader")
    links.new(path.outputs["Is Camera Ray"], mix.inputs[0])
    links.new(room.outputs[0], mix.inputs[1])
    links.new(seen.outputs[0], mix.inputs[2])
    links.new(mix.outputs[0], n["World Output"].inputs[0])
    return sc


def look(location, target, up=(0, 1, 0)):
    z = (Vector(location) - Vector(target)).normalized()
    x = Vector(up).cross(z).normalized()
    y = z.cross(x)
    m = Matrix((x, y, z)).transposed().to_4x4()
    m.translation = Vector(location)
    return m


def light(location, target, size, power, up=(0, 1, 0), size_y=None):
    d = bpy.data.lights.new("l", "AREA")
    d.energy, d.size = power, size
    if size_y:
        d.shape, d.size_y = "RECTANGLE", size_y
    o = bpy.data.objects.new("l", d)
    bpy.context.collection.objects.link(o)
    o.matrix_world = look(location, target, up)
    o.visible_camera = False


def camera(direction, target, width_mm, size, up=(0, 1, 0), lens_mm=None, power=1.6, top=1.6):
    """Orthographic without lens_mm. width_mm is the visible width at the target."""
    sc = bpy.context.scene
    d = bpy.data.cameras.new("c")
    o = bpy.data.objects.new("c", d)
    bpy.context.collection.objects.link(o)
    t, v = Vector(target) * S, Vector(direction).normalized()
    distance = 60.0
    if lens_mm:
        d.lens = lens_mm
        distance = width_mm * S * lens_mm / 36
    else:
        d.type = "ORTHO"
        d.ortho_scale = width_mm * S
    d.sensor_fit = "HORIZONTAL"
    d.clip_end = 1000
    o.matrix_world = look(t + v * distance, t, up)
    sc.camera = o
    sc.render.resolution_x, sc.render.resolution_y = size
    # Softboxes follow the camera, so every view gets the same product light.
    m = o.matrix_world.to_3x3()
    x, y, z = m.col[0], m.col[1], m.col[2]
    light(t + x * -14 + y * 17 + z * 13, t, 14, 2600 * power, up)
    light(t + x * 17 + y * 4 + z * 5, t, 3, 1500 * power, up, 22)
    light(t + x * -17 + y * -3 + z * 2, t, 3, 900 * power, up, 20)
    light(t + y * 19 + z * -5, t, 16, 1300 * top, (0, 0, 1) if abs(up[1]) > 0.5 else (1, 0, 0), 4)
    return o


def shoot(name, out):
    if "--draft" in sys.argv:
        bpy.context.scene.render.resolution_percentage = 50
    bpy.context.scene.render.filepath = str(out / f"{name}.png")
    bpy.ops.render.render(write_still=True)


VIEWS = {  # direction towards the camera, visible width in mm
    "front": (0, 0, 1), "side": (1, 0, 0), "back": (0, 0, -1), "three_quarter": (0.62, 0.34, 0.9),
    "open_side": (0.93, 0.12, 0.35), "open_back": (0.62, 0.22, -0.75)}
OPEN = 45  # degrees, one of the angles checked for collisions


def view(name, side, out):
    reset()
    turned = name.startswith("open")
    sensor(side, opened=OPEN if turned else 0)
    centre = (0, -2, -6) if turned else (0, -2.5, 12)
    if turned or name == "three_quarter":
        camera(VIEWS[name], centre, 96 if turned else 80, (900, 1200), lens_mm=110)
    else:
        camera(VIEWS[name], centre, 75, (900, 1200))
    shoot(f"{side}_{name}", out)


def ground():
    o = add(tm.creation.box([3000, 3000, 1]), material("floor", (0.8, 0.8, 0.8), 0.7), shift(0, 0, -0.5))
    o.is_shadow_catcher = True


def pair(out):
    reset()
    turn = tm.transformations.rotation_matrix
    sensor("left", shift(-27, 0, 0) @ turn(0.22, [0, 1, 0]))
    sensor("right", shift(27, 0, 0) @ turn(-0.22, [0, 1, 0]))
    camera((0, 0.12, 1), (0, -2, 15), 150, (2000, 1350), lens_mm=100)
    shoot("pair", out)


def variants(out, raised):
    reset()
    turn = tm.transformations.rotation_matrix(0.55, [0, 1, 0]) @ tm.transformations.rotation_matrix(0.30, [1, 0, 0])
    sensor("left", shift(-60, 0, 0) @ turn, part("front_plate_left"), shell=part("body_shell"))
    sensor("left", turn)
    sensor("left", shift(60, 0, 0) @ turn, plate("left", raised))
    camera((0, 0, 1), (0, 0, 10), 205, (2100, 1050), lens_mm=140)
    shoot("variants", out)


def exploded(side, out):
    """Everything along the plate axis, spread in Z. Balloon anchors are written next to the image."""
    reset()
    anchors = {}

    def put(key, mesh, mat, x=0, y=0, z=0, anchor=None):
        add(mesh, mat, shift(x, y, z))
        if key:
            anchors[key] = np.asarray(anchor if anchor is not None else mesh.bounds.mean(axis=0)) + [x, y, z]

    foam = material("EPDM", (0.045, 0.045, 0.048), 0.95)
    cord = material("cord", (0.03, 0.03, 0.03), 0.7)
    put("plate", plate(side), nylon(), z=118, anchor=[0, 36, 29])
    put("pipe", part("light_pipe"), lens(False), z=93, anchor=[0, -10, 28])
    from shapely.geometry import box
    ring = box(-7, -24, 7, 24).buffer(12 - 1.65 - 0.075, quad_segs=40).exterior.buffer(0.5)
    put("cord", tm.creation.extrude_polygon(ring, 1, engine="earcut"), cord, z=111, anchor=[0, 34.2, 0])
    hole = tm.creation.extrude_polygon(box(-3.5, -20.5, 3.5, -9.5), 10, engine="earcut").apply_translation([0, 0, -5])
    front = tm.boolean.difference([rounded_box(29, 52, 2, 1.3), hole], engine="manifold")
    put("foam", front, foam, z=99, anchor=[0, 26, 0])
    plus2(shift(0, 0, 78))
    anchors["plus2"] = np.array([0, 24, 78])
    put(None, rounded_box(29, 52, 2, 1.3), foam, z=60)
    put("ballast", rounded_box(15, 15, 3, 0.5), steel(), z=47, anchor=[0, 7.5, 0])
    put("shell", tm.load_mesh(here / "body_shell_alto.stl"), nylon(), anchor=[0, 36, 8])
    put("flap", part("usb_flap"), rubber(), y=26, anchor=[6, 37, 25])
    for x in (-10.4, 10.4):
        for y in (-29, 29):
            put("screws" if x > 0 and y > 0 else None, rod(2, 20), steel(), x, y, -30, [0, 0, 0])
            put(None, rod(3.8, 1.6), steel(), x, y, -40.8)
    put("clip", part("hinged_clip"), nylon(), z=-62, anchor=[0, 31, -1])
    put("pin", rod(2, 20, "x"), steel(), 26, 28, -44, [10, 0, 0])
    for y in (-15, 0, 15):
        put("pads" if y == 0 else None, rounded_box(15, 5, 0.5, 0.4), foam, 0, y, -48, [7.5, 0, 0])
    put("latch", part("metal_latch"), steel(), y=-16, z=-62, anchor=[5.7, -40, 4])
    for x in (-3.5, 3.5):
        put("bolts" if x > 0 else None, rod(2, 8), steel(), x, -29, -82, [0, 0, 0])
        put(None, rod(3.8, 1.4), steel(), x, -29, -86.6)
        put(None, tm.creation.cylinder(radius=2.2, height=1.2, sections=6), steel(), x, -29, -52)
    # Compact the order by eye level: the axis runs from back left to front right.
    cam = camera((0.9, 0.42, 0.62), (0, 2, 30), 235, (2400, 1500))
    from bpy_extras.object_utils import world_to_camera_view
    bpy.context.view_layer.update()
    sc = bpy.context.scene
    rows = []
    for key, p in anchors.items():
        q = world_to_camera_view(sc, cam, Vector(p * S))
        rows.append(f"{key} {q.x * 2400:.0f} {(1 - q.y) * 1500:.0f}")
    (out / f"exploded_{side}.txt").write_text("\n".join(rows))
    shoot(f"exploded_{side}", out)


# ---------- ski boot, scenery only ----------
LEAN = np.radians(13)
UP = np.array([np.sin(LEAN), 0, np.cos(LEAN)])      # cuff axis, boot frame: X toe, Y left, Z up
FORE = np.array([np.cos(LEAN), 0, -np.sin(LEAN)])
ANKLE = np.array([0.0, 0, 95])
STRAP = 181.0                                       # height of the strap centre on the axis


def contour(a, b, p, n=240):
    t = np.linspace(0, 2 * np.pi, n, endpoint=False)
    c, s = np.cos(t), np.sin(t)
    r = (np.abs(c / a) ** p + np.abs(s / b) ** p) ** (-1 / p)
    return np.column_stack([r * c, r * s])


def cuff_ring(profile, inner):
    """Hollow loft on the cuff axis. profile rows: height, half length, half width, wall."""
    n, rings = 240, []
    rows = [(w, a, b) for w, a, b, _ in profile]
    rows += [(w, a - t, b - t) for w, a, b, t in reversed(profile)] if inner else []
    for w, a, b in rows:
        uv = contour(a, b, 2.9, n)
        rings.append(ANKLE + uv[:, :1] * FORE + uv[:, 1:] * [0, 1, 0] + w * UP)
    v, faces, k = np.vstack(rings), [], len(rings)
    for i in range(k if inner else k - 1):
        j = (i + 1) % k
        a = np.arange(n)
        b = (a + 1) % n
        faces += np.column_stack([i * n + a, i * n + b, j * n + b]).tolist()
        faces += np.column_stack([i * n + a, j * n + b, j * n + a]).tolist()
    return tm.Trimesh(v, faces, process=False)


def lower_shell():
    from skimage.measure import marching_cubes
    step = 2.0
    x, y, z = np.meshgrid(np.arange(-100, 250, step), np.arange(-66, 66, step), np.arange(-6, 190, step), indexing="ij")
    keys = [-84, -60, -20, 30, 90, 150, 195, 226]
    half = np.interp(x, keys, [30, 37, 40, 42, 46, 50, 46, 30])
    top = np.interp(x, keys, [120, 150, 156, 138, 108, 90, 80, 68])
    depth = np.where(z > 24, top - 24, 20)
    q = ((np.abs(y) / half) ** 3 + (np.abs(z - 24) / depth) ** 3) ** (1 / 3)
    foot = (q - 1) * 34
    ends = np.maximum(-84 - x + 0.0016 * y ** 2 * 6, x - 226 + 0.012 * y ** 2)
    k = 14.0
    f = np.log(np.exp(foot / k) + np.exp(ends / k)) * k - 4
    v, faces, _, _ = marching_cubes(f, 0, spacing=(step,) * 3)
    m = tm.Trimesh(v + [-100, -66, -6], faces)
    m.fix_normals()
    return tm.smoothing.filter_taubin(m, iterations=12)


def strip(surface, path, width, lift, thick):
    """Band laid along points projected on a surface, for buckle levers and ladders."""
    points = np.asarray(path, float)
    near, _, tri = tm.proximity.closest_point(surface, points)
    normal = surface.face_normals[tri]
    for _ in range(6):
        normal[1:-1] = (normal[:-2] + normal[1:-1] * 2 + normal[2:]) / 4
        near[1:-1] = (near[:-2] + near[1:-1] * 2 + near[2:]) / 4
    normal /= np.linalg.norm(normal, axis=1)[:, None]
    along = np.gradient(near, axis=0)
    across = np.cross(along, normal)
    across /= np.linalg.norm(across, axis=1)[:, None]
    w = np.broadcast_to(np.asarray(width, float), len(near))[:, None] / 2
    rings = [near + across * w * s + normal * h
             for s, h in ((-1, lift), (1, lift), (1, lift + thick * .7), (.7, lift + thick), (-.7, lift + thick), (-1, lift + thick * .7))]
    v = np.stack(rings, 1).reshape(-1, 3)
    n, faces = len(near), []
    for i in range(n - 1):
        for j in range(6):
            a, b = i * 6 + j, i * 6 + (j + 1) % 6
            faces += [[a, b, b + 6], [a, b + 6, a + 6]]
    for i in (0, (n - 1) * 6):
        faces += [[i, i + j, i + j + 1] for j in range(1, 5)]
    return tm.Trimesh(v, faces, process=False)


def boot(mirror, pose):
    white = material("boot shell", (0.62, 0.63, 0.64), 0.38)
    cuff = material("boot cuff", (0.70, 0.71, 0.72), 0.36)
    grey = material("boot sole", (0.10, 0.105, 0.11), 0.6)
    liner = material("boot liner", (0.16, 0.165, 0.17), 0.9)
    web = material("strap", (0.055, 0.057, 0.06), 0.85, grain=0.5)
    metal = material("buckle", (0.42, 0.43, 0.44), 0.35, metal=0.85)
    flip = np.diag([1.0, -1 if mirror else 1, 1, 1])

    def put(mesh, mat, smooth=True):
        mesh = mesh.copy().apply_transform(flip)
        o = add(mesh, mat, pose, smooth)
        if smooth:
            o.data.set_sharp_from_angle(angle=0.7)

    shell = lower_shell()
    collar = cuff_ring([(-32, 66, 50, 4), (0, 67, 51.5, 4), (60, 65, 50.5, 4), (120, 62, 46.5, 4),
                        (166, 61, 42.5, 4), (171, 60.4, 42, 3.2)], True)
    put(shell, white)
    put(collar, cuff)
    put(cuff_ring([(60, 56, 38, 9), (178, 57, 38.5, 9), (212, 58.5, 39.5, 9), (218, 57.5, 38.5, 7)], True), liner)
    # 45 x 5 mm power strap. The sensor clip needs the room between strap and cuff.
    put(cuff_ring([(STRAP - 22.5, 64, 53.25, 5), (STRAP + 22.5, 64, 53.25, 5)], True), web, True)
    for x0, x1, w in ((-88, 22, 72), (128, 238, 70)):
        put(rounded_box(x1 - x0, w, 19, 14).apply_translation([(x0 + x1) / 2, 0, 9.5]), grey)
    put(rounded_box(230, 60, 14, 20).apply_translation([70, 0, 16]), grey)

    def around(w, t0, t1, n=26):
        t = np.linspace(np.radians(t0), np.radians(t1), n)
        return ANKLE + np.outer(70 * np.cos(t), FORE) + np.outer(60 * np.sin(t), [0, 1, 0]) + w * UP

    for w in (92, 42):  # cuff buckles: ladder over the front, lever on the outside
        put(strip(collar, around(w, -20, 62), 13, 0.3, 2.2), metal)
        put(strip(collar, around(w, 48, 104), np.linspace(20, 12, 26), 2.4, 5), metal)
        put(strip(collar, around(w, 100, 118), 22, 0.2, 3), metal)
    for x in (86, 140):  # foot buckles
        t = np.linspace(-0.5, 1.25, 26)
        path = np.column_stack([np.full(26, x) - 10 * t, 60 * np.sin(t), 30 + 95 * np.cos(t)])
        put(strip(shell, path, 12, 0.3, 2.2), metal)
        put(strip(shell, path[14:], np.linspace(18, 11, 12), 2.2, 5), metal)
    for s in (1, -1):  # cuff pivot
        c = rod(20, 4).apply_transform(tm.transformations.rotation_matrix(np.pi / 2, [1, 0, 0]))
        put(c.apply_translation(ANKLE + [0, s * 52, 0] - 6 * UP), metal)


def on_strap(side):
    """Sensor pose on the outside of the strap: USB up, back of the housing against the band."""
    out = np.array([0.0, 1 if side == "left" else -1, 0])
    m = np.eye(4)
    m[:3, 0], m[:3, 1], m[:3, 2] = np.cross(UP, out), UP, out
    # The band occupies Z -0.75 to 4.25 of the sensor datum and 48.25 to 53.25 of the boot.
    m[:3, 3] = ANKLE + STRAP * UP + out * 49.0
    return m


def mounted(side, out):
    reset()
    boot(side == "right", np.eye(4))
    sensor(side, on_strap(side))
    ground()
    s = 1 if side == "left" else -1
    camera((0.42, s * 1.0, 0.30), (62, 0, 150), 400, (1300, 1300), (0, 0, 1), lens_mm=75, power=1.0, top=0.5)
    shoot(f"boot_{side}", out)


def closeup(side, out):
    reset()
    boot(side == "right", np.eye(4))
    sensor(side, on_strap(side))
    ground()
    s = 1 if side == "left" else -1
    camera((0.75, s * 1.0, 0.42), ANKLE + STRAP * UP + [0, s * 50, -6], 170, (1300, 1000), (0, 0, 1), lens_mm=85, power=1.0, top=0.5)
    shoot(f"closeup_{side}", out)


def main():
    args = sys.argv[1:]
    raised = None
    if "--raised" in args:
        i = args.index("--raised")
        raised = Path(args[i + 1])
        del args[i:i + 2]
    out = Path(args[0]).resolve()
    out.mkdir(parents=True, exist_ok=True)
    shots = {f"{s}_{v}": (view, v, s, out) for s in ("left", "right") for v in VIEWS}
    shots["pair"] = (pair, out)
    for s in ("left", "right"):
        shots[f"exploded_{s}"] = (exploded, s, out)
        shots[f"boot_{s}"] = (mounted, s, out)
        shots[f"closeup_{s}"] = (closeup, s, out)
    if raised:
        shots["variants"] = (variants, out, raised)
    for name in [a for a in args[1:] if a != "--draft"] or shots:
        f, *rest = shots[name]
        f(*rest)


if __name__ == "__main__":
    main()

"""Labelled sheets from the renders and the meshes: views, exploded view, drawing, wall map, materials.

    python sheets.py RENDERDIR OUTDIR

RENDERDIR is the output of render.py --raised. Requires Pillow, matplotlib and the packages of build_alto.py.
"""
from pathlib import Path
import sys
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
from matplotlib.collections import LineCollection
from matplotlib.colors import LinearSegmentedColormap
from matplotlib.patches import PathPatch
from matplotlib.path import Path as Outline
import numpy as np
import trimesh as tm
from PIL import Image, ImageDraw, ImageFont
from build_alto import FACE, cad, here, plan, thickness, window

plt.rcParams["font.family"] = ["Inter", "Liberation Sans", "DejaVu Sans"]
INK, MUTED, BACK = "#111111", "#666666", (232, 232, 233)
SIDES = {"left": ("Linker Sensor", "L"), "right": ("Rechter Sensor", "R")}
BLUE = LinearSegmentedColormap.from_list("wall", ["#cce3fd", "#84b9f3", "#338ced", "#1b64be", "#0e3d7e"])
SHARED = "hinged_clip usb_flap light_pipe metal_latch".split()


def font(size, bold=False):
    for name in (("Inter-SemiBold.otf", "LiberationSans-Bold.ttf", "DejaVuSans-Bold.ttf") if bold else
                 ("Inter-Regular.otf", "LiberationSans-Regular.ttf", "DejaVuSans.ttf")):
        for root in ("/usr/share/fonts/opentype/inter/", ""):
            try:
                return ImageFont.truetype(root + name, size)
            except OSError:
                pass
    raise SystemExit("no usable font")


def sheet(w, h, title, sub):
    im = Image.new("RGB", (w, h), "white")
    d = ImageDraw.Draw(im)
    d.text((60, 44), title, font=font(54, True), fill=INK)
    d.text((60, 116), sub, font=font(28), fill=MUTED)
    return im, d


def views(side, src, out):
    title, _ = SIDES[side]
    im, d = sheet(2400, 2260, title, "Render aus den Druckdateien. Gehäuse, Clip und Klappe sind auf beiden Seiten gleich.")
    for i, (key, label) in enumerate((("front", "Vorne"), ("three_quarter", "3/4-Ansicht"), ("side", "Seite mit Taste"),
                                      ("back", "Rückseite, Clip geschlossen"), ("open_back", "Clip 45° geöffnet"),
                                      ("open_side", "Clip 45° geöffnet, Seite"))):
        shot = Image.open(src / f"{side}_{key}.png").convert("RGB").resize((720, 960), Image.LANCZOS)
        x, y = 60 + i % 3 * 780, 180 + i // 3 * 1040
        im.paste(shot, (x, y))
        d.text((x, y + 972), label, font=font(28, True), fill=INK)
    im.save(out / f"{side}_ansichten.png")


def single(name, target, title, sub, src, out, labels=()):
    shot = Image.open(src / f"{name}.png").convert("RGB")
    im, d = sheet(shot.width + 120, shot.height + 240 + (70 if labels else 0), title, sub)
    im.paste(shot, (60, 180))
    for x, label in labels:
        d.text((60 + x * shot.width, 200 + shot.height), label, font=font(28, True), fill=INK, anchor="ma")
    im.save(out / f"{target}.png")


def boots(src, out):
    im, d = sheet(2400, 2260, "Montage am Skischuh",
                  "Darstellung. Der Schuh ist frei modelliert, am echten Schuh ist nichts geprüft. Sensor außen am 45-mm-Band, USB oben.")
    for i, side in enumerate(("right", "left")):
        x = 60 + i * 1150
        a = Image.open(src / f"boot_{side}.png").convert("RGB").resize((1130, 1130), Image.LANCZOS)
        b = Image.open(src / f"closeup_{side}.png").convert("RGB").resize((1130, 869), Image.LANCZOS)
        im.paste(a, (x, 180))
        im.paste(b, (x, 1330))
        d.text((x + 24, 200), "Rechter Schuh" if side == "right" else "Linker Schuh", font=font(32, True), fill=INK)
    im.save(out / "montage.png")


PARTS = [("plate", "Frontplatte {}, PA12"), ("pipe", "Lichtleiter, klares Harz"), ("cord", "Dichtschnur Ø 1 mm"),
         ("foam", "EPDM 2 mm vorn und hinten"), ("plus2", "M5StickC PLUS2, vereinfacht"),
         ("ballast", "Stahlplatte 15 × 15 × 3, optional"), ("shell", "Gehäuse, PA12"), ("flap", "USB-Klappe, TPU"),
         ("screws", "4 Schrauben M2 × 20"), ("pin", "Scharnierstift Ø 2 × 20"), ("pads", "3 Pads EPDM 0,5 mm"),
         ("clip", "Clip, PA12"), ("latch", "Haken, Edelstahl 316L"), ("bolts", "2 Schrauben M2 × 8 mit Muttern")]


def exploded(side, src, out):
    title, letter = SIDES[side]
    shot = Image.open(src / f"exploded_{side}.png").convert("RGB")
    im, d = sheet(shot.width, shot.height + 560, title + ", Explosionszeichnung",
                  "Neu sind Frontplatte (1) und Gehäuse (7). Kaufteile sind vereinfacht, die vier seitlichen EPDM-Streifen sind nicht gezeigt.")
    im.paste(shot, (0, 180))
    anchors = {k: (int(x), int(y)) for k, x, y in (r.split() for r in (src / f"exploded_{side}.txt").read_text().splitlines())}
    for i, (key, label) in enumerate(PARTS):
        x, y = anchors[key][0], anchors[key][1] + 180
        by = y - 85 if key != "latch" else y + 120
        bx = x + (55 if key in ("bolts", "pin", "clip", "screws") else -30)
        d.line((x, y, bx, by), fill=MUTED, width=3)
        d.ellipse((bx - 25, by - 25, bx + 25, by + 25), fill="white", outline=INK, width=3)
        d.text((bx, by), str(i + 1), font=font(26, True), fill=INK, anchor="mm")
        col, row = divmod(i, 5)
        d.text((60 + col * 790, shot.height + 220 + row * 62), str(i + 1), font=font(30, True), fill=INK)
        d.text((120 + col * 790, shot.height + 220 + row * 62), label.format(letter), font=font(30), fill=INK)
    im.save(out / f"{side}_explosion.png")


# ---------- drawing ----------
def visible_edges(mesh, right, up):
    """Feature and silhouette lines seen from right x up, hidden parts removed."""
    right, up = np.array(right, float), np.array(up, float)
    eye = np.cross(right, up)
    facing = mesh.face_normals @ eye
    pair = mesh.face_adjacency
    outline = (facing[pair[:, 0]] > 1e-4) != (facing[pair[:, 1]] > 1e-4)
    # Micrometre slivers left by the mesh booleans are no edges.
    real = (mesh.area_faces[pair] > 1e-4).all(axis=1)
    keep = ((mesh.face_adjacency_angles > np.radians(25)) | outline) & real
    ends = mesh.vertices[mesh.face_adjacency_edges[keep]]
    segments = []
    for a, b in ends:
        n = max(1, int(np.ceil(np.linalg.norm(b - a) / 0.5)))
        t = np.linspace(0, 1, n + 1)[:, None]
        p = a + (b - a) * t
        segments.append(np.stack([p[:-1], p[1:]], 1))
    segments = np.vstack(segments)
    start = segments.mean(axis=1) + eye * 0.02
    # Step slightly to all sides so that an edge on its own silhouette is not hidden by itself.
    seen = np.zeros(len(start), bool)
    for dx, dy in [(x * r, y * r) for r in (.012, .06) for x, y in ((1, 0), (-1, 0), (0, 1), (0, -1), (.7, .7), (-.7, .7), (.7, -.7), (-.7, -.7))]:
        seen |= ~mesh.ray.intersects_any(start + right * dx + up * dy, np.tile(eye, (len(start), 1)))
    s = segments[seen]
    return np.stack([s @ right, s @ up], -1)


def outline(mesh, z):
    """Outer contour at height z. The rounded edge has no single feature line that could be drawn."""
    flat = mesh.section(plane_origin=[0, 0, z], plane_normal=[0, 0, 1])
    return max(flat.discrete, key=lambda c: np.ptp(c[:, 0]) * np.ptp(c[:, 1]))[:, :2]


def dim(ax, a, b, off, text, vertical=False):
    """Dimension line with extension lines. Text sits on the line."""
    (x0, y0), (x1, y1) = a, b
    if vertical:
        for x, y in (a, b):
            ax.plot([x, off], [y, y], color=MUTED, lw=.45)
        p, q = (off, y0), (off, y1)
    else:
        for x, y in (a, b):
            ax.plot([x, x], [y, off], color=MUTED, lw=.45)
        p, q = (x0, off), (x1, off)
    ax.annotate("", p, q, arrowprops=dict(arrowstyle="<|-|>", lw=.7, color=INK, shrinkA=0, shrinkB=0, mutation_scale=7))
    ax.text((p[0] + q[0]) / 2, (p[1] + q[1]) / 2, text, ha="center", va="center", fontsize=8.5, color=INK,
            rotation=90 if vertical else 0, bbox=dict(fc="white", ec="none", pad=1.2))


def note(ax, at, to, text, ha="left"):
    ax.annotate(text, at, to, fontsize=8.5, color=INK, ha=ha, va="center",
                arrowprops=dict(arrowstyle="-|>", lw=.6, color=MUTED, shrinkA=2, shrinkB=0, mutation_scale=6))


def german(v, digits=1):
    return f"{v:.{digits}f}".replace(".", ",")


def drawing(out):
    parts = {"body_shell": tm.load_mesh(here / "body_shell_alto.stl"), **{n: tm.load_mesh(cad / f"{n}.stl") for n in SHARED}}
    plates = {s: tm.load_mesh(here / f"front_plate_{s}_alto.stl") for s in SIDES}
    kit = {s: tm.util.concatenate([*parts.values(), plates[s]]) for s in SIDES}
    lo, hi = kit["left"].bounds
    fig, axes = plt.subplots(2, 3, figsize=(19.5, 19.5), gridspec_kw=dict(hspace=.05, wspace=.02))
    names = ["Vorne, linker Sensor (L)", "Vorne, rechter Sensor (R)", "Seite mit Taste",
             "Rückseite", "Schnitt bei X 0", "Frontplatte, Einzelmaße"]
    looks = [("left", (1, 0, 0), (0, 1, 0)), ("right", (1, 0, 0), (0, 1, 0)), ("left", (0, 0, -1), (0, 1, 0)),
             ("left", (-1, 0, 0), (0, 1, 0))]
    for ax, name in zip(axes.flat, names):
        ax.set_aspect("equal")
        ax.axis("off")
        ax.set_title(name, fontsize=13, fontweight="semibold", loc="left", color=INK)
        ax.set_ylim(-58, 52)
        ax.set_xlim(-38, 38)
    for ax, (side, right, up) in zip(axes.flat, looks):
        ax.add_collection(LineCollection(visible_edges(kit[side], right, up), colors=INK, linewidths=.75))

    for ax in axes[0, :2]:
        dim(ax, (-19, 0), (19, 0), 44, "38,0")
        dim(ax, (-19, -36), (-19, 36), -26, "72,0", True)
        dim(ax, (6, lo[1]), (12, hi[1]), 28, german(hi[1] - lo[1]) + " mit Haken und Klappe", True)
    ax = axes[0, 2]  # horizontal axis is -Z
    ax.set_xlim(-50, 26)
    dim(ax, (-FACE, -20), (-4.25, -20), -48, german(FACE - 4.25, 2))
    dim(ax, (-FACE, -30), (-lo[2], -30), -54, german(FACE - lo[2]) + " mit Clip")
    note(ax, (-18.5, 16), (-44, 45), "Taste, Mitte Y 16 / Z 18,5\nsteht 0,55 über")
    dim(ax, (-4.25, 25), (0.75, 7), 45, "")
    ax.text(2.5, 45, "5,0 für das Band", fontsize=8.5, color=INK, va="center")
    ax = axes[1, 0]
    rim = outline(parts["body_shell"], 12) * [-1, 1]
    rim[(np.abs(rim[:, 0]) < 9) & (rim[:, 1] < 0)] = np.nan  # behind the hook
    ax.plot(*rim.T, color=INK, lw=.75)
    dim(ax, (-9, 0), (9, 0), -50, "18,0 Clip")
    dim(ax, (-10.4, -29), (10.4, -29), 44, "20,8 Schrauben M2")
    dim(ax, (-10.4, -29), (-10.4, 29), -27, "58,0 Schrauben M2", True)

    ax = axes[1, 1]
    ax.set_xlim(-50, 26)
    tones = {"body_shell": "#c9ccd1", "hinged_clip": "#dfe1e4", "usb_flap": "#9aa0a8", "light_pipe": "#d5e8f7",
             "metal_latch": "#8e949c", "plate": "#a9c9ee"}
    for name, mesh in {**parts, "plate": plates["left"]}.items():
        cut = mesh.section(plane_origin=[0.01, 0, 0], plane_normal=[1, 0, 0])
        flat = cut.to_2D(to_2D=np.array([[0, 0, -1, 0], [0, 1, 0, 0], [1, 0, 0, -.01], [0, 0, 0, 1.]]))[0]
        for p in flat.polygons_full:
            v, c = [], []
            for ring in (p.exterior, *p.interiors):
                q = np.array(ring.coords)
                v.append(q)
                c += [Outline.MOVETO] + [Outline.LINETO] * (len(q) - 2) + [Outline.CLOSEPOLY]
            ax.add_patch(PathPatch(Outline(np.vstack(v), c), fc=tones[name], ec=INK, lw=.7))
    ax.add_patch(plt.Rectangle((-25.5, -24), 13.5, 48, fill=False, ec="#c4500a", lw=1.1, ls=(0, (5, 3))))
    ax.text(-18.75, 0, "M5StickC PLUS2, 48 × 24 × 13,5\nPlatz gerechnet mit 25 mm Breite", rotation=90, ha="center", va="center", fontsize=8.5, color="#c4500a")
    dim(ax, (-27.6, -26), (-10, -26), -48, "17,6 innen")
    dim(ax, (-27.6, -26), (-27.6, 26), -40, "52,0 innen", True)
    dim(ax, (-FACE, 27), (-27.6, 33), 44, german(FACE - 27.6))
    dim(ax, (-10, 20), (-4.25, 20), 49, "5,75")
    note(ax, (-29.5, -15), (-47, -33), "Licht-\nleiter")
    note(ax, (-21.9, 33), (8, 42), "USB 13 × 7,6")
    note(ax, (-27.6, -35.8), (-24, -44), "Fuge 0,4")

    ax = axes[1, 2]
    ax.add_collection(LineCollection(visible_edges(plates["left"], (1, 0, 0), (0, 1, 0)), colors=INK, linewidths=.75))
    ax.plot(*outline(plates["left"], 27.9).T, color=INK, lw=.75)
    dim(ax, (-6.25, 3), (6.25, 3), 44, "12,5 Zeichen")
    dim(ax, (0, 0), (-6.25, 9), -26, "9,0", True)
    dim(ax, (0, -15), (0, 0), -31, "15,0", True)
    dim(ax, (0, -25), (0, 0), -36, "25,0", True)
    ax.plot([-20, 20], [0, 0], color=MUTED, lw=.5, ls=(0, (8, 3, 2, 3)))
    note(ax, (2, 5), (14, -44), "Gravur 0,8 tief, Wand 2,2")
    note(ax, (-.6, -18), (-34, -44), "Lichtfenster 2,2 × 6,5\num 19° gedreht")
    note(ax, (1.2, -27.1), (6, -50), "L oder R, 4,5 hoch")
    fig.suptitle("ALTO Sensorgehäuse, Maßzeichnung", x=.125, y=.945, ha="left", fontsize=22, fontweight="bold", color=INK)
    fig.text(.125, .915, "Maße in mm, aus den Druckdateien gemessen. Y 0 ist die Gehäusemitte. Allgemeintoleranz JLC3DP MJF ±0,3 mm. "
             "Entwurf, nicht zur Fertigung freigegeben.", fontsize=11.5, color=MUTED)
    fig.savefig(out / "masszeichnung.png", dpi=130, bbox_inches="tight", facecolor="white", pad_inches=.35)
    plt.close(fig)


# ---------- wall map ----------
def side_thickness(mesh, points, origin, direction, axes):
    start = np.zeros((len(points), 3))
    start[:, axes] = points
    start += origin
    hits, rays, _ = mesh.ray.intersects_location(start, np.tile(direction, (len(start), 1)))
    s = hits @ direction
    result = np.full(len(points), np.nan)
    for i in np.unique(rays):
        v = np.unique(s[rays == i].round(4))
        if len(v) > 1:
            result[i] = v[1] - v[0]
    return result


def walls(out):
    fig, axes = plt.subplots(1, 5, figsize=(21, 8.6), gridspec_kw=dict(wspace=.08))
    step = .2
    gx, gy = np.meshgrid(np.arange(-19, 19.01, step), np.arange(-36, 36.01, step))
    grid = np.column_stack([gx.ravel(), gy.ravel()])
    shell = tm.load_mesh(here / "body_shell_alto.stl")
    maps = [("Frontplatte bisher (M A L)", thickness(tm.load_mesh(cad / "front_plate_left.stl"), grid)),
            ("Frontplatte links, neu", thickness(tm.load_mesh(here / "front_plate_left_alto.stl"), grid)),
            ("Frontplatte rechts, neu", thickness(tm.load_mesh(here / "front_plate_right_alto.stl"), grid)),
            ("Gehäuse, Rückwand", side_thickness(shell, grid * [-1, 1], np.array([0, 0, -20.]), np.array([0, 0, 1.]), [0, 1]))]
    for ax, (title, t) in zip(axes, maps):
        back = title.startswith("Geh")
        im = ax.pcolormesh(gx, gy, np.ma.masked_invalid(t.reshape(gx.shape)), cmap=BLUE, vmin=0, vmax=7 if back else 3.5,
                           shading="nearest", rasterized=True)
        ax.set_title(title, fontsize=12.5, fontweight="semibold", color=INK, loc="left")
        if not back:
            plate_im = im
        else:
            shell_im = im
    gz, gy2 = np.meshgrid(np.arange(3.8, 27.6, step), np.arange(-36, 36.01, step))
    t = side_thickness(shell, np.column_stack([gy2.ravel(), gz.ravel()]), np.array([40., 0, 0]), np.array([-1., 0, 0]), [1, 2])
    axes[4].pcolormesh(-gz, gy2, np.ma.masked_invalid(t.reshape(gz.shape)), cmap=BLUE, vmin=0, vmax=7, shading="nearest", rasterized=True)
    axes[4].set_title("Gehäuse, Seitenwand mit Taste", fontsize=12.5, fontweight="semibold", color=INK, loc="left")
    for ax in axes:
        ax.set_aspect("equal")
        ax.axis("off")
        ax.set_ylim(-50, 37)
        ax.set_xlim(*((-36, 3) if ax is axes[4] else (-20, 20)))

    def tag(k, at, to, text):
        """Label with the value the map holds at that point."""
        x, y, values = (-gz, gy2, t) if k == 4 else (gx, gy, maps[k][1])
        value = values[np.argmin((x.ravel() - at[0]) ** 2 + (y.ravel() - at[1]) ** 2)]
        axes[k].annotate(f"{german(value, 2)} {text}", at, to, fontsize=10.5, color=INK, ha="center", va="center",
                         bbox=dict(fc="white", ec="#bbbbbb", lw=.6, boxstyle="round,pad=.3"),
                         arrowprops=dict(arrowstyle="-", lw=.9, color=INK, shrinkA=0, shrinkB=0))
    tag(0, (-2.6, -4), (-9, -42), "unter M A L")
    tag(0, (9, 0), (10, -47), "Fläche")
    for k in (1, 2):
        tag(k, (-4.5, 4.4), (-9, -42), "unter der Gravur")
        tag(k, (9, 0), (11, -47), "Fläche")
    tag(3, (9.5, -20), (9, -42), "Rückwand")
    tag(3, (0, 0), (-9, -47), "an der Stahlplatte")
    tag(4, (-23, 13), (-26, -42), "Tastermembran")
    tag(4, (-14, -12), (-11, -47), "Seitenwand")
    for im, rect, label in ((plate_im, [.13, .06, .42, .018], "Frontplatten, Wandstärke in mm"),
                            (shell_im, [.61, .06, .28, .018], "Gehäuse, Wandstärke in mm")):
        bar = fig.colorbar(im, cax=fig.add_axes(rect), orientation="horizontal")
        bar.outline.set_visible(False)
        bar.ax.tick_params(labelsize=10, length=0, colors=MUTED)
        bar.ax.xaxis.set_major_formatter(lambda v, _: f"{v:g}".replace(".", ","))
        bar.set_label(label, fontsize=11, color=INK)
    fig.suptitle("Wandstärkenkarte", x=.125, y=1.04, ha="left", fontsize=22, fontweight="bold", color=INK)
    fig.text(.125, .955, "Senkrecht zur jeweiligen Fläche aus den Druckdateien gemessen, bis zur ersten Innenfläche. "
             "Weiß ist offen. JLC3DP nennt für MJF 1,0 mm als Empfehlung und 1,5 mm bei 50 × 50 mm.", fontsize=11.5, color=MUTED)
    fig.savefig(out / "wandstaerken.png", dpi=130, bbox_inches="tight", facecolor="white", pad_inches=.35)
    plt.close(fig)


def bill(out):
    density = {"PA12": 1.01, "TPU": 1.21, "Harz": 1.12, "316L": 7.9}
    mass = lambda file, mat: german(abs(tm.load_mesh(file).volume) / 1000 * density[mat])
    rows = [("Frontplatte L / R", "1 + 1", "MJF PA12-HP", "gestrahlt, schwarz gefärbt", mass(here / "front_plate_left_alto.stl", "PA12"), "neu"),
            ("Gehäuse", "2", "MJF PA12-HP", "gestrahlt, schwarz gefärbt", mass(here / "body_shell_alto.stl", "PA12"), "neu"),
            ("Clip", "2", "MJF PA12-HP", "gestrahlt, schwarz gefärbt", mass(cad / "hinged_clip.stl", "PA12"), "unverändert"),
            ("USB-Klappe", "2", "TPU 95A", "schwarz, Dichtlippen unbearbeitet", mass(cad / "usb_flap.stl", "TPU"), "unverändert"),
            ("Lichtleiter", "2", "WaterShed XC 11122", "klar, Lichtflächen poliert", mass(cad / "light_pipe.stl", "Harz"), "unverändert"),
            ("Haken", "2", "SLM 316L", "entgratet, längs gebürstet", mass(cad / "metal_latch.stl", "316L"), "unverändert"),
            ("M5StickC PLUS2", "2", "Kaufteil", "", "16,7", "unverändert"),
            ("Stahlplatte 15 × 15 × 3", "2", "Kaufteil, optional", "entgratet", "5,4", "unverändert"),
            ("Dichtung, Schaum, Pads", "Satz", "EPDM", "Ø 1 mm / 2 mm / 0,5 mm", "", "unverändert"),
            ("Schrauben, Muttern, Stifte", "Satz", "wie Montageblatt", "M2 × 20, M2 × 8, Ø 2 × 20", "", "unverändert")]
    heads = ["Bauteil", "Stück für das Paar", "Material", "Oberfläche / Größe", "Gramm je Stück", "Stand"]
    xs = [60, 560, 860, 1270, 1840, 2110]
    im, d = sheet(2400, 260 + 74 * (len(rows) + 1), "Materialübersicht",
                  "Werkstoffe wie im Montageblatt. Gewicht gerechnet aus Volumen und üblicher Dichte, PLUS2 laut Hersteller.")
    for r, row in enumerate([heads, *rows]):
        y = 190 + r * 74
        for x, cell in zip(xs, row):
            d.text((x, y), cell, font=font(28, r == 0 or row[-1] == "neu"), fill=INK)
        d.line((60, y + 54, 2340, y + 54), fill="#111111" if r == 0 else "#dddddd", width=2)
    im.save(out / "material.png")


def main():
    src, out = Path(sys.argv[1]), Path(sys.argv[2])
    out.mkdir(parents=True, exist_ok=True)
    single("pair", "paar", "ALTO Sensorpaar", "Gleiches Gehäuse links und rechts. Zeichen und Buchstaben sind auf keiner Seite gespiegelt.",
           src, out, ((.36, "Links"), (.64, "Rechts")))
    single("variants", "vergleich_beschriftung", "Beschriftung im Vergleich", "Gleiches Licht, gleicher Blickwinkel.", src, out,
           ((.25, "Bisher: M A L"), (.545, "Empfohlen: 0,8 mm vertieft"), (.84, "Alternative: 0,8 mm erhaben")))
    for side in SIDES:
        views(side, src, out)
        exploded(side, src, out)
    boots(src, out)
    drawing(out)
    walls(out)
    bill(out)
    order = "paar left_ansichten right_ansichten vergleich_beschriftung montage left_explosion right_explosion masszeichnung wandstaerken material"
    pages = [Image.open(out / f"{n}.png").convert("RGB") for n in order.split()]
    pages[0].save(out / "ALTO_Sensoren_Entwurf.pdf", save_all=True, append_images=pages[1:], resolution=150, quality=90)


if __name__ == "__main__":
    main()

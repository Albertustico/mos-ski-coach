"""Names, numbers, difficulty and lift types for the app, read from the bundled ski_at.pmtiles (OpenSkiData, ODbL).

python maps/piste_index.py [ski_at.pmtiles [ski_index_at.json]]
"""
from __future__ import annotations

import gzip
import json
import math
import sys
from collections import defaultdict
from pathlib import Path

import mapbox_vector_tile
import numpy as np
import shapely
from pmtiles.reader import MmapSource, all_tiles
from shapely.geometry import Point, box, shape
from shapely.ops import linemerge, unary_union

BUNDLE = Path(__file__).resolve().parent.parent / "ios" / "Mos" / "Resources" / "Maps"
ZOOM, EXTENT = 14, 4096
LAT0 = 47.5
KX, KY = 111_195 * math.cos(math.radians(LAT0)), 111_195  # metres per degree
NEAR = 300  # metres: pistes and lifts closer than this belong to one network
SAME = 500  # metres: equal name and number farther apart than this are two different pistes
TWIN = 20_000  # metres: the same area name this close is one place


def read(path):
    """Features per layer in metres, without the buffer around each tile."""
    layers = defaultdict(list)
    with open(path, "rb") as f:
        for (z, x, y), data in all_tiles(MmapSource(f)):
            if z != ZOOM:
                continue
            n = 1 << z

            def metres(a, x=x, y=y, n=n):
                lon = (x + a[:, 0] / EXTENT) / n * 360 - 180
                lat = np.degrees(np.arctan(np.sinh(math.pi * (1 - 2 * (y + a[:, 1] / EXTENT) / n))))
                return np.column_stack([lon * KX, lat * KY])

            tile = mapbox_vector_tile.decode(gzip.decompress(data), default_options={"y_coord_down": True})
            for name, layer in tile.items():
                for ft in layer["features"]:
                    g = shape(ft["geometry"])
                    if g.geom_type != "Point":
                        g = shapely.clip_by_rect(g, 0, 0, EXTENT, EXTENT)
                    elif not (0 <= g.x < EXTENT and 0 <= g.y < EXTENT):
                        continue
                    if not g.is_empty:
                        layers[name].append((shapely.transform(g, metres), ft["properties"]))
    return layers


def parts(g):
    return getattr(g, "geoms", [g])


def lines_of(g):
    return [p for p in parts(g) if p.geom_type == "LineString" and p.length > 0]


def read_areas(features):
    """(name, outline or None, point) per ski area."""
    by_name = defaultdict(list)
    for g, p in features:
        if p.get("name"):
            by_name[p["name"]].append(g)
    areas = []
    for name, geoms in sorted(by_name.items()):
        polys = [shapely.make_valid(g) for g in geoms if g.geom_type.endswith("Polygon")]
        if polys:
            # 1 m closes the seams between tiles
            whole = unary_union([g.buffer(1) for g in polys])
            areas += [(name, g, g.representative_point()) for g in parts(whole)]
        else:
            points = [g for g in geoms if g.geom_type == "Point"]
            areas += [(name, None, g) for g in points]
    return areas


def assign(segments, areas):
    """Area index per segment, -1 where it is unclear."""
    mids = [s.interpolate(0.5, normalized=True) for s in segments]
    result = [-1] * len(segments)
    outlines = [(i, a[1]) for i, a in enumerate(areas) if a[1] is not None]
    tree = shapely.STRtree([g for _, g in outlines])
    for m, o in zip(*tree.query(mids, predicate="within")):
        i = outlines[o][0]
        if result[m] < 0 or areas[i][1].area < areas[result[m]][1].area:
            result[m] = i
    # Areas that are only a point: the connected network of the remaining lines that the point lies in.
    rest = [i for i, a in enumerate(result) if a < 0]
    if not rest:
        return result
    near = shapely.STRtree([segments[i] for i in rest])
    root = list(range(len(rest)))

    def find(k):
        while root[k] != k:
            root[k] = root[root[k]]
            k = root[k]
        return k

    for a, b in zip(*near.query([segments[i] for i in rest], predicate="dwithin", distance=NEAR)):
        root[find(a)] = find(b)
    networks = defaultdict(list)
    for k, i in enumerate(rest):
        networks[find(k)].append(i)
    inside = defaultdict(list)
    for i, (_, outline, point) in enumerate(areas):
        if outline is None:
            k = near.nearest(point)
            if segments[rest[k]].distance(point) <= 2 * NEAR:
                inside[find(k)].append(i)
    for key, members in networks.items():
        found = inside.get(key, [])
        if not found:
            continue
        total = sum(segments[i].length for i in members)
        cx = sum(mids[i].x * segments[i].length for i in members) / total
        cy = sum(mids[i].y * segments[i].length for i in members) / total
        # several names in one network: only a clearly most central one counts
        order = sorted(found, key=lambda a: areas[a][2].distance(Point(cx, cy)))
        d = [areas[a][2].distance(Point(cx, cy)) for a in order]
        if len(order) == 1 or d[0] < 0.5 * d[1]:
            for i in members:
                result[i] = order[0]
    return result


def clusters(lines):
    """Group number per line: lines closer than SAME are one, however many links lie between."""
    root = list(range(len(lines)))

    def find(k):
        while root[k] != k:
            root[k] = root[root[k]]
            k = root[k]
        return k

    for a, b in zip(*shapely.STRtree(lines).query(lines, predicate="dwithin", distance=SAME)):
        root[find(a)] = find(b)
    return [find(k) for k in range(len(lines))]


def directory(areas, used):
    """Every documented area, also one that no line is assigned to. Returns them and the new index of each used one."""
    listed, moved = [], {}
    for a in sorted(range(len(areas)), key=lambda a: (a not in used, areas[a][0], a)):
        name, _, point = areas[a]
        if a not in used and any(name == n and point.distance(p) < TWIN for n, p in listed):
            continue
        moved[a] = len(listed)
        listed.append((name, point))
    return [{"n": n, "lon": round(p.x / KX, 5), "lat": round(p.y / KY, 5)} for n, p in listed], moved


def degrees(line):
    out = []
    for x, y in line.simplify(3).coords:
        out += [round(x / KX, 5), round(y / KY, 5)]
    return out


def build(source, target):
    layers = read(source)
    areas = read_areas(layers["ski_areas"])
    groups = {"pistes": [], "lifts": []}
    for layer, key in (("runs", "pistes"), ("lifts", "lifts")):
        for g, p in layers[layer]:
            info = (p.get("name") or "", p.get("ref") or "", p.get("difficulty" if key == "pistes" else "liftType") or "")
            # polygons are the surface of a piste; its centre line is a feature of its own
            groups[key] += [(info, line) for line in lines_of(g)]
    segments = [line for key in groups for _, line in groups[key]]
    owner = iter(assign(segments, areas))
    assigned = []
    for key, items in groups.items():
        for info, line in items:
            assigned.append((key, next(owner), info, line))
    listed, moved = directory(areas, {a for _, a, _, _ in assigned if a >= 0})
    named = defaultdict(list)
    for key, a, (name, ref, kind), line in assigned:
        named[key, a, name, ref].append((kind, line))
    out, group = {"pistes": [], "lifts": []}, 0
    for (key, a, name, ref), members in sorted(named.items()):
        same = defaultdict(lambda: defaultdict(list))
        for (kind, line), cluster in zip(members, clusters([line for _, line in members])):
            same[cluster][kind].append(line)
        for cluster in sorted(same, key=lambda c: min(line.bounds for lines in same[c].values() for line in lines)):
            for kind, lines in sorted(same[cluster].items()):
                merged = linemerge(lines) if len(lines) > 1 else lines[0]
                out[key].append({"n": name, "r": ref, "k": kind, "a": moved[a] if a >= 0 else -1, "g": group,
                                 "p": [degrees(part) for part in parts(merged)]})
            group += 1
    out = {"areas": listed, **out}
    target.write_text(json.dumps(out, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")
    print(f"{target.name}: {target.stat().st_size / 1e6:.2f} MB, {len(listed)} areas, "
          f"{len(out['pistes'])} pistes, {len(out['lifts'])} lifts")
    return out


if __name__ == "__main__":
    build(Path(sys.argv[1]) if len(sys.argv) > 1 else BUNDLE / "ski_at.pmtiles",
          Path(sys.argv[2]) if len(sys.argv) > 2 else BUNDLE / "ski_index_at.json")

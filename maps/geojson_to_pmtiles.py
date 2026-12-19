"""Pure Python vector tiler: shapely + mapbox_vector_tile + pmtiles writer.

No tippecanoe or GDAL needed. Input layers hold GeoJSON features in lon/lat.
"""
from __future__ import annotations

import argparse
import gzip
import json
import math
import shutil
from collections import defaultdict
from pathlib import Path

import mapbox_vector_tile
import shapely
from pmtiles.tile import Compression, TileType, zxy_to_tileid
from pmtiles.writer import Writer
from shapely.geometry import shape

EXTENT = 4096
BUFFER = 64 / EXTENT  # tile fraction around each tile


def to_unit_mercator(geom):
    """lon/lat -> web mercator scaled to [0, 1], y pointing NORTH."""

    def f(xy):
        out = xy.copy()
        import numpy as np

        lat = np.clip(xy[:, 1], -85.0511, 85.0511) * math.pi / 180
        out[:, 0] = (xy[:, 0] + 180.0) / 360.0
        out[:, 1] = 0.5 + np.log(np.tan(math.pi / 4 + lat / 2)) / (2 * math.pi)
        return out

    return shapely.transform(shapely.force_2d(geom), f)


class LayerSpec:
    def __init__(self, name, features, minzoom, maxzoom, keep=None, simplify_px=1.0):
        """features: iterable of (shapely geometry lon/lat, dict of properties).
        keep(props, z) -> bool decides whether a feature is drawn at zoom z."""
        self.name = name
        self.minzoom, self.maxzoom = minzoom, maxzoom
        self.keep = keep or (lambda p, z: True)
        self.simplify_px = simplify_px
        self.items = []
        for g, p in features:
            if g is None or g.is_empty:
                continue
            self.items.append((to_unit_mercator(g), {k: v for k, v in p.items() if v is not None}))


def _clip_to_tiles(geom, z):
    n = 1 << z
    size = 1.0 / n
    x0, y0, x1, y1 = geom.bounds
    b = BUFFER * size
    tx0, tx1 = max(0, int((x0 - b) * n)), min(n - 1, int((x1 + b) * n))
    ty0, ty1 = max(0, int((y0 - b) * n)), min(n - 1, int((y1 + b) * n))
    for tx in range(tx0, tx1 + 1):
        for ty in range(ty0, ty1 + 1):  # ty counts from the SOUTH here
            part = shapely.clip_by_rect(
                geom, tx * size - b, ty * size - b, (tx + 1) * size + b, (ty + 1) * size + b
            )
            if not part.is_empty:
                yield tx, ty, part


def _tile_local(geom, tx, ty, z):
    n = 1 << z

    def f(xy):
        out = xy.copy()
        out[:, 0] = (xy[:, 0] * n - tx) * EXTENT
        out[:, 1] = (xy[:, 1] * n - ty) * EXTENT
        return out

    return shapely.transform(geom, f)


def write_pmtiles(layers, out_path, attribution="", name="mos"):
    """Tile all layers and write one PMTiles archive. Returns the tile count."""
    out_path = Path(out_path)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    zmin = min(l.minzoom for l in layers)
    zmax = max(l.maxzoom for l in layers)
    bounds = [1.0, 1.0, 0.0, 0.0]
    for l in layers:
        for g, _ in l.items:
            b = g.bounds
            bounds = [min(bounds[0], b[0]), min(bounds[1], b[1]), max(bounds[2], b[2]), max(bounds[3], b[3])]
    fields = {l.name: {} for l in layers}
    for l in layers:
        for _, p in l.items:
            for k, v in p.items():
                fields[l.name][k] = "Number" if isinstance(v, (int, float)) else "String"

    encoded = {}
    for z in range(zmin, zmax + 1):
        tiles = defaultdict(lambda: defaultdict(list))
        for l in layers:
            if not (l.minzoom <= z <= l.maxzoom):
                continue
            tol = l.simplify_px / ((1 << z) * 512)
            for g, p in l.items:
                if not l.keep(p, z):
                    continue
                s = g.simplify(tol, preserve_topology=True) if g.geom_type != "Point" else g
                if s.is_empty:
                    continue
                if s.geom_type.endswith("Polygon") and not s.is_valid:
                    s = shapely.make_valid(s)
                for tx, ty, part in _clip_to_tiles(s, z):
                    tiles[(tx, ty)][l.name].append(
                        {"geometry": _tile_local(part, tx, ty, z), "properties": p}
                    )
        n = 1 << z
        for (tx, ty), by_layer in tiles.items():
            data = mapbox_vector_tile.encode(
                [{"name": k, "features": v} for k, v in by_layer.items()],
                default_options={"extents": EXTENT, "quantize_bounds": (0, 0, EXTENT, EXTENT)},
            )
            encoded[zxy_to_tileid(z, tx, n - 1 - ty)] = gzip.compress(data, 6, mtime=0)
        print(f"  z{z}: {len(tiles)} tiles", flush=True)

    def lon(x):
        return x * 360 - 180

    def lat(y):
        return math.degrees(2 * math.atan(math.exp((y - 0.5) * 2 * math.pi)) - math.pi / 2)

    e7 = lambda v: int(round(v * 1e7))
    with open(out_path, "wb") as f:
        w = Writer(f)
        for tid in sorted(encoded):
            w.write_tile(tid, encoded[tid])
        w.finalize(
            {
                "tile_type": TileType.MVT,
                "tile_compression": Compression.GZIP,
                "min_zoom": zmin,
                "max_zoom": zmax,
                "min_lon_e7": e7(lon(bounds[0])),
                "min_lat_e7": e7(lat(bounds[1])),
                "max_lon_e7": e7(lon(bounds[2])),
                "max_lat_e7": e7(lat(bounds[3])),
                "center_zoom": min(zmax, 12),
                "center_lon_e7": e7(lon((bounds[0] + bounds[2]) / 2)),
                "center_lat_e7": e7(lat((bounds[1] + bounds[3]) / 2)),
            },
            {
                "name": name,
                "attribution": attribution,
                "vector_layers": [
                    {"id": l.name, "minzoom": l.minzoom, "maxzoom": l.maxzoom, "fields": fields[l.name]}
                    for l in layers
                ],
            },
        )
    return len(encoded)


def verify(path):
    """Read the archive back; raise if the header or tiles are unusable."""
    from pmtiles.reader import MmapSource, Reader

    with open(path, "rb") as f:
        r = Reader(MmapSource(f))
        h = r.header()
        n = h["addressed_tiles_count"]
        if n <= 0 or h["min_zoom"] > h["max_zoom"]:
            raise ValueError(f"{path}: invalid header {h}")
        meta = r.metadata()
    return {
        "file": Path(path).name,
        "mb": round(Path(path).stat().st_size / 1e6, 2),
        "tiles": n,
        "zoom": f'{h["min_zoom"]}-{h["max_zoom"]}',
        "layers": [l["id"] for l in meta.get("vector_layers", [])],
    }


def tippecanoe_available():
    return shutil.which("tippecanoe") is not None


def main():
    ap = argparse.ArgumentParser(description="GeoJSON -> PMTiles")
    ap.add_argument("out")
    ap.add_argument("--layer", action="append", required=True, metavar="NAME=FILE")
    ap.add_argument("--minzoom", type=int, default=6)
    ap.add_argument("--maxzoom", type=int, default=14)
    a = ap.parse_args()
    layers = []
    for spec in a.layer:
        name, file = spec.split("=", 1)
        fc = json.loads(Path(file).read_text(encoding="utf-8"))
        layers.append(
            LayerSpec(name, [(shape(x["geometry"]), x["properties"]) for x in fc["features"]], a.minzoom, a.maxzoom)
        )
    write_pmtiles(layers, a.out)
    print(verify(a.out))


if __name__ == "__main__":
    main()

"""Offline map pipeline for Mo's Ski Coach.

python maps/build_maps.py --profile skiwelt|austria|all [--contours-scope skiwelt|ski-areas]
"""
from __future__ import annotations

import argparse
import datetime as dt
import io
import json
import math
import platform
import shutil
import subprocess
import sys
import tarfile
import time
import zipfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import numpy as np
import requests
import shapely
from PIL import Image
from scipy.ndimage import gaussian_filter
from shapely.geometry import LineString, box, shape
from shapely.ops import unary_union
from skimage.measure import find_contours

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from geojson_to_pmtiles import LayerSpec, verify, write_pmtiles  # noqa: E402
from piste_index import build as build_index  # noqa: E402

CACHE, OUT = HERE / "cache", HERE / "out"
BUNDLE = HERE.parent / "ios" / "Mos" / "Resources" / "Maps"
AT_BBOX = (9.45, 46.35, 17.25, 49.05)
SKIWELT_BBOX = (12.00, 47.36, 12.42, 47.58)
# Download URLs as listed on https://openskidata.org/#downloads
SKIDATA = {k: f"https://tiles.openskimap.org/geojson/{k}.geojson" for k in ("runs", "lifts", "ski_areas")}
ATTRIBUTION = (
    "Daten von OpenSkiData / OpenSkiMap.org, © OpenStreetMap-Mitwirkende (ODbL), Skimap.org, "
    "Who's On First, © Mapterhorn · Karten © Protomaps"
)
UA = {"User-Agent": "mos-ski-coach-map-builder/1.0"}


# ---------------------------------------------------------------- OpenSkiData
def download_skidata():
    CACHE.mkdir(parents=True, exist_ok=True)
    paths = {}
    for key, url in SKIDATA.items():
        p = CACHE / f"{key}.geojson"
        paths[key] = p
        if p.exists() and time.time() - p.stat().st_mtime < 24 * 3600:
            print(f"{key}: cached")
            continue
        print(f"{key}: downloading {url}", flush=True)
        tmp = p.with_suffix(".part")
        with requests.get(url, stream=True, timeout=120, headers=UA) as r:
            r.raise_for_status()
            with open(tmp, "wb") as f:
                for chunk in r.iter_content(1 << 20):
                    f.write(chunk)
        tmp.replace(p)
        print(f"{key}: {p.stat().st_size / 1e6:.0f} MB")
    return paths


def iter_features(path):
    """The files hold one feature per line, so they can be streamed."""
    with open(path, encoding="utf-8") as f:
        for line in f:
            line = line.strip().rstrip(",")
            if line.startswith('{"geometry"') or line.startswith('{"type":"Feature"') or line.startswith('{"type": "Feature",'):
                yield json.loads(line)


def in_austria(feat, geom):
    places = feat["properties"].get("places")
    if places:
        return any(p.get("iso3166_1Alpha2") == "AT" for p in places)
    return geom.intersects(box(*AT_BBOX))


def load_austria(paths):
    runs, lifts, areas = [], [], []
    for f in iter_features(paths["runs"]):
        p = f["properties"]
        if "downhill" not in (p.get("uses") or []):
            continue
        g = shape(f["geometry"])
        if in_austria(f, g):
            runs.append((g, {"name": p.get("name"), "ref": p.get("ref"), "difficulty": p.get("difficulty") or "unknown"}))
    for f in iter_features(paths["lifts"]):
        g, p = shape(f["geometry"]), f["properties"]
        if in_austria(f, g):
            lifts.append((g, {"name": p.get("name"), "liftType": p.get("liftType")}))
    for f in iter_features(paths["ski_areas"]):
        g, p = shape(f["geometry"]), f["properties"]
        if in_austria(f, g) and "downhill" in (p.get("activities") or ["downhill"]):
            areas.append((g, {"name": p.get("name")}))
    print(f"Austria: {len(runs)} runs, {len(lifts)} lifts, {len(areas)} ski areas")
    if not runs or not lifts:
        raise RuntimeError("OpenSkiData format changed: no Austrian runs or lifts found")
    return runs, lifts, areas


def write_lines_json(runs, lifts, path):
    """Compact centre lines for slope correction and lift detection in the app.
    Format: {"runs": [[lon, lat, ele, lon, lat, ele, ...], ...], "lifts": [...]}"""

    def flat(items):
        out = []
        for g, _ in items:
            for part in getattr(g, "geoms", [g]):
                if part.geom_type != "LineString":
                    continue
                s = part.simplify(0.00003)
                row = []
                for c in s.coords:
                    row += [round(c[0], 5), round(c[1], 5), round(c[2]) if len(c) > 2 else 0]
                out.append(row)
        return out

    data = {"runs": flat(runs), "lifts": flat(lifts)}
    path.write_text(json.dumps(data, separators=(",", ":")), encoding="utf-8")
    print(f"{path.name}: {path.stat().st_size / 1e6:.2f} MB")


# ------------------------------------------------------------------ base map
def pmtiles_cli():
    bindir = CACHE / "bin"
    exe = bindir / ("pmtiles.exe" if platform.system() == "Windows" else "pmtiles")
    if exe.exists():
        return exe
    bindir.mkdir(parents=True, exist_ok=True)
    rel = requests.get("https://api.github.com/repos/protomaps/go-pmtiles/releases/latest", timeout=30, headers=UA).json()
    arch = "arm64" if platform.machine().lower() in ("arm64", "aarch64") else "x86_64"
    want = f"{platform.system()}_{arch}"
    asset = next(a for a in rel["assets"] if want in a["name"])
    blob = requests.get(asset["browser_download_url"], timeout=120, headers=UA).content
    if asset["name"].endswith(".zip"):
        with zipfile.ZipFile(io.BytesIO(blob)) as z:
            exe.write_bytes(z.read(next(n for n in z.namelist() if n.startswith("pmtiles"))))
    else:
        with tarfile.open(fileobj=io.BytesIO(blob)) as t:
            exe.write_bytes(t.extractfile("pmtiles").read())
    exe.chmod(0o755)
    return exe


def latest_build():
    for i in range(15):
        d = (dt.date.today() - dt.timedelta(days=i)).strftime("%Y%m%d")
        url = f"https://build.protomaps.com/{d}.pmtiles"
        if requests.head(url, timeout=30, headers=UA).status_code == 200:
            return url
    raise RuntimeError("no Protomaps build found in the last 14 days")


def extract_base(out, bbox, maxzoom):
    src = latest_build()
    print(f"base map {out.name} from {src}", flush=True)
    subprocess.run(
        [str(pmtiles_cli()), "extract", src, str(out), "--bbox=" + ",".join(map(str, bbox)), f"--maxzoom={maxzoom}"],
        check=True, stdout=subprocess.DEVNULL,
    )


# ------------------------------------------------------------------ contours
def lonlat_to_px(lon, lat, z):
    n = 256 * (1 << z)
    s = math.sin(math.radians(lat))
    return (lon + 180) / 360 * n, (0.5 - math.log((1 + s) / (1 - s)) / (4 * math.pi)) * n


def px_to_lonlat(x, y, z):
    n = 256 * (1 << z)
    return x / n * 360 - 180, np.degrees(np.arctan(np.sinh(math.pi * (1 - 2 * y / n))))


def dem_tile(z, x, y):
    p = CACHE / "dem" / str(z) / f"{x}_{y}.png"
    if not p.exists():
        p.parent.mkdir(parents=True, exist_ok=True)
        url = f"https://s3.amazonaws.com/elevation-tiles-prod/terrarium/{z}/{x}/{y}.png"
        for attempt in range(4):
            try:
                r = requests.get(url, timeout=60, headers=UA)
                r.raise_for_status()
                p.write_bytes(r.content)
                break
            except requests.RequestException:
                if attempt == 3:
                    raise
                time.sleep(2 ** attempt)
    a = np.asarray(Image.open(p).convert("RGB"), dtype=np.float64)
    return a[..., 0] * 256 + a[..., 1] + a[..., 2] / 256 - 32768


def contours_for_box(bbox, z, step=20, mask=None):
    """Contours of one lon/lat box as (LineString lon/lat, {'ele': m})."""
    x0, y0 = lonlat_to_px(bbox[0], bbox[3], z)
    x1, y1 = lonlat_to_px(bbox[2], bbox[1], z)
    # one extra tile around the box avoids edge artefacts of the smoothing
    tx = range(int(x0 // 256), int(x1 // 256) + 1)
    ty = range(int(y0 // 256), int(y1 // 256) + 1)
    with ThreadPoolExecutor(16) as ex:
        tiles = list(ex.map(lambda t: dem_tile(z, t[1], t[0]), [(j, i) for j in ty for i in tx]))
    rows = [np.hstack(tiles[k * len(tx):(k + 1) * len(tx)]) for k in range(len(ty))]
    dem = gaussian_filter(np.vstack(rows), 1.0)
    clip = box(*bbox) if mask is None else mask.intersection(box(*bbox))
    shapely.prepare(clip)
    out = []
    for ele in range(int(dem.min() // step + 1) * step, int(dem.max()) + 1, step):
        for c in find_contours(dem, ele + 0.01):  # offset avoids flat-pixel noise
            if len(c) < 8:
                continue
            # pixel centres sit at +0.5
            lon, lat = px_to_lonlat(c[:, 1] + 0.5 + tx[0] * 256, c[:, 0] + 0.5 + ty[0] * 256, z)
            line = LineString(np.column_stack([lon, lat])).simplify(0.00003)
            if not clip.contains(line):
                line = line.intersection(clip)
            if line.is_empty:
                continue
            for part in getattr(line, "geoms", [line]):
                if part.geom_type == "LineString" and part.length > 0.0004:
                    out.append((part, {"ele": ele}))
    return out


def contour_layer(items):
    return LayerSpec("contours", items, 11, 15, keep=lambda p, z: z >= 13 or p["ele"] % 100 == 0)


def build_contours(scope, areas, lines=()):
    if scope == "skiwelt":
        items = contours_for_box(SKIWELT_BBOX, 13)
        out = OUT / "contours_skiwelt.pmtiles"
    else:
        # outlines, and the pistes and lifts themselves: many areas are only a point in the data, SkiWelt among them
        polys = [g for g, _ in areas if g.geom_type.endswith("Polygon")] + [g for g, _ in lines]
        # 2 km buffer: 0.018 deg latitude, longitude stretched by cos(47.5 deg)
        k = math.cos(math.radians(47.5))
        sc = [shapely.transform(g, lambda a: a * [k, 1]) for g in map(shapely.force_2d, polys)]
        mask = shapely.transform(unary_union([g.buffer(0.018) for g in sc]), lambda a: a / [k, 1])
        items = []
        step = 0.35  # work in blocks so that memory stays small
        lon = AT_BBOX[0]
        while lon < AT_BBOX[2]:
            lat = AT_BBOX[1]
            while lat < AT_BBOX[3]:
                b = (lon, lat, lon + step, lat + step)
                if mask.intersects(box(*b)):
                    items += contours_for_box(b, 12, mask=mask)
                    print(f"  block {lon:.2f},{lat:.2f}: {len(items)} lines", flush=True)
                lat += step
            lon += step
        out = OUT / "contours_at.pmtiles"
    print(f"contours: {len(items)} lines")
    write_pmtiles([contour_layer(items)], out, ATTRIBUTION, "mos-contours")


# ---------------------------------------------------------------------- main
def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--profile", choices=["skiwelt", "austria", "all"], default="skiwelt")
    ap.add_argument("--contours-scope", choices=["skiwelt", "ski-areas"], default="skiwelt")
    ap.add_argument("--test-bbox", help="replace the Austria base box, e.g. 11.3,47.2,11.5,47.3 (quick test)")
    a = ap.parse_args()
    t0 = time.time()
    OUT.mkdir(parents=True, exist_ok=True)
    BUNDLE.mkdir(parents=True, exist_ok=True)

    runs, lifts, areas = load_austria(download_skidata())
    print("ski_at.pmtiles", flush=True)
    write_pmtiles(
        [LayerSpec("ski_areas", areas, 6, 14), LayerSpec("runs", runs, 6, 14), LayerSpec("lifts", lifts, 6, 14)],
        OUT / "ski_at.pmtiles", ATTRIBUTION, "mos-ski",
    )
    write_lines_json(runs, lifts, OUT / "ski_lines_at.json")
    build_index(OUT / "ski_at.pmtiles", OUT / "ski_index_at.json")

    if a.profile in ("skiwelt", "all"):
        extract_base(OUT / "skiwelt_base.pmtiles", SKIWELT_BBOX, 15)
        build_contours("skiwelt", areas)
    if a.profile in ("austria", "all"):
        if a.test_bbox:
            extract_base(OUT / "at_base_test.pmtiles", tuple(map(float, a.test_bbox.split(","))), 12)
        else:
            extract_base(OUT / "at_base.pmtiles", AT_BBOX, 12)
        if a.contours_scope == "ski-areas":
            build_contours("ski-areas", areas, runs + lifts)

    print("\nResult")
    for p in sorted(OUT.glob("*.pmtiles")):
        info = verify(p)
        print(f"  {info['file']:<28}{info['mb']:>9} MB  z{info['zoom']}  {info['tiles']} tiles  {info['layers'][:6]}")
    for n in ("skiwelt_base.pmtiles", "ski_at.pmtiles", "contours_skiwelt.pmtiles", "ski_lines_at.json", "ski_index_at.json"):
        p = OUT / n
        if not p.exists():
            continue
        if p.stat().st_size > 90e6:
            print(f"WARNING: {n} is larger than 90 MB, not bundled (GitHub limit 100 MB)")
            continue
        shutil.copy2(p, BUNDLE / n)
    print(f"done in {time.time() - t0:.0f} s")


if __name__ == "__main__":
    main()

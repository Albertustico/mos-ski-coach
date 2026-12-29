"""Offline ALTO bundle audit. No network. A hit means feature data in the requested tile, not at an exact location."""
import argparse
import hashlib
import json
import math
from pathlib import Path
import struct
import subprocess
import sys
import zlib

ROOT = Path(__file__).resolve().parents[1]
ASSETS = ROOT / 'ios/Mos/Resources'
REF = '3c4a6e3'
FILES = {'base': 'skiwelt_base.pmtiles', 'ski': 'ski_at.pmtiles', 'contours': 'contours_skiwelt.pmtiles'}


def require(condition, message):
    if not condition:
        raise ValueError(message)


def tile_id(lat, lon, z):
    require(-85.051128 <= lat <= 85.051128 and -180 <= lon < 180 and 0 <= z <= 22, 'invalid position/zoom')
    n = 1 << z
    x = int(n * (lon + 180) / 360)
    y = int(n * (1 - math.asinh(math.tan(math.radians(lat))) / math.pi) / 2)
    result = (n*n - 1) // 3
    step = n // 2
    while step:
        rx, ry = int(bool(x & step)), int(bool(y & step))
        result += step*step * ((3*rx) ^ ry)
        if not ry:
            if rx:
                x, y = step-1-x, step-1-y
            x, y = y, x
        step //= 2
    return result


def decode(raw, kind):
    if kind == 1:
        return raw
    require(kind == 2, 'unsupported compression')
    stream = zlib.decompressobj(31)
    value = stream.decompress(raw, 16 << 20)
    require(stream.eof and not stream.unused_data, 'invalid or oversized gzip')
    return value


class Reader:
    def __init__(self, data):
        self.data, self.i = data, 0

    def number(self):
        result = 0
        for shift in range(0, 64, 7):
            b = self.data[self.i]
            self.i += 1
            require(shift < 63 or b < 2, 'varint overflow')
            result |= (b & 127) << shift
            if b < 128:
                return result
        raise ValueError('bad varint')

    def fields(self):
        while self.i < len(self.data):
            key = self.number()
            wire = key & 7
            require(key >= 8 and wire in (0, 1, 2, 5), 'protobuf field')
            if not wire:
                value = self.number()
            else:
                size = self.number() if wire == 2 else (8 if wire == 1 else 4)
                start = self.i
                self.i += size
                require(self.i <= len(self.data), 'truncated protobuf')
                value = self.data[start:self.i]
            yield key >> 3, value


def layers(data):
    names = set()
    for field, raw in Reader(data).fields():
        if field == 3:
            name, present = None, False
            for key, value in Reader(raw).fields():
                if key == 1:
                    name = value.decode()
                if key == 2 and not present:
                    present = any(k == 4 and isinstance(g, bytes) and g for k, g in Reader(value).fields())
            if name and present:
                names.add(name)
    return names


def probe(data, expected, points):
    require(data[:8] == b'PMTiles\x03' and data[99] == 1, 'vector PMTiles v3 required')
    off = struct.unpack_from('<8Q', data, 8)
    bounds = [x/1e7 for x in struct.unpack_from('<4i', data, 102)]
    lo, hi = data[100:102]

    def read(section, offset=0, size=None):
        pos, count = off[section:section+2]
        if size is None:
            size = count
        require(offset + size <= count and pos + count <= len(data), 'outside section')
        return decode(data[pos+offset:pos+offset+size], data[98 if section == 6 else 97])

    declared = {layer['id'] for layer in json.loads(read(2))['vector_layers']}
    require(expected <= declared, f'missing metadata layers {expected-declared}')
    hits = {tile_id(*p): set() for p in points}

    def visit(raw, depth):
        require(depth <= 3, 'directory depth')
        r = Reader(raw)
        n = r.number()
        require(0 < n <= len(raw)//4, 'directory count')
        columns = [[r.number() for _ in range(n)] for _ in range(4)]
        require(r.i == len(raw), 'trailing directory data')
        index = end = 0
        for i, (delta, run, length, offset) in enumerate(zip(*columns)):
            require(length and (i or offset) and (not i or delta), 'directory entry')
            index += delta
            start = offset-1 if offset else end
            end = start+length
            if not run:
                visit(read(4, start, length), depth+1)
            else:
                require(end <= off[7], 'tile outside file')
                for target in hits:
                    if index <= target < index+run:
                        hits[target] = layers(read(6, start, length)) & expected

    visit(read(0), 0)
    return (lo, hi), bounds, [hits[tile_id(*p)] for p in points]


def check_digest(path, raw):
    original = subprocess.check_output(['git', 'show', REF+':ios/Mos/Resources/'+path.as_posix()], cwd=ROOT)
    digest = hashlib.sha256(raw).hexdigest()
    require(digest == hashlib.sha256(original).hexdigest(), f'{path} differs from {REF}')
    return digest


def audit(assets, points, strict):
    style = json.loads((ROOT/'maps/mos_style.json').read_bytes())
    require(not style.get('sprite') and style['glyphs'].startswith('{{GLYPHS}}/'), 'check style dependencies')
    fonts = {f for l in style['layers'] for f in l.get('layout', {}).get('text-font', [])}
    for font in sorted(fonts):
        for start in (0, 256, 512, 768, 1024, 7680, 8192, 8448):
            path = Path('Glyphs')/font/f'{start}-{start+255}.pbf'
            check_digest(path, (assets/path).read_bytes())
    print('Glyphs:', sorted(fonts), '8 bundled ranges each')
    for file in ('ski_index_at.json', 'ski_lines_at.json'):
        path = Path('Maps')/file
        raw = (assets/path).read_bytes()
        require(json.loads(raw), 'empty '+file)
        check_digest(path, raw.replace(b'\r\n', b'\n'))
    missed = 0
    for role, name in FILES.items():
        path = Path('Maps')/name
        data = (assets/path).read_bytes()
        digest = check_digest(path, data)
        expected = {l['source-layer'] for l in style['layers'] if l.get('source') == role}
        zooms, bounds, hits = probe(data, expected, points)
        print(name, len(data), digest, 'z', zooms, 'bounds', bounds)
        w, s, e, n = bounds
        for (lat, lon, z), names in zip(points, hits):
            ok = names and w <= lon <= e and s <= lat <= n and zooms[0] <= z <= zooms[1]
            if strict and role == 'ski':
                ok = ok and {'runs', 'lifts'} <= names
            print((lat, lon, z), 'HIT' if ok else 'MISS', sorted(names))
            missed += int(not ok)
    return missed


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--assets', type=Path, default=ASSETS, help='Resources copy to verify against Git '+REF)
    parser.add_argument('--point', nargs=2, type=float, action='append', required=True, metavar=('LAT','LON'))
    parser.add_argument('--zoom', type=int, action='append', help='Repeat for each native zoom. Default: 11, 12, 14.')
    parser.add_argument('--both', action='store_true', help='Require lifts AND runs in each ski tile')
    args = parser.parse_args()
    pts = [(lat, lon, z) for lat, lon in args.point for z in args.zoom or [11, 12, 14]]
    try:
        sys.exit(1 if audit(args.assets, pts, args.both) else 0)
    except (OSError, ValueError, KeyError, TypeError, IndexError, AttributeError, struct.error, zlib.error, subprocess.CalledProcessError) as err:
        sys.exit(f'FAIL: {err}')

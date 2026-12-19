"""Download glyph PBFs (Noto Sans, OFL) and the Outfit font (OFL) into the app resources."""
from pathlib import Path
from urllib.parse import quote

import requests

RES = Path(__file__).resolve().parent.parent / "ios" / "Mos" / "Resources"
GLYPHS = "https://raw.githubusercontent.com/protomaps/basemaps-assets/main/fonts"
# 0-511 is the specified minimum. Labels also use dashes and quotes (8192-8447); a missing range hides all labels of a tile.
RANGES = ("0-255", "256-511", "512-767", "768-1023", "1024-1279", "7680-7935", "8192-8447", "8448-8703")
OUTFIT = "https://github.com/google/fonts/raw/main/ofl/outfit/Outfit%5Bwght%5D.ttf"


def get(url):
    r = requests.get(url, timeout=60, headers={"User-Agent": "mos-ski-coach-map-builder/1.0"})
    r.raise_for_status()
    return r.content


def main():
    for stack in ("Noto Sans Regular", "Noto Sans Medium"):
        d = RES / "Glyphs" / stack
        d.mkdir(parents=True, exist_ok=True)
        for rng in RANGES:
            data = get(f"{GLYPHS}/{quote(stack)}/{rng}.pbf")
            (d / f"{rng}.pbf").write_bytes(data)
            print(f"{stack}/{rng}.pbf {len(data)} bytes")
    f = RES / "Fonts" / "Outfit.ttf"
    f.parent.mkdir(parents=True, exist_ok=True)
    try:
        data = get(OUTFIT)
        if data[:4] != b"\x00\x01\x00\x00":
            raise ValueError("not a TrueType file")
        f.write_bytes(data)
        print(f"Outfit.ttf {len(data)} bytes")
    except Exception as e:  # the app falls back to the system font
        print(f"Outfit font not available: {e}")


if __name__ == "__main__":
    main()

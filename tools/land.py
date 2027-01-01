#!/usr/bin/env python3
"""Makes Resources/land-50m.bin from Natural Earth's 1:50m land and lakes, as GeoJSON.

tools/land.py ne_50m_land.geojson ne_50m_lakes.geojson Resources/land-50m.bin
Version 5.1.2, from https://raw.githubusercontent.com/nvkelso/natural-earth-vector/v5.1.2/geojson/, with SHA-256
e874b27a51d146452be360cafb3cc50c86001074a67d534113e6534682f9826b for the land and
d350b75978b26fe839b797c2c529b2fb8f47fb3983c03f4964e36d5df9378a52 for the lakes.
The file is little-endian int16 pairs, longitude and latitude in 1/180 degree. A pair of -32768 stands before, between and after rings.
Each ring ends where it starts. Going counterclockwise it adds land, clockwise it takes it away.
"""
import json
import math
import struct
import sys

UNIT = 180       # to the degree, so that 180 degrees fits an int16
ISLAND, LAKE = 300, 1000   # km²: smaller ones are left out, or they pepper the whole globe
BREAK = struct.pack("<hh", -32768, -32768)


def signed(ring):
    """Twice the area in square degrees, above 0 if counterclockwise."""
    return sum(a[0] * b[1] - b[0] * a[1] for a, b in zip(ring, ring[1:]))


def size(ring):
    """In km², close enough for a small ring."""
    flat = [(p[0] * math.cos(math.radians(p[1])), p[1]) for p in ring]
    return abs(signed(flat)) / 2 * (40030 / 360) ** 2


def rings(path, sign, smallest):
    """The rings of a file, each turned so that its outside counts as sign and a hole as its opposite. Those under so many km² are left out."""
    with open(path, encoding="utf-8") as file:
        features = json.load(file)["features"]
    for feature in features:
        shape = feature["geometry"]
        for polygon in [shape["coordinates"]] if shape["type"] == "Polygon" else shape["coordinates"]:
            for i, ring in enumerate(polygon):
                ring = [p[:2] for p in ring]
                if size(ring) < smallest:
                    if i == 0:
                        break
                    continue
                turn = sign if i == 0 else -sign
                yield ring if signed(ring) * turn > 0 else ring[::-1]


def main(land, lakes, target):
    out, kept = BREAK, 0
    for ring in [*rings(land, 1, ISLAND), *rings(lakes, -1, LAKE)]:
        points = [(round(x * UNIT), round(y * UNIT)) for x, y in ring]
        points = [p for i, p in enumerate(points) if i == 0 or p != points[i - 1]]
        if len(points) > 3:
            out += b"".join(struct.pack("<hh", *p) for p in points) + BREAK
            kept += 1
    with open(target, "wb") as file:
        file.write(out)
    print(f"{kept} rings, {len(out) // 4 - kept - 1} points, {len(out)} bytes")


main(*sys.argv[1:])

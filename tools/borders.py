#!/usr/bin/env python3
"""Makes Resources/borders-50m.bin from Natural Earth's 1:50m admin 0 boundary lines on land, as GeoJSON.

tools/borders.py ne_50m_admin_0_boundary_lines_land.geojson Resources/borders-50m.bin
The file is little-endian int16 pairs, longitude and latitude in 1/180 degree. A pair of -32768 stands before, between and after lines.
"""
import json
import math
import struct
import sys

UNIT = 180          # to the degree, so that 180 degrees fits an int16
TOLERANCE = 0.015   # degrees a line may move when points are left out: a quarter of a pixel on a large screen
LONGEST = 4         # degrees of arc between points: each pair is joined by a straight line on the screen
DASH, GAP = 0.45, 0.35
BREAK = struct.pack("<hh", -32768, -32768)


def flat(p, q):
    """From p to q in degrees of arc, close enough over a short way."""
    return (q[0] - p[0]) * math.cos(math.radians((p[1] + q[1]) / 2)), q[1] - p[1]


def off(p, a, b):
    """How far p is from the segment a to b."""
    (x, y), (bx, by) = flat(a, p), flat(a, b)
    t = max(0, min(1, (x * bx + y * by) / ((bx * bx + by * by) or 1)))
    return math.hypot(x - t * bx, y - t * by)


def simplify(line):
    """Douglas-Peucker."""
    if len(line) < 3:
        return line
    i = max(range(1, len(line) - 1), key=lambda i: off(line[i], line[0], line[-1]))
    if off(line[i], line[0], line[-1]) <= TOLERANCE:
        return [line[0], line[-1]]
    return simplify(line[:i + 1])[:-1] + simplify(line[i:])


def bent(a, b):
    """Points from a to b, close enough that the straight line on the globe between two of them keeps to the line on the map."""
    def place(p):
        x, y = map(math.radians, p)
        return math.cos(y) * math.cos(x), math.cos(y) * math.sin(x), math.sin(y)

    x, y, z = (i + j for i, j in zip(place(a), place(b)))
    middle = [(a[0] + b[0]) / 2, (a[1] + b[1]) / 2]
    drawn = math.degrees(math.atan2(y, x)), math.degrees(math.atan2(z, math.hypot(x, y)))
    if math.hypot(*flat(middle, drawn)) <= TOLERANCE and math.hypot(*flat(a, b)) <= LONGEST:
        return [a]
    return bent(a, middle) + bent(middle, b)


def dashes(line):
    """Starts and ends with a dash, stretched a little to fit."""
    at = [0.0]
    for a, b in zip(line, line[1:]):
        at.append(at[-1] + math.hypot(*flat(a, b)))
    count = max(1, round((at[-1] + GAP) / (DASH + GAP)))
    scale = at[-1] / (count * (DASH + GAP) - GAP)

    def point(s):
        i = next((i for i in range(1, len(at) - 1) if at[i] >= s), len(at) - 1)
        t = (s - at[i - 1]) / ((at[i] - at[i - 1]) or 1)
        return [a + (b - a) * t for a, b in zip(line[i - 1], line[i])]

    for n in range(count):
        start = n * (DASH + GAP) * scale
        end = start + DASH * scale
        yield [point(start)] + [p for p, s in zip(line, at) if start < s < end] + [point(end)]


def main(source, target):
    with open(source, encoding="utf-8") as file:
        features = json.load(file)["features"]
    lines, seen = [], set()
    for feature in features:
        shape = feature["geometry"]
        for line in [shape["coordinates"]] if shape["type"] == "LineString" else shape["coordinates"]:
            # The source has one line twice, under two claims.
            if str(line) in seen:
                continue
            seen.add(str(line))
            line = simplify([p[:2] for p in line])
            line = [p for a, b in zip(line, line[1:]) for p in bent(a, b)] + [line[-1]]
            lines += [line] if feature["properties"]["FEATURECLA"].startswith("International") else dashes(line)
    out, kept = BREAK, 0
    for line in lines:
        points = [(round(x * UNIT), round(y * UNIT)) for x, y in line]
        points = [p for i, p in enumerate(points) if i == 0 or p != points[i - 1]]
        if len(points) > 1:
            out += b"".join(struct.pack("<hh", *p) for p in points) + BREAK
            kept += 1
    with open(target, "wb") as file:
        file.write(out)
    print(f"{kept} lines, {len(out) // 4 - kept - 1} points, {len(out)} bytes")


main(*sys.argv[1:])

#!/usr/bin/env python3
"""Makes Resources/cities.txt from Natural Earth's 1:10m populated places, simple, as GeoJSON.

tools/cities.py ne_10m_populated_places_simple.geojson Resources/cities.txt
These are the cities beyond the ones in PlacesLayer.swift, a line each: name, latitude, longitude, with tabs between. More important ones
come first. Each of the first group is SPACING[0] degrees of arc or more from every city before it, and after an empty line SPACING[1].
"""
import json
import math
import re
import sys

SPACING = 8, 4


def point(latitude, longitude):
    y, x = math.radians(latitude), math.radians(longitude)
    return math.cos(y) * math.cos(x), math.cos(y) * math.sin(x), math.sin(y)


def main(source, out):
    with open("Sources/SeaSaltBackground/PlacesLayer.swift", encoding="utf-8") as f:
        first = re.findall(r'Place\("([^"]+)", (-?[\d.]+), (-?[\d.]+)\)', f.read())
    names, points = {n for n, _, _ in first}, [point(float(y), float(x)) for _, y, x in first]
    with open(source, encoding="utf-8") as f:
        cities = [c["properties"] for c in json.load(f)["features"]]
    # Capitals, then the places Natural Earth shows at the smallest scales, then the largest.
    cities.sort(key=lambda c: (not c["adm0cap"], c["scalerank"], -c["pop_max"], c["ne_id"]))
    groups = []
    for spacing in SPACING:
        lines = []
        for c in cities:
            name, here = " ".join(c["name"].split()), point(c["latitude"], c["longitude"])
            if name in names or any(sum(a * b for a, b in zip(here, p)) > math.cos(math.radians(spacing)) for p in points):
                continue
            names.add(name)
            points.append(here)
            lines.append(f"{name}\t{c['latitude']:.2f}\t{c['longitude']:.2f}\n")
        groups.append("".join(lines))
    with open(out, "w", encoding="utf-8") as f:
        f.write("\n".join(groups))
    print(" and ".join(str(g.count("\n")) for g in groups), "cities")


main(*sys.argv[1:])

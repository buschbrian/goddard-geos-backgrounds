#!/usr/bin/env python3
"""Makes web/js/places/world.txt, what the browser version looks a city up in, from Natural Earth's 1:10m populated places, simple, as GeoJSON.

tools/search.py ne_10m_populated_places_simple.geojson web/js/places/world.txt
A line for each place, the largest first: name, region, country, latitude, longitude, and its other names if it has any, with tabs between.
"""
import json
import re
import sys


def words(text):
    return " ".join((text or "").split())


def main(source, out):
    with open(source, encoding="utf-8") as f:
        cities = [c["properties"] for c in json.load(f)["features"]]
    cities.sort(key=lambda c: (-c["pop_max"], c["ne_id"]))
    with open(out, "w", encoding="utf-8") as f:
        for c in cities:
            name = words(c["name"])
            others = [words(o) for o in re.split(r"[,|;]", f"{c['namepar'] or ''}|{c['namealt'] or ''}")]
            others = list(dict.fromkeys(o for o in others if o and o != name))
            line = [name, words(c["adm1name"]), words(c["adm0name"]), f"{c['latitude']:.2f}", f"{c['longitude']:.2f}"]
            f.write("\t".join(line + (["|".join(others)] if others else [])) + "\n")
    print(len(cities), "places")


main(*sys.argv[1:])

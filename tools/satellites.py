#!/usr/bin/env python3
"""Makes Resources/satellites.json from a table of facts about spacecraft.

tools/satellites.py catalog-checked.json Resources/satellites.json
Left out: an instrument that rides on a commercial satellite, and every fact the table has no source for. The order is the one in which
the app names and describes them: first those that NASA lists among what GEOS-FP takes in, then Earth science, then the rest.
"""
import datetime
import json
import re
import sys

LEFT_OUT = {"gold"}
SHORT = {"iss": "ISS"}
# The table confirms only some of the operators it lists for these.
OPERATORS = {"gracefo1": ["NASA"], "gracefo2": ["NASA"], "solar1": ["NOAA"]}
# No dated source says how this one is.
STATUS = {"aepex": "status not confirmed (the university laboratory lists it as current, on a page without a date)"}
# Shorter than the table's, to fit two lines on the card.
MMS = "One of four craft studying how magnetic fields snap and reconnect, freeing energy."
CARDS = {
    "aqua": "Tracks Earth's water: clouds, rain, vapor, sea ice, snow, soil moisture and ocean temperature.",
    "arase": "Flies through the radiation belts to learn how particles there reach very high energies.",
    "reimei": "A small Japanese satellite that tested new technology and studied the northern lights.",
    **{f"mms{i}": MMS for i in range(1, 5)},
}
ORBITS = {"low": "low", "geostationary": "high", "geosynchronous (inclined)": "high", "highly elliptical": "high"}


def plain(text):
    return re.sub(r"\s*\([^)]*\)", "", text).strip()


def sentence(text, most=110):
    """The first sentence, for a table without cards."""
    first = re.split(r"(?<=\.)\s", text)[0]
    return first if len(first) <= most else first[: most - 1].rsplit(" ", 1)[0].rstrip(",;:") + "…"


def where(craft):
    kind, low, high = craft["orbit"]["class"], craft["orbit"]["minAltKm"], craft["orbit"]["maxAltKm"]
    km = (low + high) / 2
    if "Moon" in kind:
        return "Around the Moon"
    if "L1" in kind:
        return f"Between the Earth and the Sun, {km / 1e6:.1f} million km away"
    day = datetime.date.fromisoformat(craft["orbit"]["window"][:10])
    day = f"{day.day} {day:%B %Y}"
    return f"{km / 1e9:.1f} billion km away on {day}" if km >= 1e9 else f"{km / 1e6:.0f} million km away on {day}"


def entry(craft):
    # A table that was not checked has only its own list of what is unconfirmed.
    checked, doubtful = craft.get("checked"), {u["field"] for u in craft["unconfirmed"]}

    def known(field):
        return bool(checked[field]) if checked is not None and field in checked else field not in doubtful

    status = craft["status"]
    if not ((checked or {}).get("status") if checked is not None else craft["statusSource"]) or status.startswith(("working", "unconfirmed")):
        status = None
    operators = [plain(o) for o in craft["operators"]] if known("operators") else OPERATORS.get(craft["id"], [])
    full = re.sub(r"\s*\(SSC [^)]*\)", "", craft["fullName"])
    return {
        "id": craft["id"],
        "name": craft["name"],
        "short": SHORT.get(craft["id"], plain(craft["name"])),
        "mission": full if known("fullName") and full != craft["name"] else None,
        "family": craft.get("family"),
        "operators": operators,
        "launched": craft["launched"],
        "launchSource": craft["launchSource"] if craft["launched"] else None,
        "isEarthScience": craft["kind"].startswith("Earth science"),
        "orbit": ORBITS.get(craft["orbit"]["class"]),
        "where": None if craft["orbit"]["class"] in ORBITS else where(craft),
        "card": CARDS.get(craft["id"]) or craft.get("card") or sentence(craft["purpose"]),
        "status": STATUS.get(craft["id"], status),
        # One put in storage since NASA wrote its list, GOES-16, observes nothing for the model now.
        "feeds": craft["feedsGEOS"] and not status,
        "source": (checked or {}).get("purpose") or craft["sources"][0],
    }


def main(source, out):
    with open(source, encoding="utf-8") as f:
        crafts = [entry(c) for c in json.load(f) if c["scientific"] and c["id"] not in LEFT_OUT]
    crafts.sort(key=lambda c: (c["orbit"] is None, not c["feeds"], not c["isEarthScience"]))
    with open(out, "w", encoding="utf-8") as f:
        f.write("[\n" + ",\n".join(json.dumps({k: v for k, v in c.items() if v is not None}, ensure_ascii=False) for c in crafts) + "\n]\n")
    print(f"{sum(c['orbit'] is not None for c in crafts)} around the Earth, {sum(c['orbit'] is None for c in crafts)} elsewhere")


main(*sys.argv[1:])

#!/usr/bin/env python3
"""Recolours the parchment map into one map per skin (docs/SKINS.md).

    python3 ios/Tools/skin_maps.py

Reads RoadsAndRunes/Resources/MapStyles/parchment.json (OpenFreeMap's positron) and writes
skin-*.json beside it. Change a colour here, not in the written files.
"""
import copy
import json
import pathlib

HERE = pathlib.Path(__file__).resolve().parent.parent / "RoadsAndRunes/Resources/MapStyles"

SKINS = {
    "today": dict(
        land="#FBF4E6", block="#F6ECD8", park="#CBD6A8", wood="#BCCB95", water="#A6C6C6", shore="#6E9698",
        building="#EBDFC8", building_edge="#DDCDB0", path="#D9C7A6", minor="#EADDC4", minor_edge="#D2BF9D",
        major="#EBC98C", major_edge="#B8965A", rail="#BCAE97",
        text="#474238", text_strong="#201E1D", text_water="#3F6466", halo="rgba(251,244,230,0.9)"),
    "lantern-night": dict(
        land="#201B3B", block="#231D40", park="#1D3A3F", wood="#1A3639", water="#12485C", shore="#5FB4BE",
        building="#29234A", building_edge="#373060", path="#3F3768", minor="#514880", minor_edge="#2A2450",
        major="#F4B871", major_edge="#A8651B", rail="#463E70", glow="rgba(255,156,69,0.38)",
        text="#C9BEDB", text_strong="#FFF6E4", text_water="#9AD3DA", halo="rgba(23,17,46,0.9)"),
    "lantern-day": dict(
        land="#F1ECF7", block="#EBE4F3", park="#CFE3CC", wood="#BFD9BE", water="#A9D6DF", shore="#2F7F8C",
        building="#DFD6EA", building_edge="#C9BCDA", path="#CDBFDD", minor="#FFFFFF", minor_edge="#C4B6D6",
        major="#FFD08F", major_edge="#C57A2B", rail="#B5A6C9",
        text="#5D4668", text_strong="#231A40", text_water="#1F6672", halo="rgba(246,243,250,0.9)"),
    "tabletop": dict(
        land="#BFE07A", block="#C9E58B", park="#8FCB5B", wood="#6DB84C", water="#35B6E6", shore="#FFFDF3",
        building="#F7E7B4", building_edge="#E0B98A", path="#F4E7B0", minor="#FFF6D0", minor_edge="#D9B66A",
        major="#FFD23F", major_edge="#E08A2B", rail="#B98A52", raised=True,
        text="#1D3F80", text_strong="#12305F", text_water="#0B4F86", halo="rgba(255,253,243,0.92)"),
    "clear": dict(
        land="#F6F7F5", block="#F0F2EF", park="#DCEBD5", wood="#CFE3C6", water="#BFDDEB", shore="#A9CDDE",
        building="#E9EAE7", building_edge="#DADCD9", path="#D2D6D2", minor="#FFFFFF", minor_edge="#DADCD9",
        major="#FFFFFF", major_edge="#C9CCC9", rail="#C4C8C6",
        text="#5C6468", text_strong="#15181A", text_water="#3A6C82", halo="rgba(255,255,255,0.92)"),
}


def recolour(style: dict, name: str, c: dict) -> dict:
    out = copy.deepcopy(style)
    out["name"] = f"Roads & Runes {name} (from OpenFreeMap positron)"
    layers = []
    for layer in out["layers"]:
        i, paint = layer["id"], layer.setdefault("paint", {})
        kind = layer["type"]
        if i == "background":
            paint["background-color"] = c["land"]
        elif i == "park":
            paint["fill-color"] = c["park"]
        elif i == "landcover_wood":
            paint["fill-color"] = c["wood"]
        elif i.startswith("landuse") or i == "aeroway-area":
            paint["fill-color"] = c["block"]
        elif i == "water":
            paint["fill-color"] = c["water"]
        elif i == "waterway":
            paint["line-color"] = c["water"]
        elif i == "building":
            paint["fill-color"], paint["fill-outline-color"] = c["building"], c["building_edge"]
        elif i.startswith(("road_area_pier", "road_pier")):
            paint["fill-color" if kind == "fill" else "line-color"] = c["block"]
        elif i.startswith("railway"):
            paint["line-color"] = c["land"] if "dashline" in i else c["rail"]
        elif i.startswith("boundary"):
            paint["line-color"] = c["rail"]
        elif i == "highway_path":
            paint["line-color"] = c["path"]
        elif i == "highway_minor":
            edge = copy.deepcopy(layer)
            edge["id"] = "highway_minor_casing"
            edge["paint"]["line-color"] = c["minor_edge"]
            edge["paint"]["line-width"] = ["interpolate", ["exponential", 1.55], ["zoom"], 13, 2.6, 20, 24]
            layers.append(edge)
            paint["line-color"], paint["line-opacity"] = c["minor"], 1
        elif kind == "line" and ("highway" in i or "motorway" in i or "aeroway" in i):
            if "casing" in i:
                paint["line-color"] = c["major_edge"]
                if "glow" in c and i in ("highway_major_casing", "highway_motorway_casing"):
                    glow = copy.deepcopy(layer)
                    glow["id"] = i + "_glow"
                    glow["layout"] = {"line-cap": "round", "line-join": "round"}
                    glow["paint"] = {"line-color": c["glow"], "line-blur": 8,
                                     "line-width": ["interpolate", ["exponential", 1.3], ["zoom"], 10, 6, 20, 44]}
                    layers.append(glow)
            else:
                paint["line-color"] = c["major"]
        elif kind == "symbol" and "text-color" in paint:
            water = i.startswith("water")
            place = i.startswith("label")
            paint["text-color"] = c["text_water"] if water else c["text_strong"] if place else c["text"]
            paint["text-halo-color"] = c["halo"]
            if i.startswith("poi") and name == "lantern-night":
                paint["icon-opacity"] = 0.75
        layers.append(layer)
        if i == "water":
            layers.append({"id": "water_shore", "type": "line", "source": "openmaptiles", "source-layer": "water",
                           "minzoom": 12, "paint": {"line-color": c["shore"], "line-width": 3 if c.get("raised") else 1.2,
                                                    "line-opacity": 0.9}})
        if i == "building" and c.get("raised"):
            # Blocks standing up from the board; the flat ones stay under them for the far zooms.
            layers.append({"id": "building_blocks", "type": "fill-extrusion", "source": "openmaptiles",
                           "source-layer": "building", "minzoom": 14, "paint": {
                               "fill-extrusion-color": ["match", ["%", ["to-number", ["id"], 0], 3], 0, "#F7E7B4", 1, "#F4B9A0", "#FFF1D2"],
                               "fill-extrusion-height": ["min", 45, ["coalesce", ["get", "render_height"], 8]],
                               "fill-extrusion-base": ["coalesce", ["get", "render_min_height"], 0],
                               "fill-extrusion-opacity": 0.95}})
    if c.get("raised"):
        # A standing block may hide nothing that is written on the board or drawn over it.
        blocks = [x for x in layers if x["id"] == "building_blocks"]
        layers = [x for x in layers if x["id"] != "building_blocks"]
        first = next(k for k, x in enumerate(layers) if x["type"] == "symbol")
        layers[first:first] = blocks
    out["layers"] = layers
    return out


def main() -> None:
    base = json.loads((HERE / "parchment.json").read_text())
    for name, colours in SKINS.items():
        path = HERE / f"skin-{name}.json"
        path.write_text(json.dumps(recolour(base, name, colours), separators=(",", ":"), sort_keys=True) + "\n")
        print(path.name, path.stat().st_size)


if __name__ == "__main__":
    main()

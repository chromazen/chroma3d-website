"""Read saved Bambu projects without modifying them or contacting a printer.

Bounds describe printable geometry in the saved project, not measured prints.
Creation dates and MakerLab tags establish file provenance, not licence rights.
"""
import argparse
import hashlib
import json
import math
import posixpath
import xml.etree.ElementTree as ET
import zipfile
from pathlib import Path

PROJECTS = {
    "mahalakshmi": "Lakshmi/Goddess Mahalakshmi 3MF.3mf",
    "bhuvaneshwari": "Devi Bhuvaneshwari/Bhuvaneshwari 3MF.3mf",
    "ram-darbar": "Pattabhisheka Ramar/3MF/Pattabhisheka Ramar Full Set.3mf",
    "lakshmi-narasimha": "Lakshmi Narasimhar/Print Files/Lakshmi Narasimhar 3MF.3mf",
    "venkateshwara": "Tirupati Venkateshwara Swamy/Print Files/Lord Venkateshwara 3MF.3mf",
}
IDENTITY = (1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0)


def local(tag):
    return tag.rsplit("}", 1)[-1]


def transform(text):
    values = tuple(map(float, text.split())) if text else IDENTITY
    if len(values) != 12 or not all(map(math.isfinite, values)):
        raise ValueError("Invalid 3MF transform")
    return values


def point(p, t):
    return tuple(sum(p[j] * t[j * 3 + i] for j in range(3)) + t[9 + i] for i in range(3))


def printable_bounds(archive):
    roots = {}

    def root(path):
        path = posixpath.normpath(path.lstrip("/"))
        if path.startswith("../"):
            raise ValueError("External model path is unsupported")
        if path not in roots:
            roots[path] = ET.fromstring(archive.read(path))
        return roots[path]

    def vertices(path, object_id, seen=()):
        key = (path, object_id)
        if key in seen:
            raise ValueError("Cyclic component reference")
        resources = next(n for n in root(path) if local(n.tag) == "resources")
        obj = next(n for n in resources if local(n.tag) == "object" and n.get("id") == object_id)
        for n in obj:
            if local(n.tag) == "mesh":
                for v in n.iter():
                    if local(v.tag) == "vertex":
                        p = tuple(float(v.get(k)) for k in ("x", "y", "z"))
                        if not all(map(math.isfinite, p)):
                            raise ValueError("Invalid model coordinate")
                        yield p
            elif local(n.tag) == "components":
                for c in n:
                    target = next((v for k, v in c.attrib.items() if local(k) == "path"), path)
                    target = target.lstrip("/") if target.startswith("/") else posixpath.normpath(posixpath.join(posixpath.dirname(path), target)) if target != path else path
                    t = transform(c.get("transform"))
                    for p in vertices(target, c.get("objectid"), (*seen, key)):
                        yield point(p, t)

    main = root("3D/3dmodel.model")
    unit = main.get("unit", "millimeter")
    units = {"micron": .001, "millimeter": 1, "centimeter": 10, "meter": 1000, "inch": 25.4, "foot": 304.8}
    if unit not in units:
        raise ValueError("Unsupported model unit")
    result = []
    for build in main:
        if local(build.tag) != "build":
            continue
        for item in build:
            if item.get("printable", "1") == "0":
                continue
            t = transform(item.get("transform"))
            lo, hi, count = [math.inf] * 3, [-math.inf] * 3, 0
            for p in vertices("3D/3dmodel.model", item.get("objectid")):
                q = point(p, t)
                for i in range(3):
                    lo[i], hi[i] = min(lo[i], q[i]), max(hi[i], q[i])
                count += 1
            if not count:
                raise ValueError("Printable object has no vertices")
            result.append({"object_id": item.get("objectid"), "dimensions_mm": [round((hi[i] - lo[i]) * units[unit], 5) for i in range(3)]})
    return result


def inspect(path):
    digest = hashlib.sha256(path.read_bytes()).hexdigest()
    with zipfile.ZipFile(path) as z:
        root = ET.fromstring(z.read("3D/3dmodel.model"))
        metadata = {n.get("name"): n.text for n in root if local(n.tag) == "metadata"}
        settings = json.loads(z.read("Metadata/project_settings.config"))
        model = ET.fromstring(z.read("Metadata/model_settings.config"))
        plates = []
        for plate in model.findall(".//plate"):
            meta = {n.get("key"): n.get("value") for n in plate.findall("metadata")}
            instances = [{n.get("key"): n.get("value") for n in instance.findall("metadata")} for instance in plate.findall("model_instance")]
            plates.append({"plate_id": meta.get("plater_id"), "instances": instances})
        keys = ("printer_settings_id", "nozzle_diameter", "filament_settings_id", "filament_type", "layer_height", "sparse_infill_density", "enable_support", "support_type", "support_threshold_angle", "curr_bed_type", "print_settings_id")
        return {"sha256": digest, "saved_geometry": printable_bounds(z), "plates": plates,
                "settings": {k: settings.get(k) for k in keys},
                "gcode_entries": [n for n in z.namelist() if n.endswith(".gcode")],
                "slice_info_has_plates": bool(ET.fromstring(z.read("Metadata/slice_info.config")).findall(".//plate")),
                "provenance": {k: metadata.get(k) for k in ("Application", "CreationDate", "MakerLab", "License")},
                "status": "saved_geometry_and_settings_only; not a production slice, physical measurement or rights approval"}


def checked_slice(result, target_height, objects):
    """Reject native success responses that still clip geometry below the bed."""
    if result.get("return_code") != 0 or len(result.get("sliced_plates", [])) != 1:
        raise ValueError("Native slicing did not produce exactly one successful plate")
    plate = result["sliced_plates"][0]
    if plate.get("warning_message") or len(plate.get("objects", [])) != objects:
        raise ValueError("Review slicer warnings or unexpected unit quantity")
    boxes = [o["bbox"] for o in plate["objects"]]
    if any(b["z"] < -.001 or min(b["width"], b["height"], b["depth"]) <= 0 for b in boxes):
        raise ValueError("Slice clips geometry below the build plate")
    if abs(max(b["height"] for b in boxes) - target_height) > .01:
        raise ValueError("Native geometry does not match the intended tallest height")
    grams = sum(f["total_used_g"] for f in plate["filaments"])
    seconds = plate["total_predication"]
    if not all(math.isfinite(v) and v > 0 for v in (grams, seconds)):
        raise ValueError("Missing native material or duration estimate")
    return {"plate_id": plate["id"], "whole_unit_material_g": grams, "whole_unit_seconds": seconds,
            "active_filaments": [{k: f.get(k) for k in ("id", "filament_id", "total_used_g")} for f in plate["filaments"]],
            "objects": [{"name": o["name"], "dimensions_mm": [o["bbox"][k] for k in ("width", "depth", "height")],
                         "minimum_z_mm": o["bbox"]["z"], "triangles": o["triangle_count"]} for o in plate["objects"]],
            "warning": plate.get("warning_message", "")}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--models-root", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    result = {slug: {"asset": relative, **inspect(args.models_root / relative)} for slug, relative in PROJECTS.items()}
    if args.output.exists():
        previous = json.loads(args.output.read_text(encoding="utf-8"))
        for slug, row in result.items():
            old = previous.get(slug, {})
            if old.get("sha256") == row["sha256"] and old.get("generated_slice"):
                row["generated_slice"] = old["generated_slice"]
    args.output.write_text(json.dumps(result, indent=2) + "\n", encoding="utf-8")
    for slug, row in result.items():
        print(json.dumps({"product": slug, "saved_geometry_mm": row["saved_geometry"], "plates": len(row["plates"]), "gcode": len(row["gcode_entries"])}))

"""Slice private copies with saved settings. Never send data to a printer.

Only approved target scaling changes; preserve orientation, nozzle, supports and
material profiles. Native output must independently confirm height and grounding.
No physical print, labour, package or commercial-release verification is implied.
"""
import argparse
import hashlib
import importlib.util
import json
import shutil
import subprocess
import xml.etree.ElementTree as ET
import zipfile
from pathlib import Path

spec = importlib.util.spec_from_file_location("inspect_assets", Path(__file__).with_name("inspect-manufacturing-assets.py"))
assets = importlib.util.module_from_spec(spec)
spec.loader.exec_module(assets)


def scaled_copy(source, destination, factor):
    if factor == 1:
        shutil.copyfile(source, destination)
        return
    with zipfile.ZipFile(source) as zin, zipfile.ZipFile(destination, "w", zipfile.ZIP_DEFLATED) as zout:
        raw = zin.read("3D/3dmodel.model")
        import io
        for _, (prefix, uri) in ET.iterparse(io.BytesIO(raw), events=["start-ns"]):
            ET.register_namespace(prefix, uri)
        root = ET.fromstring(raw)
        build = next(n for n in root if assets.local(n.tag) == "build")
        for item in build:
            t = list(assets.transform(item.get("transform")))
            t[:9] = [v * factor for v in t[:9]]
            # Scale from global Z=0, not the old model centre. CLI --scale left
            # geometry below the bed; those native results must not be imported.
            t[11] *= factor
            item.set("transform", " ".join(format(v, ".12g") for v in t))
        for info in zin.infolist():
            zout.writestr(info, ET.tostring(root, encoding="utf-8", xml_declaration=True) if info.filename == "3D/3dmodel.model" else zin.read(info.filename))


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--models-root", type=Path, required=True)
    p.add_argument("--bambu", type=Path, required=True)
    p.add_argument("--private-output", type=Path, required=True)
    p.add_argument("--manifest", type=Path, required=True)
    a = p.parse_args()
    evidence = json.loads(a.manifest.read_text(encoding="utf-8"))
    jobs = [("bhuvaneshwari", 1.8, 180, 1, 1), ("lakshmi-narasimha", 1.8, 180, 1, 1),
            ("venkateshwara", 1.1, 220, 1, 1), ("ram-darbar", 1, 220, 1, 4)]
    a.private_output.mkdir(parents=True, exist_ok=True)
    for slug, scale, height, plate, count in jobs:
        source = a.models_root / assets.PROJECTS[slug]
        source_hash = hashlib.sha256(source.read_bytes()).hexdigest()
        if source_hash != evidence[slug]["sha256"]:
            raise ValueError("Source changed since inspection: " + slug)
        work = a.private_output / slug
        work.mkdir(exist_ok=True)
        destination = work / "target-source.3mf"
        scaled_copy(source, destination, scale)
        args = [str(a.bambu.resolve()), "--slice", str(plate), "--arrange", "0", "--debug", "2", "--export-3mf", "sliced.3mf", "target-source.3mf"]
        with (work / "native.stdout").open("wb") as out, (work / "native.stderr").open("wb") as err:
            run = subprocess.run(args, cwd=work, stdout=out, stderr=err, timeout=600, creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
        try:
            if run.returncode != 0:
                raise ValueError("Native process failed")
            result = json.loads((work / "result.json").read_text(encoding="utf-8"))
            summary = assets.checked_slice(result, height, count)
            export = work / "sliced.3mf"
            with zipfile.ZipFile(export) as z:
                if not any(n.endswith(".gcode") for n in z.namelist()):
                    raise ValueError("Export has no executable slice data")
                header = ET.fromstring(z.read("Metadata/slice_info.config"))
                version = next(n.get("value") for n in header.findall(".//header_item") if n.get("key") == "X-BBL-Client-Version")
            evidence[slug]["generated_slice"] = {**summary, "status": "native_slice_verified_not_physically_measured",
                "slicer_version": version, "source_sha256": source_hash, "target_scale": scale,
                "target_source_sha256": hashlib.sha256(destination.read_bytes()).hexdigest(),
                "export_sha256": hashlib.sha256(export.read_bytes()).hexdigest(),
                "artifact": slug + "/sliced.3mf", "selection": "saved plate 1; no auto-arrangement; whole unit/set",
                "physical_validation": "existing owner validation is preserved; no printer operation performed"}
            print(json.dumps({"product": slug, "status": "native_slice_verified", "grams": summary["whole_unit_material_g"], "hours": summary["whole_unit_seconds"] / 3600}), flush=True)
        except (ValueError, KeyError, FileNotFoundError, zipfile.BadZipFile) as e:
            evidence[slug]["generated_slice"] = {"status": "rejected_requires_review", "reason": str(e)}
            print(json.dumps({"product": slug, "status": "rejected_requires_review", "reason": str(e)}), flush=True)
        if hashlib.sha256(source.read_bytes()).hexdigest() != source_hash:
            raise ValueError("Original source was modified")
        a.manifest.write_text(json.dumps(evidence, indent=2) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()

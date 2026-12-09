"""Check evidence bounds against independently specified transformed geometry."""
import importlib.util
import io
import unittest
import zipfile
from pathlib import Path

spec = importlib.util.spec_from_file_location("inspect_assets", Path(__file__).parents[2] / "scripts/inspect-manufacturing-assets.py")
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)


class EvidenceBounds(unittest.TestCase):
    def archive(self, unit="millimeter", component="2 0 0 0 3 0 0 0 4 10 20 30"):
        data = io.BytesIO()
        with zipfile.ZipFile(data, "w") as z:
            z.writestr("3D/3dmodel.model", f'''<model unit="{unit}"><resources><object id="2"><components><component objectid="1" path="/3D/Objects/part.model" transform="{component}"/></components></object></resources><build><item objectid="2" transform="0 1 0 -1 0 0 0 0 1 100 200 300"/><item objectid="missing" printable="0"/></build></model>''')
            z.writestr("3D/Objects/part.model", '<model><resources><object id="1"><mesh><vertices><vertex x="0" y="0" z="0"/><vertex x="2" y="0" z="0"/><vertex x="0" y="3" z="0"/><vertex x="0" y="0" z="5"/></vertices></mesh></object></resources></model>')
        return zipfile.ZipFile(data)

    def test_component_scale_then_build_rotation_and_nonprintable_exclusion(self):
        with self.archive() as z:
            self.assertEqual(module.printable_bounds(z), [{"object_id": "2", "dimensions_mm": [9, 4, 20]}])

    def test_declared_units(self):
        with self.archive(unit="centimeter") as z:
            self.assertEqual(module.printable_bounds(z)[0]["dimensions_mm"], [90, 40, 200])

    def test_nonfinite_transform_cannot_be_imported(self):
        with self.archive(component="nan 0 0 0 1 0 0 0 1 0 0 0") as z:
            with self.assertRaises(ValueError):
                module.printable_bounds(z)

    def slice_result(self, z=0, height=180):
        return {"return_code": 0, "sliced_plates": [{"id": 1, "warning_message": "", "total_predication": 7200,
            "filaments": [{"total_used_g": 120}], "objects": [{"name": "synthetic", "triangle_count": 4,
                "bbox": {"x": 0, "y": 0, "z": z, "width": 40, "depth": 30, "height": height}}]}]}

    def test_clipped_native_success_cannot_be_imported(self):
        with self.assertRaisesRegex(ValueError, "below"):
            module.checked_slice(self.slice_result(z=-40), 180, 1)

    def test_wrong_height_or_quantity_requires_review(self):
        for height, count in [(220, 1), (180, 4)]:
            with self.assertRaises(ValueError):
                module.checked_slice(self.slice_result(), height, count)

    def test_whole_job_totals_are_not_multiplied_by_quantity(self):
        r = self.slice_result()
        r["sliced_plates"][0]["objects"] *= 4
        value = module.checked_slice(r, 180, 4)
        self.assertEqual(value["whole_unit_material_g"], 120)
        self.assertEqual(value["whole_unit_seconds"], 7200)


if __name__ == "__main__":
    unittest.main()

"""Strict rule: predictions never use demo, sample, mock or placeholder data.

When a real input is missing the engine must refuse and name it, never substitute values.
"""

import re
from datetime import date
from pathlib import Path
from unittest import TestCase

from app import assistant_farms as farms
from app.assistant_model import ToolContext
from app.science.fertilizer import fertilizer_reminder

ROOT = Path(__file__).resolve().parents[2]
# Code that produces or displays predictions: the backend app and the officer dashboard.
SCANNED = [ROOT / "backend" / "app", ROOT / "frontend" / "src"]
DEMO_DEFINITION = re.compile(r"\b(?:DEMO|SAMPLE|MOCK|FAKE|DUMMY)_?\w*\s*[:=]")
DEMO_IMPORT = re.compile(r"(?:import|from)\s+['\"]?(?:faker|@faker-js|unittest\.mock|msw)\b")


class NoDemoDataTest(TestCase):
    def test_missing_crop_and_weather_are_refused_not_filled_in(self):
        farm = {"crop": None, "planted": None}
        result = farms.recommendation(farm, conditions={"forecast": None})
        self.assertEqual(result["missing"], ["crop", "weather"])
        self.assertNotIn("today", result)
        self.assertNotIn("plan", result)

    def test_harvest_and_fertilizer_refuse_without_real_inputs(self):
        ctx = ToolContext("farmer", {}, "daily", conditions={"field": {"forecast": None}})
        farm = {"id": "field", "crop": "Wheat", "planted": date(2025, 11, 10)}
        self.assertEqual(ctx.harvest(farm), {"missing": ["weather"]})
        self.assertEqual(ctx.fertilizer({**farm, "crop": None}), {"missing": ["crop"]})
        self.assertEqual(fertilizer_reminder("Maize", date(2025, 3, 1), date(2025, 3, 2), []),
                         {"available": False, "crop": "Maize"})

    def test_no_demo_data_or_fake_data_libraries_in_app_code(self):
        offenders = []
        for base in SCANNED:
            for path in base.rglob("*"):
                if path.suffix not in (".py", ".ts", ".tsx") or not path.is_file():
                    continue
                text = path.read_text(encoding="utf-8")
                if DEMO_DEFINITION.search(text) or DEMO_IMPORT.search(text):
                    offenders.append(str(path.relative_to(ROOT)))
        self.assertEqual(offenders, [], "Predictions must use real data only; remove demo/sample data")

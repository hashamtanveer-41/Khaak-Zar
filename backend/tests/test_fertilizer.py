"""Deterministic unit tests for the fertilizer-timing reminder (no database or network)."""

from datetime import date, timedelta
from unittest import TestCase

from app.science.fertilizer import fertilizer_reminder

PLANTED = date(2025, 11, 10)  # timely-sown wheat


def rain(day, mm):
    return [{"date": (day + timedelta(days=offset)).isoformat(), "rain_mm": mm if offset == 1 else 0.0}
            for offset in range(5)]


def on(das, forecast=None, planted=PLANTED, crop="Wheat"):
    day = planted + timedelta(days=das)
    return fertilizer_reminder(crop, planted, day, forecast or rain(day, 0.0))


class FertilizerReminderTest(TestCase):
    def test_uncovered_crop_is_not_guessed(self):
        self.assertEqual(on(10, crop="Maize"), {"available": False, "crop": "Maize"})

    def test_basal_dose_is_due_on_sowing_day_and_upcoming_before(self):
        self.assertEqual(on(-2)["status"], "upcoming")
        result = on(0)
        self.assertEqual((result["status"], result["application"]), ("due", "basal"))

    def test_first_topdress_runs_from_lead_days_through_window(self):
        self.assertEqual(on(10)["status"], "none")
        self.assertEqual((on(17)["status"], on(17)["application"]), ("upcoming", "first_topdress"))
        self.assertEqual(on(22)["status"], "due")
        self.assertEqual(on(26)["status"], "none")

    def test_late_sown_wheat_moves_the_second_topdress_earlier(self):
        late = date(2025, 12, 15)
        self.assertEqual(on(75, planted=late)["application"], "second_topdress")
        self.assertEqual(on(75)["status"], "none")
        self.assertEqual(on(85)["status"], "due")

    def test_heavy_rain_defers_a_topdress_but_light_rain_does_not(self):
        day = PLANTED + timedelta(days=22)
        self.assertEqual(on(22, rain(day, 25.0))["status"], "wait_for_rain")
        self.assertEqual(on(22, rain(day, 25.0))["heavy_rain_date"], (day + timedelta(days=1)).isoformat())
        self.assertEqual(on(22, rain(day, 5.0))["status"], "due")

    def test_rice_topdress_follows_transplanting(self):
        planted = date(2025, 7, 1)
        self.assertEqual(on(0, planted=planted, crop="Rice")["with"], "puddling before transplanting")
        self.assertEqual((on(27, planted=planted, crop="Rice")["status"], on(27, planted=planted, crop="Rice")["application"]),
                         ("upcoming", "first_topdress"))
        self.assertEqual(on(33, planted=planted, crop="Rice")["status"], "due")
        self.assertEqual(on(40, planted=planted, crop="Rice")["status"], "none")
        self.assertFalse(on(33, planted=planted, crop="Rice")["late_sown"])

    def test_cotton_reminds_at_first_irrigation_then_flowering(self):
        planted = date(2025, 4, 15)
        cotton = lambda das: on(das, planted=planted, crop="Cotton")
        self.assertEqual((cotton(32)["status"], cotton(32)["with"]), ("due", "first irrigation"))
        self.assertEqual(cotton(42)["status"], "none")
        self.assertEqual((cotton(55)["status"], cotton(55)["with"]), ("due", "flowering"))
        self.assertEqual(cotton(61)["status"], "none")

    def test_reminder_carries_timing_but_no_dose(self):
        self.assertNotRegex(str(on(22)), "bag|DAP|urea|kg")

    def test_season_end_has_nothing_due_and_is_deterministic(self):
        self.assertEqual(on(120)["status"], "none")
        self.assertEqual(on(22), on(22))

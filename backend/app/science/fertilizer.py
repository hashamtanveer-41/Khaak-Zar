"""Deterministic fertilizer-timing reminders for the daily farmer advisory.

Pure: takes the officer-entered crop and planting date, field area and the complete
local-day Open-Meteo forecast, and returns whether the field needs fertilizer now. No dose is given.
Only crops with a sourced provincial schedule are covered; any other crop reports
``available: False`` so the assistant never guesses a fertilizer date.
"""

from datetime import date, timedelta

# Days before a window opens that the daily advisory starts the reminder.
LEAD_DAYS = 3
# Rain that would wash a urea top-dress off or away. shortcut: generic screening threshold, calibrate with agronomists.
HEAVY_RAIN_MM = 20.0
RAIN_LOOKAHEAD_DAYS = 2

PUNJAB_FERTILIZER = "https://punjab.gov.pk/node/5127"
PUNJAB_IRRIGATION = "https://www.app.com.pk/?p=924470"
# Punjab Agriculture Department, Soil Fertility Research Institute, SFRI-Guide-V (13.06.2021).
SFRI_GUIDE = "https://sfri.punjab.gov.pk/system/files?file=SFRI+Guide+5_0.pdf"
PUNJAB_COTTON_FAQ = "https://ext.agripunjab.gov.pk/crops_related_faqs"

# Days are counted from the registry planting date (transplanting date for rice).
SCHEDULES = {
    # Irrigated Punjab wheat: full P and K plus 1/3 of N at sowing, the rest of N in equal parts with
    # the 1st (20-25 days after sowing) and 2nd (80-90, or 70-80 for late-sown) irrigation.
    "Wheat": {"source": [PUNJAB_FERTILIZER, PUNJAB_IRRIGATION], "steps": [
        {"key": "basal", "start_das": 0, "end_das": 0, "with": "sowing"},
        {"key": "first_topdress", "start_das": 20, "end_das": 25, "with": "first irrigation"},
        {"key": "second_topdress", "start_das": 80, "end_das": 90, "late_sown": (70, 80), "with": "second irrigation"},
    ]},
    # Coarse and basmati rice (SFRI): basal at puddling, urea 30-35 days after transplanting.
    "Rice": {"source": [SFRI_GUIDE], "steps": [
        {"key": "basal", "start_das": 0, "end_das": 0, "with": "puddling before transplanting"},
        {"key": "first_topdress", "start_das": 30, "end_das": 35, "with": "30-35 days after transplanting"},
    ]},
    # Bt cotton (SFRI): basal at sowing, urea at first irrigation and at flowering. First irrigation is
    # 30-35 days for flat sowing (Punjab FAQ; bed-sown fields are watered 2-3 days after sowing).
    # shortcut: flowering at 50-60 days is a generic estimate, replace with CCRI variety data.
    "Cotton": {"source": [SFRI_GUIDE, PUNJAB_COTTON_FAQ], "steps": [
        {"key": "basal", "start_das": 0, "end_das": 0, "with": "sowing"},
        {"key": "first_topdress", "start_das": 30, "end_das": 35, "with": "first irrigation"},
        {"key": "second_topdress", "start_das": 50, "end_das": 60, "with": "flowering"},
    ]},
}


def _late_sown(planted):
    # Punjab advises completing wheat sowing by 30 November.
    return planted.month in (12, 1, 2)


def _window(step, planted):
    start, end = step["start_das"], step["end_das"]
    if "late_sown" in step and _late_sown(planted):
        start, end = step["late_sown"]
    return planted + timedelta(days=start), planted + timedelta(days=end)


def _heavy_rain(today, forecast_daily):
    last = today + timedelta(days=RAIN_LOOKAHEAD_DAYS)
    for row in forecast_daily:
        try:
            day = date.fromisoformat(row["date"])
        except (KeyError, TypeError, ValueError):
            continue
        if today <= day <= last and (row.get("rain_mm") or 0) >= HEAVY_RAIN_MM:
            return row["date"]
    return None


def fertilizer_reminder(crop, planted, today, forecast_daily):
    """The application to remind the farmer about today, or ``status: none`` when nothing is near.

    Status: ``upcoming`` (window opens within LEAD_DAYS), ``due`` (inside the window) or
    ``wait_for_rain`` (due, but heavy rain is forecast within RAIN_LOOKAHEAD_DAYS).
    """
    schedule = SCHEDULES.get(crop)
    if not schedule:
        return {"available": False, "crop": crop}
    steps = schedule["steps"]
    result = {"available": True, "crop": crop, "status": "none",
              "late_sown": any("late_sown" in step for step in steps) and _late_sown(planted),
              "source": schedule["source"], "confidence": "generic"}
    for step in steps:
        opens, closes = _window(step, planted)
        if today > closes:
            continue
        if today < opens - timedelta(days=LEAD_DAYS):
            # Only remind about the nearest step; later steps are not yet relevant.
            break
        status = "upcoming" if today < opens else "due"
        rain = _heavy_rain(today, forecast_daily) if status == "due" and step["key"] != "basal" else None
        if rain:
            status = "wait_for_rain"
        result.update({
            "status": status, "application": step["key"], "with": step["with"],
            "window_opens": opens, "window_closes": closes, "heavy_rain_date": rain,
        })
        break
    return result

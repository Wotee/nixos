"""Run with: python3 -m unittest discover -s ha-configs/roborock-charging."""

import io
import json
import unittest
from contextlib import redirect_stderr, redirect_stdout
from datetime import date, datetime, time, timedelta, timezone
from unittest.mock import patch
from urllib.error import URLError

from charging_window import LOCAL_ZONE, SLOT, charging_window, main


def daily_prices(day, cheap_start=None):
    """Produce reverse-ordered API v2 rows, including inclusive end timestamps."""
    start = datetime.combine(day, time(), LOCAL_ZONE).astimezone(timezone.utc)
    end = datetime.combine(day + timedelta(days=1), time(), LOCAL_ZONE).astimezone(timezone.utc)
    rows = []
    while start < end:
        cheap = cheap_start is not None and cheap_start <= start < cheap_start + 12 * SLOT
        rows.append({
            "startDate": start.isoformat(),
            "endDate": (start + SLOT - timedelta(milliseconds=1)).isoformat(),
            "price": -2 if cheap else 10,
        })
        start += SLOT
    return {"prices": rows[::-1]}


class ChargingWindowTests(unittest.TestCase):
    day = date(2026, 12, 31)

    def test_selects_quarter_hour_window_with_negative_prices(self):
        cheap = datetime(2026, 12, 31, 4, 15, tzinfo=LOCAL_ZONE).astimezone(timezone.utc)
        result = charging_window(daily_prices(self.day, cheap), self.day)
        self.assertEqual(result["date"], "2026-12-31")
        self.assertEqual(result["start"], "04:15:00")
        self.assertEqual(result["end"], "07:15:00")
        self.assertEqual(result["average_price_ct_kwh"], -2)

    def test_earliest_window_wins_equal_prices(self):
        result = charging_window(daily_prices(self.day), self.day)
        self.assertEqual((result["start"], result["end"]), ("00:00:00", "03:00:00"))

    def test_uses_window_cost_not_cheapest_individual_intervals(self):
        payload = daily_prices(self.day)
        for i, row in enumerate(reversed(payload["prices"])):
            row["price"] = 1 if 20 <= i < 32 else (0 if i % 2 == 0 else 10)
        result = charging_window(payload, self.day)
        # Eleven cheap quarters plus the following zero-price quarter win.
        self.assertEqual((result["start"], result["end"]), ("05:15:00", "08:15:00"))
        self.assertAlmostEqual(result["average_price_ct_kwh"], 11 / 12)

    def test_window_can_end_at_midnight_on_new_year(self):
        cheap = datetime(2026, 12, 31, 21, tzinfo=LOCAL_ZONE).astimezone(timezone.utc)
        result = charging_window(daily_prices(self.day, cheap), self.day)
        self.assertEqual((result["start"], result["end"]), ("21:00:00", "00:00:00"))

    def test_ignores_neighbouring_day_prices(self):
        payload = daily_prices(self.day)
        payload["prices"] += daily_prices(self.day + timedelta(days=1))["prices"]
        self.assertEqual(charging_window(payload, self.day)["start"], "00:00:00")

    def test_rejects_missing_stale_and_duplicate_prices(self):
        for mutation in ("gap", "stale", "duplicate", "off_grid", "duration"):
            with self.subTest(mutation=mutation):
                payload = daily_prices(self.day)
                if mutation == "gap":
                    payload["prices"].pop(20)
                elif mutation == "stale":
                    payload = daily_prices(self.day - timedelta(days=1))
                elif mutation == "duplicate":
                    payload["prices"].append(payload["prices"][0])
                elif mutation == "off_grid":
                    for key in ("startDate", "endDate"):
                        payload["prices"][0][key] = (
                            datetime.fromisoformat(payload["prices"][0][key]) + timedelta(minutes=1)
                        ).isoformat()
                else:
                    payload["prices"][0]["endDate"] = payload["prices"][0]["startDate"]
                with self.assertRaises(ValueError):
                    charging_window(payload, self.day)

    def test_rejects_invalid_price_values(self):
        for price in (None, "cheap", True, float("nan"), float("inf")):
            with self.subTest(price=price):
                payload = daily_prices(self.day)
                payload["prices"][0]["price"] = price
                with self.assertRaises(ValueError):
                    charging_window(payload, self.day)

    def test_rejects_naive_timestamps(self):
        payload = daily_prices(self.day)
        payload["prices"][0]["startDate"] = "2026-12-31T12:00:00"
        with self.assertRaises(ValueError):
            charging_window(payload, self.day)

    def test_daylight_saving_days_have_complete_coverage(self):
        for day, expected_count in ((date(2026, 3, 29), 92), (date(2026, 10, 25), 100)):
            with self.subTest(day=day):
                cheap = datetime.combine(day, time(10, 15), LOCAL_ZONE).astimezone(timezone.utc)
                payload = daily_prices(day, cheap)
                self.assertEqual(len(payload["prices"]), expected_count)
                result = charging_window(payload, day)
                self.assertEqual((result["start"], result["end"]), ("10:15:00", "13:15:00"))

    def test_does_not_schedule_across_clock_changes_or_at_ambiguous_times(self):
        for day in (date(2026, 3, 29), date(2026, 10, 25)):
            with self.subTest(day=day):
                cheap = datetime.combine(day, time(2), LOCAL_ZONE).astimezone(timezone.utc)
                result = charging_window(daily_prices(day, cheap), day)
                start = datetime.combine(day, time.fromisoformat(result["start"]), LOCAL_ZONE)
                end = datetime.combine(day, time.fromisoformat(result["end"]), LOCAL_ZONE)
                self.assertEqual(start.utcoffset(), end.utcoffset())
                self.assertEqual(end - start, timedelta(hours=3))
                for boundary in (start, end):
                    self.assertEqual(boundary.replace(fold=0).utcoffset(), boundary.replace(fold=1).utcoffset())

    def test_network_failure_emits_unavailable_sensor_json(self):
        output = io.StringIO()
        with patch("charging_window.urlopen", side_effect=URLError("offline")):
            with redirect_stdout(output), redirect_stderr(io.StringIO()):
                main()
        result = json.loads(output.getvalue())
        self.assertIsNone(result["date"])
        self.assertIsNone(result["start"])
        self.assertTrue(result["error"])

    def test_malformed_payload_emits_unavailable_sensor_json(self):
        output = io.StringIO()
        with patch("charging_window.urlopen", return_value=io.BytesIO(b'{"prices": null}')):
            with redirect_stdout(output), redirect_stderr(io.StringIO()):
                main()
        self.assertIsNone(json.loads(output.getvalue())["date"])


if __name__ == "__main__":
    unittest.main()

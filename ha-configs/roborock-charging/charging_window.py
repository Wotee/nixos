"""Select a daily Roborock charging window from Finnish spot prices."""

import json
import math
import sys
from datetime import date, datetime, time, timedelta, timezone
from decimal import Decimal
from urllib.error import URLError
from urllib.request import Request, urlopen
from zoneinfo import ZoneInfo

FEED_URL = "https://api.porssisahko.net/v2/latest-prices.json"
LOCAL_ZONE = ZoneInfo("Europe/Helsinki")
SLOT = timedelta(minutes=15)
WINDOW_SLOTS = 12


def parse_timestamp(value):
    """Require an explicit timezone before converting a feed timestamp to UTC."""
    result = datetime.fromisoformat(value.replace("Z", "+00:00"))
    if result.tzinfo is None:
        raise ValueError("A price timestamp has no timezone.")
    return result.astimezone(timezone.utc)


def charging_window(payload, day: date):
    """Select the cheapest complete three-hour window within one Finnish day.

    Require all quarter-hour prices for the day. Do not select a window across
    a clock change, or use an ambiguous local time in the robot's daily timer.
    Include past windows so hourly polls do not move an applied daily schedule.
    """
    start = datetime.combine(day, time(), LOCAL_ZONE).astimezone(timezone.utc)
    end = datetime.combine(day + timedelta(days=1), time(), LOCAL_ZONE).astimezone(timezone.utc)
    prices = {}
    rows = payload["prices"]
    if not isinstance(rows, list):
        raise ValueError("The price feed does not contain a price list.")
    for row in rows:
        slot_start = parse_timestamp(row["startDate"])
        if not start <= slot_start < end:
            continue
        slot_end = parse_timestamp(row["endDate"])
        price = row["price"]
        if (
            isinstance(price, bool)
            or not isinstance(price, (int, float))
            or not math.isfinite(price)
            or slot_end + timedelta(milliseconds=1) != slot_start + SLOT
            or slot_start in prices
        ):
            raise ValueError("The price feed contains an invalid or duplicate interval.")
        prices[slot_start] = Decimal(str(price))

    starts = [start + i * SLOT for i in range((end - start) // SLOT)]
    if set(prices) != set(starts):
        raise ValueError("Complete prices for today are unavailable.")

    candidates = []
    for i in range(len(starts) - WINDOW_SLOTS + 1):
        window_start = starts[i].astimezone(LOCAL_ZONE)
        window_end = (starts[i] + WINDOW_SLOTS * SLOT).astimezone(LOCAL_ZONE)
        if window_start.utcoffset() != window_end.utcoffset():
            continue
        if any(
            value.replace(fold=0).utcoffset() != value.replace(fold=1).utcoffset()
            for value in (window_start, window_end)
        ):
            continue
        cost = sum(prices[slot] for slot in starts[i : i + WINDOW_SLOTS])
        candidates.append((cost, i, window_start, window_end))

    if not candidates:
        raise ValueError("No unambiguous three-hour charging window is available.")
    cost, _, window_start, window_end = min(candidates)
    return {
        "date": day.isoformat(),
        "start": window_start.strftime("%H:%M:%S"),
        "end": window_end.strftime("%H:%M:%S"),
        "average_price_ct_kwh": float(cost / WINDOW_SLOTS),
        "error": None,
    }


def main():
    """Emit sensor JSON without replacing the robot's schedule on failure."""
    try:
        request = Request(FEED_URL, headers={"User-Agent": "HomeAssistant-Roborock-Charging"})
        with urlopen(request, timeout=20) as response:
            payload = json.load(response)
        result = charging_window(payload, datetime.now(LOCAL_ZONE).date())
    except (URLError, OSError, ValueError, KeyError, TypeError, AttributeError) as err:
        print(f"Roborock charging prices: {err}", file=sys.stderr)
        result = {"date": None, "start": None, "end": None,
                  "average_price_ct_kwh": None, "error": "Spot prices are unavailable or invalid."}
    print(json.dumps(result, allow_nan=False))


if __name__ == "__main__":
    main()

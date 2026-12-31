# Roborock spot-price charging

`../roborock-charging.nix` configures the living-room Saros 10R through its existing Roborock integration.
Enable these entities in Home Assistant before use:

- `time.olohuone_saros_10r_huippujen_ulkopuolella_alku`
- `time.olohuone_saros_10r_huippujen_ulkopuolella_loppu`
- `switch.olohuone_saros_10r_lataus_huippujen_ulkopuolella`

## Schedule

The sensor reads the public [pörssisähkö.net API v2](https://porssisahko.net/api) once per hour.
The automation also requests prices at startup and local midnight.
No account or API key is required.

The planner selects the cheapest continuous three-hour window within the current Finnish calendar day.
It uses twelve consecutive 15-minute prices, including negative prices.
Equal-price windows use the earliest start time.
The price comparison assumes a constant charging rate. It does not model the battery's charging curve.
The feed includes VAT. The comparison excludes your contract margin and network tariffs.

The planner requires complete prices for the day. It handles 23-hour and 25-hour days.
It excludes windows across a clock change and ambiguous local timer boundaries.
It does not select windows across midnight, but a window can end at midnight.
The robot and Home Assistant must both use Finnish local time.

The selected window does not move as the day passes.
If you first activate this configuration after that window, it does not select a second window for the day.
At midnight, the automation replaces the robot's recurring timer with the new day's window.
This automation manages all three off-peak settings. It overwrites manual changes when an entity changes state or within 15 minutes.
It does not change cleaning schedules, drying settings, or power to the dock.
The robot may apply its own charging exceptions.

## Failures and inspection

`sensor.roborock_charging_window` shows the planned date.
Its attributes contain `start`, `end`, `average_price_ct_kwh`, and `error`.

If prices are missing or invalid, the sensor becomes unavailable. The automation retains the robot's existing timer and creates a persistent notification.
The notification distinguishes a missing price plan from unavailable Roborock entities. It includes the relevant entity states.
Prices are requested again on the next hourly poll.
If robot entities are unavailable, the automation retains their settings and retries within 15 minutes.
It also retries when a Roborock entity changes state, including when you enable an entity or the robot reconnects.
If a setting fails during an update, the timer may be partially updated. The automation reports a failure and retries.
It enables off-peak charging only after it confirms both time settings.
It dismisses the notification after it confirms both times and the enabled switch.

## Tests

From the repository root:

```sh
python3 -m unittest discover -s ha-configs/roborock-charging -v
```

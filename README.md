# GoWild Deals iOS Widget

Personal iOS app + WidgetKit widget showing the best Frontier GoWild fares from DFW and AUS: domestic departing tomorrow, international in the next 10 days.

## Start here

Give Claude the prompt in [`CLAUDE_PROMPT.md`](CLAUDE_PROMPT.md). It contains the full spec. The data source is documented in [`docs/API.md`](docs/API.md), with a working Python reference implementation in [`reference/gowild_fetch.py`](reference/gowild_fetch.py) and sample output in [`reference/sample_latest_gowild.json`](reference/sample_latest_gowild.json).

## How the data works

Frontier publishes GoWild fares publicly (no sign-in) on its InternalSelect booking pages, with the flight JSON embedded in the HTML. The reference script scans 47 route/dates (domestic next-day from DFW/AUS + international CUN/PUJ/MBJ/SJU sampled at +3/+6/+10 days), pacing requests 3s apart to avoid throttling, and ranks by total price.

Key design constraint for iOS: a widget cannot run a 47-request scan. The app scans and caches `deals.json` in an App Group container; the widget reads the cache. An optional GitHub Actions job can run the Python scanner on a schedule and publish `deals.json` for the widget to fetch in one request.

## Rules

Personal use, own pass. No sign-in, no booking, no payment, no CAPTCHA solving. Blocked routes are reported as unknown, never sold out.

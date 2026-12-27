# Frontier GoWild fare source

Verified working Dec 24-27, 2026 by `reference/gowild_fetch.py` (daily 12:01am America/Chicago runs, 47 routes, 75-144 GoWild fares per run). No sign-in. Personal use only.

## Endpoint

```
GET https://booking.flyfrontier.com/Flight/InternalSelect?o1=DFW&d1=BNA&dd1=2026-12-25&ADT=1&mon=true&promo=
```

- `o1` origin, `d1` destination, `dd1` date `YYYY-MM-DD`, `ADT=1` one adult, `mon=true`, `promo=` empty.
- Responds with a redirect to the Flight Select page. Follow redirects.
- Send a normal browser User-Agent and `Accept-Language: en-US`. The reference script uses a desktop Chrome UA.
- The same URL is the booking deep link. Opening it lands on the bookable results for that route/date.

## Embedded data

The Select page HTML contains:

```
FlightData = '{&quot;journeys&quot;:[{&quot;flights&quot;:[ ... ]}]}';
```

Parsing: regex `FlightData\s*=\s*'(.*?)';` (dotall), HTML-unescape, JSON-parse, then `journeys[].flights[]`.

Flight fields used:
- `isGoWildFareEnabled` (bool) — GoWild fare exists only if true
- `goWildFare` — total to pay (number, or object with total/amount/price; handle both). Ignore <= 0.
- `goWildFareSeatsRemaining` — string like "3 Seats Left!" / "1 Seat Left!" or null
- `discountDenFare` — cash-ish comparison fare, same shape handling
- `stopsText` — "Nonstop", "1 Stop ATL", ... (fallback: `stopCount`)
- `duration` — "2 hrs 22 min"
- `legs[0].departureDateFormatted`, `legs[-1].arrivalDateFormatted` — "3:33 PM" style local times
- `legs[0].flightNumber`

Normalized output shape: see `reference/sample_latest_gowild.json`
(`origin, dest, date, gowild_fare, gowild_seats_remaining, discount_den_fare, stops, duration, depart, arrive, flight`).

## Throttling and blocks

- Sequential requests, 3s delay. Bursts get soft-throttled: routes return no flights.
- On `no_flights` or `blocked`, pause ~20s and retry that route once.
- Block markers in HTML: captcha, perimeterx, px-captcha, "are you a human", "verify you are human", "access denied", "blocked"; or HTTP 403/429 with no flights parsed.
- Blocked = unknown, never sold out. Never solve a CAPTCHA. In Dec 2026 runs, ~12 international route/dates per run came back blocked (mostly AUS international and Montego Bay); domestic was reliable.
- Plain HTTPS worked Dec 24-27, 2026. The reference script also has a Playwright headless-Chromium mode (`--browser`) as fallback. iOS cannot do that; if plain requests start getting blocked from the phone, switch to the RemoteJSONSource / GitHub Actions design in CLAUDE_PROMPT.md.

## Booking windows and pricing

- Domestic GoWild: bookable day before departure (window opens midnight local). Fares shown earlier are early-booking prices, not pass fares.
- International GoWild: bookable 10 days before departure.
- Fare = $0.01 airfare + taxes/fees + peak-day charges. Floors seen: domestic nonstop ~$15.41, AUS-MCO $15, DFW-SJU $98.99 on a good day, DFW-CUN $95 (Mexico taxes ~$85-95 floor), PUJ $380-390 holiday. Peak/holiday domestic $138.99-$218.99 (Dec 26-28, 2026 runs).
- GoWild can exceed the cash fare on peak days (e.g. DFW-MIA GoWild $158.99 vs Discount Den $137.98, Dec 27 run). Flag those as skips.
- Bags/seats cost extra, pass is non-transferable, fares limited and not guaranteed. The app never books.

## Routes scanned

Domestic tomorrow: DFW->DEN LAS MCO LGA ATL PHX SAN MIA ORD SLC LAX BNA MSY TPA RSW FLL SEA; AUS->DEN LAS MCO ATL PHX ORD.
International at +3/+6/+10 days: DFW/AUS -> CUN PUJ MBJ SJU.
Total 47 jobs per scan.

## Reference implementation

`reference/gowild_fetch.py` (Python 3, `requests`; Playwright optional):
- Daily: `python3 gowild_fetch.py --daily --out latest_gowild.json --summary-only`
- Targeted: `python3 gowild_fetch.py --origins DFW --dests BNA,DEN --dates 2026-12-28`
- Output JSON: `{fetched_at, routes_checked, deals[] ranked, results[] per route with status ok|no_flights|blocked|error}`.

Prior art: github.com/moe-a11y/Frontier-GoWild-Search documents the same InternalSelect endpoint.

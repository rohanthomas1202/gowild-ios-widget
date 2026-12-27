# Prompt to give Claude

Copy everything below the line into Claude (Claude Code preferred, in this repo).

---

You are building me a personal iOS app + WidgetKit widget called **GoWild Deals**.
Read every file in this repo first, especially `docs/API.md`, `reference/gowild_fetch.py`, and `reference/sample_latest_gowild.json`. That Python script is my working reference implementation. Port its behavior faithfully to Swift; do not invent a different data source.

## What it does

I have a Frontier Airlines GoWild Annual Pass for 2027. GoWild fares are $0.01 airfare + taxes/fees, seats are limited, domestic booking generally opens the day before departure, and international booking opens 10 days before departure. Peak days add charges, so a GoWild fare can be $16 or $200+.

Every day I want to see, at a glance on my home screen:
1. The best domestic GoWild deals departing **tomorrow** from **DFW** and **AUS**.
2. The best international GoWild deals in the **next 10 days** from DFW/AUS (CUN, PUJ, MBJ, SJU).
3. Price, route, date, departure/arrival time, stops, and seats remaining when Frontier publishes it.
4. A tap opens the Frontier booking page for that exact route/date.

## Data source (already reverse-engineered, verified Dec 24-27, 2026)

Frontier has no public API. GoWild prices display publicly, no sign-in, on:

```
GET https://booking.flyfrontier.com/Flight/InternalSelect?o1={ORIGIN}&d1={DEST}&dd1={YYYY-MM-DD}&ADT=1&mon=true&promo=
```

It redirects to the Select page, whose HTML embeds:
`FlightData = '{...HTML-escaped JSON...}';`
with `journeys[].flights[]`. Each flight has `isGoWildFareEnabled`, `goWildFare`, `goWildFareSeatsRemaining` (e.g. "3 Seats Left!" or null), `discountDenFare`, `stopsText` (e.g. "Nonstop", "1 Stop ATL"), `duration`, `legs[]` with `departureDateFormatted`/`arrivalDateFormatted` and `flightNumber`. Full details, parsing rules, and gotchas are in `docs/API.md`. The booking deep link is that same InternalSelect URL.

Hard rules:
- Never sign in, never book, never enter payment details.
- Never solve or bypass a CAPTCHA / PerimeterX bot check. If a route returns 403/429 or a challenge page, mark it `blocked` / unknown, never "sold out", and back off.
- Pace requests: sequential, ~3 seconds apart. Frontier soft-throttles bursts (routes start returning no flights). One retry after a ~20s pause, max.
- A missing fare is unknown, never fill in a "typical" $16 price.
- Compare GoWild vs the Discount Den / cash fare on the same flight when available. If GoWild costs more than cash, flag it as a skip, not a deal.

## Architecture I want

SwiftUI, iOS 17+, WidgetKit. Two targets: the app and a widget extension, sharing data through an App Group container.

Critical constraint you must design around: **a widget cannot make ~47 sequential requests.** So:
- The **app** does the full scan (47 routes, ~3s apart, a few minutes) when opened or on pull-to-refresh, ranks the deals, and writes a compact `deals.json` cache into the App Group container, then calls `WidgetCenter.shared.reloadAllTimelines()`.
- The **widget** only reads the cached `deals.json`. Its timeline provider schedules the next refresh for just after midnight America/Chicago (when the next-day domestic window opens) and shows "updated HH:MM" plus a stale state if the cache is older than ~26 hours.
- Use `BGAppRefreshTask` as a best-effort background scan, but design honestly around iOS limits: if the background scan is throttled or killed mid-scan, keep the last good cache and mark it stale. Never blank the widget.
- Structure the networking behind a `DealSource` protocol with two implementations:
  1. `FrontierDirectSource` — the InternalSelect scraping above, used by the app.
  2. `RemoteJSONSource` — fetches one pre-built `deals.json` from a URL I can configure in Settings. This lets me later move the scan to a scheduled GitHub Actions job (running `reference/gowild_fetch.py`) that publishes `deals.json`, so the widget gets fresh data with one request. Include that GitHub Actions workflow file in the repo (`.github/workflows/scan.yml`, cron `1 6 * * *` UTC = 12:01am CST, commits `deals.json`), but keep it disabled/manual-trigger until I enable it.

## Scan definition (exact)

Domestic, departing tomorrow (America/Chicago):
- DFW -> DEN LAS MCO LGA ATL PHX SAN MIA ORD SLC LAX BNA MSY TPA RSW FLL SEA
- AUS -> DEN LAS MCO ATL PHX ORD

International, sampled at +3, +6, and +10 days:
- DFW and AUS -> CUN PUJ MBJ SJU

That is 23 domestic + 24 international = 47 route/date jobs. Name the sampled dates in the UI; do not imply every international date was checked.

Ranking: by GoWild total ascending, nonstop before connections at similar price, then departure time. Show seats remaining when present. Domestic and international are separate sections. Also surface: routes with no GoWild fare, and routes that were blocked/unknown, as separate groups in the app (not the widget).

Reference price floors so you can sanity-check parsing (Dec 2026): domestic nonstop ~$15-16, San Juan ~$15-99, Cancun ~$95 outbound (Mexico taxes), Punta Cana much higher. Holiday/peak pricing legitimately shows $139-$399. If your parser returns $0.01, you grabbed the airfare component instead of the total; `goWildFare` total is the number I pay.

## App UI

- Home: "Tomorrow from DFW/AUS" list, then "International next 10 days" list. Each row: dest city + code, price big, date, times, stops, seats-left badge, cash comparison when GoWild is worse.
- Pull to refresh runs the scan with a progress indicator (route x/47) and a cancel button. Partial results are shown as they arrive.
- Filters: origin (DFW/AUS/both), nonstop only, max price slider. Persist in App Group UserDefaults so the widget respects them.
- Settings: remote JSON URL, scan on launch on/off, notification if a domestic nonstop under $30 or international under $100 appears after a scan (local notification, off by default).
- Empty/blocked states in plain language: "Frontier blocked the scan, showing yesterday's deals" etc.

## Widget UI

- Small: single best deal overall (route, price, date).
- Medium: top 3 domestic tomorrow.
- Large: top 4 domestic + top 2 international.
- Lock screen (accessoryRectangular + accessoryInline): best deal one-liner.
- Every deal row deep-links (`widgetURL` / `Link`) to its InternalSelect booking URL. Tapping elsewhere opens the app.
- Show fetch time. If stale, show it visibly instead of pretending it is live.
- Dark mode + light mode, Dynamic Type, no hardcoded white backgrounds.

## Deliverables

1. Complete Xcode project in this repo that builds with no third-party dependencies (Foundation, SwiftUI, WidgetKit, BackgroundTasks only).
2. Unit tests for the FlightData parser using a saved HTML fixture (create one from the structure in `docs/API.md`; do not commit a live-scraped page with session data) and for ranking/filtering using `reference/sample_latest_gowild.json`.
3. README with: how to set my Team ID and App Group ID, how to run on my iPhone, how the scan/cache/widget flow works, and the known limits (background refresh, throttling, peak pricing).
4. The disabled GitHub Actions workflow described above.

Work in small, verifiable steps. After each step, tell me what you built and how you verified it. If Frontier's page structure differs from `docs/API.md`, show me the evidence before changing the parser. Do not add analytics, accounts, ads, or any booking/payment flow. This is a personal-use tool for my own pass.

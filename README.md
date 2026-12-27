# GoWild Deals

A personal iPhone app and widget that show the best Frontier GoWild fares from DFW and AUS: domestic flights leaving tomorrow, and Cancún, Punta Cana, Montego Bay and San Juan on three sampled dates in the next 10 days. A tap on a deal opens Frontier's booking page for that route and date.

It never signs in, books, pays or solves a CAPTCHA.

## Before you use it

**Frontier's [Terms of Use](https://www.flyfrontier.com/legal/terms-of-use) prohibit scraping its website by any automated means.** This app, `reference/gowild_fetch.py` and the scan workflow all do that. Slow pacing and personal use don't make it allowed. You are running it as the holder of an annual pass, so read the terms and decide for yourself. The workflow also publishes the fares it finds, because this repository is public.

## Run it on your iPhone

You need a Mac with Xcode 16 or later, and an iPhone on iOS 17 or later.

1. In Xcode, open **Settings > Accounts** and add your Apple Account. A free account works, but the app stops opening after 7 days and has to be installed again.
2. Edit `Config/Signing.xcconfig`, the only file with personal settings:
   - `DEVELOPMENT_TEAM`: your 10-character Team ID. With a paid account it is at [developer.apple.com/account](https://developer.apple.com/account) under Membership details. With a free account, pick your team once under **Signing & Capabilities** for both the `GoWildDeals` and `GoWildWidget` targets instead, and leave this empty.
   - `BUNDLE_ID_PREFIX`: a reverse-DNS name of your own. The default is `com.rohanthomas1202`.
   - `APP_GROUP_ID`: follows from the prefix, so it normally stays as it is. The app and the widget both read it from here.
3. Open `GoWildDeals.xcodeproj`, choose the `GoWildDeals` scheme and your iPhone, and press Run. Xcode registers the app IDs and the App Group by itself.
4. The first time, allow Developer Mode on the iPhone (**Settings > Privacy & Security**). With a free account, also trust your certificate (**Settings > General > VPN & Device Management**).
5. Let the first scan finish, then add the **GoWild Deals** widget to the Home Screen or Lock Screen.

If Settings in the app says that the App Group isn't set up, the app and the widget can't share files. Check that **Signing & Capabilities** shows the same group, ticked, for both targets.

## How it works

```
Frontier ──47 paced requests──> app ──> deals.json in the App Group ──> widget
                                         ▲
GitHub Actions (optional) ──one file─────┘
```

**Scan.** The app requests 47 route and date pages one at a time: 23 domestic for tomorrow, and 24 international at +3, +6 and +10 days. "Tomorrow" is Chicago's. Requests are 3 seconds apart, and a route without an answer gets one retry after 20 seconds. Expect 4 to 8 minutes with the app open; the screen stays on meanwhile.

- A 403, a 429 or a bot-check page makes a route *blocked*. Blocked, empty and failed routes are listed as unknown, never as sold out.
- If none of the first 5 routes gets an answer, the scan stops instead of continuing to knock.
- An interrupted scan continues where it stopped, for up to 2 hours. A scan's age is that of its oldest price.

**Ranking.** Cheapest total first. Within $5 of each other, nonstops come first, then price, then departure time. A GoWild fare above the Discount Den fare for the same flight is a *skip*: the app lists skips separately, and the widget and notifications leave them out.

**Cache.** Only a finished scan replaces `deals.json`. A scan without any answers never does. Neither does one that got less than half the answers of an existing scan for the same day.

**Widget.** It reads `deals.json` and never scans.

- It reloads just after midnight in Chicago, when the next day's domestic window opens. It always shows when the deals were fetched.
- After 26 hours it says *Stale*. That switch is scheduled in advance, so it happens even if iOS skips a reload.
- Flights that have left drop out.
- It shows one row per route and date, because the booking link opens a route and date rather than a flight.

**Opening the app** starts a scan unless the last one is less than an hour old. You can turn that off in Settings.

## Nightly scans with GitHub Actions

`.github/workflows/scan.yml` runs `reference/gowild_fetch.py` and commits `deals.json`. It only runs when you start it.

1. Once the workflow is on `main`, open **Actions > Scan GoWild fares > Run workflow** and check that routes get answers. GitHub's servers are more likely to be blocked than your phone. A fully blocked run fails and leaves the previous file alone.
2. In the app, open Settings and enter `https://raw.githubusercontent.com/rohanthomas1202/gowild-ios-widget/main/deals.json`. The app, its background refresh and the widget now download that file instead of scanning.
3. To run it every night, remove the `# ` in front of the two `schedule` lines in the workflow.

GitHub often starts scheduled jobs late, and the scan itself takes minutes. After midnight the widget checks for the new file about every 45 minutes.

## Known limits

- **Background refresh.** iOS gives a background task about 30 seconds, when it chooses to. That is enough to download a remote file but covers only about 6 of the 47 routes. Without the remote file, count on opening the app for fresh deals.
- **Throttling.** Frontier answers bursts with empty pages. If the phone is blocked regularly, use the remote file.
- **"Blocked" may mean "no flights".** The scan marks a page without flights as blocked if it contains a word such as "captcha". In the run of December 27, 2026 that was always the same 12 route and date pairs (Montego Bay from DFW; Cancún, Punta Cana and Montego Bay from AUS), all with a normal HTTP 200. Frontier may simply not sell them. Until a saved page settles it, they stay in the unknown group.
- **Sampled dates.** International fares are checked on three dates only. The app and the large widget name them.
- **San Juan.** Frontier [counts Puerto Rico among its U.S. destinations](https://news.flyfrontier.com/summer-travel-boom-begins-frontier-airlines-offers-499-all-you-can-fly-pass/), and domestic GoWild booking opens the day before departure. San Juan fares found days ahead may therefore include an early-booking charge, and could be lower the day before.
- **Peak pricing.** $139 to $399 is real on holidays. Many of those fares cost more than cash and appear as skips.
- **Seats** are shown only when Frontier publishes a number.
- **Page changes.** If Frontier changes its page, routes turn up as unknown. `docs/API.md` describes what the parser expects.

## Tests

Run them in Xcode with ⌘U on a simulator. They use `reference/sample_latest_gowild.json` and hand-made pages in `Tests/Fixtures`, and never contact Frontier.

## Layout

| Folder | Contents |
| --- | --- |
| `App` | Screens, scan controller, background refresh, notifications |
| `Widget` | Timeline provider and widget views |
| `Shared` | Parser, ranking, sources and cache; compiled into the app, the widget and the tests |
| `Tests` | Unit tests and fixtures |
| `Config` | Signing settings, Info.plist files, entitlements |
| `reference`, `docs` | The Python scanner, its sample output, and notes on Frontier's page |

#!/usr/bin/env python3
"""Frontier GoWild fare fetcher (personal use).

Loads Frontier's public InternalSelect booking pages in a headless
Chromium (Playwright) and extracts the flight JSON embedded in the page.
GoWild prices display publicly; no sign-in, no booking, no payment.

Endpoint (documented by github.com/moe-a11y/frontier-gowild-search):
  https://booking.flyfrontier.com/Flight/InternalSelect?o1=DFW&d1=BNA&dd1=2026-12-25&ADT=1&mon=true&promo=

Plain HTTP requests get 403/CAPTCHA from PerimeterX; a real browser
executing JS is the supported path. This script never solves CAPTCHAs:
if a bot challenge appears it reports the route as blocked and moves on.

Usage:
  gowild_fetch.py --origins DFW,AUS --dests BNA,DEN,MCO --dates 2026-12-25
  gowild_fetch.py --origins DFW --dests CUN,PUJ,MBJ,SJU --dates 2026-12-28,2027-01-02
  gowild_fetch.py --daily   # domestic next-day DFW/AUS + intl next 10 days

Output: ranked JSON to stdout (or --out FILE) and a human summary to stderr,
or with --summary-only just the summary. Respectful rate: sequential with
delays by default (--parallel 2 max recommended).
"""
import argparse
import json
import re
import sys
import time
from datetime import date, timedelta
from pathlib import Path

BASE = "https://booking.flyfrontier.com/Flight/InternalSelect"

DOMESTIC = {
    "DFW": "DEN LAS MCO LGA ATL PHX SAN MIA ORD SLC LAX BNA MSY TPA RSW FLL SEA".split(),
    "AUS": "DEN LAS MCO ATL PHX ORD".split(),
}
INTL = "CUN PUJ MBJ SJU".split()  # main intl from DFW/AUS; add more via --dests

BLOCK_MARKERS = ("captcha", "perimeterx", "px-captcha", "are you a human",
                 "verify you are human", "access denied", "blocked")


def extract_flights(html):
    """Extract flights from Frontier's embedded FlightData JSON.

    The Select page contains: FlightData = '{&quot;journeys&quot;:[...]}'
    (HTML-escaped JSON in a single-quoted JS string).
    """
    import html as html_mod
    m = re.search(r"FlightData\s*=\s*'(.*?)';", html, re.S)
    if m:
        try:
            data = json.loads(html_mod.unescape(m.group(1)))
            flights = []
            for journey in data.get("journeys", []):
                flights.extend(journey.get("flights", []))
            if flights:
                return flights
        except Exception:
            pass
    # Fallback: generic script-blob scan.
    flights = []
    for m in re.finditer(r"<script[^>]*>(.*?)</script>", html, re.S | re.I):
        blob = m.group(1)
        if "goWildFare" not in blob:
            continue
        for cand in _json_candidates(html_mod.unescape(blob)):
            flights.extend(_collect_flights(cand))
        if flights:
            break
    return flights


def _json_candidates(blob):
    """Yield parsed JSON values from a JS blob (best effort)."""
    # Strip common assignments: var x = {...}; window.x = [...];
    starts = [i for i, c in enumerate(blob) if c in "[{"]
    seen = set()
    for s in starts[:400]:
        if s in seen:
            continue
        for end_char in ("]", "}"):
            e = blob.rfind(end_char)
            while e > s:
                chunk = blob[s:e + 1]
                try:
                    val = json.loads(chunk)
                except Exception:
                    e = blob.rfind(end_char, s, e)
                    continue
                seen.add(s)
                yield val
                break
            else:
                continue
            break


def _collect_flights(node):
    out = []
    if isinstance(node, dict):
        if "goWildFare" in node or "isGoWildFareEnabled" in node:
            out.append(node)
        for v in node.values():
            out.extend(_collect_flights(v))
    elif isinstance(node, list):
        for v in node:
            out.extend(_collect_flights(v))
    return out


def _fare(v):
    if isinstance(v, dict):
        for k in ("total", "amount", "price", "fare", "value"):
            if k in v:
                return _fare(v[k])
        return None
    if isinstance(v, (int, float)):
        return float(v)
    if isinstance(v, str):
        m = re.search(r"[\d,]+\.?\d*", v.replace("$", ""))
        return float(m.group(0).replace(",", "")) if m else None
    return None


def normalize(raw, origin, dest, day):
    legs = raw.get("legs") or []
    first = legs[0] if legs else {}
    last = legs[-1] if legs else {}
    gw = _fare(raw.get("goWildFare")) if raw.get("isGoWildFareEnabled") else None
    if gw is not None and gw <= 0:
        gw = None
    return {
        "origin": origin,
        "dest": dest,
        "date": day,
        "gowild_fare": gw,
        "gowild_seats_remaining": raw.get("goWildFareSeatsRemaining"),
        "discount_den_fare": _fare(raw.get("discountDenFare")),
        "stops": raw.get("stopsText") or (
            "Nonstop" if raw.get("stopCount") == 0
            else f"{raw.get('stopCount')} stop" if raw.get("stopCount")
            else None),
        "duration": raw.get("duration"),
        "depart": first.get("departureDateFormatted") or first.get("departureTime"),
        "arrive": last.get("arrivalDateFormatted") or last.get("arrivalTime"),
        "flight": first.get("flightNumber") or raw.get("flightNumber"),
    }


def fetch_route(page, origin, dest, day):
    url = f"{BASE}?o1={origin}&d1={dest}&dd1={day}&ADT=1&mon=true&promo="
    try:
        resp = page.goto(url, wait_until="domcontentloaded", timeout=45000)
        page.wait_for_timeout(3500)
        html = page.content()
    except Exception as e:
        return {"origin": origin, "dest": dest, "date": day,
                "status": "error", "error": str(e)[:200], "flights": []}
    status = resp.status if resp else None
    low = html.lower()
    flights = [normalize(f, origin, dest, day) for f in extract_flights(html)]
    if not flights and (status in (403, 429) or any(m in low for m in BLOCK_MARKERS)):
        return {"origin": origin, "dest": dest, "date": day,
                "status": "blocked", "http_status": status, "flights": []}
    return {"origin": origin, "dest": dest, "date": day,
            "status": "ok" if flights else "no_flights",
            "http_status": status, "flights": flights}


def _proxy_from_env():
    import os
    from urllib.parse import urlparse, unquote
    raw = os.environ.get("https_proxy") or os.environ.get("HTTPS_PROXY")
    if not raw:
        return None
    u = urlparse(raw)
    proxy = {"server": f"{u.scheme}://{u.hostname}:{u.port}"}
    if u.username:
        proxy["username"] = unquote(u.username)
    if u.password:
        proxy["password"] = unquote(u.password)
    return proxy


UA = ("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
      "AppleWebKit/537.36 (KHTML, like Gecko) "
      "Chrome/131.0.0.0 Safari/537.36")


def fetch_route_http(session, origin, dest, day):
    """Plain HTTPS fetch (uses env proxy if set). Verified working
    Dec 24, 2026: InternalSelect redirects to Flight/Select with the
    FlightData JSON embedded, no CAPTCHA. If Frontier starts blocking,
    status comes back 'blocked' and caller can fall back to browser."""
    url = f"{BASE}?o1={origin}&d1={dest}&dd1={day}&ADT=1&mon=true&promo="
    try:
        resp = session.get(url, timeout=45)
        html = resp.text
        status = resp.status_code
    except Exception as e:
        return {"origin": origin, "dest": dest, "date": day,
                "status": "error", "error": str(e)[:200], "flights": []}
    flights = [normalize(f, origin, dest, day) for f in extract_flights(html)]
    if not flights and (status in (403, 429)
                        or any(m in html.lower() for m in BLOCK_MARKERS)):
        return {"origin": origin, "dest": dest, "date": day,
                "status": "blocked", "http_status": status, "flights": []}
    return {"origin": origin, "dest": dest, "date": day,
            "status": "ok" if flights else "no_flights",
            "http_status": status, "flights": flights}


def run(jobs, parallel=1, delay=1.5, headless=True, use_browser=False):
    results = []
    if not use_browser:
        import requests
        session = requests.Session()
        session.headers.update({"User-Agent": UA, "Accept-Language": "en-US"})
        for i, (o, d, day) in enumerate(jobs):
            r = fetch_route_http(session, o, d, day)
            if r["status"] in ("no_flights", "blocked"):
                # Frontier soft-throttles bursts; pause and retry once.
                time.sleep(20)
                r2 = fetch_route_http(session, o, d, day)
                if r2["status"] == "ok":
                    r = r2
            results.append(r)
            print(f"[{i+1}/{len(jobs)}] {o}->{d} {day}: {r['status']} "
                  f"({len(r['flights'])} flights)", file=sys.stderr)
            if delay and i < len(jobs) - 1:
                time.sleep(delay)
        return results
    from playwright.sync_api import sync_playwright
    with sync_playwright() as p:
        browser = p.chromium.launch(headless=headless, proxy=_proxy_from_env())
        ctx = browser.new_context(
            user_agent=UA,
            viewport={"width": 1366, "height": 900},
            locale="en-US",
        )
        pages = [ctx.new_page() for _ in range(max(1, parallel))]
        for i, (o, d, day) in enumerate(jobs):
            page = pages[i % len(pages)]
            r = fetch_route(page, o, d, day)
            results.append(r)
            print(f"[{i+1}/{len(jobs)}] {o}->{d} {day}: {r['status']} "
                  f"({len(r['flights'])} flights)", file=sys.stderr)
            if delay:
                time.sleep(delay)
        browser.close()
    return results


def rank(results):
    deals = []
    for r in results:
        for f in r["flights"]:
            if f["gowild_fare"] is not None:
                deals.append(f)
    deals.sort(key=lambda f: (f["gowild_fare"], f["date"]))
    return deals


def summary(results, deals):
    lines = []
    blocked = [r for r in results if r["status"] == "blocked"]
    lines.append(f"Checked {len(results)} routes; "
                 f"{len(deals)} GoWild fares found; {len(blocked)} blocked.")
    for f in deals[:25]:
        seats = (f", {f['gowild_seats_remaining']}"
                 if f["gowild_seats_remaining"] else "")
        lines.append(
            f"{f['date']} {f['origin']}->{f['dest']} ${f['gowild_fare']:.0f} "
            f"{f['stops'] or ''} dep {f['depart']} arr {f['arrive']}{seats}")
    if blocked:
        lines.append("Blocked (PerimeterX/bot check): " +
                     ", ".join(f"{r['origin']}->{r['dest']} {r['date']}"
                               for r in blocked))
    return "\n".join(lines)


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--origins", default="DFW,AUS")
    ap.add_argument("--dests", default="")
    ap.add_argument("--dates", default="")
    ap.add_argument("--daily", action="store_true",
                    help="domestic next-day + international next 10 days")
    ap.add_argument("--parallel", type=int, default=1)
    ap.add_argument("--delay", type=float, default=3.0)
    ap.add_argument("--headful", action="store_true")
    ap.add_argument("--browser", action="store_true",
                    help="use headless Chromium instead of plain HTTPS")
    ap.add_argument("--out", default="")
    ap.add_argument("--summary-only", action="store_true")
    args = ap.parse_args()

    from zoneinfo import ZoneInfo
    from datetime import datetime
    today = datetime.now(ZoneInfo("America/Chicago")).date()
    jobs = []
    if args.daily:
        tomorrow = (today + timedelta(days=1)).isoformat()
        for o, dests in DOMESTIC.items():
            jobs += [(o, d, tomorrow) for d in dests]
        for o in ("DFW", "AUS"):
            for d in INTL:
                for n in (3, 6, 10):
                    jobs.append((o, d, (today + timedelta(days=n)).isoformat()))
    else:
        origins = [s.strip().upper() for s in args.origins.split(",") if s.strip()]
        dests = [s.strip().upper() for s in args.dests.split(",") if s.strip()]
        dates = [s.strip() for s in args.dates.split(",") if s.strip()] or \
            [(today + timedelta(days=1)).isoformat()]
        jobs = [(o, d, day) for o in origins for d in dests for day in dates]

    results = run(jobs, parallel=args.parallel, delay=args.delay,
                  headless=not args.headful, use_browser=args.browser)
    deals = rank(results)
    payload = {
        "fetched_at": time.strftime("%Y-%m-%dT%H:%M:%S%z"),
        "routes_checked": len(results),
        "deals": deals,
        "results": results,
    }
    text = summary(results, deals)
    print(text, file=sys.stderr)
    if args.out:
        Path(args.out).write_text(json.dumps(payload, indent=2))
        print(f"Wrote {args.out}", file=sys.stderr)
    if args.summary_only:
        print(text)
    elif not args.out:
        print(json.dumps(payload, indent=2))
    return 0 if deals or any(r["status"] == "ok" for r in results) else 2


if __name__ == "__main__":
    sys.exit(main())

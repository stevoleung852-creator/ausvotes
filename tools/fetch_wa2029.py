#!/usr/bin/env python3
"""Download the WA Electoral Commission's live 2029 Legislative Assembly count into data-raw/wa2029/.

The WAEC's results pages (elections.wa.gov.au/elections/state/sgelection) read a public JSON API, eis.waec.wa.gov.au/api:
  sgElections                              every event, with its name (e.g. sg2025) and year
  sgElections/<name>/LACandidateParty      every district's candidates, full names and parties
  sgElections/<name>/LAVoteSummary         each district's status ("Results Declared"), enrolment and votes counted
  sgElections/<name>/LAElectedMembers      declared members
  sgElections/<name>/<district>/results    one district's first preferences, two-candidate count and (once it's
                                           done) the full distribution of preferences
The event is found in sgElections (a "State General Election" in --year), so its name needn't be guessed.
Before the WAEC lists it, or before any district has votes counted, this exits 0 with nothing saved.

Usage:
    python3 -I tools/fetch_wa2029.py [--year 2029] [--base https://eis.waec.wa.gov.au/api] [--out DIR]
(--year 2025 downloads the 2025 count, for testing.)
"""
import json
import sys
import urllib.error
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
HEADERS = {"User-Agent": "VoteMap-data-builder/0.1", "Accept": "application/json"}


def get(url):
    req = urllib.request.Request(url, headers=HEADERS)
    with urllib.request.urlopen(req, timeout=30) as r:
        return r.read().decode("utf-8-sig", "replace")


def arg(name, default):
    a = sys.argv
    return a[a.index(name) + 1] if name in a else default


def find_event(events, year):
    """The state general election held in `year`, from sgElections."""
    for e in events:
        if str(e.get("Year")) == str(year) and "State General Election" in (e.get("Name") or ""):
            return e
    return None


def main():
    year = arg("--year", "2029")
    base = arg("--base", "https://eis.waec.wa.gov.au/api").rstrip("/")
    out = Path(arg("--out", str(ROOT / "data-raw" / f"wa{year}")))
    try:
        event = find_event(json.loads(get(f"{base}/sgElections")), year)
    except (urllib.error.HTTPError, urllib.error.URLError, ValueError) as e:
        print(f"WAEC election list unavailable ({e}); nothing to fetch")
        return 0
    if not event:
        print(f"WAEC hasn't listed the {year} state election yet; nothing to fetch")
        return 0
    name = event["ElectionName"]
    pages = {}
    for page in ("LACandidateParty", "LAVoteSummary", "LAElectedMembers"):
        try:
            pages[page] = get(f"{base}/sgElections/{name}/{page}")
        except Exception as e:
            print(f"{name}/{page} failed: {e}")
    if "LAVoteSummary" not in pages or "LACandidateParty" not in pages:
        return 1
    summary = json.loads(pages["LAVoteSummary"]).get("LAVoteSummary") or []
    if not any((d.get("FORMAL_LAST_PUBLISHED_NUMBER_ENTERED") or 0) for d in summary):
        print(f"WAEC {name}: no votes counted yet; nothing to fetch")
        return 0
    out.mkdir(parents=True, exist_ok=True)
    for old in out.glob("*.json"):
        old.unlink()
    (out / "event.json").write_text(json.dumps(event))
    for page, text in pages.items():
        (out / f"{page}.json").write_text(text)
    codes = sorted({d["ELECTORATE_CODE"] for d in summary if d.get("ELECTORATE_CODE")})

    def fetch(code):
        try:
            (out / f"{code}__results.json").write_text(get(f"{base}/sgElections/{name}/{code}/results"))
            return 0
        except Exception:
            return 1

    with ThreadPoolExecutor(max_workers=4) as pool:   # a few at a time, to go easy on the WAEC
        failed = sum(pool.map(fetch, codes))
    print(f"Saved WAEC {name}: {len(codes)} districts to {out}; {failed} file(s) failed")
    return 1 if failed > len(codes) // 2 else 0


if __name__ == "__main__":
    sys.exit(main())

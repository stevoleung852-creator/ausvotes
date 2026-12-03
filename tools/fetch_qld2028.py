#!/usr/bin/env python3
"""Download the Electoral Commission of Queensland's live 2028 state election count into data-raw/qld2028/.

The ECQ's results site (results.elections.qld.gov.au) reads static JSON from resultsdata.elections.qld.gov.au:
  elections.json                                  every event, with its stub (e.g. SGE2024) and when results open
  <stub>-electorates.json                         electorates, candidates and enrolment
  <stub>-status.json                              how far each of the four counts has got, by electorate
  <stub>-declared_candidates.json                 declared members
  <stub>-<count>-count-district-<electorate>.json one electorate's count, where <count> is
      preliminary  first preferences counted on election night (polling places)
      indicative   election night's two-candidate count, between the pair the ECQ picked beforehand
      primary      the official first-preference count (rechecks everything, from the next day)
      preference   the full distribution of preferences (once counting is finished)
Only the latest of each kind of count is fetched per electorate (two files).
The event is found in elections.json (a "State General" election in --year), so the stub needn't be guessed.
Before results open this exits 0 with nothing saved.

Usage:
    python3 -I tools/fetch_qld2028.py [--year 2028] [--base https://resultsdata.elections.qld.gov.au] [--out DIR]
(--year 2024 downloads the 2024 count, for testing.)
"""
import json
import sys
import urllib.error
import urllib.request
from datetime import datetime, timezone
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
HEADERS = {"User-Agent": "VoteMap-data-builder/0.1"}


def get(url):
    req = urllib.request.Request(url, headers=HEADERS)
    with urllib.request.urlopen(req, timeout=30) as r:
        return r.read().decode("utf-8-sig", "replace")


def arg(name, default):
    a = sys.argv
    return a[a.index(name) + 1] if name in a else default


def find_event(elections, year):
    """The state general election held in `year`, from elections.json."""
    for e in elections.get("elections", []):
        if e.get("electionType") == "State General" and e.get("electionDate3") == year:
            return e
    return None


def main():
    year = int(arg("--year", "2028"))
    base = arg("--base", "https://resultsdata.elections.qld.gov.au").rstrip("/")
    out = Path(arg("--out", str(ROOT / "data-raw" / f"qld{year}")))
    try:
        event = find_event(json.loads(get(f"{base}/elections.json")), year)
    except (urllib.error.HTTPError, urllib.error.URLError, ValueError) as e:
        print(f"ECQ election list unavailable ({e}); nothing to fetch")
        return 0
    if not event:
        print(f"ECQ hasn't listed the {year} state election yet; nothing to fetch")
        return 0
    opens = event.get("resultsOpenDatetime")
    if opens and datetime.fromisoformat(opens.replace("Z", "+00:00")) > datetime.now(timezone.utc):
        print(f"ECQ {event['stub']} results open at {opens}; nothing to fetch yet")
        return 0
    stub = event["stub"]
    pages = {}
    for name in ("electorates", "status", "declared_candidates"):
        try:
            pages[name] = get(f"{base}/{stub}-{name}.json")
        except Exception as e:
            print(f"{stub}-{name}.json failed: {e}")
    if "electorates" not in pages:
        return 1
    out.mkdir(parents=True, exist_ok=True)
    for old in out.glob("*.json"):
        old.unlink()
    (out / "event.json").write_text(json.dumps(event))
    for name, text in pages.items():
        (out / f"{name}.json").write_text(text)
    electorates = [e["stub"] for e in json.loads(pages["electorates"])["electorates"] if e.get("contestType") == "State"]
    # Per electorate, only the latest of each kind of count (status gives each count's progress as
    # countround1..4Percentage): the official first-preference count once it has caught up with election night's (within a point),
    # and the full distribution of preferences once it has started, else election night's two-candidate count.
    progress = {}
    for s in json.loads(pages.get("status", "{}") or "{}").get("countStatuses", []):
        progress[s.get("electorateStub")] = [s.get(f"countround{i}Percentage") or 0 for i in range(1, 5)]
    wanted = []
    for el in sorted(electorates):
        p = progress.get(el, [1, 1, 0, 0])
        # The recount removes votes counted twice, so it can end a little below election night's count.
        wanted.append((el, "primary" if p[2] and (p[2] >= p[0] - 1 or p[3]) else "preliminary"))
        if p[3]:
            wanted.append((el, "preference"))
        elif p[1]:
            wanted.append((el, "indicative"))

    def fetch(item):
        el, count = item
        try:
            (out / f"{el}__{count}.json").write_text(get(f"{base}/{stub}-{count}-count-district-{el}.json"))
            return 0
        except urllib.error.HTTPError as e:
            return 0 if e.code == 404 else 1   # a count that hasn't been published yet is normal
        except Exception:
            return 1

    with ThreadPoolExecutor(max_workers=4) as pool:   # a few at a time, to go easy on the ECQ
        failed = sum(pool.map(fetch, wanted))
    print(f"Saved ECQ {stub}: {len(electorates)} electorates to {out}; {failed} file(s) failed")
    return 1 if failed > len(electorates) else 0


if __name__ == "__main__":
    sys.exit(main())

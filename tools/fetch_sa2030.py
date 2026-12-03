#!/usr/bin/env python3
"""Download the Electoral Commission of SA's live 2030 House of Assembly count into data-raw/sa2030/.

ECSA's results site (result.ecsa.sa.gov.au) reads a public JSON API, apim-ecsa-production.azure-api.net/results-display:
  ElectionDates               every event: name, date (2026-03-21), status (precount, primary, recheck, declaration,
                              final) and when counting starts
  HAStatic/<date>             each district's enrolment and candidates (ids, ballot names, parties)
  HAChange/<date>/<version>   the count: each district's votes by polling place, declaration and absent votes, the
                              indicative two-candidate count and, once preferences are distributed, finalDistribution.
                              About 2.3 MB (230 KB gzipped); with the current dataVersion it answers 304 Not Modified.
The event is found in ElectionDates (a "State General Election" in --year). Before ECSA lists it, or before any votes
are counted, this exits 0 with nothing saved. A run with nothing new (304) keeps the files already saved.

Usage:
    python3 -I tools/fetch_sa2030.py [--year 2030] [--base https://apim-ecsa-production.azure-api.net/results-display] [--out DIR]
(--year 2026 downloads the 2026 count, for testing.)
"""
import gzip
import json
import sys
import urllib.error
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
HEADERS = {"User-Agent": "VoteMap-data-builder/0.1", "Accept": "application/json", "Accept-Encoding": "gzip"}


def get(url):
    req = urllib.request.Request(url, headers=HEADERS)
    with urllib.request.urlopen(req, timeout=60) as r:
        data = r.read()
        if r.headers.get("Content-Encoding") == "gzip":
            data = gzip.decompress(data)
    return data.decode("utf-8-sig", "replace")


def arg(name, default):
    a = sys.argv
    return a[a.index(name) + 1] if name in a else default


def find_event(events, year):
    """The state general election held in `year`, from ElectionDates."""
    for e in events:
        if (e.get("electionDate") or "").startswith(str(year)) and "General" in (e.get("electionType") or ""):
            return e
    return None


def votes_counted(change):
    for d in change.get("districts") or []:
        for p in d.get("pollingPlaces") or []:
            if any((c.get("formalVotes") or 0) for c in p.get("pollingCandidates") or []):
                return True
        if any((c.get("declarationVotes") or 0) for c in d.get("candidates") or []):
            return True
    return False


def main():
    year = arg("--year", "2030")
    base = arg("--base", "https://apim-ecsa-production.azure-api.net/results-display").rstrip("/")
    out = Path(arg("--out", str(ROOT / "data-raw" / f"sa{year}")))
    try:
        event = find_event(json.loads(get(f"{base}/ElectionDates")).get("elections") or [], year)
    except (urllib.error.HTTPError, urllib.error.URLError, ValueError) as e:
        print(f"ECSA election list unavailable ({e}); nothing to fetch")
        return 0
    if not event:
        print(f"ECSA hasn't listed the {year} state election yet; nothing to fetch")
        return 0
    date = event["electionDate"]
    version = 0
    if (out / "HAChange.json").exists():
        try:
            saved = json.loads((out / "HAChange.json").read_text())
            if saved.get("electionDate") == date:
                version = saved.get("dataVersion") or 0
        except ValueError:
            pass
    try:
        change = get(f"{base}/HAChange/{date}/{version}")
    except urllib.error.HTTPError as e:
        if e.code == 304:
            print(f"ECSA {date}: no change since data version {version}")
            return 0
        print(f"HAChange failed: {e}")
        return 1
    except Exception as e:
        print(f"HAChange failed: {e}")
        return 1
    if not votes_counted(json.loads(change)):
        print(f"ECSA {date}: no votes counted yet; nothing to fetch")
        return 0
    try:
        static = get(f"{base}/HAStatic/{date}")
    except Exception as e:
        print(f"HAStatic failed: {e}")
        return 1
    out.mkdir(parents=True, exist_ok=True)
    (out / "event.json").write_text(json.dumps(event))
    (out / "HAStatic.json").write_text(static)
    (out / "HAChange.json").write_text(change)
    print(f"Saved ECSA {date} count (data version {json.loads(change).get('dataVersion')}) to {out}")
    return 0


if __name__ == "__main__":
    sys.exit(main())

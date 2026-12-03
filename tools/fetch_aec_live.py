#!/usr/bin/env python3
"""Download the AEC's live House of Representatives and Senate count for a federal election into data-raw/fedlive/.

During a count the AEC's tally room (tallyroom.aec.gov.au) links the current event from its home page
(HouseDefault-<event>.htm) and publishes CSV downloads that it regenerates through the night and the weeks after:
  Downloads/HouseFirstPrefsByCandidateByVoteTypeDownload-<event>.csv   first preferences (and informal votes)
  Downloads/HouseTcpByCandidateByVoteTypeDownload-<event>.csv          two-candidate preferred count
  Downloads/HouseMembersElectedDownload-<event>.csv                    declared members
  Downloads/GeneralEnrolmentByDivisionDownload-<event>.csv             enrolment, for "% counted"
and for the Senate:
  Downloads/SenateFirstPrefsByStateByVoteTypeDownload-<event>.csv      first preferences by group and candidate
  Downloads/SenateVotesCountedByStateDownload-<event>.csv              enrolment and votes counted by state
  Downloads/SenateSenatorsElectedDownload-<event>.csv                  senators elected, as each state is declared
They're the same files the app's past federal results are built from (results.aec.gov.au, once the count ends).

Between elections the tally room is empty (404), and a by-election uses it too, so this only saves anything when
the tally room holds a federal general election. Then it writes event.txt and the CSVs; otherwise it exits 0
with nothing saved. Costs one request when there's nothing to fetch.

Usage:
    python3 -I tools/fetch_aec_live.py [--base https://tallyroom.aec.gov.au] [--out DIR] [--event N] [--done N,N]
"""
import re
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
HEADERS = {"User-Agent": "VoteMap-data-builder/0.1"}
FILES = ["HouseFirstPrefsByCandidateByVoteTypeDownload", "HouseTcpByCandidateByVoteTypeDownload",
         "HouseMembersElectedDownload", "GeneralEnrolmentByDivisionDownload",
         # The Senate count (optional: the House files are the ones that matter).
         "SenateFirstPrefsByStateByVoteTypeDownload", "SenateVotesCountedByStateDownload",
         "SenateSenatorsElectedDownload"]


def get(url):
    req = urllib.request.Request(url, headers=HEADERS)
    with urllib.request.urlopen(req, timeout=30) as r:
        return r.read().decode("utf-8-sig", "replace")


def arg(name, default):
    a = sys.argv
    return a[a.index(name) + 1] if name in a else default


def main():
    base = arg("--base", "https://tallyroom.aec.gov.au").rstrip("/")
    out = Path(arg("--out", str(ROOT / "data-raw" / "fedlive")))
    event = arg("--event", None)
    if not event:
        try:
            home = get(f"{base}/")
        except (urllib.error.HTTPError, urllib.error.URLError) as e:
            print(f"AEC tally room has nothing up ({e}); nothing to fetch")
            return 0
        m = re.search(r'HouseDefault-(\d+)\.htm', home)
        if not m:
            print("AEC tally room home page links no House count; nothing to fetch")
            return 0
        event = m.group(1)
    if event in arg("--done", "").split(","):
        print(f"AEC event {event} is already counted and saved; nothing to fetch")
        return 0
    first = get(f"{base}/Downloads/{FILES[0]}-{event}.csv")
    title = first.split("\n", 1)[0]
    if not re.match(r"\d{4} Federal Election\b", title):
        print(f"AEC event {event} isn't a federal election ({title[:60]!r}); nothing to fetch")
        return 0
    out.mkdir(parents=True, exist_ok=True)
    for old in out.glob("*.csv"):
        old.unlink()
    (out / "event.txt").write_text(event)
    (out / f"{FILES[0]}-{event}.csv").write_text(first)
    failed = []
    for name in FILES[1:]:
        time.sleep(0.25)
        try:
            (out / f"{name}-{event}.csv").write_text(get(f"{base}/Downloads/{name}-{event}.csv"))
        except Exception as e:  # the first-preference file is the one that matters
            failed.append(name)
            print(f"{name} failed: {e}")
    print(f"Saved AEC event {event} ({title[:40]}) to {out}; {len(failed)} file(s) failed")
    return 0


if __name__ == "__main__":
    sys.exit(main())

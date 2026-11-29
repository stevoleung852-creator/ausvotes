#!/usr/bin/env python3
"""Download House of Representatives votes (divisions) from Parliament's own divisions service.

divisions.aph.gov.au is the service behind the "Divisions" page on aph.gov.au. It has every House vote,
with each member's vote and party, within a day of the sitting, while They Vote For You can take weeks.
(The Senate has no equivalent service, so Senate votes still come from They Vote For You.)

Keeps the last LATEST_DAYS of votes in data-raw/aph/divisions.json. A vote's details are downloaded once.

    python3 -I tools/fetch_aph_divisions.py
"""
import json
import sys
import time
import urllib.request
from datetime import date, timedelta
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "data-raw" / "aph" / "divisions.json"
API = "https://divisions.aph.gov.au/api/division"
LATEST_DAYS = 183
HEADERS = {"User-Agent": "VoteMap-data-builder/0.1 (AusVotes iOS app)"}


def get(url):
    with urllib.request.urlopen(urllib.request.Request(url, headers=HEADERS), timeout=60) as r:
        return json.load(r)


def compact(d):
    """Keep what the app needs: who voted which way (1 = aye, 2 = no), with their party at the time."""
    return {
        "id": d["divisionId"], "parlNumber": d["divisionNumber"], "when": d["date"],
        "title": d.get("title") or "", "question": d.get("question") or "",
        "mover": (d.get("mover") or {}).get("name") or "", "moverId": (d.get("mover") or {}).get("parliamentarianId") or "",
        "ayes": d.get("ayes") or 0, "noes": d.get("noes") or 0,
        "votes": [[v.get("parliamentarianId") or "", v.get("parliamentarianName") or "", v.get("partyName") or "",
                   v.get("voteResultId")] for v in d.get("votes") or []],
        "bills": [[(b.get("parlinfoBillId") or "").lower(), b.get("title") or ""]
                  for b in d.get("bills") or [] if isinstance(b, dict)],
    }


def main():
    end, start = date.today(), date.today() - timedelta(days=LATEST_DAYS)
    listed, page = [], 0
    while True:
        res = get(f"{API}?f={start.isoformat()}&t={end.isoformat()}&page={page}&ps=100")
        listed += res.get("results") or []
        page += 1
        if page >= (res.get("pageCount") or 0):
            break
    if not listed:
        sys.exit("The divisions service listed no House votes; keeping the previous file.")
    cache = json.loads(OUT.read_text()) if OUT.exists() else {}
    keep = {str(r["divisionId"]) for r in listed}
    # Also re-fetch records saved before bill IDs were kept (bills stored as plain titles).
    todo = [r["divisionId"] for r in listed if str(r["divisionId"]) not in cache
            or any(isinstance(b, str) for b in cache[str(r["divisionId"])].get("bills", []))]
    print(f"{len(listed)} House votes since {start}, {len(todo)} to download")
    failed = []
    for i in todo:
        try:
            cache[str(i)] = compact(get(f"{API}/{i}"))
        except Exception as e:   # keep going; report at the end
            failed.append((i, str(e)))
        time.sleep(0.3)
    cache = {k: v for k, v in cache.items() if k in keep}
    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text(json.dumps(cache, separators=(",", ":"), sort_keys=True))
    newest = max((v["when"] for v in cache.values()), default="")[:10]
    print(f"Saved {len(cache)} House votes, newest {newest}")
    for i, err in failed[:10]:
        print("FAILED division", i, err)
    sys.exit(1 if len(failed) > max(3, len(todo) // 10) else 0)


if __name__ == "__main__":
    main()

#!/usr/bin/env python3
"""Download recent Acts of Parliament from the Federal Register of Legislation (legislation.gov.au).

An Act's "making date" is the day it received Royal Assent, i.e. became law, and each Act names the bill it
came from (e.g. "r7527"), the same bill ID that They Vote For You and Parliament's division records use.
That lets the app say "became law on ..." against votes on a bill.

Keeps data-raw/legislation/acts.json: {bill id: {id, name, assent}}. Only asks for Acts newer than the ones
it already has, a page at a time with retries (the Register's API is sometimes slow or briefly down).

    python3 -I tools/fetch_acts.py
"""
import json
import re
import sys
import time
import urllib.parse
import urllib.request
from datetime import date
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "data-raw" / "legislation" / "acts.json"
API = "https://api.prod.legislation.gov.au/v1/titles?"
HEADERS = {"User-Agent": "VoteMap-data-builder/0.1 (AusVotes iOS app)", "Accept": "application/json"}
FIRST_YEAR = 2024   # far enough back for every bill voted on in the last six months
PAGE = 50


def get(query):
    url = API + urllib.parse.urlencode(query, safe="$,'() ").replace(" ", "%20")
    for attempt in range(4):
        try:
            with urllib.request.urlopen(urllib.request.Request(url, headers=HEADERS), timeout=150) as r:
                return json.load(r)["value"]
        except Exception as e:
            if attempt == 3:
                raise
            print(f"  retrying after {e}", flush=True)
            time.sleep(15 * (attempt + 1))


def main():
    acts = json.loads(OUT.read_text()) if OUT.exists() else {}
    count = {}   # year -> how many Acts we already have (Acts are numbered 1, 2, 3... each year)
    for a in acts.values():
        count[int(a["id"][1:5])] = count.get(int(a["id"][1:5]), 0) + 1
    added = 0
    for year in range(FIRST_YEAR, date.today().year + 1):
        skip = count.get(year, 0)   # the API can't filter by number, so skip the ones we have
        while True:
            rows = get({"$top": str(PAGE), "$skip": str(skip), "$orderby": "number",
                        "$filter": f"year eq {year} and collection eq 'Act'",
                        "$select": "id,name,number,makingDate,originatingBillUri"})
            for r in rows:
                m = re.search(r"billhome%2F(\w+)|billhome/(\w+)", r.get("originatingBillUri") or "")
                if m:
                    bill = (m.group(1) or m.group(2)).lower()
                    if bill not in acts:
                        added += 1
                    acts[bill] = {"id": r["id"], "name": r["name"], "assent": (r.get("makingDate") or "")[:10]}
            skip += len(rows)
            print(f"{year}: {skip} Acts", flush=True)
            OUT.parent.mkdir(parents=True, exist_ok=True)
            OUT.write_text(json.dumps(acts, separators=(",", ":"), sort_keys=True))   # save as we go
            if len(rows) < PAGE:
                break
    newest = max((a["assent"] for a in acts.values()), default="")
    print(f"{added} new Acts; {len(acts)} known, newest Royal Assent {newest}")


if __name__ == "__main__":
    try:
        main()
    except Exception as e:   # the Register is sometimes down: keep what we have
        sys.exit(f"Couldn't reach the Register of Legislation ({e}); keeping the previous list.")

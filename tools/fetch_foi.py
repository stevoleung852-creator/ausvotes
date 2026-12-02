#!/usr/bin/env python3
"""Refresh the Freedom of Information requests linked to Promise tracker promises.

tools/data/promise_foi.json lists, for each promise id, Right to Know requests (righttoknow.org.au, run by the
OpenAustralia Foundation) that a person checked are genuinely about that promise: each has the request's
url_title and a plain-English "why". This script fills in the rest from Right to Know's public JSON (no account
or key needed): title, the agency asked, the date and how it turned out. Run it now and then; requests that were
waiting may since have been answered.

    python3 -I tools/fetch_foi.py

One request per second. Only the agency, title, date and outcome are kept, never the requester's name.
"""
import json
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
FILE = ROOT / "tools" / "data" / "promise_foi.json"
SITE = "https://www.righttoknow.org.au"
UA = "promise-tracker-refresh/1.0"


def fetch(url_title):
    req = urllib.request.Request(f"{SITE}/request/{url_title}.json", headers={"User-Agent": UA})
    with urllib.request.urlopen(req, timeout=30) as r:
        return json.load(r)


def main():
    doc = json.loads(FILE.read_text())
    failed = 0
    for pid, items in doc["requests"].items():
        for it in items:
            try:
                d = fetch(it["url"])
            except (urllib.error.URLError, TimeoutError, json.JSONDecodeError) as e:
                print(f"  {pid}: {it['url']} failed ({e}); keeping what we had", file=sys.stderr)
                failed += 1
                time.sleep(1)
                continue
            if d.get("prominence", "normal") != "normal":
                it["hidden"] = True       # taken down or hidden on Right to Know; the app leaves it out
            else:
                it.pop("hidden", None)
            it["title"] = d["title"].strip()
            it["body"] = d["public_body"]["name"]
            it["date"] = d["created_at"][:10]
            it["status"] = d["described_state"]
            time.sleep(1)
    doc["checked"] = time.strftime("%Y-%m-%d")
    FILE.write_text(json.dumps(doc, indent=1, ensure_ascii=False) + "\n")
    n = sum(len(v) for v in doc["requests"].values())
    print(f"foi: {n} requests for {len(doc['requests'])} promises ({failed} failed)")


if __name__ == "__main__":
    main()

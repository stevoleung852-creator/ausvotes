#!/usr/bin/env python3
"""Download federal voting records from They Vote For You (OpenAustralia Foundation) into data-raw/tvfy/.

Needs your personal API key in tools/.tvfy_key (from https://theyvoteforyou.org.au/help/data while logged in).
The key stays on this machine: the app bundles only the processed results, never the key.

    python3 -I tools/fetch_tvfy.py && python3 -I tools/build_data.py

About 370 requests, one every half second, so allow ~4 minutes.
"""
import json
import sys
import time
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "data-raw" / "tvfy"
KEY_FILE = ROOT / "tools" / ".tvfy_key"
API = "https://theyvoteforyou.org.au/api/v1/"


def get(path, key):
    req = urllib.request.Request(f"{API}{path}?key={key}", headers={"User-Agent": "VoteMap-data-builder/0.1"})
    with urllib.request.urlopen(req, timeout=60) as r:
        return json.load(r)


def main():
    if not KEY_FILE.exists():
        sys.exit(f"Put your They Vote For You API key in {KEY_FILE}")
    key = KEY_FILE.read_text().strip()
    (OUT / "policies").mkdir(parents=True, exist_ok=True)
    people = get("people.json", key)
    (OUT / "people.json").write_text(json.dumps(people))
    policies = get("policies.json", key)
    (OUT / "policies.json").write_text(json.dumps(policies))
    failed = []
    for i, p in enumerate(policies, 1):
        try:
            detail = get(f"policies/{p['id']}.json", key)
            (OUT / "policies" / f"{p['id']}.json").write_text(json.dumps(detail))
        except Exception as e:  # keep going; report at the end
            failed.append((p["id"], str(e)))
        if i % 50 == 0:
            print(f"{i}/{len(policies)} policies")
        time.sleep(0.5)
    print(f"Saved {len(people)} people and {len(policies) - len(failed)}/{len(policies)} policies to {OUT}")
    for pid, err in failed:
        print("FAILED policy", pid, err)
    # A few failed lookups keep their previous file; only fail the run if many go wrong.
    sys.exit(1 if len(failed) > max(3, len(policies) // 10) else 0)


if __name__ == "__main__":
    main()

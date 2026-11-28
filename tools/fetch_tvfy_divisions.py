#!/usr/bin/env python3
"""Download the details of every vote (division) used by a They Vote For You policy, and work out who moved it.

Reads the policy files saved by fetch_tvfy.py and keeps a small cache in data-raw/tvfy/divisions.json.
Only votes not already in the cache are downloaded, so after the first run this takes seconds.

For each vote we keep: title, date, house, ayes/noes, a short plain-text summary, any bills, and the
mover ("introduced by Greens Senator [Sarah Hanson-Young]..."). The mover's party is taken from how
parties were recorded in that same vote, so it's correct for the time (e.g. an MP who later changed party).

    python3 -I tools/fetch_tvfy_divisions.py
"""
import json
import os
import re
import sys
import threading
import time
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TVFY = ROOT / "data-raw" / "tvfy"
CACHE = TVFY / "divisions.json"
KEY_FILE = ROOT / "tools" / ".tvfy_key"
API = "https://theyvoteforyou.org.au/api/v1/"

# "introduced by Labor Senator [Anne Urquhart]", "moved by Watson MP [Tony Burke]"
MOVER = re.compile(r"\b(?:introduced|moved|proposed|put forward|put)\s+by\s+([^\[\]\n]{0,90}?)\[([^\]]+)\]", re.I)
GOVT = re.compile(r"\b(?:introduced|moved|proposed)\s+by\s+the\s+(?:[A-Z][a-z]+\s+)?Government\b")


def plain(md):
    """Markdown summary -> short plain text (links and emphasis removed)."""
    s = re.sub(r"\[([^\]]*)\]\([^)]*\)", r"\1", md or "")
    s = re.sub(r"[*_>#]+", "", s)
    s = re.sub(r"\s+", " ", s).strip()
    return s


def find_mover(summary, votes):
    """Who moved this vote, with their party at the time. None if the summary doesn't say."""
    raw = re.sub(r"\]\([^)]*\)", "]", summary or "")   # keep [Name], drop URLs
    m = MOVER.search(raw)
    if not m:
        if GOVT.search(raw):
            return {"name": "", "party": "Government"}
        return None
    name = m.group(2).strip()
    lead = m.group(1)
    full = name.lower()
    party = ""
    for v in votes:
        mem = v.get("member", {})
        first, last = (mem.get("first_name") or "").lower(), (mem.get("last_name") or "").lower()
        if f"{first} {last}" == full or (last and full.endswith(" " + last) and full.startswith(first[:3])):
            party = mem.get("party") or ""
            break
    if not party:   # mover didn't vote: fall back to the words before the name ("Greens Senator ...")
        for word, p in (("Labor", "Australian Labor Party"), ("Liberal", "Liberal Party"), ("Greens", "Australian Greens"),
                        ("Nationals", "National Party"), ("One Nation", "Pauline Hanson's One Nation Party"),
                        ("Democrats", "Australian Democrats"), ("independent", "Independent")):
            if word.lower() in lead.lower():
                party = p
                break
    if not party and not looks_like_person(name):
        return None    # a link that isn't a person ("here", "bills digest", "2014-15 Budget")
    return {"name": name, "party": party}


def looks_like_person(name):
    words = name.split()
    return 2 <= len(words) <= 4 and not re.search(r"\d", name) and all(w[:1].isupper() for w in words)


def get(path, key):
    req = urllib.request.Request(f"{API}{path}?key={key}", headers={"User-Agent": "VoteMap-data-builder/0.1"})
    with urllib.request.urlopen(req, timeout=60) as r:
        return json.load(r)


def main():
    key = os.environ.get("TVFY_KEY") or (KEY_FILE.read_text().strip() if KEY_FILE.exists() else "")
    if not key:
        sys.exit(f"Put your They Vote For You API key in {KEY_FILE}")
    wanted = set()
    for f in (TVFY / "policies").glob("*.json"):
        for pd in json.loads(f.read_text()).get("policy_divisions", []):
            wanted.add(pd["division"]["id"])
    cache = json.loads(CACHE.read_text()) if CACHE.exists() else {}
    todo = sorted(i for i in wanted if str(i) not in cache)
    print(f"{len(wanted)} votes in policies, {len(todo)} to download")
    lock, failed, done = threading.Lock(), [], [0]

    def one(i):
        try:
            d = get(f"divisions/{i}.json", key)
            rec = {"date": d.get("date", ""), "house": d.get("house", ""), "name": d.get("name", ""),
                   "ayes": d.get("aye_votes", 0), "noes": d.get("no_votes", 0),
                   "summary": plain(d.get("summary"))[:500],
                   "bills": [{"title": b.get("official_title") or "", "url": b.get("url") or ""} for b in d.get("bills") or []],
                   "mover": find_mover(d.get("summary"), d.get("votes") or [])}
            with lock:
                cache[str(i)] = rec
        except Exception as e:  # keep going; report at the end
            with lock:
                failed.append((i, str(e)))
        with lock:
            done[0] += 1
            if done[0] % 200 == 0:
                print(f"{done[0]}/{len(todo)}")
                CACHE.write_text(json.dumps(cache, separators=(",", ":")))
        time.sleep(0.15)

    with ThreadPoolExecutor(max_workers=3) as pool:
        list(pool.map(one, todo))
    CACHE.write_text(json.dumps(cache, separators=(",", ":"), sort_keys=True))
    named = sum(1 for i in wanted if (cache.get(str(i)) or {}).get("mover"))
    print(f"Saved {len(cache)} votes; {named}/{len(wanted)} name who moved them")
    for i, err in failed[:20]:
        print("FAILED division", i, err)
    sys.exit(1 if len(failed) > max(3, len(todo) // 10) else 0)


if __name__ == "__main__":
    main()

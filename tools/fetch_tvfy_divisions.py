#!/usr/bin/env python3
"""Download the details of every vote (division) used by a They Vote For You policy, and work out who moved it.

Reads the policy files saved by fetch_tvfy.py and keeps a small cache in data-raw/tvfy/divisions.json.
Only votes not already in the cache are downloaded, so after the first run this takes seconds.

It also keeps how every member voted (Yes/No) for each policy's RECENT_PER_POLICY newest votes, in
data-raw/tvfy/division_votes.json (people listed once, votes as person ids), so the app can show a vote's
Yes/No list without calling the API itself.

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
VOTES = TVFY / "division_votes.json"
RECENT_PER_POLICY = 10
LATEST = TVFY / "latest.json"   # every vote in the last LATEST_DAYS, linked to a policy yet or not
LATEST_DAYS = 183
VIDEO_SINCE = "2024-03-01"   # Parliament's YouTube archive starts March 2024: keep vote times from then on
KEY_FILE = ROOT / "tools" / ".tvfy_key"
API = "https://theyvoteforyou.org.au/api/v1/"

# "introduced by Labor Senator [Anne Urquhart]", "moved by Watson MP [Tony Burke]"
MOVER = re.compile(r"\b(?:introduced|moved|proposed|put forward|put)\s+by\s+([^\[\]\n]{0,90}?)\[([^\]]+)\]", re.I)
GOVT = re.compile(r"\b(?:introduced|moved|proposed)\s+by\s+the\s+(?:[A-Z][a-z]+\s+)?Government\b")


def short_summary(md, limit=1200):
    """Plain-text summary up to `limit` characters, ending at a full sentence. Unedited summaries are raw
    Hansard and start with the presiding officer's name on a line of its own: drop that."""
    paras = [x.strip() for x in (md or "").split("\n\n") if x.strip()]
    if paras and looks_like_person(plain(paras[0])) and not paras[0].endswith((".", ":")):
        paras = paras[1:]
    text = plain("\n\n".join(paras))
    if len(text) <= limit:
        return text
    cut = text[:limit]
    end = max(cut.rfind(". "), cut.rfind("? "), cut.rfind(": "))
    return (cut[:end + 1] if end > limit // 2 else cut[:cut.rfind(" ")]) + " …"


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
    sep = "&" if "?" in path else "?"
    req = urllib.request.Request(f"{API}{path}{sep}key={key}", headers={"User-Agent": "VoteMap-data-builder/0.1"})
    with urllib.request.urlopen(req, timeout=60) as r:
        return json.load(r)


def keep_votes(store, div_id, votes):
    """Record who voted aye/no in one division. Party is kept per vote only when it differs from the
    person's usual party (someone who later changed party)."""
    people = store.setdefault("people", {})
    aye, no, party_then = [], [], {}
    for v in votes:
        m = v.get("member", {})
        pid = str((m.get("person") or {}).get("id") or "")
        if not pid:
            continue
        name = f"{m.get('first_name', '')} {m.get('last_name', '')}".strip()
        party = m.get("party") or ""
        if pid not in people:
            people[pid] = [name, party, m.get("electorate") or ""]
        if party != people[pid][1]:
            party_then[pid] = party
        (aye if v.get("vote") == "aye" else no).append(int(pid))
    store.setdefault("divisions", {})[str(div_id)] = {"a": sorted(aye), "n": sorted(no), **({"pp": party_then} if party_then else {})}


def clock24(raw):
    """'4:30 PM' -> '16:30' (Canberra time); '' if missing."""
    m = re.match(r"\s*(\d{1,2}):(\d{2})\s*([AP]M)?", raw or "", re.I)
    if not m:
        return ""
    h, mi, ap = int(m.group(1)), m.group(2), (m.group(3) or "").upper()
    if ap == "PM" and h != 12:
        h += 12
    if ap == "AM" and h == 12:
        h = 0
    return f"{h:02d}:{mi}"


def latest_ids(key):
    """Ids of every vote in both houses over the last LATEST_DAYS. The list endpoint returns at most 100
    votes per call, so ask a month at a time (and split a month in half if it hits the cap)."""
    from datetime import date, timedelta
    end, start = date.today(), date.today() - timedelta(days=LATEST_DAYS)
    ids = set()

    def window(house, a, b):
        rows = get(f"divisions.json?house={house}&start_date={a.isoformat()}&end_date={b.isoformat()}", key)
        if len(rows) >= 100 and (b - a).days > 1:
            mid = a + (b - a) / 2
            window(house, a, mid)
            window(house, mid + timedelta(days=1), b)
        else:
            ids.update(r["id"] for r in rows)

    for house in ("representatives", "senate"):
        a = start
        while a <= end:
            b = min(a + timedelta(days=30), end)
            window(house, a, b)
            a = b + timedelta(days=1)
    return ids


def main():
    key = os.environ.get("TVFY_KEY") or (KEY_FILE.read_text().strip() if KEY_FILE.exists() else "")
    if not key:
        sys.exit(f"Put your They Vote For You API key in {KEY_FILE}")
    wanted, recent = set(), set()
    for f in (TVFY / "policies").glob("*.json"):
        pds = json.loads(f.read_text()).get("policy_divisions", [])
        for pd in pds:
            wanted.add(pd["division"]["id"])
        newest = sorted(pds, key=lambda pd: pd["division"].get("date", ""), reverse=True)[:RECENT_PER_POLICY]
        recent.update(pd["division"]["id"] for pd in newest)
    try:
        latest = latest_ids(key)
        LATEST.write_text(json.dumps(sorted(latest)))
    except Exception as e:   # keep the previous list rather than fail the whole update
        print("Couldn't list the latest votes:", e)
        latest = set(json.loads(LATEST.read_text())) if LATEST.exists() else set()
    wanted |= latest
    recent |= latest
    cache = json.loads(CACHE.read_text()) if CACHE.exists() else {}
    votes = json.loads(VOTES.read_text()) if VOTES.exists() else {}
    have_votes = set(votes.get("divisions", {}))
    def needs_time(i):
        rec = cache.get(str(i)) or {}
        return rec.get("date", "") >= VIDEO_SINCE and "time" not in rec
    todo = sorted(i for i in wanted if str(i) not in cache or (i in recent and str(i) not in have_votes) or needs_time(i)
                  or (i in latest and ("number" not in cache[str(i)] or "s2" not in cache[str(i)])))
    print(f"{len(wanted)} votes ({len(latest)} in the last {LATEST_DAYS} days, {len(recent)} with Yes/No lists), {len(todo)} to download")
    lock, failed, done = threading.Lock(), [], [0]

    def one(i):
        try:
            d = get(f"divisions/{i}.json", key)
            rec = {"date": d.get("date", ""), "house": d.get("house", ""), "name": d.get("name", ""),
                   "number": d.get("number", 0),
                   "ayes": d.get("aye_votes", 0), "noes": d.get("no_votes", 0),
                   "summary": short_summary(d.get("summary")), "s2": 1,
                   "bills": [{"title": b.get("official_title") or "", "url": b.get("url") or ""} for b in d.get("bills") or []],
                   "mover": find_mover(d.get("summary"), d.get("votes") or []),
                   "time": clock24(d.get("clock_time"))}
            with lock:
                cache[str(i)] = rec
                if i in recent:
                    keep_votes(votes, i, d.get("votes") or [])
        except Exception as e:  # keep going; report at the end
            with lock:
                failed.append((i, str(e)))
        with lock:
            done[0] += 1
            if done[0] % 200 == 0:
                print(f"{done[0]}/{len(todo)}")
                CACHE.write_text(json.dumps(cache, separators=(",", ":")))
                VOTES.write_text(json.dumps(votes, separators=(",", ":")))
        time.sleep(0.15)

    with ThreadPoolExecutor(max_workers=3) as pool:
        list(pool.map(one, todo))
    CACHE.write_text(json.dumps(cache, separators=(",", ":"), sort_keys=True))
    # Drop Yes/No lists for votes that are no longer among a policy's newest.
    votes["divisions"] = {k: v for k, v in votes.get("divisions", {}).items() if int(k) in recent}
    used = {str(p) for d in votes["divisions"].values() for p in d["a"] + d["n"]}
    votes["people"] = {k: v for k, v in votes.get("people", {}).items() if k in used}
    VOTES.write_text(json.dumps(votes, separators=(",", ":"), sort_keys=True))
    print(f"Yes/No lists kept for {len(votes['divisions'])} recent votes")
    named = sum(1 for i in wanted if (cache.get(str(i)) or {}).get("mover"))
    print(f"Saved {len(cache)} votes; {named}/{len(wanted)} name who moved them")
    for i, err in failed[:20]:
        print("FAILED division", i, err)
    sys.exit(1 if len(failed) > max(3, len(todo) // 10) else 0)


if __name__ == "__main__":
    main()

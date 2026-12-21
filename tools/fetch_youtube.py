#!/usr/bin/env python3
"""Public YouTube recordings from Australian parliaments for Watch.
Federal vote and sitting links use only videos.json. Keep videos-vic.json compatible
with 1.2 (97). Other state publishers are grouped in videos-states.json.

Uses the YouTube Data API with a key from the YOUTUBE_KEY environment variable or tools/.youtube_key
(git-ignored; never in the app). Videos are cached in data-raw/youtube/videos.json: after the first full run,
only new pages and videos that weren't finished last time are fetched, a few quota units a night.

Writes VoteMap/Resources/Data/videos.json, newest first:
  id     YouTube video id
  t      title without the trailing date ("Senate [Part 2]", "Joint Committee on Law Enforcement")
  k      house | senate | federation | qt | committee | press | other
  d      date of the sitting or event (yyyy-mm-dd, Canberra time)
  s      when the live stream started (UTC, ISO), if it was streamed live — used to jump to a vote
  len    length in seconds

    python3 -I tools/fetch_youtube.py
"""
import json
import os
import re
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from datetime import datetime, timedelta, timezone
from pathlib import Path
from zoneinfo import ZoneInfo

ROOT = Path(__file__).resolve().parent.parent
CACHE_DIR = ROOT / "data-raw" / "youtube"
CACHE = CACHE_DIR / "videos.json"
OUT = ROOT / "VoteMap" / "Resources" / "Data" / "videos.json"
KEY_FILE = ROOT / "tools" / ".youtube_key"
CHANNEL = "UCzx6ti0rql6Q2Dc2zSAPmuA"
VICTORIA = "UCbt8SycZej80mabDtc-wuEQ"
# Allowlist uploads by immutable channel ID. Searches also return parties and unofficial mirrors.
STATES = {
    "UClgsVwcaQKkD9zikJKVH42g": ("nsw", "Parliament of NSW", "Sydney"),
    "UCqsdco3uFcNVqEJlZcAdykw": ("qld", "Queensland Parliament", "Brisbane"),
    "UC5trk-kQZAcl_Jj-7U7OzIQ": ("qld", "Queensland Parliament Live", "Brisbane"),
    "UCky_PN1fexRYv7pKlMOO5Xg": ("wa", "Parliament of Western Australia", "Perth"),
    "UC4nuFzd-Veuox63le_4enTg": ("wa", "Parliament of WA · Archive", "Perth"),
    "UCs2P4izFb3Ue8yKK-TTwcCA": ("sa", "Parliament of South Australia", "Adelaide"),
}
STATES_OUT = OUT.with_name("videos-states.json")
API = "https://www.googleapis.com/youtube/v3/"
UA = {"User-Agent": "VoteMap-data-builder/0.1"}
MONTHS = {m: i for i, m in enumerate(["january", "february", "march", "april", "may", "june", "july", "august",
                                      "september", "october", "november", "december"], 1)}


def get(path, key, **params):
    url = API + path + "?" + urllib.parse.urlencode({**params, "key": key})
    for attempt in range(4):
        try:
            with urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=60) as r:
                return json.load(r)
        except urllib.error.HTTPError as e:
            if e.code in (500, 503) and attempt < 3:
                time.sleep(5 * (attempt + 1))
                continue
            raise RuntimeError(f"YouTube API error {e.code}") from None
        except urllib.error.URLError:
            if attempt == 3:
                raise
            time.sleep(5)


def seconds(iso):
    """PT1H24M10S -> 5050."""
    m = re.fullmatch(r"P(?:(\d+)D)?T?(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?", iso or "")
    if not m:
        return 0
    d, h, mi, s = (int(x or 0) for x in m.groups())
    return ((d * 24 + h) * 60 + mi) * 60 + s


def canberra(dt):
    """UTC -> Canberra local time (AEDT first Sunday in October to first Sunday in April, else AEST)."""
    def first_sunday(year, month):
        d = datetime(year, month, 1)
        return d + timedelta(days=(6 - d.weekday()) % 7)
    local_std = dt.replace(tzinfo=None) + timedelta(hours=10)
    y = local_std.year
    dst = local_std >= first_sunday(y, 10).replace(hour=2) or local_std < first_sunday(y, 4).replace(hour=3)
    return local_std + timedelta(hours=1 if dst else 0)


def title_date(title):
    m = re.search(r"\b(\d{1,2})/(\d{1,2})/(\d{4})\b", title)
    if m:
        return f"{m.group(3)}-{int(m.group(2)):02d}-{int(m.group(1)):02d}"
    m = re.search(r"\b(\d{1,2}) (January|February|March|April|May|June|July|August|September|October|November|December) (\d{4})\b", title, re.I)
    if m:
        return f"{m.group(3)}-{MONTHS[m.group(2).lower()]:02d}-{int(m.group(1)):02d}"
    return None


def kind(title):
    t = title.lower()
    if t.startswith("house of representatives"):
        return "house"
    if t.startswith("senate") and "committee" not in t and "estimates" not in t:
        return "senate"
    if t.startswith("federation chamber"):
        return "federation"
    if t.startswith("question time"):
        return "qt"
    if any(w in t for w in ("press conference", "doorstop", "media conference", "media statement")):
        return "press"
    if any(w in t for w in ("committee", "estimates", "inquiry")) or t.startswith("joint "):
        return "committee"
    return "other"


def clean_title(title):
    parts = [p.strip() for p in title.split("|")]
    keep = [p for p in parts if not title_date(p)]
    return " | ".join(keep) or title


def record(item):
    s, live = item["snippet"], item.get("liveStreamingDetails") or {}
    start = live.get("actualStartTime")
    date = title_date(s["title"])
    if not date:
        when = start or s.get("publishedAt")
        date = canberra(datetime.fromisoformat(when.replace("Z", "+00:00"))).strftime("%Y-%m-%d") if when else ""
    rec = {"id": item["id"], "title": s["title"], "t": clean_title(s["title"]), "k": kind(s["title"]), "d": date,
           "len": seconds(item.get("contentDetails", {}).get("duration"))}
    if start:
        rec["s"] = start
    # Not finished yet (scheduled, live now, or still processing): look at it again next run.
    rec["done"] = s.get("liveBroadcastContent") == "none" and rec["len"] > 0
    return rec


def state_kind(title):
    lower = title.casefold()
    if "question time" in lower:
        return "qt"
    if any(term in lower for term in ("committee", "inquiry", "estimates", "public hearing", "public briefing")):
        return "committee"
    if "press conference" in lower:
        return "press"
    if any(term in lower for term in ("legislative assembly live", "morning sitting", "afternoon sitting", "evening sitting")):
        return "sitting"
    return "other"


def main():
    key = os.environ.get("YOUTUBE_KEY") or (KEY_FILE.read_text().strip() if KEY_FILE.exists() else "")
    if not key:
        sys.exit(f"Put a YouTube Data API key in {KEY_FILE} or the YOUTUBE_KEY environment variable")
    previous = json.loads(STATES_OUT.read_text()) if STATES_OUT.exists() else []
    saved = {doc["channel"]: doc for doc in previous}
    channels = []
    failed = []
    for channel in (CHANNEL, VICTORIA, *STATES):
        try:
            doc = refresh(key, channel)
        except Exception as exc:
            # URLs can contain the key. Log only the channel and type of failure.
            print(f"Keeping previous {channel} ({type(exc).__name__})", flush=True)
            failed.append(channel)
            doc = saved.get(channel)
        if channel in STATES and doc:
            channels.append(doc)
    if channels:
        STATES_OUT.write_text(json.dumps(channels, ensure_ascii=False, separators=(",", ":")))
    if failed:
        sys.exit("Some YouTube channels could not refresh")


def refresh(key, channel):
    vic = channel == VICTORIA
    state = STATES.get(channel)
    cache_file = CACHE.with_name(channel + ".json") if state else CACHE.with_name("vic.json") if vic else CACHE
    output = STATES_OUT if state else OUT.with_name("videos-vic.json") if vic else OUT
    CACHE_DIR.mkdir(parents=True, exist_ok=True)
    cache = {v["id"]: v for v in json.loads(cache_file.read_text())} if cache_file.exists() else {}

    # Newest uploads first; stop once a whole page is already known (after the first full run).
    new_ids, token, pages = [], None, 0
    recent = []
    while True:
        params = {"part": "contentDetails", "maxResults": 50, "playlistId": "UU" + channel[2:]}
        if token:
            params["pageToken"] = token
        page = get("playlistItems", key, **params)
        pages += 1
        ids = [i["contentDetails"]["videoId"] for i in page.get("items", [])]
        if not ids and pages == 1:
            raise ValueError("Empty uploads playlist")
        if pages == 1 and state:
            recent = ids
        fresh = [i for i in ids if i not in cache]
        new_ids += fresh
        token = page.get("nextPageToken")
        if not token or (cache and not fresh):
            break

    todo = new_ids + recent + [i for i, v in cache.items() if not v.get("done") or not v.get("published")]
    seen = set()
    todo = [i for i in todo if not (i in seen or seen.add(i))]
    for i in range(0, len(todo), 50):
        batch = get("videos", key, part="snippet,contentDetails,liveStreamingDetails,status", id=",".join(todo[i:i + 50]),
                    maxResults=50)
        found = {it["id"] for it in batch.get("items", [])}
        for it in batch.get("items", []):
            if it["snippet"]["channelId"] != channel:
                raise ValueError("Unexpected channel in uploads playlist")
            cache[it["id"]] = record(it)
            if state and not it["status"].get("embeddable", True):
                cache[it["id"]]["externalOnly"] = True
            cache[it["id"]]["published"] = it["snippet"]["publishedAt"]
        for gone in set(todo[i:i + 50]) - found:   # deleted or made private
            cache.pop(gone, None)

    for v in cache.values():
        v["k"] = kind(v.get("title", v["t"]))
        if state:
            # An old speech can be uploaded years after it was delivered.
            stamp = datetime.fromisoformat(v["published"].replace("Z", "+00:00"))
            v["d"] = stamp.astimezone(ZoneInfo("Australia/" + state[2])).date().isoformat()
            v["t"] = v["title"]
            v["k"] = state_kind(v["t"])
        elif vic:
            title = v.get("title", v["t"])
            v["k"] = "qt" if "question time" in title.lower() else "other"
            v["d"] = canberra(datetime.fromisoformat(v["published"].replace("Z", "+00:00"))).date().isoformat()
            v["t"] = title
    videos = [{k: v for k, v in rec.items() if k not in ("done", "title")} for rec in cache.values() if rec.get("done")]
    if not videos:
        raise ValueError("No finished uploads")
    cache_file.write_text(json.dumps(sorted(cache.values(), key=lambda v: v["id"]), separators=(",", ":")))
    videos.sort(key=lambda v: (v["d"], v.get("published", v.get("s", ""))), reverse=True)
    doc = {"source": "Australian Parliament House (YouTube @AUSParliamentLive)", "channel": channel, "videos": videos}
    if vic:
        doc["source"] = "Parliament of Victoria (YouTube @parliamentofvictoria)"
    if state:
        doc.update(jurisdiction=state[0], source=state[1])
    else:
        output.write_text(json.dumps(doc, separators=(",", ":"), ensure_ascii=False))
    print(f"{doc['source']}: {len(videos)} videos ({pages} playlist pages, {len(todo)} looked up); "
          f"oldest {videos[-1]['d']}; {output.name}", flush=True)
    return doc


if __name__ == "__main__":
    main()

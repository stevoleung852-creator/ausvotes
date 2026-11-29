#!/usr/bin/env python3
"""Election debate videos for the app's Watch page, from the hand-picked list in tools/debates.json (official
broadcaster uploads). Fills in each video's title, channel, date and length from the YouTube Data API (key from
YOUTUBE_KEY or tools/.youtube_key, never in the app) and drops any that have been removed or can't be embedded.

Writes VoteMap/Resources/Data/debates.json. If YouTube can't be reached, the previous file is kept.

    python3 -I tools/build_debates.py
"""
import json
import os
import re
import sys
import urllib.parse
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
LIST = ROOT / "tools" / "debates.json"
OUT = ROOT / "VoteMap" / "Resources" / "Data" / "debates.json"
KEY_FILE = ROOT / "tools" / ".youtube_key"
API = "https://www.googleapis.com/youtube/v3/videos"


def seconds(iso):
    m = re.fullmatch(r"P(?:\d+D)?T?(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?", iso or "")
    return (int(m.group(1) or 0) * 3600 + int(m.group(2) or 0) * 60 + int(m.group(3) or 0)) if m else 0


def main():
    key = os.environ.get("YOUTUBE_KEY") or (KEY_FILE.read_text().strip() if KEY_FILE.exists() else "")
    if not key:
        sys.exit("No YouTube key; keeping the previous debates.")
    picked = json.loads(LIST.read_text())["debates"]
    ids = [v["id"] for d in picked for v in d["videos"]]
    found = {}
    for i in range(0, len(ids), 50):
        q = urllib.parse.urlencode({"part": "snippet,contentDetails,status", "id": ",".join(ids[i:i + 50]), "key": key})
        with urllib.request.urlopen(f"{API}?{q}", timeout=60) as r:
            for v in json.load(r).get("items", []):
                found[v["id"]] = v
    out = []
    for d in picked:
        videos = []
        for v in d["videos"]:
            y = found.get(v["id"])
            if not y or not y["status"].get("embeddable", True):
                print(f"skipped {v['id']} (removed or can't be embedded)")
                continue
            s = y["snippet"]
            videos.append({"id": v["id"], "part": v["part"], "t": s["title"], "ch": s["channelTitle"],
                           "d": s["publishedAt"][:10], "len": seconds(y["contentDetails"]["duration"]),
                           **({"viewer": True} if v.get("viewer") else {})})
        if videos:
            out.append({k: d[k] for k in ("election", "title", "date", "host", "note")} | {"videos": videos})
    OUT.write_text(json.dumps({"debates": out}, separators=(",", ":"), ensure_ascii=False))
    print(f"{sum(len(d['videos']) for d in out)} debate videos for {len(out)} debates")


if __name__ == "__main__":
    try:
        main()
    except Exception as e:
        sys.exit(f"YouTube unavailable ({e}); keeping the previous debates.")

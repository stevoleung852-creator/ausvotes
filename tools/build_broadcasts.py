"""Short-lived chamber status for Watch, published separately from the recording archive."""
import os
import re
import urllib.request
from datetime import datetime, timezone
from zoneinfo import ZoneInfo

import fetch_youtube as yt

TAS = "UCt4B0ivj0BRn9EIMr6sMbSw"
TAS_PAGES = {"assembly": "house-of-assembly", "council": "legislative-council"}


def federal_ids(key, now):
    # search.list has its own 100-call daily limit. At ten-minute intervals this
    # uses 84 on a weekday. Outside those hours check the uploads playlist instead.
    local = now.astimezone(ZoneInfo("Australia/Sydney"))
    if local.weekday() < 5 and 8 <= local.hour < 22:
        try:
            result = yt.get("search", key, part="id", type="video", eventType="live",
                            channelId=yt.CHANNEL, maxResults=25)
            return [item["id"]["videoId"] for item in result["items"]]
        except Exception:
            print("Federal live search unavailable, checking uploads")
    result = yt.get("playlistItems", key, part="contentDetails", maxResults=20,
                    playlistId="UU" + yt.CHANNEL[2:])
    return [i["contentDetails"]["videoId"] for i in result["items"]]


def tasmania_ids():
    # Tasmania embeds unlisted videos on its public chamber pages. Only publish
    # a chamber's on-air state, keeping playback on its official page.
    ids = {}
    for chamber, slug in TAS_PAGES.items():
        try:
            request = urllib.request.Request("https://www.parliament.tas.gov.au/stream/" + slug, headers=yt.UA)
            with urllib.request.urlopen(request, timeout=8) as response:
                page = response.read(1_000_000).decode("utf-8", "replace")
            match = re.search(r'<iframe\b[^>]*src="https://www.youtube(?:-nocookie)?.com/embed/([\w-]{11})[?"]', page)
            if match:
                ids[match[1]] = chamber
        except OSError:
            print("Tasmania page unavailable:", chamber)
    return ids


def chamber_stream(item, tas):
    snippet = item["snippet"]
    info = item.get("liveStreamingDetails", {})
    if (snippet.get("liveBroadcastContent") != "live" or not info.get("actualStartTime")
            or info.get("actualEndTime")):
        return None
    video = item["id"]
    if snippet["channelId"] == TAS and video in tas:
        return {"place": "tas", "chamber": tas[video]}
    if snippet["channelId"] != yt.CHANNEL or item["status"].get("privacyStatus") != "public":
        return None
    title = snippet["title"].lower()
    if re.search(r"committee|estimates|press conference|inquiry|hearing", title):
        return None
    for prefix, chamber in (("house of representatives", "house"), ("senate", "senate"),
                            ("federation chamber", "federation")):
        if re.match(prefix + r"\b", title):
            return {"place": "federal", "chamber": chamber, "video": video,
                    "embed": item["status"].get("embeddable", False)}
    return None


def snapshot():
    key = os.environ.get("YOUTUBE_KEY") or yt.KEY_FILE.read_text().strip()
    now = datetime.now(timezone.utc)
    tas = tasmania_ids()
    ids = list(tas)
    try:
        ids.extend(federal_ids(key, now))
    except Exception as exc:
        print("Federal stream check unavailable:", type(exc).__name__)
    streams = []
    if ids:
        result = yt.get("videos", key, part="snippet,status,liveStreamingDetails", id=",".join(ids))
        streams = [row for item in result["items"] if (row := chamber_stream(item, tas))]
    return {"checked": now.isoformat(timespec="seconds"), "streams": streams}

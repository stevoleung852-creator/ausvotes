"""Refresh the AusVotes cyber snapshot from ASD's ACSC. Run with python3 -I tools/build_cyber.py.

Keep only the official title, publication date and link for each bulletin. Each feed's
updated time records its last content change, not the time a Pages job happened to run.
Annual figures are the rounded highlights from each linked report. The first four
reports use older formats, so they are transcribed in the bundled JSON.
"""
import html
import json
import re
from datetime import datetime, timezone
from email.utils import parsedate_to_datetime
from pathlib import Path
from urllib.request import Request, urlopen
from xml.etree import ElementTree

BASE = "https://www.cyber.gov.au"
SNAPSHOT = Path(__file__).resolve().parents[1] / "VoteMap/Resources/Data/cyber.json"


def download(path):
    with urlopen(Request(BASE + path, headers={"User-Agent": "AusVotes/1.0"}), timeout=18) as response:
        if not response.geturl().startswith(BASE + "/"):
            raise ValueError("Unexpected redirect")
        return response.read(2_000_000)


def iso(date):
    return date.astimezone(timezone.utc).isoformat(timespec="seconds").replace("+00:00", "Z")


def parse_feed(raw, kind):
    items = {}
    for node in ElementTree.fromstring(raw).findall("./channel/item"):
        title = " ".join(node.findtext("title", "").split())
        url = node.findtext("link", "").strip()
        path = url.removeprefix(BASE)
        if not title or len(title) > 500 or url == path or not re.fullmatch(rf"/{kind}/[a-zA-Z0-9_-]+/?", path):
            continue
        try:
            date = parsedate_to_datetime(node.findtext("pubDate", ""))
        except (ValueError, TypeError, OverflowError):
            continue
        if date.tzinfo is None:
            continue
        items[path] = dict(title=title, published=iso(date), path=path)
    if not items:
        raise ValueError(f"No valid {kind} items")
    return sorted(items.values(), key=lambda i: i["published"], reverse=True)[:40]


def parse_year(raw, start, path):
    text = " ".join(html.unescape(re.sub(r"<[^>]+>", " ", raw.decode("utf-8"))).split())
    if not re.search(rf"Annual Cyber Threat Report {start}[-–]{(start+1)%100:02d}\b", text, re.I):
        raise ValueError("Missing expected annual report title")

    def amount(pattern):
        match = re.search(pattern, text, re.I)
        if not match:
            raise ValueError(f"Missing figure in {path}")
        value = int(match[1].replace(",", ""))
        if not 0 < value < 100_000_000:
            raise ValueError("Unexpected annual figure")
        return value

    return dict(start=start, path=path,
                reports=amount(r"Received over ([\d,]+) cybercrime reports"), qualifier="Over",
                overall=amount(r"cost of cybercrime per report for businesses[^$]{0,100}\$([\d,]+)"),
                **{size: amount(rf"\b{size} business:\s*\$([\d,]+)") for size in ("small", "medium", "large")})


def refresh(doc, annual=False, fetch=download, now=None):
    now = now or datetime.now(timezone.utc)
    for kind, feed in (("alert", "alerts"), ("advisory", "advisories")):
        try:
            items = parse_feed(fetch("/rss/" + feed), kind)
            if doc.get(feed, {}).get("items") != items:
                doc[feed] = dict(items=items, updated=iso(now))
        except Exception as error:
            print(f"Keeping prior ACSC {feed}: {error}")
    if annual:
        # Only completed financial years. Check for corrections and the next publication.
        years = {row["start"]: row for row in doc["years"]}
        last_completed = now.year - (1 if now.month >= 7 else 2)
        for start in range(max(years), last_completed + 1):
            path = f"/publication/annual-cyber-threat-report-{start}-{(start+1)%100:02d}/year-in-review"
            try:
                years[start] = parse_year(fetch(path), start, path)
            except Exception as error:
                print(f"ACSC year beginning {start} unchanged: {error}")
                break
        doc["years"] = [years[start] for start in sorted(years)]
    return doc


def update(annual=True):
    original = SNAPSHOT.read_text()
    doc = refresh(json.loads(original), annual=annual)
    if not all(doc.get(key) for key in ("alerts", "advisories", "years")):
        raise ValueError("Incomplete cyber snapshot")
    content = json.dumps(doc, indent=2, ensure_ascii=False) + "\n"
    if content != original:
        SNAPSHOT.write_text(content)
    return doc


if __name__ == "__main__":
    data = update()
    print(len(data["alerts"]["items"]), "alerts,", len(data["advisories"]["items"]),
          "advisories,", len(data["years"]), "financial years")

#!/usr/bin/env python3
"""Download recorded votes (divisions) from the Queensland Parliament's Record of Proceedings (Hansard).

Each sitting day's record is a PDF on documents.parliament.qld.gov.au (events/han/<year>/<yyyy_mm_dd>_WEEKLY.pdf).
Every division in it gives the question put and the Ayes and Noes grouped by party ("LNP, 49—Baillie, Barounis,
..."), members named by surname (with an initial where two share one). Parliament's main website and its Open
API sit behind a bot check, so sitting days are found by asking for each weekday's record: a day without one is
remembered and only recent ones are asked about again (a record can appear a few days after the sitting).

Writes data-raw/qld/divisions.json. Each record is downloaded once.

    python3 -I tools/fetch_qld_divisions.py        (needs pypdf)
"""
import io
import json
import re
import sys
import time
import urllib.error
import urllib.request
from datetime import date, datetime, timedelta, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "data-raw" / "qld"
DOCS = "https://documents.parliament.qld.gov.au/events/han"
UA = {"User-Agent": "VoteMap-data-builder/0.1 (AusVotes iOS app)"}
LATEST_DAYS = 183
RECHECK_DAYS = 14          # a record can be published a few days after the sitting
RECHECK_HOURS = 6          # ...so days without one this recent are asked about again, at most this often
VERSION = 3                # bump to re-parse every record after changing the parser


def record_url(d):
    return f"{DOCS}/{d.year}/{d.strftime('%Y_%m_%d')}_WEEKLY.pdf"


def fetch(url, head=False):
    req = urllib.request.Request(url, headers=UA, method="HEAD" if head else "GET")
    for attempt in range(3):
        try:
            with urllib.request.urlopen(req, timeout=120) as r:
                return r.read() if not head else b""
        except urllib.error.HTTPError as e:
            if e.code == 404:
                return None
            if attempt == 2:
                raise
        except Exception:
            if attempt == 2:
                raise
        time.sleep(5 * (attempt + 1))


def text_of(pdf):
    from pypdf import PdfReader
    return "\n".join((p.extract_text() or "") for p in PdfReader(io.BytesIO(pdf)).pages)


DIVISION = re.compile(r"Division:\s*Question put\s*[—–-]\s*(.{0,600}?)(?=\n\s*(?:In division|AYES))", re.S)
SIDE = re.compile(r"(AYES|NOES),\s*(\d+):\s*(.*?)(?=\n\s*(?:NOES,|Pairs?:|Resolved|Question|Mr |Madam |Ms |Mrs |Dr |Hon\.|[A-Z]{4,}\b[^,\n]*\n)|\Z)", re.S)
GROUP = re.compile(r"([A-Za-z][A-Za-z ]{0,20}?),\s*(\d+)\s*[—–-]\s*(.*?)(?=\n\s*[A-Za-z][A-Za-z ]{0,20}?,\s*\d+\s*[—–-]|\Z)", re.S)
PAGE_HEADER = re.compile(r"^\s*\d{1,2} [A-Z][a-z]{2} \d{4} .* \d{3,5}\s*$|^\s*\d{3,5} .* \d{1,2} [A-Z][a-z]{2} \d{4}\s*$")


def clean(s):
    return re.sub(r"\s+", " ", s).strip()


def heading_before(text, at):
    """The debate a division belongs to: the last capitalised heading before it, and its stage line if any
    ("Second Reading", "Consideration in Detail")."""
    lines = text[:at].split("\n")
    for i in range(len(lines) - 1, -1, -1):
        line = lines[i].strip()
        if PAGE_HEADER.match(line) or len(line) < 4:
            continue
        letters = re.sub(r"[^A-Za-z]", "", line)
        if re.search(r"\.{5,}", line):
            continue
        if len(letters) >= 4 and letters.isupper() and not line.startswith(("AYES", "NOES")) and " " in line + " ":
            title = line
            j = i - 1   # headings can run over two lines
            while j >= 0 and re.sub(r"[^A-Za-z]", "", lines[j]).isupper() and len(re.sub(r"[^A-Za-z]", "", lines[j])) >= 3 \
                    and not PAGE_HEADER.match(lines[j]):
                title = lines[j].strip() + " " + title
                j -= 1
            stage = ""
            if i + 1 < len(lines):
                nxt = lines[i + 1].strip()
                if 0 < len(nxt.split()) <= 10 and nxt[:1].isupper() and not re.search(r"[:(—]", nxt) \
                        and not re.sub(r"[^A-Za-z]", "", nxt).isupper():
                    stage = nxt
            return clean(title), stage
    return "", ""


def names_in(block):
    block = re.split(r"\.?\s*Pairs?:", block)[0]   # pairs (members who agreed not to vote) aren't voters
    # The list ends with a full stop (not an initial's, as in "B. James"); page headers can follow it.
    block = re.split(r"(?<=[a-z’'])\.(?:\s|$)", block, maxsplit=1)[0]
    block = re.sub(r"\s+", " ", block).strip().rstrip(".")
    return [n.strip(" .") for n in re.split(r",\s*", block) if n.strip(" .")]


STAGES = re.compile(r"^(Introduction|First Reading|Second Reading|Consideration in Detail|Third Reading|Long Title|"
                    r"Report|Message from Council|Referral to [A-Za-z ]+|Declared Urgent|Resumed from [^\n]*)\s*$")


def stage_before(text, at, start):
    """The last stage heading between the debate's heading and the division."""
    for line in reversed(text[start:at].split("\n")):
        m = STAGES.match(line.strip())
        if m:
            return "" if line.strip().startswith("Resumed") else m.group(1)
    return ""


def parse_day(text, day):
    out = []
    # The table of contents at the front lists divisions too (with dot leaders and page numbers): skip it.
    body_start = 0
    for m in DIVISION.finditer(text):
        if re.search(r"\.{5,}", m.group(0)):
            body_start = m.end()
    lines_clean = lambda s: "\n".join(l for l in s.split("\n") if not PAGE_HEADER.match(l))
    n = 0
    for m in DIVISION.finditer(text, body_start):
        n += 1
        question = clean(lines_clean(m.group(1))).rstrip(".")
        title, stage = heading_before(text, m.start())
        title_at = text.rfind(title.split(" ")[0], 0, m.start()) if title else max(0, m.start() - 20000)
        stage = stage_before(text, m.start(), max(title_at, 0)) or stage
        sides = {}
        for s in SIDE.finditer(text, m.end(), m.end() + 6000):
            if s.group(1) in sides:
                break
            groups = [{"party": clean(g.group(1)), "count": int(g.group(2)), "names": names_in(g.group(3))}
                      for g in GROUP.finditer(s.group(3))]
            sides[s.group(1)] = {"count": int(s.group(2)), "groups": groups}
            if len(sides) == 2:
                break
        if len(sides) < 2:
            continue
        after = text[m.end():m.end() + 8000]
        r = re.search(r"Resolved in the (affirmative|negative)", after)
        out.append({"date": day.isoformat(), "number": n, "title": title, "stage": stage, "question": question,
                    "ayes": sides["AYES"], "noes": sides["NOES"],
                    "result": (r.group(1) if r else "")})
    return out


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    cache_f = OUT / "divisions.json"
    cache = json.loads(cache_f.read_text()) if cache_f.exists() else {"days": {}, "none": {}}
    now = datetime.now(timezone.utc)
    today = date.today()
    since = today - timedelta(days=LATEST_DAYS)
    d = since
    found = 0
    while d <= today:
        key = d.isoformat()
        if d.weekday() < 5:
            have = cache["days"].get(key)
            checked = cache["none"].get(key)
            recent = (today - d).days <= RECHECK_DAYS
            stale = checked and (now - datetime.fromisoformat(checked)).total_seconds() > RECHECK_HOURS * 3600
            if have and have.get("v") == VERSION:
                pass
            elif checked and not (recent and stale):
                pass
            else:
                pdf = fetch(record_url(d))
                if pdf is None:
                    cache["none"][key] = now.isoformat(timespec="seconds")
                else:
                    divs = parse_day(text_of(pdf), d)
                    cache["days"][key] = {"v": VERSION, "link": record_url(d), "divisions": divs}
                    cache["none"].pop(key, None)
                    bad = [x for x in divs for side in ("ayes", "noes")
                           if sum(len(g["names"]) for g in x[side]["groups"]) != x[side]["count"]]
                    print(f"{key}: {len(divs)} divisions" + (f" ({len(bad)} with a name count off)" if bad else ""), flush=True)
                    found += 1
                time.sleep(0.3)
        d += timedelta(days=1)
    cache["days"] = {k: v for k, v in cache["days"].items() if k >= since.isoformat()}
    cache["none"] = {k: v for k, v in cache["none"].items() if k >= since.isoformat()}
    cache_f.write_text(json.dumps(cache, separators=(",", ":"), sort_keys=True, ensure_ascii=False))
    total = sum(len(v["divisions"]) for v in cache["days"].values())
    print(f"{total} Queensland divisions over {len(cache['days'])} sitting days ({found} new)")


if __name__ == "__main__":
    try:
        main()
    except Exception as e:
        sys.exit(f"Queensland Parliament records unavailable ({e}); keeping the previous data.")

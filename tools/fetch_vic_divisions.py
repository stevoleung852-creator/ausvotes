#!/usr/bin/env python3
"""Download recorded votes (divisions) from the Parliament of Victoria's official minutes: the Legislative
Assembly's Votes and Proceedings (Word files) and the Legislative Council's Minutes of the Proceedings (PDF,
or Word where published). Both list every division with the name of each member who voted.

The papers come from the house-papers search behind parliament.vic.gov.au/parliamentary-activity/house-documents,
and members' parties and electorates from its members' search. Only current members are listed with a party,
so every member seen is kept in members.json and keeps their party after they leave.

Writes data-raw/vic/divisions.json and data-raw/vic/members.json. Each paper is downloaded once (again only
if the parliament replaces it, e.g. a proof with the final version).

    python3 -I tools/fetch_vic_divisions.py        (needs pypdf for the Council's PDFs)
"""
import html
import io
import json
import re
import sys
import time
import urllib.parse
import urllib.request
import zipfile
from datetime import date, datetime, timedelta
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "data-raw" / "vic"
SITE = "https://www.parliament.vic.gov.au"
UA = {"User-Agent": "VoteMap-data-builder/0.1 (AusVotes iOS app)"}
LATEST_DAYS = 183
MINUTES = "25"   # document-type id for Votes and Proceedings / Minutes of the Proceedings
VERSION = 4      # bump to re-parse every paper after changing the parser


def get(url, as_json=False):
    for attempt in range(3):
        try:
            with urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=90) as r:
                data = r.read()
            return json.loads(data) if as_json else data
        except Exception:
            if attempt == 2:
                raise
            time.sleep(5 * (attempt + 1))


def norm(name):
    """Name key that ignores apostrophe style, case and spacing ("Danny O’Brien" = "danny o'brien")."""
    n = name.replace("’", "'").replace("‘", "'")
    return re.sub(r"\s+", " ", n).strip().lower()


def parse_date(s):
    return datetime.strptime(s.strip(), "%d %B %Y").date()


# MARK: - Papers

def list_minutes(since):
    """Minutes papers since a date, newest first: (house, first day, last day, title, href)."""
    out, page = [], 1
    while True:
        q = urllib.parse.urlencode({"document-type": MINUTES, "sortType": "2", "page": page, "pageSize": 50})
        res = get(f"{SITE}/api/search/house-papers?{q}", as_json=True)["result"]
        hits = res.get("hits") or []
        older = False
        for h in hits:
            days = [parse_date(d) for d in re.split(r"\s+-\s+", h.get("meta") or "") if d.strip()]
            if not days:
                continue
            if days[-1] < since:
                older = True
                continue
            files = {b["suffix"]: b["href"] for b in h.get("buttons") or [] if b.get("href")}
            href = files.get("docx") or files.get("pdf") or files.get("doc")
            if not href or href.endswith(".doc"):
                continue
            house = "assembly" if "Assembly" in (h.get("category") or "") else "council"
            out.append((house, days[0], days[-1], h.get("title") or "", href, files.get("pdf") or href))
        if older or not hits or page * 50 >= res.get("totalMatching", 0):
            break
        page += 1
        time.sleep(0.5)
    return out


def paper_text(data, href):
    if href.lower().endswith(".docx"):
        xml = zipfile.ZipFile(io.BytesIO(data)).read("word/document.xml").decode("utf-8", "replace")
        xml = re.sub(r"<w:tab/>", " ", xml)
        paras = [html.unescape(re.sub(r"<[^>]+>", "", p)) for p in re.findall(r"<w:p[ >].*?</w:p>", xml, re.S)]
        return "\n".join(p for p in paras if p.strip())
    from pypdf import PdfReader
    return "\n".join((p.extract_text() or "") for p in PdfReader(io.BytesIO(data)).pages)


DAY_HEADING = re.compile(r"(?:^|\n)\s*(?:No\.? \d+ — )?(?:MONDAY|TUESDAY|WEDNESDAY|THURSDAY|FRIDAY|SATURDAY|SUNDAY|"
                         r"Monday|Tuesday|Wednesday|Thursday|Friday|Saturday|Sunday),?\s+(\d{1,2} [A-Za-z]+ \d{4})\s*(?=\n)")
ITEM_HEADING = re.compile(r"(?:^|\n)\s*\d{1,3}\s?([A-Z][A-Z0-9 ,’'()&\-–:/.\n]*?[A-Z0-9)])\s+—")
COMMITTED = re.compile(r"\n\s*([A-Z][A-Z0-9 ,’'()&\-–:/.\n]*?BILL \d{4})\s*\n\s*Committed ")
DIVIDED = re.compile(r"The (House|Council|Committee) divided")
COUNTS = re.compile(r"(?:AYES|Ayes),?\s*(\d+)\s*(.*?)(?:NOES|Noes),?\s*(\d+)\s*(.*?)"
                    r"(?=\n\s*(?:Question|Amendment|Motion|Bill|The (?:House|Council|Committee)|Clause|\d{1,3}\s?[A-Z]{2}|[A-Z][a-z]+ [A-Z][\w’'\-]+ (?:moved|declared))|\Z)", re.S)


# Page headers and footers that land in the middle of a list of names when it runs over a page.
PAGE_FURNITURE = re.compile(r"\d*\s*Legislative (?:Assembly|Council) of Victoria\s*\d*|"
                            r"(?:Votes and Proceedings|Minutes of the Proceedings)[^;]*?\d{4}\s*\d*|"
                            r"Committee of the Whole Council\s*\d*|PROOF", re.I)


def names(block):
    block = re.sub(r"\(Recorded by[^)]*\)", " ", block)
    block = PAGE_FURNITURE.sub(" ", block)
    block = re.sub(r"\s+", " ", block)
    out = []
    for n in re.split(r"[;,]", block):   # one paper separates names with commas
        n = n.strip(" .0123456789")
        if re.fullmatch(r"[A-Z][\w’'\-.]+(?: [\w’'\-.]+){1,4}", n):
            out.append(n)
    return out


def clean(s):
    return re.sub(r"\s+", " ", s).strip()


def parse_paper(text, first_day, house):
    """Every division in one paper, with the day it was on, the item it belongs to and the question put."""
    days = [(0, first_day)]
    for m in DAY_HEADING.finditer(text):
        try:
            d = parse_date(m.group(1))
        except ValueError:
            continue
        if d >= first_day:
            days.append((m.start(), d))
    headings = [(m.end(), clean(m.group(1))) for m in ITEM_HEADING.finditer(text)
                if re.search(r"[A-Z]{3}", m.group(1)) and not m.group(1).startswith(("AYES", "NOES"))]
    # The Council's Committee of the whole is printed as a supplement, each bill's name over "Committed <day>".
    headings += [(m.end(), clean(m.group(1))) for m in COMMITTED.finditer(text)]
    headings.sort()
    for m in re.finditer(r"\n\s*(?:Committed|Further considered)\s+[A-Z][a-z]+day,?\s+(\d{1,2} [A-Za-z]+ \d{4})", text):
        try:
            days.append((m.start(), parse_date(m.group(1))))
        except ValueError:
            pass
    days.sort(key=lambda x: x[0])
    out = []
    for m in DIVIDED.finditer(text):
        at = m.start()
        day = [d for pos, d in days if pos <= at][-1]
        head = [h for h in headings if h[0] <= at]
        start, title = head[-1] if head else (max(0, at - 1500), "")
        before = text[start:at]
        question = ""
        i = before.rfind("That ")
        if i >= 0:
            q = re.split(r"\s*\((?:[A-Z][\w’'\-]+ ?){1,4}\)\s*—|\s+—\s+(?:after debate, )?put|\.\s*\n|\n\s*Question\b",
                         before[i:], maxsplit=1)[0]
            question = clean(q).rstrip(".")[:700]
        mover = ""
        mm = list(re.finditer(r"\(((?:[A-Z][\w’'\-]+ ?){2,4})\)\s*—", before)) or \
            list(re.finditer(r"((?:[A-Z][\w’'\-]+ ){1,3}[A-Z][\w’'\-]+) moved,", before))
        if mm:
            mover = clean(mm[-1].group(1))
        c = COUNTS.search(text, m.end())
        if not c or c.start() - m.end() > 400:
            continue
        ayes, noes = names(c.group(2)), names(c.group(4))
        after = text[c.end():c.end() + 120]
        result = "agreed" if re.search(r"agreed to", after) else "defeated" if re.search(r"defeated|negatived", after) else ""
        out.append({"date": day.isoformat(), "house": house, "title": title, "question": question, "mover": mover,
                    "committee": m.group(1) == "Committee", "ayes": ayes, "noes": noes,
                    "ayeCount": int(c.group(1)), "noeCount": int(c.group(3)), "result": result})
    return out


# MARK: - Members

def current_members():
    found, page = {}, 1
    while True:
        q = urllib.parse.urlencode({"member-status": "current", "page": page, "pageSize": 100})
        res = get(f"{SITE}/api/search/members?{q}", as_json=True)["result"]
        for h in res.get("hits") or []:
            info = {m["title"]: (m.get("details") or [""])[0] for m in h.get("memberships") or []}
            found[norm(h["title"])] = {"name": h["title"], "electorate": info.get("Member for", ""),
                                       "house": "assembly" if "Assembly" in info.get("House", "") else "council",
                                       "party": info.get("Party", ""), "url": SITE + (h.get("url") or "")}
        if page * 100 >= res.get("totalMatching", 0):
            break
        page += 1
    return found


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    cache_f, members_f = OUT / "divisions.json", OUT / "members.json"
    cache = json.loads(cache_f.read_text()) if cache_f.exists() else {"papers": {}}
    members = json.loads(members_f.read_text()) if members_f.exists() else {}
    since = date.today() - timedelta(days=LATEST_DAYS)
    papers = list_minutes(since)
    keep = set()
    for house, first, last, title, href, pdf in papers:
        keep.add(href)
        have = cache["papers"].get(href)
        if have and have.get("v") == VERSION:
            continue
        try:
            divs = parse_paper(paper_text(get(SITE + href), href), first, house)
            cache["papers"][href] = {"v": VERSION, "house": house, "title": title, "first": first.isoformat(),
                                     "last": last.isoformat(), "link": SITE + pdf, "divisions": divs}
            bad = [d for d in divs if len(d["ayes"]) != d["ayeCount"] or len(d["noes"]) != d["noeCount"]]
            print(f"{first} {house} {title}: {len(divs)} divisions" + (f" ({len(bad)} with a name count off)" if bad else ""),
                  flush=True)
        except Exception as e:
            print(f"FAILED {title} ({href}): {e}", flush=True)
        time.sleep(0.5)
    cache["papers"] = {k: v for k, v in cache["papers"].items() if k in keep}
    try:
        for key, m in current_members().items():
            members[key] = {**members.get(key, {}), **m}
    except Exception as e:
        print("Members' search unavailable; keeping known members:", e)
    cache_f.write_text(json.dumps(cache, separators=(",", ":"), sort_keys=True, ensure_ascii=False))
    members_f.write_text(json.dumps(members, separators=(",", ":"), sort_keys=True, ensure_ascii=False))
    divs = [d for p in cache["papers"].values() for d in p["divisions"]]
    voters = {norm(n) for d in divs for n in d["ayes"] + d["noes"]}
    unknown = sorted(v for v in voters if v not in members)
    print(f"{len(divs)} Victorian divisions in {len(cache['papers'])} papers; {len(members)} members known"
          + (f"; no party for: {', '.join(unknown[:12])}" if unknown else ""))


if __name__ == "__main__":
    try:
        main()
    except Exception as e:
        sys.exit(f"Parliament of Victoria website unavailable ({e}); keeping the previous data.")

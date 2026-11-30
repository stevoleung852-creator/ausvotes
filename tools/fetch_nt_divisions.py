#!/usr/bin/env python3
"""Download recorded votes (divisions) from the NT Legislative Assembly's Minutes of Proceedings.

The Parliament's own website sits behind a bot check, so the minutes come from Territory Stories, the NT
Library's official archive, which keeps each sitting day's Minutes of Proceedings (search API at
territorystories.nt.gov.au/api/search, one PDF a page on its public file store). A division reads
"Question, that the amendment be agreed to, put and the Assembly divided: Ayes 15 Ms Boothby Mr Burgoyne ...
Noes 6 Mr Brown J Davis ..." then the result ("Motion passed.", "Question agreed to.", "negatived").

Writes data-raw/nt/divisions.json. Each day is downloaded once (again when its final minutes replace the draft).

    python3 -I tools/fetch_nt_divisions.py        (needs pypdf)
"""
import io
import json
import re
import sys
import time
import urllib.error
import urllib.request
from datetime import date, timedelta
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "data-raw" / "nt"
SEARCH = "https://territorystories.nt.gov.au/api/search"
FILES = "https://ntdl-territorystories.s3.amazonaws.com/ts/{}/{}/{}.pdf"
COLLECTION = "minutes of proceedings for 15th assembly 2024 -"
UA = {"User-Agent": "VoteMap-data-builder/0.1 (AusVotes iOS app)"}
LATEST_DAYS = 183
VERSION = 1                # bump to re-parse every record after changing the parser


def fetch(url, body=None):
    headers = dict(UA, **({"Content-Type": "application/json"} if body else {}))
    req = urllib.request.Request(url, data=json.dumps(body).encode() if body else None, headers=headers)
    for attempt in range(3):
        try:
            with urllib.request.urlopen(req, timeout=120) as r:
                return r.read()
        except urllib.error.HTTPError as e:
            if e.code in (403, 404):
                return None
            if attempt == 2:
                raise
        except Exception:
            if attempt == 2:
                raise
        time.sleep(5 * (attempt + 1))


def sitting_days():
    """{date: (record id, title)}, the newest version of each day's minutes."""
    raw = fetch(SEARCH, {"search": {"collection": [COLLECTION]}, "sort": "date_desc", "size": 400})
    out = {}
    for r in json.loads(raw)["results"]:
        d = r["end_date"][:10]
        if "Minutes of Proceedings" not in r.get("title", ""):
            continue
        if d not in out or (out[d][1].startswith("Draft") and not r["title"].startswith("Draft")):
            out[d] = (r["id"], r["title"])
    return out


def record_text(rid):
    from pypdf import PdfReader
    u = rid[2:] if rid.startswith("ts") else rid
    texts = []
    for i in range(80):
        b = fetch(FILES.format(u[-3:], u, i))
        if not b:
            break
        texts.append("\n".join((p.extract_text() or "") for p in PdfReader(io.BytesIO(b)).pages))
    return "\n".join(texts)


def clean(s):
    return re.sub(r"\s+", " ", s).strip()


HEADER = re.compile(r"^\s*MINUTES OF PROCEEDINGS:.*$\n?(?:^\s*\d{1,3}\s*$\n?)?", re.M)
ITEM = re.compile(r"^\s*(\d{1,3})\.\s+([A-Z][A-Z0-9 ,:;'’()\-–—&/.]{3,})\s*$", re.M)
NAME = re.compile(r"(?:(Mr|Mrs|Ms|Miss|Dr)\s*([A-Z][a-zA-Z'’\-]+)|\b([A-Z])\s+(Davis)\b)")
DIVISION = re.compile(r"the\s+(Assembly|Committee)\s+divided:")
QUESTION = re.compile(r"(?:Question,?\s*that|On the question that)\s+", re.I)


def names(block):
    out = []
    for m in NAME.finditer(block):
        out.append(f"{m.group(1)} {m.group(2)}" if m.group(1) else f"{m.group(3)} {m.group(4)}")
    return out


def parse_day(text, day):
    text = HEADER.sub("", text)
    heads = [(m.start(), clean(m.group(2))) for m in ITEM.finditer(text)]
    out, n = [], 0
    for m in DIVISION.finditer(text):
        # The question: from the last "Question, that" / "On the question that" before this division.
        back = text[max(0, m.start() - 1500):m.start()]
        last_put = back.rfind("Question put and the")
        qs = list(QUESTION.finditer(back))
        if qs and qs[-1].start() > last_put:
            q = clean(re.sub(r",?\s*(?:put and)?\s*(?:the\s*)?$", "", back[qs[-1].end():]))
        else:   # "Mrs Hersey moved that the Bill be now read a third time. Question put and the Assembly divided"
            mv = list(re.finditer(r"moved that\s+(.*?)\.\s*(?:\n|$)", back, re.S))
            q = clean(mv[-1].group(1)) if mv else ""
        tail = text[m.end():m.end() + 3000]
        a = re.search(r"Ayes\s+(\d+)", tail)
        no = re.search(r"Noes\s+(\d+)", tail)
        if not a or not no or no.start() < a.start():
            continue
        end = re.search(r"\n\s*(?:[A-Z][a-z]+(?:,\s*as amended,)?\s+(?:passed|negatived|agreed to)|Question\s+(?:agreed|negatived|passed)"
                        r"|Motion|Amendment|Clause|Bill|The\s|Mr\s\w+\s(?:moved|\()|\d{1,3}\.\s+[A-Z])", tail[no.end():])
        noes_block = tail[no.end():no.end() + (end.start() if end else 400)]
        noes_block = re.split(r"Pairs?:", noes_block)[0]   # paired members didn't vote
        ayes, noes = names(re.split(r"Pairs?:", tail[a.end():no.start()])[0]), names(noes_block)
        if len(ayes) != int(a.group(1)) or len(noes) != int(no.group(1)):
            continue   # couldn't read the names reliably
        after = tail[no.end():no.end() + 600]
        r = re.search(r"\b(passed|agreed to|negatived|not agreed to)\b", after)
        heading = next((h for s, h in reversed(heads) if s < m.start()), "")
        n += 1
        out.append({"date": day, "number": n, "title": heading, "question": ("That " + q) if q else "",
                    "committee": m.group(1) == "Committee", "ayes": ayes, "noes": noes,
                    "result": ("negative" if r and r.group(1) in ("negatived", "not agreed to") else "affirmative") if r else ""})
    return out


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    cache_f = OUT / "divisions.json"
    cache = json.loads(cache_f.read_text()) if cache_f.exists() else {"days": {}}
    since = (date.today() - timedelta(days=LATEST_DAYS)).isoformat()
    found = 0
    for d, (rid, title) in sorted(sitting_days().items()):
        if d < since:
            continue
        have = cache["days"].get(d)
        if have and have.get("v") == VERSION and have.get("id") == rid and have.get("title") == title:
            continue
        text = record_text(rid)
        if not text:
            continue
        divs = parse_day(text, d)
        if have and len(have.get("divisions", [])) > len(divs):
            # Final minutes are sometimes scanned pages whose names can't be told apart: keep what the draft gave.
            divs = have["divisions"]
        cache["days"][d] = {"v": VERSION, "id": rid, "title": title, "divisions": divs,
                            "link": f"https://territorystories.nt.gov.au/10070/{rid}"}
        print(f"{d}: {len(divs)} divisions" + (" (draft)" if title.startswith("Draft") else ""), flush=True)
        found += 1
    cache["days"] = {k: v for k, v in cache["days"].items() if k >= since}
    cache_f.write_text(json.dumps(cache, separators=(",", ":"), sort_keys=True, ensure_ascii=False))
    total = sum(len(v["divisions"]) for v in cache["days"].values())
    print(f"{total} NT divisions over {len(cache['days'])} sitting days ({found} new)")


if __name__ == "__main__":
    try:
        main()
    except Exception as e:
        sys.exit(f"NT Legislative Assembly records unavailable ({e}); keeping the previous data.")

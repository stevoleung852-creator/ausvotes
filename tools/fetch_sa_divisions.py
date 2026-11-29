#!/usr/bin/env python3
"""Download recorded votes (divisions) from the Parliament of South Australia's official minutes: the House of
Assembly's Votes and Proceedings and the Legislative Council's Minutes of the Proceedings (PDFs).

Both are listed by the parliament's document library service (dynamic-content-api.parliament.sa.gov.au, the
lists behind its "Votes and Proceedings" and "Minutes of the Proceedings" pages). Members' parties and
electorates come from its contact-details service (contact-details-api.parliament.sa.gov.au); only names,
parties and electorates are kept.

Writes data-raw/sa/divisions.json and data-raw/sa/members.json. Each paper is downloaded once.

    python3 -I tools/fetch_sa_divisions.py        (needs pypdf)
"""
import io
import json
import re
import sys
import time
import urllib.request
from datetime import date, datetime, timedelta
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "data-raw" / "sa"
DOCS = "https://dynamic-content-api.parliament.sa.gov.au/api"
MEMBERS = "https://contact-details-api.parliament.sa.gov.au/api"
UA = {"User-Agent": "VoteMap-data-builder/0.1 (AusVotes iOS app)"}
LATEST_DAYS = 183
LISTS = {"assembly": "7", "council": "2"}   # document library control ids (from its client-config.json)
VERSION = 7


def get(url, data=None):
    headers = dict(UA)
    if data is not None:
        headers["Content-Type"] = "application/json"
        data = json.dumps(data).encode()
    for attempt in range(3):
        try:
            with urllib.request.urlopen(urllib.request.Request(url, data=data, headers=headers), timeout=90) as r:
                return r.read()
        except Exception:
            if attempt == 2:
                raise
            time.sleep(5 * (attempt + 1))


def folder(ctrl, path):
    """One folder of the document library; an empty listing if the service hiccups (kept papers stay)."""
    for attempt in range(4):   # the service sometimes times out or answers with nothing
        try:
            return json.loads(get(f"{DOCS}/documentlibrary", {"controlId": ctrl, "folderRelativeUrl": path, "pageInfo": "",
                                                               "pageSize": 100, "sortFolders": "desc", "sortFiles": "desc"}))
        except Exception as e:
            if attempt == 3:
                print(f"Couldn't list {path or 'the top folder'} ({e})", flush=True)
            time.sleep(10)
    return {"failed": True}


def papers(ctrl, since):
    """Files in the newest parliament's folder (and its session folders), and the previous parliament's only
    when the newest one started after `since`."""
    out = []
    top = folder(ctrl, "")
    if top.get("failed"):
        return None
    for p in (top.get("folders") or [])[:2]:
        f = folder(ctrl, p["serverRelativeUrl"])
        if f.get("failed"):
            return None
        files = list(f.get("files") or [])
        for s in f.get("folders") or []:
            files += folder(ctrl, s["serverRelativeUrl"]).get("files") or []
        out += files
        start = re.search(r"\((20\d\d)", p["folderName"])
        if start and int(start.group(1)) < since.year or (start and int(start.group(1)) == since.year and since.month >= 6):
            break
        if not start:   # Council folders are just "Parliament 56": judge by its papers' dates
            dates = [d for d in (text_date("", x.get("title") or x["fileName"]) for x in files) if d]
            if dates and min(dates) <= since:
                break
    return out


MONTHS = "January|February|March|April|May|June|July|August|September|October|November|December"


def text_date(text, fallback):
    """The sitting day from the paper's heading ("WEDNESDAY 28 OCTOBER 2026"), else from its file name."""
    for src in (text[:3000], fallback):
        m = re.search(rf"(\d{{1,2}})\s+({MONTHS})\s+(20\d\d)", src, re.I)
        if m:
            return datetime.strptime(f"{m.group(1)} {m.group(2).title()} {m.group(3)}", "%d %B %Y").date()
    return None


def pdf_text(data):
    from pypdf import PdfReader
    return "\n".join((p.extract_text() or "") for p in PdfReader(io.BytesIO(data)).pages)


def clean(s):
    return re.sub(r"\s+", " ", s).strip()


# One member as printed in the Assembly's two-column lists: a title ("Mr", "Hon. Z L") or a bare initial, then a
# surname (with any lower-case particle, "van Holst").
NAME = re.compile(r"(?:Hon\.\s+(?:[A-Z]\.?\s+)+|(?:Mr|Mrs|Ms|Miss|Dr)\s+|\b[A-Z]\s+)"
                  r"(?:(?:van|de|von|di|da|le)\s+)*[A-Z][a-zA-Z’'\-]+(?:\s+\(Teller\))?")


def names_on(line):
    return [re.sub(r"\s*\(Teller\)", "", clean(n)) for n in NAME.findall(line)]


def question_before(chunk):
    i = chunk.rfind("That ")
    if i < 0:
        return ""
    q = re.split(r"\n\s*(?:Question put|Debate|House divided|Committee divided|Council divided)|\.\s*\n", chunk[i:])[0]
    return clean(q).rstrip(".")[:700]


SMALL = {"a", "an", "and", "as", "at", "by", "for", "from", "in", "into", "of", "on", "or", "re", "the", "to", "with", "after", "under"}


def looks_like_title(t):
    """A heading or bill name: every longer word capitalised ("Drought Loan Scheme – Motion re"), not running text
    ("Standing Orders be so far suspended as to enable the Bill"). A trailing stage ("– Motion to note",
    "– Second reading") isn't checked."""
    t = re.sub(r"\s+[–-]\s+(?:Motion|Second|Third|Committee|Consideration|Report|Referral)\b[^–]*$", "", t)
    words = re.findall(r"[A-Za-z’']+", t)
    return 2 <= len(words) <= 22 and all(w[0].isupper() or w.lower() in SMALL or len(w) <= 2 for w in words) \
        and not re.match(r"^(Ordered|Committee divided|House divided|Council divided|Question|Clause|Order of the Day)", t)


def bill_in(text):
    """The last properly named Bill mentioned ("the Employment Agents Bill")."""
    flat = clean(text)
    for m in reversed(list(re.finditer(r"\b(?:the|The)\s+([A-Z][^.;:–]{3,170}?\bBill)\b", flat))):
        name = m.group(1)
        # Trim running text before the name: keep from the last lower-case word onwards' next capital.
        parts = re.split(r"\b(?:the|that|this|to|enable)\s+(?=[A-Z])", name)
        name = parts[-1]
        if looks_like_title(name):
            return name
    return ""


def bill_line(segment):
    """The last bill named on a line of its own ("Local Government (...) Amendment Bill"), which may run over two
    lines."""
    lines = [l.strip() for l in segment.split("\n")]
    for i in range(len(lines) - 1, -1, -1):
        if re.search(r"\bBill\.?$", lines[i]):
            name = lines[i].rstrip(".")
            if i > 0 and lines[i - 1] and not lines[i - 1].endswith((".", ":")) and looks_like_title(lines[i - 1] + " " + name):
                name = lines[i - 1] + " " + name
            if looks_like_title(name):
                return clean(name)
    return ""


def title_before(chunk, house, question=""):
    if house == "assembly":
        numbered = list(re.finditer(r"\n[ \t]*\d{1,3}[ \t]+([A-Z][^\n]{3,120})\n", chunk))   # same line only (not a page number)
        if numbered:   # a bill named after the last numbered heading is what's being voted on
            named = bill_line(chunk[numbered[-1].end():])
            if named:
                return named
        heads = [clean(m.group(1)).rstrip(".") for m in numbered if not re.match(r"^\d", m.group(1))]
        generic = ("Meeting of the House", "Messages from the Legislative Council", "Message from the Legislative Council",
                   "Postponement of Business", "Suspension of Standing Orders", "Business of the House")
        heads = [h for h in heads if looks_like_title(h) and not h.lower().startswith(tuple(g.lower() for g in generic))]
        if heads:
            # Prefer the heading that shares most words with the question ("19th Report" over the 18th).
            qwords = set(re.findall(r"\w{3,}", question.lower()))
            best = max(range(len(heads)), key=lambda i: (len(qwords & set(re.findall(r"\w{3,}", heads[i].lower()))), i))
            if bill_in(question) and not qwords & set(re.findall(r"\w{4,}", heads[best].lower())):
                return bill_in(question)
            return heads[best]
    return bill_in(question) or bill_in(chunk[-2500:])


def parse_assembly(text, day):
    out = []
    for m in re.finditer(r"(House|Committee) divided \(No\.\s*(\d+)\):\s*Ayes,\s*(\d+)\s+Noes,\s*(\d+)", text):
        want_a, want_n = int(m.group(3)), int(m.group(4))
        end = re.search(r"So it (?:was resolved|passed) in the (affirmative|negative)", text[m.end():])
        block = text[m.end():m.end() + (end.start() if end else 4000)]
        ayes, noes = [], []
        for line in block.split("\n"):
            ns = names_on(line)
            if len(ns) >= 2:
                ayes.append(ns[0]); noes.append(ns[1])
            elif len(ns) == 1:
                (ayes if len(ayes) < want_a and (len(noes) >= want_n or want_a - len(ayes) >= want_n - len(noes)) else noes).append(ns[0])
        chunk = text[max(0, m.start() - 4000):m.start()]
        out.append({"date": day.isoformat(), "house": "assembly", "number": int(m.group(2)),
                    "committee": m.group(1) == "Committee", "title": title_before(chunk, "assembly", question_before(chunk)),
                    "question": question_before(chunk), "ayes": ayes, "noes": noes, "ayeCount": want_a,
                    "noeCount": want_n, "result": end.group(1) if end else ""})
    return out


def parse_council(text, day):
    out = []
    for n, m in enumerate(re.finditer(r"(Council|Committee) divided:", text), 1):
        after = text[m.end():m.end() + 5000]
        a = re.search(r"Ayes,\s*(\d+)", after)
        b = re.search(r"Noes,\s*(\d+)", after)
        if not a or not b:
            continue
        def take(start, count):
            got = []
            for line in after[start:].split("\n"):   # one member a line: "The Hon. M. El Dannawi (Teller)"
                line = clean(line)
                if line.startswith(("The Hon", "Hon.")):
                    got.append(re.sub(r"\s*\(Teller\)", "", line))
                if len(got) >= count:
                    break
            return got[:count]
        ayes, noes = take(a.end(), int(a.group(1))), take(b.end(), int(b.group(1)))
        res = re.search(r"resolved in the (affirmative|negative)", after)
        chunk = text[max(0, m.start() - 4000):m.start()]
        out.append({"date": day.isoformat(), "house": "council", "number": n, "committee": m.group(1) == "Committee",
                    "title": title_before(chunk, "council", question_before(chunk)), "question": question_before(chunk),
                    "ayes": ayes, "noes": noes, "ayeCount": int(a.group(1)), "noeCount": int(b.group(1)),
                    "result": res.group(1) if res else ""})
    return out


def members():
    out = {}
    for house, ep in (("assembly", "HAMembersDetails"), ("council", "LCMembersDetails")):
        for m in json.loads(get(f"{MEMBERS}/{ep}")).get("memberContacts", []):
            first = clean(m.get("preferredName") or m.get("firstName") or "")
            out[str(m["pmId"])] = {"first": first, "last": clean(m["lastName"]), "house": house,
                                   "party": clean(m.get("politicalPartyName") or ""),
                                   "electorate": clean(m.get("electorateName") or "")}
    return out


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    cache_f, members_f = OUT / "divisions.json", OUT / "members.json"
    cache = json.loads(cache_f.read_text()) if cache_f.exists() else {"papers": {}}
    since = date.today() - timedelta(days=LATEST_DAYS)
    keep, failed = set(), set()
    for house, ctrl in LISTS.items():
        listed = papers(ctrl, since)
        if listed is None:   # the library didn't answer: keep this house's saved papers as they are
            failed.add(house)
            continue
        for f in listed:
            guess = text_date("", f.get("title") or f["fileName"])
            if guess and guess < since - timedelta(days=400):   # file names occasionally have the wrong year
                continue
            keep.add(f["id"])
            have = cache["papers"].get(f["id"])
            if have and have.get("v") == VERSION:
                continue
            try:
                link = None
                for attempt in range(3):
                    try:
                        link = json.loads(get(f"{DOCS}/GetFileDownloadLink?controlId={ctrl}&fileId={f['id']}"))["downloadLink"]
                        break
                    except ValueError:
                        time.sleep(5)
                if not link:
                    raise ValueError("no download link")
                text = pdf_text(get(link))
                day = text_date(text, f.get("title") or f["fileName"])
                if not day:
                    continue
                divs = (parse_assembly if house == "assembly" else parse_council)(text, day)
                cache["papers"][f["id"]] = {"v": VERSION, "house": house, "date": day.isoformat(),
                                            "name": f.get("title") or f["fileName"], "divisions": divs}
                bad = [d for d in divs if len(d["ayes"]) != d["ayeCount"] or len(d["noes"]) != d["noeCount"]]
                print(f"{day} {house}: {len(divs)} divisions" + (f" ({len(bad)} with a name count off)" if bad else ""), flush=True)
            except Exception as e:
                print(f"FAILED {f['fileName']}: {e}", flush=True)
            time.sleep(0.3)
    # Older days are left out when building; papers of a house whose listing failed are kept.
    cache["papers"] = {k: v for k, v in cache["papers"].items() if k in keep or v["house"] in failed}
    try:
        members_f.write_text(json.dumps(members(), separators=(",", ":"), sort_keys=True, ensure_ascii=False))
    except Exception as e:
        print("Members' list unavailable; keeping the previous one:", e)
    cache_f.write_text(json.dumps(cache, separators=(",", ":"), sort_keys=True, ensure_ascii=False))
    total = sum(len(p["divisions"]) for p in cache["papers"].values())
    print(f"{total} South Australian divisions in {len(cache['papers'])} papers")


if __name__ == "__main__":
    try:
        main()
    except Exception as e:
        sys.exit(f"Parliament of South Australia records unavailable ({e}); keeping the previous data.")

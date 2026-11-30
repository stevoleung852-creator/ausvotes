#!/usr/bin/env python3
"""Download recorded votes (divisions) from the ACT Legislative Assembly's Hansard.

Each sitting day's Hansard is a PDF on hansard.act.gov.au, listed on
hansard/11th-assembly/<year>/debates(PDF).htm ("tP261029.pdf" is the edited proof, "P261029.pdf" the final
version). A division reads "Question put: That ... The Assembly voted— Ayes 12  Noes 10", then a table of full
names: the Ayes in the left-hand columns and the Noes in the right-hand ones, so the PDF is read with its layout
kept and each name goes to whichever side it sits under. Each vote's heading comes from the day's table of
contents (heading and page) and the page the vote is on.

Members and their parties come from the Assembly's current members page, with the party changes it lists
("Leanne Castley changed affiliation from Liberal to independent on 3 June 2026"), so each vote counts a member
under the party they were in that day.

Writes data-raw/act/divisions.json and data-raw/act/members.json. Each record is downloaded once (again when
its final version replaces the proof).

    python3 -I tools/fetch_act_divisions.py        (needs pypdf)
"""
import html
import io
import json
import re
import sys
import time
import urllib.error
import urllib.request
from datetime import date, datetime, timedelta
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "data-raw" / "act"
HANSARD = "https://www.hansard.act.gov.au/hansard/11th-assembly/{}/debates(PDF).htm"
MEMBERS = "https://www.parliament.act.gov.au/members/current"
UA = {"User-Agent": "VoteMap-data-builder/0.1 (AusVotes iOS app)"}
LATEST_DAYS = 183
VERSION = 4                # bump to re-parse every record after changing the parser


def fetch(url):
    req = urllib.request.Request(url, headers=UA)
    for attempt in range(3):
        try:
            with urllib.request.urlopen(req, timeout=120) as r:
                return r.read()
        except urllib.error.HTTPError as e:
            if e.code == 404:
                return None
            if attempt == 2:
                raise
        except Exception:
            if attempt == 2:
                raise
        time.sleep(5 * (attempt + 1))


def clean(s):
    return re.sub(r"\s+", " ", s).strip()


# ---- members

def members():
    page = fetch(MEMBERS)
    if not page:
        return None
    t = page.decode("utf-8", "replace")
    out = []
    for row in re.findall(r"<tr>(.*?)</tr>", t, re.S):
        cells = re.findall(r"<td[^>]*>(.*?)</td>", row, re.S)
        if len(cells) < 3 or "members/current/" not in cells[0]:
            continue
        name = clean(html.unescape(re.sub(r"<[^>]+>", " ", re.search(r"<a[^>]*>(.*?)</a>", cells[0], re.S).group(1))))
        name = re.sub(r"(?:\s+[A-Z]{2,4})+$", "", name)   # honours after the name ("Jeremy Hanson CSC")
        electorate = clean(html.unescape(re.sub(r"<[^>]+>", " ", cells[1])))
        party = clean(html.unescape(re.sub(r"<[^>]+>", " ", cells[2]))).replace("⬤", "").strip()
        out.append({"name": name, "electorate": electorate, "party": party})
    text = clean(html.unescape(re.sub(r"<[^>]+>", " ", t)))
    changes = []
    for m in re.finditer(r"([A-Z][\w’'\-]+(?: [A-Z][\w’'\-]+)+) changed affiliation from (\w+) to (\w+) on (\d{1,2} \w+ \d{4})", text):
        changes.append({"name": m.group(1), "from": m.group(2), "to": m.group(3),
                        "date": datetime.strptime(m.group(4), "%d %B %Y").date().isoformat()})
    return {"members": out, "changes": changes} if len(out) >= 20 else None


# ---- Hansard

def sitting_pdfs(year):
    """{date: url} for the year's sitting days, the final version where there is one."""
    page = fetch(HANSARD.format(year))
    if not page:
        return {}
    out = {}
    for url in sorted(set(re.findall(r'href="(https://www\.hansard\.act\.gov\.au/hansard/[^"]+/PDF/(t?)P(\d{6})\.pdf)"',
                                     page.decode("utf-8", "replace")))):
        link, proof, ymd = url
        d = f"20{ymd[:2]}-{ymd[2:4]}-{ymd[4:]}"
        if d not in out or not proof:   # the final version wins over the proof
            out[d] = link
    return out


def pages_of(pdf):
    from pypdf import PdfReader
    return [(p.extract_text(extraction_mode="layout") or "") for p in PdfReader(io.BytesIO(pdf)).pages]


def page_number(text):
    """The Hansard page number in the footer ("PROOF   P2230") or header."""
    lines = [l for l in text.split("\n") if l.strip()]
    for l in lines[-2:] + lines[:2]:
        m = re.search(r"\bP?(\d{1,5})\s*$", l.strip())
        if m and ("PROOF" in l or re.match(r"^\s*P?\d{1,5}\s*$", l.strip()) or "Legislative Assembly" in l):
            return int(m.group(1))
    return None


def contents(pages):
    """[(start page, heading)] from the table of contents at the front (top-level entries only)."""
    out, pending = [], ""
    for text in pages[:6]:
        for line in text.split("\n"):
            if not line.strip():
                continue
            indent = len(line) - len(line.lstrip())
            m = re.match(r"^(.*?)\s*\.{4,}\s*(\d{1,5})\s*$", line.strip())
            if m:
                head = clean((pending + " " + m.group(1)) if pending else m.group(1))
                pending = ""
                if indent < 8 and head and not head.endswith(":"):
                    out.append((int(m.group(2)), head))
            elif indent < 8 and "...." not in line and len(line.strip()) < 100 \
                    and not line.strip().endswith(":") and line.strip()[:1].isupper():
                pending = line.strip()   # a heading that wraps onto the next line
            else:
                pending = ""
    return out


def tidy_text(t):
    """Undo the PDF's run-together words: "MrBarr’s", "Braddock’samendment", "Mr\u202fMilligan’sproposed"."""
    t = clean(t.replace("\u202f", " ").replace("\u00a0", " "))
    t = re.sub(r"\b(Mr|Ms|Mrs|Miss|Dr)(?=[A-Z])", r"\1 ", t)
    t = re.sub(r"’s(?=[a-z])", "’s ", t)
    return t


def tidy_heading(h):
    h = re.sub(r"\(\s*([A-Z])\s+([a-z]+)", r"(\1\2", h)          # "( M otion" -> "(Motion"
    h = re.sub(r"\bBill(\d{4})", r"Bill \1", h)
    h = re.sub(r"\s+—\s*|\s*—\s+", "—", h)
    h = re.sub(r"(\w)- (\w)", r"\1-\2", h)                       # "Attorney- General"
    return tidy_text(h)


NAME_SPLIT = re.compile(r"\S+(?: \S+)*")   # names within a row are separated by two or more spaces


def parse_day(pages, day):
    toc = contents(pages)
    out, n = [], 0
    for pi, text in enumerate(pages):
        if pi < 2:
            continue   # contents pages
        lines = text.split("\n")
        pno = page_number(text)
        for li, line in enumerate(lines):
            if not re.search(r"The (Assembly|committee|Committee) voted", line):
                continue
            if any(re.search(r"voted", l) for l in lines[max(0, li - 3):li]):
                continue   # Hansard sometimes prints "The Assembly voted—" twice
            # The question: between "Question put:" and "The Assembly voted" (on this page or the one before).
            back = "\n".join(lines[max(0, li - 40):li])
            if pi > 0 and "Question put" not in back:
                back = pages[pi - 1] + "\n" + back
            at = back.rfind("Question put")
            q = tidy_text(re.sub(r"^Question put:?", "", back[at:]).strip()) if at >= 0 else ""
            q = re.sub(r"\s*PROOF\s+P?\d+|\s*\d{1,2} \w+ \d{4}\s+Legislative Assembly for the ACT|\s*Legislative Assembly for the ACT\s+\d{1,2} \w+ \d{4}", "", q).strip()
            q = re.sub(r"\s*(?:\d{1,2} \w+ \d{4}\s+)?Legislative Assembly for the ACT.*$", "", q)
            # The heading row ("Ayes 12   Noes 10" or "Ayes, 6   Noes, 15"), then the names, possibly over a page break.
            rest = lines[li + 1:] + (pages[pi + 1].split("\n") if pi + 1 < len(pages) else [])
            head_i = next((k for k, l in enumerate(rest[:8]) if re.search(r"Ayes[,:]?\s*\d+", l)), None)
            if head_i is None:
                continue
            head = rest[head_i]
            ac, nc = re.search(r"Ayes[,:]?\s*(\d+)", head), re.search(r"Noes[,:]?\s*(\d+)", head)
            if not ac:
                continue
            noes_line, k = head, head_i
            if not nc:   # "Ayes 12" and "Noes 10" on separate lines
                k = next((j for j in range(head_i + 1, head_i + 4) if re.search(r"Noes[,:]?\s*\d+", rest[j])), None)
                if k is None:
                    continue
                noes_line, nc = rest[k], re.search(r"Noes[,:]?\s*(\d+)", rest[k])
            # Each heading is centred over its two columns, so the boundary is halfway between them.
            ayes_x = head.index("Ayes")
            split_x = (ayes_x + len("Ayes") + noes_line.index("Noes")) / 2
            ayes, noes = [], []
            for row in rest[k + 1:k + 40]:
                s = row.strip()
                if re.search(r"Question resolved|negatived|agreed to\.", s):
                    break
                if not s or re.search(r"Legislative Assembly for the ACT|^PROOF|^P?\d{1,5}$", s):
                    continue
                for m in re.finditer(r"\S+(?: \S+)*", row):
                    name = m.group(0)
                    if not re.match(r"^[A-Z][\w’'\-]+(?: [A-Z][\w’'\-]+)+$", name):
                        continue
                    (ayes if m.start() < split_x else noes).append(name)
            if len(ayes) != int(ac.group(1)) or len(noes) != int(nc.group(1)):
                continue   # couldn't read the names reliably (or only the counts were recorded)
            after = "\n".join(rest[k + 1:k + 60])
            r = re.search(r"Question resolved in the (affirmative|negative)", after)
            heading = ""
            if pno and toc:
                before = [h for p, h in toc if p <= pno]
                heading = tidy_heading(before[-1]) if before else ""
            sm = re.match(r"That (M[rs]s?|Miss|Dr) ([A-Z][\w’'\-]+) be suspended", q)
            if sm:   # happens in the middle of whatever was being debated
                heading = f"Suspension of {sm.group(1)} {sm.group(2)}"
            n += 1
            out.append({"date": day, "number": n, "page": pno, "title": heading, "question": q,
                        "committee": "committee" in line.lower(),
                        "ayes": ayes, "noes": noes, "result": r.group(1) if r else ""})
    return out


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    cache_f = OUT / "divisions.json"
    cache = json.loads(cache_f.read_text()) if cache_f.exists() else {"days": {}}
    since = (date.today() - timedelta(days=LATEST_DAYS)).isoformat()
    pdfs = {}
    for y in sorted({date.today().year - 1, date.today().year}):
        pdfs.update(sitting_pdfs(y))
    found = 0
    for d, link in sorted(pdfs.items()):
        if d < since:
            continue
        have = cache["days"].get(d)
        if have and have.get("v") == VERSION and have.get("link") == link:
            continue
        pdf = fetch(link)
        if not pdf:
            continue
        divs = parse_day(pages_of(pdf), d)
        cache["days"][d] = {"v": VERSION, "link": link, "divisions": divs}
        print(f"{d}: {len(divs)} divisions" + (" (proof)" if "/tP" in link else ""), flush=True)
        found += 1
        time.sleep(0.3)
    cache["days"] = {k: v for k, v in cache["days"].items() if k >= since}
    cache_f.write_text(json.dumps(cache, separators=(",", ":"), sort_keys=True, ensure_ascii=False))
    m = members()
    if m:
        (OUT / "members.json").write_text(json.dumps(m, indent=1, ensure_ascii=False))
    total = sum(len(v["divisions"]) for v in cache["days"].values())
    print(f"{total} ACT divisions over {len(cache['days'])} sitting days ({found} new); "
          f"{len(m['members']) if m else 'no'} members")


if __name__ == "__main__":
    try:
        main()
    except Exception as e:
        sys.exit(f"ACT Legislative Assembly records unavailable ({e}); keeping the previous data.")

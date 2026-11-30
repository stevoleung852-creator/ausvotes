#!/usr/bin/env python3
"""Download recorded votes (divisions) from the Tasmanian House of Assembly's Votes and Proceedings.

Each sitting day has a page on parliament.tas.gov.au
(house-of-assembly/chamber-proceedings/proceedings/<year>/<month>/house-of-assembly-<day>-<month>) that links
that day's Votes and Proceedings PDF ("v58-191126.pdf"). Every division in it reads "The House divided." or
"The Committee divided.", then "AYES 16" and "NOES 14" with members named by title and surname, one a line
("Mr Abetz", "Ms Haddad (Teller)"), then pairs, then "It was resolved in the Affirmative." The question put comes
just before ("And the Question being put – That ...;").

Sitting days are found by asking for each weekday's page: a day without one is remembered and only recent ones
are asked about again (the Votes and Proceedings can appear a few days after the sitting).

Writes data-raw/tas/divisions.json. Each record is downloaded once.

    python3 -I tools/fetch_tas_divisions.py        (needs pypdf)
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
OUT = ROOT / "data-raw" / "tas"
SITE = "https://www.parliament.tas.gov.au"
UA = {"User-Agent": "VoteMap-data-builder/0.1 (AusVotes iOS app)"}
LATEST_DAYS = 183
RECHECK_DAYS = 14
RECHECK_HOURS = 6
VERSION = 4                # bump to re-parse every record after changing the parser
MONTHS = ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october",
          "november", "december"]


def day_url(d):
    m = MONTHS[d.month - 1]
    return f"{SITE}/house-of-assembly/chamber-proceedings/proceedings/{d.year}/{m}/house-of-assembly-{d.day}-{m}"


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


def text_of(pdf):
    from pypdf import PdfReader
    text = "\n".join((p.extract_text() or "") for p in PdfReader(io.BytesIO(pdf)).pages)
    return re.sub(r"[ \t]*UNCORRECTED PROOF[ \t]*", " ", text)


def clean(s):
    return re.sub(r"\s+", " ", s).strip()


VP_LINK = re.compile(r'href="(https://www\.parliament\.tas\.gov\.au/__data/assets/pdf_file/[^"]*/[vV]\d{1,3}[-_ ]?\d{6}[^"/]*\.pdf)"')
ITEM = re.compile(r"^\s*(\d{1,3})\s+(\S.*)$")
NAME = re.compile(r"^(?:Mr|Mrs|Ms|Miss|Dr|Prof|Professor|Hon\.?)\s+[A-Z][A-Za-z’'\-]+(?:\s+[A-Z][A-Za-z’'\-]+)?\s*(?:\(Teller\))?\s*$")
BILL = re.compile(r"((?:[A-Z][A-Za-z’'\-]*|and|of|the|for|to|in|on|\(\w+\))(?:\s+(?:[A-Z][A-Za-z’'\-]*|and|of|the|for|to|in|on|\([\w ]+\)))*\s+Bill\s+\d{4})(?:\s*\(No\.\s*(\d+)\))?")


def items(text):
    """Numbered entries ("13 BILL NO. 47. - The Order of the Day ..."), numbered 1, 2, 3 ... in order."""
    out, want, cur = [], 1, None
    for line in text.split("\n"):
        m = ITEM.match(line)
        if m and int(m.group(1)) == want:
            cur = {"n": want, "head": clean(m.group(2)), "lines": [m.group(2)]}
            out.append(cur)
            want += 1
        elif cur:
            cur["lines"].append(line)
    return out


def tidy_bill(name):
    """"the Legislative Council to the Firearms Amendment (X) Bill 2026" -> "Firearms Amendment (X) Bill 2026":
    keep what follows the last lower-case "the"/"to"/"of" outside brackets."""
    depth, cut = 0, 0
    words = name.split(" ")
    for i, w in enumerate(words):
        if depth == 0 and w in ("the", "to", "of", "for", "and") and i + 1 < len(words) and words[i + 1][:1].isupper() \
                and (w in ("the", "to") or i == 0):
            cut = i + 1
        depth += w.count("(") - w.count(")")
    name = " ".join(words[cut:])
    name = re.sub(r"^(?:House|Legislative Council|Council)\s+", "", name)
    return re.sub(r"^(?:That\s+)?(?:The\s+)", "", name)


def bill_names(text):
    """{bill number: "Firearms Amendment Bill 2026"} for every bill named with its number in this record."""
    return {int(m.group(2)): tidy_bill(clean(m.group(1))) for m in BILL.finditer(clean(text)) if m.group(2)}


def title_of(item, names):
    head = item["head"]
    m = re.match(r"BILL\s+NO\.?\s*(\d+)", head, re.I)
    if m:
        body = clean(" ".join(item["lines"]))
        b = BILL.search(body)
        if b and (not b.group(2) or int(b.group(2)) == int(m.group(1))):
            return tidy_bill(clean(b.group(1))), int(m.group(1))
        return names.get(int(m.group(1)), f"Bill No. {m.group(1)}"), int(m.group(1))
    # "MATTER OF PUBLIC IMPORTANCE: DROUGHT AND WATER SECURITY. – Mr Di ..." -> the leading capitalised words,
    # which can run onto the next line
    words = []
    for w in clean(" ".join(item["lines"][:3])).split(" "):
        if re.search(r"[a-z]", w):
            break
        words.append(w)
        if w.endswith(".") and len(w) > 2:
            break
    while words and (len(re.sub(r"[^A-Z]", "", words[-1])) <= 1 and not re.search(r"\d", words[-1])):
        words.pop()   # a stray "A" or dash before the sentence starts
    return " ".join(words).strip(" .–-,"), None


def names_after(lines, start, count):
    """The next `count` member names after line `start` (pairs come after them and are left out)."""
    out, i = [], start
    while i < len(lines) and len(out) < count:
        line = lines[i].strip()
        if line.startswith(("NOES", "AYES")) and out:
            break
        if NAME.match(line):
            out.append(re.sub(r"\s*\(Teller\)\s*$", "", line).strip())
        i += 1
    return out, i


def stage_of(question, context, committee):
    q = (question + " " + context).lower()
    if "amendment of the legislative council" in q or "amendments of the legislative council" in q:
        return "Council amendments"
    if committee:
        return "Committee of the whole"
    if "third time" in q:
        return "Third reading"
    if "second time" in question.lower() or "second reading" in context.lower():
        return "Second reading"
    return ""


MOVER = r"\((?:The\s+)?((?:Mr|Mrs|Ms|Miss|Dr|Prof|Premier|Deputy Premier|Treasurer|Minister|Leader)[^()]{0,80})\)"


def question_in(context):
    """The last question put in this part of the record, and who moved it."""
    q, mover = "", ""
    pats = [r"Question being (?:again )?put\s*[–—-]\s*(That .*?)(?:;|\.\s*\n|\n\s*(?:The (?:House|Committee) divided|It (?:was resolved|passed)))",
            r"Question being proposed\s*[–—-]?\s*(That .*?)(?=" + MOVER + r"|;|\n\s*A Debate)",
            r"(?:Motion being made|moved)\s*[–—-]?\s*(That .*?)(?=" + MOVER + r"|;|\n\s*A Debate)",
            r"Order of the Day being read for the (Second|Third) reading"]
    best = None
    for k, pat in enumerate(pats):
        for m in re.finditer(pat, context, re.S):
            if best is None or m.start() >= best[0].start():
                best = (m, k)
    if best:
        m, k = best
        if k == 3:
            q = f"That the Bill be now read a {m.group(1).lower()} time"
        else:
            q = clean(m.group(1))
            after = context[m.end():m.end() + 120]
            mm = re.match(r"\s*" + MOVER, after)
            if mm:
                mover = clean(mm.group(1))
    return q, mover


def parse_day(text, day):
    names = bill_names(text)
    out, n = [], 0
    bill_context = {}
    for item in items(text):
        lines = item["lines"]
        title, bill_no = title_of(item, names)
        for i, line in enumerate(lines):
            m = re.search(r"The (House|Committee) divided", line)
            if not m:
                continue
            committee = m.group(1) == "Committee"
            before = "\n".join(lines[:i])
            # A bill's (or motion's) entry often carries on from an earlier one that day ("BILL NO. 58. – And the Question
            # being put;"), so look back through its earlier entries too.
            topic = bill_no or title
            context = bill_context.get(topic, "") + "\n" + before
            if committee:   # only what was put in committee, not the second reading before it
                k = max(context.rfind("resolved itself into"), context.rfind("into a Committee"), context.rfind("in Committee"))
                context = context[k:] if k >= 0 else context[-1500:]
            q, mover = question_in(context)
            if committee and q.startswith("That the Bill be now read"):
                q, mover = "", ""
            j = i + 1
            sides = {}
            while j < len(lines) and len(sides) < 2:
                s = re.match(r"^\s*(AYES|NOES)\s+(\d+)\s*$", lines[j])
                if s:
                    got, j = names_after(lines, j + 1, int(s.group(2)))
                    sides[s.group(1)] = {"count": int(s.group(2)), "names": got}
                    continue
                if re.search(r"divided|resolved", lines[j]) and j > i + 1 and not sides:
                    break
                j += 1
            if len(sides) < 2:
                continue
            after = "\n".join(lines[j:j + 60])
            r = re.search(r"(?:resolved|passed) in (?:the )?(Affirmative|Negative)", after, re.I)
            n += 1
            out.append({"date": day.isoformat(), "number": n, "item": item["n"], "title": title, "bill": bill_no,
                        "stage": stage_of(q, clean(context)[-800:], committee), "committee": committee,
                        "question": q, "mover": mover, "ayes": sides["AYES"], "noes": sides["NOES"],
                        "result": r.group(1).lower() if r else ""})
        topic = bill_no or title
        if topic:
            bill_context[topic] = bill_context.get(topic, "") + "\n" + "\n".join(lines)
    return out


BILLS_PAGES = [f"{SITE}/bills"] + [f"{SITE}/bills/bills-introduced-into-parliament-{y}" for y in (date.today().year - 1, date.today().year)]


def bill_list():
    """{"2026": {"45": "Conversion Practices Prohibition Bill 2026"}} from the Parliament's bills pages."""
    out = {}
    for url in BILLS_PAGES:
        try:
            page = fetch(url)
        except Exception:
            continue
        if not page:
            continue
        txt = re.sub(r"<[^>]+>", " ", page.decode("utf-8", "replace"))
        for m in re.finditer(r"([A-Z][^<>()\n]{3,160}?(?:\([^()]{1,80}\)[^<>()\n]{0,80}?)?\bBill\s+\d{4})\s*\((\d+)\s+of\s+(\d{4})\)", txt):
            out.setdefault(m.group(3), {})[m.group(2)] = clean(m.group(1)).replace("( ", "(").replace("  ", " ")
    return out


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    cache_f = OUT / "divisions.json"
    cache = json.loads(cache_f.read_text()) if cache_f.exists() else {"days": {}, "none": {}}
    now = datetime.now(timezone.utc)
    today = date.today()
    since = today - timedelta(days=LATEST_DAYS)
    d, found = since, 0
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
                page = fetch(day_url(d))
                link = None
                if page:
                    m = VP_LINK.search(page.decode("utf-8", "replace"))
                    link = m.group(1).replace(" ", "%20") if m else None
                pdf = fetch(link) if link else None
                if not pdf:
                    cache["none"][key] = now.isoformat(timespec="seconds")
                    if page and recent:
                        print(f"{key}: sitting day, Votes and Proceedings not published yet")
                else:
                    text = text_of(pdf)
                    divs = parse_day(text, d)
                    cache["days"][key] = {"v": VERSION, "link": link, "page": day_url(d), "divisions": divs,
                                          "bills": {str(k): v for k, v in bill_names(text).items()}}
                    cache["none"].pop(key, None)
                    bad = [x for x in divs for side in ("ayes", "noes") if len(x[side]["names"]) != x[side]["count"]]
                    print(f"{key}: {len(divs)} divisions" + (f" ({len(bad)} with a name count off)" if bad else ""), flush=True)
                    found += 1
                time.sleep(0.3)
        d += timedelta(days=1)
    listed = bill_list()
    if listed:
        cache["billList"] = listed
    cache["days"] = {k: v for k, v in cache["days"].items() if k >= since.isoformat()}
    cache["none"] = {k: v for k, v in cache["none"].items() if k >= since.isoformat()}
    cache_f.write_text(json.dumps(cache, separators=(",", ":"), sort_keys=True, ensure_ascii=False))
    total = sum(len(v["divisions"]) for v in cache["days"].values())
    print(f"{total} Tasmanian divisions over {len(cache['days'])} sitting days ({found} new)")


if __name__ == "__main__":
    try:
        main()
    except Exception as e:
        sys.exit(f"Tasmanian Parliament records unavailable ({e}); keeping the previous data.")

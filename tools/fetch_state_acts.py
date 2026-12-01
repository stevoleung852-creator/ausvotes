#!/usr/bin/env python3
"""Download recent state and territory Acts, with the day each became law, from the official registers.

For every state and territory, lists the Acts assented to (or, in the ACT, notified) since FIRST_DAY, so the
app can say "became law on ..." against votes on a state bill. Writes data-raw/legislation/state_acts.json:

    {"nsw": [{"name": "... Act 2026", "assent": "2026-11-25", "url": "https://..."}, ...], "vic": [...], ...,
     "_fetched": "<ISO timestamp>", "_sources": {"nsw": "<where the list came from>", ...}}

Each list is newest first. VIC entries also carry "bill" (the bill's title). An entry may carry "approx": true when the register gave no assent date and the
date is the nearest official stand-in (see that state's _sources note).

Each state is fetched separately; if one fails, its list from the previous run is kept and the others still
update. Standard library only (it runs in GitHub Actions).

    python3 -I tools/fetch_state_acts.py
"""
import html
import json
import re
import sys
import time
import traceback
import urllib.parse
import urllib.request
from datetime import date, datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "data-raw" / "legislation" / "state_acts.json"
UA = "VoteMap-data-builder/0.1 (AusVotes iOS app)"
FIRST_DAY = "2025-01-01"
FIRST_YEAR = int(FIRST_DAY[:4])
STATES = ["nsw", "vic", "qld", "sa", "tas", "act", "nt"]
DELAY = 0.4   # seconds between requests to the same register
MONTHS = {m: i for i, m in enumerate(["january", "february", "march", "april", "may", "june", "july", "august",
                                      "september", "october", "november", "december"], 1)}


# ---------------------------------------------------------------------------------------------- helpers

def fetch(url, data=None, headers=None, limit=None, tries=4):
    """GET (or POST `data`) a URL, retrying with backoff. Returns bytes (only the first `limit` bytes if set).
    A 403/challenge page is not retried: that's the site saying no, and we don't try to get round it."""
    h = {"User-Agent": UA, "Accept": "*/*"}
    h.update(headers or {})
    for attempt in range(tries):
        try:
            req = urllib.request.Request(url, data=data, headers=h)
            with urllib.request.urlopen(req, timeout=90) as r:
                body = r.read(limit) if limit else r.read()
            time.sleep(DELAY)
            return body
        except urllib.error.HTTPError as e:
            if e.code in (401, 403, 404) or attempt == tries - 1:
                raise
            err = e
        except Exception as e:
            if attempt == tries - 1:
                raise
            err = e
        print(f"    retrying {url[:90]} after {err}", flush=True)
        time.sleep(5 * (attempt + 1) ** 2)


def fetch_text(url, **kw):
    return fetch(url, **kw).decode("utf-8", "replace")


def fetch_json(url, body=None, **kw):
    data = json.dumps(body).encode() if body is not None else None
    hdr = {"Accept": "application/json"}
    if data is not None:
        hdr["Content-Type"] = "application/json"
    for attempt in range(3):   # a busy site sometimes answers with an HTML holding page instead of JSON
        body = fetch(url, data=data, headers=hdr, **kw)
        try:
            return json.loads(body)
        except ValueError:
            if attempt == 2:
                raise ValueError(f"not JSON from {url[:90]}: {body[:80]!r}")
            print(f"    non-JSON reply from {url[:90]}; waiting and retrying", flush=True)
            time.sleep(30 * (attempt + 1))


def clean(s):
    """HTML fragment -> plain single-spaced text."""
    s = re.sub(r"<[^>]+>", " ", s or "")
    return re.sub(r"\s+", " ", html.unescape(s)).strip()


def dmy(d, m, y):
    """Day, month (number or name), year -> 'YYYY-MM-DD', or '' if it isn't a real date."""
    try:
        m = int(m) if str(m).isdigit() else MONTHS[str(m).lower()]
        return date(int(y), m, int(d)).isoformat()
    except (KeyError, ValueError):
        return ""


def bill_to_act(name):
    """'X Amendment Bill 2026' -> 'X Amendment Act 2026' (replaces the last word 'Bill')."""
    parts = re.split(r"\bBill\b", name)
    return "Act".join(["Bill".join(parts[:-1]), parts[-1]]) if len(parts) > 1 else name


def today():
    return date.today().isoformat()


def in_range(day):
    return bool(day) and FIRST_DAY <= day <= today()


def finish(rows):
    """Keep Acts in range, drop duplicates, newest first (then highest Act number first)."""
    seen, out = set(), []
    for r in sorted(rows, key=lambda r: (r["assent"], r.get("_n", 0), r["name"]), reverse=True):
        if not in_range(r["assent"]) or r["name"] in seen:
            continue
        seen.add(r["name"])
        out.append({k: v for k, v in r.items() if not k.startswith("_")})
    return out


def previous_by_url(prev):
    """url -> assent date from last run's list, so Acts already dated aren't fetched again."""
    return {r["url"]: r["assent"] for r in prev if r.get("url") and r.get("assent") and not r.get("approx")}


# ---------------------------------------------------------------------------------------------- NSW

NSW_API = "https://api.parliament.nsw.gov.au/api/hansard/search"


def nsw(prev):
    """legislation.nsw.gov.au and parliament.nsw.gov.au both sit behind a Cloudflare browser challenge that
    refuses plain HTTP clients, and we don't try to get past it. The Parliament's public Hansard API (documented
    at data.nsw.gov.au) is open, and each sitting day's table of contents has an "Assent" item listing the bills
    whose assent the Speaker / President reported that day. So for NSW: name = the bill's name with "Bill" ->
    "Act" (NSW's naming rule), assent = the first day its assent was reported to either House, flagged approx
    (the real assent is on or a few days before that; after a long recess it can be weeks earlier)."""
    seen = {}   # act name -> (date reported, fragment id)
    for year in range(FIRST_YEAR, date.today().year + 1):
        days = fetch_json(f"{NSW_API}/year/{year}")
        for day in days:
            if not in_range(day["date"]):
                continue
            for ev in day.get("Events", []):
                toc = fetch_text(f"{NSW_API}/daily/tableofcontents/{ev['TocDocId']}")
                for attrs, topic in re.findall(r"<topic\b([^>]*)>(.*?)</topic>", toc, re.S):
                    subs = re.findall(r"<subproceedinginfo>\s*<text[^>]*>(.*?)</text>", topic, re.S)
                    if not any(re.fullmatch(r"Assent( to Bills)?", clean(s), re.I) for s in subs):
                        continue
                    uid = re.search(r'uid="([^"]+)"', attrs)
                    for bill in re.findall(r'<text[^>]*type="Bill"[^>]*>(.*?)</text>', topic, re.S):
                        name = bill_to_act(clean(bill))
                        if name not in seen or day["date"] < seen[name][0]:
                            seen[name] = (day["date"], uid.group(1) if uid else ev["TocDocId"])
            print(f"  nsw: {day['date']} ({len(seen)} Acts so far)", flush=True)
    rows = [{"name": n, "assent": d, "approx": True,
             "url": f"{NSW_API}/daily/fragment/html/{frag}"} for n, (d, frag) in seen.items()]
    return finish(rows), ("Parliament of NSW Hansard API (api.parliament.nsw.gov.au/api/hansard), 'Assent' items "
                          "in each sitting day's table of contents. APPROXIMATE: 'assent' is the first day assent "
                          "was REPORTED to either House (true assent is on or before it, by days, or weeks after a "
                          "recess); 'name' is the bill name with Bill->Act. legislation.nsw.gov.au and "
                          "parliament.nsw.gov.au return a Cloudflare challenge (403) to scripts, so the register "
                          "itself could not be used.")


# ---------------------------------------------------------------------------------------------- VIC

VIC_ES = ("https://www.legislation.vic.gov.au/api/tide/elasticsearch/"
          "content-legislation-vic-gov-au__production__sapi_node/_search")


def vic(prev):
    """The register's own search index (the one its 'Acts as made' page queries). Acts as made give the exact
    title and number; the matching bill record gives 'Royal Assent given dd/mm/yyyy' and 'Act Number n/yyyy'."""
    years = [str(y) for y in range(FIRST_YEAR, date.today().year + 1)]
    acts = fetch_json(VIC_ES, {"size": 1000, "_source": ["title", "field_act_sr_number", "legislation_year",
                                                          "url", "field_act_sr_published_date"],
                               "query": {"bool": {"filter": [{"terms": {"type": ["act_as_made"]}},
                                                             {"terms": {"field_node_site": [6]}},
                                                             {"terms": {"legislation_year": years}}]}}})
    bills = fetch_json(VIC_ES, {"size": 1000, "_source": ["title", "rendered_item"],
                                "query": {"bool": {"filter": [
                                    {"terms": {"type": ["bill"]}},
                                    {"terms": {"field_bill_status": ["passed_assented_to"]}},
                                    {"terms": {"legislation_year": [str(FIRST_YEAR - 1)] + years}}]}}})
    assent = {}   # (number, year) -> date
    for h in bills["hits"]["hits"]:
        text = " ".join(h["_source"].get("rendered_item") or [])
        a = re.search(r"Royal Assent given (\d{1,2})/(\d{1,2})/(\d{4})", text)
        n = re.search(r"Act Number (\d+)/(\d{4})", text)
        if a and n:
            assent[(int(n.group(1)), n.group(2))] = (dmy(a.group(1), a.group(2), a.group(3)),
                                                     clean((h["_source"].get("title") or [""])[0]))
    rows = []
    for h in acts["hits"]["hits"]:
        s = h["_source"]
        num, yr = int((s.get("field_act_sr_number") or [0])[0]), (s.get("legislation_year") or [""])[0]
        url = "https://www.legislation.vic.gov.au" + re.sub(r"^/site-\d+", "", (s.get("url") or [""])[0])
        day, bill = assent.get((num, yr), ("", ""))
        row = {"name": clean(s["title"][0]), "assent": day, "url": url, "_n": num}
        if bill:   # Victorian bills are often renamed on the way through; keep the bill's name for matching
            row["bill"] = bill
        if not row["assent"]:   # bill record not found: fall back to the date the Act was published
            pub = (s.get("field_act_sr_published_date") or [""])[0][:10]
            row.update(assent=pub, approx=True)
        rows.append(row)
    rows = finish(rows)
    n_approx = sum(1 for r in rows if r.get("approx"))
    return rows, ("legislation.vic.gov.au search index (Acts as made + bill records, POST "
                  f"{VIC_ES}). 'assent' = 'Royal Assent given' on the bill record; 'bill' = that bill's "
                  "title (it can differ from the Act's when the bill was renamed by amendment)"
                  + (f"; {n_approx} Act(s) without a bill record use the as-made publication date (approx)."
                     if n_approx else "."))


# ---------------------------------------------------------------------------------------------- QLD

def qld(prev):
    """The register's browse data source (what its 'Acts as passed' page loads), then each Act's XML header,
    which carries assent.date (only the first few KB are read). The site's bot screen (Imperva) starts
    answering with a challenge page after a burst of requests, so: both year lists are read first, XML
    headers are fetched slowly, dates already known from the last run are reused, and once a challenge
    appears we stop and use the publication date (QLD publishes Acts on the day of assent) marked approx."""
    base = "https://www.legislation.qld.gov.au"
    known = previous_by_url(prev)
    listed, notes = [], []
    for year in range(FIRST_YEAR, date.today().year + 1):
        q = urllib.parse.urlencode({"ds": "OQPC-BrowseDataSource", "start": 1, "count": 500,
                                    "sortField": "no", "sortDirection": "desc", "subset": "browse",
                                    "expression": f"PrintType=act.new AND Year={year}?"})
        try:
            listed += fetch_json(f"{base}/projectdata?{q}").get("data", [])
        except Exception as e:   # keep last run's Acts for this year
            notes.append(f"{year} list unavailable ({e.__class__.__name__}), kept previous entries")
            listed += [{"_keep": r} for r in prev if re.search(rf"/act-{year}-", r.get("url", ""))]
        time.sleep(2)
    rows, blocked = [], False
    for r in listed:
        if "_keep" in r:
            rows.append(dict(r["_keep"]))
            continue
        id_ = r["id"]["__value__"]
        url = f"{base}/view/html/asmade/{id_}"
        row = {"name": clean(r["title"]["__value__"]), "url": url, "_n": int(r["no"]["__value__"] or 0)}
        if url in known:
            row["assent"] = known[url]
        else:
            m = None
            if not blocked:
                time.sleep(2)
                try:
                    head = fetch(f"{base}/view/xml/asmade/{id_}", limit=8000).decode("utf-8", "replace")
                    m = re.search(r'assent\.date="(\d{4}-\d{2}-\d{2})', head)
                    blocked = not m and "<act " not in head
                except Exception:
                    blocked = True
            if m:
                row["assent"] = m.group(1)
            else:
                row.update(assent=(r.get("publication.date") or "")[:10], approx=True)
        rows.append(row)
    rows = finish(rows)
    n_approx = sum(1 for r in rows if r.get("approx"))
    print(f"  qld: {len(rows)} Acts, {n_approx} with publication date only", flush=True)
    return rows, (f"{base}/projectdata (ds=OQPC-BrowseDataSource, PrintType=act.new) for the list; "
                  "'assent' = assent.date in each Act's XML (/view/xml/asmade/<id>)"
                  + (f"; {n_approx} use the publication date (approx; site throttled the XML fetches, "
                     "will be filled in on later runs)" if n_approx else "")
                  + ("; " + "; ".join(notes) if notes else "") + ".")


# ---------------------------------------------------------------------------------------------- SA

def sa(prev):
    """The register's 'Acts as made by year' listing, then each Act's RTF, whose footer says
    'No n of yyyy assented to d.m.yyyy'. (The site's JSON search endpoint returns 403 to scripts.)"""
    base = "https://www.legislation.sa.gov.au"
    known = previous_by_url(prev)
    rows = []
    for year in range(FIRST_YEAR, date.today().year + 1):
        page = fetch_text(f"{base}/legislation/acts/as-made-by-year?collection=sagov~sp-legsa-search"
                          f"&meta_resourceClass=act&meta_resourceVersionType=as_made"
                          f"&f.year%7CresourceYear={year}&num_ranks=1000")
        for m in re.finditer(r'<tr>\s*<td>\s*<a[^>]*title="(https://www\.legislation\.sa\.gov\.au/lz\?path=[^"]+)"'
                             r'[^>]*>(.*?)</a>\s*</td>\s*<td>\s*(\d{4})-(\d+)', page, re.S):
            url, name, num = html.unescape(m.group(1)), clean(m.group(2)), int(m.group(4))
            row = {"name": name, "url": url, "_n": num, "assent": known.get(url, "")}
            if not row["assent"]:
                row["assent"] = sa_assent(base, url, m.group(3), num)
            rows.append(row)
        print(f"  sa: {year} done ({len(rows)} Acts)", flush=True)
    missing = [r["name"] for r in rows if not r["assent"]]
    return finish(rows), (f"{base}/legislation/acts/as-made-by-year (listing) + each Act's as-enacted RTF "
                          "('No n of yyyy assented to d.m.yyyy')"
                          + (f"; {len(missing)} Act(s) skipped, no assent date found." if missing else "."))


def sa_assent(base, url, year, num):
    """Find the Act's RTF link on its page and read the assent date from the RTF text."""
    try:
        page = fetch_text(url)
        rtf = re.search(r'href="([^"]+\.un\.rtf)"', page) or re.search(r'href="([^"]+\.rtf)"', page)
        if not rtf:
            return ""
        raw = fetch(urllib.parse.urljoin(base, html.unescape(rtf.group(1))), limit=400000).decode("latin-1")
        text = re.sub(r"\\[a-z]+-?\d* ?|[{}]", "", raw)   # strip RTF control words and groups
        text = re.sub(r"\s+", " ", text)
        m = (re.search(rf"No\.? ?{num} of {year},? assented to (\d{{1,2}})\.(\d{{1,2}})\.(\d{{4}})", text, re.I)
             or re.search(r"assented to (\d{1,2})\.(\d{1,2})\.(\d{4})", text, re.I))
        if m:
            return dmy(*m.groups())
        m = re.search(r"\[Assented to (\d{1,2}) ([A-Za-z]+) (\d{4})\]", text)
        return dmy(*m.groups()) if m else ""
    except Exception as e:
        print(f"    sa: no assent date for {url}: {e}", flush=True)
        return ""


# ---------------------------------------------------------------------------------------------- TAS

def tas(prev):
    """The register's browse data source (what its 'Acts as made' page loads); it includes assent.date."""
    base = "https://www.legislation.tas.gov.au"
    rows = []
    for year in range(FIRST_YEAR, date.today().year + 1):
        q = urllib.parse.urlencode({"ds": "EnAct-BrowseDataSource", "start": 1, "count": 500,
                                    "sortField": "no", "sortDirection": "desc", "subset": "browse",
                                    "expression": f"PrintType=act.new AND Year={year}?"})
        for r in fetch_json(f"{base}/projectdata?{q}").get("data", []):
            rows.append({"name": clean(r["title"]["__value__"]),
                         "assent": (r.get("assent.date") or "")[:10],
                         "url": f"{base}/view/html/asmade/{r['id']['__value__']}",
                         "_n": int(r["no"]["__value__"] or 0)})
    return finish(rows), (f"{base}/projectdata (ds=EnAct-BrowseDataSource, PrintType=act.new); "
                          "'assent' = the register's assent.date.")


# ---------------------------------------------------------------------------------------------- ACT

def act(prev):
    """The register's Notifications browse page for Acts, by year. The ACT register records the day each Act
    was NOTIFIED (published), which is how ACT Acts are made; it doesn't list a separate assent date."""
    base = "https://www.legislation.act.gov.au"
    rows = []
    for year in range(FIRST_YEAR, date.today().year + 1):
        page = fetch_text(f"{base}/Notifications?category=cAct&year={year}")
        for m in re.finditer(r'<tr class="a">\s*<td data-order="\d+">\s*<a href="(/a/(\d{4})-(\d+)/?)">.*?</a>'
                             r'\s*</td>\s*<td>(.*?)</td>\s*<td data-order="[^"]*">\s*(\d{1,2}) ([A-Za-z]+) (\d{4})',
                             page, re.S):
            rows.append({"name": clean(m.group(4)), "assent": dmy(m.group(5), m.group(6), m.group(7)),
                         "url": base + m.group(1), "_n": int(m.group(3))})
    return finish(rows), (f"{base}/Notifications?category=cAct&year=<year>. 'assent' = the register's "
                          "'Date notified' (ACT Acts are notified on the register after assent; no separate "
                          "assent date is listed).")


# ---------------------------------------------------------------------------------------------- NT

def nt(prev):
    """The register's 'Acts by year' page, which has an 'Assented to' column for every year."""
    base = "https://legislation.nt.gov.au"
    page = fetch_text(f"{base}/en/LegislationPortal/Acts/By-Year")
    rows = []
    for year in range(FIRST_YEAR, date.today().year + 1):
        start = page.find(f'id="header_{year}"')
        if start < 0:
            continue
        end = page.find('id="header_', start + 20)
        panel = page[start:end if end > 0 else len(page)]
        for m in re.finditer(r"<td>(\d+)</td>\s*<td><a href=\"([^\"]+)\"[^>]*>(.*?)</a></td>\s*"
                             r"<td>(\d{1,2})/(\d{1,2})/(\d{4})</td>", panel, re.S):
            href = html.unescape(html.unescape(m.group(2))).replace("~/", "/~/", 1)
            rows.append({"name": clean(m.group(3)), "assent": dmy(m.group(4), m.group(5), m.group(6)),
                         "url": urllib.parse.urljoin(base, href), "_n": int(m.group(1))})
    return finish(rows), (f"{base}/en/LegislationPortal/Acts/By-Year; 'assent' = the register's "
                          "'Assented to' column.")


# ---------------------------------------------------------------------------------------------- main

def main():
    try:
        prev = json.loads(OUT.read_text()) if OUT.exists() else {}
    except Exception:
        prev = {}
    out = {s: prev.get(s, []) for s in STATES}
    sources = dict(prev.get("_sources", {}))
    failed = []
    for name in STATES:
        print(f"{name}:", flush=True)
        try:
            rows, note = globals()[name](prev.get(name, []))
            if not rows and prev.get(name):
                raise RuntimeError("got no Acts this time")
            out[name], sources[name] = rows, note
            print(f"  {name}: {len(rows)} Acts, newest {rows[0]['assent'] if rows else '-'}", flush=True)
        except Exception as e:
            failed.append(name)
            traceback.print_exc()
            kept = len(out[name])
            old = sources.get(name, "")
            if not old.startswith("FETCH FAILED"):
                sources[name] = (f"FETCH FAILED {today()} ({type(e).__name__}: {e}); kept {kept} Acts from the "
                                 f"previous run. " + old).strip()
            print(f"  {name}: failed ({e}); keeping {kept} from last time", flush=True)
    out["_fetched"] = datetime.now(timezone.utc).isoformat(timespec="seconds")
    out["_sources"] = sources
    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text(json.dumps(out, indent=2, ensure_ascii=False) + "\n")
    print("Counts: " + ", ".join(f"{s} {len(out[s])}" for s in STATES)
          + (f"; failed: {', '.join(failed)}" if failed else ""))


if __name__ == "__main__":
    main()

#!/usr/bin/env python3
"""Download recorded votes (divisions) from the NSW Parliament's Hansard API (api.parliament.nsw.gov.au,
open under CC-BY). Both houses, for the last LATEST_DAYS.

Each sitting day's table of contents (XML) holds its divisions with the ID of every member who voted, and the
debate topic they belong to; the topic's text gives the question that was put ("The question is that the
amendment be agreed to"). Hansard has members' names and electorates but not their parties, so parties come
from Wikidata (as for leaders and photos), falling back to the party that won the member's electorate at the
2023 election. Members neither source covers are listed without a party.

Writes data-raw/nsw/divisions.json and data-raw/nsw/members.json. Each sitting day is downloaded once.

    python3 -I tools/fetch_nsw_divisions.py
"""
import html
import json
import re
import sys
import time
import urllib.parse
import urllib.request
import xml.etree.ElementTree as ET
from datetime import date, timedelta
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "data-raw" / "nsw"
API = "https://api.parliament.nsw.gov.au/api/hansard/search/"
UA = {"User-Agent": "VoteMap-data-builder/0.1 (AusVotes iOS app)"}
LATEST_DAYS = 183
WIKIDATA_POSITIONS = ("Q19202748", "Q18810377")   # member of the NSW Legislative Assembly / Council


def get(url, as_json=True):
    for attempt in range(3):
        try:
            with urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=90) as r:
                data = r.read()
            return json.loads(data) if as_json else data.decode("utf-8", "replace")
        except Exception:
            if attempt == 2:
                raise
            time.sleep(5 * (attempt + 1))


def text(el):
    return re.sub(r"\s+", " ", html.unescape("".join(el.itertext()) if el is not None else "")).strip()


def plain(s):
    return re.sub(r"\s+", " ", html.unescape(re.sub(r"<[^>]+>", " ", s))).strip()


def sitting_days(since):
    days = []
    for year in sorted({since.year, date.today().year}):
        for d in get(f"{API}year/{year}"):
            if d["date"] >= since.isoformat():
                for ev in d.get("Events", []):
                    days.append((d["date"], ev["Chamber"], ev["TocDocId"], ev.get("Uncorrected", False)))
    return sorted(days)


def parse_day(day, chamber, toc_id, members):
    """Divisions on one sitting day, with the question put just before each."""
    root = ET.fromstring(get(f"{API}daily/tableofcontents/{toc_id}", as_json=False))
    parent = {c: p for p in root.iter() for c in p}
    for t in root.iter("talker"):
        mid, name = (t.findtext("id") or "").strip(), (t.findtext("name") or "").strip()
        if mid and name and name.upper() == name.upper() and not name.startswith("The PRESIDENT") and "SPEAKER" not in name:
            members.setdefault(mid, {"name": name, "electorate": (t.findtext("electorate") or "").strip(),
                                     "house": "assembly" if chamber == "Legislative Assembly" else "council"})
    out, fragments = [], {}
    for n, div in enumerate(root.iter("division"), 1):
        topic = div
        while topic in parent and topic.tag != "topic":
            topic = parent[topic]
        info = topic.find("topicinfo/text") if topic.tag == "topic" else None
        title = text(info) if info is not None else ""
        bill_id = info.get("id") if info is not None and info.get("type") == "Bill" else ""
        proc = topic
        while proc in parent and proc.tag != "proceeding":
            proc = parent[proc]
        section = text(proc.find("proceedinginfo/text")) if proc.tag == "proceeding" else ""
        stage = ""
        sub = div
        while sub in parent and sub.tag != "subproceeding":
            sub = parent[sub]
        if sub.tag == "subproceeding":
            stage = text(sub.find("subproceedinginfo/text"))
        question = ""
        uid = topic.get("uid") if topic.tag == "topic" else ""
        if uid:
            if uid not in fragments:
                try:
                    fragments[uid] = get(f"{API}daily/fragment/{uid}", as_json=False)
                except Exception:
                    fragments[uid] = ""
            frag = fragments[uid]
            body = frag[frag.find("<fragment.text"):] if "<fragment.text" in frag else frag
            # The k-th "The House divided" in the topic's text is this topic's k-th division; the question
            # put is the last "The question is ..." before it.
            divs_here = list(topic.iter("division"))
            k = divs_here.index(div)
            parts = re.split(r"The (?:House|Committee) divided", plain(body))
            if k < len(parts) - 1:
                qs = re.findall(r"The question is (?:that )?([^.]+)\.", parts[k])
                question = ("That " + qs[-1]) if qs and not qs[-1].lower().startswith("that") else (qs[-1] if qs else "")
        ids = lambda tag: [(x.findtext("id") or "").strip() for x in div.iter(tag) if (x.findtext("id") or "").strip()]
        ayes, noes = ids("aye"), ids("noe")
        out.append({"date": day, "chamber": chamber, "number": n, "section": section, "title": title, "stage": stage,
                    "billId": bill_id, "question": question, "ayes": ayes, "noes": noes})
    return out


def wikidata_parties():
    """Normalised name -> party label, from Wikidata people who have sat in either house."""
    found = {}
    for query in (
        '''SELECT ?personLabel ?partyLabel WHERE { VALUES ?pos { %s } ?person p:P39 ?st . ?st ps:P39 ?pos .
           OPTIONAL { ?st pq:P4100 ?tp } OPTIONAL { ?person wdt:P102 ?pp } BIND(COALESCE(?tp, ?pp) AS ?party)
           FILTER(BOUND(?party)) SERVICE wikibase:label { bd:serviceParam wikibase:language "en" } }'''
        % " ".join(f"wd:{p}" for p in WIKIDATA_POSITIONS),):
        url = "https://query.wikidata.org/sparql?format=json&query=" + urllib.parse.quote(query)
        for r in get(url)["results"]["bindings"]:
            found.setdefault(norm(r["personLabel"]["value"]), r["partyLabel"]["value"])
    return found


def party_by_name(name):
    """Party of an Australian politician found by name on Wikidata, or None."""
    n = re.sub(r"^The Hon\.\s*", "", name); n = re.sub(r"^(Mr|Mrs|Ms|Miss|Dr)\.?\s+", "", n)
    n = re.sub(r"^Dr\.?\s+", "", n).title()
    api = "https://www.wikidata.org/w/api.php?format=json&"
    res = get(api + "action=wbsearchentities&language=en&limit=5&search=" + urllib.parse.quote(n))["search"]
    hits = [r for r in res if re.search(r"australian|new south wales", r.get("description") or "", re.I)]
    if not hits:
        return None
    qid = hits[0]["id"]
    claims = get(api + f"action=wbgetentities&props=claims&ids={qid}")["entities"][qid]["claims"].get("P102", [])
    ids = [c["mainsnak"]["datavalue"]["value"]["id"] for c in claims if "datavalue" in c["mainsnak"]]
    if not ids:
        return None
    return get(api + f"action=wbgetentities&props=labels&languages=en&ids={ids[-1]}")["entities"][ids[-1]]["labels"]["en"]["value"]


def norm(name):
    n = re.sub(r"^The Hon\.\s*", "", name.strip())
    n = re.sub(r"^(Mr|Mrs|Ms|Miss|Dr)\.?\s+", "", n)
    n = re.sub(r"^Dr\.?\s+", "", n)
    return n.lower()


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    cache_f, members_f = OUT / "divisions.json", OUT / "members.json"
    cache = json.loads(cache_f.read_text()) if cache_f.exists() else {"days": {}}
    members = json.loads(members_f.read_text()) if members_f.exists() else {}
    since = date.today() - timedelta(days=LATEST_DAYS)
    days = sitting_days(since)
    keep = set()
    for day, chamber, toc, draft in days:
        key = f"{day}|{chamber}"
        keep.add(key)
        have = cache["days"].get(key)
        if have and have.get("toc") == toc and have.get("v") == 2:
            # Frequent Watch updates still pick up new days and corrected records.
            # Revisit drafts whose ID hasn't changed on the full daily refresh.
            if not have.get("draft") or (draft and "--incremental" in sys.argv):
                continue
        try:
            cache["days"][key] = {"toc": toc, "draft": draft, "v": 2, "divisions": parse_day(day, chamber, toc, members)}
            print(f"{day} {chamber}: {len(cache['days'][key]['divisions'])} divisions", flush=True)
        except Exception as e:
            print(f"FAILED {day} {chamber}: {e}", flush=True)
        time.sleep(0.5)
    cache["days"] = {k: v for k, v in cache["days"].items() if k in keep}
    try:
        parties = wikidata_parties()
        for m in members.values():
            if not m.get("party") and parties.get(norm(m["name"])):
                m["party"] = parties[norm(m["name"])]
        # Still missing: search Wikidata by name (slowly, to stay within its rate limits). Found parties are
        # saved, so each member is only looked up once.
        for m in members.values():
            if m.get("party") or m.get("searched"):
                continue
            label = party_by_name(m["name"])
            m["searched"] = True   # only once the lookup worked
            if label:
                m["party"] = label
            time.sleep(2)
    except Exception as e:
        print("Wikidata unavailable; keeping known parties:", e)
    cache_f.write_text(json.dumps(cache, separators=(",", ":"), sort_keys=True))
    members_f.write_text(json.dumps(members, separators=(",", ":"), sort_keys=True))
    total = sum(len(v["divisions"]) for v in cache["days"].values())
    print(f"{total} NSW divisions over {len(cache['days'])} sitting days; {len(members)} members, "
          f"{sum(1 for m in members.values() if m.get('party'))} with a party from Wikidata")


if __name__ == "__main__":
    try:
        main()
    except Exception as e:
        sys.exit(f"NSW Hansard API unavailable ({e}); keeping the previous data.")

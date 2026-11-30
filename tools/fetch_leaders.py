#!/usr/bin/env python3
"""Premiers, chief ministers and prime ministers since 2005, from Wikidata ("position held" with start/end dates),
with each leader's party during their term.

Writes VoteMap/Resources/Data/leaders.json: {"federal": [{name, party, partyName, start, end}], "nsw": [...], ...},
oldest first; "end" is empty for whoever is in office now. Refreshed by the daily data update.

    python3 -I tools/fetch_leaders.py
"""
import json
import sys
import time
import urllib.parse
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "VoteMap" / "Resources" / "Data" / "leaders.json"
UA = {"User-Agent": "VoteMap-data-builder/0.1 (AusVotes iOS app)"}
SINCE = "2005-01-01"

OFFICES = {   # Wikidata item(s) for each office
    "federal": ["Q319145"],
    "nsw": ["Q13527950"], "vic": ["Q13527909", "Q1550290"], "qld": ["Q13526082"], "wa": ["Q1550276"],
    "sa": ["Q27230596", "Q676357"], "tas": ["Q13527933", "Q572852"], "act": ["Q493649"], "nt": ["Q1072341"],
}
QUERY = """
SELECT ?office ?person ?personLabel ?start ?end ?party ?partyLabel ?pStart ?pEnd ?img WHERE {
  VALUES ?office { %s }
  ?person p:P39 ?st . ?st ps:P39 ?office .
  OPTIONAL { ?st pq:P580 ?start } OPTIONAL { ?st pq:P582 ?end }
  OPTIONAL { ?person wdt:P18 ?img }
  OPTIONAL { ?person p:P102 ?ps . ?ps ps:P102 ?party .
             OPTIONAL { ?ps pq:P580 ?pStart } OPTIONAL { ?ps pq:P582 ?pEnd } }
  FILTER(!BOUND(?end) || ?end >= "%sT00:00:00Z"^^xsd:dateTime)
  SERVICE wikibase:label { bd:serviceParam wikibase:language "en" }
}"""


def party_key(label):
    l = label.lower()
    if "labor" in l:
        return "ALP"
    if "liberal national" in l:
        return "LNP"
    if "country liberal" in l:
        return "CLP"
    if "liberal" in l:
        return "LIB"
    if "national" in l:
        return "NAT"
    if "green" in l:
        return "GRN"
    return ""


def main():
    ids = {i: j for j, items in OFFICES.items() for i in items}
    q = QUERY % (" ".join(f"wd:{i}" for i in ids), SINCE)
    url = "https://query.wikidata.org/sparql?format=json&query=" + urllib.parse.quote(q)
    for attempt in range(3):
        try:
            rows = json.load(urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=90))["results"]["bindings"]
            break
        except Exception:
            if attempt == 2:
                raise
            time.sleep(10)

    terms = {}   # (jurisdiction, person, start) -> term, with candidate parties
    for r in rows:
        g = lambda k: r.get(k, {}).get("value", "")
        j = ids[g("office").rsplit("/", 1)[1]]
        start, end = g("start")[:10], g("end")[:10]
        if not start:
            continue
        t = terms.setdefault((j, g("person"), start), {"name": g("personLabel"), "start": start, "end": end, "parties": [],
                                                       "qid": g("person").rsplit("/", 1)[1], "img": ""})
        if g("img") and not t["img"]:
            t["img"] = urllib.parse.unquote(g("img").rsplit("/", 1)[1])
        if g("partyLabel") and party_key(g("partyLabel")):
            t["parties"].append((g("partyLabel"), g("pStart")[:10], g("pEnd")[:10]))

    doc = {j: [] for j in OFFICES}
    for (j, _, _), t in terms.items():
        # The party they belonged to during the term (memberships without dates count as always).
        mid = t["start"]
        fits = [p for p in t["parties"] if (not p[1] or p[1] <= mid) and (not p[2] or p[2] >= mid)] or t["parties"]
        # Prefer a state division's name ("Liberal Party of Australia (Victorian Division)") over the federal one.
        label = max(fits, key=lambda p: len(p[0]))[0] if fits else ""
        doc[j].append({"name": t["name"], "party": party_key(label) or "OTH", "partyName": label,
                       "start": t["start"], "end": t["end"], "qid": t["qid"], "img": t["img"]})
    for j in doc:
        doc[j].sort(key=lambda t: t["start"])
        # A few people hold the office twice (Rudd): keep both terms, drop exact duplicates.
        seen, out = set(), []
        for t in doc[j]:
            if (t["name"], t["start"]) not in seen:
                seen.add((t["name"], t["start"]))
                out.append(t)
        doc[j] = out
    apply_overrides(doc)
    missing = [j for j, ts in doc.items() if not ts or ts[-1]["end"]]
    if missing:
        sys.exit(f"No current leader found for {missing}; keeping the previous leaders.json")
    OUT.write_text(json.dumps(doc, ensure_ascii=False, separators=(",", ":")))
    for j, ts in doc.items():
        now = ts[-1]
        unknown = [t["name"] for t in ts if t["party"] == "OTH"]
        print(f"{j:8} {len(ts):2} leaders; now {now['name']} ({now['party']}) since {now['start']}"
              + (f"; party unknown: {unknown}" if unknown else ""))


def apply_overrides(doc):
    """Leaders sworn in before Wikidata has them (tools/data/leader_overrides.json). Each is added only while
    Wikidata's current leader started earlier, so Wikidata's own record wins as soon as it exists."""
    f = ROOT / "tools" / "data" / "leader_overrides.json"
    if not f.exists():
        return
    for j, entries in json.loads(f.read_text()).items():
        if j.startswith("_") or j not in doc:
            continue
        for e in entries:
            terms = doc[j]
            if any(t["qid"] == e["qid"] and t["start"] >= e["start"][:7] for t in terms):
                continue   # Wikidata has caught up
            cur = terms[-1] if terms else None
            if cur and cur["start"] >= e["start"]:
                continue   # someone newer is already recorded
            if cur and not cur["end"]:
                cur["end"] = e["start"]
            terms.append({k: e[k] for k in ("name", "party", "partyName", "start", "qid", "img")} | {"end": ""})
            print(f"{j}: added {e['name']} from {e['start']} (not yet in Wikidata)")


if __name__ == "__main__":
    main()

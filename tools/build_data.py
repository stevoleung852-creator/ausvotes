#!/usr/bin/env python3
"""Turn raw AEC / Wikipedia / ABS downloads (data-raw/) into compact JSON the iOS app bundles.

Run:  tools/build_geo.sh && python3 -I tools/build_data.py
Writes: VoteMap/Resources/Data/*.json
"""
import csv
import html as html_lib
import json
import re
import sys
from collections import defaultdict
from functools import lru_cache
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
RAW = ROOT / "data-raw"
GEO = ROOT / "data-build" / "geo"
OUT = ROOT / "VoteMap" / "Resources" / "Data"

# ---------------------------------------------------------------- parties
# Keys must match the Party enum in VoteMap/Models.swift.
PARTY_ALIASES = {
    "ALP": ["ALP", "Labor", "Australian Labor Party", "Australian Labor"],
    "LIB": ["LP", "Liberal", "LIB", "Liberal Party"],
    "LNP": ["LNP", "LNQ", "Liberal National", "Liberal National Party"],
    "NAT": ["NP", "National", "Nationals", "The Nationals", "National Party"],
    "CLP": ["CLP", "Country Liberal", "Country Liberals", "Country Liberal Party"],
    "GRN": ["GRN", "GVIC", "Greens", "The Greens", "Australian Greens"],
    "IND": ["IND", "Independent", ""],
    "ONP": ["ON", "One Nation", "Pauline Hanson's One Nation", "One Nation Victoria", "Pauline Hanson's One Nation Victoria"],
    "KAP": ["KAP", "Katter's Australian", "Katter's Australian Party"],
    "UAP": ["UAPP", "UAP", "United Australia", "United Australia Party", "Trumpet of Patriots", "TOP",
            "Palmer United", "Palmer United Party"],
    "CA": ["XEN", "CA", "Centre Alliance", "Nick Xenophon Team"],
    "SFF": ["Shooters, Fishers and Farmers", "Shooters, Fishers and Farmers Party", "Shooters and Fishers", "Shooters, Fishers & Farmers", "SFF"],
    "JLN": ["Jacqui Lambie Network", "Lambie Network", "Lambie", "JLN"],
}
ALIAS_TO_KEY = {a.lower(): k for k, al in PARTY_ALIASES.items() for a in al}
STATE_CODES = "VIC|NSW|QLD|WA|SA|TAS|NT|ACT"


def clean_party(raw):
    raw = strip_wiki(raw or "")
    raw = re.sub(r"\s*\((current|[A-Za-z]{2,3})\)$", "", raw.strip())
    raw = re.sub(rf"\s+({STATE_CODES})$", "", raw, flags=re.I)
    raw = re.sub(rf"^({STATE_CODES})\s+", "", raw, flags=re.I)
    raw = re.sub(r"\s+Victoria$", "", raw)
    if raw.lower().startswith("ind.") or raw.lower() == "independent" or re.fullmatch(r"(?i)group [a-z]+|ungrouped", raw):
        raw = "Independent"
    return raw


def party_key(raw):
    return ALIAS_TO_KEY.get(clean_party(raw).lower(), "OTH")


# ---------------------------------------------------------------- helpers
def pct(n, d):
    return round(100.0 * n / d, 2) if d else 0.0


def to_num(s):
    s = (s or "").replace(",", "").replace("−", "-").replace("–", "-").strip()
    try:
        return float(s)
    except ValueError:
        return None


def title_name(given, surname):
    sur = " ".join(p.capitalize() if not p.upper().startswith("MC") or len(p) < 3 else "Mc" + p[2:].capitalize()
                   for p in surname.split(" "))
    sur = "-".join(w[:1].upper() + w[1:] for w in sur.split("-"))
    sur = re.sub(r"([A-Z])'(\w)", lambda m: m.group(1) + "'" + m.group(2).upper(), sur)
    return f"{given} {sur}".strip()


def strip_wiki(s):
    s = re.sub(r"<ref[^>]*/>|<ref.*?</ref>", "", s, flags=re.S)
    s = re.sub(r"\[\[(?:[^|\]]*\|)?([^\]]*)\]\]", r"\1", s)
    s = re.sub(r"\{\{sortname\|([^|}]*)\|([^|}]*)[^}]*\}\}", r"\1 \2", s, flags=re.I)
    s = re.sub(r"\{\{(?:nowrap|nobr|nobreak)\|([^{}]*)\}\}", r"\1", s, flags=re.I)
    s = re.sub(r"\{\{[^}]*\}\}", "", s)
    s = s.replace("'''", "").replace("''", "")
    s = re.sub(r"\(elected[^)]*\)", "", s, flags=re.I)
    return re.sub(r"\s+", " ", s).strip()


def strip_quotes(s):
    return s.replace("'''", "").replace("''", "")


def finish_seat(seat):
    total = sum(c["votes"] for c in seat["candidates"])
    seat["formal"] = total
    for c in seat["candidates"]:
        c["pct"] = pct(c["votes"], total)
    seat["candidates"].sort(key=lambda c: -c["votes"])
    t = sum(c["votes"] for c in seat["tcp"])
    for c in seat["tcp"]:
        c["pct"] = pct(c["votes"], t)
    seat["tcp"].sort(key=lambda c: -c["votes"])
    if len(seat["tcp"]) == 2:  # a margin needs both finalists (a few source pages list only the winner)
        seat["margin"] = round(seat["tcp"][0]["pct"] - 50, 2)
    return seat


@lru_cache(None)
def geo_names(geo):
    d = json.loads((GEO / f"{geo}.geojson").read_text())
    return frozenset(re.sub(r"\s*\(.*\)$", "", f["properties"]["name"]).strip().lower() for f in d["features"])


# ---------------------------------------------------------------- federal (AEC)
FED_EVENTS = [
    ("fed-2007", 13745, 2007, "24 Nov 2007", "fed2011"),
    ("fed-2010", 15508, 2010, "21 Aug 2010", "fed2011"),
    ("fed-2013", 17496, 2013, "7 Sep 2013", "fed2011"),
    ("fed-2016", 20499, 2016, "2 Jul 2016", "fed2016"),
    ("fed-2019", 24310, 2019, "18 May 2019", "fed2018"),
    ("fed-2022", 27966, 2022, "21 May 2022", "fed2021"),
    ("fed-2025", 31496, 2025, "3 May 2025", "fed2025"),
]
# Renamed federal divisions (old -> new). Used to find the shape and to keep one history.
FED_RENAMES = {"Denison": "Clark", "Batman": "Cooper", "McMillan": "Monash",
               "Melbourne Ports": "Macnamara", "Murray": "Nicholls", "Wakefield": "Spence"}
RENAME_PAIRS = {**FED_RENAMES, **{v: k for k, v in FED_RENAMES.items()}}


def map_name(name, geo):
    """Name of this seat's shape in the boundary set: itself, or its old/new name if it was renamed."""
    names = geo_names(geo)
    if name.lower() not in names and RENAME_PAIRS.get(name, "").lower() in names:
        return RENAME_PAIRS[name]
    return name


def read_aec(path):
    with open(path, newline="", encoding="utf-8-sig") as f:
        next(f)  # title line
        yield from csv.DictReader(f)


def build_federal(eid, ev, year, date, geo):
    seats = {}
    for r in read_aec(RAW / "fed" / f"HouseFirstPrefsByCandidateByVoteTypeDownload-{ev}.csv"):
        if r["Surname"].strip().lower() == "informal" or r["CandidateID"] == "999":
            continue
        name = r["DivisionNm"]
        s = seats.setdefault(name, {"name": name, "region": r["StateAb"], "candidates": [], "tcp": [],
                                    "mapName": map_name(name, geo), "key": FED_RENAMES.get(name, name)})
        s["candidates"].append({
            "name": title_name(r["GivenNm"], r["Surname"]),
            "party": party_key(r["PartyAb"]),
            "partyName": r["PartyNm"] or "Independent",
            "votes": int(r["TotalVotes"]),
            "swing": to_num(r["Swing"]),
            "elected": r["Elected"] == "Y",
        })
    for r in read_aec(RAW / "fed" / f"HouseTcpByCandidateByVoteTypeDownload-{ev}.csv"):
        seats[r["DivisionNm"]]["tcp"].append({
            "name": title_name(r["GivenNm"], r["Surname"]),
            "party": party_key(r["PartyAb"]),
            "partyName": r["PartyNm"] or "Independent",
            "votes": int(r["TotalVotes"]),
            "swing": to_num(r["Swing"]),
        })
    out = []
    for s in seats.values():
        win = next((c for c in s["candidates"] if c["elected"]), None)
        s["winner"] = {"name": win["name"], "party": win["party"], "partyName": win["partyName"]} if win else None
        out.append(finish_seat(s))
    return election_doc(eid, "federal", f"{year} Federal Election", year, date, geo, out)


# ---------------------------------------------------------------- states & territories
# Results: Wikipedia "Results of the <year> <state> election" pages (figures cited to each electoral commission).
# Boundaries: ABS SED editions; the best-matching edition is picked per election.
STATE_NAMES = {"nsw": "New South Wales", "vic": "Victorian", "qld": "Queensland", "wa": "Western Australian",
               "sa": "South Australian", "tas": "Tasmanian", "act": "ACT", "nt": "Northern Territory"}
STATE_YEARS = {
    "nsw": [2007, 2011, 2015, 2019, 2023],
    "vic": [2006, 2010, 2014, 2018, 2022],
    "qld": [2009, 2012, 2015, 2017, 2020, 2024],
    "wa":  [2008, 2013, 2017, 2021, 2025],
    "sa":  [2010, 2014, 2018, 2022, 2026],
    "tas": [2010, 2014, 2018, 2021, 2024, 2025],
    "act": [2008, 2012, 2016, 2020, 2024],
    "nt":  [2008, 2012, 2016, 2020, 2024],
}
SED_EDITIONS = [2011, 2016, 2018, 2021, 2022, 2024, 2025]
# Template body may contain one level of nested templates, e.g. {{nowrap|...}}.
TPL_RE = re.compile(r"\{\{(Election box [^|}\n]+)((?:[^{}]|\{\{(?:[^{}]|\{\{[^{}]*\}\})*\}\})*)\}\}", re.S)


def election_boxes(text):
    """Split a page into per-electorate election boxes (tolerates a missing 'Election box end')."""
    for chunk in text.split("{{Election box begin")[1:]:
        yield chunk.split("{{Election box end}}")[0]
TITLE_RE = re.compile(r"(?:Electoral (?:district|division) of|Division of) ([^|\]]+)|\[\[([^|\]]+?) electorate", re.I)
# Actual final-count templates. "n2pp" / "estimated 2pp" are notional Labor-vs-Coalition counts that
# Wikipedia shows when the real contest was something else (e.g. Greens v Labor), so they are skipped.
TCP_TEMPLATES = ("Election box 2pp", "Election box 2cp")
NOTIONAL_TEMPLATES = ("Election box n2pp", "Election box estimated 2pp")


def tpl_fields(body):
    fields = {}
    for part in re.split(r"\n\s*\|", body):
        if "=" in part:
            k, v = part.split("=", 1)
            fields[k.strip().lstrip("|").strip()] = v.strip()
    return fields


def seat_name_from_title(box):
    head = box.split("{{Election box candidate")[0]
    m = TITLE_RE.search(head)
    if m:
        name = m.group(1) or m.group(2)
    else:  # e.g. "|title = [[2009 Queensland state election]]: Albert"
        t = re.search(r"title\s*=\s*([^\n]*)", head)
        if not t or ":" not in t.group(1):
            return None
        name = strip_wiki(t.group(1)).rsplit(":", 1)[1]
    name = re.split(r"[:{}<]", name)[0]
    return re.sub(r"\s*\(.*\)$", "", name.strip()) or None


def pick_boundaries(st, year, names):
    """ABS SED edition whose electorate names best match this election (ties -> nearest, earlier preferred)."""
    want = {n.lower() for n in names}
    best = None
    for ed in SED_EDITIONS:
        geo = f"{st}-sed{ed}"
        score = (len(want & geo_names(geo)), -abs(ed - year) - (0.5 if ed > year else 0))
        if best is None or score > best[0]:
            best = (score, geo)
    return best[1]


def state_wikitext(st, year):
    p = RAW / "vic" / f"wiki_{year}.wikitext" if st == "vic" else RAW / "state" / f"{st}_{year}.wikitext"
    return p.read_text()


def parse_state_seat(box, st):
    name = seat_name_from_title(box)
    if not name:
        return None
    seat = {"name": name, "region": st.upper(), "mapName": name, "key": name,
            "candidates": [], "tcp": [], "winner": None}
    bucket = seat["candidates"]
    winner_party_raw = None
    elected_order = {}
    for tname, body in TPL_RE.findall(box):
        tname = tname.strip()
        f = tpl_fields(body)
        if tname.startswith("Election box candidate"):
            if bucket is None:  # rows after the formal/informal totals (e.g. repeated count tables)
                continue
            votes = to_num(f.get("votes"))
            if votes is None:
                if "unopposed" not in f.get("votes", "").lower():
                    continue
                votes = 0
            raw_cand = f.get("candidate", "")
            cname = strip_wiki(raw_cand)
            if any(c["name"] == cname for c in bucket):
                continue
            m = re.search(r"\(\s*elected\s*(\d*)", strip_quotes(raw_cand), re.I)
            if m and bucket is seat["candidates"]:
                elected_order[cname] = int(m.group(1) or 99)
            raw_party = f.get("party", "")
            bucket.append({
                "name": cname,
                "party": party_key(raw_party),
                "partyName": clean_party(raw_party) or "Independent",
                "votes": int(votes),
                "swing": to_num(f.get("change")),
                "elected": False,
            })
        elif tname in TCP_TEMPLATES:
            seat["tcp"] = []  # the real two-candidate count replaces anything read before it
            bucket = seat["tcp"]
        elif tname in NOTIONAL_TEMPLATES:
            bucket = []  # read and discard
        elif tname == "Election box formal" and bucket is seat["candidates"]:
            bucket = None
        elif tname.startswith(("Election box hold", "Election box gain")):
            winner_party_raw = f.get("winner")
    for c in seat["tcp"]:
        c.pop("elected", None)
    finish_seat(seat)

    if len(elected_order) >= 2:  # multi-member electorate (Hare-Clark: Tasmania, ACT)
        members = sorted((c for c in seat["candidates"] if c["name"] in elected_order),
                         key=lambda c: elected_order[c["name"]])
        for c in members:
            c["elected"] = True
        seat["members"] = [{"name": c["name"], "party": c["party"], "partyName": c["partyName"]} for c in members]
        count, fp = defaultdict(int), defaultdict(int)
        for c in members:
            count[c["party"]] += 1
        for c in seat["candidates"]:
            fp[c["party"]] += c["votes"]
        lead = max(count, key=lambda p: (count[p], fp[p]))
        first = next(c for c in members if c["party"] == lead)
        seat["winner"] = {"name": f"{count[lead]} of {len(members)} seats", "party": lead,
                          "partyName": first["partyName"]}
        return seat

    top = seat["tcp"][0] if seat["tcp"] else (seat["candidates"][0] if seat["candidates"] else None)
    if winner_party_raw and seat["tcp"]:
        wk = party_key(winner_party_raw)
        top = next((c for c in seat["tcp"] if c["party"] == wk), top)
    if top:
        seat["winner"] = {"name": top["name"], "party": top["party"], "partyName": top["partyName"]}
        for c in seat["candidates"]:
            c["elected"] = c["name"] == top["name"]
    return seat


def build_state(st, year):
    seen, seats = set(), []
    for box in election_boxes(state_wikitext(st, year)):
        s = parse_state_seat(box, st)
        if s and s["candidates"] and s["name"] not in seen:  # first box per electorate (skip by-election repeats)
            seen.add(s["name"])
            seats.append(s)
    geo = pick_boundaries(st, year, [s["name"] for s in seats])
    kind = "Territory" if st in ("act", "nt") else "State"
    return election_doc(f"{st}-{year}", st, f"{year} {STATE_NAMES[st]} {kind} Election", year, str(year), geo, seats)


# ---------------------------------------------------------------- NT 2028 (after the count, from Wikipedia)
# The NTEC's website refuses automated requests, so there's no live NT count. tools/fetch_nt_results.py saves
# Wikipedia's results page (data-raw/ntwiki/nt_2028.wikitext) once it exists; it's used when every division has a
# declared winner, then kept in tools/data/live/nt-2028-final.json.
NTWIKI_DIR = RAW / "ntwiki"
NT2028_FINAL = ROOT / "tools" / "data" / "live" / "nt-2028-final.json"
NT_DIVISIONS = 25


def build_nt_results(year=2028, src=None, date="26 Aug 2028"):
    """The election from its Wikipedia results page, or None until the page has every division's winner."""
    f = Path(src or NTWIKI_DIR) / f"nt_{year}.wikitext"
    if not f.exists():
        return None
    seen, seats = set(), []
    for box in election_boxes(f.read_text()):
        seat = parse_state_seat(box, "nt")
        if seat and seat["candidates"] and seat["name"] not in seen:
            seen.add(seat["name"])
            seats.append(seat)
    complete = len(seats) == NT_DIVISIONS and all(
        s.get("winner") and s["formal"] and any(c.get("elected") for c in s["candidates"]) for s in seats)
    if not complete:
        return None
    geo = pick_boundaries("nt", year, [s["name"] for s in seats])
    doc = election_doc(f"nt-{year}", "nt", f"{year} Northern Territory Territory Election", year, date, geo, seats)
    return doc


# ---------------------------------------------------------------- Victoria 2026 (live VEC pages)
# Pages saved by tools/fetch_vic2026.py. Results are provisional until each district is declared.
VIC2026_DIR = RAW / "vic2026"
# Once every district (and every upper house region) is declared, publish.py saves the finished count here
# (committed by the workflow) and stops downloading from the VEC.
VIC2026_FINAL = ROOT / "tools" / "data" / "live" / "vic-2026-final.json"
VIC2026_COUNCIL_FINAL = ROOT / "tools" / "data" / "live" / "council-vic-2026-final.json"
VIC_DISTRICTS = 88
VIC_REGIONS = 8
ROW_RE = re.compile(r"<tr>(.*?)</tr>", re.S)
CELL_RE = re.compile(r"<td[^>]*>(.*?)</td>", re.S)
HEAD_CELL_RE = re.compile(r"<t[hd][^>]*>(.*?)</t[hd]>", re.S)   # header and data cells (the 3CP table's headings are <th>)


def _text(s):
    return re.sub(r"\s+", " ", html_lib.unescape(re.sub(r"<[^>]+>", " ", s))).strip()


def _stat(page, label):
    m = re.search(re.escape(label) + r"\s*</p>\s*<p[^>]*>(.*?)</p>", page, re.S)
    return _text(m.group(1)) if m else ""


def _vec_name(raw):
    """'PULFORD, Adam' -> 'Adam Pulford'."""
    if "," not in raw:
        return raw.title()
    surname, given = [x.strip() for x in raw.split(",", 1)]
    return title_name(given, surname.upper())


MAJOR_PARTIES = {"ALP", "LIB", "NAT", "LNP", "CLP", "GRN"}


def wrong_pair_too_close(seat):
    """When the commission's two-candidate count is between the wrong pair (but its leader also leads on first
    preferences), is the seat still too close to call?

    It is when the leader is under 10 points ahead on first preferences, except in one case: a major party leads,
    One Nation is second, and the commission's count has the leader on 55%+ against the third candidate. Labor and
    Greens voters, who decide those seats, preference the major party well ahead of One Nation, so the leader wins
    (Carrum, Kalkallo and others in Victoria 2026). The reverse, One Nation leading a major party (Ripon), stays
    too close: the same preferences run against One Nation."""
    c = seat["candidates"]
    if c[0]["pct"] - c[1]["pct"] >= 10:
        return False
    if c[0].get("party") in MAJOR_PARTIES and c[1].get("party") == "ONP" and seat["tcp"][0]["pct"] >= 55:
        return False
    return True


def parse_vec_district(page, prev_shares):
    name = re.search(r"<h1[^>]*>\s*(.*?)\s+District results", page, re.S | re.I)
    if not name:
        return None, None
    name = _text(name.group(1))
    tables = re.findall(r"<table.*?</table>", page, re.S)
    seat = {"name": name, "region": "VIC", "mapName": name, "key": name, "candidates": [], "tcp": [], "winner": None}
    raw_names = []   # the VEC's "SURNAME, First" for each candidate, to match the 3CP table's column headings
    if tables:
        for row in ROW_RE.findall(tables[0]):
            cells = [_text(c) for c in CELL_RE.findall(row)]
            if len(cells) < 3 or to_num(cells[2]) is None:
                continue
            raw_names.append(cells[0])
            party = party_key(cells[1]) if cells[1] else "IND"
            seat["candidates"].append({"name": _vec_name(cells[0]), "party": party,
                                       "partyName": clean_party(cells[1]) or "Independent",
                                       "votes": int(to_num(cells[2])), "swing": None, "elected": False})
    if len(tables) > 1:
        rows = [[_text(c) for c in HEAD_CELL_RE.findall(r)] for r in ROW_RE.findall(tables[1])]
        totals = next((r for r in rows if r and r[0].upper() in ("3CP", "2CP")), None)
        if rows and totals and rows[0] and not rows[0][0]:
            # A 3-candidate (or sideways 2-candidate) count: candidates across the top ("CARBINES, Anthony
            # Australian Labor Party"), counts down the side, totals in the "3CP" row.
            for head, value in zip(rows[0][1:], totals[1:]):
                if to_num(value) is None:
                    continue
                cand = next((c for c, rn in zip(seat["candidates"], raw_names) if head.upper().startswith(rn.upper())), None)
                if cand:
                    seat["tcp"].append({"name": cand["name"], "party": cand["party"], "partyName": cand["partyName"],
                                        "votes": int(to_num(value)), "swing": None})
        else:
            # The distribution lists Candidate before Party, the reverse of the indicative 2CP.
            distribution = bool(rows and rows[0][:3] == ["Candidate", "Party", "Votes after distribution"])
            for cells in ([_text(c) for c in CELL_RE.findall(r)] for r in ROW_RE.findall(tables[1])):
                if len(cells) < 3 or to_num(cells[2]) is None:
                    continue
                candidate = cells[0 if distribution else 1]
                if candidate not in raw_names:
                    raise ValueError(f"{name}: unknown preference candidate {candidate!r}")
                c = seat["candidates"][raw_names.index(candidate)]
                seat["tcp"].append({"name": c["name"], "party": c["party"], "partyName": c["partyName"],
                                    "votes": int(to_num(cells[2])), "swing": None})
            if distribution and len(seat["tcp"]) == 2:
                seat["preferencesDistributed"] = True
    ballot = dict(zip(raw_names, seat["candidates"]))
    finish_seat(seat)
    # Swing vs this district's 2022 result for the same party (main parties only).
    for c in seat["candidates"]:
        if c["party"] not in ("IND", "OTH") and (name, c["party"]) in prev_shares:
            c["swing"] = round(c["pct"] - prev_shares[(name, c["party"])], 1)
    enrolled = to_num(_stat(page, "Total enrolled voters:")) or 0
    total = to_num(_stat(page, "Total votes:").split("(")[0]) or 0
    seat["counted"] = round(100 * total / enrolled, 1) if enrolled else None
    if enrolled and total:  # for "30,949 of 57,294 enrolled voters counted"
        seat["enrolled"], seat["totalVotes"] = int(enrolled), int(total)
    declared_box = re.search(r"(?:Elected member</h2>|Successful candidate</h3>)(.*?)</div>", page, re.S)
    declaration = _text(declared_box.group(1)).casefold() if declared_box else ""
    elected = next((c for raw, c in ballot.items()
                    if declaration.startswith((raw.casefold(), c["name"].casefold()))), None)
    declared = seat["declared"] = elected is not None
    lead = seat["tcp"][0] if seat["tcp"] else (seat["candidates"][0] if seat["candidates"] else None)
    # The VEC picks each district's two finalists before polling day. When the count shows a different
    # top two, its two-candidate count is between the wrong pair: trust it only if its leader also leads
    # on first preferences; otherwise the seat is in doubt until the VEC recounts the right pair.
    # The VEC has picked a new pair for its two-candidate count and reset it to zero while it rechecks the
    # votes: no preference figures yet, so nobody is shown as ahead.
    if declared:
        lead = elected
    elif seat.get("preferencesDistributed"):
        # The actual finalists can differ from the first-preference leaders. Even a narrow
        # lead after distribution is meaningful, but a tie still needs the VEC's decision.
        if seat["tcp"][0]["votes"] == seat["tcp"][1]["votes"]:
            lead = None
            seat["tooClose"] = True
            seat.pop("margin", None)
    elif seat["tcp"] and sum(c["votes"] for c in seat["tcp"]) == 0:
        lead = None
        seat["inDoubt"] = True
        seat["tcpPending"] = True
        seat.pop("margin", None)
    elif len(seat["tcp"]) >= 3:
        # A three-way count: whoever is knocked out third decides it on preferences, so nobody is shown ahead.
        lead = None
        seat["inDoubt"] = True
        seat.pop("margin", None)
    elif len(seat["tcp"]) == 2 and len(seat["candidates"]) >= 2:
        pair = {c["name"] for c in seat["tcp"]}
        top2 = {c["name"] for c in seat["candidates"][:2]}
        if pair != top2:
            # The VEC's count is against someone outside the top two, so its margin overstates the lead.
            seat.pop("margin", None)
        if pair != top2 and seat["tcp"][0]["name"] != seat["candidates"][0]["name"]:
            lead = None
            seat["inDoubt"] = True
            seat.pop("margin", None)
        # Too close to call: under a point ahead in the two-candidate count, or (when that count is between
        # the wrong pair) under 10 points ahead on first preferences (see wrong_pair_too_close).
        elif seat["tcp"][0]["pct"] - 50 < 1 or (pair != top2 and wrong_pair_too_close(seat)):
            lead = None
            seat["tooClose"] = True
    elif not seat["tcp"] and len(seat["candidates"]) >= 2 and seat["candidates"][0]["pct"] < 50:
        # No preference count published yet, and nobody has half the first preferences: too early to call.
        lead = None
        # ABC News called Ripon for Megan Read while the VEC withheld its preference totals.
        # https://www.abc.net.au/news/elections/vic/2026/guide/ripo
        if name == "Ripon" and "removed the 2-candidate-preferred totals" in page:
            lead = ballot.get("READ, Megan")
        if lead:
            seat["abcProjection"] = True
        else:
            seat["tooClose"] = True
    if lead:
        seat["winner"] = {"name": lead["name"], "party": lead["party"], "partyName": lead["partyName"]}
        for c in seat["candidates"]:
            c["elected"] = bool(declared) and c["name"] == lead["name"]
    upd = re.search(r"Last updated:\s*([^<]+)", page)
    return seat, (upd.group(1).strip() if upd else None)


VIC2026_COUNCIL_DIR = RAW / "vic2026_council"


VIC_COALITION = {"liberal", "the nationals", "nationals"}


def _vic_council_groups(page, table, formal):
    """The groups in one VEC region page and the members elected there.

    Two layouts: during the count a table of groups (code, name, above and below the line, total, %, quotas);
    after the declaration a table of candidates (name, party, first preferences, %) in ballot order, with the
    elected members listed above it ("1st elected: HEATH, Renee" then the party)."""
    groups, elected = [], []
    rows = [[_text(c) for c in CELL_RE.findall(r)] for r in ROW_RE.findall(table)]
    for cells in rows:
        if len(cells) < 7 or to_num(cells[4]) is None:
            continue
        name = cells[1]
        # Unnamed groups ("Group J") and ungrouped candidates ("SMITH, Jo") are independents.
        ungrouped = re.fullmatch(r"(Group [A-Z]+|Ungrouped.*)", name) is not None or re.fullmatch(r"[A-Z'’ -]+, .+", name)
        joint = re.search(r"liberal\s*/\s*the nationals|liberal.*national", name, re.I)
        groups.append({"code": cells[0], "name": name,
                       "party": "IND" if ungrouped else "COAL" if joint else party_key(name),
                       "votes": int(to_num(cells[4])), "pct": to_num(cells[5].rstrip("%")) or 0.0,
                       "quotas": to_num(cells[6]) or 0.0})
    if groups:
        box = re.search(r"(?:Successful|Elected) candidates?</h3>(.*?)</div>", page, re.S)
        if box and "will display" not in box.group(1):
            items = re.findall(r"<li[^>]*>(.*?)</li>", box.group(1), re.S) or re.split(r"<br\s*/?>|</p>|\n", box.group(1))
            elected = [n for n in (_text(x) for x in items) if n and "display" not in n.lower()]
        return sorted(groups, key=lambda g: -g["votes"]), elected

    # Candidate layout: consecutive candidates of one party (or one joint Liberal / Nationals ticket, or one
    # unnamed group) form a group, lettered A, B, C... in ballot order.
    runs = []   # [labels set, candidate names, votes]
    for cells in rows:
        if len(cells) != 4 or to_num(cells[2]) is None:
            continue
        cand, label, votes = cells[0], cells[1].strip(), int(to_num(cells[2]))
        key = "coalition" if label.lower() in VIC_COALITION else label.lower()
        if runs and runs[-1][0] == key:
            runs[-1][1].add(label); runs[-1][2].append(cand); runs[-1][3] += votes
        else:
            runs.append([key, {label}, [cand], votes])
    quota = formal / 6 if formal else 0
    won = {}
    names = {}
    for m in re.finditer(r"<b>\s*\d+(?:st|nd|rd|th) elected:\s*(.*?)</b>\s*(?:<br\s*/?>\s*)*<em>(.*?)</em>", page, re.S):
        cand, label = _text(m.group(1)), _text(m.group(2))
        for i, r in enumerate(runs):
            if cand in r[2]:
                won[i] = won.get(i, 0) + 1
        last, _, first = cand.partition(", ")
        names[cand] = (f"{first} {re.sub(r'\bMc([a-z])', lambda x: 'Mc' + x.group(1).upper(), last.title())}".strip(), label)
    for i, (key, labels, cands, votes) in enumerate(runs):
        code = chr(ord("A") + i) if i < 26 else f"A{chr(ord('A') + i - 26)}"
        if key == "coalition":
            name, party = ("Liberal / The Nationals", "COAL") if len(labels) > 1 else (next(iter(labels)), party_key(next(iter(labels))))
        elif not key:
            name, party = f"Group {code}", "IND"
        else:
            name, party = next(iter(labels)), party_key(next(iter(labels)))
        g = {"code": code, "name": name, "party": party, "votes": votes,
             "pct": round(100 * votes / formal, 2) if formal else 0.0,
             "quotas": round(votes / quota, 2) if quota else 0.0}
        if names:
            g["won"] = won.get(i, 0)
        groups.append(g)
    for cand, (display, label) in names.items():
        elected.append(f"{display} ({party_key(label) if label.lower() not in VIC_COALITION else ('NAT' if 'national' in label.lower() else 'LIB')})")
    return sorted(groups, key=lambda g: -g["votes"]), elected


def build_vic2026_council():
    """The 2026 Legislative Council (upper house) count from the VEC's region pages: each region's groups with
    first-preference votes, share and quotas, plus the elected members once declared. None if there are no pages."""
    pages = sorted(VIC2026_COUNCIL_DIR.glob("*-region-results.html")) if VIC2026_COUNCIL_DIR.exists() else []
    regions, updated = [], None
    for f in pages:
        page = f.read_text()
        m = re.search(r"<h1[^>]*>\s*(.*?)\s+results", page, re.S | re.I)
        tables = re.findall(r"<table.*?</table>", page, re.S)
        if not m or not tables:
            continue
        formal = int(to_num(_stat(page, "Formal votes:")) or 0)
        groups, elected = _vic_council_groups(page, tables[0], formal)
        if not groups:
            print(f"{f.name}: no groups read from the VEC page; leaving this count out")
            continue
        enrolled = to_num(_stat(page, "Total enrolled voters:")) or 0
        total = to_num(_stat(page, "Total votes:").split("(")[0]) or 0
        upd = re.search(r"Last updated:\s*([^<]+)", page)
        if upd:
            updated = max(updated or "", upd.group(1).strip())
        regions.append({"name": re.sub(r"\s+Region$", "", _text(m.group(1))) , "seats": 5, "groups": groups,
                        "formal": formal,
                        "counted": round(100 * total / enrolled, 1) if enrolled else None,
                        "declared": len(elected) >= 5, "elected": elected})
    # Never publish a partial or empty chamber: a page the parser can't read leaves the last good file in place.
    if len(regions) != VIC_REGIONS:
        return None
    doc = {"id": "vic-2026", "house": "Legislative Council", "regions": regions, "updated": updated,
           "seats": sum(r["seats"] for r in regions)}
    add_abc_council_calls(doc, VIC2026_COUNCIL_DIR / "abc-lc-results.html")
    return doc


ABC_LC_URL = "https://www.abc.net.au/news/elections/vic/2026/guide/lc-results"
# ABC's party names on its results page, to the parties' keys here.
# "Liberal/National" is the joint ticket in country regions and the Liberals' own in Melbourne.
ABC_PARTY = {"liberal/national": ("COAL", "LIB", "NAT"), "liberal": ("LIB", "COAL"), "nationals": ("NAT", "COAL"),
             "labor": ("ALP",), "greens": ("GRN",), "one nation": ("ONP",), "shooters fishers": ("SFF",)}


def parse_abc_council(page):
    """ABC News' Legislative Council seat calls: {region name: {"calls": [(party, won, likely)], "inDoubt": n}},
    plus when ABC last updated them ("5:00pm, 16 Dec")."""
    regions = {}
    for card in re.findall(r'<div class="lcr-card">(.*?)</ul>', page, re.S):
        name = re.search(r"<h3>(.*?)</h3>", card, re.S)
        if not name:
            continue
        calls, doubt = [], 0
        for li in re.findall(r"<li[^>]*>(.*?)</li>", card, re.S):
            label, value = (list(map(_text, re.findall(r"<span>(.*?)</span>", li, re.S))) + ["", ""])[:2]
            m = re.fullmatch(r"(?:(\d+))?\s*(?:\+?\s*(\d+) likely)?", value.strip())
            if not m or not value.strip():
                continue
            won, likely = int(m.group(1) or 0), int(m.group(2) or 0)
            if label.lower() == "in doubt":
                doubt += won
            else:
                calls.append((label, won, likely))
        regions[_text(name.group(1))] = {"calls": calls, "inDoubt": doubt}
    upd = re.search(r'class="lcr-status">.*?Updated\s*([^<]+)', page, re.S)
    return regions, (upd.group(1).strip() if upd else None)


def add_abc_council_calls(doc, path):
    """Adds ABC News' seat calls (won / likely / in doubt) to each region of a live upper house count, matched to
    the region's groups by party (or by name for minor parties). Regions the VEC has declared keep its result."""
    if not path.exists():
        return
    calls, updated = parse_abc_council(path.read_text())
    used = 0
    for r in doc["regions"]:
        c = calls.get(r["name"])
        if not c or r["declared"]:
            continue
        out = []
        for label, won, likely in c["calls"]:
            keys = ABC_PARTY.get(label.lower(), ())
            g = next((g for g in r["groups"] if g["party"] in keys), None) or \
                next((g for g in r["groups"] if label.lower() in g["name"].lower()), None)
            if g is None:
                print(f"ABC call not matched in {r['name']}: {label}")
                continue
            out.append({"group": g["code"], "won": won, "likely": likely})
        r["calls"], r["inDoubt"] = out, c["inDoubt"]
        used += 1
    if used:
        doc.update({"callsSource": "ABC News", "callsUrl": ABC_LC_URL, "callsUpdated": updated})


def build_vic2026(prev_doc, geo=None):
    pages = sorted(VIC2026_DIR.glob("*-district-results.html"))
    if not pages:
        return None
    prev = {}
    for s in prev_doc["seats"]:
        for c in s["candidates"]:
            prev[(s["name"], c["party"])] = prev.get((s["name"], c["party"]), 0) + c["pct"]
    seats, updated = [], []
    for p in pages:
        seat, upd = parse_vec_district(p.read_text(), prev)
        if seat and seat["candidates"]:
            seats.append(seat)
            if upd:
                updated.append(upd)
    geo = geo or pick_boundaries("vic", 2026, [s["name"] for s in seats])
    doc = election_doc("vic-2026", "vic", "2026 Victorian State Election", 2026, "28 Nov 2026", geo, seats)
    doc["provisional"] = any(not s["declared"] for s in seats)
    doc["updated"] = max(updated, key=lambda u: u[-8:]) if updated else None  # latest hh:mm:ss today
    enrolled_share = [s["counted"] for s in seats if s.get("counted") is not None]
    doc["counted"] = round(sum(enrolled_share) / len(enrolled_share), 1) if enrolled_share else None
    return doc


# ---------------------------------------------------------------- NSW 2027 (live NSWEC pages)
# Pages saved by tools/fetch_nsw2027.py: <district>__fp.html, __tcp.html, __cc_fp_summary.html, __dop_dop.html,
# plus status.html and elected.html. Results are provisional until each district is declared.
NSW2027_DIR = RAW / "nsw2027"
# Once every district is declared, publish.py saves the finished results here (committed), and stops fetching.
NSW2027_FINAL = ROOT / "tools" / "data" / "live" / "nsw-2027-final.json"
TR_RE = re.compile(r"<tr[^>]*>(.*?)</tr>", re.S)


def _rows(table, headers=False):
    cell = HEAD_CELL_RE if headers else CELL_RE
    return [[_text(c) for c in cell.findall(r)] for r in TR_RE.findall(table)]


def nswec_name(raw):
    """'DAVERN Eli' -> 'Eli Davern'; 'VAN DER LAAN Jo-Anne' -> 'Jo-Anne Van Der Laan'."""
    # A nickname in brackets is the name they go by: "AMON Roderick (Rory)" -> "Rory Amon".
    nick = re.search(r"\(([^)]+)\)", raw)
    words = re.sub(r"\s*\([^)]*\)", "", raw).split()
    sur = []
    for w in words:
        letters = re.sub(r"^(Mc|Mac)", "", re.sub(r"[^A-Za-z]", "", w))   # "McKEOWN", "MacDONALD"
        if letters and letters == letters.upper() and (sur or len(letters) > 1 or len(words) == 1) and len(sur) < len(words) - 1:
            sur.append(w)
        else:
            break
    if not sur:
        return raw.title()
    given = nick.group(1) if nick else " ".join(words[len(sur):])
    return title_name(given, " ".join(sur).upper())


# The NSWEC prints registered party names ("The Liberal Party of Australia, New South Wales Division"); the initial
# count's pages also show a short form ("Liberal"). Both map to the party keys and the names used for 2023.
NSWEC_PARTIES = [  # (pattern, key, display name); first match wins
    (r"liberal democrat", "OTH", "Liberal Democrats"),
    (r"labor", "ALP", "Labor"),
    (r"liberal party of australia|^liberal$", "LIB", "Liberal"),
    (r"national", "NAT", "Nationals"),
    (r"greens", "GRN", "Greens"),
    (r"shooters", "SFF", "Shooters, Fishers and Farmers"),
    (r"one nation", "ONP", "One Nation"),
    (r"^independent$|^ind$|^$", "IND", "Independent"),
]


def _nswec_party(short, full):
    if not (full or short or "").strip():
        return "IND", "Independent"
    for raw in (full, short):
        low = clean_party(raw or "").lower().strip()
        if not low:
            continue
        for pat, key, name in NSWEC_PARTIES:
            if re.search(pat, low):
                return key, name
    # Another party: a tidy version of its name ("Sustainable Australia Party - Stop Overdevelopment / Corruption"
    # -> "Sustainable Australia", "Informed Medical Options Party (IMOP)" -> "Informed Medical Options").
    name = (full or short or "").split(" - ")[0]
    name = re.sub(r"\s*\([^)]*\)|\s+Incorporated$|\s+Inc\.?$", "", name)
    name = re.sub(r"\s+(NSW|New South Wales)\b", "", name)
    name = re.sub(r"\s+Party$", "", name).strip()
    return party_key(name), name or "Independent"


def _nswec_fp(page):
    """First preferences from a district's fp (or check count fp_summary) page: candidates, total votes, enrolled."""
    tables = re.findall(r"<table.*?</table>", page, re.S)
    cands = []
    if tables:
        for row in TR_RE.findall(tables[0]):
            tds = re.findall(r"<td([^>]*)>(.*?)</td>", row, re.S)
            if len(tds) < 3 or to_num(_text(tds[2][1])) is None:
                continue
            raw = _text(tds[0][1])
            if raw.upper().startswith("TOTAL"):
                continue
            title = re.search(r'title="([^"]*)"', tds[1][0])
            key, pname = _nswec_party(_text(tds[1][1]), html_lib.unescape(title.group(1)) if title else "")
            cands.append({"raw": raw, "name": nswec_name(raw), "party": key, "partyName": pname,
                          "votes": int(to_num(_text(tds[2][1])))})
    total = 0
    for t in tables[1:]:
        for cells in _rows(t, headers=True):
            if cells and cells[0].lower().startswith("total votes / ballot papers") or \
                    (cells and cells[0].lower().replace(" ", "") == "totalvotes/ballotpapers"):
                nums = [to_num(c) for c in cells[1:] if to_num(c) is not None and "%" not in c]
                if nums:
                    total = int(nums[-1])
                break
    m = re.search(r"Electors Enrolled[^<]*:\s*</strong>\s*([\d,]+)", page)
    enrolled = int(to_num(m.group(1))) if m else 0
    return cands, total, enrolled


def _nswec_tcp(tcp_page, dop_page, cands):
    """Two-candidate count: from the final distribution of preferences if done, else the TCP page."""
    by_raw = {c["raw"].upper(): c for c in cands}

    def cand_for(label):
        label = label.upper()
        return by_raw.get(label) or next((c for r, c in by_raw.items() if label.startswith(r)), None)

    if dop_page:
        out = []
        for t in re.findall(r"<table.*?</table>", dop_page, re.S):
            for cells in _rows(t):
                if len(cells) < 3 or "EXCLUDED" in cells:
                    continue
                c = cand_for(cells[0])
                if not c:
                    continue
                # Cells read "11,814", or "ELECTED 28,184" for the winner; the last count's total is the last number.
                nums = [to_num(re.sub(r"[A-Za-z ]", "", x)) for x in cells[1:] if "%" not in x]
                nums = [n for n in nums if n is not None]
                if nums:
                    out.append((c, int(nums[-1])))
        if len(out) == 2:
            return out
    if not tcp_page or "choose TCP candidates" in tcp_page:
        return []
    # A summary table listing the two finalists ("SURNAME Given | party | votes | %").
    for t in re.findall(r"<table.*?</table>", tcp_page, re.S):
        out = []
        for cells in _rows(t):
            if len(cells) >= 2 and (c := cand_for(cells[0])):
                nums = [to_num(x) for x in cells[1:] if "%" not in x and to_num(x) is not None]
                if nums:
                    out.append((c, int(nums[0])))
        if len(out) == 2:
            return out
    # Or a venue table with the two finalists as columns ("CLANCY (LIB)") and a "Total Votes" row.
    for t in re.findall(r"<table.*?</table>", tcp_page, re.S):
        rows = _rows(t, headers=True)
        head = next((r for r in rows if sum(1 for h in r if re.match(r"[A-Z'\- ]+\s*\(", h)) == 2), None)
        totals = [r for r in rows if r and r[0].lower().startswith("total")]
        if not head or not totals:
            continue
        cols = [(i, h.split("(")[0].strip()) for i, h in enumerate(head) if re.match(r"[A-Z'\- ]+\s*\(", h)]
        row = totals[-1] if not totals[-1][-1].endswith("%") else totals[0]
        out = []
        for i, sur in cols:
            c = next((c for r, c in by_raw.items() if r.startswith(sur.upper() + " ")), None)
            if c and i < len(row) and to_num(row[i]) is not None:
                out.append((c, int(to_num(row[i]))))
        if len(out) == 2:
            return out
    return []


def _nswec_updated(page):
    """'Page content last changed: 21/04/2023 20:10:00' -> 'Friday, 21 April 2023 20:10:00' (the app's format)."""
    from datetime import datetime
    m = re.search(r"Page content last changed:\s*(?:<br\s*/?>)?\s*(\d{2}/\d{2}/\d{4} \d{2}:\d{2}:\d{2})", page)
    if not m:
        return None
    d = datetime.strptime(m.group(1), "%d/%m/%Y %H:%M:%S")
    return f"{d:%A}, {d.day} {d:%B %Y %H:%M:%S}"


def parse_nswec_district(pages, statuses, elected_raw, prev_shares):
    """pages: {'fp': html, 'cc': html, 'tcp': html, 'dop': html} (missing ones absent)."""
    fp_page = pages.get("fp") or pages.get("cc")
    if not fp_page:
        return None, None
    m = re.search(r"State Electoral District of\s*([^<]+)", fp_page)
    if not m:
        return None, None
    name = _text(m.group(1))
    cands, total, enrolled = _nswec_fp(fp_page)
    if pages.get("cc"):
        cc, cc_total, cc_enrolled = _nswec_fp(pages["cc"])
        # The check count recounts everything; use it once it has caught up with the initial count.
        if cc and (cc_total >= total or any("check count complete" in s for s in statuses)):
            cands, total, enrolled = cc, cc_total, cc_enrolled or enrolled
    seat = {"name": name, "region": "NSW", "mapName": name, "key": name, "winner": None,
            "candidates": [{k: c[k] for k in ("name", "party", "partyName", "votes")} | {"swing": None, "elected": False}
                           for c in cands],
            "tcp": [{"name": c["name"], "party": c["party"], "partyName": c["partyName"], "votes": v, "swing": None}
                    for c, v in _nswec_tcp(pages.get("tcp"), pages.get("dop"), cands)]}
    finish_seat(seat)
    for c in seat["candidates"]:
        if c["party"] not in ("IND", "OTH") and (name, c["party"]) in prev_shares:
            c["swing"] = round(c["pct"] - prev_shares[(name, c["party"])], 1)
    seat["counted"] = round(100 * total / enrolled, 1) if enrolled and total else None
    if enrolled and total:
        seat["enrolled"], seat["totalVotes"] = enrolled, total
    declared = bool(elected_raw) or any("declared elected" in s for s in statuses)
    seat["declared"] = declared
    lead = seat["tcp"][0] if seat["tcp"] else (seat["candidates"][0] if seat["candidates"] else None)
    if not declared and len(seat["tcp"]) == 2 and len(seat["candidates"]) >= 2:
        pair = {c["name"] for c in seat["tcp"]}
        top2 = {c["name"] for c in seat["candidates"][:2]}
        if pair != top2:
            seat.pop("margin", None)
        if pair != top2 and seat["tcp"][0]["name"] != seat["candidates"][0]["name"]:
            lead = None
            seat["inDoubt"] = True
        elif seat["tcp"][0]["pct"] - 50 < 1 or (pair != top2 and wrong_pair_too_close(seat)):
            lead = None
            seat["tooClose"] = True
    elif not declared and not seat["tcp"] and len(seat["candidates"]) >= 2 and seat["candidates"][0]["pct"] < 50:
        # No preference count published yet, and nobody has half the first preferences: too early to call.
        lead = None
        seat["tooClose"] = True
    elif not declared and not seat["tcp"] and len(seat["candidates"]) >= 2:
        # No two-candidate count yet: a first-preference lead only counts if it's a clear majority.
        if seat["candidates"][0]["pct"] < 50:
            lead = None
            seat["tooClose"] = True
    if declared and elected_raw:
        en = nswec_name(elected_raw).lower()
        lead = next((c for c in seat["candidates"] if c["name"].lower() == en), lead)
    if lead:
        seat["winner"] = {"name": lead["name"], "party": lead["party"], "partyName": lead["partyName"]}
        for c in seat["candidates"]:
            c["elected"] = declared and c["name"] == lead["name"]
    return seat, _nswec_updated(fp_page)


def build_nsw2027(prev_doc, geo=None, src=None):
    src = Path(src) if src else NSW2027_DIR
    fps = sorted(src.glob("*__fp.html")) + sorted(src.glob("*__cc_fp_summary.html"))
    slugs = sorted({p.name.split("__")[0] for p in fps})
    if not slugs:
        return None
    prev = {}
    for s in prev_doc["seats"]:
        for c in s["candidates"]:
            prev[(s["name"], c["party"])] = prev.get((s["name"], c["party"]), 0) + c["pct"]
    status_rows = _rows((src / "status.html").read_text()) if (src / "status.html").exists() else []
    elected_rows = _rows((src / "elected.html").read_text()) if (src / "elected.html").exists() else []
    statuses = defaultdict(list)
    for r in status_rows:
        if len(r) >= 2:
            statuses[r[0].lower()].append(r[1].lower())
    elected = {r[0].lower(): r[1] for r in elected_rows if len(r) >= 2 and r[0] and r[1]}
    seats, updated = [], []
    for slug in slugs:
        pages = {}
        for key, suffix in (("fp", "fp"), ("cc", "cc_fp_summary"), ("tcp", "tcp"), ("dop", "dop_dop")):
            f = src / f"{slug}__{suffix}.html"
            if f.exists():
                pages[key] = f.read_text()
        m = re.search(r"State Electoral District of\s*([^<]+)", pages.get("fp") or pages.get("cc") or "")
        dname = _text(m.group(1)).lower() if m else slug.replace("-", " ")
        seat, upd = parse_nswec_district(pages, statuses.get(dname, []), elected.get(dname), prev)
        if seat and seat["candidates"]:
            seats.append(seat)
            if upd:
                updated.append(upd)
    geo = geo or pick_boundaries("nsw", 2027, [s["name"] for s in seats])
    doc = election_doc("nsw-2027", "nsw", "2027 New South Wales State Election", 2027, "13 Mar 2027", geo, seats)
    doc["provisional"] = any(not s["declared"] for s in seats)
    # Latest "page last changed" time across districts (they're all dd/mm/yyyy, so compare as dates).
    from datetime import datetime
    when = [(datetime.strptime(u.split(", ", 1)[1], "%d %B %Y %H:%M:%S"), u) for u in updated]
    doc["updated"] = max(when)[1] if when else None
    share = [s["counted"] for s in seats if s.get("counted") is not None]
    doc["counted"] = round(sum(share) / len(share), 1) if share else None
    return doc


# ---------------------------------------------------------------- federal live count (AEC tally room CSVs)
# Files saved by tools/fetch_aec_live.py: event.txt and the tally room's CSV downloads for that event.
# The election's id ("fed-2028") and title come from the files' title line; polling day is the Saturday on or before
# the first file the count produced (kept in tools/data/live/fed-<year>-date.txt, since later files are newer).
FEDLIVE_DIR = RAW / "fedlive"
LIVE_DATA = ROOT / "tools" / "data" / "live"
FED_LIVE_GEO = "fed2025"   # newest federal boundaries the app has; a redistribution before the election needs new ones


def _aec_csv(path):
    """(title line, rows) of an AEC CSV download, or (None, []) if it's missing."""
    if not path.exists():
        return None, []
    with open(path, newline="", encoding="utf-8-sig") as f:
        title = next(f, "")
        return title.strip(), list(csv.DictReader(f))


def aec_generated(title):
    """'… Generated:2025-05-04T00:25:22 …' -> datetime (AEC's local time, Canberra)."""
    from datetime import datetime
    m = re.search(r"Generated:(\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d)", title or "")
    return datetime.strptime(m.group(1), "%Y-%m-%dT%H:%M:%S") if m else None


def polling_day(generated):
    """The Saturday on or before the count's first file (counting starts at 6 pm on polling day)."""
    from datetime import timedelta
    d = generated.date() - timedelta(days=(generated.weekday() - 5) % 7)
    return f"{d.day} {d.strftime('%b %Y')}"


def parse_aec_division(name, state, fp_rows, tcp_rows, elected_row, enrolled):
    """One division from its rows in the first-preference and TCP files. Mirrors LiveResults.parseAECDivision."""
    informal = sum(int(r["TotalVotes"] or 0) for r in fp_rows if r["CandidateID"] == "999"
                   or r["Surname"].strip().lower() == "informal")
    cands = [r for r in fp_rows if r["CandidateID"] != "999" and r["Surname"].strip().lower() != "informal"]
    seat = {"name": name, "region": state, "mapName": name, "key": FED_RENAMES.get(name, name), "winner": None,
            "counter": "AEC",
            "candidates": [{"name": title_name(r["GivenNm"], r["Surname"]), "party": party_key(r["PartyAb"]),
                            "partyName": r["PartyNm"] or "Independent", "votes": int(r["TotalVotes"] or 0),
                            "swing": to_num(r["Swing"]), "elected": False, "_id": r["CandidateID"]} for r in cands],
            "tcp": [{"name": title_name(r["GivenNm"], r["Surname"]), "party": party_key(r["PartyAb"]),
                     "partyName": r["PartyNm"] or "Independent", "votes": int(r["TotalVotes"] or 0),
                     "swing": to_num(r["Swing"]), "_id": r["CandidateID"]} for r in tcp_rows]}
    finish_seat(seat)
    total = seat["formal"] + informal
    seat["counted"] = round(100 * total / enrolled, 1) if enrolled and total else None
    if enrolled and total:
        seat["enrolled"], seat["totalVotes"] = enrolled, total
    elected_id = elected_row["CandidateID"] if elected_row else next(
        (r["CandidateID"] for r in cands if r["Elected"] == "Y"), None)
    declared = elected_id is not None
    seat["declared"] = declared
    tcp_total = sum(c["votes"] for c in seat["tcp"])
    lead = seat["tcp"][0] if tcp_total else (seat["candidates"][0] if seat["candidates"] else None)
    if not declared and seat["tcp"] and not tcp_total:
        # The AEC has picked a new pair (or not started its preference count) and reset it to zero.
        seat.pop("margin", None)
        if len(seat["candidates"]) >= 2 and seat["candidates"][0]["pct"] < 50:
            lead, seat["inDoubt"], seat["tcpPending"] = None, True, True
    elif not declared and len(seat["tcp"]) == 2 and len(seat["candidates"]) >= 2:
        pair = {c["_id"] for c in seat["tcp"]}
        top2 = {c["_id"] for c in seat["candidates"][:2]}
        if pair != top2:
            seat.pop("margin", None)
        if pair != top2 and seat["tcp"][0]["_id"] != seat["candidates"][0]["_id"]:
            lead = None
            seat["inDoubt"] = True
        elif seat["tcp"][0]["pct"] - 50 < 1 or (pair != top2 and wrong_pair_too_close(seat)):
            lead = None
            seat["tooClose"] = True
    elif not declared and not seat["tcp"] and len(seat["candidates"]) >= 2 and seat["candidates"][0]["pct"] < 50:
        # No preference count published yet, and nobody has half the first preferences: too early to call.
        lead = None
        seat["tooClose"] = True
    elif not declared and not seat["tcp"] and len(seat["candidates"]) >= 2 and seat["candidates"][0]["pct"] < 50:
        lead = None
        seat["tooClose"] = True
    if declared:
        lead = next((c for c in seat["candidates"] if c["_id"] == elected_id), lead)
    if lead:
        seat["winner"] = {"name": lead["name"], "party": lead["party"], "partyName": lead["partyName"]}
        for c in seat["candidates"]:
            c["elected"] = declared and c["_id"] == lead["_id"]
    for c in seat["candidates"] + seat["tcp"]:
        c.pop("_id", None)
    return seat


def build_fed_live(src=None):
    """The federal count saved by fetch_aec_live.py, as an election document (None if there isn't one)."""
    src = Path(src) if src else FEDLIVE_DIR
    if not (src / "event.txt").exists():
        return None
    ev = (src / "event.txt").read_text().strip()
    title, fp = _aec_csv(src / f"HouseFirstPrefsByCandidateByVoteTypeDownload-{ev}.csv")
    m = re.match(r"(\d{4}) Federal Election", title or "")
    if not fp or not m:
        return None
    year = int(m.group(1))
    tcp_title, tcp = _aec_csv(src / f"HouseTcpByCandidateByVoteTypeDownload-{ev}.csv")
    el_title, elected = _aec_csv(src / f"HouseMembersElectedDownload-{ev}.csv")
    _, enrol = _aec_csv(src / f"GeneralEnrolmentByDivisionDownload-{ev}.csv")
    enrolled = {r["DivisionNm"]: int(r["Enrolment"] or 0) for r in enrol}
    by_div, tcp_by_div = defaultdict(list), defaultdict(list)
    for r in fp:
        by_div[(r["DivisionNm"], r["StateAb"])].append(r)
    for r in tcp:
        tcp_by_div[r["DivisionNm"]].append(r)
    won = {r["DivisionNm"]: r for r in elected}
    seats = [parse_aec_division(n, st, rows, tcp_by_div.get(n, []), won.get(n), enrolled.get(n))
             for (n, st), rows in by_div.items()]
    seats = [s for s in seats if s["candidates"]]
    gen = aec_generated(title)
    date_file = LIVE_DATA / f"fed-{year}-date.txt"
    date = date_file.read_text().strip() if date_file.exists() else (polling_day(gen) if gen else None)
    doc = election_doc(f"fed-{year}", "federal", f"{year} Federal Election", year, date, FED_LIVE_GEO, seats)
    doc["provisional"] = any(not s["declared"] for s in seats)
    newest = max((g for g in map(aec_generated, (title, tcp_title, el_title)) if g), default=None)
    doc["updated"] = newest.strftime("%A, %-d %B %Y %H:%M:%S") if newest else None
    share = [s["counted"] for s in seats if s.get("counted") is not None]
    doc["counted"] = round(sum(share) / len(share), 1) if share else None
    doc["aecEvent"] = ev
    return doc


# The Senate count, from the same tally room (fetch_aec_live.py saves its CSVs alongside the House ones):
#   SenateFirstPrefsByStateByVoteTypeDownload   first preferences by candidate, with each group's ticket votes
#   SenateVotesCountedByStateDownload           enrolment and votes counted by state
#   SenateSenatorsElectedDownload               senators elected, filled in as each state is declared
# Until a state is declared, seats come from full quotas of first preferences (the app's live upper house view).
# Once every state is declared the whole Senate is worked out: the senators elected now plus the state senators
# elected at the election before (six-year terms), as they were elected. A hand-checked tools/data/upper file for
# the same election replaces it when added (publish.py publishes those after this).
SENATE_STATES = [("NSW", "New South Wales", 6), ("VIC", "Victoria", 6), ("QLD", "Queensland", 6),
                 ("WA", "Western Australia", 6), ("SA", "South Australia", 6), ("TAS", "Tasmania", 6),
                 ("ACT", "Australian Capital Territory", 2), ("NT", "Northern Territory", 2)]
SENATE_SEATS = 76
SENATE_LABELS = {"ALP": "Labor", "LIB": "Liberal", "NAT": "Nationals", "LNP": "LNP", "CLP": "Country Liberal",
                 "GRN": "Greens", "ONP": "One Nation", "JLN": "Jacqui Lambie Network", "UAP": "United Australia",
                 "COAL": "Liberal / Nationals", "KAP": "Katter's Australian", "SFF": "Shooters, Fishers and Farmers",
                 "CA": "Centre Alliance"}


def fed_senate_final_path(year):
    return LIVE_DATA / f"council-fed-{year}-final.json"


def senate_party(name):
    """A Senate group's ticket name -> party key ('Liberal & Nationals' and the like are joint Coalition tickets)."""
    n = re.sub(r"\s*\([^)]*\)(\s+(Branch|Inc\.?))?$", "", (name or "").strip())
    if re.search(r"(?i)liberal\s*(&|/|and)\s*(the\s+)?nationals", n):
        return "COAL"
    if re.fullmatch(r"(?i)liberal national party( of queensland)?", n):
        return "LNP"
    return party_key(n)


def build_fed_senate_live(src=None, prev_council=None):
    """The Senate count saved by fetch_aec_live.py, as an upper house document (None if there isn't one).
    prev_council: the previous election's Senate document, for the senators who aren't up for election."""
    src = Path(src) if src else FEDLIVE_DIR
    if not (src / "event.txt").exists():
        return None
    ev = (src / "event.txt").read_text().strip()
    title, rows = _aec_csv(src / f"SenateFirstPrefsByStateByVoteTypeDownload-{ev}.csv")
    m = re.match(r"(\d{4}) Federal Election", title or "")
    if not rows or not m:
        return None
    year = int(m.group(1))
    _, counted = _aec_csv(src / f"SenateVotesCountedByStateDownload-{ev}.csv")
    el_title, elected = _aec_csv(src / f"SenateSenatorsElectedDownload-{ev}.csv")
    counted = {r["StateAb"]: r for r in counted}
    regions, composition = [], defaultdict(int)
    labels = {}
    for ab, name, seats in SENATE_STATES:
        groups = {}
        for r in rows:
            if r["StateAb"] != ab:
                continue
            g = groups.setdefault(r["Group"], {"code": r["Group"], "ticket": None, "votes": 0, "members": []})
            g["votes"] += int(r["TotalVotes"] or 0)
            if r["BallotPosition"] == "0":
                g["ticket"] = r["PartyName"].strip()
            else:
                g["members"].append((r["CandidateDetails"], r["PartyName"].strip()))
        formal = sum(g["votes"] for g in groups.values())
        if not formal:
            continue
        won_here = [e for e in elected if e["StateAb"] == ab]
        seats = max(seats, len(won_here))   # 12 a state after a double dissolution
        quota = formal / (seats + 1)
        out = []
        for code, g in groups.items():
            names = {f"{given.strip()} {sur.strip().title()}".lower() for d, _ in g["members"] if "," in d
                     for sur, given in [d.split(",", 1)]}
            if code == "UG":
                gname, party, label = "Ungrouped", "IND", None
            elif not g["ticket"]:
                gname, party, label = f"Group {code}", "IND", None   # an unnamed group of independents
            elif g["ticket"].lower() in names:
                # A group named after its lead candidate (David Pocock): shown under that name.
                gname = g["ticket"]
                party, label = "IND", gname
            else:
                gname, party = g["ticket"], senate_party(g["ticket"])
                # Known parties by their short name; others (and UAP's successors) by their own ticket name.
                label = gname if party in ("OTH", "UAP") else SENATE_LABELS.get(party, gname)
            out.append({"code": code, "name": gname, "party": party, "label": label, "votes": g["votes"],
                        "pct": pct(g["votes"], formal), "quotas": round(g["votes"] / quota, 2), "members": g["members"]})
        out.sort(key=lambda g: -g["votes"])
        declared = len(won_here) >= seats
        names_elected = []
        if declared:
            for g in out:
                g["won"] = 0
            for e in sorted(won_here, key=lambda e: int(e["ElectedOrder"] or 0)):
                full = title_name(e["GivenNm"], e["Surname"])
                key = f"{e['Surname'].strip().upper()}, {e['GivenNm'].strip()}".upper()
                g = next((g for g in out if any(d.upper() == key for d, _ in g["members"])), None)
                party = "IND" if g and g["party"] == "IND" else party_key(e["PartyAb"])
                if party == "OTH" and g and g["party"] not in ("COAL",):
                    party = g["party"]
                if g:
                    g["won"] += 1
                names_elected.append(f"{full} ({party})")
                ckey = (party, full if party == "IND" else (g["name"] if g else full) if party == "OTH"
                        else SENATE_LABELS.get(party, party))
                composition[ckey] += 1
        for g in out:
            g.pop("members")
        c = counted.get(ab)
        regions.append({"name": name, "seats": seats, "groups": out, "formal": formal,
                        "counted": float(c["TotalPercentage"]) if c and c.get("TotalPercentage") else None,
                        "declared": declared, "elected": names_elected})
    if not regions:
        return None
    gens = [g for g in map(aec_generated, (title, el_title)) if g]
    doc = {"id": f"fed-{year}", "house": "Senate", "seats": SENATE_SEATS,
           "up": sum(r["seats"] for r in regions), "regions": regions,
           "updated": max(gens).strftime("%A, %-d %B %Y %H:%M:%S") if gens else None,
           "source": "Australian Electoral Commission", "sourceUrl": "https://tallyroom.aec.gov.au/",
           "aecEvent": ev}
    if len(regions) == len(SENATE_STATES) and all(r["declared"] for r in regions) and prev_council and doc["up"] < SENATE_SEATS:
        # Senators not up for election: the state senators elected last time (six-year terms), as elected.
        for r in prev_council.get("regions") or []:
            if r["seats"] < 6:
                continue   # territory senators serve one term
            for s in r.get("elected") or []:
                mm = re.match(r"(.*) \(([A-Z]+)\)$", s)
                if mm:
                    party = mm.group(2)
                    composition[(party, mm.group(1) if party in ("IND", "OTH") else SENATE_LABELS.get(party, party))] += 1
        if sum(composition.values()) == SENATE_SEATS:
            doc["composition"] = [{"party": p, "label": l, "seats": n}
                                  for (p, l), n in sorted(composition.items(), key=lambda kv: -kv[1])]
    return doc


# ---------------------------------------------------------------- Queensland 2028 (live ECQ JSON)
# Files saved by tools/fetch_qld2028.py: event.json, electorates.json, status.json, declared_candidates.json and
# <electorate>__<count>.json (count: preliminary / primary for first preferences, indicative / preference for the
# two-candidate count). Results are provisional until each electorate is declared.
QLD2028_DIR = RAW / "qld2028"
QLD2028_FINAL = LIVE_DATA / "qld-2028-final.json"
ECQ_NAMES = {"ALP": "Labor", "LNP": "Liberal National", "GRN": "Greens", "ONP": "One Nation",
             "KAP": "Katter's Australian", "IND": "Independent"}


def ecq_party(code, name):
    """ECQ party code / registered name -> (key, display name)."""
    key = party_key(code) if code else ("IND" if not name or name.lower() == "independent" else party_key(name))
    if key in ECQ_NAMES:
        return key, ECQ_NAMES[key]
    tidy = re.sub(r"\s*\((?:Queensland|Qld|QLD)\)|\s+Queensland$|\s+Party$", "", code or name or "").strip()
    return key, tidy or "Independent"


def ecq_updated(stamps):
    """Latest ECQ 'lastUpdated' ('2024-11-13T14:43:03.615625+10:00'), in Sydney time like the other counts."""
    from datetime import datetime
    from zoneinfo import ZoneInfo
    when = [datetime.fromisoformat(s) for s in stamps if s]
    return max(when).astimezone(ZoneInfo("Australia/Sydney")).strftime("%A, %-d %B %Y %H:%M:%S") if when else None


def parse_ecq_electorate(name, enrolled, fp, tcp, declared_order, prev_shares):
    """One electorate from its first-preference count (preliminary or primary) and two-candidate count
    (indicative or preference). Mirrors LiveResults.parseECQElectorate."""
    def cand(c, votes):
        key, pname = ecq_party(c.get("partyCode"), c.get("party"))
        return {"name": _vec_name(c.get("ballotName") or c.get("candidateName", "")), "party": key, "partyName": pname,
                "votes": votes, "_order": c.get("ballotOrderNumber") or c.get("candidateBallotOrder")}
    seat = {"name": name, "region": "QLD", "mapName": name, "key": name, "winner": None,
            "candidates": [cand(c, c.get("count") or 0) | {"swing": None, "elected": False} for c in fp.get("candidates", [])],
            "tcp": [cand(c, c.get("count") or 0) | {"swing": None} for c in (tcp or {}).get("candidates", [])]}
    finish_seat(seat)
    for c in seat["candidates"]:
        if c["party"] not in ("IND", "OTH") and (name, c["party"]) in prev_shares:
            c["swing"] = round(c["pct"] - prev_shares[(name, c["party"])], 1)
    total = fp.get("totalVotes") or 0
    seat["counted"] = round(100 * total / enrolled, 1) if enrolled and total else None
    if enrolled and total:
        seat["enrolled"], seat["totalVotes"] = enrolled, total
    declared = declared_order is not None
    seat["declared"] = declared
    tcp_total = sum(c["votes"] for c in seat["tcp"])
    lead = seat["tcp"][0] if tcp_total else (seat["candidates"][0] if seat["candidates"] else None)
    if not declared and len(seat["tcp"]) == 2 and tcp_total and len(seat["candidates"]) >= 2:
        pair = {c["_order"] for c in seat["tcp"]}
        top2 = {c["_order"] for c in seat["candidates"][:2]}
        if pair != top2:
            seat.pop("margin", None)
        if pair != top2 and seat["tcp"][0]["_order"] != seat["candidates"][0]["_order"]:
            lead = None
            seat["inDoubt"] = True
        elif seat["tcp"][0]["pct"] - 50 < 1 or (pair != top2 and wrong_pair_too_close(seat)):
            lead = None
            seat["tooClose"] = True
    elif not declared and not seat["tcp"] and len(seat["candidates"]) >= 2 and seat["candidates"][0]["pct"] < 50:
        # No preference count published yet, and nobody has half the first preferences: too early to call.
        lead = None
        seat["tooClose"] = True
    elif not declared and not tcp_total and len(seat["candidates"]) >= 2 and seat["candidates"][0]["pct"] < 50:
        seat.pop("margin", None)
        lead = None
        seat["tooClose"] = True
    if declared:
        lead = next((c for c in seat["candidates"] if c["_order"] == declared_order), lead)
    if lead:
        seat["winner"] = {"name": lead["name"], "party": lead["party"], "partyName": lead["partyName"]}
        for c in seat["candidates"]:
            c["elected"] = declared and c["_order"] == lead["_order"]
    for c in seat["candidates"] + seat["tcp"]:
        c.pop("_order", None)
    return seat


def build_qld2028(prev_doc, geo=None, src=None):
    src = Path(src) if src else QLD2028_DIR
    if not (src / "electorates.json").exists():
        return None
    event = json.loads((src / "event.json").read_text()) if (src / "event.json").exists() else {}
    read = lambda f: json.loads((src / f).read_text()) if (src / f).exists() else {}
    electorates = [e for e in read("electorates.json").get("electorates", []) if e.get("contestType") == "State"]
    declared = {d["electorateStub"]: d.get("declaredCandidateBallotOrder")
                for d in read("declared_candidates.json").get("declaredCandidates", []) if d.get("contest") == "state"}
    prev = {}
    for s in prev_doc["seats"]:
        for c in s["candidates"]:
            prev[(s["name"], c["party"])] = prev.get((s["name"], c["party"]), 0) + c["pct"]
    seats, stamps = [], []
    for e in electorates:
        el = e["stub"]
        primary, prelim = read(f"{el}__primary.json"), read(f"{el}__preliminary.json")
        tcp = read(f"{el}__preference.json") or read(f"{el}__indicative.json")
        # The official recount, once it has caught up with election night's count (it removes votes counted twice,
        # so it can end a little below it) or preferences are being distributed.
        if primary.get("candidates") and (not prelim.get("candidates") or tcp.get("preferenceDistributionDetails")
                                          or (primary.get("totalVotes") or 0) >= 0.99 * (prelim.get("totalVotes") or 0)):
            fp = primary
        elif prelim.get("candidates"):
            fp = prelim
        else:
            continue
        seat = parse_ecq_electorate(e["electorateName"], e.get("enrolment"), fp, tcp, declared.get(el), prev)
        if seat["candidates"]:
            seats.append(seat)
            stamps += [fp.get("lastUpdated"), (tcp or {}).get("lastUpdated")]
    if not seats:
        return None
    year = event.get("electionDate3") or 2028
    date = (f"{event['electionDate1']} {event['electionDate2'][:3]} {year}" if event.get("electionDate1")
            else "28 Oct 2028")
    geo = geo or pick_boundaries("qld", year, [s["name"] for s in seats])
    doc = election_doc(f"qld-{year}", "qld", f"{year} Queensland State Election", year, date, geo, seats)
    doc["provisional"] = any(not s["declared"] for s in seats)
    doc["updated"] = ecq_updated(stamps)
    share = [s["counted"] for s in seats if s.get("counted") is not None]
    doc["counted"] = round(sum(share) / len(share), 1) if share else None
    return doc


# ---------------------------------------------------------------- WA 2029 (live WAEC JSON)
# Files saved by tools/fetch_wa2029.py: event.json, LACandidateParty.json, LAVoteSummary.json, LAElectedMembers.json and
# <district code>__results.json. Results are provisional until each district is declared.
WA2029_DIR = RAW / "wa2029"
WA2029_FINAL = LIVE_DATA / "wa-2029-final.json"
WAEC_PARTIES = {  # the WAEC's party abbreviations -> (key, display name), as the 2025 results name them
    "ALP": ("ALP", "Labor"), "LIB": ("LIB", "Liberal"), "NATS": ("NAT", "Nationals"), "GRN": ("GRN", "Greens"),
    "PHON": ("ONP", "One Nation"), "SFF": ("SFF", "Shooters, Fishers and Farmers"), "IND": ("IND", "Independent"),
    "": ("IND", "Independent"), "AC": ("OTH", "Christians"), "AJP": ("OTH", "Animal Justice"),
    "LCWA": ("OTH", "Legalise Cannabis"), "Libertarian": ("OTH", "Libertarian"), "SPPk": ("OTH", "Stop Pedophiles"),
    "SAP": ("OTH", "Sustainable Australia"),
}


def waec_party(abbr, full):
    """Party abbreviation (from a district's results) and registered name (from the candidate list) -> (key, name)."""
    if (abbr or "") in WAEC_PARTIES:
        return WAEC_PARTIES[abbr or ""]
    if not full or full in ("(No Party Designation)", "Independent"):
        return "IND", "Independent"
    name = re.sub(r"^The\s+|\s*\((?:WA)\)|\s+(?:WA|Western Australia)\b|\s+Inc\.?$|\s+Party$", "", full).strip()
    return party_key(name), name


def waec_updated(stamps):
    """Latest WAEC version date ('2025-03-08T21:42:28.387', Perth time), in Sydney time like the other counts."""
    from datetime import datetime
    from zoneinfo import ZoneInfo
    when = [datetime.fromisoformat(s[:19]).replace(tzinfo=ZoneInfo("Australia/Perth")) for s in stamps if s]
    return max(when).astimezone(ZoneInfo("Australia/Sydney")).strftime("%A, %-d %B %Y %H:%M:%S") if when else None


def parse_waec_district(name, results, full_names, summary, elected, prev_shares):
    """One district from its results file, with full names and parties from the candidate list ({surname: [(full
    name, registered party)]}), its row of the vote summary and its declared member ('LEARY, Scott', or None).
    Mirrors LiveResults.parseWAECDistrict."""
    def cand(surname, abbr, order, votes):
        options = full_names.get(surname.upper(), [])
        full, registered = options.pop(0) if len(options) > 1 else (options[0] if options else (surname, ""))
        key, pname = waec_party(abbr, registered)
        return {"name": _vec_name(full), "party": key, "partyName": pname, "votes": votes, "_order": order,
                "_label": f"{surname} - {abbr or ''}".strip().upper()}
    full_names = {k: list(v) for k, v in full_names.items()}
    seat = {"name": name, "region": "WA", "mapName": name, "key": name, "winner": None, "counter": "WAEC",
            "candidates": [cand(c["BALLOT_PAPER_NAME"], c.get("PARTY_AFFILIATION"), c.get("Ballot_Paper_Order"),
                                c.get("Votes_Counted") or 0) | {"swing": None, "elected": False}
                           for c in results.get("resultsCandidates") or []],
            "tcp": []}
    by_label = {c["_label"]: c for c in seat["candidates"]}
    for t in results.get("results2CP") or []:
        label = (t.get("Ballot_Paper_Name") or "").strip().upper()
        c = by_label.get(label) or next((x for x in seat["candidates"]
                                         if label.split(" - ")[0] == x["_label"].split(" - ")[0]), None)
        if c:
            seat["tcp"].append({k: c[k] for k in ("name", "party", "partyName", "_order")}
                               | {"votes": t.get("Votes_Counted") or 0, "swing": None})
    finish_seat(seat)
    for c in seat["candidates"]:
        if c["party"] not in ("IND", "OTH") and (name, c["party"]) in prev_shares:
            c["swing"] = round(c["pct"] - prev_shares[(name, c["party"])], 1)
    enrolled = summary.get("NUMBER_ELECTORS") or 0
    total = (summary.get("FORMAL_LAST_PUBLISHED_NUMBER_ENTERED") or 0) + (summary.get("INFORMAL_LAST_PUBLISHED_NUMBER_ENTERED") or 0)
    if enrolled and total:
        seat["enrolled"], seat["totalVotes"] = enrolled, total
        seat["counted"] = round(100 * total / enrolled, 1)
    declared = (summary.get("ELECTION_STATUS") or "").lower() == "results declared" or bool(elected)
    seat["declared"] = declared
    tcp_total = sum(c["votes"] for c in seat["tcp"])
    lead = seat["tcp"][0] if tcp_total else (seat["candidates"][0] if seat["candidates"] else None)
    if not declared and len(seat["tcp"]) == 2 and tcp_total and len(seat["candidates"]) >= 2:
        pair = {c["_order"] for c in seat["tcp"]}
        top2 = {c["_order"] for c in seat["candidates"][:2]}
        if pair != top2:
            seat.pop("margin", None)
        if pair != top2 and seat["tcp"][0]["_order"] != seat["candidates"][0]["_order"]:
            lead = None
            seat["inDoubt"] = True
        elif seat["tcp"][0]["pct"] - 50 < 1 or (pair != top2 and wrong_pair_too_close(seat)):
            lead = None
            seat["tooClose"] = True
    elif not declared and not seat["tcp"] and len(seat["candidates"]) >= 2 and seat["candidates"][0]["pct"] < 50:
        # No preference count published yet, and nobody has half the first preferences: too early to call.
        lead = None
        seat["tooClose"] = True
    elif not declared and len(seat["tcp"]) == 2 and not tcp_total:
        # The WAEC has set up its preference count between a new pair and not counted it yet.
        seat.pop("margin", None)
        lead = None
        seat["tcpPending"] = True
        seat["inDoubt"] = True
    elif not declared and not tcp_total and len(seat["candidates"]) >= 2 and seat["candidates"][0]["pct"] < 50:
        seat.pop("margin", None)
        lead = None
        seat["tooClose"] = True
    if declared and elected:
        sur = elected.split(",")[0].strip().upper()
        lead = next((c for c in seat["candidates"] if c["_label"].split(" - ")[0] == sur), lead)
    if lead:
        seat["winner"] = {"name": lead["name"], "party": lead["party"], "partyName": lead["partyName"]}
        for c in seat["candidates"]:
            c["elected"] = declared and c["_order"] == lead["_order"]
    for c in seat["candidates"] + seat["tcp"]:
        c.pop("_order", None)
        c.pop("_label", None)
    return seat


def build_wa2029(prev_doc, geo=None, src=None):
    src = Path(src) if src else WA2029_DIR
    if not (src / "LAVoteSummary.json").exists():
        return None
    read = lambda f: json.loads((src / f).read_text()) if (src / f).exists() else {}
    event = read("event.json")
    names = defaultdict(lambda: defaultdict(list))   # code -> surname -> [(full name, party)]
    for c in read("LACandidateParty.json").get("LACandidateParty") or []:
        full = c.get("BALLOT_PAPER_NAME") or ""
        names[c.get("ELECTORATE_CODE")][full.split(",")[0].strip().upper()].append((full, c.get("PARTY_AFFILIATION")))
    elected = {m["ELECTORATE_CODE"]: m["BALLOT_PAPER_NAME"] for m in read("LAElectedMembers.json").get("LAElectedMembers") or []
               if m.get("OFFICE_NAME") == "Legislative Assembly" and (m.get("APPOINTMENT_STATUS") or "").lower() == "elected"}
    prev = {}
    for s in prev_doc["seats"]:
        for c in s["candidates"]:
            prev[(s["name"], c["party"])] = prev.get((s["name"], c["party"]), 0) + c["pct"]
    seats, stamps = [], []
    for row in read("LAVoteSummary.json").get("LAVoteSummary") or []:
        code = row.get("ELECTORATE_CODE")
        results = read(f"{code}__results.json")
        if not results.get("resultsCandidates"):
            continue
        seat = parse_waec_district(row["ELECTORATE_NAME"], results, names[code], row, elected.get(code), prev)
        if seat["candidates"]:
            seats.append(seat)
            stamps += [v.get("LatestVersionDate") for v in results.get("version") or []]
    if not seats:
        return None
    year = int(event.get("Year") or 2029)
    date = "10 Mar 2029" if year == 2029 else str(year)
    geo = geo or pick_boundaries("wa", year, [s["name"] for s in seats])
    doc = election_doc(f"wa-{year}", "wa", f"{year} Western Australian State Election", year, date, geo, seats)
    doc["provisional"] = any(not s["declared"] for s in seats)
    doc["updated"] = waec_updated(stamps)
    share = [s["counted"] for s in seats if s.get("counted") is not None]
    doc["counted"] = round(sum(share) / len(share), 1) if share else None
    return doc


# ---------------------------------------------------------------- SA 2030 (live ECSA results API)
# Files saved by tools/fetch_sa2030.py: event.json (from ElectionDates), HAStatic.json (enrolment and candidates) and
# HAChange.json (the count). A candidate's first preferences are their polling place votes plus declaration and
# absent votes; the indicative two-candidate count adds up the same way. Once preferences are distributed,
# finalDistribution says who's elected and the final two-candidate result.
SA2030_DIR = RAW / "sa2030"
SA2030_FINAL = LIVE_DATA / "sa-2030-final.json"
ECSA_PARTIES = {  # ECSA's party ids -> (key, display name), as the 2026 results name them
    "ALP": ("ALP", "Labor"), "LIB": ("LIB", "Liberal"), "GRN": ("GRN", "Greens"), "ONP": ("ONP", "One Nation"),
    "NAT": ("NAT", "Nationals"), "IND": ("IND", "Independent"), "": ("IND", "Independent"),
    "AFP": ("OTH", "Australian Family"), "AJP": ("OTH", "Animal Justice"), "FFP": ("OTH", "Family First"),
    "FGA": ("OTH", "Fair Go for Australians"), "LCP": ("OTH", "Legalise Cannabis"), "RCH": ("OTH", "Real Change SA"),
    "SAB": ("OTH", "SA-Best"), "UVA": ("OTH", "United Voice Australia"),
}


def ecsa_party(pid, name):
    if (pid or "") in ECSA_PARTIES:
        return ECSA_PARTIES[pid or ""]
    if not name or name.lower() == "independent":
        return "IND", "Independent"
    clean = re.sub(r"^The\s+|\s+(?:South Australia|SA)\b|\s+Party$", "", name.strip()).strip()
    return party_key(clean), clean


def ecsa_updated(stamp):
    """ECSA's lastUpdated ('2026-03-21T21:42:28.387', Adelaide time) in Sydney time like the other counts."""
    from datetime import datetime
    from zoneinfo import ZoneInfo
    if not stamp:
        return None
    when = datetime.fromisoformat(stamp[:19]).replace(tzinfo=ZoneInfo("Australia/Adelaide"))
    return when.astimezone(ZoneInfo("Australia/Sydney")).strftime("%A, %-d %B %Y %H:%M:%S")


def ecsa_key(name):
    """'CASEY, Dan' and 'Dan CASEY' -> the same key."""
    sur, _, given = name.partition(",")
    full = f"{given} {sur}" if given else name
    return "".join(sorted(re.sub(r"[^a-z ]", "", full.lower()).split()))


def parse_ecsa_district(static, change, prev_shares):
    """One district: its candidates and enrolment (HAStatic) and its count (HAChange). Mirrors
    LiveResults.parseECSADistrict."""
    name = static["districtName"]
    seat = {"name": name, "region": "SA", "mapName": name, "key": name, "winner": None, "counter": "ECSA",
            "candidates": [], "tcp": []}
    fp, tcp = defaultdict(int), defaultdict(int)
    in_tcp, informal = set(), change.get("informalDeclarationVotes") or 0
    for p in change.get("pollingPlaces") or []:
        informal += p.get("informalVotes") or 0
        for c in p.get("pollingCandidates") or []:
            fp[c["candidateId"]] += c.get("formalVotes") or 0
            if c.get("twoCandidatePref") is not None:
                in_tcp.add(c["candidateId"])
                tcp[c["candidateId"]] += c["twoCandidatePref"] or 0
    for c in change.get("candidates") or []:
        fp[c["candidateId"]] += c.get("declarationVotes") or 0
        if c.get("twoCandidatePrefDeclarationVotes") is not None:
            in_tcp.add(c["candidateId"])
            tcp[c["candidateId"]] += c["twoCandidatePrefDeclarationVotes"] or 0
    for row in change.get("absentOrdinary") or []:
        informal += row.get("informalVotes") or 0
        for c in row.get("candidateVotes") or []:
            fp[c["candidateId"]] += c.get("votes") or 0
            if c.get("twoCandidatePrefVotes") is not None and c["candidateId"] in in_tcp:
                tcp[c["candidateId"]] += c["twoCandidatePrefVotes"] or 0
    by_key = {}
    for c in static.get("candidates") or []:
        party, pname = ecsa_party(c.get("partyId"), c.get("partyName"))
        cand = {"name": _vec_name(c["candidateName"]), "party": party, "partyName": pname,
                "votes": fp.get(c["candidateId"], 0), "swing": None, "elected": False, "_id": c["candidateId"]}
        seat["candidates"].append(cand)
        by_key[ecsa_key(c["candidateName"])] = cand
    # Once preferences are distributed: the last round's two candidates still in, and who's elected.
    final = (change.get("finalDistribution") or [])[-1:] or [{}]
    standing = [r for r in final[0].get("candidateResults") or [] if not r.get("isExcluded") and r.get("progressiveTotal")]
    winner = next((by_key.get(ecsa_key(r["candidateName"])) for r in standing if r.get("isElected")), None)
    if winner:
        # The distribution's first round has the official first preferences (after rechecks), which can differ
        # by a vote or two from the polling place figures.
        for r in (change.get("finalDistribution") or [{}])[0].get("candidateResults") or []:
            c = by_key.get(ecsa_key(r["candidateName"]))
            if c and r.get("progressiveTotal") is not None:
                c["votes"] = r["progressiveTotal"]
        pairs = [(by_key.get(ecsa_key(r["candidateName"])), r["progressiveTotal"]) for r in standing]
    else:
        pairs = [(c, tcp[c["_id"]]) for c in seat["candidates"] if c["_id"] in in_tcp]
    seat["tcp"] = [{k: c[k] for k in ("name", "party", "partyName", "_id")} | {"votes": v, "swing": None}
                   for c, v in pairs if c]
    finish_seat(seat)
    for c in seat["candidates"]:
        if c["party"] not in ("IND", "OTH") and (name, c["party"]) in prev_shares:
            c["swing"] = round(c["pct"] - prev_shares[(name, c["party"])], 1)
    enrolled = static.get("districtEnrolled") or 0
    total = seat["formal"] + informal
    if enrolled and total:
        seat["enrolled"], seat["totalVotes"] = enrolled, total
        seat["counted"] = round(100 * total / enrolled, 1)
    declared = winner is not None
    seat["declared"] = declared
    tcp_total = sum(c["votes"] for c in seat["tcp"])
    lead = winner or (seat["tcp"][0] if tcp_total else (seat["candidates"][0] if seat["candidates"] else None))
    if not declared and len(seat["tcp"]) == 2 and tcp_total and len(seat["candidates"]) >= 2:
        pair = {c["_id"] for c in seat["tcp"]}
        top2 = {c["_id"] for c in seat["candidates"][:2]}
        if pair != top2:
            seat.pop("margin", None)
        if pair != top2 and seat["tcp"][0]["_id"] != seat["candidates"][0]["_id"]:
            lead = None
            seat["inDoubt"] = True
        elif seat["tcp"][0]["pct"] - 50 < 1 or (pair != top2 and wrong_pair_too_close(seat)):
            lead = None
            seat["tooClose"] = True
    elif not declared and not seat["tcp"] and len(seat["candidates"]) >= 2 and seat["candidates"][0]["pct"] < 50:
        # No preference count published yet, and nobody has half the first preferences: too early to call.
        lead = None
        seat["tooClose"] = True
    elif not declared and len(seat["tcp"]) == 2 and not tcp_total:
        # ECSA has set up its indicative count between a pair and not counted it yet.
        seat.pop("margin", None)
        lead = None
        seat["tcpPending"] = True
        seat["inDoubt"] = True
    elif not declared and not tcp_total and len(seat["candidates"]) >= 2 and seat["candidates"][0]["pct"] < 50:
        seat.pop("margin", None)
        lead = None
        seat["tooClose"] = True
    if lead:
        seat["winner"] = {"name": lead["name"], "party": lead["party"], "partyName": lead["partyName"]}
        for c in seat["candidates"]:
            c["elected"] = declared and c["_id"] == lead["_id"]
    for c in seat["candidates"] + seat["tcp"]:
        c.pop("_id", None)
    return seat


def build_sa2030(prev_doc, geo=None, src=None):
    src = Path(src) if src else SA2030_DIR
    if not (src / "HAChange.json").exists() or not (src / "HAStatic.json").exists():
        return None
    change = json.loads((src / "HAChange.json").read_text())
    static = json.loads((src / "HAStatic.json").read_text())
    counts = {d["districtId"]: d for d in change.get("districts") or []}
    prev = {}
    for s in prev_doc["seats"]:
        for c in s["candidates"]:
            prev[(s["name"], c["party"])] = prev.get((s["name"], c["party"]), 0) + c["pct"]
    seats = []
    for d in static.get("districts") or []:
        if d["districtName"] in counts:
            seat = parse_ecsa_district(d, counts[d["districtName"]], prev)
            if seat["candidates"]:
                seats.append(seat)
    if not seats:
        return None
    from datetime import date as _date
    day = _date.fromisoformat(change.get("electionDate") or static.get("electionDate"))
    year = day.year
    geo = geo or pick_boundaries("sa", year, [s["name"] for s in seats])
    doc = election_doc(f"sa-{year}", "sa", f"{year} South Australian State Election", year,
                       f"{day.day} {day.strftime('%b %Y')}", geo, seats)
    doc["provisional"] = any(not s["declared"] for s in seats)
    doc["updated"] = ecsa_updated(change.get("lastUpdated"))
    share = [s["counted"] for s in seats if s.get("counted") is not None]
    doc["counted"] = round(sum(share) / len(share), 1) if share else None
    return doc


# ---------------------------------------------------------------- ACT 2028 (live Elections ACT pages)
# Files saved by tools/fetch_act2028.py: electorate.html (first preferences, all five electorates) and, once the
# distribution of preferences is published, dop_<Electorate>.xlsx. Each electorate elects five members (Hare-Clark).
# Until preferences are distributed, a party's seats are projected from its first preferences: one seat per full
# quota, then the seats left go to the largest remainders. Preferences can change those last seats.
ACT2028_DIR = RAW / "act2028"
ACT2028_FINAL = LIVE_DATA / "act-2028-final.json"
ACT_MEMBERS = 5
ACT_PARTIES = [  # (pattern, key, display name), as the 2024 results name them
    (r"labor", "ALP", "Labor"), (r"liberal", "LIB", "Liberal"), (r"greens", "GRN", "Greens"),
    (r"^ungrouped$|^independent$", "IND", "Independent"), (r"labour dlp|democratic labour", "OTH", "Democratic Labour"),
]


def act_party(group):
    for pat, key, name in ACT_PARTIES:
        if re.search(pat, group, re.I):
            return key, name
    name = re.sub(r"^The\s+|\s+Party$", "", group.strip()) if group.strip() != "Belco Party" else group.strip()
    return "OTH", name or "Independent"


def act_updated(page):
    """'Counted as at 12:12pm 21/10/2024' -> 'Monday, 21 October 2024 12:12:00' (Canberra time, like the others)."""
    from datetime import datetime
    m = re.search(r"Counted as at\s*(\d{1,2}:\d{2}\s*[ap]m)\s*(\d{1,2}/\d{1,2}/\d{4})", page, re.I)
    if not m:
        return None
    when = datetime.strptime(f"{m.group(1).replace(' ', '').upper()} {m.group(2)}", "%I:%M%p %d/%m/%Y")
    return when.strftime("%A, %-d %B %Y %H:%M:%S")


def hare_clark_members(seat, seats, current=None, elected=None):
    """Who fills a multi-member electorate's seats (Hare-Clark: ACT, Tasmania). Sets members, winner ("N of 7
    seats", the party with most), declared and, until every seat is filled, quotaSeats.
    elected: {candidate name: order elected}, as far as the distribution of preferences has got.
    current: {candidate name: votes now} part-way through it (excluded candidates at 0); else first preferences.
    Until every seat is filled, each group's seats are projected: the members it has elected or one per full
    quota of its votes, whichever is more, then the seats left go to the largest remainders among groups that
    still have candidates in the count, filled by their highest-polling candidates."""
    cands, elected = seat["candidates"], elected or {}
    group = lambda c: c.get("_group") or act_group(c)
    now = lambda c: current.get(c["name"], c["votes"]) if current is not None else c["votes"]
    done = sorted((c for c in cands if c["name"] in elected), key=lambda c: elected[c["name"]])
    for c in done:
        c["elected"] = True
    seat["declared"] = len(done) >= seats
    formal = sum(c["votes"] for c in cands)
    if seat["declared"]:
        chosen = done[:seats]
    elif formal:
        quota = formal / (seats + 1)
        votes, wins, still = defaultdict(int), defaultdict(int), set()
        for c in cands:
            votes[group(c)] += now(c)
            if c["name"] in elected:
                wins[group(c)] += 1
            elif current is None or now(c) > 0:
                still.add(group(c))
        won = {g: max(wins[g], min(int(v // quota), seats)) for g, v in votes.items()}
        full = min(sum(won.values()), seats)
        left = sorted(((v / quota - won[g], v, g) for g, v in votes.items() if g in still), reverse=True)
        for _, _, g in left[:max(0, seats - sum(won.values()))]:
            won[g] += 1
        chosen = []
        for g, n in won.items():
            mine = [c for c in done if group(c) == g]
            rest = sorted((c for c in cands if group(c) == g and c not in mine and (current is None or now(c) > 0)),
                          key=lambda c: -now(c))
            chosen += (mine + rest)[:n]
        chosen.sort(key=lambda c: (c["name"] not in elected, elected.get(c["name"], 0), -now(c), cands.index(c)))
        seat["quotaSeats"] = full
    else:
        chosen = []
    if not chosen:
        return seat
    seat["members"] = [{"name": c["name"], "party": c["party"], "partyName": c["partyName"]} for c in chosen]
    count, fp = defaultdict(int), defaultdict(int)
    for c in chosen:
        count[c["party"]] += 1
    for c in cands:
        fp[c["party"]] += c["votes"]
    lead = max(count, key=lambda p: (count[p], fp[p]))
    seat["winner"] = {"name": f"{count[lead]} of {len(chosen)} seats", "party": lead,
                      "partyName": next(c["partyName"] for c in chosen if c["party"] == lead)}
    return seat


def act_group(c):
    """The ballot group a candidate stands in: their party, or themselves if ungrouped."""
    return (c["party"], c["partyName"], c["name"] if c["party"] == "IND" else "")


def act_elected(xlsx):
    """Who a Table 2 spreadsheet says was elected, in order: ['Mark PARTON', 'Deborah MORRIS', ...]."""
    import zipfile
    with zipfile.ZipFile(xlsx) as z:
        strings = z.read("xl/sharedStrings.xml").decode("utf-8", "replace") if "xl/sharedStrings.xml" in z.namelist() else ""
    found = {}
    for s in re.findall(r"<si>(.*?)</si>", strings, re.S):
        s = html_lib.unescape(re.sub(r"<[^>]+>", "", s))
        for name, n in re.findall(r"([A-Z][\w'’.-]*(?: [\w'’.-]+)*?) elected (\d+)\.", s):
            found.setdefault(int(n), re.sub(r"^.*(?:excluded|distributed)\.\s*", "", name).strip())
    return [found[n] for n in sorted(found)]


def parse_act_electorate(name, table, prev_shares, elected=None):
    """One electorate's table from the results page (party groups, each with candidate rows and a group total,
    then formal / informal / total votes, quota and enrolment), plus who was elected once preferences are
    distributed. Mirrors LiveResults.parseACTElectorate."""
    seat = {"name": name, "region": "ACT", "mapName": name, "key": name, "winner": None, "candidates": [], "tcp": [],
            "counter": "Elections ACT"}
    stats, group = {}, None
    for cls, row in re.findall(r'<tr class="([^"]*)"[^>]*>(.*?)</tr>', table, re.S):
        cells = [_text(c) for c in CELL_RE.findall(row)]
        if cls == "group-heading" and cells:
            group = act_party(cells[0])
        elif cls == "data-row" and group and len(cells) >= 2 and to_num(cells[1]) is not None:
            sur, _, given = cells[0].partition(",")
            seat["candidates"].append({"name": title_name(given.strip(), sur.strip().upper()) if given else cells[0].title(),
                                       "party": group[0], "partyName": group[1], "votes": int(to_num(cells[1])),
                                       "swing": None, "elected": False})
        elif cls == "total-row" and len(cells) >= 2:
            stats[cells[0].lower()] = to_num(cells[1])
    finish_seat(seat)
    for p in {c["party"] for c in seat["candidates"]} - {"IND", "OTH"}:
        if (name, p) in prev_shares:   # the party's swing, on its leading candidate
            lead = next(c for c in seat["candidates"] if c["party"] == p)
            lead["swing"] = round(sum(c["pct"] for c in seat["candidates"] if c["party"] == p) - prev_shares[(name, p)], 1)
    enrolled, total = int(stats.get("enrolment") or 0), int(stats.get("total votes") or 0)
    if enrolled and total:
        seat["enrolled"], seat["totalVotes"] = enrolled, total
        seat["counted"] = round(100 * total / enrolled, 1)
    key = lambda s: re.sub(r"[^a-z]", "", s.lower())
    by_name = {key(c["name"]): c for c in seat["candidates"]}
    # The spreadsheets come out once the distribution is finished, so it's all five or first preferences.
    done = [by_name[key(n)]["name"] for n in (elected or []) if key(n) in by_name]
    return hare_clark_members(seat, ACT_MEMBERS, elected={n: i for i, n in enumerate(done, 1)} if len(done) >= ACT_MEMBERS else None)


def build_act2028(prev_doc, geo=None, src=None):
    src = Path(src) if src else ACT2028_DIR
    f = src / "electorate.html"
    if not f.exists():
        return None
    page = f.read_text()
    m = re.search(r"(\d{4})\s+Results for Electorate", page)
    year = int(m.group(1)) if m else 2028
    sel = re.search(r'<select id="Electorates">(.*?)</select>', page, re.S)
    names = [_text(n) for n in re.findall(r"<option[^>]*>(.*?)</option>", sel.group(1))] if sel else []
    tables = re.findall(r'<table id="ElectorateResults\d+".*?</table>', page, re.S)
    prev = {}
    for s in prev_doc["seats"]:
        for c in s["candidates"]:
            prev[(s["name"], c["party"])] = prev.get((s["name"], c["party"]), 0) + c["pct"]
    seats = []
    for name, table in zip(names, tables):
        dop = next(src.glob(f"dop_{name}.xlsx"), None)
        seat = parse_act_electorate(name, table, prev, act_elected(dop) if dop else None)
        if seat["candidates"]:
            seats.append(seat)
    if not seats:
        return None
    geo = geo or pick_boundaries("act", year, [s["name"] for s in seats])
    date = "21 Oct 2028" if year == 2028 else str(year)
    doc = election_doc(f"act-{year}", "act", f"{year} ACT Territory Election", year, date, geo, seats)
    doc["provisional"] = any(not s["declared"] for s in seats)
    doc["updated"] = act_updated(page)
    share = [s["counted"] for s in seats if s.get("counted") is not None]
    doc["counted"] = round(sum(share) / len(share), 1) if share else None
    return doc


# ---------------------------------------------------------------- Tasmania (live TEC pages)
# Files saved by tools/fetch_tas_live.py: year.txt, polling-day.txt and, per division, fp-<division>.html (first
# preferences) and dist-<division>.html (the distribution of preferences, once counting gets to it). Tasmania's
# election date isn't fixed, so the election is whichever year the fetcher found. Each division elects seven
# members (Hare-Clark). Until the distribution finishes, seats are projected like the ACT's (hare_clark_members),
# from where the distribution has got to if it's started, else first preferences.
TASLIVE_DIR = RAW / "taslive"
TAS_MEMBERS = 7
TEC_PARTIES = [  # (pattern, key, display name), as the 2025 results name the groups
    (r"labor", "ALP", "Labor"), (r"liberal", "LIB", "Liberal"), (r"greens", "GRN", "Greens"),
    (r"nationals", "NAT", "Nationals"), (r"shooters", "SFF", "Shooters, Fishers and Farmers"),
    (r"lambie", "JLN", "Jacqui Lambie Network"), (r"^group [a-z]+$|^ungrouped$|^independents?$", "IND", "Independent"),
]


def tec_final_path(year):
    return LIVE_DATA / f"tas-{year}-final.json"


def tec_party(group):
    for pat, key, name in TEC_PARTIES:
        if re.search(pat, group.strip(), re.I):
            return key, name
    return "OTH", re.sub(r"^The\s+|\s+Party$", "", group.strip()) or "Independent"


def tec_updated(*fragments):
    """'Results as at: 10:46am Tuesday 29 July 2025' -> 'Tuesday, 29 July 2025 10:46:00' (Hobart keeps Sydney's
    time), the latest of the fragments given."""
    from datetime import datetime
    stamps = []
    for f in fragments:
        m = re.search(r"Results as at:(?:&nbsp;|\s)*(\d{1,2}:\d{2}\s*[ap]m)\s+\w+\s+(\d{1,2} [A-Z][a-z]+ \d{4})", f or "")
        if m:
            stamps.append(datetime.strptime(f"{m.group(1).replace(' ', '').upper()} {m.group(2)}", "%I:%M%p %d %B %Y"))
    return max(stamps).strftime("%A, %-d %B %Y %H:%M:%S") if stamps else None


def tec_groups(fragment):
    """[(group heading, [(ballot name, sitting member, votes, status)])] and the summary {label: number}, from a
    first preferences or distribution fragment (commented-out rows dropped)."""
    text = re.sub(r"<!--.*?-->", "", fragment, flags=re.S)
    groups, stats = [], {}
    for part in re.split(r"(?=<h3)", text):
        head = re.match(r"<h3([^>]*)>(.*?)</h3>", part, re.S)
        if not head:
            continue
        rows = []
        for row in re.findall(r"<tr[^>]*>(.*?)</tr>", part, re.S):
            cells = CELL_RE.findall(row)
            if len(cells) < 3 or 'class="ha-table candidate-name' not in row:
                continue
            label, num = _text(cells[1]), to_num(_text(cells[2]))
            if 'align="right"' in row:
                if num is not None:
                    stats[label.lower()] = num
            elif num is not None:
                rows.append((label, "&bull;" in cells[0] or "•" in cells[0], int(num), _text(cells[3]) if len(cells) > 3 else ""))
        if "summary" not in head.group(1):
            groups.append((_text(head.group(2)), rows))
    return groups, stats


def parse_tec_division(name, fp, dist, prev_shares):
    """One division: first preferences by group and candidate, enrolment and ballot papers; and, once the
    distribution of preferences has started, who's elected (in order) and each candidate's votes now. Mirrors
    LiveResults.parseTECDivision."""
    seat = {"name": name, "region": "TAS", "mapName": name, "key": name, "winner": None, "candidates": [], "tcp": [],
            "counter": "TEC"}
    groups, stats = tec_groups(fp)
    names = {}
    for head, rows in groups:
        party, party_name = tec_party(head)
        grouped = party == "IND" and head.lower() != "ungrouped"
        for ballot, sitting, votes, _ in rows:
            sur, _, given = ballot.partition(",")
            c = {"name": title_name(given.strip(), sur.strip().upper()) if given else ballot.title(), "party": party,
                 "partyName": party_name, "votes": votes, "swing": None, "elected": False}
            if grouped:   # independents standing together share their votes, like a party
                c["_group"] = ("IND", head, head)
            seat["candidates"].append(c)
            names[ballot] = c["name"]
    finish_seat(seat)
    for p in {c["party"] for c in seat["candidates"]} - {"IND", "OTH"}:
        if (name, p) in prev_shares:   # the party's swing, on its leading candidate
            lead = next(c for c in seat["candidates"] if c["party"] == p)
            lead["swing"] = round(sum(c["pct"] for c in seat["candidates"] if c["party"] == p) - prev_shares[(name, p)], 1)
    enrolled, total = int(stats.get("electors on roll") or 0), int(stats.get("total ballot papers counted") or 0)
    if enrolled and total:
        seat["enrolled"], seat["totalVotes"] = enrolled, total
        seat["counted"] = round(100 * total / enrolled, 1)
    current, elected = None, {}
    if dist and re.search(r"Results after count:(?:&nbsp;|\s)*\d+", dist):
        current = {}
        for _, rows in tec_groups(dist)[0]:
            for ballot, _, votes, status in rows:
                if ballot in names:
                    current[names[ballot]] = votes
                    m = re.match(r"Elected\s+(\d+)", status)
                    if m:
                        elected[names[ballot]] = int(m.group(1))
    hare_clark_members(seat, TAS_MEMBERS, current=current, elected=elected)
    for c in seat["candidates"]:
        c.pop("_group", None)
    return seat


def build_tas_live(prev_doc, geo=None, src=None):
    src = Path(src) if src else TASLIVE_DIR
    if not (src / "year.txt").exists():
        return None
    year = int((src / "year.txt").read_text().strip())
    prev = {}
    for s in prev_doc["seats"]:
        for c in s["candidates"]:
            prev[(s["name"], c["party"])] = prev.get((s["name"], c["party"]), 0) + c["pct"]
    seats, frags = [], []
    for f in sorted(src.glob("fp-*.html")):
        div = f.stem[3:]
        fp = f.read_text()
        dist = (src / f"dist-{div}.html").read_text() if (src / f"dist-{div}.html").exists() else ""
        seat = parse_tec_division(div.capitalize(), fp, dist, prev)
        if seat["candidates"] and seat["formal"]:
            seats.append(seat)
            frags += [fp, dist]
    if not seats:
        return None
    day = (src / "polling-day.txt").read_text().strip() if (src / "polling-day.txt").exists() else ""
    m = re.search(r"(\d{1,2}) ([A-Z][a-z]{2})[a-z]* (\d{4})", day)
    date = f"{m.group(1)} {m.group(2)} {m.group(3)}" if m else str(year)
    geo = geo or pick_boundaries("tas", year, [s["name"] for s in seats])
    doc = election_doc(f"tas-{year}", "tas", f"{year} Tasmanian State Election", year, date, geo, seats)
    doc["provisional"] = any(not s["declared"] for s in seats)
    doc["updated"] = tec_updated(*frags)
    share = [s["counted"] for s in seats if s.get("counted") is not None]
    doc["counted"] = round(sum(share) / len(share), 1) if share else None
    return doc


# ---------------------------------------------------------------- They Vote For You (federal voting records)
TVFY_DIR = RAW / "tvfy"
TVFY_PARTY = {  # TVFY's party names -> our keys (others fall back to party_key / OTH)
    "Liberal Party": "LIB", "National Party": "NAT", "Liberal National Party": "LNP",
    "Australian Greens": "GRN", "Pauline Hanson's One Nation Party": "ONP", "Country Liberal Party": "CLP",
}
PRESIDING = {"SPK", "PRES", "DPRES", "CWM"}  # Speaker / President entries: presiding officers rarely vote


def stance(agreement):
    """They Vote For You's wording for an agreement score (0-100)."""
    for floor, label in ((95, "Voted consistently for"), (85, "Voted almost always for"), (60, "Voted generally for"),
                         (40, "Voted a mixture of for and against"), (15, "Voted generally against"),
                         (5, "Voted almost always against")):
        if agreement >= floor:
            return label
    return "Voted consistently against"


OA_DIR = RAW / "oa"
MAX_SPEECHES, MAX_PER_PARTY = 6, 2


def pick_speeches(policy_id):
    """A few recent, varied Hansard excerpts for a policy (from tools/fetch_oa.py)."""
    path = OA_DIR / f"{policy_id}.json"
    if not path.exists():
        return []
    raw = json.loads(path.read_text())
    rows = raw.get("rows", [])
    stop = {"a", "an", "the", "of", "in", "on", "for", "to", "and", "or", "by", "with", "from", "at", "into"}
    words = {w for w in re.findall(r"[a-z]+", (raw.get("search") or "").lower()) if w not in stop and len(w) > 2}
    need = min(2, len(words))
    seen_people, per_party, out = set(), defaultdict(int), []
    for r in sorted(rows, key=lambda r: r.get("hdate", ""), reverse=True):
        sp = r.get("speaker") or {}
        body = r.get("body", "")
        if not sp or sp.get("person_id") in seen_people:
            continue
        # The excerpt itself must be about the topic: enough distinct search words highlighted in it.
        hits = {w for h in re.findall(r'<span class="hi">(.*?)</span>', body) for w in re.findall(r"[a-z]+", h.lower())}
        if len({h for h in hits if any(h.startswith(w[:5]) for w in words)}) < need:
            continue
        if re.search(r"\bI move\b|^\W*That (the|this) (resolution|bill|house|senate)", re.sub(r"<[^>]+>", "", body)):
            continue
        party = TVFY_PARTY.get(sp.get("party", "")) or party_key(sp.get("party", ""))
        if per_party[party] >= MAX_PER_PARTY:
            continue
        excerpt = html_lib.unescape(re.sub(r"<[^>]+>", "", body))
        excerpt = re.sub(r"\s+", " ", excerpt).strip()
        if len(excerpt) < 60:
            continue
        seen_people.add(sp.get("person_id"))
        per_party[party] += 1
        debate = html_lib.unescape(re.sub(r"<[^>]+>", "", (r.get("parent") or {}).get("body", ""))).strip()
        out.append({
            "name": f"{sp.get('first_name', '')} {sp.get('last_name', '')}".strip(),
            "party": party, "partyName": sp.get("party", ""),
            "role": ("Senator for " if sp.get("house") == "2" else "Member for ") + sp.get("constituency", ""),
            "date": r.get("hdate", ""), "debate": debate[:140], "excerpt": excerpt,
            "url": "https://www.openaustralia.org.au" + html_lib.unescape(r.get("listurl", "")),
        })
        if len(out) >= MAX_SPEECHES:
            break
    return out


_DIVISIONS = None


def _person_like(name):
    words = name.split()
    return 2 <= len(words) <= 4 and not re.search(r"\d", name) and all(w[:1].isupper() for w in words)


def policy_votes(d, keep=40):
    """The votes behind a policy (newest first, up to `keep`) with who moved each one,
    and how many of all its votes each party moved. From data-raw/tvfy/divisions.json."""
    global _DIVISIONS
    if _DIVISIONS is None:
        f = TVFY_DIR / "divisions.json"
        _DIVISIONS = json.loads(f.read_text()) if f.exists() else {}
    rows, counts = [], defaultdict(int)
    for pd in d.get("policy_divisions", []):
        div = pd.get("division", {})
        info = _DIVISIONS.get(str(div.get("id"))) or {}
        mover = info.get("mover") or {}
        if mover and not mover.get("party") and not _person_like(mover.get("name", "")):
            mover = {}   # older cache entries: a link that isn't a person
        pname = mover.get("party") or ""
        pkey = "" if pname in ("", "Government") else (TVFY_PARTY.get(pname) or party_key(pname))
        if pname:
            counts[(pkey, pname if pkey in ("", "OTH", "IND") else "")] += 1
        title = re.sub(r"^(Motions|Matters of Urgency|Documents|Business) - ", "", div.get("name", ""))
        rows.append({"date": div.get("date", ""), "title": title, "house": div.get("house", ""),
                     "number": div.get("number", 0), "time": info.get("time", ""),
                     "passed": (div.get("aye_votes") or 0) > (div.get("no_votes") or 0),
                     "policyVote": pd.get("vote", ""),
                     "mover": mover.get("name", ""), "moverParty": pkey, "moverPartyName": pname})
    rows.sort(key=lambda r: r["date"], reverse=True)
    movers = [{"party": k, "partyName": n, "count": c} for (k, n), c in counts.items()]
    movers.sort(key=lambda m: -m["count"])
    return rows[:keep], movers


_VOTES = None
PRESIDING_NAMES = {"PRES": "President", "DPRES": "Deputy President", "SPK": "Speaker", "CWM": "Chair of Committees"}


def division_votes(div_id, index, people):
    """How everyone voted in one division, for the app's Yes/No screen (from data-raw/tvfy/division_votes.json).

    a / n: current members (indices into people) who voted aye / no.  r: those of them who voted against
    most of their own party.  x: former members who did that (name, party key, party name, electorate, a|n).
    p: {party key, name (minor parties only), a: ayes, n: noes} for everyone, current or not, biggest first.
    """
    global _VOTES
    if _VOTES is None:
        f = TVFY_DIR / "division_votes.json"
        _VOTES = json.loads(f.read_text()) if f.exists() else {}
    d = (_VOTES.get("divisions") or {}).get(str(div_id))
    if not d:
        return None
    who = _VOTES.get("people", {})
    voters = []
    for vote, ids in (("a", d["a"]), ("n", d["n"])):
        for pid in ids:
            name, party, electorate = who.get(str(pid), ["", "", ""])
            party = (d.get("pp") or {}).get(str(pid), party)
            party = PRESIDING_NAMES.get(party, party)   # "PRES" -> "President"
            key = TVFY_PARTY.get(party) or party_key(party)
            group = party if key == "OTH" else key
            voters.append((index.get(pid), name, key, party, electorate, vote, group))
    return vote_lists(voters)


def vote_lists(voters):
    """voters: (index into people or None, name, party key, party name, electorate, "a"|"n", group).
    Returns the app's Yes/No structure (see division_votes)."""
    tally = defaultdict(lambda: [0, 0])
    for v in voters:
        tally[(v[2], v[6])][0 if v[5] == "a" else 1] += 1
    majority = {g: ("a" if t[0] > t[1] else "n" if t[1] > t[0] else None) for (_, g), t in tally.items()}
    size = {g: sum(t) for (_, g), t in tally.items()}
    out = {"a": [], "n": [], "r": [], "x": []}
    for i, name, key, party, electorate, vote, group in voters:
        rebel = key != "IND" and size[group] >= 2 and majority[group] not in (None, vote)
        if i is not None:
            out[vote].append(i)
            if rebel:
                out["r"].append(i)
        elif rebel:
            out["x"].append([name, key, party, electorate, vote])
    out["p"] = sorted(({"party": k, "name": g if k == "OTH" else "", "a": t[0], "n": t[1]} for (k, g), t in tally.items()),
                      key=lambda row: -(row["a"] + row["n"]))
    for k in ("r", "x"):
        if not out[k]:
            del out[k]
    return out


def directory_entry(m):
    """Include the chair in searches without treating their job title as a party."""
    name = f"{m['name']['first']} {m['name']['last']}"
    key = TVFY_PARTY.get(m["party"]) or party_key(m["party"])
    if m["party"] in PRESIDING:
        key = {"Milton Dick": "ALP", "Sue Lines": "ALP", "Slade Brockman": "LIB"}.get(name, "OTH")
    return dict(name=name, party=key, partyName=PRESIDING_NAMES.get(m["party"], m["party"]),
                electorate=m["electorate"], house=m["house"])


def build_policies():
    if not (TVFY_DIR / "people.json").exists():
        return None
    people_raw = json.loads((TVFY_DIR / "people.json").read_text())
    people, index = [], {}
    for p in people_raw:
        m = p["latest_member"]
        index[p["id"]] = len(people)
        people.append(directory_entry(m))
    policies, division_lists = [], {}
    for meta in json.loads((TVFY_DIR / "policies.json").read_text()):
        path = TVFY_DIR / "policies" / f"{meta['id']}.json"
        if meta.get("provisional") or not path.exists():
            continue
        d = json.loads(path.read_text())
        votes = []
        for c in d.get("people_comparisons", []):
            i = index.get(c["person"]["id"])
            if i is not None and c.get("voted"):
                votes.append([i, round(float(c["agreement"]), 1)])
        if not votes:
            continue
        groups = defaultdict(list)
        for i, a in votes:
            p = people[i]
            # Independents and minor parties are grouped by their own name, not lumped together.
            gname = p["partyName"] if p["party"] in ("OTH",) else p["party"]
            groups[(p["party"], gname)].append(a)
        parties = [{"party": k, "partyName": (n if k == "OTH" else ""), "members": len(v),
                    "agreement": round(sum(v) / len(v), 1), "stance": stance(round(sum(v) / len(v), 1))}
                   for (k, n), v in groups.items()]
        parties.sort(key=lambda x: -x["members"])
        speeches = pick_speeches(d["id"])
        vote_list, movers = policy_votes(d)
        # Yes/No lists for the newest votes (shared between policies, so stored once at the top level).
        newest = sorted(d.get("policy_divisions", []), key=lambda pd: pd["division"].get("date", ""), reverse=True)[:10]
        for pd in newest:
            div = pd["division"]
            vid = f"{div.get('house', '')}-{div.get('date', '')}-{div.get('number', 0)}"
            if vid not in division_lists:
                dv = division_votes(div["id"], index, people)
                if dv:
                    division_lists[vid] = dv
        vote_dates = sorted(pd["division"]["date"] for pd in d.get("policy_divisions", []) if pd.get("division", {}).get("date"))
        policies.append({"id": d["id"], "name": d["name"], "description": d["description"], "speeches": speeches,
                         "divisions": len(d.get("policy_divisions", [])),
                         "firstVote": vote_dates[0] if vote_dates else "", "lastVote": vote_dates[-1] if vote_dates else "",
                         "voteYears": sorted({int(x[:4]) for x in vote_dates}), "updated": (d.get("last_edited_at") or "")[:10],
                         "parties": parties, "votes": votes, "voteList": vote_list, "movers": movers})
    policies.sort(key=lambda p: p["name"].lower())
    latest = latest_votes(index, people, division_lists)
    fetched = max(f.stat().st_mtime for f in (TVFY_DIR / "policies").glob("*.json"))
    from datetime import datetime
    return {"source": "They Vote For You (OpenAustralia Foundation)", "sourceURL": "https://theyvoteforyou.org.au",
            "fetched": datetime.fromtimestamp(fetched).strftime("%-d %b %Y"), "people": people, "policies": policies,
            "divisionVotes": division_lists, "latestVotes": latest}


def latest_votes(index, people, division_lists, keep=250):
    """Every vote in Parliament over the last six months (data-raw/tvfy/latest.json), newest first, whether or
    not They Vote For You has linked it to a policy yet. Adds each vote's Yes/No lists to division_lists."""
    f = TVFY_DIR / "latest.json"
    if not f.exists():
        return []
    cache = json.loads((TVFY_DIR / "divisions.json").read_text())
    linked = defaultdict(list)   # division id -> names of policies it counts towards
    for meta in json.loads((TVFY_DIR / "policies.json").read_text()):
        path = TVFY_DIR / "policies" / f"{meta['id']}.json"
        if path.exists() and not meta.get("provisional"):
            for pd in json.loads(path.read_text()).get("policy_divisions", []):
                linked[pd["division"]["id"]].append(meta["name"])
    rows = []
    for div_id in json.loads(f.read_text()):
        info = cache.get(str(div_id))
        if not info or "number" not in info:
            continue
        mover = info.get("mover") or {}
        pname = mover.get("party") or ""
        pkey = "" if pname in ("", "Government") else (TVFY_PARTY.get(pname) or party_key(pname))
        title = re.sub(r"^(Motions|Matters of Urgency|Documents|Business) - ", "", info.get("name", ""))
        row = {"date": info["date"], "title": title, "house": info["house"], "number": info["number"],
               "time": info.get("time", ""), "passed": (info.get("ayes") or 0) > (info.get("noes") or 0),
               "mover": mover.get("name", ""), "moverParty": pkey, "moverPartyName": pname,
               "summary": info.get("summary", ""), "policies": sorted(linked.get(div_id, []))}
        bills = [(re.search(r"billhome/(\w+)", b.get("url") or "") or [None, ""])[1].lower() for b in info.get("bills") or []]
        add_kind_and_bills(row, info.get("name", ""), info.get("summary", ""),
                           [(b, title_from_division(info.get("name", ""))) for b in bills if b])
        vid = f"{row['house']}-{row['date']}-{row['number']}"
        if vid not in division_lists:
            dv = division_votes(div_id, index, people)
            if dv:
                division_lists[vid] = dv
        rows.append(row)
    rows += aph_house_votes(index, people, division_lists, have={(r["house"], r["date"], r["number"]) for r in rows})
    rows.sort(key=lambda r: (r["date"], r.get("time") or "", r["number"]), reverse=True)
    return rows[:keep]


ACTS_FILE = RAW / "legislation" / "acts.json"
_ACTS = None


def title_from_division(name):
    """'Bills — Domestic Gas Reservation Bill 2026 — Second Reading' -> 'Domestic Gas Reservation Bill 2026'."""
    parts = [x.strip() for x in re.split(r"\s[—–-]\s", name)]
    return next((x for x in parts if " Bill" in x), parts[1] if len(parts) > 1 else name)


def vote_kind(title, question):
    """What kind of vote this is, for a plain-English label in the app. Bill names are ignored ("... Amendment
    Bill 2026" says nothing about the vote), and "second reading" is split by what was actually put."""
    def clean(x):
        return re.sub(r"\bAmendments?\b(?=[^—;]*\bBills?\b)", "", x or "").lower()
    t, q = clean(title), clean(question)[:400]
    both = f"{t} {q}"
    if "disallow" in both:
        return "disallowance"
    if "matter of urgency" in both or "matters of urgency" in both:
        return "opinion"
    if "production of documents" in both or t.startswith("documents"):
        return "documents"
    if t.startswith("committees") or ("be referred to" in q and "committee" in q):
        return "committee"
    if any(k in both for k in ("closure", "suspension of standing", "be now put", "rearrangement", "adjourn")):
        return "procedure"
    if "third reading" in both or "3rd reading" in both or "read a third time" in both:
        return "thirdReading"
    if "second reading" in both or "2nd reading" in both or "read a second time" in both:
        if re.search(r"second reading amendment|amendment[^.]{0,60}be agreed to|at the end of the motion", q):
            return "readingAmendment"
        if re.search(r"be (now )?read a second time", q):
            return "secondReading"
        return "bill"   # can't tell from the record which question was put
    if re.search(r"\bamendments?\b|in detail|committee of the whole|\bin committee\b", both):
        return "amendment"
    if " bill" in both:
        return "bill"
    return "motion"


def add_kind_and_bills(row, title, question, bills):
    """Adds the vote's kind and its bills, each with the Act it became (Federal Register of Legislation)."""
    global _ACTS
    if _ACTS is None:
        _ACTS = json.loads(ACTS_FILE.read_text()) if ACTS_FILE.exists() else {}
    row["kind"] = vote_kind(title, question)
    out, seen = [], set()
    for bid, btitle in bills:
        if bid in seen:
            continue
        seen.add(bid)
        act = _ACTS.get(bid)
        out.append({"id": bid, "title": btitle,
                    **({"act": act["name"], "actId": act["id"], "assent": act["assent"]} if act else {})})
    if out:
        row["bills"] = out


STATE_ACTS_FILE = RAW / "legislation" / "state_acts.json"
STATE_REGISTERS = {"nsw": "NSW Parliament's Hansard (assent as reported to Parliament)", "vic": "Victorian Legislation website",
                   "qld": "Queensland Legislation website", "sa": "South Australian Legislation website",
                   "tas": "Tasmanian Legislation website", "act": "ACT Legislation Register",
                   "nt": "NT Legislation website"}


def _act_key(name, year=True):
    """'Crimes Amendment (No. 2) Bill 2026' and 'Crimes Amendment (No 2) Act 2026' -> the same key. With
    year=False the year is dropped too (Queensland and SA vote titles leave it out)."""
    n = re.sub(r"\bbill\b", "act", (name or "").lower())
    n = re.sub(r"\(serial \d+\)", "", n)
    n = re.sub(r"\bno\.", "no", n)
    if not year:
        n = re.sub(r"\b(19|20)\d\d\b", "", n)
    return re.sub(r"[^a-z0-9]+", "", n)


def attach_state_acts(doc, state):
    """Adds the Act a state bill became (with its Royal Assent date) to every vote on that bill, matching the
    bill's name in the vote title ("X Bill 2026 — Third Reading") to the Act's name on the state's legislation
    register ("X Act 2026"), or to the bill's original name where the register keeps it (Victorian bills are
    sometimes renamed on the way). Titles without a year (Queensland, SA) match the Act of that name assented
    on or after the bill's first vote. Bills with no matching Act are left alone. Returns the number matched."""
    if not doc or not STATE_ACTS_FILE.exists():
        return 0
    acts = json.loads(STATE_ACTS_FILE.read_text()).get(state) or []
    exact, loose = {}, {}
    for a in acts:
        for nm in filter(None, (a.get("name"), a.get("bill"))):
            exact.setdefault(_act_key(nm), a)
            loose.setdefault(_act_key(nm, year=False), []).append(a)
    votes = doc.get("latestVotes") or []
    bill_of = lambda v: (v.get("title") or "").split(" — ")[0].strip()
    first_vote = {}
    for v in votes:
        b = bill_of(v)
        first_vote[b] = min(first_vote.get(b, v["date"]), v["date"])
    matched = set()
    for v in votes:
        bill = bill_of(v)
        if not re.search(r"\bBill\b", bill) or bill.startswith("Motion"):
            continue
        a = exact.get(_act_key(bill))
        if not a and not re.search(r"\b(19|20)\d\d\b", bill):
            later = sorted((c for c in loose.get(_act_key(bill, year=False), []) if c["assent"] >= first_vote[bill]),
                           key=lambda c: c["assent"])
            a = later[0] if later else None
        if a:
            v["bills"] = [{"id": "", "title": bill, "act": a["name"], "actId": None, "assent": a["assent"],
                           "approx": bool(a.get("approx")), "url": a.get("url"),
                           "register": STATE_REGISTERS.get(state)}]
            matched.add(bill)
    return len(matched)


NSW_DIR = RAW / "nsw"


def nsw_party(label):
    """Wikidata party label -> (key, name), e.g. 'Greens New South Wales' -> ('GRN', 'Greens')."""
    l = (label or "").lower()
    if not l:
        return "", ""
    if "independent" in l:
        return "IND", "Independent"
    for word, key in (("labor", "ALP"), ("green", "GRN"), ("one nation", "ONP"), ("national party", "NAT"),
                      ("nationals", "NAT"), ("liberal", "LIB")):
        if word in l:
            return key, ""
    return "OTH", re.sub(r"\s*\(.*\)$", "", label)


def build_nsw_votes():
    """NSW Parliament votes (data-raw/nsw, saved by tools/fetch_nsw_divisions.py), shaped like policies.json
    (people, latestVotes, divisionVotes) so the app shows them with the same screens."""
    f, mf = NSW_DIR / "divisions.json", NSW_DIR / "members.json"
    if not f.exists() or not mf.exists():
        return None
    cache, members = json.loads(f.read_text()), json.loads(mf.read_text())
    # Assembly members without a party on Wikidata: the party that won their electorate in 2023.
    seat_party = {}
    nsw23 = OUT / "nsw-2023.json"
    if nsw23.exists():
        for s in json.loads(nsw23.read_text())["seats"]:
            if s.get("winner"):
                seat_party[s["name"].lower()] = (s["winner"]["party"], s["winner"]["partyName"])
    people, index = [], {}
    for mid, m in sorted(members.items(), key=lambda kv: kv[1]["name"]):
        key, pname = nsw_party(m.get("party"))
        if not key and m["house"] == "assembly":
            key, pname = seat_party.get(m["electorate"].lower(), ("", ""))
            if key not in ("OTH",):
                pname = ""
        raw = re.sub(r"^The Hon\.\s*", "", m["name"])
        title, _, rest = raw.partition(" ") if re.match(r"^(Mr|Mrs|Ms|Miss|Dr)\b", raw) else ("", "", raw)
        rest = re.sub(r"^Dr\s+", "", rest)
        given, _, surname = rest.rpartition(" ")
        name = title_name(given.title(), surname.upper()) if given else rest.title()
        index[mid] = len(people)
        people.append({"name": name, "party": key or "OTH", "partyName": pname if key else "Party not known",
                       "electorate": m["electorate"] or "New South Wales",
                       "house": "assembly" if m["house"] == "assembly" else "council"})
    rows, lists = [], {}
    for day in cache["days"].values():
        for d in day["divisions"]:
            house = "assembly" if d["chamber"] == "Legislative Assembly" else "council"
            title = d["title"] + (f" — {d['stage']}" if d["stage"] and d["stage"] not in d["title"] else "")
            if d["section"] and d["section"] not in ("Bills",) and d["section"] != d["title"]:
                title = f"{d['section']} — {title}"
            question = d["question"]
            voters = []
            for vote, ids in (("a", d["ayes"]), ("n", d["noes"])):
                for mid in ids:
                    i = index.get(mid)
                    if i is None:
                        continue
                    p = people[i]
                    group = p["partyName"] if p["party"] == "OTH" else p["party"]
                    voters.append((i, p["name"], p["party"], p["partyName"], p["electorate"], vote, group))
            if not voters:
                continue
            row = {"date": d["date"], "title": title, "house": house, "number": d["number"], "time": "",
                   "passed": len(d["ayes"]) > len(d["noes"]), "mover": "", "moverParty": "", "moverPartyName": "",
                   "summary": question, "policies": [], "source": "nsw", "hansard": day["toc"],
                   "kind": vote_kind(f"{d['section']} — {d['title']} — {d['stage']}", question)}
            if d["section"] == "Bills" and row["kind"] == "motion":
                row["kind"] = "bill"
            lists[f"{house}-{d['date']}-{d['number']}"] = vote_lists(voters)
            rows.append(row)
    rows.sort(key=lambda r: (r["date"], r["number"]), reverse=True)
    newest = rows[0]["date"] if rows else ""
    return {"source": "NSW Parliament Hansard (CC BY 4.0)", "sourceURL": "https://www.parliament.nsw.gov.au/hansard",
            "fetched": newest, "people": people, "policies": [], "divisionVotes": lists, "latestVotes": rows}


VIC_DIR = RAW / "vic"
VIC_PARTY = {   # parliament.vic.gov.au party names -> (key, name for minor parties)
    "Australian Labor Party": ("ALP", ""), "Liberal Party": ("LIB", ""), "The Nationals": ("NAT", ""),
    "The Australian Greens - Victoria": ("GRN", ""), "Independent": ("IND", ""), "One Nation Victoria": ("ONP", ""),
    "Shooters, Fishers and Farmers Party Victoria": ("SFF", ""), "Animal Justice Party": ("OTH", "Animal Justice"),
    "Legalise Cannabis Victoria": ("OTH", "Legalise Cannabis"), "Libertarian Party": ("OTH", "Libertarian"),
    "Family First Victoria": ("OTH", "Family First"),
}
SMALL_WORDS = {"a", "an", "and", "as", "at", "by", "for", "from", "in", "into", "of", "on", "or", "the", "to", "with"}


def caps_title(t):
    """"FIREARMS AMENDMENT (POLICE POWERS) BILL 2026" -> "Firearms Amendment (Police Powers) Bill 2026"."""
    if t != t.upper():
        return t
    words = t.lower().split(" ")
    out = []
    for i, w in enumerate(words):
        if i and w in SMALL_WORDS:
            out.append(w)
        else:
            out.append(re.sub(r"(^|[(\-’'/])([a-z])", lambda m: m.group(1) + m.group(2).upper(), w))
    return " ".join(out).replace("’S ", "’s ").replace("'S ", "'s ")


def vic_norm(name):
    return re.sub(r"\s+", " ", name.replace("’", "'").replace("‘", "'")).strip().lower()


def build_vic_votes():
    """Parliament of Victoria votes (data-raw/vic, saved by tools/fetch_vic_divisions.py), shaped like
    policies.json (people, latestVotes, divisionVotes) so the app shows them with the same screens."""
    f, mf = VIC_DIR / "divisions.json", VIC_DIR / "members.json"
    if not f.exists() or not mf.exists():
        return None
    cache, members = json.loads(f.read_text()), json.loads(mf.read_text())
    # Members who left before the app first saw them: the party they won their seat for in 2022.
    won = {}
    vic22 = OUT / "vic-2022.json"
    if vic22.exists():
        for seat in json.loads(vic22.read_text())["seats"]:
            if seat.get("winner"):
                w = seat["winner"]
                won[vic_norm(w["name"])] = (w["party"], w["partyName"], seat["name"])
    voters_seen = {}
    for p in cache["papers"].values():
        for d in p["divisions"]:
            for n in d["ayes"] + d["noes"]:
                voters_seen.setdefault(vic_norm(n), (n, d["house"]))
    people, index = [], {}
    for key, (raw, house) in sorted(voters_seen.items(), key=lambda kv: kv[1][0].split(" ")[-1] + kv[1][0]):
        m = members.get(key)
        if m:
            pk, pname = VIC_PARTY.get(m.get("party", ""), ("OTH", m.get("party", "")))
            name, electorate, house = m["name"], m.get("electorate") or "Victoria", m.get("house", house)
        elif key in won:
            pk, pname, electorate = won[key]
            pname = pname if pk == "OTH" else ""
            name = raw
        else:
            pk, pname, name, electorate = "OTH", "Party not known", raw, "Victoria"
        index[key] = len(people)
        people.append({"name": name, "party": pk, "partyName": pname, "electorate": electorate, "house": house})
    rows, lists = [], {}
    # Numbered per house and day, not per paper: a sitting that runs past midnight puts votes from one day in two
    # papers, and two votes with the same number would share one list of names.
    per_day = defaultdict(int)
    for p in sorted(cache["papers"].values(), key=lambda p: (p["first"], p["last"], p["link"])):
        for d in p["divisions"]:
            per_day[d["house"], d["date"]] += 1
            number = per_day[d["house"], d["date"]]
            title = caps_title(d["title"]) or "Vote"
            if d.get("committee") and "committee" not in title.lower():
                title += " — Committee of the whole"
            question = d["question"]
            if not question and "business program" in title.lower():
                question = "That the Government's program of business for the week be agreed to"
            voters = []
            for vote, names in (("a", d["ayes"]), ("n", d["noes"])):
                for n in names:
                    i = index.get(vic_norm(n))
                    if i is None:
                        continue
                    pp = people[i]
                    group = pp["partyName"] if pp["party"] == "OTH" else pp["party"]
                    voters.append((i, pp["name"], pp["party"], pp["partyName"], pp["electorate"], vote, group))
            if not voters:
                continue
            mover = members.get(vic_norm(d.get("mover") or ""))
            mk, mname = VIC_PARTY.get(mover.get("party", ""), ("", "")) if mover else ("", "")
            row = {"date": d["date"], "title": title, "house": d["house"], "number": number, "time": "",
                   "passed": d["ayeCount"] > d["noeCount"],
                   "mover": mover["name"] if mover else "", "moverParty": mk, "moverPartyName": mname,
                   "summary": question, "policies": [], "source": "vic", "hansard": p["link"],
                   "kind": vote_kind(title + (" — committee of the whole" if d.get("committee") else ""), question)}
            if row["kind"] == "motion" and " Bill " in f" {title} ":
                row["kind"] = "bill"
            lists[f"{d['house']}-{d['date']}-{number}"] = vote_lists(voters)
            rows.append(row)
    rows.sort(key=lambda r: (r["date"], r["house"] == "council", r["number"]), reverse=True)
    newest = rows[0]["date"] if rows else ""
    return {"source": "Parliament of Victoria", "sourceURL": "https://www.parliament.vic.gov.au/parliamentary-activity/house-documents/",
            "fetched": newest, "people": people, "policies": [], "divisionVotes": lists, "latestVotes": rows}


QLD_DIR = RAW / "qld"
QLD_PARTY = {"LNP": ("LNP", ""), "ALP": ("ALP", ""), "Grn": ("GRN", ""), "KAP": ("KAP", ""), "Ind": ("IND", ""),
             "PHON": ("ONP", ""), "ONP": ("ONP", "")}


def build_qld_votes():
    """Queensland Parliament votes (data-raw/qld, saved by tools/fetch_qld_divisions.py), shaped like
    policies.json (people, latestVotes, divisionVotes). Hansard names members by surname, with an initial where
    two share one, and gives each one's party; full names and electorates come from the 2024 election."""
    f = QLD_DIR / "divisions.json"
    if not f.exists():
        return None
    cache = json.loads(f.read_text())
    by_surname = defaultdict(list)
    qld24 = OUT / "qld-2024.json"
    if qld24.exists():
        for seat in json.loads(qld24.read_text())["seats"]:
            w = seat.get("winner")
            if w:
                by_surname[w["name"].split(" ")[-1].replace("’", "'").lower()].append((w["name"], seat["name"]))
                by_surname[" ".join(w["name"].split(" ")[-2:]).replace("’", "'").lower()].append((w["name"], seat["name"]))
    people, index = [], {}

    def person(raw, group):
        key = (raw, group)
        if key in index:
            return index[key]
        initial, _, surname = raw.rpartition(". ") if re.match(r"^[A-Z]\. ", raw) else ("", "", raw)
        options = by_surname.get(surname.replace("’", "'").lower(), [])
        if initial:
            options = [o for o in options if o[0].startswith(initial)] or options
        name, electorate = options[0] if len(options) == 1 else (raw, "Queensland")
        pk, pname = QLD_PARTY.get(group, ("OTH", group))
        index[key] = len(people)
        people.append({"name": name, "party": pk, "partyName": pname, "electorate": electorate, "house": "assembly"})
        return index[key]

    rows, lists = [], {}
    for day in cache["days"].values():
        for d in day["divisions"]:
            voters = []
            for vote, side in (("a", d["ayes"]), ("n", d["noes"])):
                for g in side["groups"]:
                    for raw in g["names"]:
                        i = person(raw, g["party"])
                        p = people[i]
                        grp = p["partyName"] if p["party"] == "OTH" else p["party"]
                        voters.append((i, p["name"], p["party"], p["partyName"], p["electorate"], vote, grp))
            if not voters:
                continue
            title = caps_title(d["title"]) or "Vote"
            if d["stage"]:
                title += f" — {d['stage']}"
            question = re.split(r"\.\s", d["question"], maxsplit=1)[0]   # Hansard runs on after the question
            passed = d["result"] == "affirmative" if d["result"] else d["ayes"]["count"] > d["noes"]["count"]
            row = {"date": d["date"], "title": title, "house": "assembly", "number": d["number"], "time": "",
                   "passed": passed, "mover": "", "moverParty": "", "moverPartyName": "",
                   "summary": question, "policies": [], "source": "qld", "hansard": day["link"],
                   "kind": vote_kind(title, question)}
            if row["kind"] == "motion" and " Bill" in title:
                row["kind"] = "bill"
            lists[f"assembly-{d['date']}-{d['number']}"] = vote_lists(voters)
            rows.append(row)
    rows.sort(key=lambda r: (r["date"], r["number"]), reverse=True)
    newest = rows[0]["date"] if rows else ""
    return {"source": "Queensland Parliament Record of Proceedings", "sourceURL": "https://documents.parliament.qld.gov.au/events/han/",
            "fetched": newest, "people": people, "policies": [], "divisionVotes": lists, "latestVotes": rows}


NT_DIR = RAW / "nt"
# Members elected at by-elections since 2024 (NT Electoral Commission), with the day they were sworn in.
NT_LATER = [{"name": "Ed Smelt", "party": "ALP", "electorate": "Nightcliff", "from": "2026-05-05", "replaces": "Kat McNamara"},
            {"name": "Stuart Yiwarr McGrath", "party": "ALP", "electorate": "Mulka", "from": "2026-10-13",
             "replaces": "Yingiya Mark Guyula"}]


def build_nt_votes():
    """NT Legislative Assembly votes (data-raw/nt, saved by tools/fetch_nt_divisions.py), shaped like
    policies.json. The minutes name members by title and surname ("Mr Yan", "J Davis"); full names, parties
    and electorates come from the 2024 election and the by-elections since."""
    f = NT_DIR / "divisions.json"
    if not f.exists():
        return None
    cache = json.loads(f.read_text())
    norm = lambda x: re.sub(r"[^a-z]", "", x.replace("’", "'").lower())
    members = []   # (surname key, full name, party, electorate)
    nt = OUT / "nt-2024.json"
    if nt.exists():
        for seat in json.loads(nt.read_text())["seats"]:
            w = seat.get("winner") or {}
            if w.get("name"):
                members.append((w["name"], w["party"], seat["name"]))
    # Members who left still voted before they went, so they stay on the list.
    members += [(m["name"], m["party"], m["electorate"]) for m in NT_LATER]
    people, index = [], {}

    def person(raw):
        if raw in index:
            return index[raw]
        parts = raw.split(" ")
        initial = parts[0] if len(parts[0]) == 1 else ""
        surname = parts[-1]
        options = [m for m in members if norm(m[0].split(" ")[-1]) == norm(surname)]
        if initial:
            options = [m for m in options if m[0].startswith(initial)] or options
        if len(options) == 1:
            name, pk, seat = options[0]
            entry = {"name": name, "party": pk, "partyName": "", "electorate": seat, "house": "assembly"}
        else:
            entry = {"name": raw, "party": "OTH", "partyName": "Party not known", "electorate": "NT", "house": "assembly"}
        index[raw] = len(people)
        people.append(entry)
        return index[raw]

    rows, lists = [], {}
    for day in cache["days"].values():
        for d in day["divisions"]:
            voters = []
            for vote, names in (("a", d["ayes"]), ("n", d["noes"])):
                for raw in names:
                    i = person(raw)
                    p = people[i]
                    grp = p["partyName"] if p["party"] == "OTH" else p["party"]
                    voters.append((i, p["name"], p["party"], p["partyName"], p["electorate"], vote, grp))
            if not voters:
                continue
            raw_title = re.sub(r"^MOTION:\s*", "", d["title"])
            title = caps_title(raw_title) if raw_title.isupper() else raw_title
            title = re.sub(r"\(Serial (\d+)\)", r"(Serial \1)", re.sub(r"\bAi\b", "AI", title))
            q, ql = d["question"], d["question"].lower()
            stage = ""
            if "read a second time" in ql:
                kind, stage = "secondReading", "Second reading"
            elif "read a third time" in ql:
                kind, stage = "thirdReading", "Third reading"
            elif "stand as printed" in ql or ("amendment" in ql and " Bill" in title):
                kind, stage = "amendment", "Consideration in detail"
            else:
                kind = vote_kind(title, q)
                if kind == "amendment" and " Bill" not in title:
                    kind = "motion"
            if stage:
                title += f" — {stage}"
            passed = d["result"] == "affirmative" if d["result"] else len(d["ayes"]) > len(d["noes"])
            row = {"date": d["date"], "title": title, "house": "assembly", "number": d["number"], "time": "",
                   "passed": passed, "mover": "", "moverParty": "", "moverPartyName": "",
                   "summary": q, "policies": [], "source": "nt", "hansard": day.get("link", ""), "kind": kind}
            if row["kind"] == "motion" and " Bill" in title:
                row["kind"] = "bill"
            lists[f"assembly-{d['date']}-{d['number']}"] = vote_lists(voters)
            rows.append(row)
    rows.sort(key=lambda r: (r["date"], r["number"]), reverse=True)
    newest = rows[0]["date"] if rows else ""
    return {"source": "NT Legislative Assembly Minutes of Proceedings (via Territory Stories)",
            "sourceURL": "https://territorystories.nt.gov.au", "fetched": newest, "people": people, "policies": [],
            "divisionVotes": lists, "latestVotes": rows}


ACT_DIR = RAW / "act"
ACT_PARTY = {"labor": ("ALP", ""), "liberal": ("LIB", ""), "liberals": ("LIB", ""), "greens": ("GRN", ""), "green": ("GRN", ""),
             "independent": ("IND", "")}


def build_act_votes():
    """ACT Legislative Assembly votes (data-raw/act, saved by tools/fetch_act_divisions.py), shaped like
    policies.json. Hansard names members in full; parties and electorates come from the Assembly's members page,
    with each listed change of party applied from its date."""
    f, mf = ACT_DIR / "divisions.json", ACT_DIR / "members.json"
    if not f.exists() or not mf.exists():
        return None
    cache, mem = json.loads(f.read_text()), json.loads(mf.read_text())
    norm = lambda x: re.sub(r"\s+", " ", x.replace("’", "'")).strip().lower()
    by_name = {norm(m["name"]): m for m in mem["members"]}
    changes = defaultdict(list)
    for c in mem.get("changes", []):
        changes[norm(c["name"])].append(c)
    people, index = [], {}

    def member(name):
        m = by_name.get(norm(name))
        if not m and norm(name).endswith("-"):   # a name the table wrapped ("Rachel Stephen-" / "Smith")
            opts = [v for k, v in by_name.items() if k.startswith(norm(name))]
            m = opts[0] if len(opts) == 1 else None
        return m

    def party_on(name, day):
        m = member(name)
        if not m:
            return None
        party = m["party"]
        for c in sorted(changes.get(norm(name), []), key=lambda c: c["date"], reverse=True):
            if day < c["date"]:
                party = c["from"]
        return party, m["electorate"]

    def person(name, day):
        info = party_on(name, day)
        if info:   # the members page has the odd stray space ("I ndependent")
            info = (re.sub(r"\b([A-Z]) (?=[a-z])", r"\1", info[0]).strip(), info[1])
            name = member(name)["name"]
        key = (name, info[0] if info else "")
        if key in index:
            return index[key]
        if info:
            pk, pname = ACT_PARTY.get(info[0].lower(), ("OTH", info[0]))
            entry = {"name": name, "party": pk, "partyName": pname, "electorate": info[1], "house": "assembly"}
        else:   # no longer a member
            entry = {"name": name, "party": "OTH", "partyName": "Party not known", "electorate": "ACT", "house": "assembly"}
        index[key] = len(people)
        people.append(entry)
        return index[key]

    rows, lists = [], {}
    for day in cache["days"].values():
        for d in day["divisions"]:
            voters = []
            for vote, names in (("a", d["ayes"]), ("n", d["noes"])):
                for name in names:
                    i = person(name, d["date"])
                    p = people[i]
                    grp = p["partyName"] if p["party"] == "OTH" else p["party"]
                    voters.append((i, p["name"], p["party"], p["partyName"], p["electorate"], vote, grp))
            if not voters:
                continue
            q = d["question"]
            title = d["title"] or "Vote"
            ql = q.lower()
            if "agreed to in principle" in ql:
                kind, stage = "secondReading", "Agreement in principle"
            elif re.match(r"that (the|this) bill be agreed to\.?$", ql):
                kind, stage = "thirdReading", "Final vote"
            else:
                kind, stage = vote_kind(title, q), ""
                if "amendment" in ql:
                    kind = "amendment"
            if stage:
                title += f" — {stage}"
            passed = d["result"] == "affirmative" if d["result"] else len(d["ayes"]) > len(d["noes"])
            row = {"date": d["date"], "title": title, "house": "assembly", "number": d["number"], "time": "",
                   "passed": passed, "mover": "", "moverParty": "", "moverPartyName": "",
                   "summary": q, "policies": [], "source": "act", "hansard": day["link"], "kind": kind}
            if row["kind"] == "motion" and " Bill" in title:
                row["kind"] = "bill"
            if row["kind"] == "amendment" and " Bill" not in title:
                row["kind"] = "motion"   # amending a motion (or a regulation), not a bill
            lists[f"assembly-{d['date']}-{d['number']}"] = vote_lists(voters)
            rows.append(row)
    rows.sort(key=lambda r: (r["date"], r["number"]), reverse=True)
    newest = rows[0]["date"] if rows else ""
    return {"source": "ACT Legislative Assembly Hansard", "sourceURL": "https://www.hansard.act.gov.au",
            "fetched": newest, "people": people, "policies": [], "divisionVotes": lists, "latestVotes": rows}


TAS_DIR = RAW / "tas"
TAS_TITLES = re.compile(r"^(?:Mr|Mrs|Ms|Miss|Dr|Prof|Professor|Hon\.?)\s+")


def build_tas_votes():
    """Tasmanian House of Assembly votes (data-raw/tas, saved by tools/fetch_tas_divisions.py), shaped like
    policies.json (people, latestVotes, divisionVotes). The Votes and Proceedings name members by title and
    surname ("Mr Abetz"); full names and parties come from the members elected in 2025."""
    f = TAS_DIR / "divisions.json"
    if not f.exists():
        return None
    cache = json.loads(f.read_text())
    norm = lambda x: x.replace("’", "'").lower()
    members = defaultdict(list)   # surname -> [(full name, party, party name, electorate)]
    tas = OUT / "tas-2025.json"
    if tas.exists():
        for seat in json.loads(tas.read_text())["seats"]:
            for m in seat.get("members") or []:
                parts = m["name"].split(" ")
                for k in (1, 2):   # "Di Falco", "O'Byrne"
                    members[norm(" ".join(parts[-k:]))].append((m["name"], m["party"], m.get("partyName", ""), seat["name"]))
    bills_seen = {}
    for day in cache["days"].values():
        for k, v in (day.get("bills") or {}).items():
            bills_seen.setdefault(int(k), v)
    listed = cache.get("billList", {})
    people, index = [], {}

    def person(raw):
        if raw in index:
            return index[raw]
        surname = TAS_TITLES.sub("", raw).strip()
        options = members.get(norm(surname), [])
        if len(options) == 1:
            name, pk, pname, seat = options[0]
            entry = {"name": name, "party": pk, "partyName": "" if pk != "OTH" else pname, "electorate": seat, "house": "assembly"}
        else:   # elected since 2025 (a recount) or two members share the surname
            entry = {"name": raw, "party": "OTH", "partyName": "Party not known", "electorate": "Tasmania", "house": "assembly"}
        index[raw] = len(people)
        people.append(entry)
        return index[raw]

    def bill_title(d):
        if not d.get("bill") or not d["title"].startswith("Bill No."):
            return d["title"]
        y = d["date"][:4]
        return (bills_seen.get(d["bill"]) or listed.get(y, {}).get(str(d["bill"]))
                or listed.get(str(int(y) - 1), {}).get(str(d["bill"])) or d["title"])

    rows, lists = [], {}
    for day in cache["days"].values():
        for d in day["divisions"]:
            voters = []
            for vote, side in (("a", d["ayes"]), ("n", d["noes"])):
                for raw in side["names"]:
                    i = person(raw)
                    p = people[i]
                    grp = p["partyName"] if p["party"] == "OTH" else p["party"]
                    voters.append((i, p["name"], p["party"], p["partyName"], p["electorate"], vote, grp))
            if not voters:
                continue
            title = bill_title(d)
            title = caps_title(title) if title.isupper() else title
            title = re.sub(r"\bAi\b", "AI", title)
            if d["stage"]:
                title += f" — {d['stage']}"
            question = d["question"]
            passed = d["result"] == "affirmative" if d["result"] else d["ayes"]["count"] > d["noes"]["count"]
            row = {"date": d["date"], "title": title, "house": "assembly", "number": d["number"], "time": "",
                   "passed": passed, "mover": d.get("mover", ""), "moverParty": "", "moverPartyName": "",
                   "summary": question, "policies": [], "source": "tas", "hansard": day.get("page", ""),
                   "kind": vote_kind(title + (" — committee of the whole" if d.get("committee") else ""), question)}
            if row["kind"] == "motion" and " Bill" in title:
                row["kind"] = "bill"
            if d.get("committee") and row["kind"] in ("secondReading", "bill", "motion", "thirdReading"):
                row["kind"] = "amendment"   # in committee: changing the bill, not passing it
            elif row["kind"] == "amendment" and " Bill" not in title:
                row["kind"] = "motion"   # amending a motion, not a bill
            elif d["stage"] == "Second reading":
                row["kind"] = "secondReading"
            elif d["stage"] == "Third reading":
                row["kind"] = "thirdReading"
            lists[f"assembly-{d['date']}-{d['number']}"] = vote_lists(voters)
            rows.append(row)
    rows.sort(key=lambda r: (r["date"], r["number"]), reverse=True)
    newest = rows[0]["date"] if rows else ""
    return {"source": "Tasmanian House of Assembly Votes and Proceedings",
            "sourceURL": "https://www.parliament.tas.gov.au/house-of-assembly/chamber-proceedings",
            "fetched": newest, "people": people, "policies": [], "divisionVotes": lists, "latestVotes": rows}


SA_DIR = RAW / "sa"
SA_PARTY = {"ALP": ("ALP", ""), "Liberal": ("LIB", ""), "Independent": ("IND", ""), "Greens SA": ("GRN", ""),
            "Pauline Hanson's One Nation": ("ONP", ""), "Family First Party": ("OTH", "Family First")}


def sa_split(raw):
    """"Hon. Z L Bettison" / "Mr Agness" / "S Andrews" / "The Hon. D.G.E. Hood" -> (first initial, surname)."""
    n = re.sub(r"^(?:The\s+)?Hon\.\s*", "", raw.strip())
    n = re.sub(r"^(?:Mr|Mrs|Ms|Miss|Dr)\s+", "", n)
    m = re.match(r"^((?:[A-Z](?:\.\s*|\s+))*)(.+)$", n)   # initials need a dot or space after them
    initials, surname = (m.group(1), m.group(2)) if m else ("", n)
    return (re.sub(r"[^A-Z]", "", initials)[:1], surname.strip())


def build_sa_votes():
    """Parliament of South Australia votes (data-raw/sa, saved by tools/fetch_sa_divisions.py), shaped like
    policies.json (people, latestVotes, divisionVotes) so the app shows them with the same screens."""
    f, mf = SA_DIR / "divisions.json", SA_DIR / "members.json"
    if not f.exists() or not mf.exists():
        return None
    cache, members = json.loads(f.read_text()), json.loads(mf.read_text())
    from datetime import date as _date, timedelta as _td
    since = (_date.today() - _td(days=183)).isoformat()
    by_house = defaultdict(list)
    for m in members.values():
        by_house[m["house"]].append(m)
    people, index = [], {}

    def person(raw, house):
        key = (raw, house)
        if key in index:
            return index[key]
        initial, surname = sa_split(raw)
        same = lambda a, b: re.sub(r"(.)\1", r"\1", a.replace("’", "'").lower()) == re.sub(r"(.)\1", r"\1", b.replace("’", "'").lower())
        options = [m for m in by_house[house] if same(m["last"], surname)]   # also forgives "Fullbrook" for Fulbrook
        if len(options) > 1 and initial:
            options = [m for m in options if m["first"][:1] == initial] or options
        if len(options) == 1:
            m = options[0]
            pk, pname = SA_PARTY.get(m["party"], ("OTH", m["party"]))
            entry = {"name": f"{m['first']} {m['last']}", "party": pk, "partyName": pname,
                     "electorate": m["electorate"] or "South Australia", "house": house}
        else:   # not in the current member list (left since) or ambiguous
            entry = {"name": raw, "party": "OTH", "partyName": "Party not known", "electorate": "South Australia", "house": house}
        index[key] = len(people)
        people.append(entry)
        return index[key]

    rows, lists = [], {}
    for paper in cache["papers"].values():
        for d in paper["divisions"]:
            if d["date"] < since:
                continue
            voters = []
            for vote, names in (("a", d["ayes"]), ("n", d["noes"])):
                for raw in names:
                    i = person(raw, d["house"])
                    p = people[i]
                    grp = p["partyName"] if p["party"] == "OTH" else p["party"]
                    voters.append((i, p["name"], p["party"], p["partyName"], p["electorate"], vote, grp))
            if not voters:
                continue
            q = d["question"]
            title = caps_title(d["title"] or ("Committee vote" if d.get("committee") else "Motion"))
            if d.get("committee") and "committee" not in title.lower():
                title += " — Committee of the whole"
            question = re.sub(r"\s*[–-]\s*put\.?$", "", q).rstrip(":").strip()
            passed = d["result"] == "affirmative" if d["result"] else d["ayeCount"] > d["noeCount"]
            row = {"date": d["date"], "title": title, "house": d["house"], "number": d["number"], "time": "",
                   "passed": passed, "mover": "", "moverParty": "", "moverPartyName": "",
                   "summary": question, "policies": [], "source": "sa", "hansard": "",
                   "kind": vote_kind(title + (" — committee of the whole" if d.get("committee") else ""), question)}
            if row["kind"] == "motion" and " Bill" in title:
                row["kind"] = "bill"
            key = f"{d['house']}-{d['date']}-{d['number']}"
            lists[key] = vote_lists(voters)
            rows.append(row)
    rows.sort(key=lambda r: (r["date"], r["house"] == "council", r["number"]), reverse=True)
    newest = rows[0]["date"] if rows else ""
    return {"source": "Parliament of South Australia", "sourceURL": "https://www.parliament.sa.gov.au/en/House-of-Assembly/Votes-and-Proceedings",
            "fetched": newest, "people": people, "policies": [], "divisionVotes": lists, "latestVotes": rows}


APH_DIR = RAW / "aph"
APH_PARTY = {   # Parliament's divisions service spells some parties differently from They Vote For You
    "Liberal Party of Australia": "LIB", "Liberal National Party of Queensland": "LNP", "The Nationals": "NAT",
    "One Nation": "ONP", "Australian Greens": "GRN", "Independent": "IND", "Australian Labor Party": "ALP",
}


def aph_party(name):
    return APH_PARTY.get(name) or TVFY_PARTY.get(name) or party_key(name)


def aph_house_votes(index, people, division_lists, have):
    """House votes from Parliament's divisions service (data-raw/aph/divisions.json, saved by
    tools/fetch_aph_divisions.py) that They Vote For You doesn't have yet. Numbered within each sitting day
    like They Vote For You, so the same vote gets the same id from either source."""
    f = APH_DIR / "divisions.json"
    if not f.exists():
        return []
    divs = sorted(json.loads(f.read_text()).values(), key=lambda d: d["parlNumber"])
    # Current House members by surname, to match "Mr Albanese" (with party) to the app's people.
    by_surname = defaultdict(list)
    for i, p in enumerate(people):
        if p["house"] == "representatives":
            by_surname[p["name"].split(" ", 1)[-1].lower()].append(i)
            by_surname[p["name"].split()[-1].lower()].append(i)

    def person(name, key):
        """'Mr Albanese', or with initials or a first name when members share a surname ('Ms T Cook',
        'Mr Ted O'Brien'). The title ('Mr', 'Dr', 'Ms') is dropped."""
        words = name.split()[1:] or name.split()
        surname, given = words[-1], words[:-1]
        for n in range(len(words) - 1, 0, -1):   # multi-word surnames ("van Manen")
            if by_surname.get(" ".join(words[-n:]).lower()):
                surname, given = " ".join(words[-n:]), words[:-n]
                break
        found = by_surname.get(surname.lower(), [])
        cands = {i for i in found if people[i]["party"] == key} or set(found)
        if len(cands) > 1 and given:
            first = given[0].rstrip(".").lower()
            cands = {i for i in cands if people[i]["name"].lower().startswith(first)}
        return cands.pop() if len(cands) == 1 else None

    seq, rows = defaultdict(int), []
    for d in divs:
        day = d["when"][:10]
        seq[day] += 1
        number = seq[day]
        if ("representatives", day, number) in have:
            continue
        voters, mover_party = [], ""
        for pid, name, pname, result in d["votes"]:
            if result not in (1, 2):
                continue
            key = aph_party(pname)
            i = person(name, key)
            group = pname if key == "OTH" else key
            full = people[i]["name"] if i is not None else name
            voters.append((i, full, key, pname, people[i]["electorate"] if i is not None else "", "a" if result == 1 else "n", group))
            if pid == d["moverId"]:
                mover_party = pname
        if not voters:
            continue
        mover = d["mover"]
        if mover:
            i = person(mover, aph_party(mover_party))
            mover = people[i]["name"] if i is not None else mover
        hhmm = d["when"][11:16]
        stage = d["question"].split("—", 1)[0].strip() if "—" in d["question"] else ""
        title = d["title"] + (f" — {stage}" if stage and len(stage) < 60 else "")
        row = {"date": day, "title": title, "house": "representatives", "number": number,
               "time": hhmm if hhmm >= "09:00" else "",   # a few records carry when they were set up, not voted
               "passed": d["ayes"] > d["noes"], "mover": mover,
               "moverParty": aph_party(mover_party) if mover_party else "",
               "moverPartyName": mover_party, "summary": d["question"], "policies": [], "source": "aph"}
        add_kind_and_bills(row, d["title"], d["question"],
                           [tuple(b) for b in d.get("bills", []) if isinstance(b, list) and b[0]])
        division_lists[f"representatives-{day}-{number}"] = vote_lists(voters)
        rows.append(row)
    return rows


# ---------------------------------------------------------------- assembly
def election_doc(eid, jurisdiction, title, year, date, geo, seats):
    fp, won = defaultdict(int), defaultdict(int)
    for s in seats:
        for c in s["candidates"]:
            fp[c["party"]] += c["votes"]
        if s.get("members"):
            for m in s["members"]:
                won[m["party"]] += 1
        elif s["winner"]:
            won[s["winner"]["party"]] += 1
    total = sum(fp.values())
    seats.sort(key=lambda s: s["name"])
    return {
        "id": eid, "jurisdiction": jurisdiction, "title": title, "year": year, "date": date,
        "boundarySet": geo, "seatCount": sum(won.values()) + sum(1 for s in seats if not s.get("members") and not s["winner"]),  # + seats not yet called
        "summary": [{"party": p, "votes": v, "pct": pct(v, total), "seats": won.get(p, 0)}
                    for p, v in sorted(fp.items(), key=lambda kv: -kv[1])],
        "seats": seats,
    }


def build_geo(name, canonical):
    lookup = {c.lower(): c for c in canonical}
    d = json.loads((GEO / f"{name}.geojson").read_text())
    # Merge features that share a name (some ABS editions split one electorate into several records).
    merged = {}
    for feat in d["features"]:
        n = re.sub(r"\s*\(.*\)$", "", feat["properties"]["name"]).strip()
        n = lookup.get(n.lower(), n)
        g = feat["geometry"]
        polys = g["coordinates"] if g["type"] == "MultiPolygon" else [g["coordinates"]]
        merged.setdefault(n, []).extend(polys)
    d["features"] = [{"type": "Feature", "properties": {"name": n},
                      "geometry": {"type": "MultiPolygon", "coordinates": polys}}
                     for n, polys in merged.items()]
    return d


INDEX_KEYS = ("id", "jurisdiction", "title", "year", "date", "boundarySet", "seatCount",
              "provisional", "updated", "counted")


def write(doc, index):
    (OUT / f"{doc['id']}.json").write_text(json.dumps(doc, separators=(",", ":"), ensure_ascii=False))
    index.append({k: doc[k] for k in INDEX_KEYS if k in doc})


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    for old in OUT.glob("*.json"):
        if old.name not in ("economy.json", "photos.json", "videos.json", "leaders.json", "cyber.json", "videos-vic.json", "videos-states.json", "donations.json", "current.json", "nsw-guide.json"):   # built separately (build_econ, fetch_photos, fetch_youtube)
            old.unlink()
    index, canonical, docs = [], set(), []
    for eid, ev, year, date, geo in FED_EVENTS:
        docs.append(build_federal(eid, ev, year, date, geo))
    for st, years in STATE_YEARS.items():
        for year in years:
            docs.append(build_state(st, year))
    if VIC2026_FINAL.exists():
        live = json.loads(VIC2026_FINAL.read_text())
    else:
        live = build_vic2026(next(d for d in docs if d["id"] == "vic-2022"))
    # Its upper house count: the finished one once saved, otherwise the latest VEC pages (if downloaded).
    council = (json.loads(VIC2026_COUNCIL_FINAL.read_text()) if VIC2026_COUNCIL_FINAL.exists()
               else build_vic2026_council())
    if council:
        (OUT / "council-vic-2026.json").write_text(json.dumps(council, separators=(",", ":"), ensure_ascii=False))
    if live:
        docs.append(live)
    # NSW 2027: the finished count once publish.py has saved it (until then the data site serves the live count).
    if NSW2027_FINAL.exists():
        docs.append(json.loads(NSW2027_FINAL.read_text()))
    if QLD2028_FINAL.exists():
        docs.append(json.loads(QLD2028_FINAL.read_text()))
    if ACT2028_FINAL.exists():
        docs.append(json.loads(ACT2028_FINAL.read_text()))
    if WA2029_FINAL.exists():
        docs.append(json.loads(WA2029_FINAL.read_text()))
    if SA2030_FINAL.exists():
        docs.append(json.loads(SA2030_FINAL.read_text()))
    if NT2028_FINAL.exists():
        docs.append(json.loads(NT2028_FINAL.read_text()))
    for f in sorted(LIVE_DATA.glob("tas-*-final.json")):   # Tasmania's next election, whenever it's held
        docs.append(json.loads(f.read_text()))
    # Finished Senate counts (publish.py saves them), unless a hand-checked tools/data/upper file exists (build_upper
    # writes those).
    for f in sorted(LIVE_DATA.glob("council-fed-*-final.json")):
        eid = f.name[len("council-"):-len("-final.json")]
        if not (ROOT / "tools" / "data" / "upper" / f"{eid}.json").exists():
            (OUT / f"council-{eid}.json").write_text(f.read_text())
    # Federal live counts once finished (publish.py saves them), unless the election is in FED_EVENTS by then.
    for f in sorted(LIVE_DATA.glob("fed-*-final.json")):
        doc = json.loads(f.read_text())
        if not any(d["id"] == doc["id"] for d in docs):
            docs.append(doc)
    for doc in docs:
        canonical |= {s["mapName"] for s in doc["seats"]}
        write(doc, index)
    out_names = {}
    for g in sorted({e["boundarySet"] for e in index}):
        d = build_geo(g, canonical)
        out_names[g] = {f["properties"]["name"] for f in d["features"]}
        (OUT / f"geo-{g}.json").write_text(json.dumps(d, separators=(",", ":")))
    (OUT / "elections.json").write_text(json.dumps(index, indent=1))
    pol = build_policies()
    if pol:
        (OUT / "policies.json").write_text(json.dumps(pol, separators=(",", ":"), ensure_ascii=False))
        print(f"policies: {len(pol['policies'])} policies, {len(pol['people'])} MPs and senators")
    nsw = build_nsw_votes()
    if nsw:
        (OUT / "votes-nsw.json").write_text(json.dumps(nsw, separators=(",", ":"), ensure_ascii=False))
        print(f"NSW votes: {len(nsw['latestVotes'])} divisions, {len(nsw['people'])} members")
    vic = build_vic_votes()
    if vic:
        (OUT / "votes-vic.json").write_text(json.dumps(vic, separators=(",", ":"), ensure_ascii=False))
        print(f"Victorian votes: {len(vic['latestVotes'])} divisions, {len(vic['people'])} members")
    qld = build_qld_votes()
    if qld:
        (OUT / "votes-qld.json").write_text(json.dumps(qld, separators=(",", ":"), ensure_ascii=False))
        print(f"Queensland votes: {len(qld['latestVotes'])} divisions, {len(qld['people'])} members")
    sa = build_sa_votes()
    if sa:
        (OUT / "votes-sa.json").write_text(json.dumps(sa, separators=(",", ":"), ensure_ascii=False))
        print(f"South Australian votes: {len(sa['latestVotes'])} divisions, {len(sa['people'])} members")
    ntv = build_nt_votes()
    if ntv:
        (OUT / "votes-nt.json").write_text(json.dumps(ntv, separators=(",", ":"), ensure_ascii=False))
        print(f"NT votes: {len(ntv['latestVotes'])} divisions, {len(ntv['people'])} members")
    act = build_act_votes()
    if act:
        (OUT / "votes-act.json").write_text(json.dumps(act, separators=(",", ":"), ensure_ascii=False))
        print(f"ACT votes: {len(act['latestVotes'])} divisions, {len(act['people'])} members")
    tas = build_tas_votes()
    if tas:
        (OUT / "votes-tas.json").write_text(json.dumps(tas, separators=(",", ":"), ensure_ascii=False))
        print(f"Tasmanian votes: {len(tas['latestVotes'])} divisions, {len(tas['people'])} members")

    # ---- sanity report
    ok = True
    for doc in docs:
        missing = sorted({s["mapName"] for s in doc["seats"]} - out_names[doc["boundarySet"]])
        nowin = [s["name"] for s in doc["seats"] if not s["winner"]]
        top = ", ".join(f"{x['party']} {x['seats']}" for x in sorted(doc["summary"], key=lambda x: -x["seats"])[:5]
                        if x["seats"])
        print(f"{doc['id']:9} [{doc['boundarySet']:12}] {len(doc['seats']):3} electorates, {doc['seatCount']:3} seats"
              f" | {top} | not on map: {missing or '-'}" + (f" | NO WINNER: {nowin}" if nowin else ""))
        ok &= not nowin
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()

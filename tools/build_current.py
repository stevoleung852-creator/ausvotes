"""Current membership, separate from election-night data. Keep a per-chamber last good snapshot."""
import json
import re
from datetime import datetime
from pathlib import Path
from urllib.parse import quote
from urllib.request import Request, urlopen
from zoneinfo import ZoneInfo

import build_data as bd

OUT = bd.OUT / "current.json"
PAGES = {
    "nsw": "New_South_Wales_Legislative_Assembly,_2023–2027",
    "vic": "Victorian_Legislative_Assembly,_2026–2030",
    "wa": "Western_Australian_Legislative_Assembly,_2025–2029",
    "nt": "Northern_Territory_Legislative_Assembly,_2024–2028",
    "sa": "South_Australian_House_of_Assembly,_2026–2030",
    "qld": "Queensland_Legislative_Assembly,_2024–2028",
    "act": "Australian_Capital_Territory_Legislative_Assembly,_2024–2028",
    "tas": "Tasmanian_House_of_Assembly,_2025–2029",
    "nswU": "New_South_Wales_Legislative_Council,_2023–2027",
    "waU": "Western_Australian_Legislative_Council,_2025–2029",
    "saU": "South_Australian_Legislative_Council,_2026–2030",
    "vicU": "Victorian_Legislative_Council,_2026–2030",
    "tasU": "Tasmanian_Legislative_Council,_2023–2029"
}
SIZES = dict(nsw=93, vic=88, qld=93, sa=47, tas=35, wa=59, nt=25, act=25,
             nswU=42, vicU=40, waU=37, tasU=15, saU=22, federal=150, federalU=76)
PARTIES = {"ALP": "ALP", "SFF": "SFF", "Fiona Carrick Independent": "IND", "Liberal": "LIB", "Labor": "ALP", "Labor Party": "ALP", "Country Labor": "ALP",
           "LNP": "LNP", "Liberal National": "LNP", "CLP": "CLP", "Country Liberal": "CLP",
           "Nationals": "NAT", "National": "NAT", "Greens": "GRN", "One Nation": "ONP",
           "Independent": "IND", "Independent Liberal": "IND", "Katter's Australian": "KAP",
           "Shooters, Fishers, Farmers": "SFF", "Jacqui Lambie Network": "JLN"}
def roster(html, chamber):
    from bs4 import BeautifulSoup
    soup = BeautifulSoup(html, "html.parser")
    for tag in soup.select("sup, style, script, .sortkey"):
        tag.decompose()
    table = max(soup.select("table.wikitable"), key=lambda t: len(t.select("tr")))
    result = []
    carry = {}
    for row in table.select("tr")[1:]:
        cells = list(row.find_all(["td", "th"], recursive=False))
        values = []
        index = 0
        while cells or index in carry:
            if index in carry:
                value, count = carry[index]
                if count > 1:
                    carry[index] = (value, count - 1)
                else:
                    del carry[index]
            else:
                cell = cells.pop(0)
                value = " ".join(cell.stripped_strings)
                span = int(cell.get("rowspan", 1))
                if span > 1:
                    carry[index] = (value, span - 1)
            if value:
                values.append(value)
            index += 1
        if not any(re.search(r"present|current", v, re.I) for v in values):
            continue
        if chamber in ("qld", "wa"):
            district, party, name = values[:3]
        else:
            name, party, district = values[:3]
        name = re.sub(r"^Hon\.? | \(born .*", "", name).strip()
        if chamber in ("nswU", "saU", "waU"):
            district = "Statewide"
        party = party.split("/")[-1].strip()
        member = dict(name=name, party=PARTIES.get(party, "OTH"), partyName=party, electorate=district)
        if chamber == "nswU":
            member["end"] = values[2]
        result.append(member)
    return result


def validate(items, chamber):
    if not SIZES[chamber] - 2 <= len(items) <= SIZES[chamber] or len({r["name"] for r in items}) != len(items):
        raise ValueError(f"{chamber}: ambiguous or incomplete membership ({len(items)})")
    if chamber not in ("act", "tas") and not chamber.endswith("U"):
        if len(set(r["electorate"] for r in items)) != len(items):
            raise ValueError("duplicate electorate")
    if any(len(r["name"]) > 90 or len(r["partyName"]) > 90 for r in items):
        raise ValueError("unexpected member label")
    if sum(r["party"] == "OTH" for r in items) > len(items) // 3:
        raise ValueError("party labels not recognised")


def update(cache=None, file=OUT):
    old = json.loads(file.read_text()) if file.exists() else {}
    today = datetime.now(ZoneInfo("Australia/Sydney")).date().isoformat()
    data = dict(old)
    for key in SIZES:
        try:
            if key.startswith("federal"):
                url = "https://theyvoteforyou.org.au/people"
                chamber = "senate" if key.endswith("U") else "representatives"
                people = json.loads((bd.TVFY_DIR / "people.json").read_text())
                items = []
                for p in people:
                    m = p["latest_member"]
                    if m["house"] == chamber:
                        items.append(bd.directory_entry(m))
            else:
                url = "https://en.wikipedia.org/wiki/Members_of_the_" + quote(PAGES[key])
                if cache:
                    page = (cache / (key + "W")).read_text()
                else:
                    with urlopen(Request(url, headers={"User-Agent": "AusVotes/1.2 (https://github.com/stevoleung852-creator/ausvotes)"}), timeout=12) as r:
                        page = r.read().decode()
                items = roster(page, key)
            validate(items, key)
            items.sort(key=lambda a: (a["electorate"], a["name"]))
            previous = old.get(key, {})
            history = previous.get("changes", [])
            # Track replacements and switches in either chamber. A member leaving the list
            # need not imply a resignation (the cause is not inferred from a register).
            if previous:
                def identity(m):
                    return (m["name"], m["electorate"], m["party"])
                before = {identity(m): m for m in previous["members"]}
                after = {identity(m): m for m in items}
                if before.keys() != after.keys():
                    history.insert(0, dict(seen=today,
                        added=[after[i] for i in sorted(after.keys() - before.keys())],
                        departed=[before[i] for i in sorted(before.keys() - after.keys())]))
            data[key] = dict(members=items, checked=today, source=url, changes=history[:100])
        except Exception as e:
            print(f"Keeping previous {key} roster: {e}")
            if key not in old:
                raise
    file.write_text(json.dumps(data, separators=(",", ":"), ensure_ascii=False))
    return data


if __name__ == "__main__":
    update()

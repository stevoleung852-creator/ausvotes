"""Public AEC disclosure returns. Count the recipient side only, never add donor-side filings."""
import csv
import io
import json
import re
import urllib.request
import zipfile
from collections import Counter
from datetime import datetime
from pathlib import Path
from zoneinfo import ZoneInfo

BASE = "https://transparency.aec.gov.au/Download"
OUT = Path(__file__).resolve().parents[1] / "VoteMap/Resources/Data/donations.json"


def download(which):
    with urllib.request.urlopen(BASE + "/All" + which + "Data", timeout=45) as r:
        return r.read()


def rows(raw, filename):
    with zipfile.ZipFile(io.BytesIO(raw)) as z, z.open(filename + ".csv") as f:
        yield from csv.DictReader(io.TextIOWrapper(f, encoding="utf-8-sig"))


def normal(name):
    return " ".join(name.split())


def party(name):
    name = normal(name)
    for prefix, label in (("Australian Labor Party", "Labor"), ("Australian Greens", "Greens"),
                          ("The Greens", "Greens"), ("Queensland Greens", "Greens"),
                          ("Liberal Party of Australia", "Liberal"), ("Liberal Party (W.A.", "Liberal"),
                          ("National Party of Australia", "Nationals"), ("The Nationals", "Nationals"),
                          ("Liberal National Party of Queensland", "LNP"), ("Country Liberal Party", "CLP"),
                          ("Pauline Hanson's One Nation", "One Nation")):
        if name.lower().startswith(prefix.lower()):
            return label
    return name or "Independent / unendorsed"


def sector(name):
    # These are indicators in a filed name, not an AEC classification or beneficial ownership.
    if re.search(r"\b(unions?|actu|cfmeu|cfmmeu|awu|asu|amwu|etu|sda|anmf|hsu|united workers)\b", name, re.I):
        return "Union"
    if re.search(r"\b(pty|ltd|limited|incorporated|corporation|nl)\b", name, re.I):
        return "Company"
    return "Other"


def annual(raw):
    totals = Counter()
    names = {}
    for r in rows(raw, "Detailed Receipts"):
        if r["Return Type"] != "Political Party Return" or r["Receipt Type"] != "Donation Received":
            continue
        fy = r["Financial Year"]
        if int(fy[:4]) < 2015:
            continue
        donor = normal(r["Received From"]) or "Unspecified"
        key = fy, party(r["Recipient Name"]), donor.casefold()
        names.setdefault(key, donor)
        totals[key] += int(r["Value"])
    if len({k[0] for k in totals}) < 10:
        raise ValueError("Incomplete AEC annual data")
    return [dict(year=k[0], party=k[1], donor=names[k], amount=v, sector=sector(names[k]))
            for k, v in sorted(totals.items(), key=lambda kv: (kv[0][0], kv[1]), reverse=True)]


def expenditure(raw):
    totals = Counter()
    for r in rows(raw, "Senate Groups and Candidate Return Summary"):
        event = r["Event"]
        if not re.fullmatch(r"20(1[6-9]|[2-9]\d) Federal Election", event, re.I):
            continue
        value = int(r["Total Electoral Expenditure"] or 0)
        if value:
            totals[event[:4], party(r["Party Name"])] += value
    if len({k[0] for k in totals}) < 4:
        raise ValueError("Incomplete AEC election data")
    return [dict(year=k[0], party=k[1], amount=v) for k, v in sorted(totals.items(), reverse=True)]


def build(fetch=download, file=OUT):
    old = json.loads(file.read_text()) if file.exists() else {}
    doc = dict(old)
    today = datetime.now(ZoneInfo("Australia/Sydney")).date().isoformat()
    for key, parse, which in [("gifts", annual, "Annual"), ("expenses", expenditure, "Elections")]:
        try:
            items = parse(fetch(which))
            if key == "gifts":
                previous = {(r["year"], r["party"], r["donor"].casefold()): r for r in old.get(key, [])}
                for row in items:
                    prior = previous.get((row["year"], row["party"], row["donor"].casefold()))
                    if previous and (not prior or prior["amount"] != row["amount"]):
                        row["seen"] = today
                    elif prior and "seen" in prior:
                        row["seen"] = prior["seen"]
            doc[key] = items
            doc[key + "Checked"] = today
        except Exception as e:
            if key not in old:
                raise
            print(f"Keeping saved AEC {key}: {e}")
    file.write_text(json.dumps(doc, ensure_ascii=False, separators=(",", ":")))
    return doc


if __name__ == "__main__":
    build()

#!/usr/bin/env python3
"""Federal government spending by category for the Economy page, and how it changed under Labor and the Coalition
(needs openpyxl).

Source: ABS Government Finance Statistics, Annual (cat. 5512.0), Table 130 "General government - Commonwealth",
Table 4 "Expenses by Purpose". Each release covers ten years, so two are joined:
  - tools/data/gfs_cwlth_purpose_2008-2018.csv: the 2017-18 release (2008-09 to 2017-18), saved once as CSV
    because the ABS published it as .xls; it won't change
  - data-raw/econ/gfs_cwlth.xlsx: the latest release (downloaded with --fetch), used for every year it covers

Amounts are adjusted for inflation with the RBA's consumer price index (table G1, financial-year average) into
dollars of the latest year, and shown as a share of GDP using Treasury's GDP (Budget Paper No. 1).

Adds one indicator per category (group "Spending by category") and a "spendingCompare" block to
VoteMap/Resources/Data/economy.json, keeping everything else.

    python3 -I tools/build_spending.py [--fetch]
"""
import csv
import json
import re
import sys
import urllib.request
from datetime import date
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "tools"))
from build_indicators import rba, budget_tables   # noqa: E402  (same RBA and Treasury downloads)

RAW = ROOT / "data-raw" / "econ"
OUT = ROOT / "VoteMap" / "Resources" / "Data" / "economy.json"
OLD = ROOT / "tools" / "data" / "gfs_cwlth_purpose_2008-2018.csv"   # tracked in git (data-raw/econ is not)
NEW = RAW / "gfs_cwlth.xlsx"
UA = {"User-Agent": "VoteMap-data-builder/0.1"}
PAGE = "https://www.abs.gov.au/statistics/economy/government/government-finance-statistics-annual/latest-release"
SOURCE = "Australian Bureau of Statistics, Government Finance Statistics, Annual: Commonwealth general government expenses by purpose"
COVID = {"2019-20", "2020-21", "2021-22", "2022-23"}   # the rise, and the year it fell back

# (id, ABS row, title, chip, what's in it)
CATEGORIES = [
    ("spendWelfare", "Social protection", "Welfare and social security", "Welfare",
     "Age and disability pensions, family payments, JobSeeker, the NDIS, aged care, child care subsidies and veterans' payments. The biggest area, and it grows as the population ages."),
    ("spendHealth", "Total health", "Health", "Health",
     "Medicare, the Pharmaceutical Benefits Scheme, funding for public hospitals, and public health programs such as vaccines."),
    ("spendStates", "Other general public services", "Payments to states and running government", "States & admin",
     "Mostly the GST the federal government collects and passes to the states and territories, plus running federal departments, the tax office, foreign aid and elections."),
    ("spendEducation", "Total education", "Education", "Education",
     "Funding for government and non-government schools, universities and vocational training (TAFE), and student support."),
    ("spendDefence", "Defence", "Defence", "Defence",
     "The Australian Defence Force: personnel, equipment such as ships, aircraft and submarines, and operations."),
    ("spendInterest", "Public debt transactions", "Interest on government debt", "Interest",
     "Interest paid on the money the government has borrowed. It rises with debt and with interest rates."),
    ("spendEconomy", "Economic affairs", "Industry, jobs and energy", "Industry",
     "Support for industry, agriculture, mining, energy, science, employment services and job programs."),
    ("spendTransport", "Transport", "Transport", "Transport",
     "Roads, rail and other transport infrastructure, much of it paid to the states for projects they build."),
    ("spendSafety", "Public order and safety", "Police, courts and borders", "Police & borders",
     "The Australian Federal Police, federal courts, border protection, immigration detention and prisons the Commonwealth runs."),
    ("spendEnvironment", "Environmental protection", "Environment", "Environment",
     "Protecting the environment and water, waste programs, and climate and land-care programs."),
    ("spendHousing", "Housing and community amenities", "Housing and communities", "Housing",
     "Housing programs, community development and water supply. Rent Assistance is counted under welfare instead."),
    ("spendCulture", "Recreation, culture and religion", "Culture and sport", "Culture",
     "The ABC and SBS, the arts, sport, and national institutions such as museums and galleries."),
]
TOTAL_ROW = "Total Expenses"
TOTAL_ABOUT = ("Everything the federal government spends in a year (its expenses), across all the areas below. It doesn't "
               "include spending by state and local governments, which run schools, hospitals and police with help from these payments.")


def fetch():
    try:
        with urllib.request.urlopen(urllib.request.Request(PAGE, headers=UA), timeout=90) as r:
            page = r.read().decode("utf-8", "replace")
        m = re.search(r'href="([^"]+\.xlsx)"[^>]*aria-label="Download - Table 130\. General government - Commonwealth', page)
        if not m:
            raise ValueError("no Table 130 link on the release page")
        with urllib.request.urlopen(urllib.request.Request("https://www.abs.gov.au" + m.group(1), headers=UA), timeout=90) as r:
            data = r.read()
        if data[:2] == b"PK":
            NEW.write_bytes(data)
    except Exception as e:
        print(f"spending download failed (keeping previous): {e}")


def clean(s):
    return re.sub(r"\s+", " ", str(s or "")).strip()


def table_rows(rows):
    """{ABS row name: {fy: $m}} from rows whose first cell is the name and whose year header has 'yyyy-yy'."""
    head = next(r for r in rows if any(re.fullmatch(r"\d{4}-\d{2}", clean(c)) for c in r[1:]))
    years = {j: clean(c) for j, c in enumerate(head) if j and re.fullmatch(r"\d{4}-\d{2}", clean(c))}
    out = {}
    for r in rows:
        name = clean(r[0]) if r else ""
        if not name:
            continue
        vals = {}
        for j, fy in years.items():
            if j < len(r) and str(r[j]).strip() not in ("", "None"):
                try:
                    vals[fy] = float(r[j])
                except ValueError:
                    pass
        if vals:
            out[name] = vals
    return out


def load():
    old = table_rows(list(csv.reader(open(OLD, encoding="utf-8"))))
    import openpyxl
    new = table_rows(list(openpyxl.load_workbook(NEW, read_only=True, data_only=True)["Table_4"].iter_rows(values_only=True)))
    merged = {}
    for name in set(old) | set(new):
        merged[name] = dict(old.get(name, {}))
        merged[name].update(new.get(name, {}))   # the latest release wins where both have a year
    return merged


def fy_label(fy):
    return fy.replace("-", "–")


def fy_end(fy):
    return f"{int(fy[:4]) + 1}-06-30"


def cpi_by_fy():
    """Financial-year average of the quarterly CPI index."""
    sums = {}
    for d, v in rba("g1", "GCPIAG"):
        y, m = int(d[:4]), int(d[5:7])
        fy = f"{y}-{str(y + 1)[2:]}" if m >= 7 else f"{y - 1}-{str(y)[2:]}"
        sums.setdefault(fy, []).append(v)
    return {fy: sum(v) / len(v) for fy, v in sums.items() if len(v) == 4}


def gdp_by_fy():
    """Nominal GDP ($m) by financial year, from Treasury's payments in $m and as a share of GDP."""
    out = {}
    for end, pct, bn in budget_tables()["payments"]:
        fy = f"{int(end[:4]) - 1}-{end[2:4]}"
        if pct:
            out[fy] = bn * 1000 / pct * 100
    return out


def party_for(fy, terms):
    """The party in office for most of the financial year."""
    start, end = date(int(fy[:4]), 7, 1), date(int(fy[:4]) + 1, 6, 30)
    days = {}
    for t in terms:
        s = max(start, date.fromisoformat(t["start"]))
        e = min(end, date.fromisoformat(t["end"]) if t.get("end") else end)
        if e > s:
            days[t["party"]] = days.get(t["party"], 0) + (e - s).days
    return max(days, key=days.get) if days else None


def build(doc):
    rows = load()
    cpi, gdp = cpi_by_fy(), gdp_by_fy()
    years = sorted(fy for fy in rows[TOTAL_ROW] if fy in cpi)
    base = years[-1]
    real = lambda m, fy: m * cpi[base] / cpi[fy] / 1000   # $bn in the latest year's dollars

    indicators, series = [], {}
    for cid, row, title, chip, what in CATEGORIES + [("spendTotal", TOTAL_ROW, "Total federal spending", "Total",
                                                      "Everything the federal government spends in a year (its expenses).")]:
        vals = rows.get(row)
        if not vals:
            print(f"skipped {cid}: no '{row}' row")
            continue
        pts = [[fy_end(fy), round(real(vals[fy], fy), 1)] + ([round(vals[fy] / gdp[fy] * 100, 2)] if fy in gdp else [])
               for fy in years if fy in vals]
        series[cid] = {fy: real(vals[fy], fy) for fy in years if fy in vals}
        if cid == "spendTotal":
            continue
        indicators.append({
            "id": cid, "group": "Spending by category", "title": title, "chip": chip, "prefix": "$", "suffix": "bn",
            "decimals": 1, "mode": "change", "freq": "FY", "extraLabel": "% of GDP",
            "subtitle": f"Federal government spending on this each financial year, in {fy_label(base)} dollars (adjusted for inflation). {what}",
            "context": ("Spending changes with decisions by governments, but also with things they don't fully control: an "
                        "ageing population, more people claiming payments in a downturn, interest rates, and programs "
                        "agreed by earlier governments. Each year is counted under the prime minister in office for most of it."),
            "source": SOURCE + "; RBA consumer price index (inflation adjustment)",
            "points": pts})

    terms = doc["terms"]
    party = {fy: party_for(fy, terms) for fy in years}

    def growth_rows(skip):
        out = []
        for cid, row, title, chip, about in [("spendTotal", TOTAL_ROW, "Total federal spending", "Total", TOTAL_ABOUT)] + CATEGORIES:
            s = series.get(cid)
            if not s:
                continue
            by = {}
            for prev, fy in zip(years, years[1:]):
                if fy in skip or prev not in s or fy not in s:
                    continue
                p = party[fy]
                by.setdefault(p, {"factor": [], "bn": []})
                by[p]["factor"].append(s[fy] / s[prev])
                by[p]["bn"].append(s[fy] - s[prev])
            entry = {"id": cid, "name": title, "chip": chip, "about": about, "latest": round(s[base], 1)}
            for p, v in by.items():
                prod = 1.0
                for f in v["factor"]:
                    prod *= f
                # Compound average: one huge year (JobKeeper) doesn't swamp the others the way a plain mean would.
                entry[p] = {"pct": round((prod ** (1 / len(v["factor"])) - 1) * 100, 1),
                            "bn": round(sum(v["bn"]) / len(v["bn"]), 2), "years": len(v["factor"])}
            out.append(entry)
        return out

    # Each run of one party in office: from the year before its first year to its last year.
    runs, cur = [], None
    for fy in years:
        if cur and cur["party"] == party[fy]:
            cur["years"].append(fy)
        else:
            cur = {"party": party[fy], "years": [fy]}
            runs.append(cur)
    govs = []
    for r in runs:
        first, last = r["years"][0], r["years"][-1]
        i = years.index(first)
        start = years[i - 1] if i > 0 else first      # no earlier year: measured from its first year
        y0, y1 = date(int(first[:4]), 7, 1), date(int(last[:4]) + 1, 6, 30)
        pms = list(dict.fromkeys(t["pm"] for t in terms if t["party"] == r["party"]
                                 and date.fromisoformat(t["start"]) < y1
                                 and (not t.get("end") or date.fromisoformat(t["end"]) > y0)))
        n = years.index(last) - years.index(start)
        if n < 1:
            continue
        rows_ = []
        for cid, row, title, chip, about in [("spendTotal", TOTAL_ROW, "Total federal spending", "Total", TOTAL_ABOUT)] + CATEGORIES:
            s = series.get(cid)
            if s and start in s and last in s:
                rows_.append({"id": cid, "name": title, "chip": chip, "about": about, "from": round(s[start], 1), "to": round(s[last], 1),
                              "pct": round((s[last] / s[start] - 1) * 100, 1),
                              "perYear": round(((s[last] / s[start]) ** (1 / n) - 1) * 100, 1)})
        govs.append({"party": r["party"], "pms": " – ".join(pms), "from": fy_label(start), "to": fy_label(last),
                     "years": n, "partial": start == first, "rows": rows_})

    def years_of(p, skip=()):
        return [fy_label(fy) for prev, fy in zip(years, years[1:]) if party[fy] == p and fy not in skip]

    compare = {
        "base": fy_label(base), "from": fy_label(years[0]), "to": fy_label(base),
        "years": {p: years_of(p) for p in ("ALP", "COAL")},
        "yearsNoCovid": {p: years_of(p, COVID) for p in ("ALP", "COAL")},
        "all": growth_rows(set()), "noCovid": growth_rows(COVID), "governments": govs,
        "note": (f"Each year's change is counted under the party in office for most of that financial year, in "
                 f"{fy_label(base)} dollars. The ABS's figures by category start in {fy_label(years[0])}, so this covers "
                 "the Rudd–Gillard, Abbott–Turnbull–Morrison and Albanese governments, not earlier ones. Big events "
                 "fall unevenly: the global financial crisis stimulus came just before this series starts, and COVID "
                 "spending rose under the Coalition (2019–20 to 2021–22) and fell back under Labor (2022–23), so you can leave those years out. Many costs, "
                 "like pensions and the NDIS, grow under any government."),
        "source": SOURCE + "; RBA consumer price index; Treasury, Budget Paper No. 1 (GDP)",
    }
    return indicators, compare


def main():
    if "--fetch" in sys.argv:
        fetch()
    doc = json.loads(OUT.read_text())
    indicators, compare = build(doc)
    ids = {i["id"] for i in indicators}
    doc["indicators"] = [i for i in doc.get("indicators", []) if i["id"] not in ids] + indicators
    doc["spendingCompare"] = compare
    OUT.write_text(json.dumps(doc, separators=(",", ":"), ensure_ascii=False))
    for i in indicators:
        print(f"{i['id']:16} {len(i['points'])} years, latest {i['points'][-1]}")
    for r in compare["all"]:
        print(f"{r['name'][:30]:30} Labor {r.get('ALP')}  Coalition {r.get('COAL')}")
    for g in compare["governments"]:
        print(g["party"], g["pms"], g["from"], g["to"], g["rows"][0])


if __name__ == "__main__":
    main()

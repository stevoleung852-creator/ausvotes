#!/usr/bin/env python3
"""Economic indicators by governing party, from official sources -> VoteMap/Resources/Data/economy.json

  - RBA cash rate target decisions (rba.gov.au/statistics/cash-rate)
  - ABS net overseas migration, quarterly, summed to financial years (3101.0 Table 1)
  - ASIC Series 1 insolvencies: companies entering external administration for the first time

    tools/.venv/bin/python -I tools/build_econ.py [--fetch]
    python3 -I tools/build_econ.py --rba-only

--fetch downloads the latest files first (finds current ABS/ASIC links on their pages). A figure whose site is down keeps
  its previous values in economy.json; the rest are still updated, and the exit code is 1.
--rba-only re-checks just the RBA cash rate page and updates that part of the existing economy.json
  (one small request; no spreadsheets or openpyxl needed). Used by the 10-minute data job.
Needs openpyxl (tools/.venv: python3 -m venv tools/.venv && tools/.venv/bin/pip install openpyxl).
"""
import html
import json
import re
import sys
import urllib.request
from datetime import date, datetime
from zoneinfo import ZoneInfo
from pathlib import Path


ROOT = Path(__file__).resolve().parent.parent
RAW = ROOT / "data-raw" / "econ"
OUT = ROOT / "VoteMap" / "Resources" / "Data" / "economy.json"
UA = {"User-Agent": "VoteMap-data-builder/0.1"}
START = date(2006, 1, 1)

# Prime ministers and the date each took office (the next start is the end).
TERMS = [
    ("Howard", "COAL", "1996-03-11"), ("Rudd", "ALP", "2007-12-03"), ("Gillard", "ALP", "2010-06-24"),
    ("Rudd", "ALP", "2013-06-27"), ("Abbott", "COAL", "2013-09-18"), ("Turnbull", "COAL", "2015-09-15"),
    ("Morrison", "COAL", "2018-08-24"), ("Albanese", "ALP", "2022-05-23"),
]


def term_list():
    """Prime ministers and their party (ALP or COAL), oldest first. From leaders.json (Wikidata, refreshed daily, plus
    tools/data/leader_overrides.json), so a new prime minister appears without editing code; TERMS is the fallback."""
    try:
        leaders = json.loads((ROOT / "VoteMap" / "Resources" / "Data" / "leaders.json").read_text())["federal"]
        out = [{"pm": t["name"].split()[-1], "party": "ALP" if t["party"] == "ALP" else "COAL",
                "start": t["start"], "end": t["end"] or None} for t in leaders if t["party"] in ("ALP", "LIB", "LNP", "NAT", "CLP")]
        if out and out[-1]["end"] is None and out[0]["start"] <= TERMS[0][2]:
            return out
    except (OSError, KeyError, ValueError):
        pass
    out = []
    for i, (pm, party, start) in enumerate(TERMS):
        end = TERMS[i + 1][2] if i + 1 < len(TERMS) else None
        out.append({"pm": pm, "party": party, "start": start, "end": end})
    return out


def pm_on(d):
    for t in reversed(term_list()):
        if d >= date.fromisoformat(t["start"]):
            return t
    return None


def fy_holder(fy_start_year, key):
    """Party ('party') or PM ('pm') in office for most of the financial year starting 1 July fy_start_year."""
    days = {}
    d = date(fy_start_year, 7, 1)
    while d < date(fy_start_year + 1, 7, 1):
        p = pm_on(d)[key]
        days[p] = days.get(p, 0) + 1
        d = date.fromordinal(d.toordinal() + 1)
    return max(days, key=days.get)


def fy_party(y):
    return fy_holder(y, "party")


def get(url):
    with urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=120) as r:
        return r.read()


def fetch_cash_rate():
    (RAW / "rba_cashrate.html").write_bytes(get("https://www.rba.gov.au/statistics/cash-rate/"))


def fetch_migration():
    page = get("https://www.abs.gov.au/statistics/people/population/national-state-and-territory-population/latest-release").decode()
    m = re.search(r'href="([^"]*/310101\.xlsx)"', page)
    (RAW / "abs_310101.xlsx").write_bytes(get("https://www.abs.gov.au" + m.group(1)))


def fetch_insolvencies():
    page = get("https://www.asic.gov.au/regulatory-resources/find-a-document/statistics/insolvency-statistics/").decode()
    m = re.search(r'href="(https://download\.asic\.gov\.au/[^"]*series-1-and-series-2[^"]*\.xlsx)"', page)
    (RAW / "asic_series1.xlsx").write_bytes(get(m.group(1)))
    hist = RAW / "asic_series1_hist.xlsx"  # frozen historical table (Jan 1999 - Jul 2022); fetch once
    if not hist.exists():
        hist.write_bytes(get("https://download.asic.gov.au/media/ayrfmlft/asic-insolvency-statistics-series-1-published-8-september-2022.xlsx"))


def fetch_unemployment():
    page = get("https://www.abs.gov.au/statistics/labour/employment-and-unemployment/labour-force-australia/latest-release").decode()
    m = re.search(r'href="([^"]*/62020001\.xlsx)"', page)
    (RAW / "abs_6202001.xlsx").write_bytes(get("https://www.abs.gov.au" + m.group(1)))


def cash_rate():
    t = (RAW / "rba_cashrate.html").read_text(encoding="utf-8", errors="replace")
    changes = []
    for row in re.findall(r"<tr[^>]*>(.*?)</tr>", t, re.S):
        cells = [re.sub(r"\s+", " ", html.unescape(re.sub(r"<[^>]+>", " ", c))).strip()
                 for c in re.findall(r"<t[hd][^>]*>(.*?)</t[hd]>", row, re.S)]
        if len(cells) >= 3:
            try:
                d = datetime.strptime(cells[0], "%d %b %Y").date()
                changes.append((d, float(cells[1]), float(cells[2])))
            except ValueError:
                continue
    changes.sort()
    # Value in force at START, then every actual change after it.
    before = [c for c in changes if c[0] <= START]
    points = [{"date": START.isoformat(), "rate": before[-1][2]}] if before else []
    moves = []
    for d, chg, rate in changes:
        if d <= START or chg == 0:
            continue
        points.append({"date": d.isoformat(), "rate": rate})
        t_ = pm_on(d)
        moves.append({"date": d.isoformat(), "change": chg, "pm": t_["pm"], "party": t_["party"]})
    latest = changes[-1]
    return {"points": points, "moves": moves, "latest": {"date": latest[0].isoformat(), "rate": latest[2]}}


def unemployment():
    """Monthly seasonally adjusted unemployment rate (persons), ABS Labour Force Table 1, since START."""
    import openpyxl
    ws = openpyxl.load_workbook(RAW / "abs_6202001.xlsx", read_only=True, data_only=True)["Data1"]
    rows = list(ws.iter_rows(values_only=True))
    kind = next(r for r in rows[:12] if r[0] == "Series Type")
    col = next(i for i, h in enumerate(rows[0])
               if h and str(h).startswith("Unemployment rate ;  Persons") and kind[i] == "Seasonally Adjusted")
    points = [{"date": r[0].date().isoformat(), "rate": round(float(r[col]), 1)}
              for r in rows[10:] if isinstance(r[0], datetime) and r[col] is not None and r[0].date() >= START]
    return {"points": points, "latest": points[-1]}


def migration():
    import openpyxl
    ws = openpyxl.load_workbook(RAW / "abs_310101.xlsx", read_only=True, data_only=True)["Data1"]
    rows = list(ws.iter_rows(values_only=True))
    col = next(i for i, h in enumerate(rows[0]) if h and str(h).startswith("Net Overseas Migration"))
    fy = {}
    last = None
    for r in rows[10:]:
        if not isinstance(r[0], datetime) or r[col] is None:
            continue
        d = r[0].date()
        y = d.year if d.month >= 7 else d.year - 1   # quarter ending Sep/Dec -> same FY start year
        fy.setdefault(y, []).append(float(r[col]))   # thousands
        last = d
    out = []
    for y in sorted(fy):
        if y < 2005 or len(fy[y]) < 4:
            continue
        out.append({"fy": f"{y % 100:02d}-{(y + 1) % 100:02d}", "start": y, "value": round(sum(fy[y]) * 1000),
                    "party": fy_party(y), "pm": fy_holder(y, "pm")})
    # rolling latest 12 months
    allq = [(r[0].date(), float(r[col])) for r in rows[10:] if isinstance(r[0], datetime) and r[col] is not None]
    last4 = allq[-4:]
    return {"years": out, "latest12m": {"to": last.isoformat(), "value": round(sum(v for _, v in last4) * 1000)}}


def insolvencies():
    import openpyxl
    out = {}
    # Each state by financial year, 1999-2000 to 2021-22 (historical table 1.1, columns NSW...ACT then Australia).
    state_names = ["New South Wales", "Victoria", "Queensland", "South Australia", "Western Australia", "Tasmania",
                   "Northern Territory", "Australian Capital Territory"]
    by_state = {n: {} for n in state_names}
    ws = openpyxl.load_workbook(RAW / "asic_series1_hist.xlsx", read_only=True, data_only=True)["1.1"]
    for r in ws.iter_rows(values_only=True):
        if r and isinstance(r[0], str) and re.fullmatch(r"\d{4}-\d{4}", r[0]) and r[9] is not None:
            out[int(r[0][:4])] = int(r[9])
            for i, n in enumerate(state_names):
                if isinstance(r[1 + i], (int, float)):
                    by_state[n][int(r[0][:4])] = int(r[1 + i])
        if r and isinstance(r[0], str) and r[0].startswith("QUARTERLY"):
            break
    wb_current = openpyxl.load_workbook(RAW / "asic_series1.xlsx", read_only=True, data_only=True)
    ws = wb_current["1"]
    # Drop leading empty columns so each row starts with its label.
    raw = [r for r in ws.iter_rows(values_only=True) if r and any(c is not None for c in r)]
    first = min(next(i for i, c in enumerate(r) if c is not None) for r in raw)
    rows = [r[first:] for r in raw]
    hdr = next(r for r in rows if r and r[0] == "Month")
    total = next(r for r in rows if r and r[0] == "Total")
    month_rows = [r for r in rows if r and r[0] in ("Jul", "Aug", "Sep", "Oct", "Nov", "Dec",
                                                    "Jan", "Feb", "Mar", "Apr", "May", "Jun")]
    partial = None
    for i, h in enumerate(hdr):
        if isinstance(h, str) and re.fullmatch(r"FY\d\d", h) and i < len(total) and total[i] is not None:
            y = 2000 + int(h[2:]) - 1
            out[y] = int(total[i])  # current release supersedes the historical table where they overlap
            months = sum(1 for r in month_rows if i < len(r) and r[i] is not None)
            if months < 12:
                partial = (y, months)
    years = []
    for y in sorted(out):
        if y < 2005:
            continue
        item = {"fy": f"{y % 100:02d}-{(y + 1) % 100:02d}", "start": y, "value": out[y], "party": fy_party(y),
                "pm": fy_holder(y, "pm")}
        if partial and partial[0] == y:
            item["partialMonths"] = partial[1]
        years.append(item)
    states = breakdown(wb_current, "1.3")
    # The current release (from 2021-22) supersedes the historical table where they overlap.
    if states:
        for row in states["rows"]:
            if row["name"] in by_state:
                for i, fy in enumerate(states["fys"][:states["completeFYs"]]):
                    if i < len(row["fy"]):
                        by_state[row["name"]][2000 + int(fy[:2])] = row["fy"][i]
    state_years = {n: [[y, v] for y, v in sorted(ys.items()) if y >= 2005] for n, ys in by_state.items() if ys}
    return {"years": years, "byIndustry": breakdown(wb_current, "1.2"), "byState": states, "stateYears": state_years}


MONTHS = ["Jul", "Aug", "Sep", "Oct", "Nov", "Dec", "Jan", "Feb", "Mar", "Apr", "May", "Jun"]


def breakdown(wb, sheet):
    """ASIC table 1.2 (industry) or 1.3 (state): companies entering external administration for the first time,
    per category, by financial year and by month (published from July 2021). The newest month is dropped when
    it's only part-way through (ASIC publishes to a day like the 8th)."""
    rows = [r for r in wb[sheet].iter_rows(values_only=True) if r and any(c is not None for c in r)]
    hdr = next(r for r in rows if len(r) > 5 and isinstance(r[4], str) and "month" in r[4].lower()
               and isinstance(r[5], str))
    cols = [(i, re.sub(r"\s+", " ", c).strip()) for i, c in enumerate(hdr) if i >= 5 and isinstance(c, str)
            and c.strip() not in ("Total", "Grand Total", "Unknown", "Australia")]
    fys, months = [], []
    for r in rows:
        label = r[1] if isinstance(r[1], str) else ""
        if re.fullmatch(r"\d{4}-\d{4} Total", label):
            fys.append((label[:9], {name: int(r[i] or 0) for i, name in cols}))
        elif re.fullmatch(r"\d{4}-\d{4}", label) and r[4] in MONTHS:
            y = int(label[:4]) + (1 if MONTHS.index(r[4]) >= 6 else 0)
            months.append((f"{y}-{MONTHS.index(r[4]) % 12 + 7 if MONTHS.index(r[4]) < 6 else MONTHS.index(r[4]) - 5:02d}",
                           {name: int(r[i] or 0) for i, name in cols}))
    data_to = next((c for r in rows[:4] for c in r if isinstance(c, str) and "published to" in c), "")
    m = re.search(r"published to (\d+) (\w+) (\d{4})", data_to)
    if m and int(m.group(1)) < 28 and months:
        months = months[:-1]
    full = [fy for fy in fys if not (months and fy is fys[-1] and not months[-1][0].endswith("-06"))]
    return {
        "fys": [f"{fy[2:4]}-{fy[7:9]}" for fy, _ in fys],
        "completeFYs": len(full),
        "months": [mo for mo, _ in months],
        "rows": sorted(({"name": name, "fy": [v[name] for _, v in fys], "monthly": [v[name] for _, v in months]}
                        for _, name in cols), key=lambda row: -row["fy"][len(full) - 1] if full else 0),
    }


def rba_only():
    RAW.mkdir(parents=True, exist_ok=True)
    (RAW / "rba_cashrate.html").write_bytes(get("https://www.rba.gov.au/statistics/cash-rate/"))
    doc = json.loads(OUT.read_text())
    before = doc["cashRate"]["latest"]
    doc["cashRate"] = cash_rate()
    if not doc["cashRate"]["points"]:
        sys.exit("RBA page parsed to nothing; leaving economy.json unchanged.")
    if doc["cashRate"]["latest"] != before:
        OUT.write_text(json.dumps(doc, separators=(",", ":"), ensure_ascii=False))
        print(f"cash rate changed: {before} -> {doc['cashRate']['latest']}")
    else:
        print(f"cash rate unchanged: {before}")


def main():
    if "--rba-only" in sys.argv:
        rba_only()
        return
    RAW.mkdir(parents=True, exist_ok=True)
    old = json.loads(OUT.read_text()) if OUT.exists() else {}
    kept = []

    def section(name, download, build):
        if "--fetch" not in sys.argv:
            return build()
        try:
            download()
            return build()
        except Exception as e:  # noqa: BLE001
            if name not in old:
                raise
            kept.append(name)
            print(f"KEPT THE OLD {name}: {type(e).__name__} {e} {getattr(e, 'url', '') or ''}")
            return old[name]

    doc = {
        "terms": [t for t in term_list() if t["end"] is None or t["end"] > START.isoformat()],
        "cashRate": section("cashRate", fetch_cash_rate, cash_rate),
        "unemployment": section("unemployment", fetch_unemployment, unemployment),
        "migration": section("migration", fetch_migration, migration),
        "insolvencies": section("insolvencies", fetch_insolvencies, insolvencies),
        # When these figures were last downloaded, in Melbourne time (shown on each card in the app).
        "built": datetime.now(ZoneInfo("Australia/Melbourne")).isoformat(timespec="seconds"),
        "sources": {
            "cashRate": "Reserve Bank of Australia, cash rate target decisions (rba.gov.au/statistics/cash-rate)",
            "unemployment": "Australian Bureau of Statistics, Labour Force, Australia, Table 1 (unemployment rate, persons, seasonally adjusted)",
            "migration": "Australian Bureau of Statistics, National, state and territory population, Table 1 (net overseas migration)",
            "insolvencies": "ASIC Insolvency Statistics Series 1 (historical table Sept 2022 and current release)",
        },
    }
    if kept:     # don't call old figures freshly downloaded
        doc["built"] = old["built"]
    if old:      # sections added by the other builders (indicators, breakdowns, spendingCompare...): keep them
        for k, v in old.items():
            if k != "stateFacts":
                doc.setdefault(k, v)
        doc.setdefault("indicators", [])
    OUT.write_text(json.dumps(doc, separators=(",", ":"), ensure_ascii=False))
    cr, mi, ins = doc["cashRate"], doc["migration"]["years"], doc["insolvencies"]["years"]
    print(f"cash rate: {len(cr['points'])} points, latest {cr['latest']}")
    print(f"unemployment: {len(doc['unemployment']['points'])} months, latest {doc['unemployment']['latest']}")
    print("migration:", ", ".join(f"{m['fy']} {m['value'] // 1000}k {m['party']}" for m in mi))
    print("insolvencies:", ", ".join(f"{m['fy']} {m['value']}{'*' if m.get('partialMonths') else ''} {m['party']}" for m in ins))
    for pm in ("Howard", "Rudd", "Gillard", "Abbott", "Turnbull", "Morrison", "Albanese"):
        mv = [m for m in cr["moves"] if m["pm"] == pm]
        print(f"  {pm}: up {sum(1 for m in mv if m['change'] > 0)}, down {sum(1 for m in mv if m['change'] < 0)}")
    if kept:
        sys.exit(f"Kept the previous figures for: {', '.join(kept)}")


if __name__ == "__main__":
    main()

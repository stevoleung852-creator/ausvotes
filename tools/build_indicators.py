#!/usr/bin/env python3
"""More economic indicators for the Economy page, from official sources (standard library only).

  - Reserve Bank of Australia statistical tables (CSV): inflation, wages, mortgage rates, employment,
    participation, GDP, dwelling approvals, the Australian dollar, trade
  - Australian Bureau of Statistics data API: rents (CPI), mean dwelling price, underemployment
  - Treasury Budget Paper No. 1, "Historical Australian Government Data": budget balance and net debt
    (actual years only; forecast years marked "(e)" are left out)

Adds an "indicators" list to VoteMap/Resources/Data/economy.json (built by build_econ.py), keeping the rest.
Downloads are kept in data-raw/econ/ so a failed download keeps the last good figures.

    python3 -I tools/build_indicators.py [--fetch]
"""
import csv
import io
import json
from zoneinfo import ZoneInfo
import re
import sys
import urllib.request
import zipfile
from datetime import date, datetime, timedelta
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
RAW = ROOT / "data-raw" / "econ"
OUT = ROOT / "VoteMap" / "Resources" / "Data" / "economy.json"
UA = {"User-Agent": "VoteMap-data-builder/0.1"}
START = "2006-01-01"
TODAY = date.today().isoformat()

RBA = "https://www.rba.gov.au/statistics/tables/csv/{}-data.csv"
ABS = "https://data.api.abs.gov.au/rest/data/ABS,{}?startPeriod={}&detail=dataonly"
ABS_SERIES = {   # file -> (dataflow/key, start)
    "abs_rents.csv": ("CPI,2.0.0/1.30014.10.50.Q", "2004-Q1"),
    "abs_dwelling_price.csv": ("RES_DWELL_ST,1.0.0/5.AUS.Q", "2005-Q1"),
    "abs_underemployment.csv": ("LF_UNDER,1.0.1/M23.3.1599.20.AUS.M", "2006-01"),
}
BUDGET_DOCS = ["https://budget.gov.au/content/bp1/download/bp1_bs-11.docx",
               "https://budget.gov.au/content/bp1/download/bp1_bs-10.docx",
               "https://budget.gov.au/content/bp1/download/bp1_bs-12.docx"]


def get(url, accept=None):
    headers = dict(UA)
    if accept:
        headers["Accept"] = accept
    with urllib.request.urlopen(urllib.request.Request(url, headers=headers), timeout=90) as r:
        return r.read()


def fetch():
    RAW.mkdir(parents=True, exist_ok=True)
    failed = []
    for table in ("g1", "g2", "h1", "h3", "h4", "h5", "f5", "f11", "f11.1", "i1"):
        try:
            (RAW / f"rba_{table}.csv").write_bytes(get(RBA.format(table)))
        except Exception as e:
            failed.append(f"RBA {table}: {e}")
    for name, (key, start) in ABS_SERIES.items():
        try:
            data = get(ABS.format(key, start), "application/vnd.sdmx.data+csv")
            if data.count(b"\n") > 5:
                (RAW / name).write_bytes(data)
        except Exception as e:
            failed.append(f"ABS {name}: {e}")
    for url in BUDGET_DOCS:   # the statement's number changes between years: find the historical one
        try:
            data = get(url)
            xml = zipfile.ZipFile(io.BytesIO(data)).read("word/document.xml").decode()
            if "Historical Australian Government Data" in re.sub(r"<[^>]+>", "", xml)[:3000]:
                (RAW / "budget_historical.docx").write_bytes(data)
                break
        except Exception:
            continue
    else:
        failed.append("Treasury historical statement not found")
    for f in failed:
        print("download failed (keeping previous):", f)


# ---------------------------------------------------------------- readers

def rba(table, series):
    """[(yyyy-mm-dd, value)] for one series of an RBA CSV table."""
    rows = list(csv.reader(open(RAW / f"rba_{table}.csv", encoding="utf-8-sig", errors="replace")))
    ids = next(r for r in rows if r and r[0] == "Series ID")
    col = ids.index(series)
    out = []
    for r in rows:
        if not r or not r[0][:1].isdigit() or len(r) <= col or not r[col].strip():
            continue
        for fmt in ("%d-%b-%Y", "%d/%m/%Y"):
            try:
                d = datetime.strptime(r[0].strip(), fmt).date().isoformat()
                break
            except ValueError:
                d = None
        if d and START <= d <= TODAY:
            out.append((d, float(r[col])))
    return out


def period_end(p):
    """'2024-Q3' -> '2024-09-30'; '2024-07' -> '2024-07-31'."""
    if "-Q" in p:
        y, q = p.split("-Q")
        m = int(q) * 3
    else:
        y, m = p.split("-")
        m = int(m)
    nxt = date(int(y) + (m == 12), m % 12 + 1, 1)
    return (nxt - timedelta(days=1)).isoformat()


def abs_series(name):
    rows = list(csv.DictReader(open(RAW / name, encoding="utf-8-sig")))
    out = sorted((period_end(r["TIME_PERIOD"]), float(r["OBS_VALUE"])) for r in rows if r.get("OBS_VALUE"))
    return out


def year_on_year(points, per_year):
    return [(d, round((v / points[i - per_year][1] - 1) * 100, 1))
            for i, (d, v) in enumerate(points) if i >= per_year]


def monthly_average(points):
    by_month = {}
    for d, v in points:
        by_month.setdefault(d[:7], []).append(v)
    return [(period_end(m), sum(vs) / len(vs)) for m, vs in sorted(by_month.items())]


def budget_tables():
    """Underlying cash balance and net debt by financial year (actuals): {'balance': [...], 'debt': [...]}."""
    xml = zipfile.ZipFile(RAW / "budget_historical.docx").read("word/document.xml").decode()
    tables = re.findall(r"<w:tbl>.*?</w:tbl>", xml, re.S)

    def rows(t):
        return [[re.sub(r"\s+", " ", "".join(re.findall(r"<w:t[^>]*>([^<]*)</w:t>", tc))).strip()
                 for tc in re.findall(r"<w:tc>.*?</w:tc>", tr, re.S)]
                for tr in re.findall(r"<w:tr[ >].*?</w:tr>", t, re.S)]

    def num(s):
        s = s.replace(",", "").replace("−", "-").strip()
        return float(s) if re.fullmatch(r"-?\d+(\.\d+)?", s) else None

    balance, debt = {}, {}
    for t in tables:
        r = rows(t)
        head = " ".join(" ".join(x) for x in r[:4])
        for row in r:
            if not row or not re.fullmatch(r"\d{4}-\d{2}", row[0]):
                continue   # skips forecast years, written "2025-26 (e)"
            vals = [num(c) for c in row[1:] if c]
            vals = [v for v in vals if v is not None]
            if "Underlying" in head and "Receipts" in head and len(vals) >= 2:
                balance.setdefault(row[0], (vals[-2], vals[-1]))      # $m, % of GDP
            elif head.startswith("Net debt") or "Net debt(b)" in head[:40]:
                if len(vals) >= 2 and "Net interest" in head:
                    debt.setdefault(row[0], (vals[0], vals[1]))       # $m, % of GDP

    def fy_points(d):
        out = []
        for fy, (m, pct) in sorted(d.items()):
            end = f"{int(fy[:4]) + 1}-06-30"
            if end >= "2006-06-30":
                out.append((end, pct, round(m / 1000, 1)))
        return out
    return {"balance": fy_points(balance), "debt": fy_points(debt)}


def aud_points():
    """End-of-month A$ in US cents (F11, from 2010), then the latest daily rate (F11.1) if it's newer."""
    monthly = [(d, v * 100) for d, v in rba("f11", "FXRUSD")]
    daily = rba("f11.1", "FXRUSD")
    if daily and (not monthly or daily[-1][0][:7] > monthly[-1][0][:7]):
        monthly.append((daily[-1][0], daily[-1][1] * 100))
    return monthly


# ---------------------------------------------------------------- the indicators

def series(spec, points, extra=None):
    pts = [[d, round(v, spec.get("round", 2))] + ([e] if e is not None else []) for d, v, *e_ in
           [(p[0], p[1], *(p[2:] or [None])) for p in points] for e in [e_[0] if e_ else None]]
    out = {k: v for k, v in spec.items() if k != "round"}
    out["points"] = pts
    if extra:
        out.update(extra)
    return out


def build():
    specs = []

    def add(spec, fn):
        try:
            pts = fn()
            if len(pts) < 4:
                raise ValueError("too few points")
            specs.append(series(spec, pts))
        except Exception as e:
            print(f"skipped {spec['id']}: {e}")

    # Cost of living
    add(dict(id="inflation", group="Cost of living", title="Inflation", chip="Inflation", suffix="%", decimals=1,
             mode="average", freq="Q", round=1,
             subtitle="How much prices rose over the past year (Consumer Price Index), each quarter.",
             context="Inflation is driven by world prices, interest rates, wages and spending, including government spending. The RBA aims to keep it between 2 and 3% on average. A government can influence it, but most of it is outside any one government's control.",
             source="Reserve Bank of Australia, table G1 (ABS Consumer Price Index, year-ended)"),
        lambda: rba("g1", "GCPIAGYP"))
    add(dict(id="wages", group="Cost of living", title="Wage growth", chip="Wages", suffix="%", decimals=1,
             mode="average", freq="Q", round=1, compare="inflation", compareLabel="Inflation",
             subtitle="How much hourly pay rose over the past year (Wage Price Index). The dashed line is inflation: when wages are above it, pay is rising faster than prices.",
             context="Wage growth follows the jobs market, productivity, inflation and decisions like the annual minimum-wage review. The Wage Price Index tracks the same jobs over time, so it isn't affected by people moving between better- and worse-paid work.",
             source="Reserve Bank of Australia, table H4 (ABS Wage Price Index, year-ended)"),
        lambda: rba("h4", "GWPIYP"))
    add(dict(id="mortgage", group="Cost of living", title="Mortgage rate", chip="Mortgage rate", suffix="%", decimals=2,
             mode="change", freq="M",
             subtitle="Banks' standard variable interest rate for owner-occupier home loans, each month. Many borrowers pay a discounted rate below this.",
             context="Mortgage rates move mainly with the RBA's cash rate, which is set independently of the government. Bank funding costs and competition also matter.",
             source="Reserve Bank of Australia, table F5 (indicator lending rates, standard variable, owner-occupier)"),
        lambda: rba("f5", "FILRHLBVS"))
    add(dict(id="rents", group="Cost of living", title="Rent increases", chip="Rents", suffix="%", decimals=1,
             mode="average", freq="Q", round=1,
             subtitle="How much rents rose over the past year, across the eight capital cities (rents part of the Consumer Price Index).",
             context="Rents follow how many homes are available for rent against how many people need them: population growth, building rates, interest rates and investor activity all play a part. State governments set most tenancy rules.",
             source="Australian Bureau of Statistics, Consumer Price Index, rents (eight capital cities)"),
        lambda: [p for p in year_on_year(abs_series("abs_rents.csv"), 4) if p[0] >= START])

    # Housing
    add(dict(id="homePrices", group="Housing", title="Average home price", chip="Home prices", prefix="$", suffix="m",
             decimals=2, mode="change", freq="Q", round=3,
             subtitle="The mean price of a residential dwelling in Australia, each quarter (ABS, from 2011).",
             context="Home prices depend on interest rates, population growth, how many homes are built, incomes and tax settings. State governments control most planning and stamp duty; the federal government sets tax rules and migration.",
             source="Australian Bureau of Statistics, Total Value of Dwellings (mean price of residential dwellings)"),
        lambda: [(d, v / 1000) for d, v in abs_series("abs_dwelling_price.csv")])
    add(dict(id="approvals", group="Housing", title="Home building approvals", chip="Building approvals", suffix="k",
             decimals=1, mode="average", freq="M", round=1, unitLabel="a month",
             subtitle="Private homes approved for building each month, in thousands (seasonally adjusted).",
             context="Approvals rise and fall with interest rates, building costs and demand. Councils and state governments decide most planning; federal policy affects demand through migration, tax and grants.",
             source="Reserve Bank of Australia, table H3 (ABS Building Approvals, private dwellings)"),
        lambda: rba("h3", "GISPSDA"))

    # Jobs and growth
    add(dict(id="employment", group="Jobs and growth", title="People in work", chip="Employment", suffix="m",
             decimals=2, mode="change", freq="M", round=3,
             subtitle="Number of people with a job, in millions, each month (seasonally adjusted).",
             context="Employment grows with the population as well as the economy, so it rises under most governments. Compare it with the unemployment rate and participation for the fuller picture.",
             source="Reserve Bank of Australia, table H5 (ABS Labour Force, employed persons)"),
        lambda: [(d, v / 1000) for d, v in rba("h5", "GLFSEPTSA")])
    add(dict(id="participation", group="Jobs and growth", title="Participation rate", chip="Participation", suffix="%",
             decimals=1, mode="change", freq="M", round=1,
             subtitle="Share of people aged 15 and over who are working or looking for work, each month.",
             context="Participation is shaped by the age of the population, childcare costs, health and how easy it is to find work. More older Australians retiring pulls it down over time.",
             source="Reserve Bank of Australia, table H5 (ABS Labour Force, participation rate)"),
        lambda: rba("h5", "GLFSPRSA"))
    add(dict(id="underemployment", group="Jobs and growth", title="Underemployment", chip="Underemployment", suffix="%",
             decimals=1, mode="change", freq="M", round=1,
             subtitle="Share of the labour force who have a job but want, and are available for, more hours.",
             context="Underemployment shows slack the unemployment rate misses: people working part-time who want more work. It tends to rise in downturns and with the growth of casual and part-time jobs.",
             source="Australian Bureau of Statistics, Labour Force, underemployment rate (seasonally adjusted)"),
        lambda: abs_series("abs_underemployment.csv"))
    add(dict(id="gdp", group="Jobs and growth", title="Economic growth", chip="GDP growth", suffix="%", decimals=1,
             mode="average", freq="Q", round=1,
             subtitle="How much the economy grew over the past year (real GDP, after inflation), each quarter.",
             context="GDP growth swings with world conditions, commodity prices, interest rates and events like the 2008 financial crisis and COVID. Population growth adds to it, so also look at GDP per person.",
             source="Reserve Bank of Australia, table H1 (ABS National Accounts, real GDP, year-ended)"),
        lambda: rba("h1", "GGDPCVGDPY"))
    add(dict(id="gdpPerPerson", group="Jobs and growth", title="Growth per person", chip="GDP per person", suffix="%",
             decimals=1, mode="average", freq="Q", round=1,
             subtitle="How much the economy grew over the past year per person (real GDP per capita). Below zero is a \"per capita recession\".",
             context="When the population grows faster than the economy, GDP can rise while output per person falls. This shows growth in living standards more closely than total GDP.",
             source="Reserve Bank of Australia, table H1 (ABS National Accounts, real GDP per capita, year-ended)"),
        lambda: rba("h1", "GGDPCVGDPFY"))

    # Government finances
    try:
        b = budget_tables()
        budget_src = "Treasury, Budget Paper No. 1, Historical Australian Government Data (actual results)"
        if len(b["balance"]) >= 4:
            specs.append(series(dict(
                id="budget", group="Government finances", title="Budget balance", chip="Budget", suffix="% of GDP",
                decimals=1, mode="average", freq="FY", style="bars", extraLabel="$bn",
                subtitle="The federal government's underlying cash balance each financial year, as a share of the economy. Above zero is a surplus, below is a deficit.",
                context="Budgets swing with the economy and commodity prices as well as government decisions: tax revenue falls and payments rise in downturns, as in 2008–09 and COVID. Each year is counted under the prime minister in office for most of it.",
                source=budget_src), b["balance"]))
        if len(b["debt"]) >= 4:
            specs.append(series(dict(
                id="debt", group="Government finances", title="Government net debt", chip="Net debt", suffix="% of GDP",
                decimals=1, mode="change", freq="FY", style="bars", extraLabel="$bn",
                subtitle="Federal government net debt at the end of each financial year (what it owes minus its cash and investments), as a share of the economy.",
                context="Debt builds up when budgets are in deficit and is measured against the size of the economy. Earlier deficits, interest rates and economic growth all affect it.",
                source=budget_src), b["debt"]))
    except Exception as e:
        print(f"skipped budget/debt: {e}")

    # Money and trade
    add(dict(id="aud", group="Money and trade", title="Australian dollar", chip="Aussie dollar", suffix=" US¢",
             decimals=1, mode="change", freq="M", round=1,
             subtitle="What one Australian dollar buys in US cents at the end of each month (from 2010), and the latest day.",
             context="The dollar moves with commodity prices, interest rates here and overseas, and global risk appetite. A lower dollar helps exporters and makes imports and overseas travel dearer.",
             source="Reserve Bank of Australia, tables F11 and F11.1 (exchange rates, A$1 = USD)"),
        lambda: aud_points())
    add(dict(id="trade", group="Money and trade", title="Trade balance", chip="Trade", prefix="$", suffix="bn",
             decimals=1, mode="average", freq="Q", round=1, unitLabel="a quarter",
             subtitle="Exports minus imports of goods and services each quarter, in billions of dollars (inflation-adjusted). Above zero means Australia sold more than it bought.",
             context="The trade balance swings mostly with prices for iron ore, coal and gas, and with how much Australians spend on imports. Government policy has a smaller effect.",
             source="Reserve Bank of Australia, table I1 (ABS Balance of Payments, exports and imports)"),
        lambda: [(d, (x - m) / 1000) for (d, x), (_, m) in zip(rba("i1", "HXEGSCVTOT"), rba("i1", "HMIGSCVTOT"))])
    return specs


def main():
    if "--fetch" in sys.argv:
        fetch()
    doc = json.loads(OUT.read_text())
    old = {i["id"]: i for i in doc.get("indicators", [])}
    new = build()
    ids = {i["id"] for i in new}
    keep = [old[k] for k in old if k not in ids]   # a source failed this time: keep last good copy
    doc["indicators"] = new + keep
    doc["built"] = datetime.now(ZoneInfo("Australia/Melbourne")).isoformat(timespec="seconds")
    OUT.write_text(json.dumps(doc, separators=(",", ":"), ensure_ascii=False))
    for i in doc["indicators"]:
        p = i["points"]
        print(f"{i['id']:16} {len(p):4} points  {p[0][0]} → {p[-1][0]}  latest {p[-1][1]}{i.get('suffix', '')}")
    if keep:
        print("kept from before:", [k["id"] for k in keep])


if __name__ == "__main__":
    main()

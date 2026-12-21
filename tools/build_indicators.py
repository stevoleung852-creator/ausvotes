#!/usr/bin/env python3
"""More economic indicators for the Economy page, from official sources (standard library only).

  - Reserve Bank of Australia statistical tables (CSV): inflation, wages, mortgage rates, employment,
    participation, GDP, dwelling approvals, the Australian dollar, trade
  - Australian Bureau of Statistics data API: rents, electricity and gas prices (CPI), mean dwelling price, underemployment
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
    "abs_electricity.csv": ("CPI,2.0.0/1.40055.10.50.Q", "2004-Q1"),
    "abs_gas.csv": ("CPI,2.0.0/1.115524.10.50.Q", "2004-Q1"),
    # Producer price index, input from electricity supply to manufacturing (ABS table 13, A2309192C)
    "abs_ppi_electricity.csv": ("PPI,1.1.3/1.7015262.INPUT.Q", "2004-Q1"),
    "abs_job_vacancies.csv": ("JV,1.0/M1.7.TOT.20.AUS.Q", "2004-Q1"),            # thousands, seasonally adjusted
    "abs_completions.csv": ("BUILDING_ACTIVITY,1.0.0/M7.AUS.CUR.1.9.100.20.Q", "2004-Q1"),  # new homes completed, SA
    "abs_awe.csv": ("AWE,1.0.0/3.1.3.7.TOT.20.AUS.S", "2004"),                 # full-time adult ordinary earnings, half-yearly
    "abs_erp.csv": ("ERP_Q,1.0.0/1.3.TOT.AUS.Q", "2004-Q1"),                    # estimated resident population
    "abs_dwelling_price.csv": ("RES_DWELL_ST,1.0.0/5.AUS.Q", "2005-Q1"),
    # Median sale prices of established houses (3) and attached dwellings (4), and how many sold (1, 2), per capital city
    "abs_capital_medians.csv": ("RES_DWELL,1.0.0/1+2+3+4.1GSYD+2GMEL+3GBRI+4GADE+5GPER+6GHOB+7GDAR+8ACTE.Q", "2005-Q1"),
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
    for table in ("g1", "g2", "h1", "h2", "h3", "h4", "h5", "e2", "f5", "f6", "f7", "f11", "f11.1", "i1", "i2"):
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
    try:
        page = get(FWO_PAGE).decode("utf-8", "replace")
        m = re.search(r"As of (\d{1,2} \w+ \d{4}), the National Minimum Wage is \$([\d.]+) per hour", re.sub(r"<[^>]+>|\s+", " ", page))
        if not m:
            raise ValueError("no current rate on the page")
        (RAW / "fwo_minimum_wage.json").write_text(json.dumps({"from": m.group(1), "hourly": float(m.group(2))}))
    except Exception as e:
        failed.append(f"Fair Work Ombudsman minimum wage: {e}")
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
    """'2024-Q3' -> '2024-09-30'; '2024-07' -> '2024-07-31'; '2024-S2' -> '2024-12-31'."""
    if "-S" in p:
        y, h = p.split("-S")
        m = int(h) * 6
    elif "-Q" in p:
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


def budget_tables(document=None, estimates=False):
    """Underlying cash balance, net debt, payments and tax receipts by financial year (actuals):
    {'balance': [...], 'debt': [...], 'payments': [...], 'tax': [...]}."""
    xml = zipfile.ZipFile(document or RAW / "budget_historical.docx").read("word/document.xml").decode()
    tables = re.findall(r"<w:tbl>.*?</w:tbl>", xml, re.S)

    def rows(t):
        return [[re.sub(r"\s+", " ", "".join(re.findall(r"<w:t[^>]*>([^<]*)</w:t>", tc))).strip()
                 for tc in re.findall(r"<w:tc>.*?</w:tc>", tr, re.S)]
                for tr in re.findall(r"<w:tr[ >].*?</w:tr>", t, re.S)]

    def num(s):
        s = s.replace(",", "").replace("−", "-").strip()
        return float(s) if re.fullmatch(r"-?\d+(\.\d+)?", s) else None

    balance, debt, payments, tax = {}, {}, {}, {}
    for t in tables:
        r = rows(t)
        head = " ".join(" ".join(x) for x in r[:4])
        for row in r:
            if estimates and row:
                row[0] = row[0].removesuffix(" (e)")
            if not row or not re.fullmatch(r"\d{4}-\d{2}", row[0]):
                continue   # skips forecast years, written "2025-26 (e)"
            vals = [num(c) for c in row[1:] if c]
            vals = [v for v in vals if v is not None]
            if "Underlying" in head and "Receipts" in head and len(vals) >= 2:
                balance.setdefault(row[0], (vals[-2], vals[-1]))      # $m, % of GDP
                if len(vals) >= 5:
                    payments.setdefault(row[0], (vals[2], vals[4]))   # $m, (real growth), % of GDP
            elif head.lstrip().startswith("Taxation receipts") and len(vals) >= 2:
                tax.setdefault(row[0], (vals[0], vals[1]))            # $m, % of GDP
            elif head.startswith("Net debt") or "Net debt(b)" in head[:40]:
                if len(vals) >= 2 and "Net interest" in head:
                    debt.setdefault(row[0], (vals[0], vals[1]))       # $m, % of GDP

    def fy_points(d):
        out = []
        for fy, (m, pct) in sorted(d.items()):
            end = f"{int(fy[:4]) + 1}-06-30"
            if end >= "2006-06-30":
                out.append((end, pct, round(m / 1000, 3 if estimates else 1)))
        return out
    return {"balance": fy_points(balance), "debt": fy_points(debt), "payments": fy_points(payments),
            "tax": fy_points(tax)}


# National minimum wage, $ an hour, and when each rate started: Australian Fair Pay Commission decisions to 2008,
# then Fair Work Commission annual wage reviews. Weekly rates over a 38-hour week. The newest rate is read from
# the Fair Work Ombudsman each run (FWO_PAGE); the Commission's own site turns away automated downloads, so earlier
# years are kept here.
FWO_PAGE = "https://www.fairwork.gov.au/pay-and-wages/minimum-wages"
MINIMUM_WAGE = [("2006-12-01", 511.86), ("2007-10-01", 522.12), ("2008-10-01", 543.78), ("2010-07-01", 569.90),
                ("2011-07-01", 589.30), ("2012-07-01", 606.40), ("2013-07-01", 622.20), ("2014-07-01", 640.90),
                ("2015-07-01", 656.90), ("2016-07-01", 672.70), ("2017-07-01", 694.90), ("2018-07-01", 719.20),
                ("2019-07-01", 740.80), ("2020-07-01", 753.80), ("2021-07-01", 772.60), ("2022-07-01", 812.60),
                ("2023-07-01", 882.80), ("2024-07-01", 915.90), ("2025-07-01", 948.00)]


def minimum_wage_points():
    """[(date it started, $ an hour, % rise on the rate before)]."""
    pts = [(d, w / 38) for d, w in MINIMUM_WAGE]
    try:
        cur = json.loads((RAW / "fwo_minimum_wage.json").read_text())
        d = datetime.strptime(cur["from"], "%d %B %Y").date().isoformat()
        if d > pts[-1][0]:
            pts.append((d, cur["hourly"]))
    except (OSError, ValueError, KeyError):
        pass
    return [(d, v, round((v / pts[i - 1][1] - 1) * 100, 2) if i else None) for i, (d, v) in enumerate(pts)]


def real_wages():
    """Wage growth after inflation: (1 + wages) / (1 + prices) - 1, each quarter."""
    infl = dict(rba("g1", "GCPIAGYP"))
    return [(d, ((1 + w / 100) / (1 + infl[d] / 100) - 1) * 100) for d, w in rba("h4", "GWPIYP") if d in infl]


def unemployed_per_vacancy():
    """Unemployed people for each job vacancy. Vacancies are counted mid-quarter (Feb, May, Aug, Nov), so they're
    matched with unemployment in that month."""
    unemp = {d[:7]: v for d, v in rba("h5", "GLFSUPSA")}
    out = []
    for d, jv in abs_series("abs_job_vacancies.csv"):
        mid = f"{d[:4]}-{int(d[5:7]) - 1:02d}"
        if mid in unemp and jv:
            out.append((d, unemp[mid] / jv))
    return out


def price_to_income():
    """Average home price over a year of average full-time earnings (ordinary time), each half-year."""
    awe = dict(abs_series("abs_awe.csv"))
    homes = dict(abs_series("abs_dwelling_price.csv"))   # $ thousands
    return [(d, homes[d] * 1000 / (w * 52)) for d, w in sorted(awe.items()) if d in homes]


def capital_median(price_measure, count_measure):
    """Each capital city's median sale price ($ thousands), averaged across the eight capitals weighted by how many
    sold that quarter; only quarters with all eight."""
    by = {}
    for r in csv.DictReader(open(RAW / "abs_capital_medians.csv", encoding="utf-8-sig")):
        if r.get("OBS_VALUE"):
            by.setdefault((r["MEASURE"], r["TIME_PERIOD"]), {})[r["REGION"]] = float(r["OBS_VALUE"])
    out = []
    for (m, period), prices in by.items():
        counts = by.get((count_measure, period), {})
        if m != price_measure or len(prices) < 8 or any(c not in counts for c in prices):
            continue
        total = sum(counts[c] for c in prices)
        out.append((period_end(period), sum(prices[c] * counts[c] for c in prices) / total))
    return sorted(out)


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
    energy_context = (" Government energy bill rebates are counted as lower prices: the Energy Bill Relief Fund, "
                      "paid from July 2023, pulled measured prices down, and they jump back up when rebates end. "
                      "Wholesale prices, network charges and the 2022 energy crisis also drive bills; state and "
                      "federal governments and regulators each control parts of them.")
    add(dict(id="electricity", group="Cost of living", title="Electricity prices", chip="Electricity", suffix="%",
             decimals=1, mode="average", freq="Q", round=1,
             subtitle="How much household electricity prices rose over the past year, across the eight capital cities (electricity part of the Consumer Price Index).",
             context="Electricity bills rose steeply from 2008 to 2014 as network costs climbed and the carbon price (July 2012 to July 2014) applied, then fell when it was repealed." + energy_context,
             source="Australian Bureau of Statistics, Consumer Price Index, electricity (eight capital cities)"),
        lambda: [p for p in year_on_year(abs_series("abs_electricity.csv"), 4) if p[0] >= START])
    add(dict(id="gas", group="Cost of living", title="Gas prices", chip="Gas", suffix="%",
             decimals=1, mode="average", freq="Q", round=1,
             subtitle="How much household gas (and other home fuel) prices rose over the past year, across the eight capital cities (Consumer Price Index).",
             context="East-coast gas prices have followed export prices since the Queensland LNG plants opened around 2015, and spiked after Russia invaded Ukraine in 2022." + energy_context,
             source="Australian Bureau of Statistics, Consumer Price Index, gas and other household fuels (eight capital cities)"),
        lambda: [p for p in year_on_year(abs_series("abs_gas.csv"), 4) if p[0] >= START])

    # Housing
    add(dict(id="homePrices", group="Housing", title="Average home price", chip="Home prices", prefix="$", suffix="m",
             decimals=2, mode="change", freq="Q", round=3,
             subtitle="The mean price of a residential dwelling in Australia, each quarter (ABS, from 2011).",
             context="Home prices depend on interest rates, population growth, how many homes are built, incomes and tax settings. State governments control most planning and stamp duty; the federal government sets tax rules and migration.",
             source="Australian Bureau of Statistics, Total Value of Dwellings (mean price of residential dwellings)"),
        lambda: [(d, v / 1000) for d, v in abs_series("abs_dwelling_price.csv")])
    capital_context = "Houses are detached homes; units are flats, apartments and townhouses. The gap between them shows how much more buyers pay for land and space. Prices depend on interest rates, population growth, how many homes are built, incomes and tax settings."
    add(dict(id="housePrice", group="Housing", title="Median house price", chip="Houses", prefix="$", suffix="m",
             decimals=2, mode="change", freq="Q", round=3,
             subtitle="The median sale price of an established house in the capital cities each quarter: each city's median, weighted by how many houses sold there. The latest quarter counts only sales registered so far, so it is often revised.",
             context=capital_context,
             source="Australian Bureau of Statistics, Residential Dwellings: median price of established house transfers, by capital city (weighted by number of transfers; calculated)"),
        lambda: [(d, v / 1000) for d, v in capital_median("3", "1")])
    add(dict(id="unitPrice", group="Housing", title="Median unit price", chip="Units", prefix="$", suffix="m",
             decimals=2, mode="change", freq="Q", round=3,
             subtitle="The median sale price of a unit, flat or townhouse in the capital cities each quarter: each city's median, weighted by how many sold there. The latest quarter counts only sales registered so far, so it is often revised.",
             context=capital_context,
             source="Australian Bureau of Statistics, Residential Dwellings: median price of attached dwelling transfers, by capital city (weighted by number of transfers; calculated)"),
        lambda: [(d, v / 1000) for d, v in capital_median("4", "2")])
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

    # Prices, incomes and borrowing: what households feel
    add(dict(id="underlyingInflation", group="Prices", title="Underlying inflation", chip="Underlying",
             suffix="%", decimals=1, mode="average", freq="Q", round=1,
             subtitle="Inflation with the biggest price swings each quarter left out (the \"trimmed mean\"). It's the measure the Reserve Bank watches most closely when setting interest rates.",
             context="Headline inflation can jump with one-off changes, like petrol prices, energy rebates or a new tax. Underlying inflation strips those out to show the broad trend. The Reserve Bank aims to keep inflation between 2% and 3%.",
             source="Reserve Bank of Australia, table G1 (trimmed mean inflation, year-ended)"),
        lambda: rba("g1", "GCPIOCPMTMYP"))
    add(dict(id="realWages", group="Incomes", title="Real wage growth", chip="Real wages",
             suffix="%", decimals=1, mode="average", freq="Q", round=1,
             subtitle="How much wages rose over the past year after taking out inflation. Above zero, pay buys more than a year ago; below zero, it buys less.",
             context="Real wages fell in 2022–23 when inflation outran wage rises, and recovered as inflation eased. Over the long run they depend mostly on productivity. Calculated here from the Wage Price Index and the Consumer Price Index.",
             source="Reserve Bank of Australia, tables H4 (Wage Price Index) and G1 (Consumer Price Index); calculated"),
        real_wages)
    add(dict(id="householdIncome", group="Incomes", title="Household income growth", chip="Household income",
             suffix="%", decimals=1, mode="average", freq="Q", round=1,
             subtitle="How much the total income households have to spend grew over the past year, after tax and inflation (real household disposable income).",
             context="It counts wages, business and investment income and government payments, minus tax and interest. Higher interest rates and income tax from bracket creep pushed it down in 2022–24. It's a total for all households, so population growth adds to it.",
             source="Reserve Bank of Australia, table H2 (ABS National Accounts, real household disposable income)"),
        lambda: rba("h2", "GGDPICHRDIY"))
    add(dict(id="mortgagePaid", group="Interest rates", title="Average mortgage rate paid", chip="Rate paid",
             suffix="%", decimals=2, mode="change", freq="M", round=2,
             subtitle="The average interest rate on all existing owner-occupier home loans, what borrowers are actually paying (RBA, from 2019).",
             context="Most borrowers pay less than the banks' advertised standard rate because of discounts. Fixed-rate loans taken out when rates were low kept this down until they rolled off in 2023–24.",
             source="Reserve Bank of Australia, table F6 (outstanding owner-occupier housing loans, all institutions)"),
        lambda: rba("f6", "FLRHOOTA"))
    add(dict(id="bizLoanPaid", group="Interest rates", title="Average small business rate paid", chip="Business rate paid",
             suffix="%", decimals=2, mode="change", freq="M", round=2,
             subtitle="The average interest rate on all existing small business loans (RBA, from 2019).",
             context="Business loan rates follow the Reserve Bank's cash rate. This is what small businesses actually pay across all their loans, below the banks' indicator rate.",
             source="Reserve Bank of Australia, table F7 (outstanding small business loans)"),
        lambda: rba("f7", "FLRBFOSBT"))

    # Jobs
    add(dict(id="vacancies", group="Jobs", title="Job vacancies", chip="Vacancies", suffix="k",
             decimals=0, mode="average", freq="Q", round=1, unitLabel="jobs",
             subtitle="Jobs employers are trying to fill, in thousands, each quarter (seasonally adjusted). The ABS paused this survey from mid-2008 to late 2009.",
             context="Vacancies rise when businesses are hiring faster than they can find staff and fall early in downturns, often before unemployment rises. They hit record highs in 2022.",
             source="Australian Bureau of Statistics, Job Vacancies, Australia (seasonally adjusted)"),
        lambda: [p for p in abs_series("abs_job_vacancies.csv") if p[0] >= START])
    add(dict(id="unemployedPerVacancy", group="Jobs", title="Unemployed people per vacancy", chip="Per vacancy",
             decimals=1, mode="average", freq="Q", round=2, unitLabel="people",
             subtitle="How many unemployed people there are for each job vacancy. Lower means jobs are easier to find; under 2 is a very tight job market.",
             context="This shows how tight the job market is more directly than the unemployment rate alone. It fell to record lows around 1 in 2022. Calculated from ABS unemployed people and job vacancies in the same month.",
             source="Australian Bureau of Statistics, Labour Force and Job Vacancies (via RBA table H5); calculated"),
        unemployed_per_vacancy)

    # Economic growth
    add(dict(id="householdSpending", group="Economic growth", title="Household spending growth", chip="Household spending",
             suffix="%", decimals=1, mode="average", freq="Q", round=1,
             subtitle="How much households' spending grew over the past year, after inflation. It's just over half of the economy.",
             context="Household spending slows when interest rates rise, real incomes fall or confidence drops, and is the first part of the economy to feel rate changes.",
             source="Reserve Bank of Australia, table H2 (ABS National Accounts, household consumption, year-ended)"),
        lambda: rba("h2", "GGDPECCVPSHY"))
    add(dict(id="productivity", group="Economic growth", title="Productivity growth", chip="Productivity",
             suffix="%", decimals=1, mode="average", freq="Q", round=1,
             subtitle="How much more the economy (outside farming) produced per hour worked than a year earlier.",
             context="Productivity is what lets wages and living standards rise over time. It has grown slowly in Australia, as in most rich countries, since the mid-2000s. It swung widely during COVID as lower-paid jobs disappeared and came back.",
             source="Reserve Bank of Australia, table H4 (ABS National Accounts, non-farm labour productivity per hour, year-ended)"),
        lambda: rba("h4", "GNFPROSQP"))

    # Housing
    add(dict(id="completions", group="Housing", title="Homes completed", chip="Completions", suffix="k",
             decimals=1, mode="average", freq="Q", round=1, unitLabel="a quarter",
             subtitle="New homes finished each quarter, in thousands (seasonally adjusted). Unlike approvals, these are homes people can move into.",
             context="Completions lag approvals by a year or more, and not every approved home is built. Construction costs, builder insolvencies, labour shortages and interest rates all affect how many get finished.",
             source="Australian Bureau of Statistics, Building Activity, Australia (new dwelling units completed, seasonally adjusted)"),
        lambda: [(d, v / 1000) for d, v in abs_series("abs_completions.csv") if d >= START])
    add(dict(id="priceToIncome", group="Housing", title="Home price to income", chip="Price to income",
             suffix=" years", decimals=1, mode="change", freq="M", round=2,
             subtitle="How many years of average full-time earnings it takes to equal the average home price (before tax, from 2012).",
             context="Home prices have risen faster than earnings, so it takes more years of income to buy. Lower interest rates let buyers borrow more, which pushed prices up relative to incomes. Calculated from ABS average home prices and average weekly ordinary-time earnings.",
             source="Australian Bureau of Statistics, Total Value of Dwellings and Average Weekly Earnings; calculated"),
        price_to_income)
    add(dict(id="householdDebt", group="Housing", title="Household debt to income", chip="Household debt",
             suffix="%", decimals=0, mode="change", freq="Q", round=1,
             subtitle="What households owe, mostly mortgages, as a share of a year's disposable income.",
             context="Australian households have high debt by world standards, mostly because of large mortgages. Higher debt makes households more sensitive to interest rate rises.",
             source="Reserve Bank of Australia, table E2 (household debt to disposable income)"),
        lambda: rba("e2", "BHFDDIT"))

    # Business
    add(dict(id="businessInvestment", group="Business", title="Business investment growth", chip="Investment",
             suffix="%", decimals=1, mode="average", freq="Q", round=1,
             subtitle="How much businesses' spending on buildings, equipment and software grew over the past year, after inflation.",
             context="Business investment builds the economy's future capacity. It swings with the mining cycle (a boom to 2012, then a long fall), interest rates, tax settings and confidence.",
             source="Reserve Bank of Australia, table H2 (ABS National Accounts, business investment, year-ended)"),
        lambda: rba("h2", "GGDPECCVPSBY"))
    add(dict(id="profitShare", group="Business", title="Company profit share", chip="Profit share",
             suffix="%", decimals=1, mode="change", freq="Q", round=1,
             subtitle="Company profits (gross operating surplus of private non-financial companies) as a share of the economy's output.",
             context="The profit share rises with mining profits when commodity prices are high, as in 2011 and 2021–22, and falls when they drop. Outside mining it has been fairly steady.",
             source="Reserve Bank of Australia, table H2 (ABS National Accounts, private non-financial corporations' gross operating surplus share)"),
        lambda: rba("h2", "GGDPICGOSPCS"))

    # Trade and the dollar, and population
    add(dict(id="commodityPrices", group="Trade and the dollar", title="Commodity prices", chip="Commodities",
             decimals=0, mode="change", freq="M", round=1,
             subtitle="An index of prices for Australia's main commodity exports (iron ore, coal, gas, gold, wheat and more), in Australian dollars.",
             context="Commodity prices drive Australia's export income, company tax revenue and the budget. They boomed in 2011 and again in 2021–22. Higher prices also tend to lift the Australian dollar.",
             source="Reserve Bank of Australia, table I2 (index of commodity prices, A$)"),
        lambda: rba("i2", "GRCPAIAD"))
    add(dict(id="termsOfTrade", group="Trade and the dollar", title="Terms of trade", chip="Terms of trade",
             decimals=0, mode="change", freq="Q", round=1,
             subtitle="Export prices compared with import prices (index). Higher means a shipload of exports buys more imports.",
             context="A higher terms of trade raises national income without producing more, as in the mining booms. It moves mostly with iron ore, coal and gas prices.",
             source="Reserve Bank of Australia, table H1 (ABS National Accounts, terms of trade)"),
        lambda: rba("h1", "GOPITT"))
    add(dict(id="populationGrowth", group="Population", title="Population growth", chip="Population growth",
             suffix="%", decimals=1, mode="average", freq="Q", round=2,
             subtitle="How much Australia's population grew over the past year (births minus deaths, plus net overseas migration).",
             context="Net overseas migration makes up most of the growth and swings the most: borders closed in 2020–21, then arrivals surged in 2022–23. Births have been falling as a share of the population.",
             source="Australian Bureau of Statistics, National, state and territory population (estimated resident population)"),
        lambda: [p for p in year_on_year(abs_series("abs_erp.csv"), 4) if p[0] >= START])

    # What businesses pay: wages, power and borrowing
    biz_note = (" Company insolvencies have many causes, and these figures show costs rising, not how much each "
                "contributed.")
    try:
        mw = minimum_wage_points()
        specs.append(series(dict(
            id="minimumWage", group="Population and business", title="National minimum wage", chip="Minimum wage",
            prefix="$", suffix="/hr", decimals=2, mode="change", freq="M", extraLabel="% rise",
            subtitle="The lowest hourly rate most adult employees can be paid, set each year by the Fair Work Commission (before 2009, the Australian Fair Pay Commission). Award rates rise by similar amounts.",
            context="The Commission weighs living costs, wages, jobs and business conditions each year. It froze the rate in 2009 after the financial crisis, gave smaller rises in 2020 during COVID, and larger ones from 2022 as inflation rose. Higher minimum and award wages raise costs for employers, especially in hospitality, retail and care." + biz_note,
            source="Fair Work Commission annual wage reviews (Australian Fair Pay Commission to 2008); current rate from the Fair Work Ombudsman"),
            [(d, v, e) for d, v, e in mw]))
    except Exception as e:
        print(f"skipped minimumWage: {e}")
    add(dict(id="bizElectricity", group="Population and business", title="Business electricity prices", chip="Business power",
             suffix="%", decimals=1, mode="average", freq="Q", round=1,
             subtitle="How much the electricity bought by Australian manufacturers rose in price over the past year (ABS producer price index).",
             context="Business power prices follow wholesale electricity and network charges. They rose sharply in 2022 (up 23% in a year at the peak) after coal plant outages, high gas and coal prices and the war in Ukraine, eased in 2023–24 as wholesale prices fell, and rose again in 2024–25." + biz_note,
             source="Australian Bureau of Statistics, Producer Price Indexes, input from electricity supply to manufacturing (A2309192C)"),
        lambda: [p for p in year_on_year(abs_series("abs_ppi_electricity.csv"), 4) if p[0] >= START])
    add(dict(id="bizLoanRate", group="Population and business", title="Small business loan rate", chip="Business loans",
             suffix="%", decimals=2, mode="change", freq="M", round=2,
             subtitle="Banks' indicator variable interest rate on small business term loans, each month. Many businesses pay less, and overdrafts cost more.",
             context="Business loan rates follow the Reserve Bank's cash rate, which rose from 0.1% to 4.35% in 2022–23. Higher repayments squeeze businesses that borrowed when rates were low." + biz_note,
             source="Reserve Bank of Australia, table F5 (indicator lending rates, small business, variable, term)"),
        lambda: rba("f5", "FILRSBVRT"))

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
        if len(b["payments"]) >= 4:
            specs.append(series(dict(
                id="spending", group="Government finances", title="Government spending", chip="Spending",
                suffix="% of GDP", decimals=1, mode="change", freq="FY", extraLabel="$bn",
                subtitle="What the federal government paid out each financial year (cash payments), as a share of the economy.",
                context="Spending rises in downturns as support payments grow, as in 2008–09 and COVID, and with long-term costs like the NDIS, aged care, health, defence and interest on debt. Each year is counted under the prime minister in office for most of it.",
                source=budget_src + ", payments"), b["payments"]))
        if len(b["tax"]) >= 4:
            specs.append(series(dict(
                id="tax", group="Government finances", title="Tax income", chip="Tax income",
                suffix="% of GDP", decimals=1, mode="change", freq="FY", extraLabel="$bn",
                subtitle="Tax the federal government collected each financial year (taxation receipts, mostly income and company tax and GST), as a share of the economy.",
                context="Tax income rises when wages, profits and commodity prices are high, and when inflation pushes people into higher tax brackets. It falls in downturns and with tax cuts. Each year is counted under the prime minister in office for most of it.",
                source=budget_src + ", taxation receipts"), b["tax"]))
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

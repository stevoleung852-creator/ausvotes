#!/usr/bin/env python3
"""Each Economy figure broken down by state, industry or category, from official sources (standard library only).

  - Australian Bureau of Statistics data API: inflation by capital city and by category (CPI), wage growth by
    state and industry (WPI), jobs by state (Labour Force), mean home price by state, building approvals by
    state, net overseas migration by state, economic growth by industry (GVA) and spending growth by state
    (state final demand)
  - Reserve Bank of Australia tables already downloaded by build_indicators.py: mortgage rates by loan type
    (F5), the Australian dollar against other currencies (F11), exports and imports by type (I1)

Adds "breakdowns" ({figure id: [breakdown]}) to VoteMap/Resources/Data/economy.json, keeping the rest. Each
breakdown has a label ("State", "Industry"...), units, and per row a history of [date, value] since 2015.
Downloads are kept in data-raw/econ/ so a failed download keeps the last good figures.

    python3 -I tools/build_breakdowns.py [--fetch]
"""
import csv
import io
import json
import sys
import urllib.request
from datetime import date, timedelta
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
RAW = ROOT / "data-raw" / "econ"
OUT = ROOT / "VoteMap" / "Resources" / "Data" / "economy.json"
UA = {"User-Agent": "VoteMap-data-builder/0.1", "Accept": "application/vnd.sdmx.data+csv"}
ABS = "https://data.api.abs.gov.au/rest/data/ABS,{}?startPeriod={}&detail=dataonly"
SINCE = "2006-01-01"   # history kept for each row (the state view of Economy charts it from 2006)

STATES = "1+2+3+4+5+6+7+8"
STATE_NAMES = {"1": "New South Wales", "2": "Victoria", "3": "Queensland", "4": "South Australia",
               "5": "Western Australia", "6": "Tasmania", "7": "Northern Territory", "8": "Australian Capital Territory"}
CITY_NAMES = {"1": "Sydney", "2": "Melbourne", "3": "Brisbane", "4": "Adelaide", "5": "Perth", "6": "Hobart",
              "7": "Darwin", "8": "Canberra"}
CPI_GROUPS = {"20001": "Food and drinks", "20006": "Alcohol and tobacco", "20002": "Clothing and footwear",
              "20003": "Housing", "20004": "Furnishings and household services", "115486": "Health",
              "20005": "Transport", "115488": "Communication", "115489": "Recreation and culture",
              "115493": "Education", "126670": "Insurance and financial services"}
INDUSTRIES = {"A": "Agriculture, forestry and fishing", "B": "Mining", "C": "Manufacturing",
              "D": "Electricity, gas, water and waste", "E": "Construction", "F": "Wholesale trade", "G": "Retail trade",
              "H": "Accommodation and food", "I": "Transport, postal and warehousing", "J": "Information media and telecoms",
              "K": "Financial and insurance", "L": "Rental, hiring and real estate", "M": "Professional, scientific and technical",
              "N": "Administrative and support", "O": "Public administration and safety", "P": "Education and training",
              "Q": "Health care and social assistance", "R": "Arts and recreation", "S": "Other services"}
DIVS = "+".join(INDUSTRIES)

ABS_FILES = {   # file -> (dataflow/key, start)
    "bd_cpi_city.csv": (f"CPI,2.0.0/1.10001.10.{STATES}.Q", "2005-Q1"),
    "bd_cpi_group.csv": (f"CPI,2.0.0/1.{'+'.join(CPI_GROUPS)}.10.50.Q", "2005-Q1"),
    "bd_wpi_state.csv": (f"WPI,1.2.0/3.THRPEB.7.TOT.10.{STATES}.Q", "2005-Q1"),
    "bd_wpi_industry.csv": (f"WPI,1.2.0/3.THRPEB.7.{DIVS}.10.AUS.Q", "2005-Q1"),
    "bd_lf_state.csv": (f"LF,1.0.0/M3+M12+M13.3.1599.20.{STATES}.M", "2005-01"),
    "bd_under_state.csv": (f"LF_UNDER,1.0.1/M23.3.1599.20.{STATES}.M", "2005-01"),
    # The ABS doesn't seasonally adjust the territories' monthly jobs figures; trend is the closest.
    "bd_lf_terr.csv": ("LF,1.0.0/M3+M12+M13.3.1599.30.7+8.M", "2005-01"),
    "bd_under_terr.csv": ("LF_UNDER,1.0.1/M23.3.1599.30.7+8.M", "2005-01"),
    "bd_dwell_state.csv": (f"RES_DWELL_ST,1.0.0/5.{STATES}.Q", "2005-Q1"),
    "bd_capital_medians.csv": ("RES_DWELL,1.0.0/3+4.1GSYD+2GMEL+3GBRI+4GADE+5GPER+6GHOB+7GDAR+8ACTE.Q", "2005-Q1"),
    "bd_approvals_state.csv": (f"BA_GCCSA,1.0.0/1.1.1.1.100.10.{STATES}.M", "2004-01"),
    "bd_nom_state.csv": (f"NOM_FY,1.0.0/3.TOT.3.{STATES}.A", "2006"),
    "bd_gva_industry.csv": (f"ANA_IND_GVA,1.0.0/VCH.GPM.SSS.20.{DIVS}.AUS.Q", "2005-Q1"),
    "bd_sfd_state.csv": (f"ANA_SFD,1.0.0/VCH.SFD.SSS.20.{STATES}.Q", "2005-Q1"),
}


CPI_PAGE = "https://www.abs.gov.au/statistics/economy/price-indexes-and-inflation/consumer-price-index-australia/latest-release"
# The last quarterly CPI (September quarter 2025): rents by capital city back to 1972. The monthly CPI that
# replaced it has rents by city only from July 2022, so the two are joined.
CPI_QUARTERLY_T9 = "https://www.abs.gov.au/statistics/economy/price-indexes-and-inflation/consumer-price-index-australia/sep-quarter-2025/640107.xlsx"


def fetch_rents():
    import re
    try:
        get = lambda u: urllib.request.urlopen(urllib.request.Request(u, headers={"User-Agent": UA["User-Agent"]}), timeout=120).read()
        if not (RAW / "cpi_q_table9.xlsx").exists():
            (RAW / "cpi_q_table9.xlsx").write_bytes(get(CPI_QUARTERLY_T9))
        page = get(CPI_PAGE).decode("utf-8", "replace")
        m = re.search(r'href="([^"]+/6401010\.xlsx)"', page)
        if m:
            (RAW / "cpi_m_table10.xlsx").write_bytes(get("https://www.abs.gov.au" + m.group(1)))
    except Exception as e:
        print(f"download failed (keeping previous): CPI rents tables: {e}")


def rents_by_city():
    """{city: [(quarter end, % change on a year earlier)]}: the quarterly CPI to Sep 2025, then the monthly CPI's
    quarter-end months."""
    import openpyxl
    def read(path):
        out = {}
        wb = openpyxl.load_workbook(path, read_only=True, data_only=True)
        for sh in wb.sheetnames:
            if not sh.startswith("Data"):
                continue
            rows = list(wb[sh].iter_rows(values_only=True))
            for i, h in enumerate(rows[0]):
                if h and "Index Numbers" in str(h) and ";  Rents ;" in str(h):
                    city = str(h).split(";")[2].strip()
                    if city in out:
                        continue
                    out[city] = [(r[0].date(), float(r[i])) for r in rows[10:] if r[i] is not None and r[0] is not None]
        return out
    q = read(RAW / "cpi_q_table9.xlsx")
    m = read(RAW / "cpi_m_table10.xlsx") if (RAW / "cpi_m_table10.xlsx").exists() else {}
    res = {}
    for city, pts in q.items():
        if city == "Australia":
            continue
        by = {d: v for d, v in pts}
        series = []
        for d, v in pts:
            prev = by.get(date(d.year - 1, d.month, 1))
            if prev:
                series.append((period_end(f"{d.year}-{d.month:02d}"), round((v / prev - 1) * 100, 1)))
        last = max(d for d, _ in pts)
        mon = {d: v for d, v in m.get(city, [])}
        for d in sorted(mon):
            if d > last and d.month in (3, 6, 9, 12):
                prev = mon.get(date(d.year - 1, d.month, 1))
                if prev:
                    series.append((period_end(f"{d.year}-{d.month:02d}"), round((mon[d] / prev - 1) * 100, 1)))
        res[city] = series
    return res


GFS_PAGE = "https://www.abs.gov.au/statistics/economy/government/government-finance-statistics-annual/latest-release"
# Government Finance Statistics, Annual (cat. 5512.0): Tables 231-238, each state's general government sector.
GFS_TABLES = {"003": "New South Wales", "004": "Victoria", "005": "Queensland", "006": "South Australia",
              "007": "Western Australia", "008": "Tasmania", "009": "Northern Territory", "010": "Australian Capital Territory"}


def fetch_gfs():
    """Each state's GFS workbook from the latest annual release (links read off the release page)."""
    import re
    try:
        with urllib.request.urlopen(urllib.request.Request(GFS_PAGE, headers={"User-Agent": "Mozilla/5.0 VoteMap-data-builder/0.1"}), timeout=60) as r:
            page = r.read().decode("utf-8", "ignore")
    except Exception as e:
        print(f"GFS release page failed (keeping previous): {e}")
        return
    for num in GFS_TABLES:
        m = re.search(r'href="(/statistics/economy/government/government-finance-statistics-annual/[^"]+/55120DO%s_[0-9]+\.xlsx)"' % num, page)
        if not m:
            print(f"GFS table {num} not found on the release page")
            continue
        try:
            with urllib.request.urlopen(urllib.request.Request("https://www.abs.gov.au" + m.group(1), headers={"User-Agent": "Mozilla/5.0 VoteMap-data-builder/0.1"}), timeout=120) as r:
                data = r.read()
            if data[:2] == b"PK":
                (RAW / f"gfs_state_{num}.xlsx").write_bytes(data)
        except Exception as e:
            print(f"GFS table {num} failed (keeping previous): {e}")


def gfs_state_balances():
    """[(state, [(30 June, net operating balance $bn)])] from the downloaded GFS workbooks (needs openpyxl)."""
    import openpyxl
    out = []
    for num, name in GFS_TABLES.items():
        path = RAW / f"gfs_state_{num}.xlsx"
        if not path.exists():
            continue
        rows = list(openpyxl.load_workbook(path, read_only=True, data_only=True)["Table_1"].iter_rows(values_only=True))
        years = rows[4][1:]
        nob = next((r for r in rows if r and isinstance(r[0], str) and r[0].strip().lower() == "gfs net operating balance"), None)
        if not nob:
            continue
        pts = []
        for fy, v in zip(years, nob[1:]):
            if isinstance(fy, str) and len(fy) == 7 and isinstance(v, (int, float)):
                pts.append((f"{int(fy[:4]) + 1}-06-30", v / 1000))
        out.append((name, pts))
    return out


def fetch():
    fetch_rents()
    fetch_gfs()
    RAW.mkdir(parents=True, exist_ok=True)
    for name, (key, start) in ABS_FILES.items():
        try:
            with urllib.request.urlopen(urllib.request.Request(ABS.format(key, start), headers=UA), timeout=120) as r:
                data = r.read()
            if data.count(b"\n") > 5:
                (RAW / name).write_bytes(data)
        except Exception as e:
            print(f"download failed (keeping previous): {name}: {e}")


def period_end(p):
    """'2024-Q3' -> '2024-09-30'; '2024-07' -> '2024-07-31'; '2025' (financial year) -> '2025-06-30'."""
    if len(p) == 4:
        return f"{p}-06-30"
    if "-Q" in p:
        y, q = p.split("-Q")
        m = int(q) * 3
    else:
        y, m = p.split("-")
        m = int(m)
    nxt = date(int(y) + (m == 12), m % 12 + 1, 1)
    return (nxt - timedelta(days=1)).isoformat()


def abs_rows(name, key_dim):
    """{code of key_dim: [(date, value)]} from a downloaded ABS CSV (optionally split by MEASURE too)."""
    out = {}
    for r in csv.DictReader(open(RAW / name, encoding="utf-8-sig")):
        if not r.get("OBS_VALUE"):
            continue
        k = tuple(r[d] for d in key_dim) if isinstance(key_dim, tuple) else r[key_dim]
        out.setdefault(k, []).append((period_end(r["TIME_PERIOD"]), float(r["OBS_VALUE"])))
    return {k: sorted(v) for k, v in out.items()}


def yoy(points, per_year):
    return [(d, round((v / points[i - per_year][1] - 1) * 100, 1)) for i, (d, v) in enumerate(points)
            if i >= per_year and points[i - per_year][1]]


def rolling_mean(points, n):
    return [(d, sum(v for _, v in points[i - n + 1:i + 1]) / n) for i, (d, _) in enumerate(points) if i >= n - 1]


def rba(table, series):
    rows = list(csv.reader(open(RAW / f"rba_{table}.csv", encoding="utf-8-sig", errors="replace")))
    ids = next(r for r in rows if r and r[0] == "Series ID")
    col = ids.index(series)
    out = []
    from datetime import datetime
    for r in rows:
        if not r or not r[0][:1].isdigit() or len(r) <= col or not r[col].strip():
            continue
        for fmt in ("%d-%b-%Y", "%d/%m/%Y"):
            try:
                out.append((datetime.strptime(r[0].strip(), fmt).date().isoformat(), float(r[col])))
                break
            except ValueError:
                pass
    return out


def split(label, rows, *, decimals, suffix="", prefix="", change="pts", good=None, note="", source="",
          national=False, rnd=None, freq="Q"):
    """One breakdown. change: 'pts' (difference in points) or 'pct' (percentage change) on a year earlier.
    good: 'up' or 'down' (which way is better, for colour), or None."""
    r = rnd if rnd is not None else decimals + 1
    out_rows = []
    for name, pts, *extra in rows:
        pts = [[d, round(v, r)] for d, v in pts if d >= SINCE]
        if len(pts) < 3:
            continue
        row = {"name": name, "points": pts}
        if extra and extra[0]:
            row["suffix"] = extra[0]
        if len(extra) > 1 and extra[1]:
            row["trend"] = True
        out_rows.append(row)
    if not out_rows:
        raise ValueError(f"no rows for {label}")
    return {"label": label, "freq": freq, "decimals": decimals, "prefix": prefix, "suffix": suffix, "change": change,
            **({"good": good} if good else {}), "note": note, "source": source, "national": national, "rows": out_rows}


def build():
    b = {}

    def add(fig, fn):
        try:
            b.setdefault(fig, []).append(fn())
        except Exception as e:
            print(f"skipped a {fig} breakdown: {e}")

    lf_note = ("Seasonally adjusted for the states. The ABS doesn't seasonally adjust the territories' monthly figures, so the ACT "
               "and NT use its trend (smoothed) series instead. Tasmania's figures swing more because its survey sample is small.")
    lf_src = "Australian Bureau of Statistics, Labour Force, Australia (states and territories)"

    # Inflation
    add("inflation", lambda: split("City", [(CITY_NAMES[c], yoy(p, 4)) for c, p in sorted(abs_rows("bd_cpi_city.csv", "REGION").items())],
        decimals=1, suffix="%", good="down", national=True,
        note="How much prices rose over the past year in each capital city (the CPI is measured in the eight capitals).",
        source="Australian Bureau of Statistics, Consumer Price Index, all groups, by capital city"))
    add("inflation", lambda: split("Category", [(CPI_GROUPS[c], yoy(p, 4)) for c, p in abs_rows("bd_cpi_group.csv", "INDEX").items()],
        decimals=1, suffix="%", good="down", national=True,
        note="How much prices rose over the past year for each group of things households buy, across the eight capitals.",
        source="Australian Bureau of Statistics, Consumer Price Index, expenditure groups"))
    # State net debt (each Treasury's Uniform Presentation Framework figures, compiled in tools/data/state_debt.json)
    def state_debt():
        doc = json.loads((ROOT / "tools" / "data" / "state_debt.json").read_text())
        return [(st["name"], [(y["end"], y["netDebt"] / 1000) for y in st["years"] if y.get("netDebt") is not None])
                for st in doc["states"].values()]
    add("debt", lambda: split("State", state_debt(), decimals=1, prefix="$", suffix="bn", change="abs", good="down",
        note="Each state and territory government's net debt at 30 June (general government sector): what it owes in loans and securities, less cash and investments. Below zero means it held more than it owed. Lease liabilities are included from 2019–20, so figures before and after aren't strictly comparable. The ACT uses its own definition, and Queensland's early figures count superannuation investments as assets.",
        source="State and territory Treasuries' budget papers and annual financial reports (Uniform Presentation Framework), compiled by AusVotes",
        freq="FY"))
    # State budget balances (ABS Government Finance Statistics workbooks; needs openpyxl)
    def state_budget():
        doc = json.loads((ROOT / "tools" / "data" / "state_budget.json").read_text())
        return [(st["name"], [(y["end"], y["nob"] / 1000) for y in st["years"] if y.get("nob") is not None])
                for st in doc["states"].values()]
    # Each government's own reported result (what its Treasurer announces), not the ABS's GFS measure, which can
    # differ by billions (NSW 2024-25: a $5.1bn deficit reported, about zero in GFS).
    add("budget", lambda: split("State", state_budget(), decimals=1, prefix="$", suffix="bn", change="abs", good="up",
        note="Each state and territory government's budget result for each financial year: its net operating balance (revenue minus day-to-day spending, general government sector), as reported by its Treasury. Above zero is a surplus.",
        source="State and territory Treasuries' budget papers and annual financial reports (Uniform Presentation Framework), compiled by AusVotes",
        freq="FY"))
    # Rents (ABS CPI spreadsheets; needs openpyxl)
    add("rents", lambda: split("City", sorted(rents_by_city().items()), decimals=1, suffix="%", good="down", national=True,
        note="How much rents rose over the past year in each capital city. Quarterly CPI to September 2025, then the ABS's monthly CPI at each quarter's end.",
        source="Australian Bureau of Statistics, Consumer Price Index, rents by capital city (Table 9, Sep quarter 2025; monthly Table 10)"))
    # Wages
    add("wages", lambda: split("State", [(STATE_NAMES[c], p) for c, p in sorted(abs_rows("bd_wpi_state.csv", "REGION").items())],
        decimals=1, suffix="%", good="up", national=True,
        note="How much hourly pay rose over the past year in each state and territory (Wage Price Index, original).",
        source="Australian Bureau of Statistics, Wage Price Index, by state"))
    add("wages", lambda: split("Industry", [(INDUSTRIES[c], p) for c, p in abs_rows("bd_wpi_industry.csv", "INDUSTRY").items()],
        decimals=1, suffix="%", good="up", national=True,
        note="How much hourly pay rose over the past year in each industry (Wage Price Index, original).",
        source="Australian Bureau of Statistics, Wage Price Index, by industry"))
    # Jobs
    lf = abs_rows("bd_lf_state.csv", ("MEASURE", "REGION"))
    try:
        lf_t = abs_rows("bd_lf_terr.csv", ("MEASURE", "REGION"))
    except FileNotFoundError:
        lf_t = {}
    try:
        under_t = abs_rows("bd_under_terr.csv", "REGION")
    except FileNotFoundError:
        under_t = {}

    def with_terr(rows, measure, scale=1.0):
        """State rows plus the territories' trend rows for one Labour Force measure."""
        return rows + [(STATE_NAMES[r], [(d, v * scale) for d, v in p], None, True)
                       for (m, r), p in sorted(lf_t.items()) if m == measure]
    add("unemployment", lambda: split("State", with_terr([(STATE_NAMES[r], p) for (m, r), p in sorted(lf.items()) if m == "M13"], "M13"),
        decimals=1, suffix="%", good="down", national=True, note=lf_note, source=lf_src + ", unemployment rate", freq="M"))
    add("participation", lambda: split("State", with_terr([(STATE_NAMES[r], p) for (m, r), p in sorted(lf.items()) if m == "M12"], "M12"),
        decimals=1, suffix="%", good="up", national=True, note=lf_note, source=lf_src + ", participation rate", freq="M"))
    add("employment", lambda: split("State", with_terr([(STATE_NAMES[r], [(d, v / 1000) for d, v in p]) for (m, r), p in sorted(lf.items()) if m == "M3"], "M3", 1 / 1000),
        decimals=2, suffix="m", change="pct", good="up", note=lf_note + " Change is on a year earlier.",
        source=lf_src + ", employed persons", rnd=3, freq="M"))
    add("underemployment", lambda: split("State", [(STATE_NAMES[c], p) for c, p in sorted(abs_rows("bd_under_state.csv", "REGION").items())]
                                       + [(STATE_NAMES[c], p, None, True) for c, p in sorted(under_t.items())],
        decimals=1, suffix="%", good="down", national=True,
        note=lf_note,
        source="Australian Bureau of Statistics, Labour Force, underemployment rate (states)", freq="M"))
    # Growth
    add("gdp", lambda: split("Industry", [(INDUSTRIES[c], yoy(p, 4)) for c, p in abs_rows("bd_gva_industry.csv", "INDUSTRY").items()],
        decimals=1, suffix="%", good="up", national=True,
        note="How much each industry's output grew over the past year, after inflation (gross value added, seasonally adjusted).",
        source="Australian Bureau of Statistics, Australian National Accounts, gross value added by industry"))
    add("gdp", lambda: split("State", [(STATE_NAMES[c], yoy(p, 4)) for c, p in sorted(abs_rows("bd_sfd_state.csv", "REGION").items())],
        decimals=1, suffix="%", good="up", national=True,
        note="How much spending grew in each state over the past year, after inflation (state final demand). It leaves out trade with other states and overseas, so it isn't quite each state's GDP.",
        source="Australian Bureau of Statistics, Australian National Accounts, state final demand"))
    # Housing
    add("homePrices", lambda: split("State", [(STATE_NAMES[c], [(d, v / 1000) for d, v in p]) for c, p in sorted(abs_rows("bd_dwell_state.csv", "REGION").items())],
        decimals=2, prefix="$", suffix="m", change="pct",
        note="The mean price of a residential dwelling in each state and territory. Change is on a year earlier.",
        source="Australian Bureau of Statistics, Total Value of Dwellings, mean price by state", rnd=3))
    def capital(measure):
        rows = abs_rows("bd_capital_medians.csv", ("MEASURE", "REGION"))
        return [(CITY_NAMES[r[0]], [(d, v / 1000) for d, v in p]) for (m, r), p in sorted(rows.items()) if m == measure]
    add("housePrice", lambda: split("City", capital("3"), decimals=2, prefix="$", suffix="m", change="pct", national=True,
        note="The median sale price of an established house in each capital city. Change is on a year earlier. The latest quarter counts only sales registered so far, so it is often revised.",
        source="Australian Bureau of Statistics, Residential Dwellings: median price of established house transfers, Greater Capital City areas", rnd=3))
    add("unitPrice", lambda: split("City", capital("4"), decimals=2, prefix="$", suffix="m", change="pct", national=True,
        note="The median sale price of a unit, flat or townhouse in each capital city. Change is on a year earlier. The latest quarter counts only sales registered so far, so it is often revised.",
        source="Australian Bureau of Statistics, Residential Dwellings: median price of attached dwelling transfers, Greater Capital City areas", rnd=3))
    add("approvals", lambda: split("State", [(STATE_NAMES[c], [(d, v / 1000) for d, v in rolling_mean(p, 12)]) for c, p in sorted(abs_rows("bd_approvals_state.csv", "REGION").items())],
        decimals=2, suffix="k", change="pct", good="up",
        note="Private homes approved for building each month, in thousands, averaged over the past 12 months (monthly figures for states jump around). Change is on a year earlier.",
        source="Australian Bureau of Statistics, Building Approvals, private new residential dwellings, by state", rnd=3, freq="M"))
    # Migration
    add("migration", lambda: split("State", [(STATE_NAMES[c], [(d, v / 1000) for d, v in p]) for c, p in sorted(abs_rows("bd_nom_state.csv", "REGION").items())],
        decimals=1, suffix="k", change="pct",
        note="Net overseas migration to each state and territory each financial year, in thousands of people.",
        source="Australian Bureau of Statistics, Net overseas migration, financial years, by state", freq="FY"))
    # Mortgage rates (RBA)
    loans = [("Owner-occupier, standard variable", "FILRHLBVS"), ("Owner-occupier, discounted variable", "FILRHLBVD"),
             ("Owner-occupier, 3-year fixed", "FILRHL3YF"), ("Investor, standard variable", "FILRHLBVSI"),
             ("Investor, discounted variable", "FILRHLBVDI"), ("Investor, 3-year fixed", "FILRHL3YFI")]
    add("mortgage", lambda: split("Loan type", [(n, rba("f5", s)) for n, s in loans],
        decimals=2, suffix="%", good="down",
        note="Banks' indicator rates for each kind of home loan. Discounted rates are closer to what many new borrowers pay.",
        source="Reserve Bank of Australia, table F5 (indicator lending rates)", freq="M"))
    # Dollar (RBA)
    fx = [("Trade-weighted index", "FXRTWI", " index"), ("Chinese yuan", "FXRCR", " CNY"), ("Japanese yen", "FXRJY", " JPY"),
          ("Euro", "FXREUR", " EUR"), ("British pound", "FXRUKPS", " GBP"), ("NZ dollar", "FXRNZD", " NZD"),
          ("Indian rupee", "FXRIRE", " INR"), ("Singapore dollar", "FXRSD", " SGD"), ("South Korean won", "FXRSKW", " KRW")]
    add("aud", lambda: split("Currency", [(n, rba("f11", s), sfx) for n, s, sfx in fx],
        decimals=2, change="pct", good="up",
        note="What one Australian dollar buys in other currencies at the end of each month. The trade-weighted index measures it against a basket of trading partners' currencies (May 1970 = 100).",
        source="Reserve Bank of Australia, table F11 (exchange rates)", freq="M"))
    # Trade (RBA, from ABS balance of payments)
    exports = [("Coal", "HXEGSCVGCCB"), ("Metal ores (mainly iron ore)", "HXEGSCVGMOM"), ("Other fuels (mainly gas)", "HXEGSCVGOMF"),
               ("Rural (farm goods)", "HXEGSCVGR"), ("Manufactures", "HXEGSCVGM"), ("Services (incl. education and tourism)", "HXEGSCVS")]
    imports = [("Consumption goods", "HMIGSCVGCO"), ("Capital goods", "HMIGSCVGCA"), ("Intermediate goods", "HMIGSCVGI"),
               ("Services (incl. overseas travel)", "HMIGSCVS")]
    trade_src = "Reserve Bank of Australia, table I1 (ABS Balance of Payments, inflation-adjusted)"
    add("trade", lambda: split("Exports", [(n, [(d, v / 1000) for d, v in rba("i1", s)]) for n, s in exports],
        decimals=1, prefix="$", suffix="bn", change="pct",
        note="What Australia sold overseas each quarter, by type, in billions of dollars (inflation-adjusted). Change is on a year earlier.",
        source=trade_src))
    add("trade", lambda: split("Imports", [(n, [(d, v / 1000) for d, v in rba("i1", s)]) for n, s in imports],
        decimals=1, prefix="$", suffix="bn", change="pct",
        note="What Australia bought from overseas each quarter, by type, in billions of dollars (inflation-adjusted). Change is on a year earlier.",
        source=trade_src))
    return b


def main():
    if "--fetch" in sys.argv:
        fetch()
    doc = json.loads(OUT.read_text())
    old = doc.get("breakdowns", {})
    new = build()
    for fig, splits in old.items():   # a source failed this time: keep the last good copy of each breakdown
        have = {s["label"] for s in new.get(fig, [])}
        for s in splits:
            if s["label"] not in have:
                new.setdefault(fig, []).append(s)
    doc["breakdowns"] = new
    OUT.write_text(json.dumps(doc, separators=(",", ":"), ensure_ascii=False))
    for fig, splits in new.items():
        for s in splits:
            last = max(r["points"][-1][0] for r in s["rows"])
            print(f"{fig:16} {s['label']:10} {len(s['rows']):2} rows, latest {last}")


if __name__ == "__main__":
    main()

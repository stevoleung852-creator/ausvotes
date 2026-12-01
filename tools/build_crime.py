#!/usr/bin/env python3
"""Crime figures for the Economy page, from the ABS's Recorded Crime – Victims (needs openpyxl).

  - Homicide and sexual assault victims per 100,000 people (the ABS's own victimisation rates)
  - Motor vehicle thefts per 100,000 people (ABS victim counts over its estimated resident population at June)
  - Assault victims per 100,000 people, by state only (no national or Victorian figure is published)
  - Police: frontline sworn officers per 100,000 people and the number of sworn officers, each financial year
    (Productivity Commission, Report on Government Services, police services, table 6A.2)

Each is a calendar-year figure for Australia (an "indicator") with a by-state breakdown. Adds them to
VoteMap/Resources/Data/economy.json, keeping everything else; build_indicators.py and build_breakdowns.py keep
figures they didn't make, so these survive their runs. Downloads are kept in data-raw/econ/ so a failed
download keeps the last good figures.

    python3 -I tools/build_crime.py [--fetch]
"""
import csv
import json
import re
import sys
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
RAW = ROOT / "data-raw" / "econ"
OUT = ROOT / "VoteMap" / "Resources" / "Data" / "economy.json"
UA = {"User-Agent": "VoteMap-data-builder/0.1"}
PAGE = "https://www.abs.gov.au/statistics/people/crime-and-justice/recorded-crime-victims/latest-release"
ERP = ("https://data.api.abs.gov.au/rest/data/ABS,ERP_Q,1.0.0/1.3.TOT.AUS+1+2+3+4+5+6+7+8.Q"
       "?startPeriod=2005-Q1&detail=dataonly")
SINCE = 2006
STATES = ["New South Wales", "Victoria", "Queensland", "South Australia", "Western Australia", "Tasmania",
          "Northern Territory", "Australian Capital Territory"]
ERP_CODES = {"AUS": "Australia", "1": "New South Wales", "2": "Victoria", "3": "Queensland", "4": "South Australia",
             "5": "Western Australia", "6": "Tasmania", "7": "Northern Territory", "8": "Australian Capital Territory"}
SOURCE = "Australian Bureau of Statistics, Recorded Crime – Victims"
ROGS_PAGE = "https://www.pc.gov.au/ongoing/report-on-government-services/justice/police-services/"
ROGS_SOURCE = "Productivity Commission, Report on Government Services, police services (table 6A.2, police staffing)"
ROGS_STATES = {"NSW": "New South Wales", "Vic": "Victoria", "Qld": "Queensland", "SA": "South Australia",
               "WA": "Western Australia", "Tas": "Tasmania", "NT": "Northern Territory", "ACT": "Australian Capital Territory"}
NOTE = ("These are crimes recorded by police: changes in how much people report, police activity and recording "
        "rules all affect them, not just how much crime happens.")


def get(url, accept=None):
    h = dict(UA, **({"Accept": accept} if accept else {}))
    with urllib.request.urlopen(urllib.request.Request(url, headers=h), timeout=120) as r:
        return r.read()


def fetch():
    RAW.mkdir(parents=True, exist_ok=True)
    try:
        page = get(ROGS_PAGE).decode("utf-8", "replace")
        m = re.search(r'https://assets\.pc\.gov\.au/[^"\\]*police-services-dataset\.csv[^"\\]*', page)
        if not m:
            raise ValueError("no police services dataset link on the page")
        data = get(m.group(0).replace("&amp;", "&"))
        if data.count(b"\n") > 1000:
            (RAW / "rogs_police.csv").write_bytes(data)
    except Exception as e:
        print(f"police download failed (keeping previous): {e}")
    try:
        page = get(PAGE).decode("utf-8", "replace")
        for n, name in (("1", "crime_aus.xlsx"), ("2", "crime_states.xlsx")):
            m = re.search(r'href="(/statistics/people/crime-and-justice/recorded-crime-victims/[^"]+/' + n + r'\.[^"]+\.xlsx)"', page)
            if not m:
                raise ValueError(f"no table {n} link on the release page")
            data = get("https://www.abs.gov.au" + m.group(1))
            if data[:2] == b"PK":
                (RAW / name).write_bytes(data)
    except Exception as e:
        print(f"crime download failed (keeping previous): {e}")
    try:
        data = get(ERP, "application/vnd.sdmx.data+csv")
        if data.count(b"\n") > 20:
            (RAW / "erp_state.csv").write_bytes(data)
    except Exception as e:
        print(f"population download failed (keeping previous): {e}")


def clean(s):
    return re.sub(r"\([a-z]{1,2}\)", "", str(s)).strip()


def sheet(path, name):
    """{(section, offence): {year: value}}. Sections are the one-cell rows ("Number", "New South Wales"...)."""
    import openpyxl
    rows = list(openpyxl.load_workbook(path, read_only=True, data_only=True)[name].iter_rows(values_only=True))
    head = next(i for i, r in enumerate(rows) if r and r[0] and clean(r[0]) == "Offence")
    years = {j: int(m.group()) for j, h in enumerate(rows[head]) if j and h and (m := re.match(r"\d{4}", str(h)))}
    out, section = {}, ""
    for r in rows[head + 1:]:
        cells = [c for c in r if c is not None and str(c).strip()]
        if not cells:
            continue
        if clean(cells[0]).startswith("Footnotes"):
            break
        if len(cells) == 1:
            section = clean(cells[0])
            continue
        vals = {y: float(r[j]) for j, y in years.items() if j < len(r) and isinstance(r[j], (int, float))}
        out[(section, clean(r[0]))] = vals
    return out


def population():
    """{place: {year: people at 30 June}}."""
    out = {}
    for r in csv.DictReader(open(RAW / "erp_state.csv", encoding="utf-8-sig")):
        if r["TIME_PERIOD"].endswith("-Q2") and r.get("OBS_VALUE"):
            out.setdefault(ERP_CODES[r["REGION"]], {})[int(r["TIME_PERIOD"][:4])] = float(r["OBS_VALUE"])
    return out


def pts(by_year, decimals):
    return [[f"{y}-12-31", round(v, decimals)] for y, v in sorted(by_year.items()) if y >= SINCE]


def find(table, section, offence):
    """A row, matching the section's start (the ABS adds footnotes and "(m)" markers)."""
    for (s, o), v in table.items():
        if s.startswith(section) and o == offence:
            return v
    raise KeyError(f"{section} / {offence}")


def build():
    aus, states = RAW / "crime_aus.xlsx", RAW / "crime_states.xlsx"
    t1, t9, t10 = sheet(aus, "Table 1"), sheet(states, "Table 9"), sheet(states, "Table 10")
    pop = population()

    def per_100k(counts, place):
        return {y: v / pop[place][y] * 100_000 for y, v in counts.items() if y in pop.get(place, {})}

    figures = [
        dict(id="homicide", title="Homicide rate", chip="Homicide", decimals=1,
             subtitle="Victims of murder, attempted murder and manslaughter per 100,000 people, each calendar year.",
             context="Homicide is rare in Australia and has roughly halved since the 1990s. Policing, gun laws, alcohol and drug use, and family violence all play a part. State governments run the police and courts, so a federal government has little direct effect.",
             national=lambda: find(t1, "Victimisation rate", "Homicide"),
             state=lambda s: find(t10, s, "Homicide")),
        dict(id="sexualAssault", title="Sexual assault rate", chip="Sexual assault", decimals=0,
             subtitle="Victims of sexual assault recorded by police per 100,000 people, each calendar year.",
             context="Recorded sexual assault has risen for years, partly because more victims come forward and police record more historical offences, so a higher figure doesn't simply mean more assaults. State governments run the police and courts.",
             national=lambda: find(t1, "Victimisation rate", "Sexual assault"),
             state=lambda s: find(t10, s, "Sexual assault")),
        dict(id="carTheft", title="Car theft", chip="Car theft", decimals=0,
             subtitle="Motor vehicles stolen per 100,000 people, each calendar year (police-recorded thefts over the population at June).",
             context="Car theft fell steeply from the early 2000s as engine immobilisers became standard, and has risen again in some states since 2022. State governments run the police; insurers and car makers also affect it.",
             national=lambda: per_100k(find(t1, "Number", "Motor vehicle theft"), "Australia"),
             state=lambda s: per_100k(find(t9, s, "Motor vehicle theft"), s)),
    ]
    indicators, breakdowns = [], {}
    for f in figures:
        try:
            p = pts(f["national"](), f["decimals"] + 1)
            if len(p) < 4:
                raise ValueError("too few points")
        except Exception as e:
            print(f"skipped {f['id']}: {e}")
            continue
        indicators.append({"id": f["id"], "group": "Crime and safety", "title": f["title"], "chip": f["chip"],
                           "suffix": " per 100k", "decimals": f["decimals"], "mode": "average", "freq": "Y",
                           "subtitle": f["subtitle"], "context": f["context"] + " " + NOTE,
                           "source": SOURCE + (", national victimisation rates" if f["id"] != "carTheft"
                                               else ", motor vehicle theft, and estimated resident population"),
                           "points": p})
        rows = []
        for s in STATES:
            try:
                sp = pts(f["state"](s), f["decimals"] + 1)
                if len(sp) >= 3:
                    rows.append({"name": s, "points": sp})
            except KeyError:
                pass   # e.g. not published for that state
        if rows:
            breakdowns[f["id"]] = [{"label": "State", "freq": "Y", "decimals": f["decimals"], "prefix": "",
                                    "suffix": " per 100k", "change": "pct", "good": "down", "national": True,
                                    "note": f["subtitle"] + " " + NOTE,
                                    "source": SOURCE + ", by state", "rows": rows}]
    # Assault: by state only. The ABS publishes no national rate because Victoria's assault figures aren't
    # released, and Queensland's start in 2022.
    rows = []
    for st in STATES:
        try:
            sp = pts(find(t10, st, "Assault"), 1)
            if len(sp) >= 3:
                rows.append({"name": st, "points": sp})
        except KeyError:
            pass
    if rows:
        breakdowns["assault"] = [{"label": "State", "freq": "Y", "decimals": 0, "prefix": "", "suffix": " per 100k",
                                  "change": "pct", "good": "down", "national": False,
                                  "note": ("Victims of assault recorded by police per 100,000 people, each calendar year. The ABS "
                                           "doesn't publish Victoria's assault figures or a national total, and Queensland's start "
                                           "in 2022. States record assault differently, so compare a state with itself over time "
                                           "rather than with other states. " + NOTE),
                                  "source": SOURCE + ", assault victimisation rates by state", "rows": rows}]
    return indicators, breakdowns


def police():
    """Sworn police per 100,000 people (operational, i.e. frontline) and the number of sworn officers, at 30 June each
    year, for Australia and each state, from the Report on Government Services."""
    path = RAW / "rogs_police.csv"
    if not path.exists():
        return [], {}
    rate, count = {}, {}
    for r in csv.DictReader(open(path, encoding="utf-8-sig")):
        if r["Table_Number"] != "6A.2" or r["Description3"] != "All staff":
            continue
        end = f"{int(r['Year'][:4]) + 1}-06-30"
        for col, name in list(ROGS_STATES.items()) + [("Aust", "Australia")]:
            try:
                v = float(r[col].replace(",", ""))
            except (ValueError, KeyError):
                continue
            if r["Unit"] == "rate" and r["Description4"] == "Operational sworn staff per 100000 people":
                rate.setdefault(name, {})[end] = v
            elif r["Unit"] == "no." and r["Description5"] == "Sworn" and r["Description4"] in ("Operational", "Non-operational"):
                count.setdefault(name, {}).setdefault(end, 0.0)
                count[name][end] += v
    note = ("Figures are full-time equivalent staff at 30 June. Sworn officers are police with police powers; "
            "frontline (operational) ones mainly deliver police services rather than support them. Counts can differ "
            "from a force's own annual report, which may count staff differently.")
    specs = [
        dict(id="police", title="Frontline police rate", chip="Police", data=rate, scale=1, decimals=0,
             suffix=" per 100k",
             subtitle="Sworn police officers in frontline (operational) roles per 100,000 people, at 30 June each year."),
        dict(id="policeOfficers", title="Sworn police officers", chip="Police officers", data=count, scale=1 / 1000,
             decimals=1, suffix="k",
             subtitle="All sworn police officers (full-time equivalent), in thousands, at 30 June each year."),
    ]
    context = ("State and territory governments fund and run their police forces (the Australian Federal Police is "
               "counted in the ACT's figures for its community policing there). More police doesn't by itself mean "
               "less crime; where they work and what they do matters too. ")
    indicators, breakdowns = [], {}
    for sp in specs:
        nat = sorted((d, v * sp["scale"]) for d, v in sp["data"].get("Australia", {}).items())
        if len(nat) < 4:
            print(f"skipped {sp['id']}: too few points")
            continue
        r = sp["decimals"] + 1
        indicators.append({"id": sp["id"], "group": "Crime and safety", "title": sp["title"], "chip": sp["chip"],
                           "suffix": sp["suffix"], "decimals": sp["decimals"], "mode": "average", "freq": "FY",
                           "subtitle": sp["subtitle"], "context": context + note, "source": ROGS_SOURCE,
                           "points": [[d, round(v, r)] for d, v in nat]})
        rows = [{"name": name, "points": [[d, round(v * sp["scale"], r)] for d, v in sorted(sp["data"][name].items())]}
                for name in ROGS_STATES.values() if len(sp["data"].get(name, {})) >= 3]
        if rows:
            breakdowns[sp["id"]] = [{"label": "State", "freq": "FY", "decimals": sp["decimals"], "prefix": "",
                                     "suffix": sp["suffix"], "change": "pct", "national": True,
                                     "note": sp["subtitle"] + " " + note, "source": ROGS_SOURCE + ", by state",
                                     "rows": rows}]
    return indicators, breakdowns


def main():
    if "--fetch" in sys.argv:
        fetch()
    doc = json.loads(OUT.read_text())
    # Each source on its own, so one failing (or openpyxl missing) keeps the other's new figures.
    try:
        indicators, breakdowns = build()
    except Exception as e:
        print(f"skipped ABS crime figures (keeping previous): {e}")
        indicators, breakdowns = [], {}
    try:
        police_ind, police_bd = police()
        indicators += police_ind
        breakdowns.update(police_bd)
    except Exception as e:
        print(f"skipped police figures (keeping previous): {e}")
    ids = {i["id"] for i in indicators}
    doc["indicators"] = [i for i in doc.get("indicators", []) if i["id"] not in ids] + indicators
    doc.setdefault("breakdowns", {}).update(breakdowns)
    OUT.write_text(json.dumps(doc, separators=(",", ":"), ensure_ascii=False))
    for i in indicators:
        print(f"{i['id']:14} {len(i['points'])} years, latest {i['points'][-1]}, "
              f"{len(breakdowns.get(i['id'], [{}])[0].get('rows', []))} states")


if __name__ == "__main__":
    main()

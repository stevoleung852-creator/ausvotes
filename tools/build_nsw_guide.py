"""NSW 2027. The Assembly and Council can finish on different days. Cache each independently."""
import json
import re
from collections import Counter
from datetime import datetime
from zoneinfo import ZoneInfo

import build_data as bd
from fetch_nsw2027 import get

ROOT = "https://vtr.elections.nsw.gov.au/SG2701"
GUIDE = bd.OUT / "nsw-guide.json"
COUNCIL = bd.LIVE_DATA / "council-nsw-2027.json"


def group(code, name, votes, percent, quota=None):
    if "LIBERAL /" in name.upper():
        key, label = "COAL", "Liberal / Nationals"
    elif not name or "UNGROUPED" in name:
        key, label = "IND", f"Group {code}" if code else "Ungrouped"
    else:
        key, label = bd._nswec_party(name, name)
        if key == "OTH":
            label = label.title()
    if key == "SFF":
        label = "Shooters, Fishers, Farmers"
    if label == "Legalise Cannabis Party":
        label = "Legalise Cannabis"
    return dict(code=code, name=name or label, party=key, label=label,
                votes=int(bd.to_num(votes)), pct=float(percent.strip("%")), quotas=float(quota or 0))


def parse_lc(page, elected, members, when):
    tables = [bd._rows(t, headers=True) for t in re.findall("<table.*?</table>", page, re.S)]
    if not tables:
        raise ValueError("No Council tables")
    groups = []
    formal = None
    if len(tables[0][0]) == 6:  # Election night counts include informal papers, so do not infer quotas.
        for row in tables[0][1:]:
            if len(row) == 6 and row[0] and row[5].endswith("%"):
                groups.append(group(row[0], row[1], row[4], row[5]))
    else:
        for table in tables:
            if len(table) < 3 or len(table[1]) != 5:
                continue
            code, name = table[1][:2]
            for i, row in enumerate(table):
                if len(row) == 5 and row[1] == "Group Total":
                    groups.append(group(code, name, *row[2:]))
                elif len(row) == 5 and row[1] == "Formal Votes":
                    formal = int(bd.to_num(row[2]))
                    if name == "UNGROUPED CANDIDATES" and formal:
                        votes = sum(int(bd.to_num(r[2]) or 0) for r in table[2:i])
                        groups.append(group("", name, str(votes), str(round(100 * votes / formal, 2))))
    if not groups or not sum(g["votes"] for g in groups):
        raise ValueError("No Council votes")
    winners = [row for row in bd._rows(elected) if len(row) >= 5 and row[0].isdigit() and row[1]]
    complete = len(winners) == 21 and len({r[1] for r in winners}) == 21 and bool(formal)
    names = []
    composition = None
    if complete:
        if sum(g["votes"] for g in groups) != formal:
            raise ValueError("Check count does not reconcile")
        lookup = {g["code"]: g for g in groups}
        for g in groups:
            g["won"] = 0
        totals = Counter()
        for row in winners:
            g = lookup[row[2]]
            g["won"] += 1
            names.append(f"{bd.nswec_name(row[1])} ({g['label']})")
            totals[g["party"], g["label"]] += 1
        for m in members:
            if m.get("end") == "2031":
                k, label = m["party"], m["partyName"]
                if k in ("LIB", "NAT"):
                    k, label = "COAL", "Liberal / Nationals"
                totals[k, label] += 1
        if sum(totals.values()) != 42:
            raise ValueError("Missing continuing councillors")
        composition = [dict(party=k, label=l, seats=n) for (k, l), n in totals.most_common()]
    return dict(id="nsw-2027", house="Legislative Council", seats=42, up=21, final=bool(complete),
                regions=[dict(name="New South Wales", seats=21, formal=formal,
                              declared=bool(complete), groups=groups, elected=names)],
                composition=composition, updated=when, source="NSW Electoral Commission",
                sourceUrl=ROOT + "/LC/results")


def candidates(page):
    m = re.search(r"State Electoral District of\s*([^<]+)", page)
    if not m:
        return None, []
    district = bd._text(m[1])
    # Prefer the full party labels inside the NSWEC title attributes.
    ready, _, _ = bd._nswec_fp(page)
    if ready:
        return district, [{k: c[k] for k in ("name", "party", "partyName")} for c in ready]
    rows = []
    table = re.search("<table.*?</table>", page, re.S)
    if table:
        for row in bd._rows(table[0]):
            if len(row) >= 3 and row[0] and not row[0].lower().startswith(("total", "informal", "formal votes")):
                party, name = bd._nswec_party(row[1], row[1])
                rows.append(dict(name=bd.nswec_name(row[0]), party=party, partyName=name))
    return district, rows


def refresh():
    now = datetime.now(ZoneInfo("Australia/Sydney"))
    when = now.isoformat(timespec="minutes")
    if not "2027-02-25" <= when[:10] <= "2027-05-22":
        return
    if not bd.NSW2027_FINAL.exists():
        doc = json.loads(GUIDE.read_text())
        if len(doc["districts"]) < 93 or when[:10] <= "2027-03-13":
            try:
                slugs = set(re.findall(r'href="/SG2701/LA/([a-z0-9-]+)/', get(ROOT + "/LA/results")))
                for slug in sorted(slugs - {"state", "info", "results", "status"}):
                    local = bd.NSW2027_DIR / (slug + "__fp.html")
                    page = local.read_text() if local.exists() else get(f"{ROOT}/LA/{slug}/fp")
                    district, rows = candidates(page)
                    if district and len(rows) >= 2:
                        doc["districts"][district] = rows
                if doc["districts"]:
                    doc["checked"] = when[:10]
                    GUIDE.write_text(json.dumps(doc, ensure_ascii=False, separators=(",", ":")))
            except Exception as e:
                print("No new NSW ballot list:", e)
    if when[:16] < "2027-03-13T18:00":
        return
    previous = json.loads(COUNCIL.read_text()) if COUNCIL.exists() else {}
    if previous.get("final"):
        return
    members = json.loads((bd.OUT / "current.json").read_text())["nswU"]["members"]
    try:
        elected = get(ROOT + "/LC/state/candidates_elected")
    except Exception:
        elected = ""
    for suffix in ("cc/fp_summary", "fp"):
        try:
            result = parse_lc(get(ROOT + "/LC/state/" + suffix), elected, members, when)
            if previous.get("regions") and previous["regions"][0].get("formal") and not result["regions"][0]["formal"]:
                continue
            COUNCIL.write_text(json.dumps(result, ensure_ascii=False, separators=(",", ":")))
            return
        except Exception as e:
            print(f"NSW Council {suffix} unavailable:", e)

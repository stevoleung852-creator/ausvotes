"""Compare the 2026–27 Budget with MYEFO Appendix E. Only outcomes enter historical series."""
import json
from pathlib import Path
from build_indicators import budget_tables

FILE = Path(__file__).resolve().parent / "data/fiscal.json"
KEYS = {"budget": "balance", "debt": "debt", "spending": "payments", "tax": "tax"}


def snapshot(budget, myefo):
    original = budget_tables(budget, estimates=True)
    latest = budget_tables(myefo, estimates=True)
    actuals = budget_tables(myefo)
    rows = []
    for year in range(2026, 2031):
        end = f"{year}-06-30"
        for key, table in KEYS.items():
            old = next(p for p in original[table] if p[0] == end)
            new = next(p for p in latest[table] if p[0] == end)
            actual = any(p[0] == end for p in actuals[table])
            assert actual == (year == 2026)
            rows.append(dict(end=end, metric=key, original=old[2], latest=new[2], share=new[1], actual=actual))
    return rows


def apply(doc):
    doc["fiscalUpdate"] = json.loads(FILE.read_text())
    for row in doc["fiscalUpdate"]:
        if not row["actual"]:
            continue
        for i in doc["indicators"]:
            if i["id"] == row["metric"] and i["points"][-1][0] <= row["end"]:
                i["points"] = [p for p in i["points"] if p[0] != row["end"]]
                i["points"].append([row["end"], row["share"], round(row["latest"], 1)])
                i["source"] = "Treasury, Budget Paper No. 1 and MYEFO 2026–27 Appendix E (actuals)"

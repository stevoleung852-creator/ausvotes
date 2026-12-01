#!/usr/bin/env python3
"""Upper house results: tools/data/upper/<election id>.json (final results, checked by hand against the
electoral commissions' figures) -> council-<election id>.json for the app. Tasmania's separately elected
Legislative Council (tas-composition.json) -> council-tas.json.

Run on its own to refresh the copies bundled in the app; publish.py also publishes them, so a correction
reaches the app without a new build.
"""
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SRC = ROOT / "tools" / "data" / "upper"
BUNDLED = ROOT / "VoteMap" / "Resources" / "Data"


def check(doc):
    """Raise if the seat sums don't add up (a typo here would put wrong numbers in front of people)."""
    if doc.get("composition") is not None:
        total = sum(c["seats"] for c in doc["composition"])
        assert total == doc["seats"], f"{doc['id']}: composition {total} != {doc['seats']}"
    regions = doc.get("regions") or []
    if regions:
        up = sum(r["seats"] for r in regions)
        assert up == doc.get("up", doc["seats"]), f"{doc['id']}: regions {up} != up {doc.get('up')}"
        for r in regions:
            won = sum(g.get("won") or 0 for g in r["groups"])
            assert won == r["seats"], f"{doc['id']} {r['name']}: won {won} != {r['seats']}"


def documents():
    """(file name for the app, document) for every source file."""
    out = []
    for f in sorted(SRC.glob("*.json")):
        doc = json.loads(f.read_text())
        check(doc)
        # Figures read from Wikipedia's copy of the commission's results say so.
        if "wikipedia.org" in (doc.get("sourceUrl") or "") and "Wikipedia" not in (doc.get("source") or ""):
            doc["source"] = f"{doc.get('source') or 'Electoral commission'}, via Wikipedia"
        name = "council-tas.json" if f.stem == "tas-composition" else f"council-{f.stem}.json"
        out.append((name, doc))
    return out


def main():
    docs = documents()
    for name, doc in docs:
        (BUNDLED / name).write_text(json.dumps(doc, separators=(",", ":"), ensure_ascii=False))
    print(f"{len(docs)} upper house files written to {BUNDLED.relative_to(ROOT)}")


if __name__ == "__main__":
    sys.exit(main())

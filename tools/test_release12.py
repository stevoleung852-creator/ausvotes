import json
import unittest
from collections import Counter

import build_current
import build_donations
import build_nsw_guide as nsw
from build_data import OUT


def data(name):
    return json.loads((OUT / (name + ".json")).read_text())


class ReleaseTests(unittest.TestCase):
    def test_donation_categories(self):
        self.assertEqual(build_donations.party("Australian Labor Party (Victorian Branch)"), "Labor")
        self.assertEqual(build_donations.sector("Example Workers Union"), "Union")
        self.assertEqual(build_donations.sector("Example Pty Ltd"), "Company")
        self.assertEqual(build_donations.sector("Example Smith"), "Other")
        gifts = data("donations")["gifts"]
        self.assertEqual(len(gifts), len({(i["party"], i["donor"].lower(), i["year"]) for i in gifts}))

    def test_directory(self):
        snapshot = data("current")
        for key in build_current.SIZES:
            build_current.validate(snapshot[key]["members"], key)
        self.assertEqual(len({p["electorate"] for p in snapshot["federal"]["members"]}), 150)

    def test_actuals_only(self):
        econ = data("economy")
        self.assertEqual({r["end"] for r in econ["fiscalUpdate"] if r["actual"]}, {"2026-06-30"})
        for ind in econ["indicators"]:
            if ind["id"] in ["budget", "debt", "tax", "spending"]:
                self.assertEqual(sum(p[0] == "2026-06-30" for p in ind["points"]), 1)

    def test_nsw_council(self):
        def table(rows):
            return "<table>" + "".join("<tr>" + "".join(f"<td>{v}</td>" for v in r) + "</tr>" for r in rows) + "</table>"
        initial = table([["Group", "Name", "Ordinary", "Declaration", "Total", "%"],
                         ["A", "LABOR", 45, 5, 50, "50%"]])
        self.assertFalse(nsw.parse_lc(initial, "", [], "test")["final"])
        header = ["Group", "Name", "Votes", "Share", "Quotas"]
        check = table([header, ["A", "LABOR", 90, "90%", 18], ["", "Group Total", 100, "100%", 21]])
        check += table([header, ["", "UNGROUPED CANDIDATES", "", "", ""], ["", "Formal Votes", 100, "100%", ""]])
        results = table([[i, f"TEST Person{i}", "A", "LABOR", i] for i in range(1, 22)])
        continuing = [dict(party="LIB", partyName="Liberal", end="2031")] * 21
        d = nsw.parse_lc(check, results, continuing, "test")
        self.assertTrue(d["final"])
        self.assertEqual(sum(g["seats"] for g in d["composition"]), 42)
        self.assertRaises(ValueError, nsw.parse_lc, check, results, [], "test")

    def test_vic(self):
        self.assertEqual(sum(t["votes"] for t in data("vic-2026")["summary"]), 4060269)
        u = data("council-vic-2026")
        self.assertEqual({a["party"]: a["seats"] for a in u["composition"]},
                         Counter(p.split("(")[-1].rstrip(")") for r in u["regions"] for p in r["elected"]))
        videos = data("videos-vic")["videos"]
        self.assertEqual(len(videos), len({v["id"] for v in videos}))
        self.assertTrue(any(v["id"] == "QQgI9vnKWWY" and v["k"] == "qt" for v in videos))

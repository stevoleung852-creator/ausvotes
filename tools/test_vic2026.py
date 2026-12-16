"""Regression tests for the VEC's two district table layouts and declaration states."""
import json
import unittest
from collections import Counter

from build_data import OUT, parse_vec_district


def district(preferences="", declaration="", name="Example"):
    page = f"""<h1>{name} District results</h1>
        {declaration or "<h3>Successful candidate</h3><p>Name will display here</p></div>"}
        <table>
        <tr><td>BUXTON, Donna</td><td>One Nation Victoria</td><td>400</td></tr>
        <tr><td>READ, Megan</td><td>Liberal</td><td>350</td></tr>
        <tr><td>TEST, Kim</td><td>The Greens</td><td>250</td></tr>
        </table>{preferences}"""
    return parse_vec_district(page, {})[0]


DISTRIBUTION = """<table>
    <tr><th>Candidate</th><th>Party</th><th>Votes after distribution</th></tr>
    <tr><td>READ, Megan</td><td>Liberal</td><td>499</td></tr>
    <tr><td>TEST, Kim</td><td>The Greens</td><td>501</td></tr>
    </table>"""
WITHHELD = "We have removed the 2-candidate-preferred totals for Ripon District."


class VictorianResults(unittest.TestCase):
    def test_distribution_supersedes_initial_pair_and_too_close_rule(self):
        s = district(DISTRIBUTION)
        self.assertTrue(s["preferencesDistributed"])
        self.assertEqual(s["winner"]["name"], "Kim Test")
        self.assertEqual(s["winner"]["party"], "GRN")
        self.assertEqual(s["margin"], 0.1)
        self.assertFalse(s["declared"])
        self.assertFalse(any(c["elected"] for c in s["candidates"]))

    def test_indicative_count_still_party_first(self):
        s = district("""<table>
            <tr><th>Party</th><th>Candidate</th><th>Preferred votes</th></tr>
            <tr><td>Liberal</td><td>READ, Megan</td><td>501</td></tr>
            <tr><td>One Nation Victoria</td><td>BUXTON, Donna</td><td>499</td></tr>
            </table>""")
        self.assertEqual(s["tcp"][0]["name"], "Megan Read")
        self.assertTrue(s["tooClose"])
        self.assertIsNone(s["winner"])

    def test_ripon_projection_yields_to_vec(self):
        s = district(WITHHELD, name="Ripon")
        self.assertTrue(s["abcProjection"])
        self.assertFalse(s["declared"])
        self.assertEqual(s["winner"]["name"], "Megan Read")
        self.assertFalse(s["tcp"])
        self.assertNotIn("margin", s)
        self.assertIsNone(district(WITHHELD)["winner"])
        self.assertEqual(district(DISTRIBUTION, name="Ripon")["winner"]["name"], "Kim Test")
        declared = district(WITHHELD, "<h2>Elected member</h2><p><b>TEST, Kim</b><br>The Greens</p></div>", "Ripon")
        self.assertTrue(declared["declared"])
        self.assertEqual([c["name"] for c in declared["candidates"] if c["elected"]], ["Kim Test"])
        self.assertNotIn("abcProjection", declared)

    def test_bundle_matches_districts_and_index(self):
        doc = json.loads((OUT / "vic-2026.json").read_text())
        info = next(e for e in json.loads((OUT / "elections.json").read_text()) if e["id"] == doc["id"])
        self.assertEqual(info, {k: doc[k] for k in info})
        self.assertEqual(len({s["name"] for s in doc["seats"]}), 88)
        wins = Counter()
        for seat in doc["seats"]:
            ballot = {(c["name"], c["party"]) for c in seat["candidates"]}
            for c in seat["tcp"] + [seat["winner"]]:
                self.assertIn((c["name"], c["party"]), ballot)
            self.assertEqual(sum(c["elected"] for c in seat["candidates"]), int(seat["declared"]))
            wins[seat["winner"]["party"]] += 1
        self.assertEqual(wins, {t["party"]: t["seats"] for t in doc["summary"] if t["seats"]})
        self.assertEqual(doc["provisional"], any(not s["declared"] for s in doc["seats"]))

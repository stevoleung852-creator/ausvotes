"""Victorian votes keep separate numbers when a sitting runs past midnight (two papers cover one day)."""
import json
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent))
import build_data  # noqa: E402


def division(day, title, ayes, noes, house="council"):
    return {"date": day, "house": house, "title": title, "question": "", "mover": "", "committee": False,
            "ayes": ayes, "noes": noes, "ayeCount": len(ayes), "noeCount": len(noes), "result": ""}


class VicVotesTest(unittest.TestCase):
    def test_votes_after_midnight_do_not_share_a_number(self):
        def paper(first, last, link, divisions):
            return {"first": first, "last": last, "link": link, "divisions": divisions}

        # Keys in the "wrong" order, as the cache is sorted by link rather than date.
        papers = {
            "a": paper("2026-12-24", "2026-12-24", "m4", [division("2026-12-24", "Second", ["Ann Lee", "Bo Day"], ["Cy Fox"])]),
            "b": paper("2026-12-23", "2026-12-24", "m3", [division("2026-12-23", "Earlier", ["Ann Lee"], []),
                                                          division("2026-12-24", "First", ["Ann Lee"], ["Bo Day", "Cy Fox"])]),
            "c": paper("2026-12-24", "2026-12-24", "v1", [division("2026-12-24", "Other house", ["Di Roy"], [], "assembly")]),
        }
        with tempfile.TemporaryDirectory() as tmp:
            (Path(tmp) / "divisions.json").write_text(json.dumps({"papers": papers}))
            (Path(tmp) / "members.json").write_text("{}")
            with mock.patch.object(build_data, "VIC_DIR", Path(tmp)):
                out = build_data.build_vic_votes()
        numbers = {v["title"]: (v["house"], v["number"], v["passed"]) for v in out["latestVotes"]}
        self.assertEqual(numbers, {"Earlier": ("council", 1, True), "First": ("council", 1, False),
                                   "Second": ("council", 2, True), "Other house": ("assembly", 1, True)})
        self.assertEqual(len(out["divisionVotes"]), len(out["latestVotes"]))


if __name__ == "__main__":
    unittest.main()

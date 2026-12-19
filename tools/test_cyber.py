import json
import unittest
from datetime import datetime, timezone

from build_cyber import BASE, SNAPSHOT, parse_feed, parse_year, refresh


def feed(*paths):
    items = "".join(f"<item><title> Advice &amp; alerts </title><link>{link}</link>"
                    "<pubDate>Thu, 17 Dec 2026 13:21:32 +1100</pubDate></item>" for link in paths)
    return f"<rss><channel>{items}</channel></rss>".encode()


class CyberData(unittest.TestCase):
    def test_feed_links_dates_and_duplicates(self):
        url = BASE + "/alert/example"
        raw = feed(url, url, BASE + ".example.com/alert/fake", BASE + "/advisory/other", "javascript:bad")
        self.assertEqual(parse_feed(raw, "alert"), [dict(title="Advice & alerts", path="/alert/example",
                                                        published="2026-12-17T02:21:32Z")])

    def test_partial_failure_and_unchanged_content(self):
        doc = {"advisories": {"updated": "old", "items": ["saved"]}}
        def fetch(path):
            return feed(BASE + "/alert/new") if path == "/rss/alerts" else feed()
        refresh(doc, fetch=fetch, now=datetime(2026, 12, 19, tzinfo=timezone.utc))
        refresh(doc, fetch=fetch, now=datetime(2026, 12, 20, tzinfo=timezone.utc))
        self.assertEqual(doc["advisories"]["items"], ["saved"])
        self.assertEqual(doc["alerts"]["updated"], "2026-12-19T00:00:00Z")

    def test_year_and_partial_report(self):
        page = (b"<h1>Annual Cyber Threat Report 2025-26</h1> Received over 82,000 cybercrime reports. "
                b"Average self-reported cost of cybercrime per report for businesses, up 16% overall ($93,500). "
                b"small business: $55,400 medium business: $141,300 large business: $148,100")
        row = parse_year(page, 2025, "/report")
        self.assertEqual((row["overall"], row["reports"], row["medium"]), (93500, 82000, 141300))
        with self.assertRaises(ValueError):
            parse_year(page, 2026, "/report")
        with self.assertRaises(ValueError):
            parse_year(page.replace(b"small", b"unknown"), 2025, "/report")

    def test_bundled_data(self):
        doc = json.loads(SNAPSHOT.read_text())
        starts = [y["start"] for y in doc["years"]]
        self.assertEqual(starts, list(range(2021, max(starts) + 1)))
        for key, kind in (("alerts", "alert"), ("advisories", "advisory")):
            items = doc[key]["items"]
            self.assertTrue(items)
            self.assertTrue(all(i["path"].startswith("/" + kind + "/") for i in items))
            self.assertEqual(items, sorted(items, key=lambda i: i["published"], reverse=True))

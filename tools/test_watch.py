import json
import os
import re
import unittest
from collections import Counter
from tempfile import TemporaryDirectory
from pathlib import Path
from unittest.mock import patch

import fetch_youtube as yt


class WatchTests(unittest.TestCase):
    def test_published_channels(self):
        groups = json.loads(yt.STATES_OUT.read_text())
        self.assertEqual(set(yt.STATES), {g["channel"] for g in groups})
        self.assertEqual(Counter(g["jurisdiction"] for g in groups), {"nsw": 1, "qld": 2, "wa": 2, "sa": 1})
        seen = set()
        for doc in groups:
            self.assertEqual((doc["jurisdiction"], doc["source"]), yt.STATES[doc["channel"]][:2])
            self.assertTrue(doc["videos"])
            published = [v["published"] for v in doc["videos"]]
            self.assertEqual(published, sorted(published, reverse=True))
            for v in doc["videos"]:
                self.assertNotIn(v["id"], seen)
                self.assertTrue(re.fullmatch(r"[A-Za-z0-9_-]{11}", v["id"]))
                seen.add(v["id"])
                self.assertGreater(v["len"], 0)
                self.assertTrue(v["t"])

    def test_isolation_on_outage(self):
        groups = json.loads(yt.STATES_OUT.read_text())
        test = groups[0]["channel"]
        def download(key, channel):
            if channel == test:
                raise OSError("timed out")
            return {"channel": channel, "videos": ["fresh"]}
        with TemporaryDirectory() as folder:
            saved = Path(folder) / "videos-states.json"
            saved.write_text(json.dumps(groups))
            with patch.object(yt, "STATES_OUT", saved), patch.object(yt, "refresh", download), patch.dict(os.environ, YOUTUBE_KEY="fixture"):
                with self.assertRaises(SystemExit):
                    yt.main()
            data = json.loads(saved.read_text())
            self.assertEqual(data[0], groups[0])
            self.assertEqual(data[1]["videos"], ["fresh"])

    def test_local_date_and_channel_identity(self):
        channel = next(c for c, attrs in yt.STATES.items() if attrs[0] == "wa")
        video = {"id": "abcdef12345", "snippet": {"channelId": channel, "title": "Public hearing 1 January 2003",
                 "publishedAt": "2026-12-15T15:10:15Z", "liveBroadcastContent": "none"},
                 "contentDetails": {"duration": "PT17M"}, "status": {"embeddable": False}}
        listing = {"items": [{"contentDetails": {"videoId": video["id"]}}]}
        with TemporaryDirectory() as folder, patch.object(yt, "CACHE", Path(folder) / "cache.json"):
            with patch.object(yt, "get", side_effect=[listing, {"items": [video]}]):
                item = yt.refresh("fixture", channel)["videos"][0]
            self.assertEqual(item["d"], "2026-12-15")
            self.assertEqual(item["k"], "committee")
            self.assertTrue(item["externalOnly"])
            video["snippet"]["channelId"] = "not the publisher"
            with patch.object(yt, "get", side_effect=[listing, {"items": [video]}]):
                with self.assertRaises(ValueError):
                    yt.refresh("fixture", channel)

    def test_state_sitting(self):
        self.assertEqual(yt.state_kind("Queensland Parliament - Legislative Assembly Live - Afternoon Sitting"), "sitting")
        self.assertEqual(yt.state_kind("Legislative Council Question Time"), "qt")

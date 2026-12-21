import unittest
from datetime import datetime, timezone
from unittest.mock import patch

import build_broadcasts as live


class BroadcastTests(unittest.TestCase):
    def setUp(self):
        self.item = {"id": "abc12345678", "snippet": {"channelId": live.yt.CHANNEL,
                     "title": "Senate | 24/11/2026", "liveBroadcastContent": "live"},
                     "status": {"privacyStatus": "public", "embeddable": True},
                     "liveStreamingDetails": {"actualStartTime": "2026-11-23T23:00:00Z"}}

    def test_sitting(self):
        self.assertEqual(live.chamber_stream(self.item, {}), {"place": "federal", "chamber": "senate",
                                                              "video": self.item["id"], "embed": True})
        self.item["status"]["embeddable"] = False
        self.assertFalse(live.chamber_stream(self.item, {})["embed"])

    def test_tasmania_requires_official_embed_and_channel(self):
        self.item["snippet"]["channelId"] = live.TAS
        self.item["status"]["privacyStatus"] = "unlisted"
        self.assertIsNone(live.chamber_stream(self.item, {}))
        self.assertEqual(live.chamber_stream(self.item, {self.item["id"]: "council"}),
                         {"place": "tas", "chamber": "council"})

    def test_rejects_false_positives(self):
        for field, value in [("title", "Senate Select Committee on Health"), ("title", "Senator Smith"),
                             ("liveBroadcastContent", "upcoming"), ("liveBroadcastContent", "none"),
                             ("channelId", "other")]:
            with patch.dict(self.item["snippet"], {field: value}):
                self.assertIsNone(live.chamber_stream(self.item, {}))
        self.item["liveStreamingDetails"]["actualEndTime"] = "2026-11-24T02:00:00Z"
        self.assertIsNone(live.chamber_stream(self.item, {}))

    def test_search_outage_uses_uploads(self):
        now = datetime(2026, 12, 22, 2, tzinfo=timezone.utc)
        with patch.object(live.yt, "get", side_effect=[OSError(), {"items": [{"contentDetails": {"videoId": "test"}}]}]):
            self.assertEqual(live.federal_ids("fixture", now), ["test"])

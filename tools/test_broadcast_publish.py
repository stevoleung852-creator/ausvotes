import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import publish


class PublishTests(unittest.TestCase):
    def test_watch_survives_hansard_timeout(self):
        with tempfile.TemporaryDirectory() as temp, patch.object(publish, "ROOT", Path(temp)):
            folder = Path(temp) / "data-raw" / "nsw"
            folder.mkdir(parents=True)
            division = folder / "divisions.json"
            division.write_text("saved")
            def timeout(command, timeout, check):
                self.assertIn("--incremental", command)
                self.assertEqual(timeout, 90)
                division.write_text("partial")
                raise subprocess.TimeoutExpired(command, timeout)
            with patch.object(publish.subprocess, "run", timeout):
                publish.refresh_nsw_votes(False)
            self.assertEqual(division.read_text(), "saved")

    def test_daily_revisits_drafts(self):
        with patch.object(publish.subprocess, "run") as run:
            publish.refresh_nsw_votes(True)
            self.assertNotIn("--incremental", run.call_args.args[0])
            self.assertEqual(run.call_args.kwargs["timeout"], 900)

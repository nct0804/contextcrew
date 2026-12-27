"""Small regressions for the read-only corpus scripts. No local sessions needed."""
import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from handoff_threads import summarize
from token_baselines import codex


class TranscriptMetrics(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.file = Path(folder.name) / "sample.jsonl"

    def record(self, kind, **payload):
        with self.file.open("a") as out:
            print(json.dumps({"type": kind, "payload": payload}), file=out)

    def usage(self, count):
        self.record("event_msg", type="token_count",
                    info={key: {"input_tokens": count} for key in ("last_token_usage", "total_token_usage")})

    def message(self, role, text):
        self.record("response_item", type="message", role=role, content=[{"text": text}])

    def sample(self):
        with patch("token_baselines.glob.glob", return_value=[self.file]):
            return codex()["first_request_input"]

    def test_import_stops_at_boundary(self):
        self.record("session_meta", source="vscode")
        opening = "[Contextcrew imported excerpts of a test] task reference: abc"
        self.message("user", opening)
        self.message("assistant", "<EXTERNAL SESSION IMPORTED>")
        self.usage(0)
        self.record("event_msg", type="task_complete")
        self.message("user", 'Discuss "subagent"')
        self.record("event_msg", type="user_message", message="subagent")
        self.usage(517)
        self.record("event_msg", type="task_complete")
        self.message("user", "subsequent prompt")
        self.assertEqual(self.sample()["handoff"]["median"], 517)
        self.assertEqual(summarize(self.file)["chars"], len(opening))

    def test_exclude_generated(self):
        self.record("session_meta", source={"subagent": {"thread_spawn": {}}})
        self.usage(200)
        self.assertEqual(self.sample()["plain"]["n"], 0)

    def test_ignore_late_reference(self):
        self.usage(117)
        self.message("user", "This is a task reference: quoted")
        self.assertEqual(self.sample()["plain"]["n"], 1)


if __name__ == "__main__":
    unittest.main()

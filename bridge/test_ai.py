import json
from pathlib import Path
import tempfile
import time
import unittest
from unittest.mock import patch

from bridge import ai


class DecisionTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.folder = Path(directory.name)
        self.request = self.folder / "request.json"
        self.response = self.folder / "response.json"
        self.message = {
            "protocol_version": 1, "request_id": "123_4", "timestamp": int(time.time()),
            "payload": {"target": "player", "name": "Dr. Kleiner"},
        }

    def send(self):
        self.request.write_text(json.dumps(self.message), encoding="utf-8")
        ai.process(self.folder, "test")
        return json.loads(self.response.read_text(encoding="utf-8"))

    @patch.object(ai, "generate")
    def test_decision(self, generate):
        choice = {"action": "observe", "speech": "Good morning!"}
        generate.return_value = {"response": json.dumps(choice)}
        reply = self.send()
        self.assertEqual(reply["request_id"], "123_4")
        self.assertEqual(reply["payload"], choice)
        self.assertFalse(self.request.exists())

    @patch.object(ai, "generate")
    def test_invalid_or_unavailable(self, generate):
        self.message["payload"]["target"] = "none"
        for value in ("bad JSON", '{"action":"observe"}', '{"action":"run_code"}'):
            generate.return_value = {"response": value}
            self.assertIn("error", self.send()["payload"])
        generate.side_effect = TimeoutError()
        self.assertIn("error", self.send()["payload"])

    @patch.object(ai, "generate")
    def test_no_speech_to_props(self, generate):
        self.message["payload"]["target"] = "prop"
        generate.return_value = {"response": '{"action":"idle","speech":"hello"}'}
        self.assertEqual(self.send()["payload"]["speech"], "")

    @patch.object(ai, "generate")
    def test_expired_request(self, generate):
        self.message["timestamp"] -= 60
        self.request.write_text(json.dumps(self.message), encoding="utf-8")
        ai.process(self.folder, "test")
        generate.assert_not_called()
        self.assertFalse(self.response.exists())

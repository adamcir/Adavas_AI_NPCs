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

    def set_chat(self, text):
        self.message["payload"] = {
            "kind": "chat", "listeners": ["Dr. Kleiner"], "message": text,
        }

    @patch.object(ai, "generate")
    def test_address_in_middle_and_unicode(self, generate):
        self.set_chat("Well, Dr. Kleiner, how are you?")
        generate.side_effect = [{"response": "1"}, {"response": '{"speech":"Všechno v pořádku!"}'}]
        self.assertEqual(self.send()["payload"], {
            "action": "reply", "recipient": "Dr. Kleiner", "speech": "Všechno v pořádku!",
        })
        self.assertEqual(generate.call_count, 2)

    @patch.object(ai, "generate")
    def test_mention_skips_generation(self, generate):
        self.set_chat("Has anybody seen Dr. Kleiner?")
        generate.return_value = {"response": "0"}
        self.assertEqual(self.send()["payload"], {"action": "ignore"})
        generate.assert_called_once()

    @patch.object(ai, "generate")
    def test_unknown_recipient_and_oversized_speech(self, generate):
        self.set_chat("Hello, doctor.")
        generate.return_value = {"response": "9"}
        self.assertIn("error", self.send()["payload"])
        generate.side_effect = [{"response": "1"}, {"response": json.dumps({"speech": "a" * 141})}]
        self.assertIn("error", self.send()["payload"])

    @patch.object(ai, "generate")
    def test_switch_listener(self, generate):
        self.set_chat("Barney, can you hear me?")
        scene = self.message["payload"]
        scene["listeners"].append("Barney")
        scene["recent"] = {"character": "Dr. Kleiner", "player": "Hello!", "reply": "Hello."}
        generate.side_effect = [{"response": "2"}, {"response": '{"speech":"Yes!"}'}]
        self.assertEqual(self.send()["payload"]["recipient"], "Barney")
        self.assertNotIn("recent", json.loads(generate.call_args.args[0]["prompt"]))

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

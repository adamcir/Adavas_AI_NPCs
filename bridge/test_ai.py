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
    def test_character_context_and_order(self, generate):
        self.set_chat("Kleinere, pojď za mnou.")
        name = "Dr. Kleiner"
        context = {
            "profile": {"voice": "Precise", "role": "Scientist"},
            "personal": {"history": [{"player": "I own a cat."}], "relationship": {"trust": 11}},
        }
        self.message["payload"]["characters"] = {name: context, "Other": {"secret": "private"}}
        generate.return_value = {"response": '{"intent":"follow","speech":"Lead on!"}'}
        self.assertEqual(self.send()["payload"]["intent"], "follow")
        generate.assert_called_once()
        request = generate.call_args.args[0]
        self.assertEqual(json.loads(request["prompt"])["context"], context)
        self.assertNotIn("private", request["prompt"])
        self.assertEqual(request["format"]["properties"]["intent"]["enum"], ["follow"])
        self.assertEqual(ai.movement_request("Doctor, stop following me!"), "stop")
        self.assertEqual(ai.movement_request("Přestaň mě sledovat."), "stop")
        self.assertIsNone(ai.movement_request("Please don't follow me."))

    @patch.object(ai, "generate")
    def test_unknown_intent(self, generate):
        self.set_chat("Kleiner, what do you think?")
        self.message["payload"]["characters"] = {"Dr. Kleiner": {"profile": {}}}
        generate.side_effect = [{"response": "1"}, {"response": '{"intent":"lua","speech":"OK"}'}]
        self.assertIn("error", self.send()["payload"])

    @patch.object(ai, "generate")
    def test_invitation_and_inspection_require_observations(self, generate):
        generate.return_value = {"response": '{"action":"invite","speech":""}'}
        self.assertIn("error", self.send()["payload"])
        self.message["payload"]["canInvite"] = True
        self.assertTrue(self.send()["payload"]["speech"])
        generate.return_value = {"response": '{"action":"inspect","speech":"Watch the barrel."}'}
        self.assertIn("error", self.send()["payload"])
        self.message["payload"]["object"] = {"model": "barrel.mdl", "onFire": True}
        self.assertEqual(self.send()["payload"]["action"], "inspect")

    @patch.object(ai, "generate")
    def test_message_trace_and_delivery(self, generate):
        self.set_chat("Hello doctor!")
        generate.side_effect = [{"response": "1"}, {"response": '{"speech":"Good afternoon!"}'}]
        with self.assertLogs(ai.history, level="INFO") as logs:
            self.send()
            receipt = {"request_id": "123_4", "outcome": "replied", "delivered": {"speech": "Good afternoon!"}}
            (self.folder / "result.json").write_text(json.dumps(receipt), encoding="utf-8")
            ai.process(self.folder, "test")
        events = [json.loads(record.getMessage()) for record in logs.records]
        self.assertEqual([event["stage"] for event in events],
                         ["heard", "address", "composing", "decision", "sent", "game"])
        self.assertEqual(events[0]["message"], "Hello doctor!")
        self.assertEqual(events[-1]["delivered"]["speech"], "Good afternoon!")
        self.assertTrue(all(event["id"] == "123_4" for event in events))

    @patch.object(ai, "generate")
    def test_discovery_can_start_a_conversation(self, generate):
        self.message["payload"].update(canInvite=True, discovery=True, object={"onFire": False})
        generate.return_value = {"response": '{"action":"inspect","speech":""}'}
        choice = self.send()["payload"]
        self.assertEqual(choice["action"], "invite")
        self.assertIn("closer", choice["speech"])
        self.message["payload"]["object"]["onFire"] = True
        self.assertEqual(self.send()["payload"], {"action": "inspect", "speech": ""})

    @patch.object(ai, "generate")
    def test_stop_after_follow(self, generate):
        self.set_chat("Dr. Kleiner, stop following me.")
        self.message["payload"]["characters"] = {"Dr. Kleiner": {"following": "you"}}
        generate.return_value = {"response": '{"intent":"stop","speech":"I will wait here."}'}
        self.assertEqual(self.send()["payload"]["intent"], "stop")
        generate.assert_called_once()

    @patch.object(ai, "generate")
    def test_stay_and_resume_use_real_intents(self, generate):
        for command, intent in [("Please Idle here for NPC test, kleiner.", "stay"),
                                ("Kleinere, pokračuj.", "resume"),
                                ("Kleiner, please wait here.", "stay")]:
            with self.subTest(command=command):
                self.set_chat(command)
                self.message["payload"]["characters"] = {"Dr. Kleiner": {"profile": {"role": "Scientist"}}}
                generate.return_value = {"response": json.dumps({"speech": "Understood.", "intent": intent})}
                self.assertEqual(self.send()["payload"]["intent"], intent)
                self.assertEqual(generate.call_args.args[0]["format"]["properties"]["intent"]["enum"], [intent])
        self.assertIsNone(ai.movement_request("Please don't stay here."))

    @patch.object(ai, "generate")
    def test_only_offered_destinations_can_be_selected(self, generate):
        scene = self.message["payload"]
        scene.update(target="none", destinations=[{"id": "go_left", "pathLength": 235}])
        generate.return_value = {"response": '{"action":"go_left","speech":""}'}
        self.assertEqual(self.send()["payload"]["action"], "go_left")
        actions = generate.call_args.args[0]["format"]["properties"]["action"]["enum"]
        self.assertIn("idle", actions)
        self.assertNotIn("wander", actions)
        self.assertNotIn("go_right", actions)
        scene.pop("destinations")
        self.assertIn("error", self.send()["payload"])
        generate.return_value = {"response": '{"action":"idle","speech":""}'}
        self.assertEqual(self.send()["payload"]["action"], "idle")

    @patch.object(ai, "generate")
    def test_ai_can_choose_a_specific_visible_object(self, generate):
        scene = self.message["payload"]
        scene["objects"] = [{"action": "inspect"}, {"action": "inspect_2", "moving": True}]
        generate.return_value = {"response": '{"action":"inspect_2","speech":""}'}
        self.assertEqual(self.send()["payload"]["action"], "inspect_2")
        scene["objects"].pop()
        self.assertIn("error", self.send()["payload"])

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

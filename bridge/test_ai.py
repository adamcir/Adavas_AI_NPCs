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
    def test_swap_couch_for_washer_during_stay(self, generate):
        self.set_chat("do you see what's in front of you, kleiner?")
        scene = self.message["payload"]
        name = "Dr. Kleiner"
        couch = {"model": "furniturecouch002a.mdl", "distance": 66}
        washer = {"model": "models/props_c17/FurnitureWashingMachine001a.mdl", "distance": 74}
        scene["characters"] = {name: {"holding": True, "environment": {"object": couch}}}
        generate.return_value = {"response": '{"recipient":1}'}
        first = self.send()["payload"]
        self.assertIn("couch", first["speech"])
        scene["recent"] = {"character": name, "player": scene["message"], "reply": first["speech"]}
        scene["message"] = "And now?"
        scene["characters"][name]["environment"] = {"object": couch, "objects": [couch, washer], "focus": washer}
        current = self.send()["payload"]
        self.assertIn("washing machine", current["speech"])
        self.assertNotIn("couch", current["speech"])
        self.assertEqual(current["seenModel"], washer["model"])
        self.assertEqual(current["intent"], "talk")
        self.assertTrue(current["sight"])
        scene["message"] = "Now?"
        scene["recent"].update(player="And now?", reply=current["speech"], sight=True)
        scene["characters"][name]["environment"] = {"map": "gm_construct"}
        empty = self.send()["payload"]
        self.assertIn("can't see", empty["speech"])
        self.assertEqual(empty["seenModel"], "")
        generate.assert_called_once()
        self.assertIn("recipient", generate.call_args.args[0]["format"]["properties"])

    @patch.object(ai, "generate")
    def test_dryer_and_unknown_prop(self, generate):
        self.set_chat("Kleinere, co teď vidíš?")
        env = {"object": {"model": "laundry_dryer002.mdl"}}
        self.message["payload"]["characters"] = {"Dr. Kleiner": {"environment": env}}
        generate.return_value = {"response": '{"recipient":1}'}
        self.assertIn("clothes dryer", self.send()["payload"]["speech"])
        env["object"]["model"] = "unknown_workshop_prop.mdl"
        self.assertIn("can't identify", self.send()["payload"]["speech"])

    @patch.object(ai, "generate")
    def test_now_during_unrelated_chat_is_not_a_sight_question(self, generate):
        self.set_chat("And now?")
        self.message["payload"].update(
            recent={"character": "Dr. Kleiner", "player": "Are you ready to leave?", "reply": "Not yet."},
            characters={"Dr. Kleiner": {"environment": {"object": {"model": "furniturecouch001a.mdl"}}}},
        )
        generate.side_effect = lambda body, _: {
            "response": '{"intent":"talk","speech":"I am ready."}' if "speech" in body["format"]["properties"] else '{"recipient":1}'
        }
        self.assertEqual(self.send()["payload"]["speech"], "I am ready.")

    @patch.object(ai, "generate")
    def test_address_in_middle_and_unicode(self, generate):
        self.set_chat("Well, Dr. Kleiner, how are you?")
        generate.side_effect = [{"response": '{"recipient":1}'}, {"response": '{"speech":"Všechno v pořádku!"}'}]
        self.assertEqual(self.send()["payload"], {
            "action": "reply", "recipient": "Dr. Kleiner", "speech": "Všechno v pořádku!",
        })
        self.assertEqual(generate.call_count, 2)

    @patch.object(ai, "generate")
    def test_mention_skips_generation(self, generate):
        self.set_chat("Has anybody seen Dr. Kleiner?")
        generate.return_value = {"response": '{"recipient":0}'}
        self.assertEqual(self.send()["payload"], {"action": "ignore"})
        generate.assert_called_once()

    @patch.object(ai, "generate")
    def test_unknown_recipient_and_oversized_speech(self, generate):
        self.set_chat("Hello, doctor.")
        generate.return_value = {"response": '{"recipient":9}'}
        self.assertIn("error", self.send()["payload"])
        generate.side_effect = [{"response": '{"recipient":1}'}, {"response": json.dumps({"speech": "a" * (ai.MAX_SPEECH + 1)})}]
        self.assertIn("error", self.send()["payload"])

    @patch.object(ai, "generate")
    def test_long_utf8_chat_and_autonomous_speech(self, generate):
        speech = "🧪" * ai.MAX_SPEECH
        generate.return_value = {"response": json.dumps({"action": "observe", "speech": speech})}
        self.assertEqual(self.send()["payload"]["speech"], speech)
        self.set_chat("Kleiner, tell me more.")
        self.message["payload"]["characters"] = {"Dr. Kleiner": {"profile": {"voice": "a" * 70000}}}
        generate.side_effect = [{"response": '{"recipient":1}'},
                                {"response": json.dumps({"speech": speech, "intent": "talk"})}]
        self.assertEqual(self.send()["payload"]["speech"], speech)
        self.assertLess(self.response.stat().st_size, ai.MAX_REPLY_SIZE)
        receipt = {"request_id": "123_4", "outcome": "replied", "delivered": {"speech": speech}}
        (self.folder / "result.json").write_text(json.dumps(receipt), encoding="utf-8")
        with self.assertLogs(ai.history, level="INFO") as logs:
            ai.process(self.folder, "test")
        self.assertEqual(json.loads(logs.records[0].getMessage())["delivered"]["speech"], speech)

    @patch.object(ai, "generate")
    def test_marina_distinguishes_player_from_self(self, generate):
        self.set_chat("What's my real name?")
        scene = self.message["payload"]
        name = "Marina Ida"
        scene.update(listeners=[name], speaker="PTW Adava",
                     characters={name: {"speaker": "PTW Adava", "recall": [],
                                        "profile": {"biography": "My real name is Marina."}}})
        generate.return_value = {"response": '{"recipient":1}'}
        answer = self.send()["payload"]
        self.assertEqual(answer["recipient"], name)
        self.assertIn("don't know your real name", answer["speech"])
        self.assertNotIn("Marina", answer["speech"])
        self.assertNotIn("Adava", answer["speech"])
        scene["characters"][name]["recall"] = [
            {"kind": "name", "value": "Adava"}, {"kind": "real_name", "value": "Adam"}]
        for question in ("What's my real name?", "What’s my actual name, Marina?", "Jaké je moje skutečné jméno?"):
            scene["message"] = question
            self.assertIn("your real name is Adam", self.send()["payload"]["speech"])
        scene["message"] = "Marina, what is your real name?"
        self.assertEqual(self.send()["payload"]["speech"], "My name is Marina Ida.")
        generate.assert_not_called()

    @patch.object(ai, "generate")
    def test_marina_log_replay(self, generate):
        npc = "Marina Ida"
        self.set_chat("Do you know, what's my real name?")
        scene = self.message["payload"]
        scene.update(speaker="PTW Adava", listeners=[npc], characters={npc: {"recall": []}})
        for message in ("Do you know, what's my real name?", "Do you know, what's my real name? Marina?",
                        "Do you know my real name, Marina?"):
            scene["message"] = message
            answer = self.send()["payload"]
            self.assertEqual(answer["recipient"], npc)
            self.assertIn("What should I call you?", answer["speech"])

        scene["recent"] = {"character": npc, "player": message, "reply": answer["speech"]}
        scene["listeners"].insert(0, "Dr. Kleiner")
        scene["message"] = "Adam"
        intro = self.send()["payload"]
        self.assertEqual(intro["recipient"], npc)
        self.assertEqual(intro["intent"], "talk")
        self.assertEqual(intro["memories"], [{"kind": "name", "value": "Adam"}])
        self.assertIn("Adam", intro["speech"])
        scene["recent"] = None
        scene["characters"][npc]["personal"] = {"history": [
            {"player": message, "reply": answer["speech"]}, {"player": "Adam", "reply": "Hello!"}]}
        scene["message"] = "What's my name, Marina?"
        self.assertIn("Adam", self.send()["payload"]["speech"])
        generate.assert_not_called()

    def test_name_routing_boundaries(self):
        names = ["Dr. Kleiner", "Marina Ida"]
        route = ai.name_question_listener
        self.assertIsNone(route("What's my name?", names, None))
        self.assertIsNone(route("Has anyone seen Marina?", names, None))
        self.assertIsNone(route("Barney, what's my real name?", names, None))
        self.assertEqual(route("What's my name?", names, "Dr. Kleiner"), 1)
        self.assertEqual(route("What's my name? Marina?", names, "Dr. Kleiner"), 2)
        self.assertIsNone(route("What's my name? Marina?", ["Marina Ida", "Marina Smith"], None))
        self.assertIsNone(ai.name_follow_up("Adam", {"reply": "Hello!"}))
        for text in ("No", "Hello", "Follow me", "Can you help me?", "What?", "I don't know"):
            self.assertIsNone(ai.name_follow_up(text, {"reply": "What should I call you?"}))

    def test_explicit_introductions_and_ownership(self):
        self.assertEqual(ai.player_statement("Marina, my real name is Adam.", "Marina Ida")["memories"],
                         [{"kind": "real_name", "value": "Adam"}])
        self.assertIn("yours", ai.player_statement("Marina, this book is mine.", "Marina Ida")["speech"])
        self.assertIsNone(ai.player_statement("Is this mine or yours?", "Marina Ida"))
        self.assertIsNone(ai.player_statement("Your name is Marina.", "Marina Ida"))

    def test_names_and_interests_belong_to_player(self):
        extract = ai.conversation_memories
        self.assertEqual(extract("My real name is Adam.", [{"kind": "name", "value": "Adam"}]),
                         [{"kind": "real_name", "value": "Adam"}])
        self.assertEqual(extract("Call me AJ.", []), [{"kind": "name", "value": "AJ"}])
        self.assertEqual(extract("Your name is Marina.", [{"kind": "name", "value": "Marina"}]), [])
        self.assertEqual(extract("You like cats.", [{"kind": "interest", "value": "cats"}]), [])
        self.assertIn("don't know your real name", ai.recall_answer(
            "What is my real name?", [{"kind": "name", "value": "AJ"}]))
        self.assertIsNone(ai.recall_answer("What is my name in Japanese?", []))

    @patch.object(ai, "generate")
    def test_mixed_pronouns_keep_roles(self, generate):
        message = "Kleiner, I hurt my arm. This kit is mine. Can you help me?"
        self.set_chat(message)
        generate.side_effect = [{"response": '{"recipient":1}'}, {"response": '{"speech":"Is your arm all right?"}'}]
        self.send()
        request = generate.call_args.args[0]
        dialogue = json.loads(request["prompt"])
        self.assertEqual(dialogue["player_message"], message)
        self.assertEqual(dialogue["npc"], "Dr. Kleiner")
        self.assertIn("I/me/my/mine", request["system"])
        self.assertIn("the player", dialogue["perspective"]["player_message"])

    @patch.object(ai, "generate")
    def test_direct_witness_answers(self, generate):
        self.set_chat("Marina, did you see me die?")
        scene = self.message["payload"]
        name = "Marina Ida"
        scene["listeners"] = [name]
        env = {"recentEvents": [{"kind": "player_death", "subject": "you", "secondsAgo": 3}]}
        scene["characters"] = {name: {"environment": env}}
        self.assertIn("saw you die", self.send()["payload"]["speech"])
        env["recentEvents"][0]["subject"] = "player"
        self.assertIn("couldn't tell", self.send()["payload"]["speech"])
        env["recentEvents"] = [{"kind": "gunfire"}]
        scene["message"] = "Marina, who fired the shots?"
        self.assertIn("couldn't tell", self.send()["payload"]["speech"])
        scene["message"] = "Marina, what just happened?"
        env["recentEvents"] = [{"kind": "witnessed_injury", "subject": "NPC"}]
        self.assertEqual(self.send()["payload"]["speech"], "I saw an NPC get hurt.")
        env["recentEvents"] = []
        scene["message"] = "Marina, did you see me die?"
        self.assertIn("didn't see", self.send()["payload"]["speech"])
        generate.assert_not_called()

    def test_verified_location_and_damage(self):
        recall = [{"name": "Lab", "here": True}, {"kind": "hurt", "location": "Lab", "other": "you"}]
        self.assertIn("Lab", ai.recall_answer("What is this place called?", recall))
        self.assertIn("you hurt me", ai.recall_answer("What happened in the Lab?", recall))
        self.assertIsNone(ai.recall_answer("What happened at the beach?", recall))
        self.assertIsNone(ai.recall_answer("What happened in the Lab?", []))
        recall[1].pop("other")
        self.assertNotIn("you", ai.recall_answer("What happened in the Lab?", recall))

    def test_grounded_memory_candidates(self):
        extract = ai.conversation_memories
        self.assertEqual(extract("Kleinere, říkej mi Áda.", []), [{"kind": "name", "value": "Áda"}])
        self.assertEqual(extract("Call this place the Lab!", []), [{"kind": "place", "value": "the Lab"}])
        self.assertEqual(extract("My name is Adam.", [{"kind": "name", "value": "Ada"}]),
                         [{"kind": "name", "value": "Adam"}])
        self.assertEqual(extract("Do I like cats?", [{"kind": "interest", "value": "cats"}]), [])
        self.assertEqual(extract("Hello", [{"kind": "name", "value": "Bob"},
                                          {"kind": "personality", "value": "Hello"}]), [])

    @patch.object(ai, "generate")
    def test_recall_and_conversation_during_stay(self, generate):
        self.set_chat("Kleiner, what is my name?")
        context = {"holding": True, "recall": [{"kind": "name", "value": "Ada", "source": "player statement"}]}
        self.message["payload"]["characters"] = {"Dr. Kleiner": context}
        generate.return_value = {"response": '{"recipient":1}'}
        self.assertIn("Ada", self.send()["payload"]["speech"])
        self.message["payload"]["message"] = "Kleiner, I love cats."
        generate.side_effect = [{"response": '{"recipient":1}'}, {"response": json.dumps({
            "intent": "resume", "speech": "Good to know!", "memories": [{"kind": "name", "value": "Bob"}],
        })}]
        reply = self.send()["payload"]
        self.assertEqual(reply["intent"], "talk")
        self.assertEqual(reply["memories"], [{"kind": "interest", "value": "cats"}])
        self.assertEqual(json.loads(generate.call_args.args[0]["prompt"])["context"], context)

    @patch.object(ai, "generate")
    def test_math_keeps_position(self, generate):
        self.set_chat("Kleiner, what is 6 times 7?")
        self.message["payload"]["characters"] = {"Dr. Kleiner": {"holding": True}}
        generate.side_effect = [{"response": '{"recipient":1}'},
                                {"response": '{"speech":"That is easy!","intent":"resume"}'}]
        answer = self.send()["payload"]
        self.assertIn("42", answer["speech"])
        self.assertEqual(answer["intent"], "talk")
        self.assertIsNone(ai.arithmetic_fact("I have 2-3 cats."))
        self.assertIsNone(ai.arithmetic_fact("What is 4 + 8 * 2?"))
        self.assertEqual(ai.arithmetic_fact("What is 5 / 0?"), "Division by zero is undefined.")
        self.assertEqual(generate.call_args.args[0]["format"]["properties"]["intent"]["enum"], ["talk"])

    @patch.object(ai, "generate")
    def test_emergency_prevents_duplicate_invitations(self, generate):
        scene = self.message["payload"]
        scene.update(emergency=True, canInvite=True, lastSpeech="Someone just died!",
                     recentEvents=[{"kind": "player_death", "subject": "player", "secondsAgo": 2}])
        generate.return_value = {"response": '{"action":"observe","speech":"Come here!"}'}
        self.assertEqual(self.send()["payload"], {"action": "observe", "speech": ""})
        request = generate.call_args.args[0]
        self.assertNotIn("invite", request["format"]["properties"]["action"]["enum"])
        self.assertEqual(json.loads(request["prompt"])["recentEvents"], scene["recentEvents"])
        generate.return_value = {"response": '{"action":"invite","speech":"Hello!"}'}
        self.assertIn("error", self.send()["payload"])

    @patch.object(ai, "generate")
    def test_switch_listener(self, generate):
        self.set_chat("Barney, can you hear me?")
        scene = self.message["payload"]
        scene["listeners"].append("Barney")
        scene["recent"] = {"character": "Dr. Kleiner", "player": "Hello!", "reply": "Hello."}
        generate.side_effect = [{"response": '{"recipient":2}'}, {"response": '{"speech":"Yes!"}'}]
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
        generate.side_effect = [{"response": '{"recipient":1}'}, {"response": '{"intent":"lua","speech":"OK"}'}]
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
        generate.side_effect = [{"response": '{"recipient":1}'}, {"response": '{"speech":"Good afternoon!"}'}]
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

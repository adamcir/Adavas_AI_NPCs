"""Local decision worker for a single Garry's Mod server."""
import json
import os
from pathlib import Path
import re
import time
from urllib.request import build_opener, ProxyHandler, Request

ACTIONS = ("idle", "look_around", "wander", "observe")
PROMPT = """Choose the next action of a living Garry's Mod character.
Use personality traits (0 to 1), visible target, current activity and last choice.
Observe a new visitor, explore by wandering, look around for things of interest,
or rest. Vary actions naturally. Avoid repeating greetings. Say at most one
short in-character English sentence to a visible player, or use an empty string.
Return JSON with action and speech. Never include commands or markup."""
http = build_opener(ProxyHandler({}))


def generate(body, timeout):
    request = Request("http://127.0.0.1:11434/api/generate", json.dumps(body).encode(),
                      {"Content-Type": "application/json"})
    with http.open(request, timeout=timeout) as response:
        return json.loads(response.read(65536))


def decide(scene, model):
    if not isinstance(scene, dict) or scene.get("target") not in ("player", "prop", "none"):
        raise ValueError("invalid scene")
    allowed = ACTIONS if scene["target"] != "none" else ACTIONS[:3]
    schema = {
        "type": "object",
        "properties": {
            "action": {"type": "string", "enum": list(allowed)},
            "speech": {"type": "string"},
        },
        "required": ["action", "speech"],
        "additionalProperties": False,
    }
    body = {
        "model": model, "stream": False, "format": schema,
        "system": PROMPT, "prompt": json.dumps(scene),
        "options": {"num_predict": 96, "temperature": 0.6},
    }
    result = generate(body, 16)
    choice = json.loads(result["response"])
    if not isinstance(choice, dict) or choice.get("action") not in allowed:
        raise ValueError("invalid action")
    speech = choice.get("speech", "")
    if not isinstance(speech, str) or len(speech) > 140 or not speech.isascii():
        speech = ""
    choice = {"action": choice["action"], "speech": " ".join(speech.split())}
    if scene["target"] != "player":
        choice["speech"] = ""
    return choice


def process(folder, model):
    path = folder / "request.json"
    if not path.is_file():
        return
    with path.open("rb") as stream:
        raw = stream.read(4097)
    if len(raw) > 4096:
        raise ValueError("oversized request")
    message = json.loads(raw)
    if not isinstance(message, dict) or message.get("protocol_version") != 1:
        raise ValueError("unsupported protocol")
    key = message.get("request_id")
    if not isinstance(key, str) or not re.fullmatch(r"[0-9_]{1,64}", key):
        raise ValueError("invalid request ID")
    stamp = message.get("timestamp")
    if type(stamp) is not int or abs(time.time() - stamp) > 20:
        return
    path.unlink(missing_ok=True)
    try:
        decision = decide(message["payload"], model)
        print(key, decision["action"], flush=True)
    except (OSError, ValueError, KeyError, TypeError, RecursionError) as error:
        print("Ollama failed:", error, flush=True)
        decision = {"error": "Ollama unavailable or invalid response"}
    if time.time() - stamp > 20:
        return
    reply = {"protocol_version": 1, "request_id": key, "payload": decision}
    temp = folder / "response.tmp"
    temp.write_text(json.dumps(reply), encoding="utf-8")
    os.replace(temp, folder / "response.json")


def run(game, model):
    if (game / "garrysmod" / "gameinfo.txt").is_file():
        game = game / "garrysmod"
    if not (game / "gameinfo.txt").is_file():
        raise SystemExit("Expected the GarrysMod or garrysmod directory")
    folder = game / "data" / "adava_ai"
    folder.mkdir(parents=True, exist_ok=True)
    generate({"model": model, "stream": False}, 90)
    print(f"AdavaAI | {model} | {folder}", flush=True)
    while True:
        try:
            process(folder, model)
        except (ValueError, RecursionError, OSError) as error:
            print("Mailbox error:", error, flush=True)
            time.sleep(1)
        time.sleep(0.2)

# Installing on Windows

1. Extract the entire project. Close the game and run `tools\install.bat`. Keep `install.ps1` next to it.
2. The installer locates Steam through the registry and checks the libraries in `steamapps\libraryfolders.vdf`. If prompted, enter the folder containing gmod.exe or the inner garrysmod folder containing gameinfo.txt. To select a library manually, run `tools\install.bat "D:\SteamLibrary\steamapps\common\GarrysMod"`.
3. Check for `adava_ai_core\lua` and `adava_ai_kleiner_demo\lua` under `garrysmod\addons`. You can also copy the two addon folders there manually. Running the installer again updates files and preserves extra files. Remove both folders to uninstall.
4. Start Sandbox on a map with a navmesh. Run `adava_ai_status` and check for a positive nav area count and the type `adava_kleiner`. Aim at open, flat ground within 1024 units and run `adava_kleiner_spawn` from the player console. Multiplayer requires admin privileges. Use Sandbox Undo to remove the bot.

Set `adava_ai_debug 1` on the server for state logs and labels above bots. Use `adava_ai_debug 0` to disable them. The default `adava_ai_limit 16` caps the total number of bots and accepts values from 1 to 128. Bots idle on maps without navigation data.

## Local AI with Ollama

Install Python 3.10+ and Ollama on the GMod server. Run `ollama pull llama3.2` once if the model is missing. Run the updated installer to save the game path in tools/gamepath.txt, then double-click `tools/start_ai.bat`. Keep one worker open per game folder. To select a different local model that supports structured JSON, run `tools\start_ai.bat qwen3:8b`. For manual installations run `python bridge/server.py --game "D:\SteamLibrary\steamapps\common\GarrysMod" --model llama3.2` with Ollama running.

Wait for the worker to print the mailbox path. Spawn a bot and check `adava_ai_status`. With `adava_ai_debug 1`, the server logs each applied model decision as `[AdavaAI] Ollama`. A visible player may receive a short line in chat. Stop the worker with Ctrl+C. Set `adava_ai_enabled 0` on the server to disable requests, or `adava_ai_enabled 1` to resume.

The worker reads scene summaries and nearby public chat from `garrysmod/data/adava_ai/request.json` and publishes `response.json` in the same directory. It contacts Ollama on 127.0.0.1:11434. This mode works without LuaSocket or special launch flags.

## Public chat

Type a normal message near a living NPC. The server sends nearby public messages to the local model even if the NPC's name is absent. Team chat, messages from dead players and bots, and lines starting with ! or / are skipped. The NPC can hear behind itself and through walls within the configured radius. The server prints the reply only to the speaker. Conversation text stays out of the worker console.

Set `adava_ai_hearing 0` on the server to disable listening while keeping autonomous AI. The default is 650 world units. The last answered exchange is available for follow-up questions for 45 seconds per speaker. If the model decides the player is speaking to someone else, the conversation ends. Intent recognition depends on the selected model and can misinterpret indirect language.

## Legacy TCP probe (separate diagnostic)

Skip this diagnostic on installations where socket.core crashes the game. The AI worker uses the file mailbox independently.

Run `python bridge/server.py` from the project root on the server machine with Python 3.10+. Run `adava_ai_probe` in the server console or as a superadmin. Check the server console for the result. Stop the service with Ctrl+C.

The probe tries to load the server module `socket.core` with tcp and select functions. Check the architecture in `adava_ai_status` and the matching DLL in `garrysmod/lua/bin`. The installer copies only the two addons. Offline play works independently of the probe.

Protocol v1 accepts one request per TCP connection at 127.0.0.1:28745. A four-byte big-endian length precedes up to 4096 bytes of UTF-8 JSON. Send type hello or heartbeat, protocol_version 1, request_id and npc_id strings of 1 to 64 characters each, an integer Unix timestamp within 30 seconds of server time and an empty payload. The reply returns the same IDs and type, the current timestamp and payload.status set to ok. Invalid frames close the connection. The in-game probe times out after three seconds.

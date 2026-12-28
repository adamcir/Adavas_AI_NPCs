# Installing on Windows

1. Extract the entire project. Close the game and run `tools\install.bat`. Keep `install.ps1` next to it.
2. The installer locates Steam through the registry and checks the libraries in `steamapps\libraryfolders.vdf`. If prompted, enter the folder containing gmod.exe or the inner garrysmod folder containing gameinfo.txt. To select a library manually, run `tools\install.bat "D:\SteamLibrary\steamapps\common\GarrysMod"`.
3. Check for `adava_ai_core\lua` and `adava_ai_kleiner_demo\lua` under `garrysmod\addons`. You can also copy the two addon folders there manually. Running the installer again updates files and preserves extra files. Remove both folders to uninstall.
4. Start Sandbox on a map with a navmesh. Run `adava_ai_status` and check for a positive nav area count and the type `adava_kleiner`. Aim at open, flat ground within 1024 units and run `adava_kleiner_spawn` from the player console. Multiplayer requires admin privileges. Use Sandbox Undo to remove the bot.

Set `adava_ai_debug 1` on the server for state logs and labels above bots. Use `adava_ai_debug 0` to disable them. The default `adava_ai_limit 16` caps the total number of bots and accepts values from 1 to 128. Bots idle on maps without navigation data.

## Optional bridge probe

Run `python bridge/server.py` from the project root on the server machine with Python 3.10+. Run `adava_ai_probe` in the server console or as a superadmin. Check the server console for the result. Stop the service with Ctrl+C.

The probe tries to load the server module `socket.core` with tcp and select functions. Check the architecture in `adava_ai_status` and the matching DLL in `garrysmod/lua/bin`. The installer copies only the two addons. Offline play works independently of the probe.

Protocol v1 accepts one request per TCP connection at 127.0.0.1:28745. A four-byte big-endian length precedes up to 4096 bytes of UTF-8 JSON. Send type hello or heartbeat, protocol_version 1, request_id and npc_id strings of 1 to 64 characters each, an integer Unix timestamp within 30 seconds of server time and an empty payload. The reply returns the same IDs and type, the current timestamp and payload.status set to ok. Invalid frames close the connection. The in-game probe times out after three seconds.

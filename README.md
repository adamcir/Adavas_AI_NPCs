# Adava's AI NPCs

NextBots for Garry's Mod with optional local Ollama decisions. Run [tools/install.bat](tools/install.bat), then [tools/start_ai.bat](tools/start_ai.bat) for AI. Start Sandbox on a map with a navmesh, aim at the ground and enter `adava_kleiner_spawn` in the player console. Multiplayer spawning requires admin privileges.

## Talking to an NPC

With the AI worker running, open normal public chat within 650 units of Dr. Kleiner. Try "By the way, Dr. Kleiner, what are you working on?" and follow up with "How does that work?" The model reads the whole message and can stay silent when you are talking about him or addressing another player. Replies appear in English in your chat. No command, prefix or aim required.

Try "Dr. Kleiner, follow me." on a map with a navmesh. Say "Dr. Kleiner, stop following me." to end the walk. He can also inspect props, comment on movement or fire, and ask a nearby player to come over. A spontaneous line opens a follow-up window.

The worker prints the message flow, including overheard public lines. The server stores its rotating log and each player's relationship and recent memories under `garrysmod/data/adava_ai/`. These files survive map changes and addon updates. [Data and retention](docs/INSTALL.md#server-data)

## Autonomous activity

With the worker running, the server checks local routes and shows Ollama the available destinations and up to three visible physics props. Kleiner chooses where to walk, whether to stay put, or which prop to study. Use `adava_ai_debug 1` to see the action in the server console. The worker's perception events include destination IDs and the corresponding distances.

Try "Please idle here for NPC test, Kleiner." to hold the current spot. Say "Kleiner, resume." or enter `adava_ai_stop` to release him. The server keeps him in place until released or the requesting player dies or disconnects.

## Components

- [adava_ai_core](adava_ai_core) provides a standalone NPC registry, instance management, movement, perception and diagnostics.
- [adava_ai_kleiner_demo](adava_ai_kleiner_demo) contains three JSON files describing Dr. Kleiner. The core reads the files and registers the spawn command with Undo support.
- [bridge](bridge) sends local observations to Ollama. The model chooses an action and optional English speech. The game validates the choice and continues offline while waiting.
- [tools](tools) contains the Windows installer for both addons.

[Installation and commands](docs/INSTALL.md) | [Custom NPC API](docs/API.md) | [Testing](docs/TESTING.md)

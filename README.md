# Adava's AI NPCs

NextBots for Garry's Mod with optional local Ollama decisions. Run [tools/install.bat](tools/install.bat), then [tools/start_ai.bat](tools/start_ai.bat) for AI. Start Sandbox on a map with a navmesh, aim at the ground and enter `adava_kleiner_spawn` in the player console. Multiplayer spawning requires admin privileges.

## Components

- [adava_ai_core](adava_ai_core) provides a standalone NPC registry, instance management, movement, perception and diagnostics.
- [adava_ai_kleiner_demo](adava_ai_kleiner_demo) registers Dr. Kleiner through the public API and adds a spawn command with Undo support.
- [bridge](bridge) sends local observations to Ollama. The model chooses an action and optional English speech. The game validates the choice and continues offline while waiting.
- [tools](tools) contains the Windows installer for both addons.

[Installation and commands](docs/INSTALL.md) | [Custom NPC API](docs/API.md) | [Testing](docs/TESTING.md)

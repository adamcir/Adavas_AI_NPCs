# Adava's AI NPCs

Offline NextBots for Garry's Mod. Run [tools/install.bat](tools/install.bat), start Sandbox on a map with a navmesh, aim at the ground and enter `adava_kleiner_spawn` in the player console. Multiplayer spawning requires admin privileges.

## First release

- [adava_ai_core](adava_ai_core) provides a standalone NPC registry, instance management, movement, perception and diagnostics.
- [adava_ai_kleiner_demo](adava_ai_kleiner_demo) registers Dr. Kleiner through the public API and adds a spawn command with Undo support.
- [bridge](bridge) contains an optional Python server for testing local TCP connectivity. NPCs make decisions in-game. Ollama integration, persistent memory and object manipulation are planned for later releases.
- [tools](tools) contains the Windows installer for both addons.

[Installation and commands](docs/INSTALL.md) | [Custom NPC API](docs/API.md) | [Testing](docs/TESTING.md)

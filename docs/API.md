# AdavaAI v1

Definitions are local to each realm. The loader initializes the shared registry and adds management, behaviors and transport on the server. It then sets `AdavaAI.Ready` and fires `AdavaAIReady(api)`. Return nil from hook handlers so other addons receive the event.

## Registering another NPC

Create `my_npc/lua/autorun/server/my_npc.lua` in your addon.

```lua
local function register()
    local npc = AdavaAI.NPC
    local ok, err = npc.Register("my_alyx", {
        name = "Alyx",
        model = "models/alyx.mdl",
        walkSpeed = 115,
        perceptionRadius = 550,
        personality = { curiosity = 0.6 }
    })
    if not ok then print(err) end
end

if AdavaAI and AdavaAI.Ready then
    register()
else
    hook.Add("AdavaAIReady", "my_alyx", register)
end
```

On the server call `local ent, err = AdavaAI.NPC.Spawn("my_alyx", pos, ang, ply)`. Check for free space as shown in the demo. Trusted server scripts may omit the owner. Always pass the requesting player for permission checks and PlayerSpawnSENT. Call `ent:Remove()` to remove a bot.

## AdavaAI.NPC methods

- Shared `Register(id, definition)` accepts a unique ID of up to 64 lowercase ASCII letters, digits and underscores starting with a letter. Supply name and model. Registration returns true or nil and an error. `GetDefinition(id)` and `ListDefinitions()` return copies. The demo registers only on the server.
- Defaults are `behavior="wander_observe"`, `walkSpeed=100`, `wanderRadius=350`, `perceptionRadius=650` and `cooldown=3` seconds. Personality traits range from 0 to 1. Curiosity controls observation duration. Other traits are available to custom behaviors.
- Server-side `Spawn` returns the entity or nil and an error. `GetInstance(ent)` returns a snapshot of id, state and memory or nil. Memory lasts until removal.
- On the server, `RegisterBehavior(id, function(ent, def, memory) ... end)` registers a planner returning an action name and optional target. Register it before the NPC type. `RegisterAction(id, function(ent, def, memory, target) ... end)` registers an action running inside the NextBot coroutine. Enforce a timeout, yield with coroutine.yield() and return success, failed or cancelled. Both registration methods return true or nil and an error. Treat the instance definition as read-only.
- Server hooks receive the entity first. Additional arguments are the type ID for `AdavaAINPCSpawned` and `AdavaAINPCRemoved`, previous and current states for `AdavaAINPCStateChanged`, action name for `AdavaAIActionStarted` and action name plus result for `AdavaAIActionFinished`.

## Local decisions

The default wander_observe planner sends the character name, traits, current activity, previous AI choice, target category and distance to the local worker. One request can run at a time per server. The game keeps planning offline during inference and checks the same visible target again before applying a decision. A timed-out request expires after 20 seconds. Completed decisions expire after six seconds. Navigation and stuck recovery take priority.

The allowed choices are idle, look_around, wander and observe. Only the observed player can receive a speech line, limited to 140 printable ASCII characters every 18 seconds per bot. Model text is displayed through ChatPrint. Custom actions remain under Lua control.

## Chat routing

The server listens to PlayerSay without consuming the event. A chat request uses kind=chat, message, listeners (up to eight distinct nearby names, nearest instance per name) and optionally recent with character, player and reply. The worker classifies the addressee before generating speech. An ignore response skips generation. A reply contains a recipient from the offered list and up to 140 printable characters. The server checks range and entity validity again before ChatPrint.

Chat gets the next available worker slot before autonomous decisions. The queue holds eight messages, throttled to one every 0.6 seconds per player. Messages expire 20 seconds after receipt. The worker receives only dialogue and character names for chat. The previous exchange is scoped to the same player and NPC instance.

Reload the map after editing registrations. Running the loader again preserves the active registry.

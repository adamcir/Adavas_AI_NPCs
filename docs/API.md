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

On the server call `local ent, err = AdavaAI.NPC.Spawn("my_alyx", pos, ang, ply)`. Check for free space as shown in sv_characters.lua. Trusted server scripts may omit the owner. Always pass the requesting player for permission checks and PlayerSpawnSENT. Call `ent:Remove()` to remove a bot.

## AdavaAI.NPC methods

- Shared `Register(id, definition)` accepts a unique ID of up to 64 lowercase ASCII letters, digits and underscores starting with a letter. Supply name and model. Registration returns true or nil and an error. `GetDefinition(id)` and `ListDefinitions()` return copies. JSON packs register on the server.
- Defaults are `behavior="wander_observe"`, `walkSpeed=100`, `wanderRadius=350`, `perceptionRadius=650` and `cooldown=3` seconds. Personality traits range from 0 to 1. Curiosity controls observation duration. Other traits are available to custom behaviors.
- Server-side `Spawn` returns the entity or nil and an error. `GetInstance(ent)` returns a snapshot of id, state and memory or nil. Action memory lasts until removal. Personal memory is stored separately in the server data directory.
- On the server, `RegisterBehavior(id, function(ent, def, memory) ... end)` registers a planner returning an action name and optional target. Register it before the NPC type. `RegisterAction(id, function(ent, def, memory, target) ... end)` registers an action running inside the NextBot coroutine. Enforce a timeout, yield with coroutine.yield() and return success, failed or cancelled. Both registration methods return true or nil and an error. Treat the instance definition as read-only.
- Server hooks receive the entity first. Additional arguments are the type ID for `AdavaAINPCSpawned` and `AdavaAINPCRemoved`, previous and current states for `AdavaAINPCStateChanged`, action name for `AdavaAIActionStarted` and action name plus result for `AdavaAIActionFinished`.

## Local decisions

The default wander_observe planner sends the character name, traits, current activity, previous AI choice, target category and distance to the local worker. One request can run at a time per server. The game keeps planning offline during inference and checks the same visible target again before applying a decision. A timed-out request expires after 20 seconds. Completed decisions expire after six seconds. Navigation and stuck recovery take priority.

The model can choose idle, look_around, observe, invite, a specific inspection or a named destination. The server checks visibility, range and movement again after inference. Up to three visible physics props are described by model, distance, movement and fire state. The first is inspect, then inspect_2 and inspect_3. The server remembers the original entities so a change of order cannot silently switch targets. Inspect turns the bot toward the selected object for two to four seconds. The speech cooldown is 30 seconds.

The base entity selects model activities for idle, walking and running. If an activity is unavailable it looks up named sequences such as `idle_all_01`, `walk_all` and `run_all_01`. BodyUpdate advances the animation and updates the model's available `move_x` and `move_y` pose parameters.

## Destinations

One decision can offer up to eight named routes. Four sample the navmesh ahead, behind, left and right. The others approach the visitor or one of the visible props with a gap. Each option gives distance, path length, relative bearing, height change and distances to nearby points of interest. The model picks an action ID such as go_left or go_prop. Only the server keeps positions and entity references. It checks clearance, nav area, route length and the current target before walking. Failed goals are excluded for 15 seconds. The next scene carries the previous choice and last movement outcome.

Idle is a temporary autonomous decision. A stay order locks movement to the current spot until its owner releases the bot, dies or leaves. Follow and stay take priority over delayed replies. While waiting for the worker the bot pauses instead of starting an unrelated random route. The offline planner resumes during backoff or when the worker is disabled.

## Chat routing

The server listens to PlayerSay without consuming the event. A chat request uses kind=chat, message, listeners (up to eight distinct nearby names, nearest instance per name) and optionally recent with character, player and reply. The worker classifies the addressee before generating speech. An ignore response skips generation. Direct replies and spontaneous lines support up to 4096 printable Unicode characters (16 KiB of UTF-8). The server checks range and entity validity before sending the character name and speech privately via `AdavaAI_ChatMessage`. The client uses `chat.AddText` with a green speaker name.

The local mailbox accepts requests up to 16 MiB and responses and delivery receipts up to 64 KiB. The optional TCP diagnostic uses a four-byte unsigned big-endian length and accepts frames up to 16 MiB.

Chat gets the next available worker slot before autonomous decisions. The queue holds eight messages, throttled to one every 0.6 seconds per player. Messages expire 20 seconds after receipt. The worker receives the speaker name and character contexts. Only the selected profile and its player-specific history go into reply generation. The previous exchange is scoped to the same player and NPC instance.

## JSON character packs

Put three UTF-8 JSON files under `adava_ai/characters/<id>/` in a loose addon named `adava_ai_*`. The server loader registers each definition and its `<id>_spawn` command. Use lowercase IDs and the same model constraints as Register. See the [example pack](../adava_ai_kleiner_demo/adava_ai/characters/adava_kleiner).

- identity.json provides name, role, model and optional planner settings.
- personality.json provides voice and a traits object with numeric values from 0 to 1.
- background.json provides biography and lists of interests and goals.

Each JSON file can contain up to 256 KiB. The loader validates profile fields and personality traits before registration. Invalid packs report a server error independently of other packs. Use the Lua API for custom behaviors.

## Conversation and actions

The worker classifies the listener before choosing an intent. Valid intents are talk, follow, stop, stay, resume, inspect and observe. Only the verified speaker can become the leader. A second player cannot override it. The game controls paths, stopping distance and entity validity. A chat job receives per-listener context with profile, personality, navigation, environment, following status and the speaker's personal history. After validating the result the game writes result.json so the worker can distinguish the proposed speech from the line actually delivered.

Reload the map after editing registrations. Running the loader again preserves the active registry.

## Persistent character memory

The server permits one live entity per registered ID. A duplicate spawn returns `nil` and an error. Removing a character releases its ID. Different IDs can use the same model. Identity, background and personality are static.

- `AdavaAI.NPC.GetCharacterID(ent)` returns the stable ID of a live registered entity or nil. It skips copying the action memory.
- `AdavaAI.Memory.Context(id, ply)` returns a copy of the player's relationship and last 12 exchanges or notices. Conversation builds familiarity. Damage costs 15 trust, defending the character against a recent NPC attacker earns 5. Damage is grouped into five-second incidents. Trust ranges from -100 to 100. At -15 or below, autonomous invitations and approaches to this player are suppressed.
- `AdavaAI.Memory.RecordEvent(ent, kind, actor, detail)` records a server-confirmed event. Supported kinds are hurt, helped, met, arrived and inspected. Pass a player, another registered entity or nil. Only call this from trusted server code. Matching events merge. Each shared or private record retains 128 experiences.
- `AdavaAI.Memory.RememberPlace(ent, name, danger)` returns a map-local place ID at the character's position. Nearby reachable points merge within 192 units. Up to 64 places persist per map. Danger discourages autonomous travel for one minute per caution point. Safe visits reduce caution. Up to two reachable familiar destinations supplement ordinary choices.
- `AdavaAI.Memory.Recall(id, ply, ent, topic)` returns up to five relevant past memories. A nil speaker selects shared knowledge only. Chat and autonomous decisions receive these entries as `recall`. Current perception determines what is visible.
- Chat responses can include up to two `memories` suggestions with `kind` and `value`. A value must occur verbatim in the speaker's latest message. Personal statements (name, interest, preference) are private and replace the previous statement of that kind. A place name applies to the NPC's position when the speaker is within 192 units. Suggestions cannot set trust, coordinates or profile fields.

## Reaction to nearby incidents

The default planner interrupts autonomous movement to face a witnessed death, injury, fire, incoming damage or a nearby noise. It preserves follow and stay orders. The server sends short local warnings through the existing chat channel, at most once per character in 12 seconds and once globally in two seconds. Gunfire alone triggers a silent turn. The server suppresses invitations during an emergency. Set `adava_ai_hearing 0` to silence nearby chat.

`AdavaAI.Senses.Describe(ent, radius, speaker)` includes up to three observations from the last 20 seconds in `recentEvents`. Each has `kind`, `secondsAgo` and an optional `subject`. Only the affected speaker sees `you`. The client and model receive no attacker ID. The worker uses the same observations for dialogue and autonomous planning. Long-term memory records witnessed deaths, injuries, fires and blasts. The existing damage handler remains responsible for trust changes.

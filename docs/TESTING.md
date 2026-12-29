# MVP verification

## Checks completed outside GMod

- Installed and updated both addons in a temporary Windows library with spaces in its path. Tested both game directory levels and compared copied Lua files byte for byte.
- Compiled all Lua sources with LuaJIT 2.1. Simulated both addon load orders, repeated loading, duplicate IDs, negative speed, definition copy isolation, spawn limits, missing navmesh and removal with a stubbed game API.
- Tested the Python TCP server over loopback with a split header, valid hello, malformed JSON and an oversized frame.

Run `python -B -m unittest bridge.test_ai` from the repository root for offline protocol and chat tests with mocked model outputs.

## Manual GMod checks still pending

Restart the map after each change to the addon set.

1. With core alone, check for an empty registry via `adava_ai_status`. With the JSON demo alone, expect no spawn command.
2. With both addons on gm_construct with navigation data, enable `adava_ai_debug 1` and run `adava_kleiner_spawn` twice. Check the model, walking animation and transitions between idle, look_around and wander. Move into view and hide behind a wall to check that observe ends.
3. Block the route with a prop and verify recovery and replanning. On a map without navigation data, expect observation and idle with one navigation warning per map.
4. Use Undo while walking and verify that `adava_ai_status` reports one fewer bot. Check the limit and test multiplayer permissions as a regular player.
5. Start tools/start_ai.bat and check for Ollama lines in the debug log. Move out of view during inference and check that stale observations are discarded. Stop the worker and confirm offline movement continues. Restart it and verify automatic recovery. Toggle adava_ai_enabled and remove a bot while a request is pending. Verify client overlays and server logs on listen and dedicated servers.
6. Stand behind Kleiner. Try "I was wondering, Dr. Kleiner, what are you building?" and then "Why is that?" within 45 seconds. Expect a private English reply to each. Try "Barney, have you seen Dr. Kleiner?" and expect silence. Verify that a second player has separate context, that team chat is skipped and that walking out of earshot before delivery cancels the reply. Try to spawn Kleiner twice and expect the second spawn to fail. Spawn a different character alongside him.
7. Ask Kleiner to follow you, turn a corner, then stop. Test another player trying to take over, a dead leader, an unreachable destination and the offline stop command.
8. Inspect the console and history.jsonl. Match a public message, routing choice, proposed speech and delivery by ID. Leave hearing range while the model is replying and check for a cancelled delivery.
9. Share a fact, let the save timer run and restart the map. Check that the fact appears in the same player's JSON and in the next conversation context. Try a different player, damage Kleiner and check that only the attacker's trust drops. Check the 12-event cap and reinstall both packs.
10. Bring a physics prop into view near a visible visitor. Check inspect and invite decisions, the line-of-sight check, the speech throttle and a follow-up to a spontaneous line. Move or remove the prop during generation to test stale-scene rejection.
11. On a map with a navmesh, enable adava_ai_debug and check destinations in a perception event. Match an offered go_ action to a move_to state and a game result. Block the chosen spot before the reply arrives. Confirm that the NPC checks the route again and avoids a blocked goal. Repeat without a navmesh and check for stationary choices.
12. Place two visible physics props near a player. Check that inspect_2 tracks the second object even if the player is closer. Remove that prop during inference to verify stale target rejection.
13. During a walk, type "Please Idle here for NPC test, kleiner." Wait for a stay receipt and watch for at least 15 seconds. Expect no displacement. Try another player's resume request, then release the bot as the original speaker with "Kleiner, resume." Repeat using adava_ai_stop with the worker offline.
14. Ask the bot to stay. Put a couch in front of it and ask "What do you see in front of you, Kleiner?" Replace it with FurnitureWashingMachine001a.mdl and ask "And now?" within 45 seconds. Expect "washing machine" and the current focus model in the composing event. Repeat with laundry_dryer002.mdl and then an empty view. A wall must prevent identification. Swap the object during inference to check that an outdated description is withheld.

## External character and chat regression checks

1. Mount the Kleiner demo and an external player-model pack with a combined profile over 1024 bytes. Verify both IDs with `adava_ai_status`. Spawn both characters with their respective `<id>_spawn` commands.
2. Check idle, walking and following on a navmesh. Watch the feet during turns and when stopping. Check running on a model with a run sequence using an action that requests ACT_RUN.
3. Ask a nearby character for a detailed answer longer than 255 bytes. Check the colored name, final sentence and accented characters. A second player should see only their own replies. Repeat with an autonomous invitation.
4. Ask the character to wait, then ask "What is 6 times 7?" Expect 42 and a talk intent. Change topics, then ask about a prop in front of the NPC. Replace it and ask "And now?" before removing it and asking again.

## Memory regression checks

Run `luajit tests/memory.lua` from the repository root. The test simulates DATA in memory. It checks unique spawns, failed creation, removal, migration backups, trust changes, recall isolation, location limits and character relationships.

In Sandbox, tell Kleiner "My name is Adam." and "Call this place the Lab." while standing next to him. After 13 more messages, remove him, respawn him and ask "What is my name?" Repeat after a map restart. Check that another player cannot recall Adam's private statement. Verify the label only appears as a destination on the original map and that the route still passes the navmesh checks. Give a stay order and discuss a previous visit. Confirm that the NPC stays put. Compare the three character pack JSON files before and after the test.

## Environmental reactions

Run `luajit tests/reactions.lua` from the repository root. In Sandbox, enable `adava_ai_debug 1` and check for the `react` state.

1. Ask a character to stay. Have a second player die in front of them. Check for a turn toward the last visible position and one nearby warning. Repeat behind a solid wall and outside perception range. Only a visible death should produce a death memory.
2. Injure the character, a nearby player and another NPC separately. Check the observer's relationship with the victim. Only the actual attacker should lose trust with the injured character. Try a blocked hit and a burst of damage.
3. Shoot from behind, damage a prop with a blast and ignite a nearby prop. Check the turn direction and warning frequency. Ask what happened. Sound alone cannot identify the shooter. After 20 seconds the event should disappear from recentEvents.
4. Trigger an incident during autonomous movement and while following. Check that the old route is cancelled, follow resumes and a stay order never causes movement. Restart the map to check long-term experiences.

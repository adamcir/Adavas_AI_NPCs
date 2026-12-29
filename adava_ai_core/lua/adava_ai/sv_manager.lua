local npc = AdavaAI.NPC
local instances, actions, behaviors = {}, {}, {}
local active = {}
local limit = CreateConVar("adava_ai_limit", "16", FCVAR_ARCHIVE, "Maximum NPC count", 1, 128)
local debugAI = CreateConVar("adava_ai_debug", "0", FCVAR_REPLICATED, "Show NPC states", 0, 1)

local function register(registry, id, handler)
    if not isstring(id) or not id:match("^[a-z][a-z0-9_]*$") or not isfunction(handler) then
        return nil, "invalid handler or id"
    end
    if registry[id] then return nil, "duplicate handler: " .. id end
    registry[id] = handler
    return true
end

function npc.RegisterBehavior(id, handler)
    return register(behaviors, id, handler)
end

function npc.HasBehavior(id)
    return behaviors[id] ~= nil
end

function npc.RegisterAction(id, handler)
    return register(actions, id, handler)
end

-- Memory and navigation often need just the stable ID, not a deep copy of the active plan.
function npc.GetCharacterID(ent)
    local bot = instances[ent]
    if IsValid(ent) and bot then return bot.id end
end

-- Deliver sensory events to registered bots without copying their active plans.
function npc.ForEachObserver(callback)
    for ent, bot in pairs(instances) do
        if IsValid(ent) and bot.state and ent:Health() > 0 then
            callback(ent, bot.def, bot.memory)
        end
    end
end

function npc.GetInstance(ent)
    local bot = instances[ent]
    if IsValid(ent) and bot then
        return { id = bot.id, state = bot.state, memory = table.Copy(bot.memory) }
    end
end

function npc.Character(ent, ply, topic)
    local bot = instances[ent]
    if not bot or not IsValid(ent) then return end
    local def = bot.def
    local context = {
        recall = AdavaAI.Memory.Recall(bot.id, ply, ent, topic),
        holding = IsValid(bot.memory.hold),
        profile = def.profile, personality = def.personality,
        following = IsValid(bot.memory.leader) and (bot.memory.leader == ply and "you" or "someone else") or "nobody"
    }
    if IsValid(ply) and ply:IsPlayer() then
        context.speaker = ply:Nick()
        context.personal = AdavaAI.Memory.Context(bot.id, ply)
    end
    return context
end

-- Chat may only request actions on the speaker. Never accept model entity IDs or coordinates.
function npc.Request(ent, ply, intent)
    local bot = instances[ent]
    if not bot or not IsValid(ply) or not ply:IsPlayer() or not ply:Alive() then return "I cannot act on that right now." end
    if bot.def.behavior ~= "wander_observe" and intent ~= "talk" then
        return "I cannot do that right now."
    end
    local memory = bot.memory
    if intent == "talk" then return end
    if intent ~= "follow" and intent ~= "stop" and intent ~= "observe" and intent ~= "stay" and
        intent ~= "resume" and intent ~= "inspect" then return "I cannot do that." end
    local owner = memory.leader or memory.hold
    if IsValid(owner) and owner ~= ply then
        return "I am already accompanying someone else."
    end
    if intent == "follow" then
        if not navmesh.IsLoaded() then return "I cannot find a route on this map." end
        memory.leader, memory.hold = ply, nil
    elseif intent == "stay" then
        memory.leader, memory.hold = nil, ply
    elseif intent == "stop" or intent == "resume" then
        memory.leader, memory.hold = nil, nil
    elseif intent == "inspect" then
        local _, _, prop = AdavaAI.Senses.Describe(ent, bot.def.perceptionRadius)
        if not prop then return "I cannot see an object to inspect right now." end
        memory.inspect = prop
    end
    if intent ~= "inspect" then memory.inspect = nil end
    memory.attention = ply
    memory.order = (memory.order or 0) + 1
    memory.decision, memory.nextDecision = nil, nil
end

-- The current leader can always release their followers, even without the worker.
concommand.Add("adava_ai_stop", function(ply)
    if not IsValid(ply) then return end
    for ent, bot in pairs(instances) do
        if bot.memory.leader == ply or bot.memory.hold == ply then
            bot.memory.leader, bot.memory.hold = nil, nil
            bot.memory.order = (bot.memory.order or 0) + 1
            bot.memory.decision, bot.memory.nextDecision = nil, nil
            AdavaAI.Chat.Send(ply, bot.def.name, "I will decide what to do next.")
        end
    end
end)

local function event(name, ent, ...)
    local ok, err = pcall(hook.Run, "AdavaAI" .. name, ent, ...)
    if not ok then ErrorNoHalt(tostring(ent) .. " " .. name .. ": " .. tostring(err) .. "\n") end
end

function npc.Spawn(id, pos, ang, owner)
    local def = npc.GetDefinition(id)
    if not def then return nil, "unknown NPC" end
    if not isvector(pos) or not util.IsInWorld(pos) or not isangle(ang) then
        return nil, "invalid spawn position or angle"
    end
    if owner ~= nil and (not IsValid(owner) or not owner:IsPlayer() or
        not (game.SinglePlayer() or owner:IsAdmin()) or
        hook.Run("PlayerSpawnSENT", owner, "adava_ai_base") == false) then
        return nil, "spawn denied"
    end
    if active[id] then return nil, "Character already active" end
    if table.Count(instances) >= limit:GetInt() then return nil, "NPC limit reached" end
    if not util.IsValidModel(def.model) then return nil, "missing model: " .. def.model end

    active[id] = true
    local ok, ent = pcall(ents.Create, "adava_ai_base")
    if not ok or not IsValid(ent) then
        active[id] = nil
        return nil, "cannot create NextBot"
    end
    active[id] = ent
    local bot = { id = id, def = def, memory = {}, state = "idle" }
    instances[ent] = bot
    ent:CallOnRemove("AdavaCleanup", function(removed)
        instances[removed] = nil
        if active[id] == removed then active[id] = nil end
        if bot.action then event("ActionFinished", removed, bot.action, "cancelled") end
        event("NPCRemoved", removed, id)
    end)
    local spawned, reason = pcall(function()
        ent:SetPos(pos)
        ent:SetAngles(ang)
        ent:SetModel(def.model)
        if owner then ent:SetCreator(owner) end
        ent:Spawn()
        if IsValid(ent) then ent:Activate() end
    end)
    if not spawned or not IsValid(ent) then
        if IsValid(ent) then ent:Remove() end
        if active[id] == ent then active[id] = nil end
        instances[ent] = nil
        return nil, "spawn failed: " .. tostring(reason or "removed")
    end
    ent:SetNWString("AdavaState", "idle")
    event("NPCSpawned", ent, id)
    return ent
end

function npc.Step(ent)
    local bot = instances[ent]
    if not bot then return end
    local ok, action, target = pcall(behaviors[bot.def.behavior], ent, bot.def, bot.memory)
    if not ok or not actions[action] then
        if not bot.warned then
            ErrorNoHalt(tostring(ent) .. " behavior " .. bot.def.behavior .. ": " .. tostring(action) .. "\n")
            bot.warned = true
        end
        action = "idle"
    end
    if bot.state ~= action then
        local old = bot.state
        bot.state = action
        ent:SetNWString("AdavaState", action)
        if debugAI:GetBool() then print("[AdavaAI]", ent, old, action) end
        event("NPCStateChanged", ent, old, action)
    end
    bot.action = action
    event("ActionStarted", ent, action)
    local ran, result = pcall(actions[action], ent, bot.def, bot.memory, target)
    if not IsValid(ent) then return end
    bot.action = nil
    if not ran then
        ErrorNoHalt(tostring(ent) .. " action " .. action .. ": " .. tostring(result) .. "\n")
        bot.memory.recover = true
        coroutine.wait(2)
    end
    event("ActionFinished", ent, action, ran and result or "failed")
end

concommand.Add("adava_ai_status", function(ply)
    local msg = "AdavaAI v1 | " .. AdavaAI.Decisions.Status() .. " | NPC: " .. table.Count(instances) ..
        " | types: " .. table.concat(table.GetKeys(npc.ListDefinitions()), ", ") ..
        " | nav: " .. navmesh.GetNavAreaCount() .. " | " .. jit.arch
    if IsValid(ply) then ply:PrintMessage(HUD_PRINTCONSOLE, msg) else print(msg) end
end)

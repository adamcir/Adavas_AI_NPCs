local npc = AdavaAI.NPC
local instances, actions, behaviors = {}, {}, {}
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

function npc.GetInstance(ent)
    local bot = instances[ent]
    if IsValid(ent) and bot then
        return { id = bot.id, state = bot.state, memory = table.Copy(bot.memory) }
    end
end

function npc.Character(ent, ply)
    local bot = instances[ent]
    if not bot or not IsValid(ent) then return end
    local def = bot.def
    local context = {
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
    if not bot or not IsValid(ply) or not ply:IsPlayer() or not ply:Alive() then return end
    if bot.def.behavior ~= "wander_observe" and intent ~= "talk" then
        return "I cannot do that right now."
    end
    local memory = bot.memory
    if intent ~= "follow" and intent ~= "stop" and intent ~= "observe" then return end
    if IsValid(memory.leader) and memory.leader ~= ply then
        return "I am already accompanying someone else."
    end
    if intent == "follow" then
        if not navmesh.IsLoaded() then return "I cannot find a route on this map." end
        memory.leader = ply
    elseif intent == "stop" then
        memory.leader = nil
    end
    memory.attention = ply
    memory.decision = nil
end

-- The current leader can always release their followers, even without the worker.
concommand.Add("adava_ai_stop", function(ply)
    if not IsValid(ply) then return end
    for ent, bot in pairs(instances) do
        if bot.memory.leader == ply then
            bot.memory.leader = nil
            bot.memory.decision = nil
            ply:ChatPrint(bot.def.name .. ": I will stop here.")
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
    if table.Count(instances) >= limit:GetInt() then return nil, "NPC limit reached" end
    if not util.IsValidModel(def.model) then return nil, "missing model: " .. def.model end

    local ent = ents.Create("adava_ai_base")
    if not IsValid(ent) then return nil, "cannot create NextBot" end
    local bot = { id = id, def = def, memory = {}, state = "idle" }
    instances[ent] = bot
    ent:CallOnRemove("AdavaCleanup", function(removed)
        instances[removed] = nil
        if bot.action then event("ActionFinished", removed, bot.action, "cancelled") end
        event("NPCRemoved", removed, id)
    end)
    ent:SetPos(pos)
    ent:SetAngles(ang)
    ent:SetModel(def.model)
    if owner then ent:SetCreator(owner) end
    ent:Spawn()
    if not IsValid(ent) then return nil, "spawn failed" end
    ent:Activate()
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

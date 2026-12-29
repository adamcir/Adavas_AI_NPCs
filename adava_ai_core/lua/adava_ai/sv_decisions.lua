-- Local mailbox. Keep the game thread independent of DLLs and model latency.
local enabled = CreateConVar("adava_ai_enabled", "1", FCVAR_ARCHIVE, "Use local Ollama decisions", 0, 1)
local request = "adava_ai/request.json"
local response = "adava_ai/response.json"
local allowed = { idle = true, look_around = true, observe = true, invite = true }
local pending, retryAt, serial = nil, 0, 0
local status = "waiting for NPC"
local decisions = {}
AdavaAI.Decisions = decisions
local chat = AdavaAI.Chat

function decisions.Status()
    return enabled:GetBool() and ("AI: " .. status) or "offline"
end

local function report(id, outcome, delivered)
    if not id then return end
    file.Write("adava_ai/result.json", util.TableToJSON({
        request_id = id, outcome = outcome, delivered = delivered
    }))
end

function decisions.Complete(plan, outcome)
    if plan.request then report(plan.request, plan.id .. ": " .. outcome) end
end

local function finish(message, delay)
    if pending.chat or message:find("timeout") or message:find("cancelled") then
        report(pending.id, message, pending.delivery)
    end
    pending = nil
    status = message
    retryAt = RealTime() + delay
    file.Delete(request)
    file.Delete(response)
end

local function send(job, scene)
    serial = serial + 1
    local id = os.time() .. "_" .. math.floor(SysTime() * 1000) .. "_" .. serial
    local data = util.TableToJSON({
        protocol_version = 1, request_id = id, timestamp = os.time(), payload = scene
    })
    if not data or #data > AdavaAI.MaxRequestBytes then
        status = "scene exceeds the mailbox limit"
        retryAt = RealTime() + 1
        return
    end
    file.CreateDir("adava_ai")
    job.id = id
    job.deadline = RealTime() + 20
    pending = job
    status = job.chat and "listening to chat" or "waiting for bridge"
    file.Write(request, data)
end

timer.Create("AdavaAI.Decisions", 0.25, 0, function()
    if not enabled:GetBool() then
        chat.Clear()
        if pending then finish("cancelled", 0) end
        return
    end
    if not pending and RealTime() >= retryAt then
        local job, scene = chat.Next()
        if job then send(job, scene) end
        return
    end
    if not pending then return end
    if not IsValid(pending.ent) then return finish("cancelled", 0) end
    if RealTime() >= pending.deadline then return finish("bridge timeout, offline", 10) end
    local size = file.Size(response, "DATA")
    if size < 1 then return end
    if size > 64 * 1024 then return finish("oversized reply", 10) end
    local reply = util.JSONToTable(file.Read(response, "DATA") or "", true, true)
    file.Delete(response)
    if not istable(reply) or reply.protocol_version ~= 1 or reply.request_id ~= pending.id then return end
    local choice = reply.payload
    if pending.chat then
        local result = chat.Receive(pending, choice)
        if not result then return finish("invalid chat reply or Ollama unavailable", 5) end
        return finish("chat: " .. result, 0)
    end
    if pending.order ~= pending.memory.order or pending.memory.hold then
        return finish("cancelled by player order", 0)
    end
    local route = istable(choice) and isstring(choice.action) and pending.routes[choice.action]
    local item = istable(choice) and isstring(choice.action) and pending.items[choice.action]
    if not istable(choice) or not isstring(choice.action) or (not allowed[choice.action] and not route and not item) then
        return finish("invalid decision or Ollama unavailable, offline", 10)
    end
    local memory = pending.memory
    memory.decision = {
        action = choice.action, speech = choice.speech, target = pending.target, object = pending.object, id = pending.id,
        expires = RealTime() + 6, discovery = pending.discovery, route = route, item = item
    }
    memory.nextDecision = RealTime() + 5
    finish("last decision: " .. choice.action, 0.5)
end)

function decisions.Choose(ent, def, memory, visitor, prop, scene, objects)
    local target = visitor or prop
    local choice = memory.decision
    memory.decision = nil
    if not enabled:GetBool() then return end
    local now = RealTime()
    if choice and (now >= choice.expires or (choice.route and not AdavaAI.Routes.Current(choice.route, visitor, objects))
        or (choice.item and (not IsValid(choice.item) or not table.HasValue(objects, choice.item)))
        or (not choice.route and not choice.item and choice.action ~= "idle" and choice.action ~= "look_around"
            and (choice.target ~= target or choice.object ~= prop))) then
        report(choice.id, "scene changed or expired")
        memory.nextDecision = nil
        choice = nil
    end
    if choice then
        memory.previousChoice = choice.action
        if GetConVar("adava_ai_debug"):GetBool() then print("[AdavaAI] Ollama", ent, choice.action) end
        if choice.route then
            local plan = choice.route
            plan.request = choice.id
            return "move_to", plan
        end
        local speech = choice.speech
        if choice.action == "invite" and (not visitor or memory.leader or ent:GetRangeTo(visitor) < 120
            or (prop and scene.object.onFire)) then
            report(choice.id, "invitation cancelled")
            return
        end
        local delivered
        if visitor ~= choice.target then speech = nil end
        if visitor and now >= (memory.nextSpeech or 0) and speech ~= memory.lastSpeech and
            chat.Initiate(ent, visitor, def.name, speech) then
            memory.nextSpeech = now + 30
            memory.lastSpeech = speech
            if choice.discovery then memory.lastDiscovery = prop end
            delivered = { recipient = visitor:Nick(), character = def.name, speech = speech }
            local bot = AdavaAI.NPC.GetInstance(ent)
            if bot then AdavaAI.Memory.Notice(bot.id, visitor, speech, choice.action, choice.item or prop) end
        end
        report(choice.id, choice.action, delivered)
        if choice.action == "invite" then return "observe" end
        if choice.item then return "inspect", choice.item end
        if choice.action ~= "observe" or IsValid(target) then return choice.action end
    end
    -- Never start an unrelated offline walk while the worker is choosing.
    if now < retryAt then return end
    if pending or chat.Waiting() or now < (memory.nextDecision or 0) then return "idle" end
    scene.name = def.name
    scene.character = AdavaAI.NPC.Character(ent, visitor)
    local personal = scene.character.personal
    local trust = personal and personal.relationship.trust or 0
    scene.current = ent:GetNWString("AdavaState")
    scene.previous = memory.previousChoice
    scene.target = visitor and "player" or (prop and "prop" or "none")
    local urgent = now < (memory.emergencyUntil or 0)
    scene.canInvite = visitor and not urgent and trust > -15 and not memory.leader and not chat.InConversation(visitor)
        and now >= (memory.nextSpeech or 0) and scene.player.distance >= (trust >= 20 and 120 or 150) or false
    if scene.canInvite and prop and memory.lastDiscovery ~= prop and not scene.object.onFire then
        scene.discovery = true
    end
    scene.emergency = urgent
    scene.lastSpeech = memory.lastSpeech
    scene.lastOutcome = memory.lastOutcome
    scene.navigation = navmesh.IsLoaded()
    local items = {}
    for index, object in ipairs(objects) do
        items[index == 1 and "inspect" or ("inspect_" .. index)] = object
    end
    local routes = AdavaAI.Routes.Offer(ent, def, memory, visitor, prop, scene, objects)
    send({ ent = ent, memory = memory, target = target, object = prop, discovery = scene.discovery,
        routes = routes, items = items, order = memory.order }, scene)
    return "idle"
end

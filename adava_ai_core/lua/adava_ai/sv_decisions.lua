-- Local mailbox. Keep the game thread independent of DLLs and model latency.
local enabled = CreateConVar("adava_ai_enabled", "1", FCVAR_ARCHIVE, "Use local Ollama decisions", 0, 1)
local request = "adava_ai/request.json"
local response = "adava_ai/response.json"
local allowed = { idle = true, look_around = true, wander = true, observe = true }
local pending, retryAt, serial = nil, 0, 0
local status = "waiting for NPC"
local decisions = {}
AdavaAI.Decisions = decisions
local chat = AdavaAI.Chat

function decisions.Status()
    return enabled:GetBool() and ("AI: " .. status) or "offline"
end

local function finish(message, delay)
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
    if not data or #data > 4096 then return end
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
    if size > 2048 then return finish("oversized reply", 10) end
    local reply = util.JSONToTable(file.Read(response, "DATA") or "", true, true)
    file.Delete(response)
    if not istable(reply) or reply.protocol_version ~= 1 or reply.request_id ~= pending.id then return end
    local choice = reply.payload
    if pending.chat then
        local result = chat.Receive(pending, choice)
        if not result then return finish("invalid chat reply or Ollama unavailable", 5) end
        return finish("chat: " .. result, 0)
    end
    if not istable(choice) or not allowed[choice.action] then
        return finish("invalid decision or Ollama unavailable, offline", 10)
    end
    local memory = pending.memory
    memory.decision = {
        action = choice.action, speech = choice.speech, target = pending.target,
        expires = RealTime() + 6
    }
    memory.nextDecision = RealTime() + 5
    finish("last decision: " .. choice.action, 0.5)
end)

function decisions.Choose(ent, def, memory, target)
    local choice = memory.decision
    memory.decision = nil
    if not enabled:GetBool() then return end
    local now = RealTime()
    if choice and now < choice.expires and choice.target == target then
        memory.previousChoice = choice.action
        if GetConVar("adava_ai_debug"):GetBool() then print("[AdavaAI] Ollama", ent, choice.action) end
        local speech = choice.speech
        if IsValid(target) and target:IsPlayer() and not chat.InConversation(target) and now >= (memory.nextSpeech or 0) and
            isstring(speech) and #speech <= 140 and speech:match("^[ -~]+$") and speech:match("%a") then
            target:ChatPrint(def.name .. ": " .. speech)
            memory.nextSpeech = now + 18
        end
        if choice.action ~= "observe" or IsValid(target) then return choice.action end
    end
    if pending or chat.Waiting() or now < retryAt or now < (memory.nextDecision or 0) then return end
    local scene = {
        name = def.name, personality = def.personality,
        current = ent:GetNWString("AdavaState"), previous = memory.previousChoice,
        target = IsValid(target) and (target:IsPlayer() and "player" or "prop") or "none"
    }
    if IsValid(target) then scene.distance = math.floor(ent:GetRangeTo(target)) end
    send({ ent = ent, memory = memory, target = target }, scene)
end

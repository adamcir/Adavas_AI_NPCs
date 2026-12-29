util.AddNetworkString("AdavaAI_ChatMessage")

local chat = {}
AdavaAI.Chat = chat

local function validSpeech(speech)
    if not isstring(speech) or #speech > 16384 or speech:find("%c") or not speech:find("%S") then return false end
    local length = utf8.len(speech)
    return length and length <= 4096
end

function chat.Send(ply, name, speech)
    if not IsValid(ply) then return end

    net.Start("AdavaAI_ChatMessage")
    net.WriteString(name)
    net.WriteString(speech)
    net.Send(ply)
end

local radius = CreateConVar("adava_ai_hearing", "650", FCVAR_ARCHIVE, "Public chat hearing radius (0 disables chat)", 0, 4096)
local listeners, speakers, queue = {}, {}, {}

hook.Add("AdavaAINPCSpawned", "AdavaAI.Listener", function(ent, id)
    listeners[ent] = AdavaAI.NPC.GetDefinition(id).name
end)

hook.Add("AdavaAINPCRemoved", "AdavaAI.Listener", function(ent)
    listeners[ent] = nil
end)

hook.Add("PlayerDisconnected", "AdavaAI.Chat", function(ply)
    speakers[ply] = nil
end)

local function nearby(ply, ent, includeDead)
    local range = radius:GetInt()
    return range > 0 and IsValid(ply) and (includeDead or ply:Alive()) and IsValid(ent) and
        ply:GetPos():DistToSqr(ent:GetPos()) <= range * range
end

-- Keep the original public message intact. No prefix, name filter or aim check.
hook.Add("PlayerSay", "AdavaAI.Chat", function(ply, text, teamOnly)
    if teamOnly or not IsValid(ply) or not ply:Alive() or ply:IsBot() or not GetConVar("adava_ai_enabled"):GetBool() then return end
    text = text:Trim()
    if text == "" or #text > 512 or text:match("^[!/]") or #queue >= 8 then return end
    local now = RealTime()
    local speaker = speakers[ply] or {}
    if now < (speaker.nextLine or 0) then return end
    local candidates, distances = {}, {}
    for ent, name in pairs(listeners) do
        if nearby(ply, ent) then
            local distance = ply:GetPos():DistToSqr(ent:GetPos())
            if not distances[name] or distance < distances[name] then
                candidates[name], distances[name] = ent, distance
            end
        end
    end
    if not next(candidates) then return end
    speakers[ply] = speaker
    speaker.nextLine = now + 0.6
    speaker.quietUntil = now + 25
    table.insert(queue, {
        chat = true, ent = ply, text = text, candidates = candidates, expires = now + 20
    })
end)

function chat.Clear()
    queue, speakers = {}, {}
end

timer.Create("AdavaAI.ChatExpiry", 5, 0, function()
    for ply, speaker in pairs(speakers) do
        if not IsValid(ply) or RealTime() >= speaker.quietUntil then speakers[ply] = nil end
    end
end)

function chat.Waiting()
    return #queue > 0
end

function chat.InConversation(ply)
    return speakers[ply] and RealTime() < speakers[ply].quietUntil
end

function chat.Next()
    while #queue > 0 do
        local job = table.remove(queue, 1)
        local speaker = speakers[job.ent]
        if speaker and RealTime() < job.expires then
            local names = {}
            for name, ent in pairs(job.candidates) do
                if nearby(job.ent, ent) and #name <= 96 then names[#names + 1] = name end
            end
            if #names > 0 then
                table.sort(names, function(a, b)
                    local pos = job.ent:GetPos()
                    return pos:DistToSqr(job.candidates[a]:GetPos()) < pos:DistToSqr(job.candidates[b]:GetPos())
                end)
                while #names > 8 do table.remove(names) end
                job.offered = {}
                for _, name in ipairs(names) do job.offered[name] = job.candidates[name] end
                local scene = { kind = "chat", listeners = names, message = job.text, speaker = job.ent:Nick(), characters = {} }
                for _, name in ipairs(names) do
                    local bot = job.offered[name]
                    local context = AdavaAI.NPC.Character(bot, job.ent, job.text)
                    context.environment = AdavaAI.Senses.Describe(bot, nil, job.ent)
                    context.navigation = navmesh.IsLoaded()
                    scene.characters[name] = context
                end
                if speaker.last and RealTime() < speaker.untilTime and
                    job.offered[speaker.last.character] == speaker.bot and nearby(job.ent, speaker.bot) then
                    scene.recent = speaker.last
                end
                return job, scene
            end
        end
    end
end

function chat.Receive(job, choice)
    local ply = job.ent
    local speaker = speakers[ply]
    if not speaker or RealTime() >= job.expires then return "expired" end
    if not istable(job.offered) then return "no listeners" end
    if not istable(choice) then return end
    if choice.action == "ignore" then
        speaker.last = nil
        return "ignored"
    end
    if choice.action ~= "reply" or not isstring(choice.recipient) then return end
    local ent = job.offered[choice.recipient]
    if not IsValid(ent) or not nearby(ply, ent) then return "out of range" end
    local speech = choice.speech
    -- The speaker can swap a prop while the address classifier is running.
    if choice.sight == true then
        local scene = AdavaAI.Senses.Describe(ent)
        local model = scene.focus and scene.focus.model or ""
        if model ~= choice.seenModel then
            speech = "The view just changed. Could you ask me again?"
        end
    end

    if not validSpeech(speech) then return end
    local intent = choice.intent or "talk"
    if intent ~= "talk" and intent ~= "follow" and intent ~= "stop" and intent ~= "observe"
        and intent ~= "stay" and intent ~= "resume" and intent ~= "inspect" then return end
    local refusal = AdavaAI.NPC.Request(ent, ply, intent)
    if refusal then speech, intent = refusal, "talk" end
    job.delivery = { recipient = choice.recipient, speech = speech, intent = intent }
    local instance = AdavaAI.NPC.GetInstance(ent)
    if not instance then return "removed" end
    AdavaAI.Memory.Remember(instance.id, ply, job.text, speech, intent, choice.memories, ent)
    speaker.last = { character = choice.recipient, player = job.text, reply = speech, sight = choice.sight == true }
    speaker.bot = ent
    speaker.untilTime = RealTime() + 45
    speaker.quietUntil = speaker.untilTime
    chat.Send(ply, choice.recipient, speech)
    return "replied: " .. intent
end

-- Emergency warnings are audible to nearby witnesses, including a player who just died.
-- Do not steal a conversation or turn a warning into a second player chat message.
function chat.WarnNearby(ent, name, speech)
    if not validSpeech(speech) then return false end
    local sent = false
    for _, ply in ipairs(player.GetHumans()) do
        if nearby(ply, ent, true) then
            chat.Send(ply, name, speech)
            sent = true
        end
    end
    return sent
end

-- A spontaneous line opens the same short follow-up window as a direct reply.
function chat.Initiate(ent, ply, name, speech)
    if not validSpeech(speech) then return false end
    if not IsValid(ply) or not ply:Alive() or not nearby(ply, ent) or chat.InConversation(ply) or chat.Waiting() then return false end
    local now = RealTime()
    speakers[ply] = {
        bot = ent, untilTime = now + 30, quietUntil = now + 30,
        last = { character = name, player = "", reply = speech }
    }
    chat.Send(ply, name, speech)
    return true
end

-- Physical reactions run on the game thread even when the language worker is busy.
local reactions = {}
AdavaAI.Reactions = reactions
local npc = AdavaAI.NPC
local senses = AdavaAI.Senses
local records = setmetatable({}, { __mode = "k" })
local nextWarning = 0

local events = {
    player_death = { priority = 6, duration = 2.5, line = "Someone just died! Is everyone else safe?" },
    npc_death = { priority = 5, duration = 2, line = "Someone went down. Be careful!" },
    hurt = { priority = 5, duration = 1, line = "Ow! That hurt!" },
    explosion = { priority = 4, duration = 1.5, line = "I heard a blast nearby. Take cover!" },
    fire = { priority = 4, duration = 1, line = "Watch out, that's on fire!" },
    witnessed_injury = { priority = 3, duration = 1.3, line = "Someone's hurt! Are you all right?" },
    gunfire = { priority = 1, duration = 0.6 }
}

local function notice(ent, memory, kind, point, subject, actor)
    local now, rule = CurTime(), events[kind]
    local state = records[ent] or { recent = {}, cooldown = {} }
    records[ent] = state
    if now < (state.cooldown[kind] or 0) then return end
    state.cooldown[kind] = now + (kind == "fire" and 30 or 4)
    local current = memory.alert

    local observation = { kind = kind, subject = subject, time = now }
    if IsValid(actor) and actor:IsPlayer() then observation.player = actor end
    table.insert(state.recent, 1, observation)
    state.recent[4] = nil
    if kind ~= "hurt" and kind ~= "gunfire" then
        -- Damage to self already updates trust in sv_memory. Witnessing never assigns blame.
        AdavaAI.Memory.RecordEvent(ent, kind, actor, subject)
    end
    if current and current.expires > now and current.priority > rule.priority then return end
    if now < (state.nextTurn or 0) and rule.priority <= state.priority then return end
    state.nextTurn, state.priority = now + 2, rule.priority
    memory.alert = { kind = kind, priority = rule.priority, point = point, duration = rule.duration,
        expires = now + 3, subject = subject }
    memory.decision, memory.nextDecision = nil, nil
    if rule.priority >= 3 then memory.emergencyUntil = RealTime() + 12 end
    memory.order = (memory.order or 0) + 1
end

function reactions.Recent(ent, speaker)
    local state = records[ent]
    if not state then return end
    local result = {}
    for _, item in ipairs(state.recent) do
        local age = CurTime() - item.time
        if age <= 20 then
            local event = { kind = item.kind, subject = item.subject, secondsAgo = math.floor(age) }
            -- Bind only to the requesting player. No entity references or player IDs reach the model.
            if IsValid(speaker) and item.player == speaker then event.subject = "you" end
            result[#result + 1] = event
        end
    end
    if #result > 0 then return result end
end

function reactions.Take(ent, def, memory)
    local alert = memory.alert
    memory.alert = nil
    if not alert or CurTime() >= alert.expires then return end
    if GetConVar("adava_ai_debug"):GetBool() then
        print("[AdavaAI]", ent, "react", alert.kind, alert.subject or "")
    end
    local rule = events[alert.kind]
    local state = records[ent]
    if not state then return end
    local now = CurTime()
    if rule.line and now >= nextWarning and now >= (state.nextWarning or 0)
        and GetConVar("adava_ai_enabled"):GetBool() and not AdavaAI.Chat.Waiting() then
        local line = rule.line
        if alert.kind == "witnessed_injury" and alert.subject ~= "player" then
            line = "I just saw someone get hurt!"
        end
        if AdavaAI.Chat.WarnNearby(ent, def.name, line) then
            state.nextWarning = now + 12
            nextWarning = now + 2
            memory.nextSpeech = math.max(memory.nextSpeech or 0, RealTime() + 15)
            memory.lastSpeech = line
        end
    end
    return alert
end

local function witness(victim, kind, subject)
    if not IsValid(victim) then return end
    local point = victim:WorldSpaceCenter()
    npc.ForEachObserver(function(ent, def, memory)
        local dying = kind == "player_death" or kind == "npc_death"
        if ent ~= victim and senses.Visible(ent, victim, def.perceptionRadius, dying) then
            local actor = (victim:IsPlayer() or npc.GetCharacterID(victim)) and victim or nil
            notice(ent, memory, kind, point, subject, actor)
        end
    end)
end

hook.Add("PlayerDeath", "AdavaAI.WitnessDeath", function(ply)
    witness(ply, "player_death", "player")
end)

hook.Add("OnNPCKilled", "AdavaAI.WitnessDeath", function(victim)
    witness(victim, "npc_death", "NPC")
end)

-- Sound gives a direction, never a shooter's identity or a confirmed casualty.
local function hear(point, kind)
    npc.ForEachObserver(function(ent, def, memory)
        local state = records[ent]
        if state and (state.cooldown[kind] or 0) > CurTime() then return end
        local range = math.min(def.perceptionRadius, 600)
        if ent:GetPos():DistToSqr(point) <= range^2 then
            notice(ent, memory, kind, point)
        end
    end)
end

hook.Add("EntityFireBullets", "AdavaAI.HearShots", function(shooter, bullet)
    if isvector(bullet.Src) then hear(bullet.Src, "gunfire") end
end)

hook.Add("PostEntityTakeDamage", "AdavaAI.NoticeDamage", function(victim, info, taken)
    if not taken or not IsValid(victim) or info:GetDamage() <= 0 then return end
    local own = npc.GetCharacterID(victim)
    if info:IsExplosionDamage() then
        local point = info:GetDamagePosition()
        hear(point:LengthSqr() == 0 and victim:GetPos() or point, "explosion")
    end
    if victim:Health() <= 0 then
        if own then witness(victim, "npc_death", "NPC") end
        return
    end
    if own then
        local attacker = info:GetAttacker()
        npc.ForEachObserver(function(ent, def, memory)
            if ent ~= victim then return end
            local point = victim:GetPos() - victim:GetForward() * 80
            if IsValid(attacker) and attacker ~= victim and not attacker:IsWorld()
                and senses.Visible(ent, attacker, def.perceptionRadius) then
                point = attacker:GetPos()
            end
            notice(ent, memory, "hurt", point)
        end)
    end
    if victim:IsPlayer() or own or victim:IsNPC() or victim:IsNextBot() then
        witness(victim, "witnessed_injury", victim:IsPlayer() and "player" or "NPC")
    end
end)

-- Poll only for nearby fires. No map-wide prop scan or per-frame timer.
timer.Create("AdavaAI.FireWatch", 2, 0, function()
    npc.ForEachObserver(function(ent, def, memory)
        local state = records[ent]
        if state and (state.cooldown.fire or 0) > CurTime() then return end
        for _, item in ipairs(ents.FindInSphere(ent:GetPos(), math.min(def.perceptionRadius, 380))) do
            if item ~= ent and IsValid(item) and item:IsOnFire() and senses.Visible(ent, item, def.perceptionRadius) then
                notice(ent, memory, "fire", item:WorldSpaceCenter(), "visible fire")
                break
            end
        end
    end)
end)

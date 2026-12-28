-- Loose character packs contain only static JSON. The core owns spawn policy.
local npc = AdavaAI.NPC

local function loadJSON(folder, name)
    local path = folder .. "/" .. name .. ".json"
    local raw = file.Read(path, "GAME")
    -- Bound each loose JSON file before disabling the parser's key count limit.
    local data = raw and #raw <= 256 * 1024 and util.JSONToTable(raw, true, true)
    if not istable(data) then error("Missing or invalid character file: " .. path) end
    return data
end

local function register(id, folder)
    local def = loadJSON(folder, "identity")
    local personality = loadJSON(folder, "personality")
    local background = loadJSON(folder, "background")
    def.personality = personality.traits
    def.profile = {
        role = def.role, voice = personality.voice, biography = background.biography,
        interests = background.interests, goals = background.goals
    }
    if not isstring(def.role)
        or not isstring(personality.voice)
        or not isstring(background.biography)
        or not istable(def.personality)
        or not istable(background.interests)
        or not istable(background.goals) then
        error("Invalid character profile: " .. id)
    end
    local ok, err = npc.Register(id, def)
    if not ok then error(err) end

    concommand.Add(id .. "_spawn", function(ply)
        if not IsValid(ply) or not ply:Alive() then return end
        if not game.SinglePlayer() and not ply:IsAdmin() then
            ply:ChatPrint("AdavaAI: Only admins can spawn " .. def.name .. ".")
            return
        end
        local trace = ply:GetEyeTrace()
        if not trace.Hit or trace.HitSky or trace.HitNormal.z < 0.7 or
            ply:GetPos():DistToSqr(trace.HitPos) > 1024 * 1024 then
            ply:ChatPrint("AdavaAI: Aim at flat ground nearby.")
            return
        end
        local pos = trace.HitPos + Vector(0, 0, 2)
        local hull = util.TraceHull({
            start = pos, endpos = pos, mins = Vector(-16, -16, 0), maxs = Vector(16, 16, 74)
        })
        if hull.Hit or hull.StartSolid then
            ply:ChatPrint("AdavaAI: " .. def.name .. " needs more room here.")
            return
        end
        local ent, reason = npc.Spawn(id, pos, Angle(0, ply:EyeAngles().y + 180, 0), ply)
        if not IsValid(ent) then
            ply:ChatPrint("AdavaAI: " .. reason)
            return
        end
        undo.Create(def.name)
        undo.AddEntity(ent)
        undo.SetPlayer(ply)
        undo.Finish()
        hook.Run("PlayerSpawnedSENT", ply, ent)
    end)
end

local function discover(root)
    local _, ids = file.Find(root .. "/*", "GAME")
    for _, id in ipairs(ids or {}) do
        if id:match("^[a-z][a-z0-9_]*$") and not npc.GetDefinition(id) then
            local ok, err = pcall(register, id, root .. "/" .. id)
            if not ok then ErrorNoHalt("[AdavaAI] " .. tostring(err) .. "\n") end
        end
    end
end

discover("adava_ai/characters")
-- Some loose-addon mounts only expose standard game directories.
local _, packs = file.Find("addons/adava_ai_*", "GAME")
for _, pack in ipairs(packs or {}) do
    discover("addons/" .. pack .. "/adava_ai/characters")
end

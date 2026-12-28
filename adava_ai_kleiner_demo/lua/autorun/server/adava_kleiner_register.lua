local id = "adava_kleiner"

local function register()
    if not AdavaAI or not AdavaAI.Ready then return end
    hook.Remove("AdavaAIReady", id)
    local npc = AdavaAI.NPC
    local ok, err = npc.Register(id, {
        name = "Dr. Kleiner",
        model = "models/kleiner.mdl",
        personality = { curiosity = 0.8, friendliness = 0.9, caution = 0.6 },
        behavior = "wander_observe",
        walkSpeed = 100,
        perceptionRadius = 650
    })
    if not ok then
        if not npc.GetDefinition(id) then ErrorNoHalt("[AdavaAI] " .. err .. "\n") end
        return
    end

    concommand.Add("adava_kleiner_spawn", function(ply)
        if not IsValid(ply) or not ply:Alive() then return end
        if not game.SinglePlayer() and not ply:IsAdmin() then
            ply:ChatPrint("AdavaAI: Only admins can spawn Dr. Kleiner.")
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
            ply:ChatPrint("AdavaAI: Dr. Kleiner needs more room here.")
            return
        end
        local ent, reason = npc.Spawn(id, pos, Angle(0, ply:EyeAngles().y + 180, 0), ply)
        if not IsValid(ent) then
            ply:ChatPrint("AdavaAI: " .. reason)
            return
        end
        undo.Create("Dr. Kleiner")
        undo.AddEntity(ent)
        undo.SetPlayer(ply)
        undo.Finish()
        hook.Run("PlayerSpawnedSENT", ply, ent)
    end)
end

if AdavaAI and AdavaAI.Ready then
    register()
else
    hook.Add("AdavaAIReady", id, register)
    hook.Add("Initialize", id, function()
        if not AdavaAI or not AdavaAI.Ready then
            ErrorNoHalt("[AdavaAI] Dr. Kleiner requires the adava_ai_core addon.\n")
        end
    end)
end

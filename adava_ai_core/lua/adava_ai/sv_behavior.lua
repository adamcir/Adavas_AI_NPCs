local npc = AdavaAI.NPC
local warned = false

local function visible(ent, target, radius)
    if not IsValid(target) or (target:IsPlayer() and not target:Alive()) then return false end
    local offset = target:WorldSpaceCenter() - ent:EyePos()
    if offset:LengthSqr() > radius * radius or ent:GetForward():Dot(offset:GetNormalized()) < 0.25 then
        return false
    end
    local trace = util.TraceLine({
        start = ent:EyePos(), endpos = target:WorldSpaceCenter(), filter = ent
    })
    return trace.Entity == target or not trace.Hit
end

local function perceive(ent, radius)
    local nearest, distance
    local pos = ent:GetPos()
    for _, target in ipairs(player.GetAll()) do
        local d = pos:DistToSqr(target:GetPos())
        if (not distance or d < distance) and visible(ent, target, radius) then
            nearest, distance = target, d
        end
    end
    if nearest then return nearest end
    for _, target in ipairs(ents.FindInSphere(pos, math.min(radius, 180))) do
        if target:GetClass() == "prop_physics" and visible(ent, target, radius) then
            return target
        end
    end
end

npc.RegisterBehavior("wander_observe", function(ent, def, memory)
    if memory.recover then
        memory.recover = nil
        return "recover_path"
    end
    if not navmesh.IsLoaded() then
        if not warned then
            print("[AdavaAI] Missing navmesh, movement disabled on this map.")
            warned = true
        end
        return "idle"
    end
    local canObserve = CurTime() >= (memory.nextObservation or 0)
    local target
    if canObserve or (memory.decision and memory.decision.target) then
        target = perceive(ent, def.perceptionRadius)
    end
    local choice = AdavaAI.Decisions.Choose(ent, def, memory, target)
    if choice and choice ~= "observe" then return choice end
    if target and canObserve then
        memory.nextObservation = CurTime() + def.cooldown + 2
        memory.lastSeen = target:GetPos()
        return "observe", target
    end
    memory.phase = ((memory.phase or 0) % 3) + 1
    return ({ "idle", "look_around", "wander" })[memory.phase]
end)

local function animate(ent, activity)
    if ent:SelectWeightedSequence(activity) < 0 then activity = ACT_IDLE end
    ent:StartActivity(activity)
end

npc.RegisterAction("idle", function(ent)
    animate(ent, ACT_IDLE)
    coroutine.wait(math.Rand(1, 2))
    return "success"
end)

local function face(ent, pos, duration, target, radius)
    animate(ent, ACT_IDLE)
    local deadline = CurTime() + duration
    local nextCheck = CurTime()
    while CurTime() < deadline do
        if target and CurTime() >= nextCheck then
            if not visible(ent, target, radius) then return "cancelled" end
            pos = target:GetPos()
            nextCheck = CurTime() + 0.25
        end
        ent.loco:FaceTowards(pos)
        coroutine.yield()
    end
    return "success"
end

npc.RegisterAction("look_around", function(ent)
    local direction = Angle(0, ent:GetAngles().y + math.random(-115, 115), 0)
    return face(ent, ent:GetPos() + direction:Forward() * 100, 1)
end)

npc.RegisterAction("observe", function(ent, def, memory, target)
    return face(ent, nil, 1 + (def.personality.curiosity or 0.5), target, def.perceptionRadius)
end)

npc.RegisterAction("recover_path", function(ent, def)
    ent.loco:ClearStuck()
    animate(ent, ACT_IDLE)
    coroutine.wait(def.cooldown)
    return "success"
end)

local function failed(ent, memory)
    memory.recover = true
    animate(ent, ACT_IDLE)
    return "failed"
end

npc.RegisterAction("wander", function(ent, def, memory)
    local direction = Angle(0, math.random(0, 359), 0):Forward()
    local goal = ent:GetPos() + direction * math.Rand(0.35, 1) * def.wanderRadius
    local area = navmesh.GetNearestNavArea(goal, false, 128, true, true)
    if not IsValid(area) or area:IsUnderwater() then return failed(ent, memory) end
    goal = area:GetClosestPointOnArea(goal)
    local path = Path("Follow")
    path:SetMinLookAheadDistance(80)
    path:SetGoalTolerance(24)
    path:Compute(ent, goal)
    if not path:IsValid() or path:GetLength() > def.wanderRadius * 2 then
        return failed(ent, memory)
    end
    ent.loco:SetDesiredSpeed(def.walkSpeed)
    animate(ent, ACT_WALK)
    local deadline = CurTime() + math.min(10, path:GetLength() / def.walkSpeed + 3)
    while path:IsValid() do
        if ent.loco:IsStuck() or CurTime() > deadline then
            path:Invalidate()
            return failed(ent, memory)
        end
        path:Update(ent)
        coroutine.yield()
    end
    if ent:GetRangeTo(goal) > 48 then return failed(ent, memory) end
    animate(ent, ACT_IDLE)
    return "success"
end)

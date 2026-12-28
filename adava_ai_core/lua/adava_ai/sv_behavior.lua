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

local senses = {}
AdavaAI.Senses = senses

local function scan(ent, radius)
    local visitor, prop, playerDist, propDist
    local pos = ent:GetPos()
    for _, target in ipairs(player.GetHumans()) do
        local d = pos:DistToSqr(target:GetPos())
        if (not playerDist or d < playerDist) and visible(ent, target, radius) then
            visitor, playerDist = target, d
        end
    end
    -- Limit traces even on prop-heavy sandbox maps.
    local checked = 0
    local range = math.min(radius, 420)
    for _, target in ipairs(ents.FindInSphere(pos, range)) do
        if target:GetClass() == "prop_physics" then
            local d = pos:DistToSqr(target:GetPos())
            if not propDist or d < propDist then
                checked = checked + 1
                if visible(ent, target, range) then prop, propDist = target, d end
                if checked >= 16 then break end
            end
        end
    end
    return visitor, prop
end

function senses.Describe(ent, radius)
    local visitor, prop = scan(ent, radius or AdavaAI.NPC.GetDefinition(npc.GetInstance(ent).id).perceptionRadius)
    local scene = { map = game.GetMap() }
    if visitor then
        scene.player = { distance = math.floor(ent:GetRangeTo(visitor)), moving = visitor:GetVelocity():Length() > 25 }
    end
    if prop then
        local model = string.GetFileFromFilename(prop:GetModel() or "unknown")
        scene.object = {
            class = prop:GetClass(), model = model, distance = math.floor(ent:GetRangeTo(prop)),
            moving = prop:GetVelocity():Length() > 25, onFire = prop:IsOnFire()
        }
    end
    return scene, visitor, prop
end

npc.RegisterBehavior("wander_observe", function(ent, def, memory)
    if memory.recover then
        memory.recover = nil
        return "recover_path"
    end
    if memory.attention then
        local speaker = memory.attention
        memory.attention = nil
        if IsValid(speaker) and speaker:Alive() then return "listen", speaker end
    end
    if not navmesh.IsLoaded() then
        if not warned then
            print("[AdavaAI] Missing navmesh, movement disabled on this map.")
            warned = true
        end
        memory.leader = nil
    end
    local leader = memory.leader
    if leader and (not IsValid(leader) or not leader:Alive() or ent:GetRangeTo(leader) > 1600) then
        memory.leader = nil
        leader = nil
    end
    local scene, visitor, prop = senses.Describe(ent, def.perceptionRadius)
    local choice = AdavaAI.Decisions.Choose(ent, def, memory, visitor, prop, scene)
    if leader and ent:GetRangeTo(leader) > 130 then return "follow", leader end
    if choice == "inspect" and prop then return "observe", prop end
    if choice == "observe" and (visitor or prop) then return "observe", visitor or prop end
    if choice and choice ~= "observe" and choice ~= "inspect" and (choice ~= "wander" or not leader) then
        if choice ~= "wander" or navmesh.IsLoaded() then return choice end
    end
    if CurTime() >= (memory.nextObservation or 0) and (visitor or prop) then
        memory.nextObservation = CurTime() + def.cooldown + 2
        local target = visitor or prop
        if prop and (not visitor or math.Rand(0, 1) < (def.personality.curiosity or 0.5)) then
            target = prop
        end
        memory.lastSeen = target:GetPos()
        return "observe", target
    end
    if leader or not navmesh.IsLoaded() then return "idle" end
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

npc.RegisterAction("listen", function(ent, def, memory, target)
    if not IsValid(target) then return "cancelled" end
    return face(ent, target:GetPos(), 1)
end)

local function failed(ent, memory)
    memory.recover = true
    animate(ent, ACT_IDLE)
    return "failed"
end

npc.RegisterAction("follow", function(ent, def, memory, ply)
    local path = Path("Follow")
    path:SetMinLookAheadDistance(80)
    path:SetGoalTolerance(95)
    local deadline = CurTime() + 1.5
    local nextPlan, goal = 0, nil
    local function giveUp()
        memory.leader = nil
        if IsValid(ply) then ply:ChatPrint(def.name .. ": I cannot reach you from here.") end
        return failed(ent, memory)
    end
    ent.loco:SetDesiredSpeed(def.walkSpeed * 1.6)
    animate(ent, ACT_WALK)
    while CurTime() < deadline and memory.leader == ply and IsValid(ply) and ply:Alive() do
        local distance = ent:GetRangeTo(ply)
        if distance < 110 or distance > 1600 or memory.attention then break end
        if ent.loco:IsStuck() then return giveUp() end
        if CurTime() >= nextPlan and (not goal or goal:DistToSqr(ply:GetPos()) > 64 * 64) then
            goal = ply:GetPos()
            if not path:Compute(ent, goal) or not path:IsValid() or path:GetLength() > 2600 then
                return giveUp()
            end
            nextPlan = CurTime() + 0.5
        end
        if not path:IsValid() then break end
        path:Update(ent)
        coroutine.yield()
    end
    path:Invalidate()
    animate(ent, ACT_IDLE)
    coroutine.wait(0.1)
    return "success"
end)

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
        if memory.attention or memory.leader then
            path:Invalidate()
            animate(ent, ACT_IDLE)
            return "cancelled"
        end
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

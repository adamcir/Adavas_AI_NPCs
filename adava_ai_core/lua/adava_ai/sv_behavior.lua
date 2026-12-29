local npc = AdavaAI.NPC
local warned = false

local propClasses = {
    prop_physics = true, prop_physics_multiplayer = true, prop_physics_override = true,
    prop_dynamic = true, prop_dynamic_override = true
}

local function visible(ent, target, radius, dying)
    if not IsValid(target) or (not dying and target:IsPlayer() and not target:Alive()) then return false end
    local offset = target:WorldSpaceCenter() - ent:EyePos()
    if offset:LengthSqr() > radius * radius or ent:GetForward():Dot(offset:GetNormalized()) < 0.25 then
        return false
    end
    local function clear(point)
        local trace = util.TraceLine({ start = ent:EyePos(), endpos = point, filter = ent })
        return trace.Entity == target or not trace.Hit
    end
    if clear(target:WorldSpaceCenter()) then return true end
    -- A low obstacle can hide the center of a large prop but leave its lid in view.
    if propClasses[target:GetClass()] then
        local center = target:OBBCenter()
        center.z = center.z + (target:OBBMaxs().z - center.z) * 0.6
        return clear(target:LocalToWorld(center))
    end
    return false
end

local senses = {}
AdavaAI.Senses = senses
senses.Visible = visible

local function scan(ent, radius)
    local visitor, playerDist
    local pos = ent:GetPos()
    for _, target in ipairs(player.GetHumans()) do
        local d = pos:DistToSqr(target:GetPos())
        if (not playerDist or d < playerDist) and visible(ent, target, radius) then
            visitor, playerDist = target, d
        end
    end
    -- Limit traces even on prop-heavy sandbox maps.
    local props = {}
    local range = math.min(radius, 420)
    for _, target in ipairs(ents.FindInSphere(pos, range)) do
        if propClasses[target:GetClass()] then props[#props + 1] = target end
    end
    table.sort(props, function(a, b)
        return pos:DistToSqr(a:GetPos()) < pos:DistToSqr(b:GetPos())
    end)
    local objects = {}
    for i = 1, math.min(16, #props) do
        if visible(ent, props[i], range) then objects[#objects + 1] = props[i] end
        if #objects >= 3 then break end
    end
    return visitor, objects
end

function senses.Describe(ent, radius, speaker)
    local visitor, objects = scan(ent, radius or AdavaAI.NPC.GetDefinition(npc.GetInstance(ent).id).perceptionRadius)
    local scene = { map = game.GetMap(), recentEvents = AdavaAI.Reactions.Recent(ent, speaker or visitor) }
    if visitor then
        scene.player = { distance = math.floor(ent:GetRangeTo(visitor)), moving = visitor:GetVelocity():Length() > 25 }
        scene.player.hurt = visitor:Health() < visitor:GetMaxHealth()
        scene.player.onFire = visitor:IsOnFire()
    end
    local descriptions, best = {}, -math.huge
    for index, prop in ipairs(objects) do
        local model = string.GetFileFromFilename(prop:GetModel() or "unknown")
        local offset = prop:WorldSpaceCenter() - ent:EyePos()
        offset.z = 0
        local alignment = ent:GetForward():Dot(offset:GetNormalized())
        descriptions[index] = {
            action = index == 1 and "inspect" or ("inspect_" .. index),
            class = prop:GetClass(), model = model, distance = math.floor(ent:GetRangeTo(prop)),
            moving = prop:GetVelocity():Length() > 25, onFire = prop:IsOnFire()
        }
        -- Prefer a close object straight ahead over a prop at the edge of the view.
        local score = alignment - descriptions[index].distance / 840
        if score > best then scene.focus, best = descriptions[index], score end
    end
    scene.object = descriptions[1]
    if #objects > 1 then scene.objects = descriptions end
    return scene, visitor, objects[1], objects
end

npc.RegisterBehavior("wander_observe", function(ent, def, memory)
    local reaction = AdavaAI.Reactions.Take(ent, def, memory)
    if reaction then return "react", reaction end
    if memory.recover then
        memory.recover = nil
        return "recover_path"
    end
    if memory.inspect then
        local item = memory.inspect
        memory.inspect, memory.attention = nil, nil
        if visible(ent, item, def.perceptionRadius) then return "inspect", item end
    end
    if memory.attention then
        local speaker = memory.attention
        memory.attention = nil
        if IsValid(speaker) and speaker:Alive() then return "listen", speaker end
    end
    if memory.hold then
        if IsValid(memory.hold) and memory.hold:Alive() then return "idle" end
        memory.hold = nil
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
    if CurTime() >= (memory.nextEncounter or 0) then
        memory.nextEncounter = CurTime() + 5
        for _, other in ipairs(ents.FindInSphere(ent:GetPos(), 300)) do
            if other ~= ent and other:GetClass() == "adava_ai_base" and visible(ent, other, 300) then
                AdavaAI.Memory.RecordEvent(ent, "met", other)
            end
        end
    end
    local scene, visitor, prop, objects = senses.Describe(ent, def.perceptionRadius)
    if leader and ent:GetRangeTo(leader) > 130 then return "follow", leader end
    local choice, route = AdavaAI.Decisions.Choose(ent, def, memory, visitor, prop, scene, objects)
    if choice == "move_to" and not leader then return "move_to", route end
    if choice == "inspect" and IsValid(route) then return "inspect", route end
    if choice == "observe" and (visitor or prop) then return "observe", visitor or prop end
    if choice then return choice end

    -- The following routine is only for a disabled or unavailable AI worker.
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

local animationSequences = {
    [ACT_IDLE] = {
        "idle_all_01",
        "idle_all_02",
        "idle"
    },
    [ACT_WALK] = {
        "walk_all",
        "walk"
    },
    [ACT_RUN] = {
        "run_all_01",
        "run_all_02",
        "run"
    }
}

local function animate(ent, activity)
    if not IsValid(ent) then return end

    local seq = ent:SelectWeightedSequence(activity)
    if seq < 0 then
        for _, name in ipairs(animationSequences[activity] or {}) do
            seq = ent:LookupSequence(name)
            if seq >= 0 then break end
        end
    end
    if seq < 0 then seq = ent:SelectWeightedSequence(ACT_IDLE) end
    if seq >= 0 and ent:GetSequence() ~= seq then
        ent:ResetSequence(seq)
        ent:SetCycle(0)
    end
    ent:SetPlaybackRate(1)
end

npc.RegisterAction("idle", function(ent, def, memory)
    animate(ent, ACT_IDLE)
    local deadline = CurTime() + 1
    repeat
        coroutine.yield()
    until CurTime() >= deadline or memory.decision or memory.attention or memory.alert
    return "success"
end)

local function face(ent, pos, duration, target, radius, memory)
    animate(ent, ACT_IDLE)
    local deadline = CurTime() + duration
    local nextCheck = CurTime()
    while CurTime() < deadline do
        if memory and memory.alert then return "cancelled" end
        if target and CurTime() >= nextCheck then
            if not visible(ent, target, radius) then return "cancelled" end
            pos = target:WorldSpaceCenter()
            nextCheck = CurTime() + 0.25
        end
        ent.loco:FaceTowards(pos)
        coroutine.yield()
    end
    return "success"
end

npc.RegisterAction("react", function(ent, def, memory, reaction)
    return face(ent, reaction.point, reaction.duration, nil, nil, memory)
end)

npc.RegisterAction("look_around", function(ent, def, memory)
    local direction = Angle(0, ent:GetAngles().y + math.random(-115, 115), 0)
    return face(ent, ent:GetPos() + direction:Forward() * 100, 1, nil, nil, memory)
end)

npc.RegisterAction("inspect", function(ent, def, memory, object)
    if not IsValid(object) or not propClasses[object:GetClass()] then return "cancelled" end
    local result = face(ent, nil, 2 + 2 * (def.personality.curiosity or 0.5), object, def.perceptionRadius, memory)
    if result == "success" and IsValid(object) then
        AdavaAI.Memory.RecordEvent(ent, "inspected", nil, string.GetFileFromFilename(object:GetModel() or "unknown"))
    end
    return result
end)

npc.RegisterAction("observe", function(ent, def, memory, target)
    return face(ent, nil, 1 + (def.personality.curiosity or 0.5), target, def.perceptionRadius, memory)
end)

npc.RegisterAction("recover_path", function(ent, def)
    ent.loco:ClearStuck()
    animate(ent, ACT_IDLE)
    coroutine.wait(def.cooldown)
    return "success"
end)

npc.RegisterAction("listen", function(ent, def, memory, target)
    if not IsValid(target) then return "cancelled" end
    return face(ent, target:GetPos(), 1, nil, nil, memory)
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
        if IsValid(ply) then AdavaAI.Chat.Send(ply, def.name, "I cannot reach you from here.") end
        return failed(ent, memory)
    end
    ent.loco:SetDesiredSpeed(def.walkSpeed * 1.6)
    animate(ent, ACT_WALK)
    while CurTime() < deadline and memory.leader == ply and IsValid(ply) and ply:Alive() do
        local distance = ent:GetRangeTo(ply)
        if distance < 110 or distance > 1600 or memory.attention or memory.alert then break end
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

local function walk(ent, def, memory, route)
    local goal = route.pos
    local function blocked()
        memory.blockedGoal = goal
        memory.blockedUntil = CurTime() + 15
        return failed(ent, memory)
    end
    local path = AdavaAI.Routes.Plan(ent, def, goal)
    if not path then return blocked() end
    ent.loco:SetDesiredSpeed(def.walkSpeed)
    animate(ent, ACT_WALK)
    local deadline = CurTime() + math.min(10, path:GetLength() / def.walkSpeed + 3)
    while path:IsValid() do
        if memory.alert or memory.attention or memory.leader or memory.hold or
            (route.target and (not IsValid(route.target) or route.target:GetPos():DistToSqr(route.origin) > 96^2
                or (route.id:find("prop") and route.target:IsOnFire()))) then
            path:Invalidate()
            animate(ent, ACT_IDLE)
            return "cancelled"
        end
        if ent.loco:IsStuck() or CurTime() > deadline then
            path:Invalidate()
            return blocked()
        end
        path:Update(ent)
        coroutine.yield()
    end
    if ent:GetRangeTo(goal) > 48 then return blocked() end
    AdavaAI.Memory.RecordEvent(ent, "arrived")
    animate(ent, ACT_IDLE)
    if IsValid(route.target) and not memory.attention then
        face(ent, route.target:GetPos(), 1, nil, nil, memory)
    end
    return "success"
end

npc.RegisterAction("move_to", function(ent, def, memory, route)
    local result = walk(ent, def, memory, route)
    memory.lastOutcome = { destination = route.id, result = result }
    AdavaAI.Decisions.Complete(route, result)
    return result
end)

npc.RegisterAction("wander", function(ent, def, memory)
    local direction = Angle(0, math.random(0, 359), 0):Forward()
    local goal = ent:GetPos() + direction * math.Rand(0.35, 1) * def.wanderRadius
    local area = navmesh.GetNearestNavArea(goal, false, 128, true, true)
    if not IsValid(area) or area:IsUnderwater() then return failed(ent, memory) end
    local point = area:GetClosestPointOnArea(goal)
    if AdavaAI.Memory.Cautious(ent, point) then return "cancelled" end
    return walk(ent, def, memory, { pos = point })
end)

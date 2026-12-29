-- Only the server knows actual positions and entities. The worker selects a named option.
local routes = {}
AdavaAI.Routes = routes

local function clear(ent, goal)
    if not util.IsInWorld(goal) then return false end
    local low, high = ent:GetCollisionBounds()
    local pos = goal + Vector(0, 0, 3)
    local hit = util.TraceHull({ start = pos, endpos = pos, mins = low, maxs = high,
        filter = ent, mask = MASK_NPCSOLID })
    return not hit.Hit and not hit.StartSolid
end

function routes.Plan(ent, def, goal)
    if not navmesh.IsLoaded() or not clear(ent, goal) then return end
    local path = Path("Follow")
    path:SetMinLookAheadDistance(80)
    path:SetGoalTolerance(24)
    if not path:Compute(ent, goal) or not path:IsValid() or path:GetLength() > def.wanderRadius * 2 then
        path:Invalidate()
        return
    end
    return path
end

local directions = { { "ahead", 0 }, { "left", 90 }, { "right", -90 }, { "behind", 180 } }

function routes.Offer(ent, def, memory, visitor, prop, scene, objects)
    local offered = {}
    if not navmesh.IsLoaded() or memory.leader then return offered end
    local start = ent:GetPos()
    local list = {}
    local function consider(label, point, target, place)
        local area = navmesh.GetNearestNavArea(point, false, 96, true, true)
        if not IsValid(area) or area:IsUnderwater() then return end
        local goal = area:GetClosestPointOnArea(point)
        local d = start:Distance(goal)
        if d < 72 or d > def.wanderRadius + 32 then return end
        if AdavaAI.Memory.Cautious(ent, goal) then return end
        if memory.blockedGoal and CurTime() < memory.blockedUntil and goal:DistToSqr(memory.blockedGoal) < 96^2 then return end
        for _, other in pairs(offered) do
            if goal:DistToSqr(other.pos) < 64^2 then return end
        end
        local path = routes.Plan(ent, def, goal)
        if not path then return end
        local id = "go_" .. label
        local details = {
            id = id, distance = math.floor(d), pathLength = math.floor(path:GetLength()),
            bearing = math.Round(math.AngleDifference((goal - start):Angle().y, ent:GetAngles().y)),
            heightChange = math.Round(goal.z - start.z)
        }
        path:Invalidate()
        if place then details.place, details.visits = place.name, place.visits end
        if visitor then details.distanceToPlayer = math.floor(goal:Distance(visitor:GetPos())) end
        if prop then details.distanceToProp = math.floor(goal:Distance(prop:GetPos())) end
        if target and target ~= visitor then details.object = string.GetFileFromFilename(target:GetModel() or "unknown") end
        offered[id] = { pos = goal, target = target, origin = target and target:GetPos(), id = id }
        list[#list + 1] = details
    end

    local function approach(label, target, gap)
        if not IsValid(target) then return end
        local delta = target:GetPos() - start
        delta.z = 0
        local distance = delta:Length()
        if distance < gap + 72 then return end
        consider(label, start + delta:GetNormalized() * math.min(def.wanderRadius, distance - gap), target)
    end
    for index, object in ipairs(objects) do
        if not object:IsOnFire() then
            local label = ({ "prop", "second_prop", "third_prop" })[index]
            approach(label, object, 95)
        end
    end
    local personal = scene.character and scene.character.personal
    local trust = personal and personal.relationship.trust or 0
    if trust > -15 then approach("player", visitor, trust >= 20 and 100 or 125) end
    local count = 0
    for _, place in ipairs(AdavaAI.Memory.Destinations(ent)) do
        if #list >= 8 or count >= 2 then break end
        local before = #list
        consider(count == 0 and "known" or "second_known", place.pos, nil, place)
        if #list > before then count = count + 1 end
    end
    for _, direction in ipairs(directions) do
        if #list >= 8 then break end
        local forward = Angle(0, ent:GetAngles().y + direction[2], 0):Forward()
        consider(direction[1], start + forward * def.wanderRadius * 0.8)
    end
    if #list > 0 then scene.destinations = list end
    return offered
end

function routes.Current(route, visitor, objects)
    if route.id == "go_player" and (not visitor or route.target ~= visitor) then return false end
    if route.id:find("prop") and (not IsValid(route.target) or
        not table.HasValue(objects, route.target) or route.target:IsOnFire()) then return false end
    return not route.target or (IsValid(route.target) and route.target:GetPos():DistToSqr(route.origin) < 96^2)
end

-- Profiles belong to the addon. Only the server writes lived experience in DATA.
local records, cooldowns = {}, {}
local memory = {}
AdavaAI.Memory = memory

local function relation()
    return { trust = 0, conversations = 0, familiarity = 0 }
end

local function validRelationship(value)
    return istable(value) and isnumber(value.trust) and isnumber(value.conversations)
        and (value.familiarity == nil or isnumber(value.familiarity))
end

local function validEntries(entries, check)
    if not istable(entries) then return false end
    for i, item in pairs(entries) do
        if not isnumber(i) or not istable(item) or not isnumber(item.importance)
            or not isnumber(item.used) or not check(item) then return false end
    end
    return true
end

local function validRecord(state, shared)
    if not istable(state) or (state.version ~= 2 and (shared or state.version ~= 1)) then return false end
    if state.version == 1 then state.claims, state.experiences = {}, {} end
    if not validEntries(state.experiences, function(item)
        return isstring(item.kind) and isstring(item.map) and isnumber(item.count)
            and (not item.detail or isstring(item.detail)) and (not item.other or isstring(item.other))
    end) then return false end
    if not shared then
        return istable(state.memory) and validRelationship(state.relationship) and validEntries(state.claims, function(item)
            return isstring(item.kind) and isstring(item.value)
        end)
    end
    if not istable(state.places) or not istable(state.relationships) or (state.serial and not isnumber(state.serial)) then return false end
    for _, rel in pairs(state.relationships) do
        if not validRelationship(rel) then return false end
    end
    for _, places in pairs(state.places) do
        if not validEntries(places, function(p)
            return isnumber(p.id) and isnumber(p.x) and isnumber(p.y) and isnumber(p.z)
                and isnumber(p.visits) and isnumber(p.caution) and (p.caution == 0 or isnumber(p.lastDanger))
                and (not p.name or isstring(p.name)) and (not p.lastVisit or isnumber(p.lastVisit))
        end) then return false end
    end
    return true
end

local function load(id, ply, shared)
    if not isstring(id) or not id:match("^[a-z][a-z0-9_]*$") then return end
    local sid = "life"
    if not shared then
        if not IsValid(ply) or not ply:IsPlayer() or ply:IsBot() then return end
        sid = ply:SteamID64()
        if game.SinglePlayer() and (not sid or sid == "0") then sid = "singleplayer" end
        if not sid or (sid ~= "singleplayer" and (#sid ~= 17 or not sid:match("^%d+$"))) then return end
    end
    local path = "adava_ai/characters/" .. id .. "/" .. sid .. ".json"
    if records[path] then return records[path] end
    if not AdavaAI.NPC.GetDefinition(id) then return end

    local state = shared and { version = 2, places = {}, relationships = {}, experiences = {} }
        or { version = 2, relationship = relation(), memory = {}, claims = {}, experiences = {} }
    if file.Exists(path, "DATA") then
        local raw = file.Read(path, "DATA")
        state = raw and #raw <= 8 * 1024 * 1024 and util.JSONToTable(raw, true, true)
        if not validRecord(state, shared) then
            ErrorNoHalt("[AdavaAI] Preserving unreadable memory: " .. path .. "\n")
            return
        end
        state.original, state.dirty = nil, nil
        if state.version == 1 then
            state.relationship.familiarity = state.relationship.conversations
            state.version, state.original, state.dirty = 2, raw, true
        end
    end
    records[path] = state
    return state
end

local function life(id)
    return load(id, nil, true)
end

function memory.Context(id, ply)
    local state = load(id, ply)
    if not state then return end
    return table.Copy({ relationship = state.relationship, history = state.memory })
end

local function append(state, entry)
    entry.time = os.time()
    entry.map = game.GetMap()
    table.insert(state.memory, entry)
    while #state.memory > 12 do table.remove(state.memory, 1) end
    state.dirty = true
end

local function trim(list, limit)
    if #list <= limit then return end
    local index = 1
    for i, item in ipairs(list) do
        local oldest = list[index]
        if item.importance < oldest.importance or (item.importance == oldest.importance and item.used < oldest.used) then
            index = i
        end
    end
    table.remove(list, index)
end

local function clean(value)
    return isstring(value) and #value <= 160 and value:find("%S") and not value:find("%c") and utf8.len(value)
end

local function position(place)
    return Vector(place.x, place.y, place.z)
end

local function nearbyPlace(state, ent, id)
    local origin = ent:GetPos()
    local closest, distance = nil, 192^2
    local def
    for _, place in ipairs(state.places[game.GetMap()] or {}) do
        local goal = position(place)
        local d = origin:DistToSqr(goal)
        if d <= distance then
            def = def or AdavaAI.NPC.GetDefinition(id)
            local path = d >= 1 and navmesh.IsLoaded() and AdavaAI.Routes.Plan(ent, def, goal)
            if path and path:GetLength() > 192 then
                path:Invalidate()
                path = nil
            end
            if path then path:Invalidate() end
            if d < 1 or path then closest, distance = place, d end
        end
    end
    return closest
end

function memory.RememberPlace(ent, name, danger)
    local id = AdavaAI.NPC.GetCharacterID(ent)
    local state = id and life(id)
    if not state or (name and not clean(name)) then return end
    local map, now = game.GetMap(), os.time()
    local places = state.places[map] or {}
    state.places[map] = places
    local place = nearbyPlace(state, ent, id)
    if not place then
        local pos = ent:GetPos()
        state.serial = (state.serial or 0) + 1
        place = { id = state.serial, x = pos.x, y = pos.y, z = pos.z, visits = 0, caution = 0 }
        table.insert(places, place)
    end
    if name and not place.name then
        place.name, place.labelSource = name, "reported name"
    end
    if danger then
        place.caution = math.min(5, place.caution + 2)
        place.lastDanger = now
    elseif now - (place.lastVisit or 0) >= 30 then
        place.caution = math.max(0, place.caution - 1)
    end
    if now - (place.lastVisit or 0) >= 30 then
        place.visits = place.visits + 1
        place.lastVisit = now
    end
    place.used = now
    place.importance = (place.name and 5 or 0) + place.caution + math.min(place.visits, 4)
    trim(places, 64)
    state.dirty = true
    return place.id
end

local function logEvent(state, kind, place, other, detail)
    local now, map = os.time(), game.GetMap()
    local events = state.experiences
    local entry
    for _, item in ipairs(events) do
        if item.kind == kind and item.map == map and item.place == place and item.other == other and item.detail == detail then
            entry = item
            break
        end
    end
    if not entry then
        entry = { kind = kind, map = map, place = place, other = other, detail = detail,
            source = "server event", count = 0 }
        table.insert(events, entry)
    end
    entry.count = entry.count + 1
    entry.time, entry.used = now, now
    local importance = { hurt = 8, helped = 6, player_death = 9, npc_death = 7, witnessed_injury = 4, explosion = 5, fire = 3 }
    entry.importance = (importance[kind] or 1) + math.min(entry.count, 5)
    trim(events, 128)
    state.dirty = true
end

local function change(state, rel, kind)
    rel.familiarity = (rel.familiarity or 0) + 1
    rel.lastContact = os.time()
    local delta = ({ hurt = -15, helped = 5 })[kind] or 0
    rel.trust = math.Clamp(rel.trust + delta, -100, 100)
    state.dirty = true
end

local allowedEvents = {
    hurt = true, helped = true, met = true, arrived = true, inspected = true,
    player_death = true, npc_death = true, witnessed_injury = true, explosion = true, fire = true
}

-- Trusted server events only. An actor can be a human or another registered character.
function memory.RecordEvent(ent, kind, actor, detail)
    if not allowedEvents[kind] then return end
    local id = AdavaAI.NPC.GetCharacterID(ent)
    local state = id and life(id)
    if not state or (detail and not clean(detail)) or actor == ent then return end
    local other = AdavaAI.NPC.GetCharacterID(actor)
    local private = IsValid(actor) and actor:IsPlayer() and load(id, actor)
    local source = other or private and actor:SteamID64() or "world"
    local key = id .. "/" .. kind .. "/" .. source
    if (cooldowns[key] or 0) > CurTime() then return end
    cooldowns[key] = CurTime() + (kind == "met" and 60 or 5)
    local danger = kind == "hurt" or kind == "explosion" or kind == "fire"
    local place = memory.RememberPlace(ent, nil, danger)
    if private then
        change(private, private.relationship, kind)
        logEvent(private, kind, place, "you", detail)
        if kind == "hurt" then append(private, { event = "The player hurt me." }) end
    elseif other then
        local rel = state.relationships[other] or relation()
        state.relationships[other] = rel
        change(state, rel, kind)
    end
    if not private or kind == "hurt" or kind == "player_death" then
        logEvent(state, kind, place, other, detail)
    end
    return true
end

function memory.Remember(id, ply, message, reply, intent, suggestions, ent)
    local state = load(id, ply)
    if not state then return end
    local rel = state.relationship
    rel.conversations = rel.conversations + 1
    change(state, rel, "talk")
    append(state, { player = message, reply = reply, intent = intent })
    if not istable(suggestions) or message:find("?", 1, true) then return end
    local character = AdavaAI.NPC.GetCharacterID(ent)
    for i = 1, math.min(2, #suggestions) do
        local item = suggestions[i]
        if istable(item) and clean(item.value) and message:find(item.value, 1, true) then
            -- A location name is shared. Only accept explicit naming of the current spot.
            local text = message:lower()
            local naming = text:find("call this place ", 1, true) or text:find("this place is called ", 1, true)
                or text:find("tady tomu říkáme ", 1, true) or text:find("tomuhle místu říkáme ", 1, true)
            if item.kind == "place" and naming and character == id and ent:GetRangeTo(ply) <= 192 then
                memory.RememberPlace(ent, item.value)
            elseif item.kind == "name" or item.kind == "real_name" or item.kind == "interest" or item.kind == "preference" then
                for j, old in ipairs(state.claims) do
                    if old.kind == item.kind then table.remove(state.claims, j) break end
                end
                table.insert(state.claims, { kind = item.kind, value = item.value, source = "player statement",
                    time = os.time(), used = os.time(), importance = 3 })
                trim(state.claims, 32)
            end
        end
    end
end

-- Recollections describe the past. Never expose a player's file to another speaker.
function memory.Recall(id, ply, ent, topic)
    local state, private = life(id), load(id, ply)
    if not state then return {} end
    local candidates, places = {}, state.places[game.GetMap()] or {}
    local here = IsValid(ent) and AdavaAI.NPC.GetCharacterID(ent) == id and nearbyPlace(state, ent, id)
    local now = os.time()
    local function offer(item, bonus, label)
        local age = math.max(0, now - item.used)
        local score = bonus + item.importance + 5 / (1 + age / 86400)
        if (item.kind == "name" or item.kind == "real_name") and isstring(topic) then
            local query = topic:lower()
            if query:find("my ", 1, true) or query:find("who am i", 1, true)
                or query:find("jmenu", 1, true) or query:find("jméno", 1, true) then
                score = score + 60
            end
        end
        if isstring(topic) then
            local body = string.lower(label or "")
            for word in string.lower(topic):gmatch("[%w\128-\255]+") do
                if #word >= 3 and body:find(word, 1, true) then score = score + 20 break end
            end
        end
        candidates[#candidates + 1] = { score = score, item = item }
    end
    local labels = {}
    for _, place in ipairs(places) do labels[place.id] = place.name end
    local personalEvents = {}
    local function incidentKey(item)
        return item.map .. "/" .. item.kind .. "/" .. tostring(item.place)
    end
    if private then
        for _, event in ipairs(private.experiences) do
            personalEvents[incidentKey(event)] = true
        end
    end
    local function experiences(list, bonus)
        for _, item in ipairs(list) do
            local placeName = item.map == game.GetMap() and labels[item.place]
            local localScore = item.map == game.GetMap() and 2 or 0
            if here and here.id == item.place then localScore = 8 end
            -- The same incident may have an anonymous and a player-specific record.
            if list ~= state.experiences or item.other or not personalEvents[incidentKey(item)] then
                local label = item.kind .. " " .. (item.detail or "") .. " " .. (placeName or "") .. " " .. (item.other or "")
                offer(item, bonus + localScore, label)
            end
        end
    end
    experiences(state.experiences, 0)
    if private then
        experiences(private.experiences, 4)
        for _, claim in ipairs(private.claims) do offer(claim, 6, claim.kind .. " " .. claim.value) end
    end
    for _, place in ipairs(places) do
        if place.name or place.caution > 0 then offer(place, here == place and 10 or 0, place.name) end
    end
    table.sort(candidates, function(a,b) return a.score > b.score end)
    local result = {}
    for i = 1, math.min(5, #candidates) do
        local item = candidates[i].item
        local copy = table.Copy(item)
        copy.x, copy.y, copy.z = nil, nil, nil
        if item.map == game.GetMap() then copy.location = labels[item.place] end
        if item.visits then
            copy.map, copy.here = game.GetMap(), item == here
            copy.source = "visited location"
        elseif item.other and item.other ~= "you" then
            if state.relationships[item.other] then copy.relationship = table.Copy(state.relationships[item.other]) end
        end
        result[i] = copy
        if item.used < now - 60 then
            item.used = now
            state.dirty = true
            if private then private.dirty = true end
        end
    end
    return result
end

function memory.Destinations(ent)
    local id = AdavaAI.NPC.GetCharacterID(ent)
    local state = id and life(id)
    local options = {}
    for _, place in ipairs(state and state.places[game.GetMap()] or {}) do
        local age = os.time() - (place.lastDanger or 0)
        if place.caution == 0 or age > 60 * place.caution then
            options[#options + 1] = { name = place.name, pos = position(place), visits = place.visits,
                preference = place.importance - 2 * place.caution }
        end
    end
    table.sort(options, function(a,b) return a.preference > b.preference end)
    return options
end

function memory.Cautious(ent, goal)
    local id = AdavaAI.NPC.GetCharacterID(ent)
    local state = id and life(id)
    for _, place in ipairs(state and state.places[game.GetMap()] or {}) do
        if place.caution > 0 and os.time() - place.lastDanger < place.caution * 60
            and goal:DistToSqr(position(place)) <= 192^2 then return true end
    end
    return false
end

function memory.Notice(id, ply, reply, action, object)
    local state = load(id, ply)
    if not state then return end
    local entry = { event = "I spoke first.", reply = reply, intent = action }
    if IsValid(object) then entry.object = string.GetFileFromFilename(object:GetModel() or "unknown") end
    append(state, entry)
end

local threats = setmetatable({}, { __mode = "k" })
hook.Add("PostEntityTakeDamage", "AdavaAI.Relationship", function(ent, info, taken)
    if not taken or not IsValid(ent) or info:GetDamage() <= 0 then return end
    local attacker = info:GetAttacker()
    if ent:GetClass() == "adava_ai_base" then
        memory.RecordEvent(ent, "hurt", attacker)
        if IsValid(attacker) and attacker:IsNPC() then
            threats[attacker] = { victim = ent, expires = CurTime() + 10 }
        end
    end
    local threat = threats[ent]
    if threat and threat.expires >= CurTime() and IsValid(threat.victim) and attacker ~= threat.victim
        and IsValid(attacker) and (attacker:IsPlayer() or AdavaAI.NPC.GetCharacterID(attacker)) then
        memory.RecordEvent(threat.victim, "helped", attacker)
        threats[ent] = nil
    end
end)

local function flush()
    for path, state in pairs(records) do
        if state.dirty then
            file.CreateDir(string.GetPathFromFilename(path):gsub("/$", ""))
            local backup = path .. ".v1.json"
            if state.original and not file.Exists(backup, "DATA") then file.Write(backup, state.original) end
            if not state.original or file.Read(backup, "DATA") == state.original then
                local saved = table.Copy(state)
                saved.dirty, saved.original = nil, nil
                local data = util.TableToJSON(saved)
                if data and #data <= 8 * 1024 * 1024 and file.Write(path, data) ~= false then
                    state.dirty, state.original = nil, nil
                end
            end
            if state.dirty then ErrorNoHalt("[AdavaAI] Cannot save " .. path .. "\n") end
        end
    end
end

timer.Create("AdavaAI.SaveMemory", 2, 0, flush)
hook.Add("ShutDown", "AdavaAI.SaveMemory", flush)
hook.Add("PlayerDisconnected", "AdavaAI.SaveMemory", function()
    flush()
    for path, state in pairs(records) do
        if not state.dirty then records[path] = nil end
    end
end)

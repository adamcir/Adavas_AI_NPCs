local npc = AdavaAI.NPC
local definitions = {}

function npc.Register(id, data)
    if not isstring(id) or #id > 64 or not id:match("^[a-z][a-z0-9_]*$") then
        return nil, "invalid NPC id"
    end
    if definitions[id] then return nil, "duplicate NPC: " .. id end
    if not istable(data) or not isstring(data.name) or data.name:Trim() == "" or
        not isstring(data.model) or not data.model:match("^models/[%w_ /%-]+%.mdl$") then
        return nil, "invalid name or model"
    end
    local def = table.Copy(data)
    def.behavior = def.behavior or "wander_observe"
    if not isstring(def.behavior) or (SERVER and not npc.HasBehavior(def.behavior)) then
        return nil, "unknown behavior"
    end
    def.personality = def.personality or {}
    if not istable(def.personality) then return nil, "invalid personality" end
    for key, value in pairs(def.personality) do
        if not isstring(key) or not isnumber(value) or not (value >= 0 and value <= 1) then
            return nil, "invalid personality trait"
        end
    end
    for key, default in pairs({ walkSpeed = 100, perceptionRadius = 650, wanderRadius = 350, cooldown = 3 }) do
        local value = def[key]
        if value == nil then value = default end
        local limit = key == "cooldown" and 60 or 4096
        if not isnumber(value) or not (value >= 1 and value <= limit) then
            return nil, "invalid " .. key
        end
        def[key] = value
    end
    definitions[id] = def
    return true
end

function npc.GetDefinition(id)
    if definitions[id] then return table.Copy(definitions[id]) end
end

function npc.ListDefinitions()
    return table.Copy(definitions)
end

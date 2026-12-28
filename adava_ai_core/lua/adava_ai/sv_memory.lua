-- One character identity shared by its copies, isolated by the player's SteamID64.
local records = {}
local memory = {}
AdavaAI.Memory = memory

local function load(id, ply)
    if not IsValid(ply) or not ply:IsPlayer() or ply:IsBot() then return end
    local sid = ply:SteamID64()
    if game.SinglePlayer() and (not sid or sid == "0") then sid = "singleplayer" end
    if not sid or (sid ~= "singleplayer" and (#sid ~= 17 or not sid:match("^%d+$"))) then return end
    local path = "adava_ai/characters/" .. id .. "/" .. sid .. ".json"
    if records[path] then return records[path] end

    local state = { version = 1, relationship = { trust = 0, conversations = 0 }, memory = {} }
    if file.Exists(path, "DATA") then
        local raw = file.Read(path, "DATA")
        state = raw and #raw <= 512 * 1024 and util.JSONToTable(raw, true, true)
        if not istable(state) or state.version ~= 1 or not istable(state.memory) or
            not istable(state.relationship) or not isnumber(state.relationship.trust) or
            not isnumber(state.relationship.conversations) then
            ErrorNoHalt("[AdavaAI] Preserving unreadable memory: " .. path .. "\n")
            return
        end
    end
    records[path] = state
    return state
end

function memory.Context(id, ply)
    local state = load(id, ply)
    if not state then return end
    return { relationship = state.relationship, history = state.memory }
end

local function append(state, entry)
    entry.time = os.time()
    entry.map = game.GetMap()
    table.insert(state.memory, entry)
    while #state.memory > 12 do table.remove(state.memory, 1) end
    state.dirty = true
end

function memory.Remember(id, ply, message, reply, intent)
    local state = load(id, ply)
    if not state then return end
    local relation = state.relationship
    relation.conversations = relation.conversations + 1
    relation.trust = math.Clamp(relation.trust + 1, -100, 100)
    relation.lastContact = os.time()
    append(state, { player = message, reply = reply, intent = intent })
end

function memory.Notice(id, ply, reply, action, object)
    local state = load(id, ply)
    if not state then return end
    local entry = { event = "I spoke first.", reply = reply, intent = action }
    if IsValid(object) then entry.object = string.GetFileFromFilename(object:GetModel() or "unknown") end
    append(state, entry)
end

hook.Add("PostEntityTakeDamage", "AdavaAI.Relationship", function(ent, info, taken)
    if not taken or not IsValid(ent) or ent:GetClass() ~= "adava_ai_base" then return end
    local bot = AdavaAI.NPC.GetInstance(ent)
    local attacker = info:GetAttacker()
    local state = bot and load(bot.id, attacker)
    if not state then return end
    state.relationship.trust = math.max(-100, state.relationship.trust - 15)
    append(state, { event = "The player hurt me." })
end)

local function flush()
    for path, state in pairs(records) do
        if state.dirty then
            local folder = string.GetPathFromFilename(path):gsub("/$", "")
            file.CreateDir(folder)
            local data = util.TableToJSON({
                version = state.version, relationship = state.relationship, memory = state.memory
            }, true)
            if data and file.Write(path, data) ~= false then
                state.dirty = nil
            else
                ErrorNoHalt("[AdavaAI] Cannot save " .. path .. "\n")
            end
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

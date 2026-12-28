-- Optional one-shot diagnostic. Never load a binary during offline startup.
local pending
local function finish(message)
    hook.Remove("Think", "AdavaAI.Probe")
    if pending then pending:close() end
    pending = nil
    print("[AdavaAI] " .. message)
end

local function probe()
    local module = require("socket.core")
    local socket = package.loaded["socket.core"]
    if not istable(socket) then socket = istable(module) and module or _G.socket end
    if not istable(socket) or not socket.tcp or not socket.select then
        return finish("socket.core API unavailable")
    end
    pending = assert(socket.tcp())
    pending:settimeout(0)
    local connected, err = pending:connect("127.0.0.1", 28745)
    if not connected and err ~= "timeout" then return finish(tostring(err)) end

    local id = "probe-" .. SysTime()
    local body = util.TableToJSON({
        protocol_version = 1, type = "hello", npc_id = "server",
        request_id = id, timestamp = os.time(), payload = {}
    })
    if not body or #body < 1 or #body > AdavaAI.MaxRequestBytes then return finish("invalid frame") end
    -- Four-byte big-endian length, matching bridge/server.py.
    local frame = string.char(math.floor(#body / 16777216), math.floor(#body / 65536) % 256,
        math.floor(#body / 256) % 256, #body % 256) .. body
    local offset, buffer, length = 1, "", nil
    local deadline = SysTime() + 3
    local function poll()
        if SysTime() > deadline then return finish("bridge timeout") end
        if offset <= #frame then
            local _, writable = socket.select({}, {pending}, 0)
            if #writable == 0 then return end
            local sent, reason, partial = pending:send(frame, offset)
            if not sent and reason ~= "timeout" then return finish(tostring(reason)) end
            offset = (sent or partial) + 1
            return
        end
        local data, reason, partial = pending:receive((length or 4) - #buffer)
        buffer = buffer .. (data or partial or "")
        if not data then
            if reason ~= "timeout" then finish(tostring(reason)) end
            return
        end
        if not length then
            local a, b, c, d = buffer:byte(1, 4)
            length = ((a * 256 + b) * 256 + c) * 256 + d
            if length < 1 or length > AdavaAI.MaxRequestBytes then
                return finish("invalid frame")
            end
            buffer = ""
            return
        end
        local msg = util.JSONToTable(buffer)
        if istable(msg) and msg.protocol_version == 1 and msg.type == "hello" and
            msg.request_id == id and msg.npc_id == "server" and isnumber(msg.timestamp) and
            math.abs(os.time() - msg.timestamp) <= 30 and istable(msg.payload) and msg.payload.status == "ok" then
            return finish("bridge v1 OK")
        end
        finish("invalid response")
    end
    hook.Add("Think", "AdavaAI.Probe", function()
        local ok, reason = pcall(poll)
        if not ok then finish(tostring(reason)) end
    end)
end

concommand.Add("adava_ai_probe", function(ply)
    if IsValid(ply) and not ply:IsSuperAdmin() then return end
    if pending then return end
    local ok, reason = pcall(probe)
    if not ok then finish(tostring(reason)) end
end)

hook.Add("ShutDown", "AdavaAI.CloseProbe", function()
    if pending then finish("probe cancelled") end
end)

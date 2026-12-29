if SERVER then
    AddCSLuaFile()
    AddCSLuaFile("adava_ai/sh_registry.lua")
    AddCSLuaFile("adava_ai/cl_debug.lua")
end

if AdavaAI and AdavaAI.Ready then return end
AdavaAI = { Version = 1, NPC = {} }
include("adava_ai/sh_registry.lua")
if SERVER then
    AdavaAI.MaxRequestBytes = 16 * 1024 * 1024
    include("adava_ai/sv_manager.lua")
    include("adava_ai/sv_memory.lua")
    include("adava_ai/sv_chat.lua")
    include("adava_ai/sv_routes.lua")
    include("adava_ai/sv_decisions.lua")
    include("adava_ai/sv_behavior.lua")
    include("adava_ai/sv_reactions.lua")
    include("adava_ai/sv_characters.lua")
    include("adava_ai/sv_transport.lua")
else
    include("adava_ai/cl_debug.lua")
end
AdavaAI.Ready = true
hook.Run("AdavaAIReady", AdavaAI)

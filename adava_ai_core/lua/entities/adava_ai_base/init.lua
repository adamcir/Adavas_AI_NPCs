AddCSLuaFile("shared.lua")
AddCSLuaFile("cl_init.lua")
include("shared.lua")

function ENT:Initialize()
    if not AdavaAI or not AdavaAI.NPC.GetInstance(self) then
        self:Remove()
        return
    end
    self:SetCollisionBounds(Vector(-13, -13, 0), Vector(13, 13, 72))
    self:StartActivity(ACT_IDLE)
end

function ENT:RunBehaviour()
    while IsValid(self) do
        AdavaAI.NPC.Step(self)
        coroutine.yield()
    end
end

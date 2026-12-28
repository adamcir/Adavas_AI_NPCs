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

function ENT:BodyUpdate()
    local velocity = self.loco:GetVelocity()
    velocity.z = 0

    local speed = velocity:Length2D()

    local moveX = 0
    local moveY = 0

    if speed > 1 then
        local direction = velocity:GetNormalized()

        moveX = direction:Dot(self:GetForward())
        moveY = -direction:Dot(self:GetRight())
    end

    if self:LookupPoseParameter("move_x") >= 0 then
        self:SetPoseParameter("move_x", moveX)
    end

    if self:LookupPoseParameter("move_y") >= 0 then
        self:SetPoseParameter("move_y", moveY)
    end

    local groundSpeed = self:GetSequenceGroundSpeed(self:GetSequence())
    if groundSpeed > 0 then
        self:SetPlaybackRate(math.Clamp(speed / groundSpeed, 0, 3))
    end
    self:FrameAdvance()
end

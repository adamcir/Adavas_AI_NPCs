-- Run with LuaJIT from the project root. Drive the real perception and event hooks.
ACT_IDLE, ACT_WALK, ACT_RUN = 1, 2, 3
local root = "adava_ai_core/lua/adava_ai/"
local now, blocked, sent, saved = 1, false, {}, {}
local hooks, timers, actors = {}, {}, {}
function CurTime() return now end
RealTime = CurTime
function IsValid(t) return type(t)=="table" and not t.removed end
function isvector(t) return type(t)=="table" and t.x end
function isstring(t) return type(t)=="string" end
function GetConVar() return { GetBool=function() return true end } end
function CreateConVar() return { GetInt=function() return 500 end } end
local function noop() end
utf8 = { len=string.len }
hook = { Add=function(kind, id, f) hooks[kind]=f end }
timer = { Create=function(id, delay, repetitions, f) timers[id]=f end }
util = { AddNetworkString=noop, TraceLine=function() return {Hit=blocked} end }
net = { Start=noop, WriteString=function(line) net.line=line end,
    Send=function(ply) sent[#sent+1]={ply=ply,line=net.line} end }
local point = {}
point.__index=point
local function pos(x) return setmetatable({x=x},point) end
function point.__sub(a,b) return pos(a.x-b.x) end
function point.__mul(a,b) return pos(a.x*b) end
function point:DistToSqr(b) return (self.x-b.x)^2 end
function point:LengthSqr() return self.x^2 end
function point:GetNormalized() return pos(self.x>0 and 1 or -1) end
function point:Dot(b) return self.x*b.x end
local function entity(x, class)
    return {
        pos=pos(x), hp=100, GetPos=function(self) return self.pos end,
        WorldSpaceCenter=function(self) return self.pos end, EyePos=function(self) return self.pos end,
        Health=function(self) return self.hp end, Alive=function(self) return self.hp>0 end,
        GetForward=function() return pos(1) end, GetClass=function() return class end,
        IsPlayer=function() return class=="player" end, IsNPC=function() return class=="npc_zombie" end,
        IsNextBot=function() return class=="adava_ai_base" end, IsWorld=function() return false end,
        IsOnFire=function(self) return self.burning end
    }
end
local me = entity(0,"adava_ai_base")
local speaker = entity(85,"player")
local far = entity(800,"player")
local zombie = entity(120,"npc_zombie")
local def = { name="Observer", perceptionRadius=500 }
local state = {hold=speaker,decision={action="wander"}}
actors[me]=state
player = { GetHumans=function() return {speaker,far} end }
ents = { FindInSphere=function() return {zombie} end }
local api = { RegisterAction=noop, RegisterBehavior=noop,
    GetCharacterID=function(ent) if actors[ent] then return "observer" end end,
    ForEachObserver=function(fn) for bot,m in pairs(actors) do fn(bot,def,m) end end }
AdavaAI = { NPC=api, Memory={RecordEvent=function(ent,kind,actor)
    saved[#saved+1]={kind=kind,actor=actor}
end} }
dofile(root.."sv_chat.lua")
dofile(root.."sv_behavior.lua")
dofile(root.."sv_reactions.lua")
local r = AdavaAI.Reactions
local function take(kind)
    local result = r.Take(me,def,state)
    assert(result and result.kind==kind,kind)
    assert(state.hold==speaker)
end

speaker.hp=0
blocked=true
hooks.PlayerDeath(speaker)
blocked=false
hooks.PlayerDeath(far)
hooks.PlayerDeath(entity(-50,"player"))
assert(not state.alert and not r.Recent(me))
hooks.EntityFireBullets(nil,{Src=pos(1000)})
assert(not state.alert)
hooks.EntityFireBullets(nil,{Src=pos(-120)})
assert(state.alert.kind=="gunfire" and #saved==0)
hooks.PlayerDeath(speaker)
assert(state.decision==nil and state.order==2)
take("player_death")
assert(#sent==1 and sent[1].ply==speaker and #saved==1 and saved[1].actor==speaker)
assert(r.Recent(me)[1].kind=="player_death")
assert(r.Recent(me,speaker)[1].subject=="you" and r.Recent(me,far)[1].subject=="player")
assert(not r.Recent(me,speaker)[1].player)
hooks.PlayerDeath(speaker)
assert(not state.alert)
speaker.hp=100
local info = { GetDamage=function() return 10 end, GetAttacker=function() return speaker end,
    IsExplosionDamage=function() return false end }
now=4
hooks.PostEntityTakeDamage(zombie,info,false)
assert(not state.alert)
hooks.PostEntityTakeDamage(zombie,info,true)
assert(saved[#saved].kind=="witnessed_injury" and not saved[#saved].actor)
take("witnessed_injury")
assert(#sent==1)
now=16
local count=#saved
hooks.PostEntityTakeDamage(me,info,true)
take("hurt")
assert(#saved==count and #sent==2)
now=30
hooks.OnNPCKilled(zombie)
take("npc_death")
now=45
zombie.burning=true
timers["AdavaAI.FireWatch"]()
take("fire")
timers["AdavaAI.FireWatch"]()
assert(not state.alert)
now=50
info.IsExplosionDamage=function() return true end
info.GetDamagePosition=function() return pos(120) end
hooks.PostEntityTakeDamage(entity(120,"prop_physics"),info,true)
take("explosion")
assert(#r.Recent(me)<=3 and not r.Recent(me)[1].attacker)
now=76
assert(not r.Recent(me))
print("Witness visibility, damage, death, hearing, fire, priority, chat limits and expiration passed.")

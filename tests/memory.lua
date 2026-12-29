-- Run from the repository root with LuaJIT. DATA and game objects stay in memory.
local hooks, files, snapshots, clock = {}, {}, {}, 1
local map = "construct"
function CurTime() return clock end
function IsValid(t) return type(t) == "table" and not t.removed end
function isstring(t) return type(t) == "string" end
function isnumber(t) return type(t) == "number" end
function istable(t) return type(t) == "table" end
function CreateConVar() return { GetInt = function() return 16 end } end
function table.Copy(t)
    local result = {}
    for k,v in pairs(t) do result[k] = istable(v) and table.Copy(v) or v end
    return result
end
function table.Count(t)
    local count = 0
    for _ in pairs(t) do count = count + 1 end
    return count
end
math.Clamp = function(v,a,b) return math.max(a, math.min(b,v)) end
string.GetPathFromFilename = function(s) return s:match("(.*/)") end
utf8 = { len = string.len }
isvector, isangle = istable, istable
game = { GetMap = function() return map end, SinglePlayer = function() return false end }
hook = { Add = function(name, id, callback) hooks[name] = callback end, Run = function() end }
timer = { Create = function() end }
concommand = { Add = function() end }
file = {
    Exists = function(path) return files[path] ~= nil end,
    Read = function(path) return files[path] end,
    Write = function(path,data) files[path] = data end,
    CreateDir = function() end
}
util = {
    TableToJSON = function(t)
        snapshots[#snapshots+1] = table.Copy(t)
        return tostring(#snapshots)
    end,
    JSONToTable = function(s) if snapshots[tonumber(s)] then return table.Copy(snapshots[tonumber(s)]) end end,
    IsInWorld = function() return true end, IsValidModel = function() return true end
}
local errors = 0
function ErrorNoHalt() errors = errors + 1 end
function Vector(x,y,z)
    return { x=x, y=y, z=z, DistToSqr=function(self,p) return (self.x-p.x)^2 end }
end
local function noop() end
local fail = true
ents = { Create = function()
    return {
        SetPos = function(self,pos) self.pos=pos end, GetPos = function(self) return self.pos end,
        GetRangeTo = function() return 20 end, IsPlayer = function() return false end,
        CallOnRemove = function(self,key,f) self.cleanup=f end,
        Remove = function(self) self.removed=true self.cleanup(self) end,
        Spawn = function() if fail then error("failed spawn") end end,
        SetAngles=noop, SetModel=noop, Activate=noop, SetNWString=noop
    }
end }
navmesh = { IsLoaded = function() return true end }
AdavaAI = { NPC = { GetDefinition = function(id) return { name=id, model="test" } end },
    Routes = { Plan = function() return { Invalidate=noop } end } }
local root = "adava_ai_core/lua/adava_ai/"
dofile(root .. "sv_manager.lua")
local function reload()
    dofile(root .. "sv_memory.lua")
    return AdavaAI.Memory
end
local api, mem = AdavaAI.NPC, reload()
local pos = Vector(0,0,0)
assert(not api.Spawn("a",pos,{}))
fail = false
local a = assert(api.Spawn("a",pos,{}))
local b = assert(api.Spawn("b",pos,{}))
local duplicate, reason = api.Spawn("a",pos,{})
assert(not duplicate and reason == "Character already active")
a:Remove()
a = assert(api.Spawn("a",pos,{}))
local function player(id)
    return { SteamID64=function() return id end, IsPlayer=function() return true end, IsBot=function() return false end }
end
local p, q = player("76561198000000001"), player("76561198000000002")
local path = "adava_ai/characters/a/" .. p:SteamID64() .. ".json"
local original = util.TableToJSON({version=1, relationship={trust=10, conversations=2, lastContact=123},memory={{player="old"}}})
files[path] = original
assert(mem.Context("a",p).history[1].player=="old")
hooks.ShutDown()
assert(files[path..".v1.json"]==original)
mem.Remember("a",p,"Call me Ada","OK","talk",{{kind="name",value="Ada"},{kind="trait",value="Ada"}},a)
mem.Remember("a",p,"Call me Adam","OK","talk",{{kind="name",value="Adam"},{kind="interest",value="invented"}},a)
assert(mem.Context("a",p).relationship.trust==10)
assert(mem.RecordEvent(a,"hurt",p))
assert(not mem.RecordEvent(a,"hurt",p))
assert(mem.Cautious(a,pos))
assert(mem.RecordEvent(a,"helped",p))
assert(mem.Context("a",p).relationship.trust==0 and mem.Context("a",q).relationship.trust==0)
assert(mem.RecordEvent(a,"met",b))
assert(mem.RecordEvent(a,"hurt",b))
assert(mem.RecordEvent(b,"met",a))
mem.Remember("a",p,"Call this place Lab","OK","talk",{{kind="place",value="Lab"}},a)
for i=1,14 do mem.Remember("a",p,"Hi","Hi","talk") end
assert(mem.RememberPlace(a)==1)
a.pos=Vector(100,0,0)
local reachable = true
AdavaAI.Routes.Plan = function()
    if reachable then return { Invalidate=noop, GetLength=function() return 100 end } end
end
assert(mem.RememberPlace(a)==1)
reachable=false
assert(mem.RememberPlace(a)==2)
a.pos=pos
reachable=true
hooks.ShutDown()
local life = snapshots[tonumber(files["adava_ai/characters/a/life.json"])]
assert(life.relationships.b.trust==-15 and #life.places.construct==2 and life.places.construct[1].name=="Lab")
assert(snapshots[tonumber(files["adava_ai/characters/b/life.json"])].relationships.a.trust==0)
mem = reload()
assert(mem.Context("a",p).relationship.conversations==19 and #mem.Context("a",p).history==12)
mem.Remember("a",p,"My real name is Alex","OK","talk",{{kind="real_name",value="Alex"}},a)
hooks.ShutDown()
mem = reload()
local identities = {}
for _,entry in ipairs(mem.Recall("a",p,a,"What's my real name?")) do
    if entry.kind=="name" or entry.kind=="real_name" then identities[entry.kind]=entry.value end
end
assert(identities.name=="Adam" and identities.real_name=="Alex")
for _,entry in ipairs(mem.Recall("a",q,a,"What's my real name?")) do
    assert(entry.kind~="name" and entry.kind~="real_name")
end
local seen = false
for _,entry in ipairs(mem.Recall("a",p,a,"Lab")) do
    if entry.kind=="hurt" and entry.location=="Lab" and entry.other=="you" then seen=true end
end
assert(seen)
local recall = mem.Recall("a",p,a,"Adam")
assert(#recall<=5 and recall[1].value=="Adam")
for _,item in ipairs(mem.Recall("a",q,a,"Adam")) do assert(not item.value and item.other~="you") end
map="flatgrass"
assert(not mem.Cautious(a,pos) and #mem.Destinations(a)==0)
map="construct"
assert(mem.Cautious(a,pos))
for i=1,140 do
    clock=clock+6
    a.pos=Vector(i*300,0,0)
    mem.RecordEvent(a,"inspected",nil,"item"..i)
end
hooks.ShutDown()
life = snapshots[tonumber(files["adava_ai/characters/a/life.json"])]
assert(#life.experiences==128 and #life.places.construct==64)
clock=clock+5
a.pos=pos
local before = mem.Context("a",p).relationship.trust
local enemy = { GetClass=function() return "npc_zombie" end, IsNPC=function() return true end, IsPlayer=function() return false end }
a.GetClass=function() return "adava_ai_base" end
hooks.PostEntityTakeDamage(a,{GetDamage=function() return 1 end,GetAttacker=function() return enemy end},true)
hooks.PostEntityTakeDamage(enemy,{GetDamage=function() return 1 end,GetAttacker=function() return p end},true)
assert(mem.Context("a",p).relationship.trust==before+5)
-- Witnessing a death is not aggression. A bystander gets only an anonymous recollection.
assert(mem.RecordEvent(a,"player_death",p,"player"))
assert(mem.Context("a",p).relationship.trust==before+5)
hooks.ShutDown()
mem=reload()
for _,speaker in ipairs({p,q}) do
    local found=false
    for _,event in ipairs(mem.Recall("a",speaker,a,"player_death")) do
        if event.kind=="player_death" then
            assert((event.other=="you") == (speaker==p))
            found=true
        end
    end
    assert(found)
end
files[path]="bad"
mem=reload()
assert(not mem.Context("a",p))
hooks.ShutDown()
assert(files[path]=="bad" and errors==1)
print("Spawn, migration, isolation, trust, places, limits and reload passed.")

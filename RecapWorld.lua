-- Monthly recap, the world (RECAP-2-DESIGN.md): time per zone, defeated NPCs and the toughest of them, time in the
-- same group per fellow player, gathered items per profession. Events only, no timer. The combat log is closed to
-- addons in Forever, so defeated NPCs are the player's (or pet's) killing blows (PARTY_KILL) and NPCs the player had
-- as target during combat that die (UNIT_DIED); every GUID counts once. Map, NPC and item IDs count; names are kept
-- for display only. Running intervals live in memory and are settled at changes, the logout and a month change.
local Z,L,A=ZenialCommunity,ZenialCommunity.Logic,ZenialCommunity.Adapter
local R=Z.Recap
if not R then return end
local W={TARGETS_MAX=200,KILL_XP_WINDOW=1,GATHER_WINDOW=5,LOOT_REPEAT=2,SPAN_MAX=86400,party={}}
R.World=W
local ID_MAX=2147483646
local function public(v)if v==nil or not A.Safe(v)then return nil end;return v end
local MAP_TYPE=type(Enum)=="table"and type(Enum.UIMapType)=="table"and Enum.UIMapType or{}
local ZONE,DUNGEON=MAP_TYPE.Zone or 3,MAP_TYPE.Dungeon or 4
-- Gathering spells (wago SpellEffect 1.60.1: open lock of mining or herb nodes, skinning, gathering from creatures).
W.GATHER_SPELLS={}
for _,id in ipairs({2575,2576,2577,2578,2579,3564,10248,1264639,1235230})do W.GATHER_SPELLS[id]="mining"end
for _,id in ipairs({2366,2368,2369,2371,3570,11993,1235236,1312650})do W.GATHER_SPELLS[id]="herbalism"end
for _,id in ipairs({8613,8617,8618,10768})do W.GATHER_SPELLS[id]="skinning"end

-- A small set with a fixed size: the oldest key falls when a new one comes in.
local function ring()return{map={},keys={},n=0}end
local function ringAdd(r,key,value)
    if r.map[key]~=nil then return end
    r.n=r.n+1;local slot=(r.n-1)%W.TARGETS_MAX+1
    local old=r.keys[slot];if old~=nil then r.map[old]=nil end
    r.keys[slot]=key;r.map[key]=value
end
W.targets,W.counted=ring(),ring()

-- Zone: the best map of the player, up to the zone (a dungeon map counts as its own area).
local function currentZone()
    local getInfo=C_Map and C_Map.GetMapInfo
    local map=A.Call(C_Map and C_Map.GetBestMapForUnit,"player")
    for _=1,8 do
        if not L.Int(map,1,ID_MAX)or type(getInfo)~="function"then return nil end
        local info=A.Call(getInfo,map);if not A.PublicTable(info)then return nil end
        local kind=public(info.mapType)
        if kind==ZONE or kind==DUNGEON then local name=public(info.name);return map,L.Text(name,64)and name or nil end
        if type(kind)~="number"or kind<ZONE then return nil end
        map=public(info.parentMapID)
    end
end
local function settleZone(b,now)
    local z=W.zone;if not z then return end
    if now>z.from then R.BumpIn(b,"zones",z.id,math.min(now-z.from,W.SPAN_MAX),z.name)end
    z.from=now
end
local function settleFriends(b,now)
    for name,from in pairs(W.party)do
        if now>from then R.BumpIn(b,"friends",name,math.min(now-from,W.SPAN_MAX))end
        W.party[name]=now
    end
end
R.settleHooks[#R.settleHooks+1]=function(b,now)settleZone(b,now);settleFriends(b,now)end
-- Battlegrounds and arenas give no group time: the group of the place is a random one.
local function inPvP()local _,kind=A.Call(GetInstanceInfo);return kind=="pvp"or kind=="arena"end
-- ZONE_CHANGED_NEW_AREA, PLAYER_ENTERING_WORLD and the session start. Entering a battleground or an arena settles the
-- group time and ends it; leaving reads the group again.
function W.OnZone()
    if not R.live then return end
    local b,now=R.Block();if not b then return end
    settleZone(b,now);settleFriends(b,now)
    local id,name=currentZone()
    W.zone=id and{id=id,name=name,from=now}or nil
    local pvp=inPvP()
    if pvp and not W.pvp then W.party={}end
    local left=W.pvp and not pvp
    W.pvp=pvp
    if left then W.OnRoster()end
end

-- Fellow players of the group by display name (like Z.me.target); companions and the player are left out.
local function members()
    local out={}
    local count=A.Call(GetNumGroupMembers);if not L.Int(count,0,40)then return out end
    local raid=A.Call(IsInRaid)==true
    local prefix,last=raid and"raid"or"party",raid and count or math.min(count-1,4)
    for i=1,last do
        local unit=prefix..i
        if A.Call(UnitIsPlayer,unit)==true and A.Call(UnitIsUnit,unit,"player")~=true then
            local _,full=A.UnitIdentity(unit)
            local name=full or A.Call(UnitName,unit)
            if L.Text(name,64)then out[name]=true end
        end
    end
    return out
end
-- GROUP_ROSTER_UPDATE: the time so far is settled, then the current group is read; nothing in a battleground or arena.
function W.OnRoster()
    if not R.live or W.pvp then return end
    local b,now=R.Block();if not b then return end
    settleFriends(b,now)
    local party={}
    for name in pairs(members())do party[name]=W.party[name]or now end
    W.party=party
end

-- Defeated NPCs. Targets are remembered during combat only (PLAYER_REGEN_DISABLED .. ENABLED).
function W.Remember(unit)
    local guid=A.Call(UnitGUID,unit);if not R.NpcID(guid)or W.targets.map[guid]~=nil then return end
    if A.Call(UnitCanAttack,"player",unit)~=true then return end
    local name=A.Call(UnitName,unit)
    ringAdd(W.targets,guid,L.Text(name,64)and name or false)
end
function W.Kill(guid)
    if W.counted.map[guid]then return end
    local npc=R.NpcID(guid);if not npc then return end
    ringAdd(W.counted,guid,true)
    local name=W.targets.map[guid]or nil
    local b=R.Block();if not b then return end
    R.Add("enemies");R.BumpIn(b,"foes",npc,1,name)
    W.lastKill={id=npc,n=name,at=A.Clock()}
end
function W.OnPartyKill(attacker,victim)
    attacker,victim=public(attacker),public(victim)
    if type(attacker)~="string"or type(victim)~="string"then return end
    local me,pet=A.Call(UnitGUID,"player"),A.Call(UnitGUID,"pet")
    if attacker==me or pet~=nil and attacker==pet then W.Kill(victim)end
end
function W.OnUnitDied(guid)
    guid=public(guid)
    if guid~=nil and W.targets.map[guid]~=nil then W.Kill(guid)end
end
-- The toughest NPC: the most experience within KILL_XP_WINDOW seconds after a counted kill; not at the highest level.
local function readXP()
    local xp,max=A.Call(UnitXP,"player"),A.Call(UnitXPMax,"player")
    if not L.Int(xp,0,R.MAX)or not L.Int(max,0,R.MAX)then return nil end
    return{xp=xp,max=max}
end
local function atMaxLevel(max)
    if max==0 then return true end
    local level,top=A.Call(UnitLevel,"player"),A.Call(GetMaxPlayerLevel)
    return L.Int(level,1,1000)and L.Int(top,1,1000)and level>=top
end
function W.OnXP()
    local now=readXP();local last=W.xp;W.xp=now
    local kill=W.lastKill;W.lastKill=nil
    if not now or not last or not kill or A.Clock()-kill.at>W.KILL_XP_WINDOW or atMaxLevel(now.max)then return end
    local gain=now.xp>=last.xp and now.xp-last.xp or math.max(0,last.max-last.xp)+now.xp
    if gain<1 then return end
    local b,at=R.Block();if not b then return end
    local t=b.toughest
    if not t or gain>t.xp then b.toughest={id=kill.id,n=kill.n,xp=math.min(gain,R.MAX)}end
    b.lastAt=at
end

-- Gathering: a gathering spell of the player marks the next loot window; fishing loot says so itself. Each loot
-- window counts once (LOOT_READY can come twice).
function R.OnGatherSpell(spell)
    local kind=W.GATHER_SPELLS[spell]
    if kind then W.gather={kind=kind,at=A.Clock()}end
end
function W.OnLoot()
    local clock=A.Clock()
    if W.looted and clock-W.looted<W.LOOT_REPEAT then return end
    local g=W.gather;W.gather=nil
    local kind=g and clock-g.at<=W.GATHER_WINDOW and g.kind or nil
    if not kind and A.Call(IsFishingLoot)==true then kind="fishing"end
    if not kind then return end
    W.looted=clock
    local count=A.Call(GetNumLootItems);if not L.Int(count,0,100)then return end
    for slot=1,count do
        local link=A.Call(GetLootSlotLink,slot)
        local id=type(link)=="string"and tonumber(link:match("item:(%d+)"))
        local _,_,quantity=A.Call(GetLootSlotInfo,slot)
        if L.Int(id,1,ID_MAX)and L.Int(quantity,1,100000)then R.Gather(kind,id,quantity)end
    end
end

R.startHooks[#R.startHooks+1]=function()
    W.zone,W.party,W.xp,W.lastKill,W.gather,W.looted,W.pvp=nil,{},readXP(),nil,nil,nil,nil
    W.fighting=A.Call(InCombatLockdown)==true
    W.OnZone();W.OnRoster()
end
-- Registered while the file loads, on the recap's frame (Recap.lua).
R.Listen("ZONE_CHANGED_NEW_AREA",W.OnZone)
R.Listen("PLAYER_ENTERING_WORLD",W.OnZone)
R.Listen("GROUP_ROSTER_UPDATE",W.OnRoster)
R.Listen("PLAYER_REGEN_DISABLED",function()W.fighting=true;W.Remember("target")end)
R.Listen("PLAYER_REGEN_ENABLED",function()W.fighting=false end)
R.Listen("PLAYER_TARGET_CHANGED",function()if W.fighting then W.Remember("target")end end)
R.Listen("PARTY_KILL",W.OnPartyKill)
R.Listen("UNIT_DIED",W.OnUnitDied)
R.Listen("PLAYER_XP_UPDATE",W.OnXP,"player")
R.Listen("LOOT_READY",W.OnLoot)
R.Listen("LOOT_CLOSED",function()W.looted=nil end)

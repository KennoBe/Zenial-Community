-- Profession cooldowns of the guild: transmutes (alchemy), Mooncloth (tailoring) and the salt shaker (leatherworking). The own
-- state is read from the game and goes out as part "C" of the member status (GuildStatus.lua) as the server time at which the
-- cooldown is over (0 = free now). The page Guild > Help shows who can craft now and who soon. Nothing is sent from here and
-- a whisper is only opened (A.Whisper), never sent. The spell and item IDs are checked against the game data (wago.tools).
local Z,L,A=ZenialCommunity,ZenialCommunity.Logic,ZenialCommunity.Adapter
local C={PART="C",READ_GAP=10,FIRST_READ=5,CAST_DELAY=1,MAX_AGE=14*86400,SAME=120,NAMES_MAX=4,TS_MAX=4102444799,
    WRAP=4294967.296,
    LIST={
        {key="T",label="Transmute",spells={17187,17559,17560,17561,17562,17563,17564,17565,17566,11479,11480,25146}},
        {key="M",label="Mooncloth",spells={18560}},
        {key="S",label="Salt shaker",item=15846},
    }}
Z.GuildCooldowns=C
C.rev=0
C.lastSet={}
C.lastRead=-1e9
local BY_KEY,SPELL={},{}
for _,kind in ipairs(C.LIST)do
    BY_KEY[kind.key]=kind
    for _,id in ipairs(kind.spells or{})do SPELL[id]=kind.key end
end
C.BY_KEY=BY_KEY

local function inCombat()return A.Call(InCombatLockdown)==true end
local function known(id)
    for _,fn in ipairs({IsPlayerSpell,IsSpellKnown})do
        if type(fn)=="function"then
            local ok,k=pcall(fn,id)
            if ok and A.Safe(k)and k==true then return true end
        end
    end
    return false
end
-- Seconds until the cooldown ends. The client counts the start in milliseconds with an overflow: a start that lies in the
-- future began before the last restart of the computer, so 2^32 ms are taken off. Never more than the duration.
local function remaining(start,duration)
    if type(start)~="number"or type(duration)~="number"or start~=start or duration~=duration then return nil end
    if duration<=2 or start<=0 then return 0 end -- 2 seconds and less is the global cooldown
    local now=A.Call(GetTime);if type(now)~="number"then return nil end
    while start>now+1 do start=start-C.WRAP end
    local left=start+duration-now
    if left>duration then left=duration end
    return left>0 and left or 0
end
local function spellLeft(id)
    local start,duration
    if C_Spell and type(C_Spell.GetSpellCooldown)=="function"then
        local ok,info=pcall(C_Spell.GetSpellCooldown,id)
        if ok and type(info)=="table"and A.Safe(info.startTime,info.duration)then start,duration=info.startTime,info.duration end
    elseif type(GetSpellCooldown)=="function"then
        local ok,s,d=pcall(GetSpellCooldown,id)
        if ok and A.Safe(s,d)then start,duration=s,d end
    end
    return remaining(start,duration)
end
local function itemLeft(id)
    local count
    if C_Item and type(C_Item.GetItemCount)=="function"then count=A.Call(C_Item.GetItemCount,id)else count=A.Call(GetItemCount,id)end
    if not A.Safe(count)or type(count)~="number"or count<=0 then return nil end
    local get=C_Container and C_Container.GetItemCooldown or GetItemCooldown
    if type(get)~="function"then return nil end
    local ok,s,d=pcall(get,id)
    if not ok or not A.Safe(s,d)then return nil end
    return remaining(s,d)
end

-- Reading the own state ------------------------------------------------------------------------------------------------------------
-- {[key]=ready time (server time, 0 = free now)} of the kinds the character has; unreadable kinds are left out.
function C.Read()
    local out={};local now=A.Now()
    if now<=0 then return out end
    for _,kind in ipairs(C.LIST)do
        local left
        if kind.item then left=itemLeft(kind.item)
        else
            for _,id in ipairs(kind.spells)do
                if known(id)then
                    local l=spellLeft(id)
                    if l==nil then left=nil;break end -- one unreadable spell makes the kind unreadable
                    if not left or l>left then left=l end
                end
            end
        end
        if left~=nil then out[kind.key]=left>0 and now+math.ceil(left)or 0 end
    end
    return out
end
function C.Encode(state)
    local out={}
    for _,kind in ipairs(C.LIST)do
        local ts=state[kind.key];if ts then out[#out+1]=kind.key..ts end
    end
    return table.concat(out)
end
-- {[key]=time} from the text of a part; unknown letters and out-of-range values are dropped.
function C.Parse(text)
    local out={}
    if type(text)~="string"or#text>64 then return out end
    for key,digits in text:gmatch("(%u)(%d+)")do
        local ts=#digits<=11 and tonumber(digits)
        if BY_KEY[key]and ts and ts>=0 and ts<=C.TS_MAX and out[key]==nil then out[key]=ts end
    end
    return out
end
local function sameState(a,b)
    for key,ts in pairs(a)do
        local o=b[key];if o==nil then return false end
        if(ts==0)~=(o==0)or math.abs(ts-o)>C.SAME then return false end
    end
    for key in pairs(b)do if a[key]==nil then return false end end
    return true
end
-- Reads and sets part "C" if something changed beyond the tolerance. Never in combat.
function C.Refresh()
    if inCombat()then return false end
    local GS=Z.GuildStatus;if not GS or not GS.SetOwnPart then return false end
    C.lastRead=A.Clock()
    local state=C.Read()
    if C.set and sameState(state,C.lastSet)then return false end
    local text=C.Encode(state)
    if GS.SetOwnPart(C.PART,text~=""and text or nil)then C.lastSet=state;C.set=true;C.rev=C.rev+1;return true end
    return false
end
-- Asks for a read: at most every READ_GAP seconds, an earlier request stays.
function C.Schedule(delay,force)
    local clock=A.Clock()
    local at=force and clock+(delay or 0)or math.max(clock+(delay or 0),C.lastRead+C.READ_GAP)
    if not C.due or at<C.due then C.due=at end
end
function C.Tick()
    if not C.due or A.Clock()<C.due or inCombat()then return end
    C.due=nil
    C.Refresh()
end
function C.OnEvent(event,...)
    if not Z.db then return end
    if event=="PLAYER_ENTERING_WORLD"then C.set=nil;C.Schedule(C.FIRST_READ,true)
    elseif event=="UNIT_SPELLCAST_SUCCEEDED"then
        local unit,_,spell=...
        if A.Safe(unit,spell)and unit=="player"and SPELL[spell]then C.Schedule(C.CAST_DELAY,true)end
    else C.Schedule(0,false)end
end

-- Display ------------------------------------------------------------------------------------------------------------
local function ownID()return(L.Identity(Z.me and Z.me.target))end
-- One row per kind with data: {key,label,free={{id,name,online,own}},soon=time,target=entry}. Free = ready time passed. Entries
-- older than 14 days do not count. The whisper target is a free member, online ones first, never the own character.
function C.Rows()
    local GS=Z.GuildStatus;if not GS or not GS.All then return{}end
    local H=Z.GuildHelp;local map=H and H.Members and H.Members()
    local now=A.Now();local out={}
    local entries=GS.All()
    for _,kind in ipairs(C.LIST)do
        local row={key=kind.key,label=kind.label,free={}}
        local seen=false
        for _,e in ipairs(entries)do
            local ts=type(e.at)=="number"and now-e.at<=C.MAX_AGE and C.Parse(e.parts and e.parts[C.PART])[kind.key]
            if ts then
                seen=true
                if ts<=now then
                    local m=map and map[e.id]
                    row.free[#row.free+1]={id=e.id,name=m and m.name or e.name,online=e.own==true or(m~=nil and m.online==true),own=e.own==true}
                elseif not row.soon or ts<row.soon then row.soon=ts end
            end
        end
        if seen then
            table.sort(row.free,function(a,b)
                if a.online~=b.online then return a.online end
                if a.own~=b.own then return not a.own end
                return a.name<b.name
            end)
            for _,f in ipairs(row.free)do if not f.own then row.target=f;break end end
            out[#out+1]=row
        end
    end
    return out
end
local function short(name)return(tostring(name):match("^[^-]+"))or tostring(name)end
-- The line of a row: "Free: A, B (+n)" or "Ready again in 3 h".
function C.Text(row)
    if#row.free>0 then
        local names={}
        for i,f in ipairs(row.free)do if i<=C.NAMES_MAX then names[#names+1]=short(f.name)end end
        local text=Z.T("Free: %s",table.concat(names,", "))
        if#row.free>C.NAMES_MAX then text=text.." (+"..(#row.free-C.NAMES_MAX)..")"end
        return text
    end
    local seconds=math.max(0,(row.soon or 0)-A.Now())
    if seconds>=86400 then return Z.T("Ready again in %d d",math.floor(seconds/86400))end
    if seconds>=3600 then return Z.T("Ready again in %d h",math.floor(seconds/3600))end
    return Z.T("Ready again in %d min",math.max(1,math.ceil(seconds/60)))
end
function C.Label(row)return Z.T(row.label)end
-- Whispers the free member a short text from the click; when the game refuses, the whisper opens with the text.
function C.Ask(row)
    local t=type(row)=="table"and row.target
    if not t or type(t.name)~="string"then return false end
    return A.SendWhisper(t.name,Z.T("Hi! Could you help me with %s?",C.Label(row)))~=false
end

if type(CreateFrame)=="function"then
    local frame=CreateFrame("Frame");C.frame=frame
    for _,event in ipairs({"PLAYER_ENTERING_WORLD","SPELL_UPDATE_COOLDOWN","BAG_UPDATE_COOLDOWN"})do pcall(frame.RegisterEvent,frame,event)end
    pcall(frame.RegisterUnitEvent or frame.RegisterEvent,frame,"UNIT_SPELLCAST_SUCCEEDED","player")
    frame:SetScript("OnEvent",function(_,event,...)A.Guard("GuildCooldowns: OnEvent",C.OnEvent,event,...)end)
    local acc=0
    frame:SetScript("OnUpdate",function(_,dt)
        if type(dt)~="number"or not Z.db then return end
        acc=acc+dt
        if acc>=1 then acc=0;A.Guard("GuildCooldowns: Tick",C.Tick)end
    end)
end
return C

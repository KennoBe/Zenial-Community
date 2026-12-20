-- Readiness of the raid group for the raid night: flask, food and elixir of every member (read from the auras by spell ID, the
-- consumables come from the shared BuffData.lua), and a short report of every ZENIAL member in the raid channel (lowest durability
-- of the worn pieces, Drakefire Amulet). Nothing is saved: everything lives in memory and falls away with the group.
--  * Auras are read only for members of the own raid group, only outside of combat (the last state stays), at most one batch every
--    5 seconds and only while the raid night is on screen (RR.Demand). UNIT_AURA only marks the unit, the batch reads it.
--  * The report goes to the RAID channel with the hidden prefix ZENIALRR1, only in a raid group and not during the chat lockdown.
--    Messages (version 1), well below 240 bytes:   1D|<lowest durability 0-100>|<Drakefire Amulet 0 or 1>
--    Heard only from senders who are in the own raid group now; values are checked; one message per sender every 5 seconds.
--    A member without report is "unknown".
local _,NS=...
local Z,L,A=ZenialCommunity,ZenialCommunity.Logic,ZenialCommunity.Adapter
local RR={PREFIX="ZENIALRR1",VERSION=1,SCAN_GAP=5,BATCH=20,RESCAN=60,DEMAND=15,ROSTER_GAP=30,SEND_GAP=10,DURABILITY_GAP=30,RETRY_GAP=30,
    SENDER_GAP=5,OWN_GAP=10,LOW=30,AMULET=16309,CHAT_GAP=3,CHAT_CHARS=250,CHAT_LINES=3,SEGMENT_CHARS=120,MAX_UNITS=40}
Z.RaidReady=RR
RR.players={}      -- identity -> {flask,elixir,food,scanAt,durability,amulet,reportAt}
RR.dirty={}        -- unit token -> true (UNIT_AURA)
RR.stats={sent=0,received=0,rejected=0,scans=0}
local roster={raid=false,list={},ids={},byUnit={},at=-1000}
local demandUntil=-1
local auraOn=false -- UNIT_AURA is registered only while the raid night asks
local nextScan,nextSend,sendPending,lastRaid=0,0,nil,false
local lastSender={}
local rosterDirty=true
local sets
local function inCombat()return A.Call(InCombatLockdown)==true or A.Call(UnitAffectingCombat,"player")==true end

-- ---------------------------------------------------------------------------------------------
-- Consumable data (BuffData.lua is a shared file; the addon table of this addon is the same in every file)
-- ---------------------------------------------------------------------------------------------
local function buildSets()
    local data=NS and NS.BuffData;if type(data)~="table"or type(data.consumables)~="table"then return nil end
    local out={flask={},elixir={},food={}}
    for _,entry in ipairs(data.consumables)do
        local key=type(entry.key)=="string"and entry.key or""
        local group=key=="food"and"food"or entry.one=="flask"and"flask"or key:sub(1,7)=="elixir_"and"elixir"or nil
        if group and type(entry.ranks)=="table"then
            for _,chain in ipairs(entry.ranks)do for _,id in ipairs(chain)do out[group][id]=true end end
        end
    end
    return out
end
function RR.Loaded()
    if not sets then sets=buildSets()end
    return sets~=nil and next(sets.flask)~=nil and next(sets.food)~=nil
end

-- ---------------------------------------------------------------------------------------------
-- Raid roster (identities and unit tokens of the own raid group)
-- ---------------------------------------------------------------------------------------------
local function classOf(unit)
    local _,class=A.Call(UnitClass,unit)
    return type(class)=="string"and#class<=16 and class:match("^%u[%u_]*$")and class or nil
end
local function ownID()local key=A.UnitIdentity("player");return key end
local function rebuild(clock)
    roster={raid=false,list={},ids={},byUnit={},at=clock,unreadable=0}
    if A.Call(IsInRaid)~=true then return end
    local total=A.Call(GetNumGroupMembers)or 0
    if type(total)~="number"or total<1 then return end
    roster.raid=true
    for i=1,math.min(total,RR.MAX_UNITS)do
        local unit="raid"..i
        local key,full=A.UnitIdentity(unit)
        if not key then roster.unreadable=roster.unreadable+1 end
        if key and L.Text(full,113)and not roster.ids[key]then
            local entry={id=key,name=full,unit=unit,classFile=classOf(unit)}
            roster.list[#roster.list+1]=entry;roster.ids[key]=entry;roster.byUnit[unit]=entry
        end
    end
end
-- Rebuilt after GROUP_ROSTER_UPDATE (marked) or after 30 seconds at the latest; never in combat (the last roster stays).
local function refreshRoster(force)
    if inCombat()then return roster end
    local clock=A.Clock()
    if not force and not rosterDirty and clock-roster.at<RR.ROSTER_GAP then return roster end
    rosterDirty=false
    rebuild(clock)
    -- Records of people who are not in the group any more fall away; new ones are read at the next batch. A roster with a name
    -- that could not be read (secret) deletes nothing.
    if roster.unreadable==0 then
        for id in pairs(RR.players)do if not roster.ids[id]then RR.players[id]=nil end end
        for id in pairs(lastSender)do if not roster.ids[id]then lastSender[id]=nil end end
    end
    if roster.raid and not lastRaid then RR.raidSince=A.Now();sendPending="join" end
    if not roster.raid then RR.raidSince=nil end
    lastRaid=roster.raid
    return roster
end
function RR.InRaid()return refreshRoster().raid end
function RR.Roster()return refreshRoster().list end
function RR.RaidSince()return RR.raidSince end
function RR.IsLeader()return A.Call(UnitIsGroupLeader,"player")==true end
function RR.CanReadyCheck()return RR.InRaid()and(A.Call(UnitIsGroupLeader,"player")==true or A.Call(UnitIsGroupAssistant,"player")==true)end

-- ---------------------------------------------------------------------------------------------
-- Auras
-- ---------------------------------------------------------------------------------------------
-- The spell ID of aura number i: id, or nil at the end of the list, or false when it cannot be read.
local function auraSpell(unit,i)
    local modern=C_UnitAuras and C_UnitAuras.GetAuraDataByIndex
    if type(modern)=="function"then
        local ok,data=pcall(modern,unit,i,"HELPFUL")
        if not ok then return false end
        if data==nil then return nil end
        if not A.PublicTable(data)then return false end
        local read,id=pcall(function()return data.spellId end)
        if read and A.Safe(id)and type(id)=="number"then return id end
        return false
    end
    if type(UnitAura)~="function"then return false end
    local r={pcall(UnitAura,unit,i,"HELPFUL")}
    if not r[1]then return false end
    if r[2]==nil then return nil end
    local id=r[11]
    if A.Safe(r[2],id)and type(id)=="number"then return id end
    return false
end
local function scanUnit(entry,clock)
    local rec=RR.players[entry.id];if not rec then rec={};RR.players[entry.id]=rec end
    -- Somebody offline or out of sight cannot be read: the old state stays, without one it is unknown (never a lack).
    if A.Call(UnitIsConnected,entry.unit)==false or A.Call(UnitIsVisible,entry.unit)==false then rec.scanAt=clock;return end
    local found={flask=false,elixir=false,food=false};local unreadable=false
    for i=1,RR.MAX_UNITS do
        local id=auraSpell(entry.unit,i)
        if id==nil then break end
        if id==false then unreadable=true
        else
            if sets.flask[id]then found.flask=true end
            if sets.elixir[id]then found.elixir=true end
            if sets.food[id]then found.food=true end
        end
    end
    for _,field in ipairs({"flask","elixir","food"})do
        if found[field]then rec[field]=true
        elseif not unreadable then rec[field]=false end -- unreadable and not found: the old state stays
    end
    rec.scanAt=clock
    RR.stats.scans=RR.stats.scans+1
end
-- One batch: marked units first, then units without a state, then the ones that are due again. Never in combat.
function RR.Scan(force)
    if not RR.Loaded()or inCombat()then return 0 end
    refreshRoster()
    local clock=A.Clock()
    if not force and clock<nextScan then return 0 end
    local list={};local seen={}
    for unit in pairs(RR.dirty)do
        local entry=roster.byUnit[unit];if entry and not seen[entry.id]then seen[entry.id]=true;list[#list+1]=entry end
    end
    RR.dirty={}
    table.sort(list,function(a,b)return a.id<b.id end)
    local later={}
    for _,entry in ipairs(roster.list)do
        if not seen[entry.id]then
            local rec=RR.players[entry.id]
            if not rec or not rec.scanAt then later[#later+1]={entry,0}
            elseif clock-rec.scanAt>=RR.RESCAN then later[#later+1]={entry,1}end
        end
    end
    table.sort(later,function(a,b)if a[2]~=b[2]then return a[2]<b[2]end;return a[1].id<b[1].id end)
    for _,row in ipairs(later)do list[#list+1]=row[1]end
    if#list==0 then return 0 end
    nextScan=clock+RR.SCAN_GAP
    local n=0
    for i,entry in ipairs(list)do
        if i<=RR.BATCH then scanUnit(entry,clock);n=n+1
        else RR.dirty[entry.unit]=true end -- the rest waits for the next batch
    end
    return n
end
-- The raid night asks for the state; without it nothing is read.
-- On: register UNIT_AURA and mark every unit of the roster, so the state is read in full once (changes in between were not seen).
local function syncAura(on)
    if on==auraOn then return end
    auraOn=on
    local frame=RR.frame;if frame then pcall(on and frame.RegisterEvent or frame.UnregisterEvent,frame,"UNIT_AURA")end
    if on then for _,entry in ipairs(refreshRoster().list)do RR.dirty[entry.unit]=true end end
end
function RR.Demand()
    local clock=A.Clock()
    local first=clock>=demandUntil
    if first then nextScan=0 end
    demandUntil=clock+RR.DEMAND
    syncAura(true)
    if first then A.Guard("RaidReady: Scan",RR.Scan)end
end
local function demanded()return A.Clock()<demandUntil end

-- ---------------------------------------------------------------------------------------------
-- Own report
-- ---------------------------------------------------------------------------------------------
function RR.ReadOwn()
    local lowest=100
    for slot=1,19 do
        local cur,max=A.Call(GetInventoryItemDurability,slot)
        if type(cur)=="number"and type(max)=="number"and max>0 then lowest=math.min(lowest,math.max(0,math.min(100,math.floor(cur*100/max))))end
    end
    local count=A.Call(GetItemCount,RR.AMULET)
    return lowest,type(count)=="number"and count>0
end
function RR.Report()
    local lowest,amulet=RR.ReadOwn()
    return string.format("1D|%d|%d",lowest,amulet and 1 or 0)
end
function RR.Register()
    if RR.registered then return true end
    local fn=C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix
    if type(fn)~="function"then return false end
    local r=A.Call(fn,RR.PREFIX);local e=Enum and Enum.RegisterAddonMessagePrefixResult
    RR.registered=r==true or r~=nil and(r==(e and e.Success or 0)or e~=nil and r==e.DuplicatePrefix)or false
    return RR.registered
end
local function enabled()local db=Z.db;return db and not Z.offlineOnly end
function RR.CanSend()
    if not enabled()or not RR.InRaid()then return false end
    local fn=C_ChatInfo and C_ChatInfo.SendAddonMessage
    return type(fn)=="function"and A.Call(C_ChatInfo.InChatMessagingLockdown)==false
end
-- reason: "join", "ready", "durability". Returns true when a message went out.
function RR.Send(reason)
    if not RR.CanSend()or not RR.Register()then return false end
    local clock=A.Clock()
    local gap=reason=="durability"and RR.DURABILITY_GAP or RR.SEND_GAP
    if clock<nextSend or RR.lastSentAt and clock-RR.lastSentAt<gap then return false end
    local text=RR.Report()
    local called,r=pcall(C_ChatInfo.SendAddonMessage,RR.PREFIX,text,"RAID")
    local e=Enum and Enum.SendAddonMessageResult
    if called and A.Safe(r)and(r==nil or r==true or r==(e and e.Success or 0))then
        RR.lastSentAt=clock;nextSend=clock+RR.SEND_GAP;RR.stats.sent=RR.stats.sent+1;return true
    end
    nextSend=clock+RR.RETRY_GAP
    return false
end

-- ---------------------------------------------------------------------------------------------
-- Reports of others
-- ---------------------------------------------------------------------------------------------
function RR.OnAddon(prefix,text,channel,sender)
    if not A.Safe(prefix)or prefix~=RR.PREFIX or not A.Safe(text,channel,sender)then return false end
    if type(text)~="string"or type(channel)~="string"or type(sender)~="string"or#text>40 or channel~="RAID"then return false end
    if not enabled()then return false end
    local function reject()RR.stats.rejected=RR.stats.rejected+1;return false end
    local id=L.Identity(sender);if not id then return reject()end
    if id==ownID()then return false end
    if not refreshRoster().ids[id]then return reject()end -- only people of the own raid group now
    local dur,amulet=text:match("^1D|(%d%d?%d?)|([01])$")
    if not dur then return reject()end
    dur=tonumber(dur);if not dur or dur<0 or dur>100 then return reject()end
    local clock=A.Clock()
    if lastSender[id]and clock-lastSender[id]<RR.SENDER_GAP then return reject()end
    lastSender[id]=clock
    local rec=RR.players[id];if not rec then rec={};RR.players[id]=rec end
    rec.durability=dur;rec.amulet=amulet=="1";rec.reportAt=clock
    RR.stats.received=RR.stats.received+1
    return true
end

-- ---------------------------------------------------------------------------------------------
-- Reading for the interface
-- ---------------------------------------------------------------------------------------------
-- {flask,elixir,food,durability,amulet,known}; nil values are unknown. The own state is read directly.
function RR.Read(id)
    if id and id==ownID()then
        local now=A.Clock();local own=RR.own
        if not own or now-own.at>=RR.OWN_GAP then
            local lowest,amulet=RR.ReadOwn();own={at=now,durability=lowest,amulet=amulet};RR.own=own
        end
        local rec=RR.players[id]or{}
        return{flask=rec.flask,elixir=rec.elixir,food=rec.food,durability=own.durability,amulet=own.amulet,known=true}
    end
    local rec=RR.players[id]or{}
    return{flask=rec.flask,elixir=rec.elixir,food=rec.food,durability=rec.durability,amulet=rec.amulet,known=rec.reportAt~=nil}
end
-- Summary of the whole raid. withAmulet: the night needs the Drakefire Amulet (Onyxia). `lacking` is sorted by name.
function RR.Summary(withAmulet)
    local out={total=0,checked=0,flask=0,food=0,unknown=0,lacking={},lackingCount=0,flaskChecked=0,foodChecked=0}
    for _,entry in ipairs(RR.Roster())do
        local r=RR.Read(entry.id);out.total=out.total+1
        if r.flask~=nil or r.food~=nil then out.checked=out.checked+1 end
        if r.flask~=nil then out.flaskChecked=out.flaskChecked+1;if r.flask or r.elixir then out.flask=out.flask+1 end end
        if r.food~=nil then out.foodChecked=out.foodChecked+1;if r.food then out.food=out.food+1 end end
        if not r.known then out.unknown=out.unknown+1 end
        local row={id=entry.id,name=entry.name,classFile=entry.classFile,unknown=not r.known}
        if r.flask==false and r.elixir~=true then row.noFlask=true end
        if r.food==false then row.noFood=true end
        if r.known and r.durability and r.durability<RR.LOW then row.lowDurability=r.durability end
        if withAmulet and r.known and r.amulet==false then row.noAmulet=true end
        if row.noFlask or row.noFood or row.lowDurability or row.noAmulet then out.lacking[#out.lacking+1]=row end
    end
    table.sort(out.lacking,function(a,b)
        local x,y=string.lower(a.name),string.lower(b.name)
        if x~=y then return x<y end
        return a.id<b.id
    end)
    out.lackingCount=#out.lacking
    return out
end

-- ---------------------------------------------------------------------------------------------
-- Raid chat: a short text on request (never automatic)
-- ---------------------------------------------------------------------------------------------
local function segment(label,names)
    if#names==0 then return nil end
    local text=label..": "
    local used=0
    for i,name in ipairs(names)do
        local piece=(i>1 and", "or"")..name
        if#text+#piece>RR.SEGMENT_CHARS-(i<#names and 6 or 0)then
            return text.." +"..(#names-used)
        end
        text=text..piece;used=used+1
    end
    return text
end
-- At most three lines of at most 250 characters.
function RR.ChatLines(summary)
    local names={flask={},food={},dur={},amulet={}}
    for _,row in ipairs(summary.lacking)do
        if row.noFlask then names.flask[#names.flask+1]=row.name end
        if row.noFood then names.food[#names.food+1]=row.name end
        if row.lowDurability then names.dur[#names.dur+1]=row.name end
        if row.noAmulet then names.amulet[#names.amulet+1]=row.name end
    end
    local parts={}
    for _,text in ipairs({segment(Z.T('Without flask'),names.flask)or false,segment(Z.T('Without food'),names.food)or false,
        segment(Z.T('Low durability'),names.dur)or false,segment(Z.T('Without Drakefire Amulet'),names.amulet)or false})do
        if text then parts[#parts+1]=text end
    end
    local lines,line={},""
    for _,part in ipairs(parts)do
        if line==""then line=part
        elseif#line+3+#part<=RR.CHAT_CHARS then line=line.." · "..part
        else lines[#lines+1]=line;line=part end
    end
    if line~=""then lines[#lines+1]=line end
    while#lines>RR.CHAT_LINES do table.remove(lines)end
    return lines
end
-- Sends the lines to the raid chat; only called by a click. Returns the number of lines sent.
function RR.SendChat(lines)
    if not RR.InRaid()or type(lines)~="table"then return 0 end
    local clock=A.Clock()
    if RR.lastChat and clock-RR.lastChat<RR.CHAT_GAP then return 0 end
    local api=C_ChatInfo
    local send=type(api)=="table"and api.SendChatMessage or SendChatMessage
    if type(send)~="function"then return 0 end
    local n=0
    for i=1,math.min(#lines,RR.CHAT_LINES)do
        local text=lines[i]
        if type(text)=="string"and text~=""and#text<=255 and pcall(send,text,"RAID")then n=n+1 end
    end
    if n>0 then RR.lastChat=clock end
    return n
end

-- ---------------------------------------------------------------------------------------------
-- Events, tick
-- ---------------------------------------------------------------------------------------------
function RR.OnReadyCheck()RR.readyAt=A.Now();sendPending="ready";return true end
function RR.ReadyAt()return RR.readyAt end
function RR.OnDurability()sendPending=sendPending or"durability";return true end
-- Once a second.
function RR.Tick()
    if not Z.db or not enabled()then return end
    refreshRoster()
    if not roster.raid then sendPending=nil;return end
    if not RR.registered then RR.Register()end
    -- A report waits for the gap and for a free chat; it is dropped when sending is not possible at all.
    if sendPending then
        if not RR.CanSend()then sendPending=nil elseif RR.Send(sendPending)then sendPending=nil end
    end
    if demanded()then A.Guard("RaidReady: Scan",RR.Scan)else syncAura(false)end
end
function RR.OnUnitAura(unit)
    if not demanded()or not A.Safe(unit)or type(unit)~="string"then return end
    if unit:match("^raid%d+$")then RR.dirty[unit]=true end
end
function RR.Reset()
    RR.players={};RR.dirty={};RR.own=nil;RR.readyAt=nil;RR.raidSince=nil;RR.lastSentAt=nil;RR.lastChat=nil
    roster={raid=false,list={},ids={},byUnit={},at=-1000};lastSender={};rosterDirty=true;sendPending=nil;nextScan,nextSend,lastRaid=0,0,false;demandUntil=-1;syncAura(false)
end

if type(CreateFrame)=="function"then
    local frame=CreateFrame("Frame");RR.frame=frame
    for _,event in ipairs({"CHAT_MSG_ADDON","READY_CHECK","UPDATE_INVENTORY_DURABILITY","GROUP_ROSTER_UPDATE"})do pcall(frame.RegisterEvent,frame,event)end
    frame:SetScript("OnEvent",function(_,event,...)
        if not Z.db then return end
        if event=="CHAT_MSG_ADDON"then
            local prefix=...
            if A.Safe(prefix)and prefix==RR.PREFIX then A.Guard("RaidReady: OnAddon",RR.OnAddon,...)end
        elseif event=="UNIT_AURA"then A.Guard("RaidReady: OnUnitAura",RR.OnUnitAura,...)
        elseif event=="READY_CHECK"then A.Guard("RaidReady: OnReadyCheck",RR.OnReadyCheck)
        elseif event=="UPDATE_INVENTORY_DURABILITY"then A.Guard("RaidReady: OnDurability",RR.OnDurability)
        elseif event=="GROUP_ROSTER_UPDATE"then rosterDirty=true end
    end)
    local acc=0
    frame:SetScript("OnUpdate",function(_,dt)
        if type(dt)~="number"or not Z.db then return end
        acc=acc+dt
        if acc>=1 then acc=0;A.Guard("RaidReady: Tick",RR.Tick)end
    end)
end
return RR

-- Realm ticker (REALM-TICKER-DESIGN.md): own epic finds and the maximum level as short-lived public mesh records.
-- Nothing is saved, no Events/Companion topic. The only time source is K.Tick in the 0.25 s step of Main.lua.
local Z,L,A=ZenialCommunity,ZenialCommunity.Logic,ZenialCommunity.Adapter
local K={QUALITY_MIN=4,OWN_MAX=4,OWN_WINDOW=300,SAME_ITEM_GAP=10,GRATS_OWN_MAX=8,
    QUEUE_MAX=8,ENTRY_MAX_AGE=300,ITEM_WAIT=10,SHOW_GAP=20,SEEN_MAX=64,OWN_KEEP=8,
    GRATS_BATCH=8,GRATS_GAP=30,GRATS_NAMES=50,GRATS_FROM_MAX=200,RECENT_MAX=16,
    SCORE_WORLD=70,SCORE_RAID=45,GROUP_MERGE=900,BOSS_TARGET_KEEP=600,BOSS_COMBAT_WINDOW=60,MEMBERS_MAX=8,MEMBERS_BYTES=400}
Z.RealmTicker=K

function K.Initialize()
    K.serial=0;K.own={};K.queue={};K.seen={};K.seenOrder={};K.recent={};K.shown={};K.active=false;K.nextShow=0
    K.recentOrder={};K.nextItemRead=0;K.gratsSent={};K.gratsEvent=nil;K.gratsDue=nil;K.gratsShownAt=nil
    K.bossTarget=nil;K.lastCombat=nil;K.recapBoss=nil
end
K.Initialize()

-- Wire fields. Numbers travel as plain digits; the id stays a string.
local function session(v)return L.Text(v,32)and v:match("^%d+%.%d+%.%d+$")and v or nil end
local function whole(v,min,max)v=type(v)=="string"and#v<=10 and v:match("^%d+$")and tonumber(v);return L.Int(v,min,max)and v or nil end
local function stamp(v)local at=whole(v,1,4102444800);local now=A.Now();return at and at<=now+120 and now-at<=300 and at or nil end
local function eventID(v)return type(v)=="string"and v:match("^%d%d?%d?%d?%d?%d?$")and whole(v,1,999999)and v or nil end

-- A name with given name and surname, as the congratulation target.
local function fullName(v)return L.Text(v,49)and L.Identity(v)and v:find(" ",1,true)and true or false end
local function isBoss(t)return t=="R"or t=="W"end
-- TE: session, at, event number, type (L find / M maximum level / R raid boss / W world boss), value (item ID, level,
-- encounter ID or NPC ID), place (W open world / I instance), map ID, class. R/W only: leader (empty without group),
-- group size, the other ZENIAL players of the group (comma separated, at most 8).
function K.PackEvent(e)
    local f={e.session,e.at,e.id,e.type,e.value,e.ctx,e.mapID or 0,e.classFile or""}
    if isBoss(e.type)then f[9]=e.leader or"";f[10]=e.size;f[11]=table.concat(e.members or{},",")end
    return Z.Network3.Pack(f)
end
-- Field 11: empty or up to 8 full names, no name twice, at most 400 characters. nil when invalid.
local function decodeMembers(v)
    local out,seen={},{}
    if v==""then return out end
    if#v>K.MEMBERS_BYTES then return nil end
    for name in(v..","):gmatch("([^,]*),")do
        local key=fullName(name)and L.Identity(name)
        if not key or seen[key]or#out>=K.MEMBERS_MAX then return nil end
        seen[key]=true;out[#out+1]=name
    end
    return out
end
-- TG: session, at, finder, finder's session, event number.
function K.PackGrats(g)return Z.Network3.Pack({g.session,g.at,g.target,g.targetSession,g.id})end
function K.Decode(kind,wire)
    local f=Z.Network3 and Z.Network3.Unpack(wire);if not f then return nil end
    if kind=="TE"then
        local t=f[4];local boss=isBoss(t)
        if#f~=(boss and 11 or 8)then return nil end
        local s,at,id,ctx,classFile=session(f[1]),stamp(f[2]),eventID(f[3]),f[6],f[8]
        if not s or not at or not id or not(boss or t=="L"or t=="M")or(ctx~="W"and ctx~="I")then return nil end
        local value,mapID=whole(f[5],1,t=="M"and 100 or 10000000),whole(f[7],0,1000000)
        if not value or not mapID or not(classFile==""or#classFile<=16 and classFile:match("^[A-Z_]+$"))then return nil end
        local e={session=s,at=at,id=id,type=t,value=value,ctx=ctx,mapID=mapID,classFile=classFile}
        if boss then
            local leader,size,members=f[9],whole(f[10],1,40),decodeMembers(f[11])
            if not(leader==""or fullName(leader))or not size or not members then return nil end
            e.leader,e.size,e.members=leader,size,members
        end
        return e
    elseif kind=="TG"then
        if#f~=5 then return nil end
        local s,at,target,targetSession,id=session(f[1]),stamp(f[2]),f[3],session(f[4]),eventID(f[5])
        if not s or not at or not id or not targetSession or not L.Text(target,49)or not L.Identity(target)or not target:find(" ",1,true)then return nil end
        return{session=s,at=at,target=target,targetSession=targetSession,id=id}
    end
end
function K.Token(kind,wire)
    local e=K.Decode(kind,wire);if not e then return"?"end
    if kind=="TE"then return e.id end
    return L.Identity(e.target)..":"..e.id
end

-- Same gate as the public profile; the player's own switch comes last.
function K.Sharing()
    local db=Z.db
    return db and not Z.offlineOnly and db.visible and(Z.ui and Z.ui.tickerShare)~=false and true or false
end
-- The one place that sends ticker records: the public mesh (which keeps its own autoDiscovery gate) and the hidden
-- channel. Accepted when either path takes it; a record that arrives over both shows once (see receiveEvent).
local function send(kind,wire,priority,e)
    local mesh=Z.Network3 and Z.Network3.QueuePublic(kind,wire,priority)
    local CB=Z.ChannelBeacon
    local channel=CB and CB.Publish(kind,wire)
    -- A boss kill with many long names can exceed one channel line: the channel gets it with names cut from the end.
    if not channel and CB and CB.State()=="joined"and e and e.members and#e.members>0 then
        local copy,names={},{};for k,v in pairs(e)do copy[k]=v end;for i,v in ipairs(e.members)do names[i]=v end
        copy.members=names
        while not channel and#names>0 do names[#names]=nil;channel=CB.Publish(kind,K.PackEvent(copy))end
    end
    return mesh or channel or nil
end
-- extra (R/W only): {leader=, size=, members=}; members are the other ZENIAL players of the group.
-- Keys of received events and of boss kill groups already handled (bounded list, see receiveEvent).
local function remember(key)
    K.seen[key]=true;K.seenOrder[#K.seenOrder+1]=key
    while#K.seenOrder>K.SEEN_MAX do K.seen[table.remove(K.seenOrder,1)]=nil end
end
-- One card per group: the same boss, the same leader (or the reporter without a leader) within one 15-minute window.
local function groupKey(sender,e)
    return e.type..":"..e.value..":"..(L.Identity(e.leader)or L.Identity(sender))..":"..math.floor(e.at/K.GROUP_MERGE)
end
function K.Report(kind,value,link,extra)
    if not K.Sharing()then return false,"off"end
    local clock=A.Clock();local recent=0
    -- Shared boss kills of other reporters are not sent by the player and do not count here.
    for _,o in ipairs(K.own)do if not o.shared and clock-o.clock<K.OWN_WINDOW then recent=recent+1 end end
    if recent>=K.OWN_MAX then return false,"limit"end
    for _,o in ipairs(K.own)do if o.type==kind and o.value==value and clock-o.clock<K.SAME_ITEM_GAP then return false,"duplicate"end end
    if not session(Z.session)then return false,"network"end
    local id,now=tostring(K.serial+1),A.Now()
    local e={session=Z.session,at=now,id=id,type=kind,value=value,ctx=A.OpenWorld()and"W"or"I",mapID=A.CurrentMapID(),classFile=Z.me and Z.me.classFile or""}
    if isBoss(kind)then
        extra=extra or{}
        -- Without the reporter, no name twice, sorted, at most 8.
        local me,seen,members=L.Identity(Z.me and Z.me.target),{},{}
        for _,name in ipairs(extra.members or{})do local key=fullName(name)and L.Identity(name)
            if key and key~=me and not seen[key]then seen[key]=true;members[#members+1]=name end end
        table.sort(members,function(x,y)return L.Identity(x)<L.Identity(y)end)
        for i=#members,K.MEMBERS_MAX+1,-1 do members[i]=nil end
        e.leader=fullName(extra.leader)and extra.leader or"";e.size=L.Int(extra.size,1,40)and extra.size or 1;e.members=members
    end
    if not send("TE",K.PackEvent(e),5,e)then return false,"network"end
    K.serial=K.serial+1
    if Z.Recap then Z.Recap.Add("tickerReports")end
    table.insert(K.own,1,{id=id,type=kind,value=value,link=link,at=now,clock=clock,count=0,names={},from={},fromCount=0,leader=e.leader,size=e.size,members=e.members})
    for i=#K.own,K.OWN_KEEP+1,-1 do K.own[i]=nil end
    -- Like a shared kill: another report of the same group shows the reporter no card.
    if isBoss(kind)then remember(groupKey(Z.me and Z.me.target,e))end
    return true
end

-- Boss kills (REALM-TICKER-BOSSES-DESIGN.md). Leader, group size and the other ZENIAL players of the group the client
-- knows as online (sorted, without the player).
function K.GroupInfo()
    local total=A.Call(GetNumGroupMembers);total=L.Int(total,0,40)and total or 0
    local units={}
    if total>1 then
        if A.Call(IsInRaid)==true then for i=1,total do units[#units+1]="raid"..i end
        else units[1]="player";for i=1,math.min(4,total-1)do units[#units+1]="party"..i end end
    end
    local me=L.Identity(Z.me and Z.me.target);local leader,members,seen="",{},{}
    for _,unit in ipairs(units)do
        local key,name=A.UnitIdentity(unit)
        if key and not seen[key]then
            seen[key]=true
            if leader==""and A.Call(UnitIsGroupLeader,unit)==true then leader=name end
            local scope=key~=me and Z.me and L.ScopeKey(name,Z.me.realm,Z.me.faction)
            if scope and Z.db and Z.db.peers[scope]and Z.IsOnline(scope)then members[#members+1]=name end
        end
    end
    table.sort(members,function(x,y)return L.Identity(x)<L.Identity(y)end)
    return leader,math.max(1,total),members
end
-- Of the player and the ZENIAL players of the group, the alphabetically first one reports.
function K.IsReporter(members)
    local me=L.Identity(Z.me and Z.me.target);if not me then return false end
    for _,name in ipairs(members or{})do local other=L.Identity(name);if other and other<me then return false end end
    return true
end
local function reportBoss(kind,value)
    local leader,size,members=K.GroupInfo()
    if not K.IsReporter(members)then return false,"other"end
    return K.Report(kind,value,nil,{leader=leader,size=size,members=members})
end
-- The monthly recap counts every raid boss (raidBosses) and world boss (worldBosses) kill of the player, shared or not
-- and whoever reports it; the second event of the same kill is not counted again.
local function recapBoss(kind,value)
    if not Z.Recap then return end
    local clock=A.Clock();local last=K.recapBoss;local key=kind..":"..tostring(value)
    if last and last.key==key and clock-last.clock<=K.BOSS_COMBAT_WINDOW then return end
    K.recapBoss={key=key,clock=clock}
    Z.Recap.Add(kind=="R"and"raidBosses"or"worldBosses")
end
-- ENCOUNTER_END (encounterID, name, difficultyID, groupSize, success) and BOSS_KILL (encounterID, name). A raid boss
-- counts only inside a raid, a world boss only in the open world; the same kill from both events is one report.
function K.OnEncounter(event,...)
    if not A.Safe(...)then return false end
    local id=...
    if event=="ENCOUNTER_END"and select(5,...)~=1 then return false end
    local data=Z.RealmTickerBosses;local boss=L.Int(id,1,10000000)and data and data.encounters[id]
    if not boss then return false end
    local _,instanceType=A.Call(GetInstanceInfo)
    if not(boss.kind=="R"and instanceType=="raid"or boss.kind=="W"and instanceType=="none")then return false end
    recapBoss(boss.kind,id)
    if not K.Sharing()then return false end
    return reportBoss(boss.kind,id)
end
-- Fallback for world bosses without an encounter event: a target the client classifies as world boss in the open
-- world is remembered; its death line (the client's format string UNITDIESOTHER) during combat reports it.
function K.OnTarget()
    if A.Call(UnitClassification,"target")~="worldboss"or not A.OpenWorld()then return end
    local name,guid=A.Call(UnitName,"target"),A.Call(UnitGUID,"target")
    local npc=type(guid)=="string"and tonumber(guid:match("^Creature%-[^%-]*%-[^%-]*%-[^%-]*%-[^%-]*%-(%d+)%-"))
    if not L.Text(name,64)or not L.Int(npc,1,10000000)then return end
    K.bossTarget={name=name,npc=npc,at=A.Clock()}
end
function K.OnCombat()K.lastCombat=A.Clock()end
function K.OnHostileDeath(message)
    local boss=K.bossTarget;if not boss then return false end
    local clock=A.Clock()
    if clock-boss.at>K.BOSS_TARGET_KEEP then K.bossTarget=nil;return false end
    -- In combat now (a long fight), or combat started or ended at most BOSS_COMBAT_WINDOW seconds ago.
    if A.Call(UnitAffectingCombat,"player")~=true and(not K.lastCombat or clock-K.lastCombat>K.BOSS_COMBAT_WINDOW)then return false end
    local _,strings=A.MatchFormat(_G.UNITDIESOTHER,message)
    if not strings or strings[1]~=boss.name then return false end
    K.bossTarget=nil
    local data=Z.RealmTickerBosses;local value=data and data.worldNpcs[boss.npc]or boss.npc
    recapBoss("W",value)
    return reportBoss("W",value)
end

-- CHAT_MSG_LOOT. Cheap rejection first (link, ID, quality); only an epic line is matched against the client's own
-- format strings for the player's loot. Quest rewards, purchases, crafting and trades use other format strings.
-- The monthly recap counts the player's own epic finds before the sharing switch (Recap.lua).
function K.OnLoot(message)
    if not A.Safe(message)or type(message)~="string"then return end
    local id=tonumber(message:match("|Hitem:(%d+)"));if not L.Int(id,1,10000000)then return end
    local quality=A.Call(C_Item and C_Item.GetItemQualityByID,id);local _,link
    if not L.Int(quality,0,20)then _,link,quality=A.Call(C_Item and C_Item.GetItemInfo or GetItemInfo,id)end
    if not L.Int(quality,K.QUALITY_MIN,20)then return end
    if not(A.MatchFormat(_G.LOOT_ITEM_SELF_MULTIPLE,message)or A.MatchFormat(_G.LOOT_ITEM_SELF,message))then return end
    if Z.Recap then Z.Recap.OnEpic(id,quality)end
    if not K.Sharing()then return end
    if not link then _,link=A.Call(C_Item and C_Item.GetItemInfo or GetItemInfo,id)end
    return K.Report("L",id,type(link)=="string"and link or nil)
end
-- PLAYER_LEVEL_UP: only the maximum level of the client is reported.
function K.OnLevel(level)
    local max=A.Call(GetMaxPlayerLevel)
    if A.Safe(level)and L.Int(level,1,100)and L.Int(max,1,100)and level==max then return K.Report("M",level)end
    return false
end

-- Receiving side. Value of an event with the receiver's own item data; nil means it is never shown.
-- The encounter of a raid boss report must be a raid boss here too; a world boss may be unknown ("a world boss").
local function bossRow(kind,value)
    local data=Z.RealmTickerBosses;local row=data and data.encounters[value]
    return row and row.kind==kind and row or nil
end
function K.Score(entry,quality,bindType)
    if entry.type=="M"then return 60 end
    if entry.type=="W"then return K.SCORE_WORLD end
    if entry.type=="R"then return bossRow("R",entry.value)and K.SCORE_RAID or nil end
    if entry.type~="L"or not L.Int(quality,0,20)or quality<K.QUALITY_MIN then return nil end
    if quality>=5 then return 100 end
    if entry.ctx=="W"then return 50 end
    return bindType==2 and 40 or 20
end
-- The more cards in the last hour, the higher the value an event needs.
function K.MinScore(shown)return shown<=3 and 20 or shown<=5 and 40 or shown<=7 and 50 or 100 end
-- Value before any item data: a full queue keeps the more promising events.
local function provisional(e)return e.type=="M"and 60 or e.type=="W"and K.SCORE_WORLD or e.type=="R"and K.SCORE_RAID or e.type=="L"and e.ctx=="W"and 50 or 20 end
-- Boss name in the client's language (German on a German client, otherwise English).
function K.BossName(kind,value)
    local row=bossRow(kind,value)
    if not row then return Z.T("a world boss")end
    return A.Call(GetLocale)=="deDE"and row.de or row.en
end
-- Raid name for a raid boss, the zone of the report for a world boss (like a find).
local function placeName(kind,value,mapID)
    if kind=="R"then
        local row=bossRow("R",value);local map=row and Z.RealmTickerBosses.maps[row.map]
        if not map then return""end
        return A.Call(GetLocale)=="deDE"and map.de or map.en
    end
    if not L.Int(mapID,1,1000000)then return""end
    local info=A.Call(C_Map and C_Map.GetMapInfo,mapID)
    return A.PublicTable(info)and L.Text(info.name,64)and info.name or""
end
local function namesMe(e)
    local me=L.Identity(Z.me and Z.me.target)
    for _,name in ipairs(e.members or{})do if L.Identity(name)==me then return true end end
    return false
end
-- A boss kill that names the player: it becomes a shared own event of the reporter, so the player counts the
-- congratulations to it. No report and no card of its own.
local function receiveShared(sender,e)
    for _,o in ipairs(K.own)do if o.shared and o.id==e.id and o.originSession==e.session and L.Identity(o.origin)==L.Identity(sender)then return end end
    table.insert(K.own,1,{id=e.id,origin=sender,originSession=e.session,shared=true,type=e.type,value=e.value,members=e.members,leader=e.leader,size=e.size,
        count=0,names={},from={},fromCount=0,clock=A.Clock(),at=e.at})
    for i=#K.own,K.OWN_KEEP+1,-1 do K.own[i]=nil end
    remember(groupKey(sender,e))
end
local function receiveEvent(sender,e)
    local boss=isBoss(e.type)
    if boss and namesMe(e)then return receiveShared(sender,e)end
    if Z.ui and Z.ui.ticker==false then return end
    local key=L.Identity(sender)..":"..e.session..":"..e.id
    if K.seen[key]then return end
    remember(key)
    local q=K.queue
    local entry={key=key,origin=sender,session=e.session,id=e.id,type=e.type,value=e.value,ctx=e.ctx,mapID=e.mapID,classFile=e.classFile,at=e.at,clock=A.Clock(),first=provisional(e)}
    if boss then
        local group=groupKey(sender,e)
        if K.seen[group]then return end
        remember(group)
        entry.leader,entry.size,entry.members=e.leader,e.size,e.members
        entry.bossName,entry.placeName=K.BossName(e.type,e.value),placeName(e.type,e.value,e.mapID)
    end
    q[#q+1]=entry
    -- Full: the lowest provisional value goes, on a tie the oldest (the queue is in arrival order).
    if#q>K.QUEUE_MAX then local drop=1;for i=2,#q do if q[i].first<q[drop].first then drop=i end end;table.remove(q,drop)end
    K.active=true
end
-- A congratulation for one of the player's own events of this session, or for a shared boss kill of the reporter
-- (matched by the reporter's name, session and event number); each player counts once.
local function receiveGrats(sender,g)
    local target=L.Identity(g.target)
    local mine=target==L.Identity(Z.me and Z.me.target)and g.targetSession==Z.session
    local own
    for _,o in ipairs(K.own)do
        if o.id==g.id and(o.shared and target==L.Identity(o.origin)and g.targetSession==o.originSession or not o.shared and mine)then own=o;break end
    end
    local who=L.Identity(sender)
    if not own or not who or own.from[who]or own.fromCount>=K.GRATS_FROM_MAX then return end
    own.from[who]=true;own.fromCount=own.fromCount+1;own.count=own.count+1
    if Z.Recap then Z.Recap.Add("tickerGrats")end
    if#own.names<K.GRATS_NAMES then own.names[#own.names+1]=sender end
    K.gratsEvent=own;K.gratsDue=K.gratsDue or math.max(A.Clock()+K.GRATS_BATCH,(K.gratsShownAt or-K.GRATS_GAP)+K.GRATS_GAP);K.active=true
end
-- TE/TG from the public mesh only: the record must be the statement of the validated mesh origin about its own
-- session and time (like the guild name, Network3 receiveGuild). Accepted records never mark the window dirty.
function K.Receive(sender,kind,wire,context)
    local data=K.Decode(kind,wire)
    if not context or not data or context.session~=data.session or context.at~=data.at or L.Identity(context.origin)~=L.Identity(sender)then return false end
    -- The reporter never names himself among the other players of the group.
    for _,name in ipairs(data.members or{})do if L.Identity(name)==L.Identity(sender)then return false end end
    if kind=="TE"then receiveEvent(sender,data)else receiveGrats(sender,data)end
    return true,false
end

-- Name, link, quality and bind type (14th value) of an item; only these four are checked for secret values.
local function readItem(fn,id)local name,link,quality,_,_,_,_,_,_,_,_,_,_,bindType=fn(id);return name,link,quality,bindType end
local function itemInfo(id)
    local fn=C_Item and C_Item.GetItemInfo or GetItemInfo
    if type(fn)~="function"then return nil end
    return A.Call(readItem,fn,id)
end
-- At most every 0.5 s and only for waiting entries without a value. A missing item is requested once and dropped
-- after ITEM_WAIT seconds; an item below epic here is dropped at once.
local function rateWaiting(clock)
    if clock<K.nextItemRead then return end
    K.nextItemRead=clock+.5
    local q=K.queue
    for i=#q,1,-1 do local e=q[i]
        if e.score==nil then
            if e.type=="L"then
                local name,link,quality,bindType=itemInfo(e.value)
                if L.Int(quality,0,20)and type(link)=="string"then
                    e.link,e.name=link,type(name)=="string"and name or nil;e.score=K.Score(e,quality,bindType)
                    if not e.score then table.remove(q,i)end
                else
                    if not e.requested then e.requested=true;if C_Item and type(C_Item.RequestLoadItemDataByID)=="function"then pcall(C_Item.RequestLoadItemDataByID,e.value)end end
                    if clock-e.clock>=K.ITEM_WAIT then table.remove(q,i)end
                end
            else e.score=K.Score(e);if not e.score then table.remove(q,i)end end
        end
    end
end
-- Cards of the last hour; older times are dropped.
local function shownLastHour(clock)
    local list,w=K.shown,0
    for i=1,#list do if clock-list[i]<3600 then w=w+1;list[w]=list[i]end end
    for i=#list,w+1,-1 do list[i]=nil end
    return w
end
-- 0.25 s step of Main.lua. Idle without pending work: no clock, no API call.
function K.Tick()
    if not K.active then return end
    local clock=A.Clock()
    if K.gratsDue and clock>=K.gratsDue then
        local own=K.gratsEvent;K.gratsShownAt,K.gratsDue=clock,nil
        local show=Z.UI and Z.UI.ShowTickerGrats;if show and own then show(own)end
    end
    local q=K.queue
    if#q==0 then K.active=K.gratsDue~=nil;return end
    local now=A.Now()
    for i=#q,1,-1 do if now-q[i].at>K.ENTRY_MAX_AGE then table.remove(q,i)end end
    local _,instanceType=A.Call(GetInstanceInfo)
    if instanceType=="pvp"or instanceType=="arena"then for i=#q,1,-1 do q[i]=nil end;return end
    if A.Call(InCombatLockdown)==true or clock<K.nextShow then return end
    rateWaiting(clock)
    -- The highest value first (on a tie the oldest); below the threshold of the hour it is dropped.
    local limit,best=K.MinScore(shownLastHour(clock))
    repeat
        best=nil;for i,e in ipairs(q)do if e.score and(not best or e.score>q[best].score)then best=i end end
        if not best then return end
        if q[best].score<limit then table.remove(q,best);best=nil end
    until best
    local entry=table.remove(q,best)
    K.recent[entry.key]=entry;K.recentOrder[#K.recentOrder+1]=entry.key
    while#K.recentOrder>K.RECENT_MAX do K.recent[table.remove(K.recentOrder,1)]=nil end
    K.shown[#K.shown+1]=clock;K.nextShow=clock+K.SHOW_GAP
    local show=Z.UI and Z.UI.ShowTicker;if show then show(entry)end
end
-- Click on a card: one congratulation per event, at most GRATS_OWN_MAX within OWN_WINDOW seconds.
function K.Congratulate(key)
    local entry=type(key)=="string"and K.recent[key]
    if not entry or entry.congratulated or not K.Sharing()or not session(Z.session)then return false end
    local clock,list,w=A.Clock(),K.gratsSent,0
    for i=1,#list do if clock-list[i]<K.OWN_WINDOW then w=w+1;list[w]=list[i]end end
    for i=#list,w+1,-1 do list[i]=nil end
    if w>=K.GRATS_OWN_MAX then return false end
    local wire=K.PackGrats({session=Z.session,at=A.Now(),target=entry.origin,targetSession=entry.session,id=entry.id})
    if not send("TG",wire,4)then return false end
    entry.congratulated=true;list[#list+1]=clock;return true
end

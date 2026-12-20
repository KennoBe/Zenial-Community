-- Guild activity (Guild page, view "Activity"): the native guild news of the game plus ZENIAL events of the own guild.
-- Shared events are boss kills (with the guild participants of the run), dungeon runs, battleground visits and level-ups.
-- Nothing personal is ranked. Data is kept per guild in ZenialCommunityDB.guildActivity: events 90 days, at most
-- EVENT_MAX per guild, at most GUILD_MAX guilds; the page only shows the data of the current guild.
-- Exchange: a hidden addon prefix on the GUILD channel, small bundled messages (at most one per MIN_GAP seconds and
-- HOURLY_MAX per hour), only while the profile is visible and the guild membership is confirmed. No raw event stream,
-- no regular full transfer. Own events are always recorded locally. Names of participants are shown and sent only for
-- guild members with a known, visible ZENIAL profile; everybody else counts only as a number.
local Z,L,A=ZenialCommunity,ZenialCommunity.Logic,ZenialCommunity.Adapter
local G={PREFIX="ZENIALGA1",VERSION="1",KEEP_SECONDS=90*86400,EVENT_MAX=500,GUILD_MAX=3,FIRST_MAX=300,NAMES_MAX=8,PEOPLE_KEEP=12,REPORTERS_KEEP=20,
    WINDOW={B=5,D=10800,P=300,U=60},MAX_AGE=1800,FUTURE=120,MIN_GAP=20,HOURLY_MAX=24,QUEUE_MAX=12,MESSAGE_BYTES=240,PER_MESSAGE=4,
    SENDER_WINDOW=600,SENDER_MAX=40,SENDERS_KEEP=200,DAILY_MAX=50,SELF_WINDOW=120,ENCOUNTER_MAX=20000,NEWS_GAP=300,NEWS_MAX=50,LIST_MAX=100,ID_MAX=10000000,PURGE_GAP=3600}
Z.GuildActivity=G
G.rev=0
G.queue={};G.sentAt={};G.senders={};G.daily={};G.nextSend=0;G.nextPurge=0;G.stats={sent=0,received=0,rejected=0}

local function fullName(v)return L.Text(v,49)and L.Identity(v)and v:find(" ",1,true)and not v:find("[,;:|]")and true or false end
local function whole(v,min,max)
    v=type(v)=="string"and#v<=10 and v:match("^%d+$")and tonumber(v)
    return L.Int(v,min,max)and v or nil
end
local function ownKey()return(L.Identity(Z.me and Z.me.target))end
local function ownName()return Z.me and Z.me.target end
-- A guild is told apart by world, faction and name (guilds of other worlds may carry the same name), like the social scope.
local function guildKey(name)
    if type(name)~="string"or name==""or not Z.me then return nil end
    return string.lower((Z.me.realm or""):gsub("%s+",""))..'@'..string.lower(Z.me.faction or"")..'@'..name:lower()
end
G.GuildKey=guildKey
local function currentGuild()
    local S=Z.Social;local name=S and S.GuildName and S.GuildName()
    if type(name)=="string"and name~=""and L.Text(name,64)then return name end
end
function G.Changed()
    G.rev=G.rev+1
    local U=Z.UI;if U and U.OnGuildActivityChanged then A.Guard("GuildActivity view: OnGuildActivityChanged",U.OnGuildActivityChanged)end
end
function G.Revision()return G.rev+(G.news and G.news.rev or 0)end

-- Store --------------------------------------------------------------------------------------------------------------
local function cleanEvent(e)
    if type(e)~="table"or not G.WINDOW[e.k]and e.k~="S"then return nil end
    local max=e.k=="U"and 100 or G.ID_MAX
    if not L.Int(e.v,e.k=="U"and 1 or 0,max)or not L.Int(e.i,0,G.ID_MAX)or not L.Int(e.t,1,4102444800)or not L.Int(e.l,e.t,4102444800)then return nil end
    local out={k=e.k,v=e.v,i=e.i,t=e.t,l=e.l,r=L.Int(e.r,0,999)and e.r or 0,rp={},p={},u=e.u==true,x=L.Int(e.x,0,40)and e.x or 0}
    if type(e.rp)=="table"then for _,key in ipairs(e.rp)do if#out.rp<G.REPORTERS_KEEP and L.Text(key,64)then out.rp[#out.rp+1]=key end end end
    if type(e.p)=="table"then for _,name in ipairs(e.p)do if#out.p<G.PEOPLE_KEEP and fullName(name)then out.p[#out.p+1]=name end end end
    if out.r<#out.rp then out.r=#out.rp end
    return out
end
local function trim(g,now)
    local list,w={},0
    for _,e in ipairs(g.events)do if e.l>=now-G.KEEP_SECONDS then w=w+1;list[w]=e end end
    if#list>G.EVENT_MAX then
        table.sort(list,function(a,b)return a.t>b.t end)
        for i=#list,G.EVENT_MAX+1,-1 do list[i]=nil end
    end
    g.events=list
end
-- Guild tabard (only numbers): e = emblem file ID, ec/bc/kc = emblem, background and border colour (0..1, three places),
-- files = the six tabard file IDs (background, emblem, border; upper and lower). Everything is optional; without a designed
-- tabard there is no logo. The companion draws it on the guild recap.
local LOGO_FILES=6
local function fileId(v)return type(v)=="number"and v==math.floor(v)and v>=1 and v<=10000000 and v or nil end
local function tint(c)
    if type(c)~="table"or not A.PublicTable(c)then return nil end
    local ok,r,g,b=pcall(function()return c.r or c[1],c.g or c[2],c.b or c[3]end)
    if not ok or not A.Safe(r,g,b)then return nil end
    for _,v in ipairs({r,g,b})do if type(v)~="number"or v~=v or v<0 or v>1 then return nil end end
    local function round(v)return math.floor(v*1000+0.5)/1000 end
    return{r=round(r),g=round(g),b=round(b)}
end
local function cleanLogo(raw)
    if type(raw)~="table"then return nil end
    local out={e=fileId(raw.e),ec=tint(raw.ec),bc=tint(raw.bc),kc=tint(raw.kc)}
    if type(raw.files)=="table"then
        local files={}
        for i=1,LOGO_FILES do files[i]=fileId(raw.files[i])or 0 end
        for i=1,LOGO_FILES do if files[i]>0 then out.files=files;break end end
    end
    if not out.e and not out.files then return nil end
    return out
end
-- Reads the tabard of the own guild. The game's return values are not known for certain, so every value is checked.
local function readLogo()
    local raw={}
    local info=GetGuildLogoInfo
    if type(info)=="function"then
        local ok,bg,border,emblem,id=pcall(info)
        if ok and A.Safe(bg,border,emblem,id)then raw.bc,raw.kc,raw.ec,raw.e=bg,border,emblem,id end
    end
    local files=GetGuildTabardFiles
    if type(files)=="function"then
        local got={pcall(files)}
        if got[1]==true then
            local list,safe={},true
            for i=1,LOGO_FILES do list[i]=got[i+1];if not A.Safe(list[i])then safe=false end end
            if safe then raw.files=list;if not fileId(raw.e)then raw.e=list[3]end end
        end
    end
    return cleanLogo(raw)
end
function G.RefreshLogo(g)
    if type(g)~="table"then return end
    local logo=readLogo()
    if logo then g.logo=logo end
end
local function cleanGuild(raw,now)
    local g={name=raw.name,since=L.Int(raw.since,1,4102444800)and raw.since or now,seen=L.Int(raw.seen,1,4102444800)and raw.seen or now,first={},events={}}
    g.logo=cleanLogo(raw.logo)
    if type(raw.first)=="table"then
        local count=0
        for id,t in pairs(raw.first)do if count<G.FIRST_MAX and L.Int(id,1,G.ID_MAX)and L.Int(t,1,4102444800)then g.first[id]=t;count=count+1 end end
    end
    if type(raw.events)=="table"then for _,e in ipairs(raw.events)do local clean=cleanEvent(e);if clean then g.events[#g.events+1]=clean end end end
    trim(g,now)
    return g
end
local function store()
    if Z.offlineOnly then return nil end
    local root=ZenialCommunityDB;if type(root)~="table"then return nil end
    local s=root.guildActivity
    if G.cleaned~=s or type(s)~="table"then
        local now=A.Now()
        local fresh={version=1,guilds={}}
        if type(s)=="table"and s.version==1 and type(s.guilds)=="table"then
            for key,raw in pairs(s.guilds)do
                -- Keys without world and faction are of an older build and are dropped.
                if type(key)=="string"and#key<=160 and key:match("^[^@]*@[^@]*@.+$")and type(raw)=="table"and L.Text(raw.name,64)then fresh.guilds[key]=cleanGuild(raw,now)end
            end
        end
        root.guildActivity=fresh;G.cleaned=fresh;s=fresh
    end
    return s
end
-- The data set of the current guild (created when asked for). Only the guild of the roster is ever used.
function G.Guild(create)
    local name=currentGuild();if not name then return nil end
    local s=store();if not s then return nil end
    local key=guildKey(name);if not key then return nil end
    local g=s.guilds[key]
    if not g then
        if not create then return nil end
        g={name=name,since=A.Now(),seen=A.Now(),first={},events={}};s.guilds[key]=g
        G.RefreshLogo(g)
        local keys={};for k in pairs(s.guilds)do keys[#keys+1]=k end
        while#keys>G.GUILD_MAX do
            local drop;for _,k in ipairs(keys)do if k~=key and(not drop or s.guilds[k].seen<s.guilds[drop].seen)then drop=k end end
            if not drop then break end
            s.guilds[drop]=nil;for i,k in ipairs(keys)do if k==drop then table.remove(keys,i);break end end
        end
    end
    if g.name~=name then g.name=name end
    g.seen=A.Now()
    return g,key
end

-- Merging ------------------------------------------------------------------------------------------------------------
local function peopleSet(e)
    local set={}
    for _,key in ipairs(e.rp)do set[key]=true end
    for _,name in ipairs(e.p)do local key=L.Identity(name);if key then set[key]=true end end
    return set
end
-- ev = {k,v,i,t,p = names of the participants, x = further participants without a name, u = further participants
-- unknown}; reporter = {key,name}.
-- Returns "new", "merged" (another report of the same event) or "duplicate" (the reporter reported it before).
-- The time of a report is the server time of the event itself (not of the sending), so all clients report one kill with
-- nearly the same time. The same event between two reporters:
--   B  same boss and place, at most WINDOW.B seconds apart, unless one side knows all guild participants and none of the
--      other side is among them (two groups at the same moment).
--   D  a run is reported at the first boss its reporter saw, so somebody who joined later reports it later: inside the
--      window, with common participants and as long as no boss of the place fell twice in between.
--   P, U  personal, never merged between two reporters.
-- A reporter who reported the event already counts again only after SELF_WINDOW seconds (a repeated run), a double
-- report inside it (ENCOUNTER_END and BOSS_KILL) is a duplicate.
local function overlaps(a,b)for key in pairs(a)do if b[key]then return true end end;return false end
-- True when every guild participant of the event is known by name.
local function complete(e)return e.u~=true and(e.x or 0)==0 end
-- A boss of the place fell twice between the two times, seen from the participants in set: another run began.
local function bossRepeated(list,place,from,to,set)
    local last={}
    for _,e in ipairs(list)do
        if e.k=="B"and e.i==place and e.t>=from-G.WINDOW.B and e.t<=to+G.WINDOW.B and overlaps(peopleSet(e),set)then
            if last[e.v]then return true end
            last[e.v]=true
        end
    end
    return false
end
local function sameEvent(list,e,ev,mine)
    local apart=math.abs(ev.t-e.t)
    if apart>G.WINDOW[ev.k]then return false end
    local have=peopleSet(e)
    if ev.k=="B"then return overlaps(have,mine)or not(complete(e)or complete(ev))end
    if ev.k=="D"then
        if not overlaps(have,mine)then return false end
        return apart<=G.WINDOW.B or not bossRepeated(list,ev.i,math.min(e.t,ev.t),math.max(e.t,ev.t),mine)
    end
    return false
end
local function ownReported(e)
    local me=ownKey();if not me then return false end
    for _,key in ipairs(e.rp)do if key==me then return true end end
    return false
end
-- First kill of a known raid or world boss since the recording began (this guild's own start, never "ever"). Only an own
-- observation or two independent reporters set it, a single report of somebody else never does.
local function milestone(g,list,e)
    if e.k~="B"then return end
    local data=Z.RealmTickerBosses;local boss=data and data.encounters[e.v]
    if not boss or g.first[e.v]or not(e.r>=2 or ownReported(e))then return end
    local count=0;for _ in pairs(g.first)do count=count+1 end
    if count>=G.FIRST_MAX then return end
    g.first[e.v]=e.t
    list[#list+1]={k="S",v=e.v,i=e.i,t=e.t,l=e.t,r=0,rp={},p={},u=false,x=0}
    if ownReported(e)and Z.GuildChronicle then A.Guard("GuildChronicle: OnFirstKill",Z.GuildChronicle.OnFirstKill,e)end
end
function G.Ingest(g,reporter,ev,now)
    if not G.WINDOW[ev.k]or not reporter or not reporter.key then return nil end
    local names,mine={},{[reporter.key]=true}
    names[1]=reporter.name
    local extra=L.Int(ev.x,0,40)and ev.x or 0
    for _,name in ipairs(ev.p or{})do
        local key=L.Identity(name)
        if key and not mine[key]then
            mine[key]=true
            if#names<G.PEOPLE_KEEP then names[#names+1]=name else extra=math.min(40,extra+1)end
        end
    end
    local incoming={k=ev.k,v=ev.v,i=ev.i,t=ev.t,u=ev.u==true,x=extra}
    local list=g.events
    for index=#list,1,-1 do
        local e=list[index]
        if e.k==ev.k and e.v==ev.v and e.i==ev.i then
            local known=false;for _,key in ipairs(e.rp)do if key==reporter.key then known=true;break end end
            if known then
                if math.abs(ev.t-e.t)<=G.SELF_WINDOW then
                    if ev.t>e.l then e.l=ev.t;return"duplicate",true end
                    return"duplicate"
                end
                -- The own way back into the same run, for instance after a death.
                if ev.k=="D"and sameEvent(list,e,incoming,mine)then return"duplicate"end
            else
                if sameEvent(list,e,incoming,mine)then
                    -- Both reports count the same group: the number of participants is the larger one of the two.
                    local total=math.max(#e.p+(e.x or 0),#names+extra)
                    if#e.rp<G.REPORTERS_KEEP or reporter.key==ownKey()then e.rp[#e.rp+1]=reporter.key end
                    e.r=math.min(999,e.r+1)
                    local seen={};for _,name in ipairs(e.p)do local key=L.Identity(name);if key then seen[key]=true end end
                    for _,name in ipairs(names)do local key=L.Identity(name);if key and not seen[key]and#e.p<G.PEOPLE_KEEP then seen[key]=true;e.p[#e.p+1]=name end end
                    e.t=math.min(e.t,ev.t);e.l=math.max(e.l,ev.t);e.u=e.u and ev.u==true;e.x=math.min(40,math.max(0,total-#e.p))
                    milestone(g,list,e)
                    return"merged",true
                end
            end
        end
    end
    local e={k=ev.k,v=ev.v,i=ev.i,t=ev.t,l=ev.t,r=1,rp={reporter.key},p=names,u=ev.u==true,x=extra}
    list[#list+1]=e
    milestone(g,list,e)
    trim(g,now or A.Now())
    return"new",true
end

-- Sending ------------------------------------------------------------------------------------------------------------
-- The profile must be visible, the exchange allowed and the guild membership confirmed by the client.
-- The guild name the client reports right now must be the one of the roster cache: right after a guild change the
-- cache is still the former guild.
local function guildConfirmed()
    local name=currentGuild();if not name then return nil end
    local live=A.Call(GetGuildInfo,"player")
    if not A.Safe(live)or live~=name then return nil end
    return name
end
G.Confirmed=guildConfirmed
function G.CanShare()
    local db=Z.db
    if not(db and db.consent and db.visible)or Z.offlineOnly then return false end
    if type(IsInGuild)~="function"or not A.Call(IsInGuild)then return false end
    return guildConfirmed()~=nil
end
-- Members of the guild with a known ZENIAL profile that is visible (a hidden profile shows no level), by roster identity.
-- The own character counts while the own profile is visible.
local function visibleSet()
    local set={};local db=Z.db;if not db then return set end
    local me=ownKey();if me and db.visible then set[me]=true end
    local S=Z.Social;if not(S and S.KeyIdentity)then return set end
    local n=0
    for contact in pairs(db.contacts or{})do
        n=n+1;if n>(L.MAX_CONTACTS or 5000)then break end
        if not(db.blocked and db.blocked[contact])then
            local peer=db.peers and db.peers[contact];local data=type(peer)=="table"and peer.data
            if type(data)=="table"and L.Int(data.level,1,100)then
                local id=S.KeyIdentity(contact);if id then set[id]=true end
            end
        end
    end
    return set
end
-- names split into the shown ones (visible profile) and the number of the others.
local function split(names,set)
    local shown,hidden={},0
    for _,name in ipairs(names or{})do
        local key=L.Identity(name)
        if key and set[key]then shown[#shown+1]=name else hidden=hidden+1 end
    end
    return shown,hidden
end
G.VisibleSet,G.Split=visibleSet,split
local function encodeEvent(item)
    local text=table.concat({item.k,item.v,item.i,item.t,item.u and"1"or"0",table.concat(item.p,",")},":")
    if(item.x or 0)>0 then text=text..":"..item.x end
    return text
end
local function enqueue(item)
    local queue=G.queue
    for index,old in ipairs(queue)do
        if old.guild==item.guild and old.k==item.k and old.v==item.v and old.i==item.i and old.t==item.t then queue[index]=item;return end
    end
    queue[#queue+1]=item
    while#queue>G.QUEUE_MAX do table.remove(queue,1)end
end
-- The chat transport is usable (no messaging lockdown). Checked before anything leaves the queue.
local function transportReady()
    local fn=C_ChatInfo and C_ChatInfo.SendAddonMessage
    return type(fn)=="function"and A.Call(C_ChatInfo.InChatMessagingLockdown)==false
end
-- Like the addon transport: older chat implementations return nothing for a message that went out, so nil counts as sent.
local function sendRaw(text)
    if not transportReady()then return false end
    local called,r=pcall(C_ChatInfo.SendAddonMessage,G.PREFIX,text,"GUILD")
    if not called or not A.Safe(r)then return false end
    local e=Enum and Enum.SendAddonMessageResult
    return r==nil or r==true or r==(e and e.Success or 0)
end
function G.Register()
    if G.registered then return true end
    local fn=C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix
    if type(fn)~="function"then return false end
    local r=A.Call(fn,G.PREFIX);local e=Enum and Enum.RegisterAddonMessagePrefixResult
    G.registered=r==true or r~=nil and(r==(e and e.Success or 0)or e~=nil and r==e.DuplicatePrefix)or false
    return G.registered
end
-- Called once per second. Sends at most one bundled message; waits for the gap, the hourly budget and the confirmation.
function G.Tick()
    local clock=A.Clock()
    if clock>=G.nextPurge then
        G.nextPurge=clock+G.PURGE_GAP
        local g=G.Guild(false)
        if g then G.RefreshLogo(g)end
        if g then local before=#g.events;trim(g,A.Now());if#g.events~=before then G.Changed()end end
    end
    local queue=G.queue
    if#queue==0 then return false end
    local now=A.Now();local guild=guildKey(currentGuild())
    for i=#queue,1,-1 do if queue[i].guild~=guild or now-queue[i].t>G.MAX_AGE then table.remove(queue,i)end end
    if#queue==0 or clock<G.nextSend or not G.CanShare()or not G.Register()then return false end
    local sent,w=G.sentAt,0
    for i=1,#sent do if clock-sent[i]<3600 then w=w+1;sent[w]=sent[i]end end
    for i=#sent,w+1,-1 do sent[i]=nil end
    if w>=G.HOURLY_MAX then return false end
    -- Lockdown and budget are checked before the queue is touched; events leave it only when the message went out.
    if not transportReady()then return false end
    local parts,used,count={},#G.VERSION+1,0
    while queue[count+1]and count<G.PER_MESSAGE do
        local text=encodeEvent(queue[count+1])
        if count>0 and used+#text+1>G.MESSAGE_BYTES then break end
        parts[#parts+1]=text;used=used+#text+1;count=count+1
    end
    local text=G.VERSION.."|"..table.concat(parts,";")
    if#text>255 then table.remove(queue,1);return false end
    G.nextSend=clock+G.MIN_GAP
    if sendRaw(text)then
        for _=1,count do table.remove(queue,1)end
        sent[#sent+1]=clock;G.stats.sent=G.stats.sent+1;return true
    end
    G.nextSend=clock+60
    return false
end

-- Own events ---------------------------------------------------------------------------------------------------------
-- The guild members of the group the client can read (always including the player), alphabetical, at most NAMES_MAX with
-- the player kept. Second value: the roster is not loaded, so further guild participants are unknown; third value: the
-- number of guild participants left out by the limit.
function G.Participants()
    local S=Z.Social;local info=S and S.GuildMembers and S.GuildMembers()
    local roster=info and info.loaded and info.members or nil
    local ids={};if roster then for _,m in ipairs(roster)do if m.id then ids[m.id]=true end end end
    local me,myName=ownKey(),ownName()
    local names,seen={myName},{[me or""]=true}
    local total=A.Call(GetNumGroupMembers);total=L.Int(total,0,40)and total or 0
    if roster and total>1 then
        local units={}
        if A.Call(IsInRaid)==true then for i=1,total do units[#units+1]="raid"..i end
        else for i=1,math.min(4,total-1)do units[#units+1]="party"..i end end
        for _,unit in ipairs(units)do
            local key,name=A.UnitIdentity(unit)
            if key and not seen[key]and ids[key]and fullName(name)then seen[key]=true;names[#names+1]=name end
        end
    end
    table.sort(names,function(x,y)return(L.Identity(x)or x)<(L.Identity(y)or y)end)
    local more=math.max(0,#names-G.NAMES_MAX)
    if more>0 then
        for i=#names,G.NAMES_MAX+1,-1 do names[i]=nil end
        local has;for _,n in ipairs(names)do if L.Identity(n)==me then has=true end end
        if not has then names[#names]=myName end
    end
    return names,roster==nil,more
end
function G.Record(k,v,i,names,unknown,more)
    local me,name=ownKey(),ownName()
    if not me or not fullName(name)or not G.WINDOW[k]then return nil end
    local g=G.Guild(true);if not g then return nil end
    local now=A.Now()
    local result,changed=G.Ingest(g,{key=me,name=name},{k=k,v=v,i=i,t=now,p=names or{name},u=unknown,x=more},now)
    if changed then G.Changed()end
    if result=="new"or result=="merged"then
        if G.CanShare()then
            local shown,hidden=split(names or{name},visibleSet())
            enqueue({guild=guildKey(g.name),k=k,v=v,i=i,t=now,p=shown,x=math.min(40,hidden+(more or 0)),u=unknown==true})
        end
    end
    return result
end
local function instanceInfo()local _,kind,_,_,_,_,_,id=GetInstanceInfo();return kind,id end
local function readInstance()
    if type(GetInstanceInfo)~="function"then return nil end
    return A.Call(instanceInfo)
end
-- The stay in a dungeon or raid: a new one starts when the instance is entered again (after a stay outside).
local function enter(kind,id,counted)
    local stay=G.stay
    if not stay or stay.kind~=kind or stay.id~=id then
        G.runs=(G.runs or 0)+1
        stay={kind=kind,id=id,run=G.runs,counted=counted};G.stay=stay
    end
    return stay
end
-- ENCOUNTER_END (encounterID, name, difficultyID, groupSize, success) and BOSS_KILL (encounterID, name). A failed
-- attempt never counts; a kill reported by both events is one event (same reporter inside the window).
function G.OnEncounter(event,...)
    if not A.Safe(...)then return false end
    local id,_,_,_,success=...
    if event=="ENCOUNTER_END"and success~=1 then return false end
    if event~="ENCOUNTER_END"and event~="BOSS_KILL"or not L.Int(id,1,G.ID_MAX)then return false end
    if not currentGuild()then return false end
    local kind,instance=readInstance()
    local names,unknown,more=G.Participants()
    -- The guild progress counts a kill once for the own character (GuildProgress.lua).
    local function progress(result,raid)
        if(result=="new"or result=="merged")and Z.GuildProgress then A.Guard("GuildProgress: OnBoss",Z.GuildProgress.OnBoss,raid,#names-1+more)end
    end
    if kind=="party"or kind=="raid"then
        if not L.Int(instance,1,G.ID_MAX)then return false end
        local stay=enter(kind,instance,false)
        progress(G.Record("B",id,instance,names,unknown,more),kind=="raid")
        -- One dungeon run per stay: further bosses of the same stay add no run, entering again does.
        if kind=="party"and not stay.counted then stay.counted=true;G.Record("D",instance,instance,names,unknown,more)end
        return true
    end
    local data=Z.RealmTickerBosses;local boss=data and data.encounters[id]
    if kind=="none"and boss and boss.kind=="W"then progress(G.Record("B",id,0,names,unknown,more),true);return true end
    return false
end
function G.OnLevel(level)
    if not A.Safe(level)or not L.Int(level,2,100)or not currentGuild()then return false end
    G.Record("U",level,0,nil,false)
    if Z.GuildProgress then A.Guard("GuildProgress: OnLevel",Z.GuildProgress.OnLevel,level)end
    if Z.GuildChronicle then A.Guard("GuildChronicle: OnLevel",Z.GuildChronicle.OnLevel,level)end
    return true
end
-- PLAYER_ENTERING_WORLD (isInitialLogin, isReloadingUi) and ZONE_CHANGED_NEW_AREA: one battleground visit per stay.
function G.OnInstance(reload)
    local kind,id=readInstance()
    if(kind=="party"or kind=="raid")and L.Int(id,1,G.ID_MAX)then
        -- After /reload the stay is the one that was left: its run counts as recorded already.
        if reload==true then enter(kind,id,true)else enter(kind,id,false)end
    else G.stay=nil end
    if not currentGuild()then return false end
    if kind~="pvp"or not L.Int(id,1,G.ID_MAX)then G.pvpStay=nil;return false end
    if G.pvpStay==id then return false end
    G.pvpStay=id
    if reload==true then return false end
    G.Record("P",id,id,nil,false);return true
end

-- Receiving ----------------------------------------------------------------------------------------------------------
-- "1|<events>", events separated by ";": kind:value:place:time:unknown:names[:others] (names separated by ",", others =
-- number of participants without a name).
-- What a client can really report: a dungeon run or battleground visit has the same value and place, a level-up has no
-- place, a boss is a known raid or world boss of the right place, or a boss id of a plausible range (dungeon bosses).
local function plausible(k,v,i)
    if k=="D"or k=="P"then return v>=1 and v==i end
    if k=="U"then return i==0 end
    if k=="B"then
        local data=Z.RealmTickerBosses;local boss=data and data.encounters and data.encounters[v]
        if boss then if boss.kind=="W"then return i==0 end;return i==boss.map end
        return v>=1 and v<=G.ENCOUNTER_MAX and i>=1
    end
    return false
end
function G.Decode(text,now)
    if type(text)~="string"or#text>255 or text:sub(1,#G.VERSION+1)~=G.VERSION.."|"then return nil end
    now=now or A.Now()
    local out={}
    for part in(text:sub(#G.VERSION+2)..";"):gmatch("([^;]*);")do
        if#out>=G.PER_MESSAGE then return nil end
        local k,v,i,t,u,names,rest=part:match("^(%u):(%d+):(%d+):(%d+):([01]):([^:]*)(.*)$")
        if not k or not G.WINDOW[k]then return nil end
        v,i,t=whole(v,k=="U"and 1 or 0,k=="U"and 100 or G.ID_MAX),whole(i,0,G.ID_MAX),whole(t,1,4102444800)
        if not v or not i or not t or t>now+G.FUTURE or now-t>G.MAX_AGE then return nil end
        if not plausible(k,v,i)then return nil end
        local extra=0
        if rest~=""then
            local digits=rest:match("^:(%d+)$");extra=digits and#digits<=2 and tonumber(digits)
            if not extra or not L.Int(extra,1,40)then return nil end
        end
        local list,seen={},{}
        if names~=""then
            for name in(names..","):gmatch("([^,]*),")do
                local key=fullName(name)and L.Identity(name)
                if not key or seen[key]or#list>=G.NAMES_MAX then return nil end
                seen[key]=true;list[#list+1]=name
            end
        end
        out[#out+1]={k=k,v=v,i=i,t=t,u=u=="1",p=list,x=extra}
    end
    return#out>0 and out or nil
end
local function senderAllowed(key,count,clock)
    local s=G.senders;local row=s[key]
    if not row or clock-row.at>G.SENDER_WINDOW then row={at=clock,n=0};s[key]=row end
    if row.n+count>G.SENDER_MAX then return false end
    row.n=row.n+count
    local size=0;for _ in pairs(s)do size=size+1 end
    if size>G.SENDERS_KEEP then for k,r in pairs(s)do if clock-r.at>G.SENDER_WINDOW then s[k]=nil end end end
    return true
end
-- At most DAILY_MAX events per sender and day: a client cannot fill the storage of the guild.
local function dailyAllowed(key,count,now)
    local day=math.floor(now/86400);local d=G.daily;local row=d[key]
    if not row or row.day~=day then
        row={day=day,n=0};d[key]=row
        local size=0;for _ in pairs(d)do size=size+1 end
        if size>G.SENDERS_KEEP*2 then for k,r in pairs(d)do if r.day~=day then d[k]=nil end end end
    end
    if row.n+count>G.DAILY_MAX then return false end
    row.n=row.n+count
    return true
end
-- CHAT_MSG_ADDON on the GUILD channel. The channel itself delivers only guild members; the profile of the receiver does
-- not matter for receiving, the exchange permission does.
function G.OnAddon(prefix,text,channel,sender)
    -- The prefix first: a message of another addon is never looked at any further.
    if not A.Safe(prefix)or prefix~=G.PREFIX then return false end
    if not A.Safe(text,channel,sender)or channel~="GUILD"or type(sender)~="string"then return false end
    local db=Z.db;if not(db and db.consent)or Z.offlineOnly or not guildConfirmed()then return false end
    if type(IsInGuild)~="function"or not A.Call(IsInGuild)then return false end
    local key,name=L.Identity(sender)
    if not key or type(name)~="string"or not name:find(" ",1,true)or key==ownKey()then return false end
    local events=G.Decode(text)
    if not events then G.stats.rejected=G.stats.rejected+1;return false end
    if not senderAllowed(key,#events,A.Clock())or not dailyAllowed(key,#events,A.Now())then G.stats.rejected=G.stats.rejected+1;return false end
    local g=G.Guild(true);if not g then return false end
    local now=A.Now();local changed=false
    for _,ev in ipairs(events)do
        local _,did=G.Ingest(g,{key=key,name=name},ev,now)
        changed=changed or did==true
    end
    G.stats.received=G.stats.received+1
    if changed then G.Changed()end
    return true
end

-- Native guild news --------------------------------------------------------------------------------------------------
-- QueryGuildNews asks the server (at most every NEWS_GAP seconds), GUILD_NEWS_UPDATE delivers. Read defensively: an
-- API or field that is missing or secret leaves the list empty or the entry without a date.
G.news={rows={},rev=0,requestAt=nil,loaded=false}
local function newsText(v)
    if not A.Safe(v)or type(v)~="string"or v==""then return nil end
    v=v:gsub("|c%x%x%x%x%x%x%x%x",""):gsub("|r",""):gsub("|H.-|h(.-)|h","%1"):gsub("|T.-|t",""):gsub("[%z\1-\31\127]"," "):gsub("|","||"):gsub("%s+"," ")
    v=v:match("^%s*(.-)%s*$")
    if v==""then return nil end
    return#v>120 and v:sub(1,120)or v
end
-- The game reports the day as offsets (day and month from 0); only a plausible date in the last year is used.
local function newsEpoch(year,month,day)
    if not(A.Safe(year,month,day)and type(year)=="number"and type(month)=="number"and type(day)=="number")then return nil end
    if year<100 then year=year+2000 end
    local c={year=year,month=month+1,day=day+1,hour=12,min=0,sec=0}
    local T=Z.ScheduleTime;if not(T and T.Valid and T.Valid(c))then return nil end
    local at=T.Epoch(c);local now=A.Now()
    if not at or at>now+86400 or at<now-400*86400 then return nil end
    return at
end
local function newsEntry(info,index)
    if not A.PublicTable(info)then return nil end
    if info.isHeader==true then return nil end
    local who,what=newsText(info.whoText),newsText(info.whatText)
    if not who and not what then return nil end
    return{index=index,who=who,what=what,at=newsEpoch(info.year,info.month,info.day),sticky=info.isSticky==true}
end
local function readNews()
    local C=C_GuildInfo
    local count=A.Call(type(C)=="table"and C.GetNumGuildNews or GetNumGuildNews)
    if not L.Int(count,0,1000)then return nil end
    local rows={}
    for index=1,math.min(count,G.NEWS_MAX)do
        local entry
        if type(C)=="table"and type(C.GetGuildNewsInfo)=="function"then
            entry=newsEntry(A.Call(C.GetGuildNewsInfo,index),index)
        elseif type(GetGuildNewsInfo)=="function"then
            local sticky,header,_,who,what,_,_,_,_,day,month,year=GetGuildNewsInfo(index)
            if header~=true then entry=newsEntry({isSticky=sticky,whoText=who,whatText=what,day=day,month=month,year=year},index)end
        end
        if entry then rows[#rows+1]=entry end
    end
    return rows
end
function G.ReadNews()
    local ok,rows=pcall(readNews)
    if not ok or rows==nil then return false end
    G.news.rows=rows;G.news.loaded=true;G.news.guild=currentGuild();G.news.rev=G.news.rev+1
    return true
end
function G.RequestNews()
    local n=G.news;local clock=A.Clock()
    if n.requestAt and clock<n.requestAt+G.NEWS_GAP then return false end
    n.requestAt=clock
    local C=C_GuildInfo
    if type(C)=="table"and type(C.QueryGuildNews)=="function"then A.Call(C.QueryGuildNews)
    elseif type(QueryGuildNews)=="function"then A.Call(QueryGuildNews)end
    G.ReadNews()
    return true
end
-- A guild change drops the news of the former guild until the new one is read.
function G.OnGuildNews()
    if not G.ReadNews()then return end
    local U=Z.UI;if U and U.OnGuildActivityChanged then A.Guard("GuildActivity view: OnGuildActivityChanged",U.OnGuildActivityChanged)end
end

-- View model ---------------------------------------------------------------------------------------------------------
local PERIODS={{key="week",days=7},{key="month",days=30}}
local function metrics(g,now)
    local out={}
    for _,spec in ipairs({{"U","personal"},{"D","shared"},{"B","shared"},{"P","personal"}})do
        local row={key=spec[1],kind=spec[2]}
        for _,period in ipairs(PERIODS)do
            local from,n,who,count=now-period.days*86400,0,{},0
            for _,e in ipairs(g and g.events or{})do
                if e.k==spec[1]and e.t>=from then
                    n=n+1
                    for _,key in ipairs(e.rp)do if not who[key]then who[key]=true;count=count+1 end end
                end
            end
            -- Nobody reported in the period: no data (never a zero).
            row[period.key]=count>0 and{n=n,reporters=count,days=period.days}or nil
        end
        out[#out+1]=row
    end
    return out
end
-- Characters at the maximum level in the guild list (current state of the roster, not reported level-ups).
local function levels()
    local S=Z.Social;local info=S and S.GuildMembers and S.GuildMembers()
    if not(info and info.loaded)then return nil end
    local max=A.Call(GetMaxPlayerLevel);if not L.Int(max,1,100)then return nil end
    local known,atMax=0,0
    for _,m in ipairs(info.members)do
        if L.Int(m.level,1,100)then known=known+1;if m.level>=max then atMax=atMax+1 end end
    end
    if known==0 then return nil end
    return{max=max,count=atMax,known=known,complete=info.complete==true}
end
-- Entries newest first: ZENIAL events (raid/world boss kills, milestones, maximum level) and the news of the game.
function G.View()
    local g=G.Guild(false);local now=A.Now()
    local data=Z.RealmTickerBosses
    local key=table.concat({tostring(G.rev),tostring(G.news.rev),tostring(G.news.guild),tostring(currentGuild()),math.floor(now/60)},"|")
    if G.viewCache and G.viewCache.key==key then return G.viewCache.view end
    local max=A.Call(GetMaxPlayerLevel)
    local entries={}
    local visible=visibleSet()
    for _,e in ipairs(g and g.events or{})do
        local boss=data and data.encounters[e.v]
        if e.k=="B"and boss and e.t>=now-G.KEEP_SECONDS then
            -- Names only of members with a visible ZENIAL profile; everybody else is a number ("more").
            local shown,hidden=split(e.p,visible)
            entries[#entries+1]={source="ZENIAL",kind="B",at=e.t,id=e.v,boss=boss,count=#shown,names=shown,more=hidden+(e.x or 0),unknown=e.u,reporters=e.r}
        elseif e.k=="S"and boss then
            entries[#entries+1]={source="ZENIAL",kind="S",at=e.t,id=e.v,boss=boss}
        elseif e.k=="U"and L.Int(max,1,100)and e.v>=max then
            entries[#entries+1]={source="ZENIAL",kind="U",at=e.t,level=e.v,name=e.p[1],reporters=e.r}
        end
    end
    -- News of a former guild is never shown.
    local newsRows=G.news.guild==currentGuild()and G.news.rows or{}
    for _,n in ipairs(newsRows)do
        entries[#entries+1]={source="WoW",kind="N",at=n.at or 0,who=n.who,what=n.what,dated=n.at~=nil,order=n.index}
    end
    table.sort(entries,function(a,b)
        if a.at~=b.at then return a.at>b.at end
        if a.source~=b.source then return a.source<b.source end
        if a.order and b.order and a.order~=b.order then return a.order<b.order end
        return(a.id or 0)<(b.id or 0)
    end)
    local total=#entries
    for i=#entries,G.LIST_MAX+1,-1 do entries[i]=nil end
    local view={guild=g and g.name or currentGuild(),since=g and g.since,entries=entries,hidden=math.max(0,total-#entries),
        metrics=metrics(g,now),levels=levels(),newsLoaded=G.news.loaded and G.news.guild==currentGuild(),
        sharing=G.CanShare()}
    G.viewCache={key=key,view=view}
    return view
end

-- Events -------------------------------------------------------------------------------------------------------------
if type(CreateFrame)=="function"then
    local frame=CreateFrame("Frame");G.frame=frame
    for _,event in ipairs({"PLAYER_ENTERING_WORLD","ZONE_CHANGED_NEW_AREA","PLAYER_LEVEL_UP","ENCOUNTER_END","BOSS_KILL","CHAT_MSG_ADDON","GUILD_NEWS_UPDATE"})do pcall(frame.RegisterEvent,frame,event)end
    frame:SetScript("OnEvent",function(_,event,...)
        if not Z.db then return end
        if event=="CHAT_MSG_ADDON"then
            -- Only a message of our own prefix goes any further (the prefix is checked before anything else is touched).
            local prefix=...
            if A.Safe(prefix)and prefix==G.PREFIX then A.Guard("GuildActivity: OnAddon",G.OnAddon,...)end
        elseif event=="ENCOUNTER_END"or event=="BOSS_KILL"then A.Guard("GuildActivity: OnEncounter",G.OnEncounter,event,...)
        elseif event=="PLAYER_LEVEL_UP"then A.Guard("GuildActivity: OnLevel",G.OnLevel,(...))
        elseif event=="GUILD_NEWS_UPDATE"then A.Guard("GuildActivity: OnGuildNews",G.OnGuildNews)
        elseif event=="PLAYER_ENTERING_WORLD"then G.Register();local _,reload=...;A.Guard("GuildActivity: OnInstance",G.OnInstance,reload)
        elseif event=="ZONE_CHANGED_NEW_AREA"then A.Guard("GuildActivity: OnInstance",G.OnInstance,false)end
    end)
    local acc=0
    frame:SetScript("OnUpdate",function(_,dt)
        if type(dt)~="number"or not Z.db then return end
        acc=acc+dt
        if acc>=1 then acc=0;A.Guard("GuildActivity: Tick",G.Tick)end
    end)
end
return G

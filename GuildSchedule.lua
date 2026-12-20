-- Guild appointments: planner events made "For: Guild" (scope GUILD in ScheduledGroups.lua). Only members of the own guild
-- ever hear of them. The public network (ScheduledMesh) never sees a guild event; applications, answers and decisions use the
-- existing direct routes of ScheduledGroups. This file only spreads the event itself inside the guild and keeps what was
-- received, so that an event stays visible while its organizer is offline.
-- Every client sends ONLY its own events, nothing is passed on. Kept per guild in ZenialCommunityDB.guildSchedule (at most
-- STORE_MAX events, until the end of the event); a received event shows only while the guild list says its organizer is a
-- member. Exchange: hidden addon prefix on the GUILD channel, only while the profile is visible and the membership is
-- confirmed (GuildActivity.CanShare). Messages (version 1), at most 240 bytes, only IDs and numbers:
--   1Q|                                       asks for the events once after the login
--   1E|event|revision|part/parts|piece         the record of one own event (ScheduledGroups.RecordGuild) in pieces; only a
--                                             complete set of one revision counts, and only if the record itself is valid
--   1X|event|revision                         the own event is cancelled or withdrawn (final); repeated in the answer to 1Q
--                                             until the planned end, and once more when the profile was just hidden
local Z,L,A=ZenialCommunity,ZenialCommunity.Logic,ZenialCommunity.Adapter
local S=Z.ScheduledGroups
local GS={PREFIX="ZENIALGS1",SEND_GAP=2,HOURLY_MAX=200,MESSAGE_BYTES=240,SENDER_WINDOW=600,SENDER_MAX=250,SENDERS_KEEP=200,
    SEND_TRIES=5,RETRY_GAP=30,HELLO_MIN=20,HELLO_MAX=60,REPLY_MIN=3,REPLY_MAX=40,REPLY_GAP=300,CHANGE_GAP=30,PARTS_MAX=5,ASSEMBLY_MAX=60,ASSEMBLY_TTL=300,
    STORE_MAX=60,PER_OWNER=10,GUILD_MAX=3,CANCELLED_MAX=200,CANCELLED_KEEP=30*86400,QUEUE_MAX=40,PURGE=300,CHECK_GAP=2}
Z.GuildSchedule=GS
GS.stats={sent=0,received=0,rejected=0}
function GS.Random(min,max)return min+(max-min)*math.random()end
-- Everything that belongs to the guild of the moment and lives in memory only.
function GS.Reset()
    GS.queue,GS.senders,GS.assembly,GS.sent,GS.sentX,GS.sentAt,GS.queued,GS.queuedX,GS.reachAt={},{},{},{},{},{},{},{},{}
    GS.joined,GS.helloAt,GS.replyAt,GS.lastReply,GS.nextSend,GS.nextCheck,GS.nextPurge=nil,nil,nil,-10000,0,0,0
end
GS.Reset()

local function fullName(v)return L.Text(v,49)and L.Identity(v)and v:find(" ",1,true)and not v:find("[,;:|]")and true or false end
local function whole(v,min,max)
    if type(v)~="string"or#v>10 or not v:match("^%d+$")then return nil end
    v=tonumber(v);return L.Int(v,min,max)and v or nil
end
local function ownID()return(L.Identity(Z.me and Z.me.target))end
local function changed()
    if S then S.Invalidate()end
    if Z.MarkDirty then Z.MarkDirty("scheduled")end
end

-- The own guild -------------------------------------------------------------------------------------------------------
-- Name of the guild the client confirms right now (nil outside a guild).
function GS.GuildName()
    local G=Z.GuildActivity;return G and G.Confirmed and G.Confirmed()or nil
end
local function keyOf(name)
    local G=Z.GuildActivity;return G and type(name)=="string"and G.GuildKey(name)or nil
end
-- Whether the guild name is the one the player is in right now.
function GS.Matches(name)
    local own=GS.GuildName();local key=keyOf(name)
    return own~=nil and key~=nil and key==keyOf(own)
end
function GS.CanShare()local G=Z.GuildActivity;return G~=nil and G.CanShare()end
-- Members by identity; nil while the list is not loaded.
local mapRev,mapData,mapComplete,mapOnline
local function memberMap()
    local S2=Z.Social;local info=S2 and S2.GuildMembers and S2.GuildMembers()
    if not(info and info.loaded)then return nil end
    if mapRev~=info.revision or not mapData then
        mapData,mapRev,mapComplete,mapOnline={},info.revision,info.complete==true,{}
        -- A row whose name cannot be told apart (no identity, e.g. another world name) may be anybody: such a list proves
        -- nobody's departure. Neither does one that does not show the own character.
        for _,m in ipairs(info.members)do if m.id then mapData[m.id]=true;mapOnline[m.id]=m.online==true else mapComplete=false end end
        if not mapData[ownID()or""]then mapComplete=false end
    end
    return mapData,mapComplete
end
-- Where a character stands against the guild list: member, left (the list is complete and does not show it) or unknown (no
-- list yet, or one with the offline members hidden that does not show it).
function GS.MemberState(key)
    local S2=Z.Social;local id=S2 and S2.KeyIdentity and S2.KeyIdentity(key);local map,complete=memberMap()
    if not map or not id then return"unknown"end
    if map[id]then return"member"end
    return complete and"left"or"unknown"
end
-- Whether the guild list is loaded and complete, and its state number (every new reading of the roster counts).
function GS.ListState()
    local map,complete=memberMap();local info=map and Z.Social.GuildMembers()
    return map~=nil and complete==true,info and info.reads
end
-- Connection to the organizer of a guild event that cannot be reached directly: the existing local-network attempt (a whisper
-- handshake, source "guild": LocalNetwork keeps its own limits for direct routes, probes per minute and blocked players) is
-- asked for him, only while the profile is visible and the guild list shows him online, at most once a minute per organizer.
-- Nothing of the event goes out: the handshake carries a nonce and the reason only.
function GS.Reach(ownerKey,ownerTarget,guildName)
    local db,LN=Z.db,Z.LocalNetwork
    if not(db and db.consent and db.visible)or Z.offlineOnly or type(ownerKey)~="string"or type(ownerTarget)~="string"or db.blocked[ownerKey]then return false end
    if guildName and not GS.Matches(guildName)or not GS.GuildName()then return false end
    local clock=A.Clock();if clock<(GS.reachAt[ownerKey]or 0)then return false end
    local S2=Z.Social;local id=S2 and S2.KeyIdentity and S2.KeyIdentity(ownerKey);memberMap()
    if not(id and mapOnline and mapOnline[id])then return false end
    if not(LN and LN.Enabled and LN.Candidate and LN.Enabled())then return false end
    local n=0;for k,at in pairs(GS.reachAt)do if clock>=at then GS.reachAt[k]=nil else n=n+1 end end
    if n>=64 then return false end
    local B=Z.BattleNetTransport;local oid=L.Identity(ownerTarget)
    if not(B and B.Probe and oid)then return false end
    -- The limits of LocalNetwork hold: direct routes, probes per minute, the list of failed tries. The mesh does not cover it:
    -- it reports the organizer as online, but a route for an application exists only after the handshake.
    if LN.DirectCount()>=LN.MAX_DIRECT then return false end
    local window=LN.probeWindow;while window[1]and clock-window[1]>=60 do table.remove(window,1)end
    if#window>=LN.PROBES_PER_MINUTE or LN.probes[oid]or LN.failed[oid]and clock<LN.failed[oid]then return false end
    GS.reachAt[ownerKey]=clock+60
    local ok=B.Probe("WHISPER",ownerTarget,"local_guild")
    if ok then window[#window+1]=clock;LN.probes[oid]={at=clock,name=ownerTarget,source="guild"}end
    return ok==true
end
-- Whether the member key is on the loaded guild list of the own guild (no list: nobody is).
function GS.IsMember(key)
    local S2=Z.Social;local id=S2 and S2.KeyIdentity and S2.KeyIdentity(key);local map=memberMap()
    return id~=nil and map~=nil and map[id]==true
end
-- The organizer of a received event: on the list; with an incomplete list (offline members hidden) the profile may vouch.
local function listed(ownerKey)
    local S2=Z.Social;local id=S2 and S2.KeyIdentity and S2.KeyIdentity(ownerKey);local map,complete=memberMap()
    if not id or not map then return false end
    if map[id]then return true end
    return not complete and S2.IsGuildMember(ownerKey)==true
end

-- Store ---------------------------------------------------------------------------------------------------------------
local function token(ownerKey,id)return ownerKey..":"..id end
local function cleanEvent(key,raw,now)
    if type(raw)~="table"or not S or not S.internal then return nil end
    local I=S.internal
    if type(raw.roleSlots)~="table"then return nil end
    local e={ownerKey=raw.ownerKey,id=raw.id,revision=raw.revision,contentRevision=raw.contentRevision,status=raw.status,activity=raw.activity,startsAt=raw.startsAt,endsAt=raw.endsAt,note=raw.note or"",
        roleSlots={TANK=raw.roleSlots.TANK,HEALER=raw.roleSlots.HEALER,DAMAGER=raw.roleSlots.DAMAGER}}
    local used=type(raw.used)=="table"and raw.used or{TANK=0,HEALER=0,DAMAGER=0}
    e.used={TANK=used.TANK,HEALER=used.HEALER,DAMAGER=used.DAMAGER}
    if not I.header(e)or e.status~="OPEN"and e.status~="CANCELLED"or not L.Text(e.activity,64)or key~=token(e.ownerKey,e.id)
        or not fullName(raw.ownerTarget)or not L.Int(raw.receivedAt,1,4102444800)or now>0 and e.endsAt<=now then return nil end
    e.ownerTarget=raw.ownerTarget;e.receivedAt=raw.receivedAt
    return e
end
local function cleanGuild(raw,now)
    local g={name=raw.name,seen=L.Int(raw.seen,1,4102444800)and raw.seen or now,events={},cancelled={}}
    if type(raw.events)=="table"then
        local n,owners=0,{};for key,e in pairs(raw.events)do
            local row=n<GS.STORE_MAX and type(key)=="string"and#key<=120 and cleanEvent(key,e,now)or nil
            -- Only open events count against an organizer's limit (cancelled ones are tombstones).
            local open=row and row.status=="OPEN"and 1 or 0
            if row and(owners[row.ownerKey]or 0)+open<=GS.PER_OWNER then owners[row.ownerKey]=(owners[row.ownerKey]or 0)+open;g.events[key]=row;n=n+1 end
        end
    end
    if type(raw.cancelled)=="table"then
        local n=0;for key,c in pairs(raw.cancelled)do
            if n<GS.CANCELLED_MAX and type(key)=="string"and#key<=120 and type(c)=="table"and L.Int(c.rev,1,2147483646)and L.Int(c.at,1,4102444800)and(now==0 or now-c.at<=GS.CANCELLED_KEEP)then
                g.cancelled[key]={rev=c.rev,at=c.at};n=n+1
            end
        end
    end
    return g
end
local function store()
    if Z.offlineOnly then return nil end
    local root=ZenialCommunityDB;if type(root)~="table"then return nil end
    local s=root.guildSchedule
    if GS.cleaned~=s or type(s)~="table"then
        local now,fresh=A.Now(),{version=1,guilds={}}
        if type(s)=="table"and s.version==1 and type(s.guilds)=="table"then
            local count=0
            for key,raw in pairs(s.guilds)do
                if count<GS.GUILD_MAX and type(key)=="string"and#key<=160 and type(raw)=="table"and L.Text(raw.name,64)then fresh.guilds[key]=cleanGuild(raw,now);count=count+1 end
            end
        end
        root.guildSchedule=fresh;GS.cleaned=fresh;s=fresh
    end
    return s
end
GS.Store=store
-- The record of the guild of the moment.
local function guildRecord(create)
    local s=store();local name=GS.GuildName();local key=keyOf(name);if not s or not key then return nil end
    local g=s.guilds[key]
    if not g then
        if not create then return nil end
        g={name=name,seen=A.Now(),events={},cancelled={}};s.guilds[key]=g
        local count=0;for _ in pairs(s.guilds)do count=count+1 end
        while count>GS.GUILD_MAX do
            local drop;for k,other in pairs(s.guilds)do if k~=key and(not drop or other.seen<s.guilds[drop].seen)then drop=k end end
            if not drop then break end
            s.guilds[drop]=nil;count=count-1
        end
    end
    g.seen=A.Now()
    return g,key
end
-- Events that ended and old cancellation marks go; the furthest events go when there are too many.
local function prune(g,now)
    local n=0
    for key,e in pairs(g.events)do if e.endsAt<=now then g.events[key]=nil else n=n+1 end end
    for key,c in pairs(g.cancelled)do if now-c.at>GS.CANCELLED_KEEP then g.cancelled[key]=nil end end
    -- Too many: the cancelled ones go first, then, fairly by organizer, the furthest event of the organizer who has the most.
    local function furthest(filter)
        local best,bestKey;for key,e in pairs(g.events)do
            if filter(e)and(not best or e.startsAt>best.startsAt or e.startsAt==best.startsAt and key>bestKey)then best,bestKey=e,key end
        end
        return bestKey
    end
    while n>GS.STORE_MAX do
        local key=furthest(function(e)return e.status=="CANCELLED"end)
        if not key then
            local counts,top,topCount={},nil,0
            for _,e in pairs(g.events)do counts[e.ownerKey]=(counts[e.ownerKey]or 0)+1 end
            for owner,c in pairs(counts)do if c>topCount or c==topCount and owner>top then top,topCount=owner,c end end
            key=furthest(function(e)return e.ownerKey==top end)
        end
        if not key then break end
        g.events[key]=nil;n=n-1
    end
end

-- The received events as rows for ScheduledGroups.List: only the guild of the moment, only while the organizer is listed.
function GS.List()
    local out={};local db=Z.db;if not(db and db.consent)then return out end
    local g=guildRecord(false);if not g or not memberMap()then return out end
    local now=A.Now()
    for _,e in pairs(g.events)do
        if e.endsAt>now and e.ownerKey~=Z.me.key and listed(e.ownerKey)then
            out[#out+1]={ownerKey=e.ownerKey,ownerTarget=e.ownerTarget,id=e.id,revision=e.revision,contentRevision=e.contentRevision,status=e.status,activity=e.activity,startsAt=e.startsAt,endsAt=e.endsAt,
                note=e.note,roleSlots={TANK=e.roleSlots.TANK,HEALER=e.roleSlots.HEALER,DAMAGER=e.roleSlots.DAMAGER},used={TANK=e.used.TANK,HEALER=e.used.HEALER,DAMAGER=e.used.DAMAGER},
                announcement=true,scope="GUILD",scopeGuild=g.name}
        end
    end
    return out
end

-- Sending ---------------------------------------------------------------------------------------------------------------
-- An item stays in the queue until the game has taken it (see Tick). mark: what to record once it went out.
local function enqueue(tag,text,delay,prefixTag,force,mark)
    local q,key=GS.queue,keyOf(GS.GuildName())
    for i=#q,1,-1 do
        local t=q[i].tag
        if t==tag or prefixTag and t:sub(1,#prefixTag)==prefixTag then table.remove(q,i)end
    end
    while#q>=GS.QUEUE_MAX do table.remove(q,1)end
    q[#q+1]={tag=tag,text=text,due=A.Clock()+(delay or 0),force=force,key=key,mark=mark,tries=0}
end
-- The rest of a set of pieces (or a cancellation) that cannot be sent: gone together, and the event may be queued again.
local function dropSet(item)
    local m=item.mark;local q=GS.queue
    if not m then for i=#q,1,-1 do if q[i]==item then table.remove(q,i)end end;if item.tag=="Q"then GS.helloAt=A.Clock()+300 end;return end -- the question 1Q: asked again later
    for i=#q,1,-1 do if q[i].mark and q[i].mark.id==m.id and q[i].mark.kind==m.kind and q[i].mark.rev==m.rev then table.remove(q,i)end end
    if m.kind=="E"and GS.queued[m.id]==m.rev then GS.queued[m.id]=nil end
    if m.kind=="X"and GS.queuedX[m.id]==m.rev then GS.queuedX[m.id]=nil end
end
-- The own events of this guild, as far as they are still worth announcing.
local function ownEvents()
    local out={};local now=A.Now()
    for _,e in pairs(S.store and S.store.owned or{})do
        if e.scope=="GUILD"and e.endsAt>now and GS.Matches(e.scopeGuild)then out[#out+1]=e end
    end
    table.sort(out,function(a,b)return a.id<b.id end)
    return out
end
local function queueEvent(e)
    local wire=S.RecordGuild(e);if not wire then return false end
    local head="1E|"..e.id.."|"..e.revision.."|"
    local budget=GS.MESSAGE_BYTES-#head-#"9/9|"
    local parts=math.ceil(#wire/budget);if parts<1 or parts>GS.PARTS_MAX then return false end
    local prefix="E:"..e.id..":"
    for i=1,parts do enqueue(prefix..i,head..i.."/"..parts.."|"..wire:sub((i-1)*budget+1,i*budget),0,i==1 and prefix or nil,nil,{kind="E",id=e.id,rev=e.revision,last=i==parts})end
    GS.queued[e.id]=e.revision;GS.sentAt[e.id]=A.Clock()
    return true
end
local function queueCancel(e,force)
    enqueue("X:"..e.id,"1X|"..e.id.."|"..e.revision,0,nil,force,{kind="X",id=e.id,rev=e.revision,last=true})
    GS.queuedX[e.id]=e.revision
end
-- Called by ScheduledGroups.PrivacyChanged once the own guild events were cancelled because the profile was hidden: the
-- guild is told once, also though the profile is hidden now. Never without consent.
function GS.Withdrawn(events)
    local db=Z.db;if not(db and db.consent)or Z.offlineOnly or not GS.GuildName()then return end
    for _,e in ipairs(events)do if GS.Matches(e.scopeGuild)and e.endsAt>A.Now()and GS.sentX[e.id]~=e.revision and GS.queuedX[e.id]~=e.revision then queueCancel(e,true)end end
end
-- What the own events need: new revisions go out (at most every CHANGE_GAP seconds per event), cancellations once.
local function sync(share)
    local clock=A.Clock()
    for _,e in ipairs(ownEvents())do
        if e.status=="OPEN"and S.Published(e)then
            if share and GS.sent[e.id]~=e.revision and GS.queued[e.id]~=e.revision and clock-(GS.sentAt[e.id]or-10000)>=GS.CHANGE_GAP then queueEvent(e)end
        elseif e.status=="CANCELLED"and share and GS.sentX[e.id]~=e.revision and GS.queuedX[e.id]~=e.revision then queueCancel(e)end
    end
end
-- The answer to a question after the login: the own open events and the own cancellations that still matter. With a hidden
-- profile (consent given) only the cancellations are answered, never an open event.
local function answer(share)
    for _,e in ipairs(ownEvents())do
        if e.status=="OPEN"and S.Published(e)then if share then queueEvent(e)end
        elseif e.status=="CANCELLED"then queueCancel(e,not share)end
    end
end
local function hasOwn(share)
    for _,e in ipairs(ownEvents())do if share and e.status=="OPEN"and S.Published(e)or e.status=="CANCELLED"then return true end end
    return false
end

local function transportReady()
    local fn=C_ChatInfo and C_ChatInfo.SendAddonMessage
    return type(fn)=="function"and A.Call(C_ChatInfo.InChatMessagingLockdown)==false
end
local function send(text,clock)
    GS.nextSend=clock+GS.SEND_GAP
    local called,r=pcall(C_ChatInfo.SendAddonMessage,GS.PREFIX,text,"GUILD")
    local e=Enum and Enum.SendAddonMessageResult
    if called and A.Safe(r)and(r==nil or r==true or r==(e and e.Success or 0))then
        GS.sentTimes=GS.sentTimes or{};GS.sentTimes[#GS.sentTimes+1]=clock;GS.stats.sent=GS.stats.sent+1;return true
    end
    GS.nextSend=clock+30
    return false
end
function GS.Register()
    if GS.registered then return true end
    local fn=C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix
    if type(fn)~="function"then return false end
    local r=A.Call(fn,GS.PREFIX);local e=Enum and Enum.RegisterAddonMessagePrefixResult
    GS.registered=r==true or r~=nil and(r==(e and e.Success or 0)or e~=nil and r==e.DuplicatePrefix)or false
    return GS.registered
end
function GS.Tick()
    local G=Z.GuildActivity;if not Z.db or not G or not S or not S.store then return false end
    local clock=A.Clock()
    local db=Z.db;if not db.consent or Z.offlineOnly then return false end
    local name=GS.GuildName();local gkey=keyOf(name)
    if not gkey then return false end
    if GS.guildKey~=gkey then local first=GS.guildKey==nil;GS.guildKey=gkey;if not first then GS.Reset()end end
    if not GS.Register()then return false end
    local share=G.CanShare()
    if share and not GS.joined then GS.joined=clock;GS.helloAt=clock+GS.Random(GS.HELLO_MIN,GS.HELLO_MAX)end
    if clock>=GS.nextCheck then
        GS.nextCheck=clock+GS.CHECK_GAP
        sync(share)
        if clock>=GS.nextPurge then
            GS.nextPurge=clock+GS.PURGE
            for id,row in pairs(GS.senders)do if clock-row.at>GS.SENDER_WINDOW then GS.senders[id]=nil end end
            for key,asm in pairs(GS.assembly)do if clock-asm.at>GS.ASSEMBLY_TTL then GS.assembly[key]=nil end end
            local g=guildRecord(false);if g then prune(g,A.Now())end
        end
    end
    if share and GS.helloAt and clock>=GS.helloAt then GS.helloAt=nil;enqueue("Q","1Q|",0)end
    if GS.replyAt and clock>=GS.replyAt then GS.replyAt=nil;GS.lastReply=clock;answer(share)end
    if clock<GS.nextSend or not transportReady()then return false end
    local sent,w=GS.sentTimes or{},0
    for i=1,#sent do if clock-sent[i]<3600 then w=w+1;sent[w]=sent[i]end end
    for i=#sent,w+1,-1 do sent[i]=nil end
    GS.sentTimes=sent
    if w>=GS.HOURLY_MAX then return false end
    local q=GS.queue
    for index=#q,1,-1 do if q[index].key~=gkey then table.remove(q,index)end end -- something for the guild of before: never to this one
    -- The first item the profile allows goes; it leaves the queue only when the game has taken it. A refused one is tried again
    -- after a pause, a few times; then it and the rest of its set are dropped (the event is queued again later).
    for index,item in ipairs(q)do
        if item.force or share then
            if item.due>clock then return false end
            if send(item.text,clock)then
                table.remove(q,index)
                local m=item.mark
                if m and m.last then
                    if m.kind=="E"then GS.sent[m.id]=m.rev;if GS.queued[m.id]==m.rev then GS.queued[m.id]=nil end
                    else GS.sentX[m.id]=m.rev;if GS.queuedX[m.id]==m.rev then GS.queuedX[m.id]=nil end end
                end
                return true
            end
            item.tries=(item.tries or 0)+1
            if item.tries>=GS.SEND_TRIES then dropSet(item)else item.due=clock+GS.RETRY_GAP end
            return false
        end
    end
    return false
end

-- Receiving -------------------------------------------------------------------------------------------------------------
local function senderAllowed(id,clock)
    local s=GS.senders;local row=s[id]
    if not row or clock-row.at>GS.SENDER_WINDOW then
        local n=0;for _ in pairs(s)do n=n+1 end;if not row and n>=GS.SENDERS_KEEP then return false end
        row={at=clock,n=0};s[id]=row
    end
    if row.n>=GS.SENDER_MAX then return false end
    row.n=row.n+1;return true
end
local function receiveEvent(g,ownerKey,ownerTarget,body)
    local eventID,rev,part,parts,piece=body:match("^(%d+%.%d+)|(%d+)|(%d+)/(%d+)|(.+)$")
    rev,part,parts=whole(rev,1,2147483646),whole(part,1,GS.PARTS_MAX),whole(parts,1,GS.PARTS_MAX)
    if not eventID or#eventID>32 or not rev or not part or not parts or part>parts then return false end
    local tok=token(ownerKey,eventID)
    -- A cancellation is final; an older or the same revision changes nothing.
    if g.cancelled[tok]then return true end
    local known=g.events[tok];if known and known.revision>=rev then return true end
    local wire
    if parts==1 then wire=piece -- a set of one piece needs no place in the table of unfinished sets
    else
        local key=ownerKey.."|"..eventID;local asm=GS.assembly[key]
        if not asm or rev>asm.rev or asm.n~=parts then
            if not asm then
                -- Unfinished sets: at most PER_OWNER per sender (its oldest makes room), and a full table is cleared of the sender
                -- who holds the most, so one sender can never use up the places of the others.
                local counts,mine,oldest,total={},0
                for k,other in pairs(GS.assembly)do
                    counts[other.owner]=(counts[other.owner]or 0)+1;total=(total or 0)+1
                    if other.owner==ownerKey then mine=mine+1;if not oldest or other.at<GS.assembly[oldest].at then oldest=k end end
                end
                if mine>=GS.PER_OWNER then GS.assembly[oldest]=nil;total=total-1
                elseif(total or 0)>=GS.ASSEMBLY_MAX then
                    local top;for owner,c in pairs(counts)do if not top or c>counts[top]or c==counts[top]and owner>top then top=owner end end
                    local drop;for k,other in pairs(GS.assembly)do if other.owner==top and(not drop or other.at<GS.assembly[drop].at)then drop=k end end
                    if drop then GS.assembly[drop]=nil end
                end
            end
            asm={rev=rev,n=parts,got={},at=A.Clock(),owner=ownerKey};GS.assembly[key]=asm
        elseif rev<asm.rev then return true end
        asm.got[part]=piece;asm.at=A.Clock()
        for i=1,asm.n do if not asm.got[i]then return true end end
        GS.assembly[key]=nil
        wire=table.concat(asm.got,"",1,asm.n)
    end
    local e=S.DecodeRecord(wire)
    if not e or e.id~=eventID or e.revision~=rev or e.status~="OPEN"or e.endsAt<=A.Now()then return false end
    if not known then
        local mine=0;for _,other in pairs(g.events)do if other.ownerKey==ownerKey and other.status=="OPEN"then mine=mine+1 end end
        if mine>=GS.PER_OWNER then return false end
    end
    g.events[tok]={ownerKey=ownerKey,ownerTarget=ownerTarget,id=e.id,revision=e.revision,contentRevision=e.contentRevision,status="OPEN",activity=e.activity,startsAt=e.startsAt,endsAt=e.endsAt,
        note=e.note or"",roleSlots={TANK=e.roleSlots.TANK,HEALER=e.roleSlots.HEALER,DAMAGER=e.roleSlots.DAMAGER},used={TANK=e.used.TANK,HEALER=e.used.HEALER,DAMAGER=e.used.DAMAGER},receivedAt=A.Now()}
    prune(g,A.Now());changed();return true
end
local function receiveCancel(g,ownerKey,body)
    local eventID,rev=body:match("^(%d+%.%d+)|(%d+)$");rev=whole(rev,1,2147483646)
    if not eventID or#eventID>32 or not rev then return false end
    local tok=token(ownerKey,eventID);local now=A.Now()
    local c=g.cancelled[tok]
    if not c then
        local n=0;for _ in pairs(g.cancelled)do n=n+1 end
        if n>=GS.CANCELLED_MAX then
            local drop;for k,other in pairs(g.cancelled)do if not drop or other.at<g.cancelled[drop].at then drop=k end end
            g.cancelled[drop]=nil
        end
        g.cancelled[tok]={rev=rev,at=now}
    elseif rev>c.rev then c.rev,c.at=rev,now end
    local e=g.events[tok]
    if e then e.status="CANCELLED";if rev>e.revision then e.revision=rev end end
    changed();return true
end
function GS.OnAddon(prefix,text,channel,sender)
    if not A.Safe(prefix)or prefix~=GS.PREFIX or not A.Safe(text,channel,sender)or channel~="GUILD"or type(sender)~="string"then return false end
    local db,G=Z.db,Z.GuildActivity
    if not(db and db.consent)or Z.offlineOnly or not G or not G.Confirmed()or type(text)~="string"or#text>GS.MESSAGE_BYTES or not S or not S.store then return false end
    local id,name=L.Identity(sender);if not id or not fullName(name)or id==ownID()then return false end
    local clock=A.Clock()
    if not senderAllowed(id,clock)then GS.stats.rejected=GS.stats.rejected+1;return false end
    local kind,body=text:match("^1(%u)|(.*)$")
    if not(kind=="Q"or kind=="E"or kind=="X")then
        -- Unknown kinds of later versions are ignored without a count of errors.
        if not text:match("^%d%u|")then GS.stats.rejected=GS.stats.rejected+1 end
        return false
    end
    -- The channel itself shows that the sender is a member right now. Only a complete list that does not show him rejects the
    -- message; with the offline members hidden the list cannot tell and the message counts (shown once he is on the list).
    local map,complete=memberMap()
    if map and complete and not map[id]then GS.stats.rejected=GS.stats.rejected+1;return false end
    local ownerKey=Z.ResolvePeerKey(sender)
    -- An operation of the own (application or sign-off) is waiting for this organizer: a sign of life from him is the moment to
    -- ask for a direct connection (at most once a minute).
    if ownerKey and S.store and S.store.following then
        for _,r in pairs(S.store.following)do if r.ownerKey==ownerKey and r.pending and r.snapshot.scope=="GUILD"then GS.Reach(ownerKey,name,r.snapshot.scopeGuild);break end end
    end
    if kind=="Q"then
        if body~=""then GS.stats.rejected=GS.stats.rejected+1;return false end
        GS.stats.received=GS.stats.received+1
        -- A question shortly after the last answer is answered later, not dropped (a login two minutes after another one still learns everything).
        if hasOwn(G.CanShare())and not GS.replyAt then GS.replyAt=math.max(clock,GS.lastReply+GS.REPLY_GAP)+GS.Random(GS.REPLY_MIN,GS.REPLY_MAX)end
        return true
    end
    if not ownerKey or db.blocked[ownerKey]or ownerKey==Z.me.key then GS.stats.rejected=GS.stats.rejected+1;return false end
    local g=guildRecord(true);if not g then return false end
    local ok
    if kind=="E"then ok=receiveEvent(g,ownerKey,name,body)else ok=receiveCancel(g,ownerKey,body)end
    if ok then GS.stats.received=GS.stats.received+1 else GS.stats.rejected=GS.stats.rejected+1 end
    return ok
end

if type(CreateFrame)=="function"then
    local frame=CreateFrame("Frame");GS.frame=frame
    pcall(frame.RegisterEvent,frame,"CHAT_MSG_ADDON")
    frame:SetScript("OnEvent",function(_,_,...)
        if not Z.db then return end
        local prefix=...
        if A.Safe(prefix)and prefix==GS.PREFIX then A.Guard("GuildSchedule: OnAddon",GS.OnAddon,...)end
    end)
    local acc=0
    frame:SetScript("OnUpdate",function(_,dt)
        if type(dt)~="number"or not Z.db then return end
        acc=acc+dt
        if acc>=1 then acc=0;A.Guard("GuildSchedule: Tick",GS.Tick)end
    end)
end
return GS

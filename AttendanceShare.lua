-- Sharing of the attendance of guild raid nights (step 4b). Attendance.lua keeps the raid nights of the organizer; this file
-- tells two groups of people about the finished nights of GUILD events of the last 8 weeks, and nobody else:
--  * the guild officers (the guild master or a rank with flag 22, like ZENIAL Chat), on the channel OFFICER: every officer sends
--    only his own nights and stores what other officers send. A night of the scope ALL or TEAM, a night of another guild, the
--    times of arrival and departure and the plans never leave the organizer. An organizer without the officer right shares
--    nothing with officers.
--  * each member his own rating, by whisper, only about the addressed member: first a short 1S (checksum of his list and the
--    newest night). With it he completes his list himself; only if the checksum does not fit he asks (1A) for the whole list
--    (1O). 1S answers the question 1P after his login and goes out unasked whenever his list is another one than he was told
--    last (told), as soon as he is online. A night that only grew too old is no change.
-- Unknown rights give nothing and delete nothing. Kept per character in Z.db.guildAttendance. Hidden addon prefix; messages
-- (version 1), at most 240 bytes, text escaped as %XX for every byte outside plain letters and digits and for the separators:
--   1Q|                                      OFFICER: asks the officers once after the login
--   1I|sum|part/parts|id:sum;id:sum...       OFFICER: the complete index of the own nights (id and checksum of the night); a
--                                            night missing in a complete index is removed by the receiver; empty is valid
--                                            (after a login, after a change, as an answer and about once an hour)
--   1R|owner|id|sum                          OFFICER: asks the owner for a missing or changed night; whoever hears the same
--                                            question stays silent
--   1N|id|sum|part/parts|piece               OFFICER: one night in parts (id|start|activity|name,class,rating,flags;...), answers
--                                            all askers at once; counts only if complete and its checksum is the named one
--   1P|                                      GUILD: a member asks the organizers once after the login
--   1S|from|sum|id,start,activity,rating     WHISPER: checksum of the nights since "from" of the addressed member, and the newest one
--   1A|sum                                   WHISPER: his question for the whole list
--   1O|from|sum|part/parts|id,start,activity,rating;...   WHISPER: the whole list of one organizer for the addressed member only
-- The checksum of 1S and 1O is the sum of the checksums of the single nights, any other covers the whole content; parts of different sets never mix (the set is named by the checksum).
local Z,L,A=ZenialCommunity,ZenialCommunity.Logic,ZenialCommunity.Adapter
local V=Z.Attendance
local DAY=86400
local AS={PREFIX="ZENIALAT1",VERSION=1,WEEKS=8,MESSAGE_BYTES=240,SEND_GAP=2,HOURLY_MAX=300,SEND_TRIES=5,RETRY_GAP=30,
    HELLO_MIN=20,HELLO_MAX=60,REPLY_MIN=3,REPLY_MAX=40,REPLY_GAP=300,CHANGE_GAP=30,INDEX_MIN=3600,INDEX_MAX=5400,ANSWER_GAP=60,ANSWER_MAX=24,
    REQUEST_MIN=3,REQUEST_MAX_DELAY=15,REQUEST_RETRY=90,REQUEST_TRIES=3,REQUESTS_MAX=300,REQUESTS_ACTIVE=3,
    WHISPER_MIN=5,WHISPER_MAX=45,WHISPER_GAP=60,WHISPER_BACKLOG=40,OFFICER_RESERVE=100,OFFLINE_PAUSE=600,
    ASK_MIN=1,ASK_MAX=5,ASK_RETRY=120,ASK_TRIES=3,LISTS_HOURLY=6,BUILD=2,
    PARTS_MAX=40,NIGHTS_MAX=40,NIGHTS_TOTAL=300,PEOPLE_MAX=80,SENDERS_MAX=20,MINE_OWNERS=40,TOLD_MAX=1000,MEMBERS_MAX=1000,
    ASSEMBLY_MAX=24,ASSEMBLY_PER_OWNER=3,ASSEMBLY_TTL=300,SENDER_WINDOW=600,SENDER_MAX=400,SENDERS_KEEP=1000,
    QUEUE_MAX=400,CHECK_GAP=2,RIGHT_GAP=5,PURGE=300,CERTAIN=15,LOGIN_GRACE=60,OFFICER_FLAG=22,SLACK=2*DAY,rev=0}
Z.AttendanceShare=AS
AS.stats={sent=0,received=0,rejected=0,skipped=0}
function AS.Random(min,max)return min+(max-min)*math.random()end
function AS.Reset()
    AS.queue,AS.senders,AS.assembly,AS.wants,AS.answers,AS.answered={},{},{},{},{},{}
    AS.whispers,AS.whispered,AS.asks,AS.listedAt,AS.asking,AS.paused,AS.served,AS.asked={},{},{},{},{},{},{},{}
    AS.joined,AS.helloAt,AS.helloGuildAt,AS.replyAt,AS.lastReply,AS.indexDue,AS.queuedIndex,AS.indexAgain=nil,nil,nil,nil,-10000,nil,nil,nil
    AS.tellAt,AS.tellRev,AS.missed=0,nil,nil
    AS.rowsCache,AS.nights,AS.nextSend,AS.nextCheck,AS.nextPurge,AS.sentTimes,AS.since=nil,{},0,0,0,{},{}
end
AS.Reset()
AS.startAt=0

local SORT=function(a,b)return a<b end
local function sortedKeys(t)local out={};for k in pairs(t or{})do if type(k)=="string"then out[#out+1]=k end end;table.sort(out,SORT);return out end
local function count(t)local n=0;for _ in pairs(t or{})do n=n+1 end;return n end
local function whole(v,min,max)
    if type(v)~="string"or#v>10 or not v:match("^%d+$")then return nil end
    v=tonumber(v);return L.Int(v,min,max)and v or nil
end
local function ownID()return(L.Identity(Z.me and Z.me.target))end
local function changed()
    AS.rev=AS.rev+1;AS.viewCache=nil
    if Z.MarkDirty then Z.MarkDirty("scheduled")end
end

-- Text on the wire --------------------------------------------------------------------------------------------------------
local function esc(s)return(s:gsub("[%%|;,:%c\128-\255]",function(c)return string.format("%%%02X",c:byte())end))end
local function unesc(s)
    if type(s)~="string"or s:gsub("%%%x%x",""):find("%",1,true)then return nil end
    return(s:gsub("%%(%x%x)",function(h)return string.char(tonumber(h,16))end))
end
local HEX,MOD="0123456789abcdef",4294967291
local function number(text)
    local h=5381
    for i=1,#text,48 do
        local bytes={text:byte(i,math.min(i+47,#text))}
        for j=1,#bytes do h=(h*131+bytes[j])%MOD end
    end
    return(h*131+#text)%MOD
end
local function hex(h)
    local out={}
    for i=8,1,-1 do local d=h%16;out[i]=HEX:sub(d+1,d+1);h=(h-d)/16 end
    return table.concat(out)
end
local function hash(text)return hex(number(text))end
AS.Hash=hash
local EMPTY=hex(0) -- checksum of an empty list of own nights
local RATE={PRESENT="P",LATE="L",LEFT="E",LATE_LEFT="B",ABSENT="A",EXCUSED="X",DECLINED="D"}
local RATE_OF={};for name,code in pairs(RATE)do RATE_OF[code]=name end
local CLASS={WARRIOR="WA",PALADIN="PA",HUNTER="HU",ROGUE="RO",PRIEST="PR",SHAMAN="SH",MAGE="MA",WARLOCK="WL",DRUID="DR",DEATHKNIGHT="DK",MONK="MO",DEMONHUNTER="DH",EVOKER="EV"}
local CLASS_OF={};for name,code in pairs(CLASS)do CLASS_OF[code]=name end
local function eventID(id)return type(id)=="string"and#id<=32 and id:match("^%d+%.%d+$")~=nil end
local function sumOK(s)return type(s)=="string"and s:match("^%x%x%x%x%x%x%x%x$")~=nil end
local function identity(name)local id=L.Identity(name);return id end
-- Parts of a text: header(part,parts) is the head of each message; the text is cut into pieces that fit. nil: too many parts.
local function pieces(headLength,body,max)
    local budget=AS.MESSAGE_BYTES-headLength
    local parts=math.max(1,math.ceil(#body/budget))
    if parts>(max or AS.PARTS_MAX)then return nil end
    local out={};for i=1,parts do out[i]=body:sub((i-1)*budget+1,i*budget)end
    return out
end

-- The own nights ----------------------------------------------------------------------------------------------------------
-- The game blocks the guild functions for addons in combat (ADDON_ACTION_BLOCKED): there nothing of them is called and the last
-- known name, right and permission stay.
local function inCombat()return A.Call(InCombatLockdown)==true end
local function guildName()
    if inCombat()then return AS.lastName end
    local G=Z.GuildActivity;AS.lastName=G and G.Confirmed and G.Confirmed()or nil
    return AS.lastName
end
local function guildKeyOf(name)local G=Z.GuildActivity;return G and type(name)=="string"and G.GuildKey and G.GuildKey(name)or nil end
local function matchesGuild(name)
    local own=guildKeyOf(guildName());local key=guildKeyOf(name)
    return own~=nil and key~=nil and own==key
end
local function personText(p)
    return esc(p.name)..","..(p.classFile and CLASS[p.classFile]or"")..","..RATE[p.code]..","..(p.guest and"G"or"")..(p.lead and"L"or"")
end
-- One night of a member's list: the text on the wire and its checksum.
local function itemOf(id,start,activity,code)
    local text=id..","..start..","..esc(activity)..","..RATE[code]
    -- Twice: the checksums are added up, and a plain one would let two opposite corrections cancel each other out.
    return{id=id,startsAt=start,text=text,h=number(hex(number(text))..text)}
end
-- Checksum of the nights of a list since a time, how many they are, and the newest of them.
local function total(list,from)
    local h,n,newest=0,0,nil
    for _,item in ipairs(list or{})do
        if item.startsAt>=from then
            h=(h+item.h)%MOD;n=n+1
            if not newest or item.startsAt>newest.startsAt or item.startsAt==newest.startsAt and item.id>newest.id then newest=item end
        end
    end
    return hex(h),n,newest
end
-- What one night needs to be shared; computed again only when this night changed.
local function buildNight(id,stamp)
    local night=V.ShareNight(id);local out={id=id,stamp=stamp,members={}}
    if not night or not eventID(id)or not L.Text(night.activity,64)then return out end
    local list,seen={},{}
    for _,p in ipairs(night.people)do
        local key=L.Text(p.name,113)and identity(p.name)
        if key and RATE[p.code]and not seen[key]then seen[key]=true;p.key=key;list[#list+1]=p end
    end
    table.sort(list,function(a,b)return a.key<b.key end)
    local people,items={},{}
    for _,p in ipairs(list)do
        if#people>=AS.PEOPLE_MAX then break end
        people[#people+1]=personText(p)
        -- his own list: not as a guest, not as the leader
        if not p.guest and not p.lead then
            if not items[p.code]then items[p.code]=itemOf(id,night.startsAt,night.activity,p.code)end
            out.members[p.key]=items[p.code]
        end
    end
    if#people==0 then return out end
    out.startsAt=night.startsAt
    local record=id.."|"..night.startsAt.."|"..esc(night.activity).."|"..table.concat(people,";")
    local sum=hash(record)
    if pieces(#("1N|"..id.."|"..sum.."|99/99|"),record)then out.record,out.sum=record,sum end
    return out
end
-- Everything that can be shared right now. rows: the nights for the officers (record, checksum), from: the time the window begins,
-- index: body and checksum, by: per member his nights, also older ones (told may speak of them). Computed again when Attendance
-- changed, the guild changed or a day began. With a limit at most that many nights are computed: nil until all are done.
function AS.Rows(limit)
    local now=A.Now();local gkey=guildKeyOf(guildName())
    local from=math.floor((now-AS.WEEKS*7*DAY)/DAY)*DAY
    local sig=V.revision.."|"..tostring(gkey).."|"..from
    local c=AS.rowsCache;if c and c.sig==sig then return c end
    local ids=gkey and V.ShareIDs(matchesGuild,from-AS.WEEKS*7*DAY)or{}
    local cache,keep,used,todo=AS.nights,{},{},0
    for _,id in ipairs(ids)do
        used[id]=true
        local stamp=V.stamps[id]or 0;local night=cache[id]
        if not night or night.stamp~=stamp then
            if limit and todo>=limit then return nil end
            night=buildNight(id,stamp);cache[id]=night;todo=todo+1
        end
        if night.startsAt then keep[#keep+1]=night end
    end
    for id in pairs(cache)do if not used[id]then cache[id]=nil end end
    table.sort(keep,function(a,b)if a.startsAt~=b.startsAt then return a.startsAt>b.startsAt end;return a.id>b.id end)
    local over=keep[AS.NIGHTS_MAX+1];if over and over.startsAt>=from then from=over.startsAt+1 end
    c={sig=sig,from=from,rows={},byID={},by={}}
    for _,night in ipairs(keep)do
        if night.startsAt>=from then
            if night.record then c.rows[#c.rows+1]=night;c.byID[night.id]=night else AS.stats.skipped=AS.stats.skipped+1 end
        end
        for key,item in pairs(night.members)do local l=c.by[key];if not l then l={};c.by[key]=l end;l[#l+1]=item end
    end
    table.sort(c.rows,function(a,b)return a.id<b.id end)
    local entries={};for _,row in ipairs(c.rows)do entries[#entries+1]=row.id..":"..row.sum end
    c.indexBody=table.concat(entries,";");c.indexSum=hash(c.indexBody)
    AS.rowsCache=c
    return c
end

-- Stored data ---------------------------------------------------------------------------------------------------------------
local function empty()return{version=AS.VERSION,guild="",shared=nil,sentIndex=nil,told={},officers={},mine={}}end
local function cutoff(now)return now-AS.WEEKS*7*DAY-AS.SLACK end
local function cleanPeople(raw)
    if type(raw)~="table"then return nil end
    local out,n={},0
    for _,key in ipairs(sortedKeys(raw))do
        local p=raw[key]
        if n<AS.PEOPLE_MAX and type(p)=="table"and L.Text(key,113)and identity(key)==key and L.Text(p.name,113)and RATE[p.code]~=nil
            and(p.classFile==nil or type(p.classFile)=="string"and CLASS[p.classFile]~=nil)and(p.guest==nil or p.guest==true)and(p.lead==nil or p.lead==true)then
            out[key]={name=p.name,classFile=p.classFile,code=p.code,guest=p.guest,lead=p.lead};n=n+1
        end
    end
    return out
end
local function cleanNight(id,n,now)
    if type(n)~="table"or n.id~=id or not eventID(id)or not sumOK(n.sum)or not L.Text(n.activity,64)then return nil end
    if not L.Int(n.start,1,4102444799)or now>0 and n.start<cutoff(now)then return nil end
    local people=cleanPeople(n.people);if not people or next(people)==nil then return nil end
    return{id=id,sum=n.sum,start=n.start,activity=n.activity,people=people}
end
local function cleanOfficers(raw,now)
    local out,total,owners={},0,0
    if type(raw)~="table"then return out end
    for _,ownerID in ipairs(sortedKeys(raw))do
        local rec=raw[ownerID]
        if owners<AS.SENDERS_MAX and type(rec)=="table"and L.Text(ownerID,113)and identity(ownerID)==ownerID and L.Text(rec.name,113)and type(rec.nights)=="table"then
            local nights,n={},0
            for _,id in ipairs(sortedKeys(rec.nights))do
                local night=n<AS.NIGHTS_MAX and total<AS.NIGHTS_TOTAL and cleanNight(id,rec.nights[id],now)or nil
                if night then nights[id]=night;n=n+1;total=total+1 end
            end
            if n>0 then out[ownerID]={name=rec.name,nights=nights};owners=owners+1 end
        end
    end
    return out
end
local function cleanMine(raw,now)
    local out,owners={},0
    if type(raw)~="table"then return out end
    for _,ownerID in ipairs(sortedKeys(raw))do
        local rec=raw[ownerID]
        if owners<AS.MINE_OWNERS and type(rec)=="table"and L.Text(ownerID,113)and identity(ownerID)==ownerID and L.Text(rec.name,113)and type(rec.nights)=="table"then
            local list={}
            for _,n in ipairs(rec.nights)do
                if#list<AS.NIGHTS_MAX and type(n)=="table"and eventID(n.id)and L.Int(n.start,1,4102444799)and(now==0 or n.start>=cutoff(now))and L.Text(n.activity,64)and RATE[n.code]then
                    list[#list+1]={id=n.id,start=n.start,activity=n.activity,code=n.code}
                end
            end
            if#list>0 then out[ownerID]={name=rec.name,nights=list};owners=owners+1 end
        end
    end
    return out
end
-- A newer schema is left alone (nil); data that is no table at all is replaced; damaged entries are dropped one by one.
function AS.Normalize(raw,now)
    now=now or 0
    if raw==nil then return empty()end
    if type(raw)~="table"then return empty(),"invalid"end
    if raw.version~=AS.VERSION then return nil,"unsupported"end
    local out=empty()
    if type(raw.guild)=="string"and#raw.guild<=160 and not raw.guild:find("[%z\1-\31\127]")then out.guild=raw.guild end
    if L.Int(raw.shared,1,4102444799)and(now==0 or now-raw.shared<=AS.WEEKS*7*DAY)then out.shared=raw.shared end
    if sumOK(raw.sentIndex)then out.sentIndex=raw.sentIndex end
    if type(raw.told)=="table"then
        local n=0
        for _,key in ipairs(sortedKeys(raw.told))do
            local t=raw.told[key]
            if n<AS.TOLD_MAX and L.Text(key,113)and identity(key)==key and type(t)=="table"and sumOK(t.sum)and L.Int(t.at,1,4102444799)and L.Int(t.from,1,4102444799)and(now==0 or now-t.at<=AS.WEEKS*7*DAY)then
                out.told[key]={at=t.at,from=t.from,sum=t.sum,again=t.again==true or nil};n=n+1
            end
        end
    end
    out.officers=cleanOfficers(raw.officers,now);out.mine=cleanMine(raw.mine,now)
    return out
end
function AS.Initialize()
    AS.store=nil;AS.right,AS.rightAt=nil,-10000
    if not Z.db then return end
    AS.store=AS.Normalize(Z.db.guildAttendance,A.Now())
    if AS.store then Z.db.guildAttendance=AS.store end
    AS.startAt,AS.startNow=A.Clock(),A.Now();AS.Reset();AS.viewCache=nil;AS.rev=AS.rev+1
end
local function prune(store,now)
    local cut=cutoff(now)
    for ownerID,rec in pairs(store.officers)do
        for id,n in pairs(rec.nights)do if n.start<cut then rec.nights[id]=nil end end
        if next(rec.nights)==nil then store.officers[ownerID]=nil end
    end
    for ownerID,rec in pairs(store.mine)do
        local keep={};for _,n in ipairs(rec.nights)do if n.start>=cut then keep[#keep+1]=n end end
        if#keep==0 then store.mine[ownerID]=nil else rec.nights=keep end
    end
    if store.shared and now-store.shared>AS.WEEKS*7*DAY then store.shared=nil end
    for key,t in pairs(store.told)do if now-t.at>AS.WEEKS*7*DAY then store.told[key]=nil end end
end
local function totalNights(store)local n=0;for _,rec in pairs(store.officers)do n=n+count(rec.nights)end;return n end

-- Rights and the guild ------------------------------------------------------------------------------------------------------
local function notInGuild()
    if type(IsInGuild)~="function"or inCombat()then return false end
    local ok,r=pcall(IsInGuild)
    return ok and A.Safe(r)and(r==nil or r==false or r==0)
end
-- true / false / nil (unknown). The guild master (rank order 1) holds every right; any other rank by the flag. Never a guess.
local function readRight()
    if inCombat()then return AS.right end
    if not guildName()then return nil end
    local gi=type(C_GuildInfo)=="table"and C_GuildInfo or nil
    local guid=A.Call(UnitGUID,"player")
    local rank=gi and type(guid)=="string"and A.Call(gi.GetGuildRankOrder,guid)or nil
    if not(A.Safe(rank)and type(rank)=="number")then
        local _,_,index=A.Call(GetGuildInfo,"player")
        rank=A.Safe(index)and type(index)=="number"and index+1 or nil
    end
    if not(type(rank)=="number"and rank>=1)then return nil end
    if rank==1 then return true end
    local flags=gi and A.Call(gi.GuildControlGetRankFlags,rank)
    if type(flags)~="table"or not A.Safe(flags)then return nil end
    if type(canaccesstable)=="function"and A.Call(canaccesstable,flags)~=true then return nil end
    local ok,v=pcall(function()return flags[AS.OFFICER_FLAG]end)
    if ok and A.Safe(v)and type(v)=="boolean"then return v end
    return nil
end
function AS.Right()
    local clock=A.Clock()
    if clock-(AS.rightAt or-10000)>=1 then AS.rightAt=clock;AS.right=readRight()end
    return AS.right
end
local mapRev,mapState
-- The members of the loaded guild list: identities, online state, display names. nil while the list is not loaded.
local function members()
    local S2=Z.Social;local info=S2 and S2.GuildMembers and S2.GuildMembers()
    if not(info and info.loaded)then return nil end
    if mapRev~=info.revision or not mapState then
        local ids,online,names={},{},{}
        for _,m in ipairs(info.members)do if m.id then ids[m.id]=true;online[m.id]=m.online==true;names[m.id]=m.name end end
        mapState={ids=ids,online=online,names=names};mapRev=info.revision
    end
    return mapState
end
local function blocked(name)
    local key=Z.ResolvePeerKey and Z.ResolvePeerKey(name)
    return key~=nil and Z.db and Z.db.blocked and Z.db.blocked[key]~=nil
end
local function canShare()
    if inCombat()then return AS.lastShare==true and Z.db.consent==true and Z.db.visible==true end
    local G=Z.GuildActivity;AS.lastShare=G~=nil and G.CanShare()
    return AS.lastShare
end
local function officerReady()return canShare()and AS.Right()==true end
local function stable(tag,cond,clock)
    if not cond then AS.since[tag]=nil;return false end
    local at=AS.since[tag];if not at then AS.since[tag]=clock;return false end
    return clock-at>=AS.CERTAIN
end
local function wipe(store,gkey)
    store.officers,store.mine,store.told,store.shared,store.sentIndex={},{},{},nil,nil
    store.guild=gkey or ""
    AS.wants,AS.assembly,AS.asking,AS.asks,AS.whispers,AS.queue,AS.queuedIndex={},{},{},{},{},{},nil
    changed()
end
-- Deletions only on certainty: a stable state, not in the first minute after the login.
local function maintain(clock,gkey)
    local store=AS.store
    if clock<AS.startAt+AS.LOGIN_GRACE then return end
    if gkey then
        if store.guild==""then store.guild=gkey
        elseif stable("other",store.guild~=gkey,clock)then wipe(store,gkey)end
    elseif stable("none",notInGuild(),clock)and(store.guild~=""or next(store.officers)or next(store.mine)or next(store.told)or store.shared or store.sentIndex)then wipe(store,nil)end
    if stable("denied",AS.right==false,clock)and next(store.officers)then
        store.officers={};AS.wants={}
        local q=AS.queue;for i=#q,1,-1 do if q[i].channel=="OFFICER"then table.remove(q,i)end end
        AS.queuedIndex=nil
        changed()
    end
end

-- Sending ---------------------------------------------------------------------------------------------------------------------
-- A set is everything that belongs together (the parts of an index, of a night, of a list). It replaces an older one of the same
-- name and is queued as a whole or not at all.
local function queued(set)for _,item in ipairs(AS.queue)do if item.set==set then return true end end;return false end
local function removeSet(set)local q=AS.queue;for i=#q,1,-1 do if q[i].set==set then table.remove(q,i)end end end
local function enqueue(set,texts,channel,target,mark)
    removeSet(set)
    if#AS.queue+#texts>AS.QUEUE_MAX then return false end
    for i,text in ipairs(texts)do
        AS.queue[#AS.queue+1]={set=set,text=text,due=A.Clock(),channel=channel,target=target,key=AS.guildKey,mark=mark,last=i==#texts,tries=0}
    end
    return true
end
-- A text in parts behind a head: head, part/parts, piece. nil: too long.
local function inParts(head,body)
    local list=pieces(#(head.."99/99|"),body);if not list then return nil end
    for i,piece in ipairs(list)do list[i]=head..i.."/"..#list.."|"..piece end
    return list
end
local function dropSet(item)
    removeSet(item.set)
    local m=item.mark or{}
    if item.set=="Q"then AS.helloAt=A.Clock()+300
    elseif item.set=="P"then AS.helloGuildAt=A.Clock()+300
    elseif item.set=="I"then AS.queuedIndex=nil;AS.indexDue=A.Clock()+AS.RETRY_GAP
    elseif m.want and AS.wants[m.want]then AS.wants[m.want].queued=false end
end
local function transportReady()
    local fn=C_ChatInfo and C_ChatInfo.SendAddonMessage
    return type(fn)=="function"and A.Call(C_ChatInfo.InChatMessagingLockdown)==false
end
-- true: sent. Otherwise false, and whether the player is offline (then only this player waits, not everything).
local function send(item,clock)
    AS.nextSend=clock+AS.SEND_GAP
    local guard=item.target and Z.WhisperGuard or nil
    if guard and not guard.Begin(item.target,"attendance")then return false end
    local called,r
    if item.target then called,r=pcall(C_ChatInfo.SendAddonMessage,AS.PREFIX,item.text,item.channel,item.target)
    else called,r=pcall(C_ChatInfo.SendAddonMessage,AS.PREFIX,item.text,item.channel)end
    local e=Enum and Enum.SendAddonMessageResult
    if called and A.Safe(r)and(r==nil or r==true or r==(e and e.Success or 0))then
        AS.sentTimes[#AS.sentTimes+1]=clock;AS.stats.sent=AS.stats.sent+1;return true
    end
    if item.target and called and A.Safe(r)and e and e.TargetOffline~=nil and r==e.TargetOffline then return false,true end
    if guard then guard.Undo(item.target)end
    AS.nextSend=clock+AS.RETRY_GAP
    return false
end
function AS.Register()
    if AS.registered then return true end
    local fn=C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix
    if type(fn)~="function"then return false end
    local r=A.Call(fn,AS.PREFIX);local e=Enum and Enum.RegisterAddonMessagePrefixResult
    AS.registered=r==true or r~=nil and(r==(e and e.Success or 0)or e~=nil and r==e.DuplicatePrefix)or false
    return AS.registered
end
-- send / hold / drop for one queued item at this moment.
local function allowed(item,share,officer)
    if item.channel=="OFFICER"then return(share and officer)and"send"or"hold"end
    if item.channel=="GUILD"then return share and"send"or"hold"end
    if not share then return"hold"end
    local m=members();local id=identity(item.target)
    if not m or not id or not m.ids[id]or not m.online[id]or blocked(item.target)then return"drop"end
    -- Without the protection of the whispers (an offline player would give a line in the chat) nothing is whispered.
    local guard=Z.WhisperGuard
    if not guard or not guard.CanSend(item.target)then return"hold"end
    return"send"
end
local function finished(item,clock)
    local m=item.mark;if not m or not item.last then return end
    local store,now=AS.store,A.Now()
    if item.set=="I"then
        store.sentIndex=m.sum;AS.queuedIndex=nil
        if m.count>0 then store.shared=now end
    elseif m.told then
        AS.whispered[m.told]=clock
        local t=store.told[m.told]
        if t or count(store.told)<AS.TOLD_MAX then store.told[m.told]={at=now,from=m.from,sum=m.sum,again=t~=nil and t.sum==m.sum or nil}end
    elseif m.want then
        local w=AS.wants[m.want];if w then w.queued=false end
    end
end
-- Queue the whole index (the complete list of the own nights).
local function queueIndex(c)
    local texts=inParts("1I|"..c.indexSum.."|",c.indexBody)
    if not texts or not enqueue("I",texts,"OFFICER",nil,{sum=c.indexSum,count=#c.rows})then return false end
    AS.queuedIndex=c.indexSum;return true
end
local function queueNight(row,key)
    return enqueue("N:"..key,inParts("1N|"..row.id.."|"..row.sum.."|",row.record),"OFFICER")
end
-- What a member should know: the checksum of his list and the newest night of it.
local function queueSum(id,name,c)
    local sum,_,newest=total(c.by[id],c.from)
    local head="1S|"..c.from.."|"..sum.."|";local text=newest and newest.text or""
    if#head+#text>AS.MESSAGE_BYTES then text=""end
    return enqueue("S:"..id,{head..text},"WHISPER",name,{told=id,from=c.from,sum=sum})
end
local function queueMine(id,name,c)
    local items={}
    for _,item in ipairs(c.by[id]or{})do if item.startsAt>=c.from then items[#items+1]=item.text end end
    local sum=total(c.by[id],c.from)
    local texts=inParts("1O|"..c.from.."|"..sum.."|",table.concat(items,";"))
    return texts~=nil and enqueue("O:"..id,texts,"WHISPER",name,{told=id,from=c.from,sum=sum})
end
local function recentShared()return AS.store.shared~=nil and A.Now()-AS.store.shared<=AS.WEEKS*7*DAY end

-- What the officers need: the index after a change (collected for CHANGE_GAP seconds), after the login and about once an hour, the
-- answers, and the questions for the nights of others (few at a time: the answer for a night is up to a dozen messages).
local function syncOfficers(clock,c)
    local store=AS.store;local speaks=#c.rows>0 or recentShared()
    if c.indexSum~=store.sentIndex and speaks then
        if c.indexSum~=AS.queuedIndex then
            if not AS.indexDue then AS.indexDue=clock+AS.CHANGE_GAP end
            if clock>=AS.indexDue and queueIndex(c)then AS.indexDue=nil end
        end
    else AS.indexDue=nil end
    if not AS.indexAgain then AS.indexAgain=clock+AS.Random(AS.INDEX_MIN,AS.INDEX_MAX)end
    if clock>=AS.indexAgain then AS.indexAgain=nil;AS.replyAt=AS.replyAt or clock end
    if AS.replyAt and clock>=AS.replyAt and(not speaks or queueIndex(c))then AS.replyAt=nil;AS.lastReply=clock end
    for key,a in pairs(AS.answers)do
        if clock>=a.due then
            local row=c.byID[a.id]
            if not row or row.sum~=a.sum or queueNight(row,key)then AS.answers[key]=nil end
        end
    end
    local active=0
    for key,w in pairs(AS.wants)do
        local rec=store.officers[w.ownerID];local have=rec and rec.nights[w.id]
        if have and have.sum==w.sum or w.tries>=AS.REQUEST_TRIES and clock>=w.due and not w.queued then AS.wants[key]=nil
        elseif w.queued or w.tries>0 and clock<w.due then active=active+1 end
    end
    if active<AS.REQUESTS_ACTIVE then
        for _,key in ipairs(sortedKeys(AS.wants))do
            local w=AS.wants[key]
            if active>=AS.REQUESTS_ACTIVE then break end
            if clock>=w.due and not w.queued and enqueue("R:"..key,{"1R|"..esc(w.owner).."|"..w.id.."|"..w.sum},"OFFICER",nil,{want=key})then
                w.tries=w.tries+1;w.queued=true;w.due=clock+AS.REQUEST_RETRY;active=active+1
            end
        end
    end
end
local function backlog()local n=0;for _,item in ipairs(AS.queue)do if item.target then n=n+1 end end;return n end
-- At most LISTS_HOURLY whole lists and questions for them per partner and hour.
local function hourly(t,id,clock)
    local row=t[id];if not row or clock-row.at>=3600 then row={at=clock,n=0};t[id]=row end
    if row.n>=AS.LISTS_HOURLY then return false end
    row.n=row.n+1;return true
end
-- What the members need: their questions first, then everybody whose list is another one than he was told (a raid that ended while
-- the organizer was away, a correction, a deletion). Only as many at once as the queue should hold.
local function syncMembers(clock,c)
    local m=members();if not m then return end
    local store,room=AS.store,AS.WHISPER_BACKLOG-backlog()
    local function reachable(id)return m.ids[id]and m.online[id]and not blocked(m.names[id])end
    for id,due in pairs(AS.asks)do
        if room<=0 then return end
        if clock>=due then
            AS.asks[id]=nil
            if reachable(id)and hourly(AS.served,id,clock)and queueMine(id,m.names[id],c)then AS.listedAt[id]=clock;room=room-1 end
        end
    end
    for id,due in pairs(AS.whispers)do
        if room<=0 then return end
        if clock>=due then
            AS.whispers[id]=nil
            local _,n=total(c.by[id],c.from)
            if reachable(id)and(n>0 or store.told[id])and queueSum(id,m.names[id],c)then room=room-1 end
        end
    end
    if AS.tellRev~=V.revision then AS.tellRev,AS.tellAt=V.revision,clock+AS.CHANGE_GAP end -- several corrections go out as one
    if clock<AS.tellAt then return end
    AS.tellAt=clock+AS.CHANGE_GAP
    local full=count(store.told)>=AS.TOLD_MAX
    local function tell(id,list)
        local t=store.told[id]
        if not t and full or room<=0 then return end
        -- Compared over the time the member was told about: a night that only grew too old changes nothing. The same is told once
        -- more after the next login of the organizer: nobody knows whether the first message arrived.
        if total(list,t and t.from or c.from)==(t and t.sum or EMPTY)and not(t and not t.again and t.at<(AS.startNow or 0))then return end
        if not reachable(id)then return end
        if clock<(AS.paused[id]or 0)or clock-(AS.whispered[id]or-10000)<AS.WHISPER_GAP or AS.whispers[id]or queued("S:"..id)or queued("O:"..id)then return end
        if queueSum(id,m.names[id],c)then room=room-1 end
    end
    for id,list in pairs(c.by)do tell(id,list)end
    for id in pairs(store.told)do if not c.by[id]then tell(id,nil)end end
end
-- The own question for a whole list whose checksum did not fit.
local function syncAsking(clock)
    local m=members();if not m then return end
    for ownerID,a in pairs(AS.asking)do
        if clock>=a.due then
            -- An organizer who is away is asked when he is back; one who is there but stays silent once an hour.
            if not m.online[ownerID]then a.tries=0;a.due=clock+AS.RETRY_GAP
            elseif a.tries>=AS.ASK_TRIES then a.tries=AS.ASK_TRIES-1;a.due=clock+3600
            elseif hourly(AS.asked,ownerID,clock)and enqueue("A:"..ownerID,{"1A|"..a.sum},"WHISPER",m.names[ownerID]or a.name)then a.tries=a.tries+1;a.due=clock+AS.ASK_RETRY end
        end
    end
end

function AS.Tick()
    local G=Z.GuildActivity;local store=AS.store
    if not Z.db or not G or not store or not V or not V.store then return false end
    local db=Z.db;if not db.consent or Z.offlineOnly then return false end
    if inCombat()then return false end -- neither guild functions nor work nor messages in a fight
    local clock=A.Clock()
    local gkey=guildKeyOf(guildName())
    if clock-(AS.rightAt or-10000)>=AS.RIGHT_GAP then AS.rightAt=clock;AS.right=readRight()end
    local checked=false
    if clock>=AS.nextCheck then
        checked=true;AS.nextCheck=clock+AS.CHECK_GAP
        maintain(clock,gkey)
        if clock>=AS.nextPurge then
            AS.nextPurge=clock+AS.PURGE
            for id,row in pairs(AS.senders)do if clock-row.at>AS.SENDER_WINDOW then AS.senders[id]=nil end end
            for key,asm in pairs(AS.assembly)do if clock-asm.at>AS.ASSEMBLY_TTL then AS.assembly[key]=nil end end
            for key,at in pairs(AS.answered)do if clock-at>AS.ANSWER_GAP then AS.answered[key]=nil end end
            for _,t in ipairs({AS.served,AS.asked})do for id,row in pairs(t)do if clock-row.at>=3600 then t[id]=nil end end end
            for id,at in pairs(AS.paused)do if clock>=at then AS.paused[id]=nil end end
            for id,at in pairs(AS.whispered)do if clock-at>AS.WHISPER_GAP then AS.whispered[id]=nil end end
            for id,at in pairs(AS.listedAt)do if clock-at>AS.WHISPER_GAP then AS.listedAt[id]=nil end end
            local before=totalNights(store);prune(store,A.Now())
            if before~=totalNights(store)then changed()end
        end
    end
    if not gkey then return false end
    if AS.guildKey~=gkey then local first=AS.guildKey==nil;AS.guildKey=gkey;if not first then AS.Reset()end end
    if not AS.Register()then return false end
    local share=canShare();local officer=share and AS.right==true
    if share and not AS.joined then
        -- The own index goes out once after every login: officers who came online while this organizer was away have not got it.
        AS.replyAt=clock+AS.Random(AS.HELLO_MIN,AS.HELLO_MAX)
        AS.joined=clock;AS.helloGuildAt=clock+AS.Random(AS.HELLO_MIN,AS.HELLO_MAX);AS.helloAt=clock+AS.Random(AS.HELLO_MIN,AS.HELLO_MAX)
    end
    if checked and share then
        local c=AS.Rows(AS.BUILD)
        if c then if officer then syncOfficers(clock,c)end;syncMembers(clock,c)end
        syncAsking(clock)
    end
    if share and AS.helloGuildAt and clock>=AS.helloGuildAt and enqueue("P",{"1P|"},"GUILD")then AS.helloGuildAt=nil end
    -- Officer messages came in while the right was not known: ask again.
    if officer and AS.missed then AS.missed=nil;AS.helloAt=AS.helloAt or clock+AS.Random(AS.HELLO_MIN,AS.HELLO_MAX)end
    if officer and AS.helloAt and clock>=AS.helloAt and enqueue("Q",{"1Q|"},"OFFICER")then AS.helloAt=nil end
    if clock<AS.nextSend or not transportReady()then return false end
    local sent,w=AS.sentTimes,0
    for i=1,#sent do if clock-sent[i]<3600 then w=w+1;sent[w]=sent[i]end end
    for i=#sent,w+1,-1 do sent[i]=nil end
    if w>=AS.HOURLY_MAX then return false end
    -- Officers and questions first, then the whispers, and these never use up the whole hour.
    local q,guard=AS.queue,Z.WhisperGuard
    for pass=1,w<AS.HOURLY_MAX-AS.OFFICER_RESERVE and guard and guard.available and 2 or 1 do
        local index=1
        while q[index]do
            local item=q[index]
            local verdict=item.due<=clock and(item.target~=nil)==(pass==2)and allowed(item,share,officer)or"hold"
            if verdict=="drop"then dropSet(item);index=1
            elseif verdict=="hold"then index=index+1
            else
                local ok,offline=send(item,clock)
                if ok then table.remove(q,index);finished(item,clock);return true end
                if offline then AS.paused[identity(item.target)]=clock+AS.OFFLINE_PAUSE;dropSet(item);return false end
                item.tries=item.tries+1
                if item.tries>=AS.SEND_TRIES then dropSet(item)else item.due=clock+AS.RETRY_GAP end
                return false
            end
        end
    end
    return false
end

-- Receiving -------------------------------------------------------------------------------------------------------------------
local function senderAllowed(id,clock)
    local s=AS.senders;local row=s[id]
    if not row or clock-row.at>AS.SENDER_WINDOW then
        if not row and count(s)>=AS.SENDERS_KEEP then return false end
        row={at=clock,n=0};s[id]=row
    end
    if row.n>=AS.SENDER_MAX then return false end
    row.n=row.n+1;return true
end
-- Collects the parts of one set. Returns the whole text, or nil (not complete yet, or refused: second value true when kept).
local function assemble(key,owner,part,parts,piece,clock)
    if parts==1 then return piece end
    local asm=AS.assembly[key]
    if not asm then
        local mine,oldest,total,perOwner=0,nil,0,{}
        for k,other in pairs(AS.assembly)do
            total=total+1;perOwner[other.owner]=(perOwner[other.owner]or 0)+1
            if other.owner==owner then mine=mine+1;if not oldest or other.at<AS.assembly[oldest].at then oldest=k end end
        end
        if mine>=AS.ASSEMBLY_PER_OWNER then AS.assembly[oldest]=nil;total=total-1 end
        if total>=AS.ASSEMBLY_MAX then
            local top;for o,c in pairs(perOwner)do if not top or c>perOwner[top]or c==perOwner[top]and o>top then top=o end end
            local drop;for k,other in pairs(AS.assembly)do if other.owner==top and(not drop or other.at<AS.assembly[drop].at)then drop=k end end
            if drop then AS.assembly[drop]=nil end
        end
        asm={n=parts,got={},have=0,at=clock,owner=owner};AS.assembly[key]=asm
    end
    if asm.n~=parts then AS.assembly[key]=nil;return nil end
    if not asm.got[part]then asm.got[part]=piece;asm.have=asm.have+1 end
    asm.at=clock
    if asm.have<asm.n then return nil,true end
    AS.assembly[key]=nil
    return table.concat(asm.got,"",1,asm.n)
end
local function parseRecord(text,expectID,now)
    local id,start,act,body=text:match("^(%d+%.%d+)|(%d+)|([^|]*)|(.*)$")
    if not id or id~=expectID or#id>32 or#start>10 then return nil end
    start=tonumber(start)
    if not L.Int(start,1,4102444799)or start<cutoff(now)or start>now+AS.SLACK then return nil end
    local activity=unesc(act);if not activity or not L.Text(activity,64)then return nil end
    local people,n={},0
    for item in(body..";"):gmatch("([^;]*);")do
        local name,class,code,flags=item:match("^([^,]+),([^,]*),(%u),([GL]*)$")
        if not name or n>=AS.PEOPLE_MAX or class~=""and not CLASS_OF[class]or not RATE_OF[code]or flags~=""and flags~="G"and flags~="L"and flags~="GL"then return nil end
        name=unesc(name);local ident=name and L.Text(name,113)and identity(name)
        if not ident or people[ident]then return nil end
        people[ident]={name=name,classFile=class~=""and CLASS_OF[class]or nil,code=RATE_OF[code],guest=flags:find("G",1,true)and true or nil,lead=flags:find("L",1,true)and true or nil}
        n=n+1
    end
    if n==0 then return nil end
    return{id=id,start=start,activity=activity,people=people}
end
local function ownerRecord(ownerID,ownerName,create)
    local store=AS.store;local rec=store.officers[ownerID]
    if rec then rec.name=ownerName;return rec end
    if not create or count(store.officers)>=AS.SENDERS_MAX then return nil end
    rec={name=ownerName,nights={}};store.officers[ownerID]=rec;return rec
end
local function wantKey(ownerID,id,sum)return ownerID.."|"..id.."|"..sum end
local function receiveIndex(ownerID,ownerName,sum,body)
    if hash(body)~=sum then return false end
    local entries,n={},0
    if body~=""then
        for item in(body..";"):gmatch("([^;]*);")do
            local id,ns=item:match("^(%d+%.%d+):(%x%x%x%x%x%x%x%x)$")
            if not id or#id>32 or entries[id]or n>=AS.NIGHTS_MAX then return false end
            entries[id]=ns;n=n+1
        end
    end
    local store=AS.store;local rec=store.officers[ownerID]
    if not rec and n==0 then return true end
    if not rec then rec=ownerRecord(ownerID,ownerName,true);if not rec then return false end end
    rec.name=ownerName
    for id in pairs(rec.nights)do if not entries[id]then rec.nights[id]=nil end end
    for key,w in pairs(AS.wants)do if w.ownerID==ownerID and entries[w.id]~=w.sum then AS.wants[key]=nil end end
    local clock=A.Clock()
    for id,ns in pairs(entries)do
        local have=rec.nights[id]
        if not(have and have.sum==ns)then
            local key=wantKey(ownerID,id,ns)
            if not AS.wants[key]and count(AS.wants)<AS.REQUESTS_MAX then
                AS.wants[key]={owner=ownerName,ownerID=ownerID,id=id,sum=ns,due=clock+AS.Random(AS.REQUEST_MIN,AS.REQUEST_MAX_DELAY),tries=0}
            end
        end
    end
    if next(rec.nights)==nil and n==0 then store.officers[ownerID]=nil end
    changed();return true
end
local function receiveNight(ownerID,ownerName,id,sum,text)
    if hash(text)~=sum then return false end
    local night=parseRecord(text,id,A.Now());if not night then return false end
    local store=AS.store;local rec=ownerRecord(ownerID,ownerName,true);if not rec then return false end
    if not rec.nights[id]and(count(rec.nights)>=AS.NIGHTS_MAX or totalNights(store)>=AS.NIGHTS_TOTAL)then
        if next(rec.nights)==nil then store.officers[ownerID]=nil end
        return false
    end
    rec.nights[id]={id=id,sum=sum,start=night.start,activity=night.activity,people=night.people}
    AS.wants[wantKey(ownerID,id,sum)]=nil
    changed();return true
end
-- One night of the own list; nil when it is damaged.
local function parseItem(item,from,now)
    local id,start,act,code=item:match("^(%d+%.%d+),(%d+),([^,]*),(%u)$")
    start=start and#start<=10 and tonumber(start)
    local activity=act and unesc(act)
    if not id or#id>32 or not L.Int(start,1,4102444799)or start<math.max(from,cutoff(now))or start>now+AS.SLACK or not activity or not L.Text(activity,64)or not RATE_OF[code]then return nil end
    return{id=id,start=start,activity=activity,code=RATE_OF[code]}
end
-- Keeps the list of an organizer if it has the checksum he named.
local function keepMine(ownerID,ownerName,sum,list)
    local items={};for i,n in ipairs(list)do items[i]=itemOf(n.id,n.start,n.activity,n.code)end
    if#list>AS.NIGHTS_MAX or total(items,0)~=sum then return false end
    local store=AS.store
    AS.asking[ownerID]=nil;removeSet("A:"..ownerID)
    if#list==0 then
        if store.mine[ownerID]then store.mine[ownerID]=nil;changed()end
        return true
    end
    if not store.mine[ownerID]and count(store.mine)>=AS.MINE_OWNERS then return false end
    store.mine[ownerID]={name=ownerName,nights=list}
    changed();return true
end
local function receiveSum(ownerID,ownerName,from,sum,text)
    local now=A.Now();local list,new={},nil
    if text~=""then new=parseItem(text,from,now);if not new then return false end;list[1]=new end
    local rec=AS.store.mine[ownerID]
    for _,n in ipairs(rec and rec.nights or{})do if n.start>=from and not(new and n.id==new.id)then list[#list+1]=n end end
    if sum==EMPTY then list={}end
    if not keepMine(ownerID,ownerName,sum,list)then
        if not rec and count(AS.store.mine)>=AS.MINE_OWNERS then return false end
        local a=AS.asking[ownerID]
        if not a or a.sum~=sum then
            if not a and count(AS.asking)>=AS.MINE_OWNERS then return false end
            AS.asking[ownerID]={name=ownerName,sum=sum,tries=0,due=A.Clock()+AS.Random(AS.ASK_MIN,AS.ASK_MAX)}
        end
    end
    return true
end
local function receiveMine(ownerID,ownerName,from,sum,body)
    local list,seen,now={},{},A.Now()
    if body~=""then
        for item in(body..";"):gmatch("([^;]*);")do
            local n=parseItem(item,from,now)
            if not n or seen[n.id]or#list>=AS.NIGHTS_MAX then return false end
            seen[n.id]=true;list[#list+1]=n
        end
    end
    return keepMine(ownerID,ownerName,sum,list)
end
local function scheduleAnswer(ownerID,id,sum,clock)
    local key=id..":"..sum
    local row=AS.rowsCache and AS.rowsCache.byID[id] -- not computed yet: he asks again
    if not row or row.sum~=sum or AS.answers[key]or queued("N:"..key)or clock-(AS.answered[key]or-10000)<AS.ANSWER_GAP or count(AS.answers)>=AS.ANSWER_MAX then return false end
    AS.answered[key]=clock;AS.answers[key]={id=id,sum=sum,due=clock+AS.Random(AS.REPLY_MIN,AS.REPLY_MAX)}
    return true
end
function AS.OnAddon(prefix,text,channel,sender)
    if not A.Safe(prefix)or prefix~=AS.PREFIX or not A.Safe(text,channel,sender)or type(sender)~="string"or type(text)~="string"or type(channel)~="string"then return false end
    local db,G,store=Z.db,Z.GuildActivity,AS.store
    if not(db and db.consent)or Z.offlineOnly or not G or not store or not V or not guildName()or#text>AS.MESSAGE_BYTES then return false end
    local id,name=L.Identity(sender);if not id or not name or id==ownID()then return false end
    local kind,body=text:match("^1(%u)|(.*)$")
    if not kind then if not text:match("^%d%u|")then AS.stats.rejected=AS.stats.rejected+1 end;return false end
    if not kind:match("^[QIRNPSAO]$")then return false end
    local clock=A.Clock()
    local function reject()AS.stats.rejected=AS.stats.rejected+1;return false end
    local function accept()AS.stats.received=AS.stats.received+1;return true end
    -- Only members of the own guild are heard, and only their messages are counted.
    local map=members()
    if not(map and map.ids[id])or not senderAllowed(id,clock)then return reject()end
    if kind=="P"then
        if channel~="GUILD"or body~=""then return reject()end
        if blocked(sender)or not canShare()then return false end
        AS.paused[id]=nil
        if not AS.whispers[id]and count(AS.whispers)<AS.MEMBERS_MAX then
            AS.whispers[id]=math.max(clock+AS.Random(AS.WHISPER_MIN,AS.WHISPER_MAX),(AS.whispered[id]or-10000)+AS.WHISPER_GAP)
        end
        return accept()
    end
    if kind=="S"or kind=="A"or kind=="O"then
        if channel~="WHISPER"or blocked(sender)then return reject()end
        if kind=="A"then
            if not sumOK(body)then return reject()end
            if not AS.asks[id]and canShare()then AS.asks[id]=math.max(clock,(AS.listedAt[id]or-10000)+AS.WHISPER_GAP)end
            return accept()
        end
        local from,sum,rest=body:match("^(%d+)|(%x+)|(.*)$")
        from=whole(from,1,4102444799)
        if not from or not sumOK(sum)then return reject()end
        if kind=="S"then return receiveSum(id,name,from,sum,rest)and accept()or reject()end
        local part,parts,piece=rest:match("^(%d+)/(%d+)|(.*)$")
        part,parts=whole(part,1,AS.PARTS_MAX),whole(parts,1,AS.PARTS_MAX)
        if not part or not parts or part>parts then return reject()end
        local a=AS.asking[id];if a then a.due=math.max(a.due,clock+AS.ASK_RETRY)end
        local text2,pending=assemble("O|"..id.."|"..from.."|"..sum,id,part,parts,piece,clock)
        if not text2 then return pending and accept()or reject()end
        return receiveMine(id,name,from,sum,text2)and accept()or reject()
    end
    -- the rest speaks on the officer channel only, and only between officers
    if channel~="OFFICER"then return reject()end
    if AS.Right()~=true then AS.missed=true;return false end
    if kind=="Q"then
        if body~=""then return reject()end
        if officerReady()and not AS.replyAt then
            AS.replyAt=math.max(clock,AS.lastReply+AS.REPLY_GAP)+AS.Random(AS.REPLY_MIN,AS.REPLY_MAX)
        end
        return accept()
    end
    if blocked(sender)then return reject()end
    if kind=="I"then
        local sum,part,parts,piece=body:match("^(%x+)|(%d+)/(%d+)|(.*)$")
        part,parts=whole(part,1,AS.PARTS_MAX),whole(parts,1,AS.PARTS_MAX)
        if not sumOK(sum)or not part or not parts or part>parts then return reject()end
        local text2,pending=assemble("I|"..id.."|"..sum,id,part,parts,piece,clock)
        if not text2 then return pending and accept()or reject()end
        if receiveIndex(id,name,sum,text2)then return accept()end
        return reject()
    elseif kind=="N"then
        local nid,sum,part,parts,piece=body:match("^(%d+%.%d+)|(%x+)|(%d+)/(%d+)|(.*)$")
        part,parts=whole(part,1,AS.PARTS_MAX),whole(parts,1,AS.PARTS_MAX)
        if not nid or#nid>32 or not sumOK(sum)or not part or not parts or part>parts then return reject()end
        -- Somebody is answering a question we also wait for: wait a while longer.
        local w=AS.wants[wantKey(id,nid,sum)];if w then w.due=math.max(w.due,clock+AS.REQUEST_RETRY)end
        local text2,pending=assemble("N|"..id.."|"..nid.."|"..sum,id,part,parts,piece,clock)
        if not text2 then return pending and accept()or reject()end
        if receiveNight(id,name,nid,sum,text2)then return accept()end
        return reject()
    else -- R
        local owner,nid,sum=body:match("^([^|]*)|(%d+%.%d+)|(%x+)$")
        owner=owner and unesc(owner)
        local ownerID=owner and L.Text(owner,113)and identity(owner)
        if not ownerID or#nid>32 or not sumOK(sum)then return reject()end
        if ownerID==ownID()then
            if officerReady()then scheduleAnswer(ownerID,nid,sum,clock)end
        else
            local key=wantKey(ownerID,nid,sum);local w=AS.wants[key]
            if w then
                -- the same question was asked already: ours stays out and waits for the answer
                removeSet("R:"..key)
                w.queued=false;w.due=math.max(w.due,clock+AS.REQUEST_RETRY);w.tries=math.min(AS.REQUEST_TRIES,w.tries+1)
            end
        end
        return accept()
    end
end

-- What the interface reads ---------------------------------------------------------------------------------------------------------
-- The nights officers told us, in the shape of finished nights; only for an officer (unknown gives nothing).
function AS.Received(since)
    local store=AS.store;if not store or AS.Right()~=true or next(store.officers)==nil then return{}end
    local v=AS.viewCache
    if not v or v.rev~=AS.rev then
        v={rev=AS.rev,list={}}
        for _,ownerID in ipairs(sortedKeys(store.officers))do
            local rec=store.officers[ownerID]
            for _,id in ipairs(sortedKeys(rec.nights))do
                local n=rec.nights[id]
                v.list[#v.list+1]={eventID=id,activity=n.activity,begin=n.start,startsAt=n.start,endsAt=n.start,finish=n.start,scope="GUILD",received=true,
                    organizer=rec.name,organizerID=ownerID,people=n.people}
            end
        end
        AS.viewCache=v
    end
    local out={};for _,n in ipairs(v.list)do if n.begin>=(since or 0)then out[#out+1]=n end end
    return out
end
-- The own ratings told by organizers: newest first (id, start, activity, rating, organizer).
function AS.Mine(since)
    local store=AS.store;local out={}
    if not store then return out end
    for _,ownerID in ipairs(sortedKeys(store.mine))do
        local rec=store.mine[ownerID]
        for _,n in ipairs(rec.nights)do
            if n.start>=(since or 0)then out[#out+1]={id=n.id,startsAt=n.start,activity=n.activity,code=n.code,organizer=rec.name}end
        end
    end
    table.sort(out,function(a,b)
        if a.startsAt~=b.startsAt then return a.startsAt>b.startsAt end
        if a.id~=b.id then return a.id>b.id end
        return a.organizer<b.organizer
    end)
    return out
end
function AS.HasOfficerData()return AS.store~=nil and next(AS.store.officers)~=nil and AS.Right()==true end

if type(CreateFrame)=="function"then
    local frame=CreateFrame("Frame");AS.frame=frame
    pcall(frame.RegisterEvent,frame,"CHAT_MSG_ADDON")
    frame:SetScript("OnEvent",function(_,_,...)
        if not Z.db then return end
        local prefix=...
        if A.Safe(prefix)and prefix==AS.PREFIX then A.Guard("AttendanceShare: OnAddon",AS.OnAddon,...)end
    end)
    local acc=0
    frame:SetScript("OnUpdate",function(_,dt)
        if type(dt)~="number"or not Z.db then return end
        acc=acc+dt
        if acc>=1 then acc=0;A.Guard("AttendanceShare: Tick",AS.Tick)end
    end)
end
return AS

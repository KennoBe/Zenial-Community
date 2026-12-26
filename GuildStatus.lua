-- Member status of the own guild and officer messages. No interface here: later views read it through the API at the end of this file.
--  * Every client sends ONLY its own state (parts: "V" = the ZENIAL version, others are set by other modules through SetOwnPart, e.g.
--    "A" raid access, "C" cooldowns). A change is collected and goes out at most once a minute; a state that waits is replaced.
--    After the login one question (1Q) is asked; everybody who hears a question answers after a random wait with his own state
--    (several questions in the wait give one answer).
--  * Only senders on the guild list are heard. Kept per guild in ZenialCommunityDB.guildStatus, a member for 14 days at most; who
--    certainly left the guild (complete list) is deleted. Unknown deletes nothing. The records of other guilds stay (a twin in another guild
--    or in none does not delete them); only the three guilds seen last are kept.
--  * Officer messages (guild master or a rank with flag 22, like AttendanceShare): at most 200 characters, 30 days, at most 10 shown.
--    A message counts only if the SENDER and the named AUTHOR are officers on the guild list; the field "author" alone never gives a
--    right. A message younger than 10 minutes counts only from its author himself. Officers pass on what is shown (at most 10 messages,
--    at most 20 deletion marks) when a question is answered, from an own small queue and budget; a sender is answered once in 10 minutes.
--    Unknown rank = no right.
-- Hidden addon prefix on the GUILD channel, only while the profile is shared and the membership is confirmed (GuildActivity.CanShare).
-- Messages (version 1), at most 240 bytes, text escaped as %XX for the separators and control characters:
--   1Q|                          asks for the states once after the login
--   1K|checks                    right before the question: 3 characters (identity + state) for every state of an online member that the
--                                asker holds and that is younger than 2 days, at most 3 messages; who finds the own state among them does not
--                                answer for this asker (old versions ignore the kind K and answer as before)
--   1S|sum|part/parts|K=v;K=v    the own state; only a complete set with the named checksum counts
--   1N|id|part/parts|author|text an officer message (id = checksum of the author, server time, counter)
--   1X|id:at;id:at               deleted messages (kept as marks for 30 days)
-- Other modules read through GuildStatus.Get / Part / All / Each / News and are told by GuildStatus.OnChange(fn).
local Z,L,A=ZenialCommunity,ZenialCommunity.Logic,ZenialCommunity.Adapter
local DAY=86400
local GS={PREFIX="ZENIALGM1",VERSION=1,MESSAGE_BYTES=240,SEND_GAP=2,HOURLY_MAX=200,SEND_TRIES=5,RETRY_GAP=30,
    HELLO_MIN=20,HELLO_MAX=40,REPLY_MIN=1,REPLY_BASE=3,REPLY_ONLINE_MAX=20,REPLY_GAP=60,STAND_GAP=60,COLLECT=5,
    MEMBER_TTL=14*DAY,NEWS_TTL=30*DAY,NEWS_MAX=10,NEWS_CHARS=200,NEWS_BYTES=800,TEXT_SLACK=DAY,PARTS_MAX=8,VALUE_MAX=300,KEYS_MAX=26,
    GUILD_MAX=3,MEMBERS_MAX=1000,NEWS_KEEP=40,DELS_MAX=200,SENDER_WINDOW=600,SENDER_MAX=200,SENDERS_KEEP=1000,
    ASSEMBLY_MAX=24,ASSEMBLY_TTL=300,QUEUE_MAX=120,CHECK_GAP=2,PURGE=60,FLAG_GAP=30,OFFICER_FLAG=22,
    ASK_GAP=600,KNOWN_TTL=120,KNOWN_MAX=100,KNOWN_AGE=2*DAY,KNOWN_MSGS=3,RELAY_QUEUE_MAX=40,RELAY_HOURLY=60,RELAY_DELS=20,NEWS_FRESH=600,DELS_RESERVE=40}
Z.GuildStatus=GS
GS.rev=0
GS.stats={sent=0,received=0,rejected=0}
function GS.Random(min,max)return min+(max-min)*math.random()end
-- Everything that belongs to the guild of the moment and lives in memory only (the own parts stay).
function GS.Reset()
    GS.queue,GS.senders,GS.assembly,GS.since,GS.flags,GS.askers={},{},{},{},{},{}
    GS.known,GS.waiting={},{}
    GS.joined,GS.askAt,GS.replyAt,GS.lastReply,GS.standAt,GS.lastStand,GS.sentTimes=nil,nil,nil,-10000,nil,-10000,{}
    GS.relayTimes={}
    GS.nextSend,GS.nextCheck,GS.nextPurge,GS.notify=0,0,0,false
end
GS.Reset()
GS.parts=GS.parts or{}
GS.listeners=GS.listeners or{}
GS.startAt=0

local function sortedKeys(t)local out={};for k in pairs(t or{})do if type(k)=="string"then out[#out+1]=k end end;table.sort(out);return out end
local function count(t)local n=0;for _ in pairs(t or{})do n=n+1 end;return n end
local function whole(v,min,max)
    if type(v)~="string"or#v>10 or not v:match("^%d+$")then return nil end
    v=tonumber(v);return L.Int(v,min,max)and v or nil
end
local function ownID()return(L.Identity(Z.me and Z.me.target))end
local function identity(name)local id=L.Identity(name);return id end
local function esc(s)return(s:gsub("[%%|;,:=%c]",function(c)return string.format("%%%02X",c:byte())end))end
local function unesc(s)
    if type(s)~="string"or s:gsub("%%%x%x",""):find("%",1,true)then return nil end
    return(s:gsub("%%(%x%x)",function(h)return string.char(tonumber(h,16))end))
end
-- Number of characters of a UTF-8 text; nil when it is damaged.
local function charCount(s)
    local n,i,len=0,1,#s
    while i<=len do
        local c=s:byte(i)
        local extra=c<128 and 0 or c>=194 and c<=223 and 1 or c>=224 and c<=239 and 2 or c>=240 and c<=244 and 3 or nil
        if not extra then return nil end
        for j=1,extra do local b=s:byte(i+j);if not b or b<128 or b>191 then return nil end end
        i=i+1+extra;n=n+1
    end
    return n
end
local HEX,MOD="0123456789abcdef",4294967291
local function hash(text)
    local h=5381
    for i=1,#text,48 do
        local bytes={text:byte(i,math.min(i+47,#text))}
        for j=1,#bytes do h=(h*131+bytes[j])%MOD end
    end
    h=(h*131+#text)%MOD
    local out={}
    for i=8,1,-1 do local d=h%16;out[i]=HEX:sub(d+1,d+1);h=(h-d)/16 end
    return table.concat(out)
end
GS.Hash=hash
local function sumOK(s)return type(s)=="string"and s:match("^%x%x%x%x%x%x%x%x$")~=nil end

-- Versions ----------------------------------------------------------------------------------------------------------------------
local PRE={alpha=1,beta=2}
local function parseVersion(v)
    if type(v)~="string"or#v>32 then return nil end
    local a,b,c,rest=v:match("^(%d+)%.(%d+)%.(%d+)(.*)$")
    if not a or#a>6 or#b>6 or#c>6 then return nil end
    local rank,n=3,0
    if rest~=""then
        local kind,num=rest:match("^%-(%a+)%.(%d+)$")
        if not kind or not PRE[kind]or#num>6 then return nil end
        rank,n=PRE[kind],tonumber(num)
    end
    return{tonumber(a),tonumber(b),tonumber(c),rank,n}
end
-- -1, 0, 1; nil when one of them is no version "x.y.z" or "x.y.z-alpha.N" / "x.y.z-beta.N". A pre-release is older than the same version without addition.
function GS.CompareVersion(a,b)
    local x,y=parseVersion(a),parseVersion(b)
    if not x or not y then return nil end
    for i=1,5 do if x[i]~=y[i]then return x[i]<y[i]and-1 or 1 end end
    return 0
end
local function ownVersion()
    local v=Z.ADDON_VERSION
    if type(v)=="string"and parseVersion(v)then return v end
    return nil
end

-- Guild, rights, time ---------------------------------------------------------------------------------------------------------------
-- The game blocks the guild functions for addons in combat: there nothing of them is called and the last known name, permission
-- and flag stay.
local function inCombat()return A.Call(InCombatLockdown)==true end
local function guildName()
    if inCombat()then return GS.lastName end
    local G=Z.GuildActivity;GS.lastName=G and G.Confirmed and G.Confirmed()or nil
    return GS.lastName
end
local function guildKeyOf(name)local G=Z.GuildActivity;return G and type(name)=="string"and G.GuildKey and G.GuildKey(name)or nil end
local function canShare()
    if inCombat()then return GS.lastShare==true and Z.db~=nil and not Z.offlineOnly and Z.db.visible==true end
    local G=Z.GuildActivity;GS.lastShare=G~=nil and G.CanShare()
    return GS.lastShare
end
local function blocked(name)
    local key=Z.ResolvePeerKey and Z.ResolvePeerKey(name)
    return key~=nil and Z.db and Z.db.blocked and Z.db.blocked[key]~=nil
end
local mapRev,mapState,mapGuild
-- The loaded guild list: identities, names, rank indices (0 = guild master), whether it is complete. nil while it is not loaded.
local function members()
    local S=Z.Social;local info=S and S.GuildMembers and S.GuildMembers()
    if not(info and info.loaded)then return nil end
    if mapRev~=info.revision or mapGuild~=info.guild or not mapState then
        local ids,names,rank,up={},{},{},{}
        for _,m in ipairs(info.members)do
            if m.id then ids[m.id]=true;names[m.id]=m.name;if m.online then up[m.id]=true end;if type(m.rankIndex)=="number"then rank[m.id]=m.rankIndex end end
        end
        mapState={ids=ids,names=names,rank=rank,up=up};mapRev=info.revision;mapGuild=info.guild
    end
    mapState.complete=info.complete==true;mapState.online=tonumber(info.online)or 0
    return mapState
end
-- true / false / nil (unknown) for the flag of a rank; the guild master (index 0) holds every right. Never a guess.
local function rankFlag(rankIndex)
    if rankIndex==0 then return true end
    local clock=A.Clock();local c=GS.flags[rankIndex]
    if c and(inCombat()or clock-c.at<GS.FLAG_GAP)then return c.v end
    if inCombat()then return nil end
    local gi=type(C_GuildInfo)=="table"and C_GuildInfo or nil
    local v
    local flags=gi and A.Call(gi.GuildControlGetRankFlags,rankIndex+1)
    if type(flags)=="table"and A.Safe(flags)and(type(canaccesstable)~="function"or A.Call(canaccesstable,flags)==true)then
        local ok,x=pcall(function()return flags[GS.OFFICER_FLAG]end)
        if ok and A.Safe(x)and type(x)=="boolean"then v=x end
    end
    GS.flags[rankIndex]={v=v,at=clock}
    return v
end
local function rankOf(id,m)
    local r=m and m.rank[id]
    if r==nil and id==ownID()and not inCombat()then
        local _,_,index=A.Call(GetGuildInfo,"player")
        r=A.Safe(index)and type(index)=="number"and index or nil
    end
    return type(r)=="number"and r>=0 and r or nil
end
-- Officer by the guild list and the rank flags; unknown = no right.
local function isOfficer(id,m)
    m=m or members()
    if not m or not id or not m.ids[id]then return false end
    local r=rankOf(id,m)
    return r~=nil and rankFlag(r)==true
end

-- Stored data -------------------------------------------------------------------------------------------------------------------
local function cleanValue(v)return type(v)=="string"and#v<=GS.VALUE_MAX and not v:find("[%z\1-\31\127]")end
local function cleanMember(raw,now)
    if type(raw)~="table"or not L.Text(raw.name,113)or not L.Int(raw.at,1,4102444799)or now-raw.at>GS.MEMBER_TTL or type(raw.parts)~="table"then return nil end
    local parts,n={},0
    for k,v in pairs(raw.parts)do
        if type(k)=="string"and k:match("^%u$")and cleanValue(v)and n<GS.KEYS_MAX then parts[k]=v;n=n+1 end
    end
    if n==0 then return nil end
    return{name=raw.name,at=raw.at,parts=parts}
end
local function newsID(id)return type(id)=="string"and#id<=40 and id:match("^%x%x%x%x%x%x%x%x%-%d+%-%d+$")~=nil end
local function newsTime(id)return tonumber(id:match("^%x+%-(%d+)%-"))end
local function cleanText(text)
    if type(text)~="string"or#text>GS.NEWS_BYTES*2 then return nil end
    text=text:gsub("[%z\1-\31\127]"," "):gsub("|","/"):gsub("%s+"," "):gsub("^ ",""):gsub(" $","")
    local n=charCount(text)
    if not n or n<1 or n>GS.NEWS_CHARS or#text>GS.NEWS_BYTES then return nil end
    return text
end
local function cleanGuild(raw,now)
    local g={name=raw.name,seen=L.Int(raw.seen,1,4102444799)and raw.seen or now,seq=L.Int(raw.seq,0,2147483646)and raw.seq or 0,members={},news={},dels={}}
    if type(raw.members)=="table"then
        local n=0
        for id,m in pairs(raw.members)do
            local clean=type(id)=="string"and#id<=113 and n<GS.MEMBERS_MAX and cleanMember(m,now)
            if clean then g.members[id]=clean;n=n+1 end
        end
    end
    if type(raw.dels)=="table"then
        local n=0
        for id,at in pairs(raw.dels)do
            if newsID(id)and L.Int(at,1,4102444799)and now-at<=GS.NEWS_TTL and n<GS.DELS_MAX then g.dels[id]=at;n=n+1 end
        end
    end
    if type(raw.news)=="table"then
        local n=0
        for id,item in pairs(raw.news)do
            if newsID(id)and not g.dels[id]and type(item)=="table"and L.Text(item.author,113)and L.Text(item.authorName,113)and cleanText(item.text)==item.text
                and newsTime(id)and now-newsTime(id)<=GS.NEWS_TTL and n<GS.NEWS_KEEP and hash(item.author)==id:sub(1,8)then
                g.news[id]={author=item.author,authorName=item.authorName,text=item.text};n=n+1
            end
        end
    end
    return g
end
local function store()
    if Z.offlineOnly then return nil end
    local root=ZenialCommunityDB;if type(root)~="table"then return nil end
    local s=root.guildStatus
    if GS.cleaned~=s or type(s)~="table"then
        local now,fresh=A.Now(),{version=1,guilds={}}
        if type(s)=="table"and s.version==1 and type(s.guilds)=="table"then
            local list={}
            for key,raw in pairs(s.guilds)do
                if type(key)=="string"and#key<=160 and type(raw)=="table"and L.Text(raw.name,64)then list[#list+1]={key=key,g=cleanGuild(raw,now)}end
            end
            table.sort(list,function(x,y)if x.g.seen~=y.g.seen then return x.g.seen>y.g.seen end;return x.key<y.key end)
            for i=1,math.min(#list,GS.GUILD_MAX)do fresh.guilds[list[i].key]=list[i].g end
        end
        root.guildStatus=fresh;GS.cleaned=fresh;s=fresh
    end
    return s
end
GS.Store=store
-- The record of the own guild; nil outside a guild or without a confirmed name.
local function guildRecord(create)
    local name=guildName();local key=guildKeyOf(name);local s=key and store()
    if not s then return nil end
    local g=s.guilds[key]
    if not g then
        if not create or not L.Text(name,64)then return nil end
        g={name=name,seen=A.Now(),seq=0,members={},news={},dels={}};s.guilds[key]=g
        while count(s.guilds)>GS.GUILD_MAX do
            local drop;for k,other in pairs(s.guilds)do if k~=key and(not drop or other.seen<s.guilds[drop].seen)then drop=k end end
            if not drop then break end
            s.guilds[drop]=nil
        end
    end
    return g,key
end

local function changed()
    GS.rev=GS.rev+1;GS.notify=true
end
-- Tells the readers once, at most once a second (from the tick).
local function flush()
    if not GS.notify then return end
    GS.notify=false
    if Z.MarkDirty then Z.MarkDirty("guildRoster")end
    local U=Z.UI;if U and U.OnGuildStatusChanged then A.Guard("GuildStatus view: OnGuildStatusChanged",U.OnGuildStatusChanged)end
    for _,fn in ipairs(GS.listeners)do pcall(fn)end
end

function GS.Initialize()
    GS.cleaned=nil;GS.Reset();GS.startAt=A.Clock();GS.rev=GS.rev+1
    GS.registered=nil
    store()
end

-- Own state ------------------------------------------------------------------------------------------------------------------------
-- A part of the own state: key one capital letter (not "V"), value a short text without control characters; nil or "" removes it.
function GS.SetOwnPart(key,value)
    if type(key)~="string"or not key:match("^%u$")or key=="V"then return false end
    if value==""then value=nil end
    if value~=nil and not cleanValue(value)then return false end
    if GS.parts[key]==value then return true end
    if value~=nil and GS.parts[key]==nil and count(GS.parts)>=GS.KEYS_MAX-1 then return false end
    GS.parts[key]=value
    GS.standDirty=true;changed()
    return true
end
local function ownParts()
    local out={};for k,v in pairs(GS.parts)do out[k]=v end
    out.V=ownVersion()
    return out
end
local function encodeParts(p)
    local keys,out={},{}
    for k in pairs(p)do keys[#keys+1]=k end
    table.sort(keys,function(a,b)if a=="V"then return b~="V"end;if b=="V"then return false end;return a<b end)
    for _,k in ipairs(keys)do out[#out+1]=k.."="..esc(p[k])end
    return table.concat(out,";")
end
local function standBody()return encodeParts(ownParts())end
-- Check of a state: 3 characters (18 bits) of identity and state in the form its owner sends it (a stored state is encoded again).
local B64="ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local function stateCheck(id,body)
    local v=tonumber(hash(id.."|"..hash(body)):sub(1,5),16)%262144
    local a,b,c=math.floor(v/4096),math.floor(v/64)%64,v%64
    return B64:sub(a+1,a+1)..B64:sub(b+1,b+1)..B64:sub(c+1,c+1)
end
-- The checks of the states of online members that are held here and younger than KNOWN_AGE, in at most KNOWN_MSGS messages "1K|";
-- what does not fit stays out (it is answered as before).
local function knownTexts(g,m)
    local me,now,list=ownID(),A.Now(),{}
    for id,mem in pairs(g.members)do
        if id~=me and m.up[id]and now-mem.at<GS.KNOWN_AGE and mem.at<=now+GS.TEXT_SLACK then list[#list+1]=id end
    end
    table.sort(list)
    local per,texts,cur=math.floor((GS.MESSAGE_BYTES-3)/3),{},{}
    for _,id in ipairs(list)do
        if#texts>=GS.KNOWN_MSGS then break end
        cur[#cur+1]=stateCheck(id,encodeParts(g.members[id].parts))
        if#cur==per then texts[#texts+1]="1K|"..table.concat(cur);cur={}end
    end
    if#cur>0 and#texts<GS.KNOWN_MSGS then texts[#texts+1]="1K|"..table.concat(cur)end
    return texts
end
-- Whether one of the askers of this wait needs the own state: no checks heard from him, or the own state is not among them.
-- An asker that is not answered is not held to the wait of 10 minutes: a question of his after a relogin is answered.
local function standWanted(clock)
    local waiting=GS.waiting;GS.waiting={}
    local me=ownID();if not me or next(waiting)==nil then return true end
    local mine,want
    for asker in pairs(waiting)do
        local row=GS.known[asker];GS.known[asker]=nil -- the checks belong to this one question
        if row and clock-row.at<=GS.KNOWN_TTL then
            mine=mine or stateCheck(me,standBody())
            if row.set[mine]then GS.askers[asker]=nil else want=true end
        else want=true end
    end
    return want==true
end

-- Queue and sending ---------------------------------------------------------------------------------------------------------------------
local function removeSet(set)local q=GS.queue;for i=#q,1,-1 do if q[i].set==set then table.remove(q,i)end end end
-- Passed-on messages (relay) have their own small share of the queue; when the queue is full the oldest of them gives way, so the own
-- state is never blocked by them.
local function relayCount()local n=0;for _,x in ipairs(GS.queue)do if x.relay then n=n+1 end end;return n end
local function dropOldestRelay()
    for _,x in ipairs(GS.queue)do if x.relay then removeSet(x.set);return true end end
    return false
end
local function enqueue(set,texts,relay)
    removeSet(set)
    if relay and#texts>GS.RELAY_QUEUE_MAX then return false end
    while#GS.queue+#texts>GS.QUEUE_MAX or relay and relayCount()+#texts>GS.RELAY_QUEUE_MAX do
        if not dropOldestRelay()then return false end
    end
    for _,text in ipairs(texts)do GS.queue[#GS.queue+1]={set=set,text=text,due=A.Clock(),tries=0,relay=relay or nil}end
    return true
end
-- A text in parts behind a head: head, part/parts, piece. nil: too long.
local function inParts(head,body)
    local budget=GS.MESSAGE_BYTES-#(head..GS.PARTS_MAX.."/"..GS.PARTS_MAX.."|")
    local parts=math.max(1,math.ceil(#body/budget))
    if parts>GS.PARTS_MAX then return nil end
    local out={}
    for i=1,parts do out[i]=head..i.."/"..parts.."|"..body:sub((i-1)*budget+1,i*budget)end
    return out
end
local function transportReady()
    local fn=C_ChatInfo and C_ChatInfo.SendAddonMessage
    return type(fn)=="function"and A.Call(C_ChatInfo.InChatMessagingLockdown)==false
end
function GS.Register()
    if GS.registered then return true end
    local fn=C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix
    if type(fn)~="function"then return false end
    local r=A.Call(fn,GS.PREFIX);local e=Enum and Enum.RegisterAddonMessagePrefixResult
    GS.registered=r==true or r~=nil and(r==(e and e.Success or 0)or e~=nil and r==e.DuplicatePrefix)or false
    return GS.registered
end
local function send(item,clock)
    GS.nextSend=clock+GS.SEND_GAP
    local called,r=pcall(C_ChatInfo.SendAddonMessage,GS.PREFIX,item.text,"GUILD")
    local e=Enum and Enum.SendAddonMessageResult
    if called and A.Safe(r)and(r==nil or r==true or r==(e and e.Success or 0))then
        local list=item.relay and GS.relayTimes or GS.sentTimes
        list[#list+1]=clock;GS.stats.sent=GS.stats.sent+1;return true
    end
    GS.nextSend=clock+GS.RETRY_GAP
    return false
end
-- The own state as a set; it replaces an older one that still waits.
local function queueStand()
    local body=standBody();if body==""then return false end
    local texts=inParts("1S|"..hash(body).."|",body)
    if not texts or not enqueue("S",texts)then return false end
    GS.standDirty=false;GS.standAt=nil;GS.lastStand=A.Clock()
    return true
end
local function queueNews(id,g,relay)
    local n=g.news[id];if not n then return false end
    local texts=inParts("1N|"..id.."|",esc(n.authorName).."|"..esc(n.text))
    return texts~=nil and enqueue("N:"..id,texts,relay)
end
-- Deletion marks: one mark (only), or for passing on the newest ones (relay): not older than 30 days, at most RELAY_DELS.
local function queueDels(g,only,relay)
    local list={}
    if only then
        if g.dels[only]then list[1]=only..":"..g.dels[only]end
    else
        local ids,now={},A.Now()
        for id,at in pairs(g.dels)do if now-at<GS.NEWS_TTL then ids[#ids+1]=id end end
        table.sort(ids,function(x,y)if g.dels[x]~=g.dels[y]then return g.dels[x]>g.dels[y]end;return x<y end)
        for i=#ids,GS.RELAY_DELS+1,-1 do ids[i]=nil end
        table.sort(ids)
        for _,id in ipairs(ids)do list[#list+1]=id..":"..g.dels[id]end
    end
    if#list==0 then return true end
    local texts,cur={},"1X|"
    for _,item in ipairs(list)do
        if#cur+#item+1>GS.MESSAGE_BYTES then texts[#texts+1]=cur:sub(1,-2);cur="1X|"end
        cur=cur..item..";"
    end
    texts[#texts+1]=cur:sub(1,-2)
    return enqueue(only and"X:"..only or"X",texts,relay)
end

-- Rows kept by the tick ---------------------------------------------------------------------------------------------------------------------
local function trimNews(g)
    local ids={};for id in pairs(g.news)do ids[#ids+1]=id end
    table.sort(ids,function(a,b)local x,y=newsTime(a),newsTime(b);if x~=y then return x>y end;return a>b end)
    for i=GS.NEWS_KEEP+1,#ids do g.news[ids[i]]=nil end
end
local function prune(g,m,now,gkey)
    local gone=false
    for id,mem in pairs(g.members)do
        if now-mem.at>GS.MEMBER_TTL or m and m.complete and mapGuild and guildKeyOf(mapGuild)==gkey and not m.ids[id]then g.members[id]=nil;gone=true end
    end
    for id in pairs(g.news)do if now-newsTime(id)>GS.NEWS_TTL then g.news[id]=nil;gone=true end end
    for id,at in pairs(g.dels)do if now-at>GS.NEWS_TTL then g.dels[id]=nil end end
    if gone then changed()end
end
-- Tick ---------------------------------------------------------------------------------------------------------------------------------
function GS.Tick()
    local G=Z.GuildActivity
    if not Z.db or not G or not store()then return false end
    if Z.offlineOnly then return false end
    if inCombat()then return false end -- neither guild functions nor work nor messages in a fight
    local clock=A.Clock()
    local gkey=guildKeyOf(guildName())
    flush()
    if clock>=GS.nextCheck then
        GS.nextCheck=clock+GS.CHECK_GAP
        if clock>=GS.nextPurge then
            GS.nextPurge=clock+GS.PURGE
            for id,row in pairs(GS.senders)do if clock-row.at>GS.SENDER_WINDOW then GS.senders[id]=nil end end
            for id,at in pairs(GS.askers)do if clock-at>=GS.ASK_GAP then GS.askers[id]=nil end end
            for id,row in pairs(GS.known)do if clock-row.at>GS.KNOWN_TTL then GS.known[id]=nil end end
            for key,asm in pairs(GS.assembly)do if clock-asm.at>GS.ASSEMBLY_TTL then GS.assembly[key]=nil end end
            local g=gkey and guildRecord(false);if g then g.seen=A.Now();prune(g,members(),A.Now(),gkey)end
        end
    end
    if not gkey then return false end
    if GS.guildKey~=gkey then local first=GS.guildKey==nil;GS.guildKey=gkey;if not first then GS.Reset()end end
    if not GS.Register()then return false end
    local share=canShare();local m=members()
    if share and m and not GS.joined then
        -- Question and own state go out once after every login, 20 to 40 s later.
        GS.joined=clock;GS.askAt=clock+GS.Random(GS.HELLO_MIN,GS.HELLO_MAX);GS.standAt=GS.askAt;GS.standDirty=true
    end
    if not share then return false end
    if GS.askAt and clock>=GS.askAt then
        -- The checks go first, in a set of their own: a lost one never takes the question with it (the others then answer more, never less).
        local g=guildRecord(false)
        local texts=g and knownTexts(g,m)or{}
        if#texts>0 then enqueue("K",texts)end
        if enqueue("Q",{"1Q|"})then GS.askAt=nil end
    end
    if GS.standDirty and GS.joined and not GS.askAt then
        -- A change is collected for a few seconds and goes out at most once a minute; the one that waits is replaced.
        if not GS.standAt then GS.standAt=math.max(clock+GS.COLLECT,GS.lastStand+GS.STAND_GAP)end
        if clock>=GS.standAt and clock>=GS.lastStand+GS.STAND_GAP then queueStand()end
    end
    if GS.replyAt and clock>=GS.replyAt then
        GS.replyAt=nil
        local g=guildRecord(false)
        local want,officer=standWanted(clock),g and isOfficer(ownID(),m)
        if want or officer then GS.lastReply=clock end -- an answer that is not sent holds nothing up
        if want then queueStand()end
        if officer then
            -- Only what is shown (newest last in the queue, so a full queue drops the oldest first), and the newest deletion marks.
            local shown=GS.News()
            for i=#shown,1,-1 do queueNews(shown[i].id,g,true)end
            queueDels(g,nil,true)
        end
    end
    if clock<GS.nextSend or not transportReady()then return false end
    local function recent(sent)
        local w=0
        for i=1,#sent do if clock-sent[i]<3600 then w=w+1;sent[w]=sent[i]end end
        for i=#sent,w+1,-1 do sent[i]=nil end
        return w
    end
    local own,passed=recent(GS.sentTimes),recent(GS.relayTimes)
    for _,item in ipairs(GS.queue)do
        -- The own state and the passed-on messages have their own hourly budget.
        if item.due<=clock and(item.relay and passed<GS.RELAY_HOURLY or not item.relay and own<GS.HOURLY_MAX)then
            if send(item,clock)then
                for i,x in ipairs(GS.queue)do if x==item then table.remove(GS.queue,i);break end end
                return true
            end
            item.tries=item.tries+1
            if item.tries>=GS.SEND_TRIES then removeSet(item.set)else item.due=clock+GS.RETRY_GAP end
            return false
        end
    end
    return false
end

-- Receiving -------------------------------------------------------------------------------------------------------------------------------
local function senderAllowed(id,clock)
    local s=GS.senders;local row=s[id]
    if not row or clock-row.at>GS.SENDER_WINDOW then
        if not row and count(s)>=GS.SENDERS_KEEP then return false end
        row={at=clock,n=0};s[id]=row
    end
    if row.n>=GS.SENDER_MAX then return false end
    row.n=row.n+1;return true
end
-- Collects the parts of one set. The whole text, or nil (second value true: kept, waiting for more).
local function assemble(key,owner,part,parts,piece,clock)
    if parts==1 then return piece end
    local asm=GS.assembly[key]
    if not asm then
        if count(GS.assembly)>=GS.ASSEMBLY_MAX then
            local oldest;for k,o in pairs(GS.assembly)do if not oldest or o.at<GS.assembly[oldest].at then oldest=k end end
            GS.assembly[oldest]=nil
        end
        asm={n=parts,got={},have=0,at=clock,owner=owner};GS.assembly[key]=asm
    end
    if asm.n~=parts then GS.assembly[key]=nil;return nil end
    if not asm.got[part]then asm.got[part]=piece;asm.have=asm.have+1 end
    asm.at=clock
    if asm.have<asm.n then return nil,true end
    GS.assembly[key]=nil
    return table.concat(asm.got,"",1,asm.n)
end
local function parseStand(body)
    local parts,n={},0
    for item in(body..";"):gmatch("([^;]*);")do
        local k,v=item:match("^(%u)=(.*)$")
        if not k or parts[k]or n>=GS.KEYS_MAX then return nil end
        v=unesc(v);if not v or not cleanValue(v)then return nil end
        parts[k]=v;n=n+1
    end
    if n==0 then return nil end
    if parts.V and not parseVersion(parts.V)then parts.V=nil end
    return parts
end
local function samePartsList(a,b)
    for k,v in pairs(a)do if b[k]~=v then return false end end
    for k in pairs(b)do if a[k]==nil then return false end end
    return true
end
local function receiveStand(id,name,sum,body)
    if hash(body)~=sum then return false end
    local parts=parseStand(body);if not parts then return false end
    local g=guildRecord(true);if not g then return false end
    local have=g.members[id]
    if not have and count(g.members)>=GS.MEMBERS_MAX then return false end
    local same=have and samePartsList(have.parts,parts)
    g.members[id]={name=name,at=A.Now(),parts=parts}
    if not same then changed()end
    return true
end
local function receiveNews(senderID,id,text)
    local author,body=text:match("^([^|]*)|(.*)$")
    author=author and unesc(author);body=body and unesc(body)
    local authorID=author and identity(author)
    local clean=body and cleanText(body)
    if not authorID or not clean or clean~=body or hash(authorID)~=id:sub(1,8)then return false end
    local now=A.Now();local created=newsTime(id)
    if not created or created>now+GS.TEXT_SLACK or now-created>GS.NEWS_TTL then return false end
    local m=members();if not m then return false end
    -- Sender and named author must both be officers on the guild list; the field "author" alone gives nothing.
    if not isOfficer(senderID,m)or not isOfficer(authorID,m)then return false end
    -- A fresh message comes from its author himself; only an older one may be passed on by another officer.
    if now-created<GS.NEWS_FRESH and senderID~=authorID then return false end
    local g=guildRecord(true);if not g then return false end
    if g.dels[id]then return true end -- deleted: a late copy is no change
    removeSet("N:"..id) -- somebody else passes it on already
    if g.news[id]then return true end
    g.news[id]={author=authorID,authorName=m.names[authorID]or author,text=clean}
    trimNews(g)
    changed();return true
end
local function receiveDels(senderID,body)
    local m=members();if not m or not isOfficer(senderID,m)then return false end
    local g=guildRecord(true);if not g then return false end
    local now,list=A.Now(),{}
    -- First everything is checked, then applied: one damaged item refuses the whole message.
    for item in(body..";"):gmatch("([^;]*);")do
        local id,at=item:match("^(%x+%-%d+%-%d+):(%d+)$")
        at=at and whole(at,1,4102444799)
        if not id or not newsID(id)or not at or#list>=40 then return false end
        list[#list+1]={id=id,at=at}
    end
    local any=false
    for _,x in ipairs(list)do
        local id,at=x.id,x.at
        if at<=now+GS.TEXT_SLACK and now-at<=GS.NEWS_TTL and not g.dels[id]then
            local known=g.news[id]~=nil
            -- A mark of an unknown message is only kept while there is room beside a reserve for the marks of known ones.
            local room=known and GS.DELS_MAX or GS.DELS_MAX-GS.DELS_RESERVE
            if count(g.dels)<room then
                g.dels[id]=math.min(at,now);any=true
                if known then g.news[id]=nil end
                removeSet("N:"..id)
            end
        end
    end
    if any then changed()end
    return true
end
function GS.OnAddon(prefix,text,channel,sender)
    if not A.Safe(prefix)or prefix~=GS.PREFIX or not A.Safe(text,channel,sender)or type(sender)~="string"or type(text)~="string"or type(channel)~="string"then return false end
    local db=Z.db
    if not db or Z.offlineOnly or not store()or not guildName()or#text>GS.MESSAGE_BYTES or channel~="GUILD"then return false end
    local id,name=L.Identity(sender);if not id or not name or id==ownID()then return false end
    local kind,body=text:match("^1(%u)|(.*)$")
    local function reject()GS.stats.rejected=GS.stats.rejected+1;return false end
    if not kind then if not text:match("^%d%u|")then reject()end;return false end
    if not kind:match("^[QSNXK]$")then return false end
    local clock=A.Clock()
    local function accept()GS.stats.received=GS.stats.received+1;return true end
    -- Only members of the own guild are heard.
    local m=members()
    if not(m and m.ids[id])or blocked(sender)or not senderAllowed(id,clock)then return reject()end
    if kind=="Q"then
        if body~=""then return reject()end
        if canShare()then
            -- A sender is answered once in 10 minutes; a question heard sooner again is no reason to send.
            local last=GS.askers[id]
            if last and clock-last<GS.ASK_GAP or not last and count(GS.askers)>=GS.SENDERS_KEEP then return reject()end
            GS.askers[id]=clock;GS.waiting[id]=true
            if not GS.replyAt then
                -- Several questions in the wait are answered once.
                GS.replyAt=math.max(clock,GS.lastReply+GS.REPLY_GAP)+GS.Random(GS.REPLY_MIN,GS.REPLY_BASE+math.min(GS.REPLY_ONLINE_MAX,m.online))
            end
        end
        return accept()
    elseif kind=="K"then
        -- Checks of the states the asker holds; kept for a short time and read when the answer is due.
        if body==""or#body%3~=0 or body:find("[^A-Za-z0-9+/]")then return reject()end
        if not canShare()then return accept()end
        local row=GS.known[id]
        if not row or clock-row.at>GS.KNOWN_TTL then
            if not row and count(GS.known)>=GS.KNOWN_MAX then return reject()end
            row={at=clock,set={},msgs=0};GS.known[id]=row
        end
        if row.msgs>=GS.KNOWN_MSGS then return reject()end
        row.msgs=row.msgs+1;row.at=clock
        for i=1,#body,3 do row.set[body:sub(i,i+2)]=true end
        return accept()
    elseif kind=="S"then
        local sum,part,parts,piece=body:match("^(%x+)|(%d+)/(%d+)|(.*)$")
        part,parts=whole(part,1,GS.PARTS_MAX),whole(parts,1,GS.PARTS_MAX)
        if not sumOK(sum)or not part or not parts or part>parts then return reject()end
        local text2,pending=assemble("S|"..id.."|"..sum,id,part,parts,piece,clock)
        if not text2 then return pending and accept()or reject()end
        return receiveStand(id,m.names[id]or name,sum,text2)and accept()or reject()
    elseif kind=="N"then
        local nid,part,parts,piece=body:match("^(%x+%-%d+%-%d+)|(%d+)/(%d+)|(.*)$")
        part,parts=whole(part,1,GS.PARTS_MAX),whole(parts,1,GS.PARTS_MAX)
        if not nid or not newsID(nid)or not part or not parts or part>parts then return reject()end
        local text2,pending=assemble("N|"..id.."|"..nid,id,part,parts,piece,clock)
        if not text2 then return pending and accept()or reject()end
        return receiveNews(id,nid,text2)and accept()or reject()
    end
    return receiveDels(id,body)and accept()or reject()
end

-- Officer messages (own) -----------------------------------------------------------------------------------------------------------------
-- Whether the own character holds the officer right (guild master or the rank flag); unknown = false.
function GS.IsOfficer()return isOfficer(ownID())end
-- Officer right of any character by the loaded guild list: true / false / nil (unknown) and the rank index (0 = guild master) or nil.
-- nil: list not loaded, rank unknown, flag not readable, or the identity is missing on an incomplete list. false only when certain
-- (on the list with a rank without the flag, or not on a complete list).
function GS.OfficerState(id)
    local m=members()
    if not m or type(id)~="string"or id==""then return nil end
    if not m.ids[id]then if m.complete then return false end;return nil end
    local r=rankOf(id,m)
    if r==nil then return nil end
    local flag=rankFlag(r)
    if flag==nil then return nil,r end
    return flag,r
end
-- Posts a message as an officer. Returns the id, or nil and a reason: "forbidden" (no officer right), "invalid" (text), "unavailable".
function GS.PostNews(text)
    local t=cleanText(type(text)=="string"and text:match("^%s*(.-)%s*$")or nil)
    if not t then return nil,"invalid"end
    local me=ownID();local m=members()
    if not me or not m or not canShare()then return nil,"unavailable"end
    if not isOfficer(me,m)then return nil,"forbidden"end
    local g=guildRecord(true);if not g then return nil,"unavailable"end
    g.seq=g.seq+1
    local id=hash(me).."-"..A.Now().."-"..g.seq
    g.news[id]={author=me,authorName=m.names[me]or(select(2,L.Identity(Z.me.target)))or me,text=t}
    trimNews(g)
    queueNews(id,g)
    changed()
    return id
end
-- Deletes a message (author or any officer; both need the officer right today). Returns true or false and a reason.
function GS.DeleteNews(id)
    if not newsID(id)then return false,"invalid"end
    local me=ownID();local m=members();local g=guildRecord(false)
    if not me or not m or not g or not canShare()then return false,"unavailable"end
    if not isOfficer(me,m)then return false,"forbidden"end
    local n=g.news[id]
    if not n and not g.dels[id]then return false,"invalid"end
    g.news[id]=nil;g.dels[id]=g.dels[id]or A.Now()
    removeSet("N:"..id);queueDels(g,id)
    changed()
    return true
end
-- The valid messages, newest first, at most 10: not older than 30 days, not deleted, author still an officer on the guild list.
function GS.News()
    local g=guildRecord(false);local m=members()
    local out={}
    if not g or not m then return out end
    local now=A.Now()
    for id,n in pairs(g.news)do
        local created=newsTime(id)
        if created and now-created<=GS.NEWS_TTL and not g.dels[id]and isOfficer(n.author,m)then
            out[#out+1]={id=id,author=n.author,authorName=m.names[n.author]or n.authorName,text=n.text,at=created}
        end
    end
    table.sort(out,function(a,b)if a.at~=b.at then return a.at>b.at end;return a.id>b.id end)
    for i=#out,GS.NEWS_MAX+1,-1 do out[i]=nil end
    return out
end

-- What the interface reads ---------------------------------------------------------------------------------------------------------------------
local function entryOf(id,mem,own)
    local parts={};for k,v in pairs(mem.parts)do parts[k]=v end
    return{id=id,name=mem.name,at=mem.at,parts=parts,version=parts.V,own=own or nil}
end
local function ownEntry()
    local id=ownID();if not id or not GS.lastName then return nil end
    local base=select(2,L.Identity(Z.me.target))
    return entryOf(id,{name=base or id,at=A.Now(),parts=ownParts()},true)
end
local function keyOf(memberKey)
    if type(memberKey)~="string"then return nil end
    return identity(memberKey)or(L.Text(memberKey,113)and memberKey:lower()or nil)
end
-- The stored state of a member (identity or name): {id,name,at,parts,version,own} or nil. The own character comes from the live parts.
function GS.Get(memberKey)
    local id=keyOf(memberKey);if not id then return nil end
    if id==ownID()then return ownEntry()end
    local g=guildRecord(false);local mem=g and g.members[id]
    return mem and entryOf(id,mem)or nil
end
function GS.Part(memberKey,key)
    local e=GS.Get(memberKey);return e and e.parts[key]or nil
end
-- All known states (the own one first), as a list sorted by identity.
function GS.All()
    local out,g={},guildRecord(false)
    local own=ownEntry();if own then out[1]=own end
    if g then for _,id in ipairs(sortedKeys(g.members))do if not own or id~=own.id then out[#out+1]=entryOf(id,g.members[id])end end end
    return out
end
function GS.Each()
    local list,i=GS.All(),0
    return function()i=i+1;local e=list[i];if e then return e.id,e end end
end
-- The newest version without addition that at least two characters report (the own one counts), or a higher one; the next lower one
-- that is confirmed so otherwise. One forged "999.0.0" makes nobody outdated. nil if none.
function GS.NewestRelease()
    local seen,list={},{}
    for _,e in ipairs(GS.All())do
        local v=e.version
        if v and parseVersion(v)then
            if not seen[v]then seen[v]=0;list[#list+1]=v end
            seen[v]=seen[v]+1
        end
    end
    table.sort(list,function(a,b)return GS.CompareVersion(a,b)==1 end)
    for _,v in ipairs(list)do
        if not v:find("-",1,true)then
            local n=0
            for _,o in ipairs(list)do if GS.CompareVersion(o,v)>=0 then n=n+seen[o]end end
            if n>=2 then return v end
        end
    end
    return nil
end
-- "none": no state saved (or no version in it), "old": older than the newest release of the guild, else "current".
function GS.VersionState(memberKey)
    local e=GS.Get(memberKey);local v=e and e.version
    if not v or not parseVersion(v)then return"none"end
    local newest=GS.NewestRelease()
    if newest and GS.CompareVersion(v,newest)==-1 then return"old"end
    return"current"
end
function GS.Revision()return GS.rev end
-- Calls fn() (no arguments) after the data changed, at most once a second. Returns fn.
function GS.OnChange(fn)
    if type(fn)=="function"then GS.listeners[#GS.listeners+1]=fn end
    return fn
end
function GS.RemoveOnChange(fn)
    for i=#GS.listeners,1,-1 do if GS.listeners[i]==fn then table.remove(GS.listeners,i)end end
end

if type(CreateFrame)=="function"then
    local frame=CreateFrame("Frame");GS.frame=frame
    pcall(frame.RegisterEvent,frame,"CHAT_MSG_ADDON")
    frame:SetScript("OnEvent",function(_,_,...)
        if not Z.db then return end
        local prefix=...
        if A.Safe(prefix)and prefix==GS.PREFIX then A.Guard("GuildStatus: OnAddon",GS.OnAddon,...)end
    end)
    local acc=0
    frame:SetScript("OnUpdate",function(_,dt)
        if type(dt)~="number"or not Z.db then return end
        acc=acc+dt
        if acc>=1 then acc=0;A.Guard("GuildStatus: Tick",GS.Tick)end
    end)
end
return GS

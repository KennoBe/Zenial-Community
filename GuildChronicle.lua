-- Guild chronicle: milestones of the own guild (first kill of a raid or world boss, a character at the maximum level, a new
-- guild level, a weekly goal in gold), kept per guild in ZenialCommunityDB.guildChronicle. No interface here (GuildUI.lua
-- draws it). There is no server: every character writes down only what it has seen itself and passes on what holds for it.
-- An entry holds for a client when it saw the event itself, when two different members report it, or (maximum level) when
-- the character reports it itself. The time shown is the own one, the one of the character itself, or the second earliest
-- reported one, so a single member cannot move a date back. A client only reports entries that hold for it.
-- Keys: K<encounter> first kill, M<identity> maximum level, L<n> guild level, G<week>.<kind> goal in gold.
-- Exchange: hidden addon prefix on the GUILD channel, only while the profile is visible and the membership is confirmed
-- (GuildActivity.CanShare). Messages (version 1), at most 240 bytes:
--   1E|key:time[:name,name];...      entries; M carries the name instead of the identity, K the names of visible members
--   1H|digest                        16 checksums of 3 characters over the keys of the entries that hold
-- A greeting comes twice after the login. Whoever hears another checksum in a part it knows entries of answers after a
-- random pause, without the entries two others have reported since the question. Nothing is passed on in a loop: a
-- part is answered once in ANSWER_GAP seconds and entries that do not hold are never sent.
local Z,L,A=ZenialCommunity,ZenialCommunity.Logic,ZenialCommunity.Adapter
local C={PREFIX="ZENIALGC1",BUCKETS=16,SUM=46656,GUILD_MAX=3,ENTRY_MAX=300,REPORTERS_MAX=5,NAMES_MAX=8,PART_MAX=12,
    EPOCH_MIN=1767225600,FUTURE=120,SEND_GAP=2,HOURLY_MAX=200,MESSAGE_BYTES=240,ANSWER_GAP=600,HELLO_AFTER_MIN=60,HELLO_AFTER_MAX=120,
    HELLO_AGAIN=600,SENDER_WINDOW=600,SENDER_MAX=250,SENDERS_KEEP=200,HEARD_KEEP=600,GOAL_GAP=30,PURGE=300,UI_GAP=1}
Z.GuildChronicle=C
C.rev=0
C.stats={sent=0,received=0,rejected=0}
function C.Random(min,max)return min+(max-min)*math.random()end
function C.Reset()
    C.fresh,C.freshDue,C.answers,C.answered,C.heard,C.senders={},nil,{},{},{},{}
    C.joined,C.helloAt,C.helloLeft,C.nextSend,C.sentAt=nil,nil,0,0,{}
    C.goalTiers,C.goalRev,C.goalAt,C.nextPurge,C.uiDirty,C.uiAt=nil,nil,0,0,false,0
end
C.Reset()

local function fullName(v)return L.Text(v,49)and L.Identity(v)and v:find(" ",1,true)and not v:find("[,;:|]")and true or false end
local function whole(v,min,max)
    if type(v)~="string"or#v>10 or not v:match("^%d+$")then return nil end
    v=tonumber(v);return L.Int(v,min,max)and v or nil
end
local function ownID()return(L.Identity(Z.me and Z.me.target))end
local function ownName()return Z.me and Z.me.target end
local function timeOK(t)return L.Int(t,C.EPOCH_MIN,4102444800)and t<=A.Now()+C.FUTURE end
local function hash(text,mod)local P=Z.GuildProgress;return P and P.Hash and P.Hash(text,mod)or 0 end
local function changed()
    C.rev=C.rev+1;C.uiDirty=true
end

-- Keys ---------------------------------------------------------------------------------------------------------------
-- Internal key of a part of the wire (M carries the name) or of the store. Second value: what the key says.
local function parseKey(key)
    if type(key)~="string"or#key<2 or#key>100 then return nil end
    local kind,rest=key:sub(1,1),key:sub(2)
    local P=Z.GuildProgress
    if kind=="K"then
        local id=whole(rest,1,10000000);local data=Z.RealmTickerBosses
        if id and rest==tostring(id)and data and data.encounters and data.encounters[id]then return key,{kind="K",id=id}end
    elseif kind=="M"then
        local id=L.Identity(rest)
        if id and fullName(rest)then return"M"..id,{kind="M",subject=id,name=rest}end
    elseif kind=="L"then
        local n=P and whole(rest,2,P.LEVEL_MAX)
        if n and rest==tostring(n)then return key,{kind="L",level=n}end
    elseif kind=="G"then
        local week,goal=rest:match("^(%d+)%.(%u)$");week=whole(week,1,100000)
        if week and P and P.TIERS[goal]then
            if week<=P.Week()+1 then return key,{kind="G",week=week,goal=goal}end
        end
    end
    return nil
end
C.ParseKey=parseKey

-- Store --------------------------------------------------------------------------------------------------------------
local function cleanNames(raw)
    local out,seen={},{}
    if type(raw)=="table"then for _,name in ipairs(raw)do
        local id=fullName(name)and L.Identity(name)
        if id and not seen[id]and#out<C.NAMES_MAX then seen[id]=true;out[#out+1]=name end
    end end
    return out
end
local function cleanEntry(key,raw)
    local normal,info=parseKey(key);if normal~=key or type(raw)~="table"or type(raw.rp)~="table"then return nil end
    local e={k=key,rp={},names={}}
    local seen={}
    for _,r in ipairs(raw.rp)do
        if type(r)=="table"and L.Text(r.id,64)and not seen[r.id]and L.Int(r.t,C.EPOCH_MIN,4102444800)and#e.rp<C.REPORTERS_MAX then
            seen[r.id]=true;e.rp[#e.rp+1]={id=r.id,t=r.t}
        end
    end
    if#e.rp==0 then return nil end
    if info.kind=="K"then e.names=cleanNames(raw.names)end
    if info.kind=="M"then
        if not(fullName(raw.name)and L.Identity(raw.name)==info.subject)then return nil end
        e.name=raw.name
    end
    return e
end
local function cleanGuild(raw,now)
    local g={name=raw.name,seen=L.Int(raw.seen,1,4102444800)and raw.seen or now,e={},n=0}
    if type(raw.e)=="table"then for key,e in pairs(raw.e)do
        local clean=g.n<C.ENTRY_MAX and cleanEntry(key,e)
        if clean then g.e[key]=clean;g.n=g.n+1 end
    end end
    return g
end
local function store()
    if Z.offlineOnly then return nil end
    local root=ZenialCommunityDB;if type(root)~="table"then return nil end
    local s=root.guildChronicle
    if C.cleaned~=s or type(s)~="table"then
        local now,fresh=A.Now(),{version=1,guilds={}}
        if type(s)=="table"and s.version==1 and type(s.guilds)=="table"then
            local count=0
            for key,raw in pairs(s.guilds)do
                if count<C.GUILD_MAX and type(key)=="string"and#key<=160 and type(raw)=="table"and L.Text(raw.name,64)then fresh.guilds[key]=cleanGuild(raw,now);count=count+1 end
            end
        end
        root.guildChronicle=fresh;C.cleaned=fresh;s=fresh
    end
    return s
end
function C.Guild(create)
    local S,G=Z.Social,Z.GuildActivity;local name=S and S.GuildName and S.GuildName()
    if type(name)~="string"or not L.Text(name,64)or not G then return nil end
    local key=G.GuildKey(name);local s=key and store();if not s then return nil end
    local g=s.guilds[key]
    if not g then
        if not create then return nil end
        g={name=name,seen=A.Now(),e={},n=0};s.guilds[key]=g
        local count=0;for _ in pairs(s.guilds)do count=count+1 end
        while count>C.GUILD_MAX do
            local drop;for k,other in pairs(s.guilds)do if k~=key and(not drop or other.seen<s.guilds[drop].seen)then drop=k end end
            if not drop then break end
            s.guilds[drop]=nil;count=count-1
        end
    end
    g.seen=A.Now()
    if C.guildKey~=key then
        -- Another guild: everything that waits belongs to the former one.
        local first=C.guildKey==nil;C.guildKey=key
        if not first then C.Reset()end
        C.rev=C.rev+1
    end
    return g,key
end

-- Entries ------------------------------------------------------------------------------------------------------------
-- Whether the entry holds for this client and the time that is shown.
local function resolve(e,me)
    local own,subject,times
    local who=e.k:sub(1,1)=="M"and e.k:sub(2)or nil
    times={}
    for _,r in ipairs(e.rp)do
        if r.id==me then own=r.t end
        if who and r.id==who then subject=r.t end
        times[#times+1]=r.t
    end
    if own then return true,own end
    if subject then return true,subject end
    if#times>=2 then table.sort(times);return true,times[2]end
    return false
end
local function orderReporters(e,me)
    local who=e.k:sub(1,1)=="M"and e.k:sub(2)or nil
    table.sort(e.rp,function(a,b)
        local x,y=(a.id==me or a.id==who)and 0 or 1,(b.id==me or b.id==who)and 0 or 1
        if x~=y then return x<y end
        if a.t~=b.t then return a.t<b.t end
        return a.id<b.id
    end)
    for i=#e.rp,C.REPORTERS_MAX+1,-1 do e.rp[i]=nil end
end
local function signature(e)
    local out={e.name or""}
    for _,r in ipairs(e.rp)do out[#out+1]=r.id.."="..r.t end
    for _,name in ipairs(e.names)do out[#out+1]=name end
    return table.concat(out,"|")
end
local function oldest(e)local t=4102444800;for _,r in ipairs(e.rp)do if r.t<t then t=r.t end end;return t end
-- Limit ENTRY_MAX: first other entries that do not hold (oldest first), then the oldest M, then G, then L; the first kills
-- stay. A flood of reports nobody confirmed therefore costs one entry that holds at most: every further one pushes out
-- the unconfirmed entry before it. keep = the entry that was just added.
local DROP_ORDER={M=1,G=2,L=3}
local function enforce(g,keep)
    if g.n<=C.ENTRY_MAX then return end
    local me=ownID();local pending={}
    for key,e in pairs(g.e)do if key~=keep and not resolve(e,me)then pending[#pending+1]=key end end
    local function older(a,b)local x,y=oldest(g.e[a]),oldest(g.e[b]);if x~=y then return x<y end;return a<b end
    table.sort(pending,older)
    for _,key in ipairs(pending)do
        if g.n<=C.ENTRY_MAX then return end
        g.e[key]=nil;g.n=g.n-1
    end
    local list={};for key in pairs(g.e)do if key~=keep and DROP_ORDER[key:sub(1,1)]then list[#list+1]=key end end
    table.sort(list,function(a,b)
        local x,y=DROP_ORDER[a:sub(1,1)],DROP_ORDER[b:sub(1,1)]
        if x~=y then return x<y end
        return older(a,b)
    end)
    for _,key in ipairs(list)do
        if g.n<=C.ENTRY_MAX then return end
        g.e[key]=nil;g.n=g.n-1
    end
    if g.n>C.ENTRY_MAX then g.e[keep]=nil;g.n=g.n-1 end
end
-- Adds what one reporter says. Returns whether anything changed.
local function ingest(g,key,info,reporter,t,names,name)
    local me=ownID();local e=g.e[key];local before=""
    if e then before=signature(e)
    else
        e={k=key,rp={},names={}};g.e[key]=e;g.n=g.n+1
    end
    if info.kind=="M"then
        if not e.name or reporter==info.subject and fullName(name)then e.name=fullName(name)and name or info.name end
    end
    local row;for _,r in ipairs(e.rp)do if r.id==reporter then row=r;break end end
    if row then if t<row.t then row.t=t end else e.rp[#e.rp+1]={id=reporter,t=t}end
    if info.kind=="K"and names then
        local seen,list={},{}
        for _,list2 in ipairs({e.names,names})do for _,n in ipairs(list2)do
            local id=fullName(n)and L.Identity(n)
            if id and not seen[id]then seen[id]=true;list[#list+1]={id=id,name=n}end
        end end
        table.sort(list,function(a,b)return a.id<b.id end)
        e.names={};for i=1,math.min(#list,C.NAMES_MAX)do e.names[i]=list[i].name end
    end
    orderReporters(e,me)
    if before==""then enforce(g,key)end
    if g.e[key]~=e then return false end
    return signature(e)~=before
end

-- Own events ---------------------------------------------------------------------------------------------------------
local function queueFresh(key)
    for _,k in ipairs(C.fresh)do if k==key then return end end
    C.fresh[#C.fresh+1]=key
    C.freshDue=C.freshDue or A.Clock()+C.Random(2,10)
end
local function record(key,t,names)
    local normal,info=parseKey(key);if not normal then return false end
    local me,name=ownID(),ownName()
    if not me or not fullName(name)or not timeOK(t)then return false end
    local g=C.Guild(true);if not g then return false end
    if not ingest(g,normal,info,me,t,names,info.name)then return false end
    changed()
    local G=Z.GuildActivity
    if G and G.CanShare()then queueFresh(normal)end
    return true
end
-- First kill of a known boss, seen by the own character (GuildActivity.milestone). e = the merged event.
function C.OnFirstKill(e)
    if type(e)~="table"or not L.Int(e.v,1,10000000)then return false end
    return record("K"..e.v,e.t,e.p)
end
-- The own character reached the highest level (GuildActivity.OnLevel).
function C.OnLevel(level)
    local max=A.Call(GetMaxPlayerLevel)
    if not L.Int(max,2,100)or level~=max or not fullName(ownName())then return false end
    return record("M"..ownName(),A.Now())
end
-- A new guild level (GuildProgress.noticeLevel).
function C.OnGuildLevel(level)
    if not L.Int(level,2,100)then return false end
    return record("L"..level,A.Now())
end
-- Weekly goals that reached gold while this character was watching.
local function checkGoals()
    local P=Z.GuildProgress;local view=P and P.View();if not view then return end
    if C.goalFor~=P.guildKey then C.goalTiers,C.goalFor=nil,P.guildKey end
    local baseline=C.goalTiers==nil;C.goalTiers=C.goalTiers or{}
    for _,goal in ipairs(view.week.goals)do
        local id=view.week.number.."."..goal.kind
        local before=C.goalTiers[id]or 0;C.goalTiers[id]=goal.tier
        if not baseline and goal.tier>=3 and before<3 then record("G"..id,A.Now())end
    end
end

-- Digest and messages ------------------------------------------------------------------------------------------------
local function shareable(e,me,visible)
    local valid,at=resolve(e,me)
    if not valid then return false end
    if e.k:sub(1,1)=="M"and not visible[e.k:sub(2)]then return false end
    return true,at
end
local DIGITS="0123456789abcdefghijklmnopqrstuvwxyz"
local function base36(v)
    local out="";for _=1,3 do local d=v%36;out=DIGITS:sub(d+1,d+1)..out;v=(v-d)/36 end;return out
end
local function bucketOf(key)return hash(key,65521)%C.BUCKETS+1 end
-- 16 checksums over the keys of the entries that hold; second value: the keys of every part.
function C.Digest(g)
    local key=table.concat({C.rev,tostring(Z.memberRevision),tostring(g)},"|")
    if C.digestKey~=key then
        local G=Z.GuildActivity;local visible=G and G.VisibleSet()or{};local me=ownID()
        local sums,lists={},{};for i=1,C.BUCKETS do sums[i]=0;lists[i]={}end
        for k,e in pairs(g.e)do if shareable(e,me,visible)then
            local b=bucketOf(k);sums[b]=(sums[b]+hash("#"..k,65521))%C.SUM;table.insert(lists[b],k)
        end end
        local out={};for i=1,C.BUCKETS do out[i]=base36(sums[i]);table.sort(lists[i])end
        C.digest,C.lists,C.digestKey=table.concat(out),lists,key
    end
    return C.digest,C.lists
end
local function encode(e,at,visible)
    local kind=e.k:sub(1,1)
    local text=(kind=="M"and"M"..(e.name or e.k:sub(2))or e.k)..":"..at
    if kind=="K"then
        local list={};for _,name in ipairs(e.names)do local id=L.Identity(name);if id and visible[id]then list[#list+1]=name end end
        while#list>0 and#text+1+#table.concat(list,",")>C.MESSAGE_BYTES-4 do list[#list]=nil end
        if#list>0 then text=text..":"..table.concat(list,",")end
    end
    return text
end
local function transportReady()
    local fn=C_ChatInfo and C_ChatInfo.SendAddonMessage
    return type(fn)=="function"and A.Call(C_ChatInfo.InChatMessagingLockdown)==false
end
local function send(text,clock)
    C.nextSend=clock+C.SEND_GAP
    local called,r=pcall(C_ChatInfo.SendAddonMessage,C.PREFIX,text,"GUILD")
    local e=Enum and Enum.SendAddonMessageResult
    if called and A.Safe(r)and(r==nil or r==true or r==(e and e.Success or 0))then
        C.sentAt[#C.sentAt+1]=clock;C.stats.sent=C.stats.sent+1;return true
    end
    C.nextSend=clock+30
    return false
end
function C.Register()
    if C.registered then return true end
    local fn=C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix
    if type(fn)~="function"then return false end
    local r=A.Call(fn,C.PREFIX);local e=Enum and Enum.RegisterAddonMessagePrefixResult
    C.registered=r==true or r~=nil and(r==(e and e.Success or 0)or e~=nil and r==e.DuplicatePrefix)or false
    return C.registered
end
-- Entries of the own events that wait, bundled in one message.
local function freshMessage(g,clock)
    if#C.fresh==0 or not C.freshDue or clock<C.freshDue then return nil end
    local G=Z.GuildActivity;local visible=G.VisibleSet();local me=ownID()
    local parts,used,taken={},3,0
    for _,key in ipairs(C.fresh)do
        local e=g.e[key];local ok,at=false,nil;if e then ok,at=shareable(e,me,visible)end
        if ok then
            local text=encode(e,at,visible)
            if used+#text+1>C.MESSAGE_BYTES and#parts>0 then break end
            parts[#parts+1]=text;used=used+#text+1
        end
        taken=taken+1
    end
    local took={}
    for _=1,taken do took[#took+1]=table.remove(C.fresh,1)end
    if#C.fresh==0 then C.freshDue=nil end
    return#parts>0 and"1E|"..table.concat(parts,";")or nil,took
end
-- Whether two others reported the key since the question.
local function covered(key,since)
    local row=C.heard[key];if not row then return false end
    local n=0;for _,at in pairs(row)do if at>=since then n=n+1 end end
    return n>=2
end
local function answerMessage(g,clock)
    if next(C.answers)==nil then return nil end
    local _,lists=C.Digest(g);local G=Z.GuildActivity;local visible=G.VisibleSet();local me=ownID()
    local parts,used={},3
    for bucket=1,C.BUCKETS do
        local job=C.answers[bucket]
        if job and job.due<=clock then
            while true do
                local key=lists[bucket][job.next]
                if not key then C.answers[bucket]=nil;C.answered[bucket]=clock;break end
                local e=g.e[key]
                if e and not covered(key,job.at)then
                    local ok,at=shareable(e,me,visible)
                    if ok then
                        local text=encode(e,at,visible)
                        if used+#text+1>C.MESSAGE_BYTES then return"1E|"..table.concat(parts,";")end
                        parts[#parts+1]=text;used=used+#text+1
                    end
                end
                job.next=job.next+1
            end
        end
    end
    return#parts>0 and"1E|"..table.concat(parts,";")or nil
end
local function wantAnswer(bucket,clock,delay)
    if C.answers[bucket]or clock-(C.answered[bucket]or-10000)<C.ANSWER_GAP then return end
    C.answers[bucket]={due=clock+delay,at=clock,next=1}
end

-- Once per second. Sends at most one message: own news, the greeting, an answer.
local function goalsAndScreen(clock)
    if clock>=C.goalAt then
        C.goalAt=clock+C.GOAL_GAP
        local P=Z.GuildProgress
        if P and P.rev~=C.goalRev then
            C.goalRev=P.rev;checkGoals()
        end
    end
    if C.uiDirty and clock>=C.uiAt then
        C.uiDirty,C.uiAt=false,clock+C.UI_GAP
        local U=Z.UI;if U and U.OnGuildActivityChanged then A.Guard("GuildChronicle view: OnGuildActivityChanged",U.OnGuildActivityChanged)end
    end
end
function C.Tick()
    local G=Z.GuildActivity;if not Z.db or not G then return false end
    local clock=A.Clock()
    if clock>=C.nextPurge then
        C.nextPurge=clock+C.PURGE
        for key,row in pairs(C.heard)do
            local any=false;for id,at in pairs(row)do if clock-at>C.SENDER_WINDOW then row[id]=nil else any=true end end
            if not any then C.heard[key]=nil end
        end
        for id,row in pairs(C.senders)do if clock-row.at>C.SENDER_WINDOW then C.senders[id]=nil end end
    end
    goalsAndScreen(clock)
    if not G.CanShare()or not C.Register()then return false end
    local g=C.Guild(true);if not g then return false end
    if not C.joined then
        -- Shortly after the login the first greeting, ten minutes later the second one.
        C.joined=clock;C.helloAt=clock+C.Random(C.HELLO_AFTER_MIN,C.HELLO_AFTER_MAX);C.helloLeft=2
    end
    if clock<C.nextSend or not transportReady()then return false end
    local sent,w=C.sentAt,0
    for i=1,#sent do if clock-sent[i]<3600 then w=w+1;sent[w]=sent[i]end end
    for i=#sent,w+1,-1 do sent[i]=nil end
    if w>=C.HOURLY_MAX then return false end
    local text,took=freshMessage(g,clock)
    if text then
        if send(text,clock)then return true end
        -- Refused by the game: the entries wait for the next try instead of being lost.
        for i=#took,1,-1 do table.insert(C.fresh,1,took[i])end
        C.freshDue=C.freshDue or clock+30
        return false
    end
    if C.helloAt and clock>=C.helloAt then
        if send("1H|"..C.Digest(g),clock)then
            C.helloLeft=C.helloLeft-1
            C.helloAt=C.helloLeft>0 and clock+C.HELLO_AGAIN or nil
            return true
        end
        return false
    end
    text=answerMessage(g,clock)
    return text~=nil and send(text,clock)or false
end

-- Receiving ----------------------------------------------------------------------------------------------------------
local function senderAllowed(id,clock)
    local s=C.senders;local row=s[id]
    if not row or clock-row.at>C.SENDER_WINDOW then
        local n=0;for _ in pairs(s)do n=n+1 end;if not row and n>=C.SENDERS_KEEP then return false end
        row={at=clock,n=0};s[id]=row
    end
    if row.n>=C.SENDER_MAX then return false end
    row.n=row.n+1;return true
end
-- One part of a message: key:time[:name,name]. nil when the format is wrong.
local function decodePart(part)
    local key,t,rest=part:match("^([^:]+):(%d+)(.*)$")
    t=whole(t,1,4102444800)
    if not key or not t then return nil end
    local names
    if rest~=""then
        local list=rest:match("^:(.+)$");if not list or key:sub(1,1)~="K"then return nil end
        names={}
        for name in(list..","):gmatch("([^,]*),")do
            if not fullName(name)or#names>=C.NAMES_MAX then return nil end
            names[#names+1]=name
        end
    end
    return key,t,names
end
function C.OnAddon(prefix,text,channel,sender)
    if not A.Safe(prefix)or prefix~=C.PREFIX or not A.Safe(text,channel,sender)or channel~="GUILD"or type(sender)~="string"then return false end
    local db,G=Z.db,Z.GuildActivity
    if not(db and db.consent)or Z.offlineOnly or not G or not G.Confirmed()or type(text)~="string"or#text>255 then return false end
    local id,name=L.Identity(sender);if not id or not fullName(name)or id==ownID()then return false end
    local clock=A.Clock()
    if not senderAllowed(id,clock)then C.stats.rejected=C.stats.rejected+1;return false end
    local kind,body=text:match("^1(%u)|(.*)$")
    if kind~="E"and kind~="H"then C.stats.rejected=C.stats.rejected+1;return false end
    local g=C.Guild(true);if not g then return false end
    if kind=="H"then
        if#body~=C.BUCKETS*3 or not body:match("^[%d%l]+$")then C.stats.rejected=C.stats.rejected+1;return false end
        C.stats.received=C.stats.received+1
        local own,lists=C.Digest(g)
        if own==body then return true end
        local wait=C.Random(5,60)
        for b=1,C.BUCKETS do
            if#lists[b]>0 and own:sub(b*3-2,b*3)~=body:sub(b*3-2,b*3)then wantAnswer(b,clock,wait)end
        end
        return true
    end
    local parts={}
    for part in(body..";"):gmatch("([^;]*);")do
        local key,t,names=decodePart(part)
        if not key or#parts>=C.PART_MAX then C.stats.rejected=C.stats.rejected+1;return false end
        parts[#parts+1]={key,t,names}
    end
    if#parts==0 then C.stats.rejected=C.stats.rejected+1;return false end
    C.stats.received=C.stats.received+1
    local ids,complete=nil,false
    local P=Z.GuildProgress;if P and P.Roster then local a,b=P.Roster();ids,complete=a,b==true end
    local any,count=false,0
    for _,row in ipairs(parts)do
        local key,t,names=row[1],row[2],row[3]
        local normal,info=parseKey(key)
        if normal then
            local heard=C.heard[normal]
            if not heard then
                count=0;for _ in pairs(C.heard)do count=count+1 end
                if count<C.HEARD_KEEP then heard={};C.heard[normal]=heard end
            end
            if heard then heard[id]=clock end
        end
        local fine=normal~=nil and timeOK(t)
        if fine and info.kind=="M"and ids and complete and not ids[info.subject]then fine=false end
        if fine and info.kind=="K"then names=cleanNames(names)end
        if not fine then C.stats.rejected=C.stats.rejected+1
        elseif ingest(g,normal,info,id,t,names,info.kind=="M"and info.subject==id and name or nil)then any=true end
    end
    if any then changed()end
    return true
end

-- View model ---------------------------------------------------------------------------------------------------------
-- Entries that hold, newest first. Names only of members with a visible ZENIAL profile, the others as a number; a
-- maximum level of a hidden member is not listed.
function C.View()
    local g=C.Guild(false);local G=Z.GuildActivity
    local key=table.concat({C.rev,tostring(Z.memberRevision),tostring(g),tostring(Z.Social and Z.Social.GuildName())},"|")
    if C.viewKey==key then return C.view end
    local entries={}
    if g and G then
        local visible,me=G.VisibleSet(),ownID();local data=Z.RealmTickerBosses
        for k,e in pairs(g.e)do
            local valid,at=resolve(e,me)
            local normal,info=parseKey(k)
            if valid and normal then
                local row={key=k,kind=info.kind,at=at}
                if info.kind=="K"then
                    row.id,row.boss=info.id,data.encounters[info.id]
                    row.names,row.more=G.Split(e.names,visible)
                elseif info.kind=="M"then
                    if visible[info.subject]then row.name,row.subject=e.name,info.subject end
                elseif info.kind=="L"then row.level=info.level
                else row.week,row.goal=info.week,info.goal end
                if info.kind~="M"or row.name then entries[#entries+1]=row end
            end
        end
    end
    table.sort(entries,function(a,b)
        if a.at~=b.at then return a.at>b.at end
        return a.key<b.key
    end)
    C.viewKey,C.view=key,{guild=g and g.name or nil,entries=entries}
    return C.view
end

if type(CreateFrame)=="function"then
    local frame=CreateFrame("Frame");C.frame=frame
    pcall(frame.RegisterEvent,frame,"CHAT_MSG_ADDON")
    frame:SetScript("OnEvent",function(_,_,...)
        if not Z.db then return end
        local prefix=...
        if A.Safe(prefix)and prefix==C.PREFIX then A.Guard("GuildChronicle: OnAddon",C.OnAddon,...)end
    end)
    local acc=0
    frame:SetScript("OnUpdate",function(_,dt)
        if type(dt)~="number"or not Z.db then return end
        acc=acc+dt
        if acc>=1 then acc=0;A.Guard("GuildChronicle: Tick",C.Tick)end
    end)
end
return C

-- Guild progress: guild experience, guild level and the weekly goals of the own guild (cosmetic only).
-- There is no server. Every character counts only itself and publishes its own record; the guild total is the sum of all
-- records. Five members at one boss are five contributions, so no kill has to be recognised twice.
-- Merging takes the higher value of every field, so the order and the way of the messages do not matter and everybody
-- ends up with the same numbers. A member who is offline or has lost its data is covered by what the others know.
-- Limit: what a record may hold depends on the date only (200 a day since the start plus the goals), never on what one
-- client has seen before; otherwise the clients would disagree. Inside that limit a changed client can cheat, also for
-- others: the remedy is a new start by the guild master.
-- Exchange: hidden addon prefix on the GUILD channel, only while the profile is visible and the membership is confirmed
-- (GuildActivity.CanShare). Messages (version 1), fields separated by "|":
--   1S|start|own record             the sender's own record x:w:c1,c2,c3,c4,c5,c6:paid
--   1H|start|digest                 64 checksums of 3 characters over the records the sender knows
--   1T|start|name:record;...        records of others
-- start = server minute of the last new start, 0 = never. It comes only from a line in the guild information text, which
-- the game lets nobody but the entitled ranks change, never from a message; messages of another start are ignored.
-- x = experience, w = week of the counters, c = counters of that week in the order of KINDS, paid = six digits, the goal
-- tiers (0-3) of that week that are in x already.
local Z,L,A=ZenialCommunity,ZenialCommunity.Logic,ZenialCommunity.Adapter
local P={PREFIX="ZENIALGP1",BUCKETS=64,SUM=46656,GUILD_MAX=3,MEMBER_MAX=1400,UNLISTED_MAX=200,XP_MAX=10000000,
    DAY_XP=200,LAUNCH_DAY=20803,SEND_GAP=2,OWN_GAP=60,HELLO_GAP=600,HELLO_EVERY=3600,ANSWER_GAP=30,OWN_LAZY=30,HOURLY_MAX=400,MESSAGE_BYTES=240,
    SENDER_WINDOW=600,SENDER_MAX=250,SENDERS_KEEP=200,HEARD=300,PURGE=300,LEVEL_MAX=25,LEVEL_STEP=250}
Z.GuildProgress=P
-- T = boss together with guild members, B = dungeon boss, R = raid or world boss, U = level-up, P = finished battleground,
-- H = confirmed help or crafting for a member. The order is part of the message format.
local KINDS={"T","B","R","U","P","H"}
local SLOT={};for index,kind in ipairs(KINDS)do SLOT[kind]=index end
P.KINDS=KINDS
P.XP={B=5,R=25,U=10,P=10,H=10};P.XP_MAX_LEVEL=50;P.HELP_PER_DAY=3
P.TIERS={T={20,60,150},B={20,60,150},R={10,40,100},U={10,30,75},P={10,30,75},H={5,15,40}}
-- One character counts for at most half of gold, so a goal stays one of the guild.
P.COUNT_MAX={};for index,kind in ipairs(KINDS)do P.COUNT_MAX[index]=math.ceil(P.TIERS[kind][3]/2)end
P.TIER_XP={10,20,40} -- for every character that took part in the goal
P.FIXED={"T","B"};P.ROTATION={"U","P","R","H"}
local WEEK=604800
local BONUS=0;for _,v in ipairs(P.TIER_XP)do BONUS=BONUS+3*v end

P.rev=0
function P.Random(min,max)return min+(max-min)*math.random()end
function P.Reset()
    P.ownDue,P.nextSend,P.sentAt,P.helloAt,P.joined,P.answers,P.answered,P.heard,P.senders=
        nil,0,{},nil,nil,{},{},{},{}
    P.ownSent,P.helloSent,P.helloReply,P.again,P.claimRev,P.newGuild,P.infoAt=nil,nil,nil,nil,nil,nil,nil
    P.bgDone,P.digestRev,P.nextPurge=nil,nil,0
    P.ownCheck=nil
    P.stats={sent=0,received=0,rejected=0}
end
P.Reset()

local function changed()
    P.rev=P.rev+1
    local U=Z.UI;if U and U.OnGuildProgressChanged then A.Guard("GuildProgress view: OnGuildProgressChanged",U.OnGuildProgressChanged)end
end
local function fullName(v)return L.Text(v,49)and L.Identity(v)and v:find(" ",1,true)and not v:find("[,;:|]")and true or false end
local function whole(v,min,max)
    if type(v)~="string"or#v>10 or not v:match("^%d+$")then return nil end
    v=tonumber(v);return L.Int(v,min,max)and v or nil
end
local function today()return math.floor(A.Now()/86400)end
-- Counters 1..6, behind them the paid tiers of the same kinds.
local PAID=#KINDS
local function zeros()local c={};for i=1,2*PAID do c[i]=0 end;return c end
local function slotMax(i)return i>PAID and 3 or P.COUNT_MAX[i]end

-- The week of the game: the number of the weekly reset (same for everybody of the region). The half day keeps the number
-- stable when the reset moves by an hour. Without the client function the week begins Wednesday 04:00 UTC.
function P.Week(now)
    now=now or A.Now()
    local start=A.Call(C_DateAndTime and C_DateAndTime.GetWeeklyResetStartTime)
    if not L.Int(start,1,4102444800)or start>now or now-start>WEEK+3600 then start=now-(now-(6*86400+4*3600))%WEEK end
    return math.floor((start+43200)/WEEK),start+WEEK
end

-- Store --------------------------------------------------------------------------------------------------------------
local function cleanCounters(raw)
    local c=zeros();if type(raw)~="table"then return c end
    for i=1,2*PAID do if L.Int(raw[i],0,slotMax(i))then c[i]=raw[i]end end
    return c
end
local function cleanRecord(id,raw)
    if type(raw)~="table"or not fullName(raw.n)or L.Identity(raw.n)~=id or not L.Int(raw.x,0,P.XP_MAX)then return nil end
    local r={n=raw.n,x=raw.x,w=L.Int(raw.w,0,10000)and raw.w or 0,c=cleanCounters(raw.c)}
    -- Only in the own records: experience of the day, helps of the day, end of the last battleground.
    if L.Int(raw.day,1,60000)then r.day,r.dx,r.dh=raw.day,L.Int(raw.dx,0,P.DAY_XP)and raw.dx or 0,L.Int(raw.dh,0,P.HELP_PER_DAY)and raw.dh or 0 end
    if L.Int(raw.bg,1,4102444800)then r.bg=raw.bg end
    return r
end
local function cleanGuild(raw,now)
    local g={name=raw.name,start=L.Int(raw.start,0,100000000)and raw.start or 0,seen=L.Int(raw.seen,1,4102444800)and raw.seen or now,level=L.Int(raw.level,1,P.LEVEL_MAX)and raw.level or nil,m={}}
    local n=0
    if type(raw.m)=="table"then for id,r in pairs(raw.m)do
        local clean=type(id)=="string"and n<P.MEMBER_MAX and cleanRecord(id,r)
        if clean then g.m[id]=clean;n=n+1 end
    end end
    g.n=n
    return g
end
local function store()
    if Z.offlineOnly then return nil end
    local root=ZenialCommunityDB;if type(root)~="table"then return nil end
    local s=root.guildProgress
    if P.cleaned~=s or type(s)~="table"then
        local now,fresh=A.Now(),{version=1,guilds={}}
        if type(s)=="table"and s.version==1 and type(s.guilds)=="table"then
            for key,raw in pairs(s.guilds)do
                if type(key)=="string"and#key<=160 and type(raw)=="table"and L.Text(raw.name,64)then fresh.guilds[key]=cleanGuild(raw,now)end
            end
        end
        root.guildProgress=fresh;P.cleaned=fresh;s=fresh
    end
    return s
end
local function ownID()return(L.Identity(Z.me and Z.me.target))end
function P.Guild(create)
    local S,G=Z.Social,Z.GuildActivity;local name=S and S.GuildName and S.GuildName()
    if type(name)~="string"or not L.Text(name,64)or not G then return nil end
    local key=G.GuildKey(name);local s=key and store();if not s then return nil end
    local g=s.guilds[key]
    if not g then
        if not create then return nil end
        g={name=name,start=0,seen=A.Now(),m={},n=0};s.guilds[key]=g
        local count=0;for _ in pairs(s.guilds)do count=count+1 end
        while count>P.GUILD_MAX do
            local drop;for k,other in pairs(s.guilds)do if k~=key and(not drop or other.seen<s.guilds[drop].seen)then drop=k end end
            if not drop then break end
            s.guilds[drop]=nil;count=count-1
        end
    end
    g.seen=A.Now()
    if P.guildKey~=key then
        -- Another guild: everything that waits belongs to the former one.
        local first=P.guildKey==nil;P.guildKey=key
        if not first then local stats=P.stats;P.Reset();P.stats=stats end
        P.newGuild=next(g.m)==nil;P.rev=P.rev+1
    end
    return g,key
end
-- Guild members by identity; the second value is true when the list is complete and every row has an identity.
local rosterRev,rosterIDs,rosterMaster,rosterClear
local function roster()
    local S=Z.Social;local info=S and S.GuildMembers and S.GuildMembers()
    if not(info and info.loaded)then return nil,false,nil,0 end
    if rosterRev~=info.revision or not rosterIDs then
        rosterIDs,rosterMaster,rosterRev,rosterClear={},nil,info.revision,true
        for _,m in ipairs(info.members)do if m.id then rosterIDs[m.id]=true;if m.rankIndex==0 then rosterMaster=m.id end else rosterClear=false end end
    end
    return rosterIDs,info.complete==true and rosterClear,rosterMaster,info.online or 0
end
P.Roster=roster

-- Numbers ------------------------------------------------------------------------------------------------------------
function P.LevelNeed(level)return P.LEVEL_STEP*level end
-- Level, experience inside the level and what the level needs; at the highest level need is nil.
function P.Level(total)
    local level=1
    while level<P.LEVEL_MAX and total>=P.LevelNeed(level)do total=total-P.LevelNeed(level);level=level+1 end
    if level>=P.LEVEL_MAX then return level,0,nil end
    return level,total,P.LevelNeed(level)
end
function P.GoalKinds(week)return{P.FIXED[1],P.FIXED[2],P.ROTATION[week%#P.ROTATION+1]}end
local function weekTotals(g,week)
    local c,people=zeros(),0
    for _,r in pairs(g.m)do if r.w==week then
        local any=false
        for i=1,PAID do c[i]=c[i]+r.c[i];if r.c[i]>0 then any=true end end
        if any then people=people+1 end
    end end
    return c,people
end
local function total(g)local n=0;for _,r in pairs(g.m)do n=n+r.x end;return n end
local function tierOf(kind,count)local tier=0;for i,need in ipairs(P.TIERS[kind])do if count>=need then tier=i end end;return tier end
-- The most experience a record may have: the same for every client on the same day.
local function limit(g)
    local days=math.max(0,today()-math.max(P.LAUNCH_DAY,math.floor(g.start/1440)))
    return math.min(P.XP_MAX,P.DAY_XP*(days+1)+BONUS*(math.floor(days/7)+2))
end
P.Limit=limit
-- The goals of the week pay every character that took part, through its own record.
local function claimGoals(g,r,week)
    if r.w~=week then return false end
    local c=weekTotals(g,week);local did=false
    for _,kind in ipairs(P.GoalKinds(week))do
        local slot=SLOT[kind];local tier,have=tierOf(kind,c[slot]),r.c[PAID+slot]
        if tier>have and r.c[slot]>0 then
            for i=have+1,tier do r.x=r.x+P.TIER_XP[i]end
            r.x=math.min(limit(g),r.x);r.c[PAID+slot]=tier;did=true
        end
    end
    return did
end

-- The own record -----------------------------------------------------------------------------------------------------
local function ownRecord(g)
    local id=ownID();if not id or not fullName(Z.me.target)then return nil end
    local r=g.m[id]
    if not r then
        r={n=Z.me.target,x=0,w=0,c=zeros()};g.m[id]=r;g.n=g.n+1
    end
    return r,id
end
-- An own change goes out at once, also when the record only waited for the answers to a greeting (ownCheck).
local function touched()
    if P.ownCheck then P.ownDue,P.ownCheck=nil,nil end
    P.ownDue=P.ownDue or A.Clock();changed()
end
local function noticeLevel(g)
    local level=P.Level(total(g));local before=g.level
    if before and level<=before then return end
    -- What the others send to a client that knew nothing of the guild is no news; after a login the message waits until
    -- the data of the others has arrived.
    if not before or P.newGuild and(not P.joined or A.Clock()<P.joined+P.HELLO_GAP)then g.level=level;return end
    if not P.joined or A.Clock()<P.joined+120 then return end
    g.level=level
    local U=Z.UI;if U and U.OnGuildLevelUp then A.Guard("GuildProgress view: OnGuildLevelUp",U.OnGuildLevelUp,level)end
    if Z.GuildChronicle then A.Guard("GuildChronicle: OnGuildLevel",Z.GuildChronicle.OnGuildLevel,level)end
end
-- list = kinds counted at once, xp = experience before the doubling for guild members in the group.
local function count(list,xp,together)
    local G=Z.GuildActivity;if not G or not G.CanShare()then return false end
    local g=P.Guild(true);local r=g and ownRecord(g);if not r then return false end
    local week,day=P.Week(),today()
    if r.w<week then claimGoals(g,r,r.w);r.w,r.c=week,zeros()end
    if r.day~=day then r.day,r.dx,r.dh=day,0,0 end
    for _,kind in ipairs(list)do local i=SLOT[kind];r.c[i]=math.min(P.COUNT_MAX[i],r.c[i]+1)end
    local gain=math.min(P.DAY_XP-r.dx,xp*(together and 2 or 1))
    r.dx=r.dx+gain;r.x=math.min(limit(g),r.x+gain)
    claimGoals(g,r,week)
    noticeLevel(g);touched()
    return true,gain
end
P.Count=count
-- A boss the player took part in, once per kill (GuildActivity.OnEncounter). members = guild members in the group
-- without the player.
function P.OnBoss(raid,members)
    local together=(members or 0)>0
    local list={raid and"R"or"B"};if together then list[2]="T"end
    return count(list,raid and P.XP.R or P.XP.B,together)
end
function P.OnLevel(level)
    local max=A.Call(GetMaxPlayerLevel)
    return count({"U"},L.Int(max,2,100)and level==max and P.XP_MAX_LEVEL or P.XP.U,false)
end
-- Help or crafting, confirmed by the member who got it.
function P.OnHelp()
    local g=P.Guild(true);local r=g and ownRecord(g);if not r then return false end
    if r.day==today()and(r.dh or 0)>=P.HELP_PER_DAY then return false end
    if not count({"H"},P.XP.H,false)then return false end
    r.dh=(r.dh or 0)+1;return true
end
-- A battleground counts when the client knows the winner, once per stay; after /reload inside the finished match the time
-- of the last one keeps it from counting again.
function P.OnBattlefield()
    local G=Z.GuildActivity;local stay=G and G.pvpStay
    if not stay then P.bgDone=nil;return false end
    if P.bgDone==stay then return false end
    local winner=A.Call(GetBattlefieldWinner);if winner~=0 and winner~=1 then return false end
    P.bgDone=stay
    local g=P.Guild(false);local id=ownID();local r=g and id and g.m[id]
    local now=A.Now();if r and r.bg and now-r.bg<300 then return false end
    local names,_,more=G.Participants()
    if not count({"P"},P.XP.P,#names-1+(more or 0)>0)then return false end
    g=P.Guild(false);r=g and g.m[id];if r then r.bg=now end
    return true
end

-- Merging ------------------------------------------------------------------------------------------------------------
local function same(a,b)
    if a.x~=b.x or a.w~=b.w then return false end
    for i=1,2*PAID do if a.c[i]~=b.c[i]then return false end end
    return true
end
-- Takes the higher value of every field. r = {n,x,w,c}. Returns whether something new came in and whether the known
-- record has something r lacks; nil when r is not accepted.
function P.Merge(g,id,r)
    -- The next week only right before it begins: it replaces the counters of the current one.
    local week,ends=P.Week()
    if r.w>week+(ends-A.Now()<=600 and 1 or 0)or r.x>limit(g)then return nil end
    local known=g.m[id]
    if not known then
        -- Former members keep counting; only names outside the guild list are limited in number.
        local ids=roster()
        if g.n>=P.MEMBER_MAX and not(ids and ids[id])then return nil end
        g.m[id]={n=r.n,x=r.x,w=r.w,c=r.c};g.n=g.n+1
        return true,false
    end
    local new,ahead=r.x>known.x,known.x>r.x
    if new then known.x=r.x end
    if r.w>known.w then known.w,known.c,new=r.w,r.c,true
    elseif r.w<known.w then ahead=true
    else for i=1,2*PAID do
        if r.c[i]>known.c[i]then known.c[i]=r.c[i];new=true elseif r.c[i]<known.c[i]then ahead=true end
    end end
    return new,ahead
end
-- Former members and unknown names: the UNLISTED_MAX records with the most experience stay. Only with a complete list.
function P.Trim(g)
    local ids,complete=roster();if not ids or not complete then return false end
    local me,list=ownID(),{}
    for id in pairs(g.m)do if not ids[id]and id~=me then list[#list+1]=id end end
    if#list<=P.UNLISTED_MAX then return false end
    table.sort(list,function(a,b)local x,y=g.m[a].x,g.m[b].x;if x~=y then return x>y end;return a<b end)
    for i=P.UNLISTED_MAX+1,#list do g.m[list[i]]=nil;g.n=g.n-1 end
    changed();return true
end

-- Messages -----------------------------------------------------------------------------------------------------------
local function hash(text,mod)local h=7;for i=1,#text do h=(h*31+text:byte(i))%mod end;return h end
P.Hash=hash
local function bucketOf(id)return hash(id,65521)%P.BUCKETS+1 end
local function encodeRecord(r)return r.x..":"..r.w..":"..table.concat(r.c,",",1,PAID)..":"..table.concat(r.c,"",PAID+1)end
local DIGITS="0123456789abcdefghijklmnopqrstuvwxyz"
local function base36(v)
    local out="";for _=1,3 do local d=v%36;out=DIGITS:sub(d+1,d+1)..out;v=(v-d)/36 end;return out
end
-- 64 checksums, three characters each; the order of the records does not matter.
function P.Digest(g)
    if P.digestRev~=P.rev or P.digestFor~=g then
        local sums,ids={},{};for i=1,P.BUCKETS do sums[i]=0;ids[i]={}end
        for id,r in pairs(g.m)do
            if r.x>0 or r.w>0 then
                local b=bucketOf(id);sums[b]=(sums[b]+hash(id..":"..encodeRecord(r),65521))%P.SUM;table.insert(ids[b],id)
            end
        end
        local out={};for i=1,P.BUCKETS do out[i]=base36(sums[i]);table.sort(ids[i])end
        P.digest,P.bucketIDs,P.digestRev,P.digestFor=table.concat(out),ids,P.rev,g
    end
    return P.digest,P.bucketIDs
end
local function decodeRecord(text)
    local x,w,list,paid=text:match("^(%d+):(%d+):([%d,]+):([0-3]+)$")
    x,w=whole(x,0,P.XP_MAX),whole(w,0,10000)
    if not x or not w or#paid~=PAID then return nil end
    local c={};for part in(list..","):gmatch("([^,]*),")do
        local v=whole(part,0,9999);if not v or#c>=PAID then return nil end
        c[#c+1]=math.min(v,P.COUNT_MAX[#c+1])
    end
    if#c~=PAID then return nil end
    for i=1,PAID do c[PAID+i]=tonumber(paid:sub(i,i))end
    return{x=x,w=w,c=c}
end
local function transportReady()
    local fn=C_ChatInfo and C_ChatInfo.SendAddonMessage
    return type(fn)=="function"and A.Call(C_ChatInfo.InChatMessagingLockdown)==false
end
local function send(text,clock)
    P.nextSend=clock+P.SEND_GAP
    local called,r=pcall(C_ChatInfo.SendAddonMessage,P.PREFIX,text,"GUILD")
    local e=Enum and Enum.SendAddonMessageResult
    if called and A.Safe(r)and(r==nil or r==true or r==(e and e.Success or 0))then
        P.sentAt[#P.sentAt+1]=clock;P.stats.sent=P.stats.sent+1;return true
    end
    P.nextSend=clock+30
    return false
end
function P.Register()
    if P.registered then return true end
    local fn=C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix
    if type(fn)~="function"then return false end
    local r=A.Call(fn,P.PREFIX);local e=Enum and Enum.RegisterAddonMessagePrefixResult
    P.registered=r==true or r~=nil and(r==(e and e.Success or 0)or e~=nil and r==e.DuplicatePrefix)or false
    return P.registered
end
-- One message of the buckets that are due. A record somebody else passed on since the question is left out.
local function answerMessage(g,clock)
    if next(P.answers)==nil then return nil end
    local _,ids=P.Digest(g);local me=ownID()
    local start=g.start;local parts,used={},#tostring(start)+4
    for bucket=1,P.BUCKETS do
        local job=P.answers[bucket]
        if job and job.due<=clock then
            while true do
                local id=ids[bucket][job.next]
                if not id then P.answers[bucket]=nil;P.answered[bucket]=clock;break end
                local r=g.m[id];local heard=P.heard[id]
                if id~=me and not(heard and heard.at>=job.at and same(heard,r))then
                    local text=r.n..":"..encodeRecord(r)
                    if used+#text+1>P.MESSAGE_BYTES then return"1T|"..start.."|"..table.concat(parts,";")end
                    parts[#parts+1]=text;used=used+#text+1
                end
                job.next=job.next+1
            end
        end
    end
    return#parts>0 and"1T|"..start.."|"..table.concat(parts,";")or nil
end
local function wantAnswer(bucket,clock,delay)
    if P.answers[bucket]or clock-(P.answered[bucket]or-1000)<P.ANSWER_GAP then return end
    P.answers[bucket]={due=clock+delay,at=clock,next=1}
end
-- Several members answer at different moments, so the first answer makes the others unnecessary.
local function delay()local _,_,_,online=roster();return P.Random(1,3+math.min(20,online))end
-- Shortly after the login what is known here is the older data: the answers wait until the answers of the others have come in.
local function holdBack(clock)return P.joined and clock<P.joined+90 and P.OWN_LAZY or 0 end

-- New start: a line "ZENIAL 12345678" in the guild information text.
-- The game blocks GetGuildInfoText in combat (taint log 2026-12-16): nothing is read or written there.
local function inCombat()return A.Call(InCombatLockdown)==true end
local function infoText()
    if inCombat()then return nil end
    local text=type(GetGuildInfoText)=="function"and A.Call(GetGuildInfoText)or nil
    return type(text)=="string"and A.Safe(text)and text or nil
end
local function startIn(text)
    local found=0
    for line in(text.."\n"):gmatch("([^\r\n]*)\r?\n")do
        local v=whole(line:match("^%s*ZENIAL (%d+)%s*$")or"",1,100000000)
        if v and v>found and v<=math.floor(A.Now()/60)+2 then found=v end
    end
    return found
end
-- Every 30 seconds. Without the line (text not loaded, line deleted) the known start stays.
function P.ReadStart(g,now)
    local clock=A.Clock();if not now and clock<(P.infoAt or 0)or inCombat()then return false end
    P.infoAt=clock+30
    local text=infoText();local start=text and startIn(text)or 0
    if start<=g.start then return false end
    g.start,g.m,g.n,g.level=start,{},0,nil
    P.answers,P.answered,P.heard,P.helloReply,P.ownDue,P.ownCheck={},{},{},nil,nil,nil
    P.helloAt=P.joined and clock+P.Random(20,120)or nil
    ownRecord(g);changed();return true
end
-- Once per second. Sends at most one message: the own record, the greeting, an answer.
function P.Tick()
    local G=Z.GuildActivity;if not Z.db or not G then return false end
    local clock=A.Clock()
    if clock>=(P.nextPurge or 0)then
        P.nextPurge=clock+P.PURGE
        for id,row in pairs(P.heard)do if clock-row.at>P.HEARD then P.heard[id]=nil end end
        for id,row in pairs(P.senders)do if clock-row.at>P.SENDER_WINDOW then P.senders[id]=nil end end
        local g=P.Guild(false);if g then P.Trim(g)end
    end
    local ids=roster();if not ids or not G.CanShare()or not P.Register()then return false end
    local g=P.Guild(true);if not g then return false end
    P.ReadStart(g)
    local r=ownRecord(g);if not r then return false end
    if not P.joined then
        -- Shortly after the login; the second greeting catches what the first one missed.
        P.joined=clock;P.ownDue=clock+P.Random(4,12);P.helloAt=P.ownDue+3;P.again=clock+P.HELLO_GAP/2
    end
    -- Also a week that ended while the character was offline is paid before its counters go.
    if r.w>0 and P.claimRev~=P.rev then
        P.claimRev=P.rev;if claimGoals(g,r,r.w)then touched()end
    end
    noticeLevel(g)
    if clock<P.nextSend or not transportReady()then return false end
    local sent,w=P.sentAt,0
    for i=1,#sent do if clock-sent[i]<3600 then w=w+1;sent[w]=sent[i]end end
    for i=#sent,w+1,-1 do sent[i]=nil end
    if w>=P.HOURLY_MAX then return false end
    if P.ownDue and r.x==0 and r.w==0 then P.ownDue,P.ownCheck=nil,nil end -- nothing to tell yet
    if P.ownDue and P.ownCheck and clock>=P.ownDue then
        -- Asked by a greeting only: somebody passed this very record on since then, so it needs no message of its own.
        local row=P.heard[ownID()]
        if row and row.at>=P.ownCheck and same(row,r)then P.ownDue,P.ownCheck=nil,nil end
    end
    if P.ownDue and clock>=P.ownDue and clock>=(P.ownSent or-1000)+P.OWN_GAP then
        if send("1S|"..g.start.."|"..encodeRecord(r),clock)then P.ownSent,P.ownDue,P.ownCheck=clock,nil,nil;return true end
        return false
    end
    if P.helloAt and clock>=P.helloAt then
        if send("1H|"..g.start.."|"..P.Digest(g),clock)then
            P.helloSent,P.helloReply=clock,nil
            P.helloAt=P.again and P.again>clock and P.again or clock+P.HELLO_EVERY+P.Random(0,300);P.again=nil
            return true
        end
        return false
    end
    local text=answerMessage(g,clock)
    return text~=nil and send(text,clock)or false
end

-- Receiving ----------------------------------------------------------------------------------------------------------
local function senderAllowed(id,clock)
    local s=P.senders;local row=s[id]
    if not row or clock-row.at>P.SENDER_WINDOW then
        local n=0;for _ in pairs(s)do n=n+1 end;if not row and n>=P.SENDERS_KEEP then return false end
        row={at=clock,n=0};s[id]=row
    end
    if row.n>=P.SENDER_MAX then return false end
    row.n=row.n+1;return true
end
function P.OnAddon(prefix,text,channel,sender)
    if not A.Safe(prefix)or prefix~=P.PREFIX or not A.Safe(text,channel,sender)or channel~="GUILD"or type(sender)~="string"then return false end
    local db,G=Z.db,Z.GuildActivity
    if not db or Z.offlineOnly or not G or not G.Confirmed()or type(text)~="string"or#text>255 then return false end
    local id,name=L.Identity(sender);if not id or not fullName(name)or id==ownID()then return false end
    local clock=A.Clock()
    if not senderAllowed(id,clock)then P.stats.rejected=P.stats.rejected+1;return false end
    local kind,start,body=text:match("^1(%u)|(%d+)|(.*)$");start=whole(start,0,100000000)
    if not start then P.stats.rejected=P.stats.rejected+1;return false end
    local g=P.Guild(true);if not g then return false end
    if(kind~="S"and kind~="T"and kind~="H")or start~=g.start then return false end
    P.stats.received=P.stats.received+1
    if kind=="H"then
        if#body~=P.BUCKETS*3 or not body:match("^[%d%l]+$")then return false end
        local own=P.Digest(g)
        if P.helloReply and own==body then P.helloAt,P.helloReply=P.helloReply,nil end
        if own==body then return true end
        local wait,me=delay(),bucketOf(ownID())
        local hold=holdBack(clock)
        for b=1,P.BUCKETS do
            if own:sub(b*3-2,b*3)~=body:sub(b*3-2,b*3)then
                wantAnswer(b,clock,wait+hold)
                -- The own record waits for the answers of the others, which usually contain it.
                if b==me and not P.ownDue then P.ownDue,P.ownCheck=clock+wait+P.OWN_LAZY,clock end
            end
        end
        -- The other side may know records that are missing here: greet back, unless somebody with the same data does.
        if clock-(P.helloSent or-1000)>=P.HELLO_GAP and not P.helloReply then
            P.helloReply=P.helloAt or clock+P.HELLO_EVERY;P.helloAt=clock+wait+P.Random(15,30)
        end
        return true
    end
    local list={}
    if kind=="S"then
        local r=decodeRecord(body);if not r then P.stats.rejected=P.stats.rejected+1;return false end
        r.n=name;list[1]={id,r}
    else
        for part in(body..";"):gmatch("([^;]*);")do
            local who,record=part:match("^([^:]+):(.+)$");local r=who and fullName(who)and decodeRecord(record)
            if not r or#list>=8 then P.stats.rejected=P.stats.rejected+1;return false end
            r.n=who;local key=L.Identity(who)
            if key~=id then list[#list+1]={key,r}end
        end
    end
    local any=false
    for _,row in ipairs(list)do
        local key,r=row[1],row[2]
        P.heard[key]={x=r.x,w=r.w,c={unpack(r.c)},at=clock}
        local new,ahead=P.Merge(g,key,r)
        if new==nil then P.stats.rejected=P.stats.rejected+1 end
        if new then any=true end
        if ahead then
            -- Something more is known here: pass it on.
            if key==ownID()then
                if P.ownCheck then P.ownDue,P.ownCheck=nil,nil end
                P.ownDue=P.ownDue or clock+delay()
            else wantAnswer(bucketOf(key),clock,delay()+holdBack(clock))end
        end
    end
    if any then changed()end
    return true
end

-- New start ----------------------------------------------------------------------------------------------------------
P.INFO_BYTES=500
function P.CanReset()
    local G=Z.GuildActivity;local _,_,master=roster()
    return master~=nil and master==ownID()and G~=nil and G.CanShare()==true and type(SetGuildInfoText)=="function"and infoText()~=nil
end
-- Only the guild master: everybody begins at zero again once the new text arrives. The rest of the text stays as it is.
-- Returns false and "full" when the line does not fit.
function P.NewStart()
    if not P.CanReset()then return false end
    local g=P.Guild(true);if not g then return false end
    local kept={}
    for line in(infoText().."\n"):gmatch("([^\r\n]*)\r?\n")do if not line:match("^%s*ZENIAL %d+%s*$")then kept[#kept+1]=line end end
    while#kept>0 and kept[#kept]==""do kept[#kept]=nil end
    kept[#kept+1]="ZENIAL "..math.max(g.start+1,math.floor(A.Now()/60))
    local text=table.concat(kept,"\n")
    if#text>P.INFO_BYTES then return false,"full"end
    if not pcall(SetGuildInfoText,text)then return false end
    P.infoAt=A.Clock()+2;return true
end

-- View model ---------------------------------------------------------------------------------------------------------
-- nil without a guild. level 1..LEVEL_MAX, need = nil at the highest level; week.people = characters that took part this
-- week; sharing = false: the own character does not count (hidden profile).
function P.View()
    local g=P.Guild(false);local G=Z.GuildActivity
    local week,ends=P.Week();local key=table.concat({P.rev,week,tostring(g),tostring(G and G.CanShare()),math.floor(A.Now()/60)},"|")
    if P.viewKey==key then return P.view end
    local view
    if Z.Social and Z.Social.GuildName()~=""then
        local all=g and total(g)or 0;local level,xp,need=P.Level(all)
        local c,people=zeros(),0;if g then c,people=weekTotals(g,week)end
        local goals={}
        for i,kind in ipairs(P.GoalKinds(week))do local n=c[SLOT[kind]];goals[i]={kind=kind,count=n,tiers=P.TIERS[kind],tier=tierOf(kind,n)}end
        view={level=level,xp=xp,need=need,total=all,max=P.LEVEL_MAX,sharing=G~=nil and G.CanShare()==true,
            week={number=week,ends=ends,people=people,goals=goals}}
    end
    P.viewKey,P.view=key,view
    return view
end
-- Level of the own guild for the profile; nil while nothing is known.
function P.OwnLevel()local g=P.Guild(false);if not g or next(g.m)==nil then return nil end;local t=total(g);return t>0 and(P.Level(t))or nil end

if type(CreateFrame)=="function"then
    local frame=CreateFrame("Frame");P.frame=frame
    for _,event in ipairs({"CHAT_MSG_ADDON","UPDATE_BATTLEFIELD_STATUS","PVP_MATCH_COMPLETE"})do pcall(frame.RegisterEvent,frame,event)end
    frame:SetScript("OnEvent",function(_,event,...)
        if not Z.db then return end
        if event=="CHAT_MSG_ADDON"then
            local prefix=...
            if A.Safe(prefix)and prefix==P.PREFIX then A.Guard("GuildProgress: OnAddon",P.OnAddon,...)end
        else A.Guard("GuildProgress: OnBattlefield",P.OnBattlefield)end
    end)
    local acc=0
    frame:SetScript("OnUpdate",function(_,dt)
        if type(dt)~="number"or not Z.db then return end
        acc=acc+dt
        if acc>=1 then acc=0;A.Guard("GuildProgress: Tick",P.Tick)end
    end)
end
return P

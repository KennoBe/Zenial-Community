-- Monthly recap (RECAP-DESIGN.md, RECAP-2-DESIGN.md): counters and short lists per character and month, counted on
-- game events only. No timer and no OnUpdate. ZenialCommunityDB.recap (version 2) keeps at most MONTHS_KEEP months per
-- character, with the name, class and level the card shows. The Companion reads this table from the SavedVariables
-- file; nothing of it goes over the pixel strip. Every list has a fixed limit: when it is full, the smallest entry
-- falls. Fields starting with "_" are internal (the Companion ignores them). Nothing depends on the game language:
-- IDs, tokens and numbers count; names are kept for display only.
local Z,L,A=ZenialCommunity,ZenialCommunity.Logic,ZenialCommunity.Adapter
local R={MONTHS_KEEP=3,INSTANCE_GAP=1800,RUNS_PER_DAY=5,INSTANCE_SEEN_MAX=32,VERSION=2,MAX=1e12,
    SESSION_MAX=172800,RELOAD_GAP=600,FLIGHT_MAX=7200,BLOCK_CHARS=14000,RUN_BOSSES=24}
Z.Recap=R
local ID_MAX,TIME_MAX=2147483646,4102444800
-- The number fields of a month block (whole numbers >= 0, a missing field is 0).
R.FIELDS={"firstAt","lastAt","playedStart","playedEnd","levelStart","levelEnd","moneyIn","moneyOut","quests","deaths","instances",
    "pvpKills","pvpDeaths","epics","bestItem","bestQuality","bestLevel","raidBosses","tickerReports","tickerGrats",
    "repairs","honorKills","honor","honorLevelStart","honorLevelEnd","logins","longestSession","nightSeconds","afkSeconds",
    "flights","flightSeconds","jumps","fallDeaths","drownDeaths","hearthstones","enemies","dungeonBosses","worldBosses",
    "pvpWorldKills","pvpWorldDeaths","pvpBgKills","pvpBgDeaths","battlegrounds","bgWins","bgLosses"}
local FIELD={};for _,field in ipairs(R.FIELDS)do FIELD[field]=true end
-- The lists of a month block: key kind, limit, a second table with display names, entries with count and name.
R.LISTS={
    zones={key="id",max=40,names="zoneNames"},
    dungeons={key="id",max=40,names="dungeonNames"},
    foes={key="id",max=60,named=true},
    killers={key="id",max=20,named=true},
    friends={key="name",max=50},
    rivals={key="name",max=20},
    emotes={key="token",max=20},
}
R.GATHER={"mining","herbalism","skinning","fishing"};R.GATHER_MAX=30
-- Hearthstone spells (wago Spell data 1.60.1: SpellEffect 252 "teleport home" of the item spells named Hearthstone).
R.HEARTH={[8690]=true,[1235126]=true,[1315212]=true}

local function number(v)return L.Int(v,0,R.MAX)and v or 0 end
local function public(v)if v==nil or not A.Safe(v)then return nil end;return v end
-- Name, class token and level of a character row, only when valid.
local function validName(v)return L.Text(v,64)and v or nil end
local function validClass(v)return type(v)=="string"and v~=""and #v<=16 and v:match("^[A-Z_]+$")and v or nil end
local function validLevel(v)return L.Int(v,1,100)and v or nil end
local function validToken(v)return type(v)=="string"and #v<=32 and v:match("^[A-Z_]+$")~=nil end
local function validKey(kind,k)
    if kind=="id"then return L.Int(k,1,ID_MAX)end
    if kind=="token"then return validToken(k)end
    return L.Text(k,64)
end
local function monthOf(at)local ok,month=pcall(date,"%Y-%m",at);return ok and type(month)=="string"and month:match("^%d%d%d%d%-%d%d$")and month or nil end
local function dayOf(at)local ok,day=pcall(date,"%Y-%m-%d",at);return ok and type(day)=="string"and day:match("^%d%d%d%d%-%d%d%-%d%d$")and day or nil end
-- The month "count" months before the given one, as "YYYY-MM".
local function monthBefore(month,count)
    local y,m=month:match("^(%d+)%-(%d+)$");y,m=tonumber(y),tonumber(m)-count
    while m<1 do m=m+12;y=y-1 end
    return string.format("%04d-%02d",y,m)
end
local function amountOf(v,named)
    if named then return type(v)=="table"and L.Int(v.c,1,R.MAX)and v.c or nil end
    return L.Int(v,1,R.MAX)and v or nil
end
-- A saved list with valid keys and amounts only, the largest "max" entries; names only for kept keys.
local function cleanList(raw,spec,rawNames)
    if type(raw)~="table"then return nil end
    local rows={}
    for k,v in pairs(raw)do
        if validKey(spec.key,k)then local a=amountOf(v,spec.named);if a then rows[#rows+1]={k=k,a=a,v=v}end end
    end
    if #rows==0 then return nil end
    table.sort(rows,function(x,y)if x.a~=y.a then return x.a>y.a end;return tostring(x.k)<tostring(y.k)end)
    local out,names={},nil
    for i=1,math.min(#rows,spec.max)do
        local row=rows[i]
        if spec.named then out[row.k]={c=row.a,n=validName(row.v.n)}else out[row.k]=row.a end
        if spec.names and type(rawNames)=="table"and validName(rawNames[row.k])then names=names or{};names[row.k]=rawNames[row.k]end
    end
    return out,names
end
local STAY_KINDS={party=true,raid=true,pvp=true}
-- The last honor reading of a character row: level, honor in that level and the size of the level.
local function cleanHonor(v)
    if type(v)~="table"or not L.Int(v.level,1,10000)or not L.Int(v.honor,0,R.MAX)or not L.Int(v.max,0,R.MAX)then return nil end
    return{level=v.level,honor=v.honor,max=v.max}
end
local function cleanStay(v)
    if type(v)~="table"or not L.Int(v.id,1,ID_MAX)or not STAY_KINDS[v.k]then return nil end
    return{id=v.id,k=v.k,t=L.Int(v.t,1,TIME_MAX)and v.t or nil,run=v.run==true or nil,done=v.done==true or nil}
end
local function cleanRun(v)
    if type(v)~="table"or not L.Int(v.id,1,ID_MAX)or type(v.b)~="table"then return nil end
    local bosses,count={},0
    for id,on in pairs(v.b)do if on==true and L.Int(id,1,ID_MAX)and count<R.RUN_BOSSES then bosses[id]=true;count=count+1 end end
    return{id=v.id,b=bosses,t=L.Int(v.t,1,TIME_MAX)and v.t or nil}
end
-- A saved block with only the known fields; values outside 0..MAX become 0 and are left out.
local function cleanBlock(raw)
    local out={}
    for _,field in ipairs(R.FIELDS)do local v=number(raw[field]);if v>0 then out[field]=v end end
    if type(raw.instanceSeen)=="table"then
        local seen,list={},{}
        for id,at in pairs(raw.instanceSeen)do if L.Int(id,1,10000000)and L.Int(at,1,TIME_MAX)then list[#list+1]={id=id,at=at}end end
        table.sort(list,function(a,b)return a.at>b.at end)
        for i=1,math.min(#list,R.INSTANCE_SEEN_MAX)do seen[list[i].id]=list[i].at end
        if next(seen)then out.instanceSeen=seen end
    end
    for field,spec in pairs(R.LISTS)do
        local list,names=cleanList(raw[field],spec,spec.names and raw[spec.names])
        out[field]=list;if spec.names then out[spec.names]=names end
    end
    local t=raw.toughest
    if type(t)=="table"and L.Int(t.id,1,ID_MAX)and L.Int(t.xp,1,R.MAX)then out.toughest={id=t.id,xp=t.xp,n=validName(t.n)}end
    if type(raw.gathered)=="table"then
        local gathered
        for _,kind in ipairs(R.GATHER)do
            local list=cleanList(raw.gathered[kind],{key="id",max=R.GATHER_MAX})
            if list then gathered=gathered or{};gathered[kind]=list end
        end
        out.gathered=gathered
    end
    -- Internal state of the running session and the dungeon rule.
    if L.Int(raw._sessionStart,1,TIME_MAX)then out._sessionStart=raw._sessionStart end
    if L.Int(raw._nightFrom,1,TIME_MAX)then out._nightFrom=raw._nightFrom end
    if type(raw._dungeonDay)=="string"and raw._dungeonDay:match("^%d%d%d%d%-%d%d%-%d%d$")and L.Int(raw._dungeonRuns,1,R.RUNS_PER_DAY)then
        out._dungeonDay,out._dungeonRuns=raw._dungeonDay,raw._dungeonRuns
    end
    out._stay=cleanStay(raw._stay);out._run=cleanRun(raw._run)
    return out
end
R.CleanBlock=cleanBlock

-- Rough length of a block as the game writes it (indented, one line per entry); only used to stay below the limit.
local function sizeOf(v,depth)
    local kind=type(v)
    if kind=="string"then return #v+2 end
    if kind~="table"then return #tostring(v)end
    local n=2+depth
    for k,x in pairs(v)do n=n+depth+(type(k)=="string"and #k+4 or #tostring(k)+2)+5+sizeOf(x,depth+1)end
    return n
end
R.SizeOf=sizeOf
local function smallestOf(t,named)
    local key,low
    for k,v in pairs(t)do local a=named and type(v)=="table"and v.c or v;if type(a)=="number"and(not low or a<low)then key,low=k,a end end
    return key
end
-- Keeps a block below BLOCK_CHARS: the smallest entry of the longest list falls until it fits.
function R.Fit(b)
    if type(b)~="table"then return end
    for _=1,1000 do
        if sizeOf(b,5)<=R.BLOCK_CHARS then return end
        local best,bestCount,bestSpec,bestNames
        local function consider(t,spec,names)
            if type(t)~="table"then return end
            local n=0;for _ in pairs(t)do n=n+1 end
            if n>0 and(not bestCount or n>bestCount)then best,bestCount,bestSpec,bestNames=t,n,spec,names end
        end
        for field,spec in pairs(R.LISTS)do consider(b[field],spec,spec.names and b[spec.names])end
        for _,kind in ipairs(R.GATHER)do consider(b.gathered and b.gathered[kind],{key="id"})end
        if not best then return end
        local key=smallestOf(best,bestSpec.named);if key==nil then return end
        best[key]=nil;if bestNames then bestNames[key]=nil end
    end
end

-- Keeps the newest MONTHS_KEEP months, none older than MONTHS_KEEP months before "current".
local function trim(months,current)
    local keys={}
    local oldest=current and monthBefore(current,R.MONTHS_KEEP-1)
    for month in pairs(months)do if oldest and month<oldest then months[month]=nil else keys[#keys+1]=month end end
    table.sort(keys,function(a,b)return a>b end)
    for i=R.MONTHS_KEEP+1,#keys do months[keys[i]]=nil end
end

-- Hooks of the counting parts: started when the session is known (first PLAYER_ENTERING_WORLD of a load), settled
-- into a block at the logout and into the old block at a month change (fn(block, now)).
R.startHooks,R.settleHooks={},{}
-- Loads and checks the store, keeps 3 months per character and drops characters without a month in that time.
-- Version 1 blocks are taken over; the store is version 2 afterwards. Starts the block of the current month.
-- The last readings of gold, honor and honorable kills are kept in the character row (_money, _honor, _hk), so the
-- first reading after a crash counts what the lost session had counted; after a normal logout the difference is 0.
function R.Initialize(root,key)
    R.months,R.lastMoney,R.key,R.row,R.current,R.live,R.monthCache=nil,nil,nil,nil,nil,false,nil
    R.afkFrom,R.flightFrom,R.honorLast,R.lastKills=nil,nil,nil,nil
    if Z.offlineOnly or type(root)~="table"or not L.Text(key,260)then return end
    local raw=root.recap
    local store={version=R.VERSION,characters={}}
    local current=monthOf(A.Now())
    if type(raw)=="table"and(raw.version==1 or raw.version==R.VERSION)and type(raw.characters)=="table"then
        for name,row in pairs(raw.characters)do
            if L.Text(name,260)and type(row)=="table"and type(row.months)=="table"then
                local months={}
                for month,block in pairs(row.months)do
                    if type(month)=="string"and month:match("^%d%d%d%d%-%d%d$")and type(block)=="table"then months[month]=cleanBlock(block);R.Fit(months[month])end
                end
                trim(months,current)
                if next(months)then
                    store.characters[name]={months=months,name=validName(row.name),classFile=validClass(row.classFile),level=validLevel(row.level),
                        _encSeen=row._encSeen==true or nil,_money=L.Int(row._money,1,R.MAX)and row._money or nil,
                        _hk=L.Int(row._hk,0,R.MAX)and row._hk or nil,_honor=cleanHonor(row._honor)}
                end
            end
        end
    end
    root.recap=store
    store.characters[key]=store.characters[key]or{months={}}
    local row=store.characters[key]
    R.months,R.key,R.row=row.months,key,row
    -- The card's head: the display name and class of this character, its level now.
    if Z.me then row.name=validName(Z.me.target)or row.name;row.classFile=validClass(Z.me.classFile)or row.classFile end
    row.level=validLevel(A.Call(UnitLevel,"player"))or row.level
    R.Block()
    -- The first readings compare against the kept ones (honor and kills are read when the world is entered).
    R.lastMoney=row._money;R.honorLast=row._honor;R.lastKills=row._hk
    R.OnMoney()
    -- The world was entered before the store was ready.
    if R.pendingEnter then R.pendingEnter=nil;R.OnEnteringWorld(R.pendingLogin==true)end
end

local function add(b,field,amount)b[field]=math.min(R.MAX,(b[field]or 0)+amount)end
local function sessionLength(b,now)
    local start=b._sessionStart
    if not R.live or not L.Int(start,1,now)then return nil end
    local length=now-start
    return length>0 and length<=R.SESSION_MAX and length or nil
end
-- Every counted event moves lastAt; the longest session follows the running one, so a crash keeps the last state.
local function touch(b,now)
    b.lastAt=now
    local length=sessionLength(b,now)
    if length and length>(b.longestSession or 0)then b.longestSession=length end
end
local CARRY={"_sessionStart","_nightFrom","_stay","_run"}
local function clockOf(at)
    local ok,t=pcall(date,"*t",at)
    if ok and type(t)=="table"and type(t.hour)=="number"and type(t.min)=="number"and type(t.sec)=="number"then return t end
end
-- Seconds between 0 and 5 o'clock local time in from..to, handed over per month (fn(month, seconds)).
local NIGHT_END=5*3600
local function nightParts(from,to,fn)
    local cursor=from
    for _=1,64 do
        if cursor>=to then return end
        local t=clockOf(cursor);if not t then return end
        local dayStart=cursor-(t.hour*3600+t.min*60+t.sec);local nightEnd=dayStart+NIGHT_END
        if cursor<nightEnd then
            local stop=math.min(to,nightEnd);local month=monthOf(cursor)
            if month then fn(month,stop-cursor)end
            cursor=stop
        else cursor=dayStart+86400 end
    end
end
R.NightParts=nightParts
-- Night time since the last accounting, split at midnight and the month boundary. Only inside a running session.
local function settleNight(b,now)
    local from=b._nightFrom
    if not R.live or not L.Int(from,1,TIME_MAX)then return end
    if now>from then
        if now-from>R.SESSION_MAX then from=now-R.SESSION_MAX end
        nightParts(from,now,function(month,seconds)local block=R.months[month];if block then add(block,"nightSeconds",seconds)end end)
    end
    b._nightFrom=now
end
-- The month of "now" without date() on every event: recomputed at most every 60 s and at local midnight (a month
-- always ends at midnight), or when the clock went back.
local function currentMonth(now)
    local c=R.monthCache
    if c and now>=c.from and now<c.till then return c.month end
    local t=clockOf(now);if not t or type(t.year)~="number"or type(t.month)~="number"then return nil end
    local month=string.format("%04d-%02d",t.year,t.month)
    local untilMidnight=86400-(t.hour*3600+t.min*60+t.sec)
    R.monthCache={month=month,from=now,till=now+math.max(1,math.min(60,untilMidnight))}
    return month
end
-- Block of the current month; created with its start values when the month begins. The running session moves into
-- the new block; the old one gets what was running until now.
function R.Block()
    local months=R.months;if not months then return nil end
    local now=A.Now();if now<1 then return nil end
    local month=currentMonth(now);if not month then return nil end
    local b=months[month]
    if b then R.current=month;return b,now end
    b={firstAt=now,lastAt=now}
    local level=A.Call(UnitLevel,"player");if L.Int(level,1,100)then b.levelStart=level end
    -- The played time of the newest earlier month is the start of this one.
    local previous,newest
    for key,row in pairs(months)do
        if key<month and(row.playedEnd or 0)>0 and(not previous or key>previous)then previous=key end
        if key<month and(not newest or key>newest)then newest=key end
    end
    if previous then b.playedStart=months[previous].playedEnd end
    months[month]=b;R.current=month
    local old=newest and months[newest]
    if old then
        for _,field in ipairs(CARRY)do b[field]=old[field];old[field]=nil end
        if R.live then
            local length=sessionLength(b,now);if length and length>(old.longestSession or 0)then old.longestSession=length end
            settleNight(b,now)
            for _,fn in ipairs(R.settleHooks)do pcall(fn,old,now)end
        end
    end
    trim(months,month)
    return b,now
end
-- The block of the current month without creating one (cheap checks of frequent events).
function R.Peek()return R.months and R.current and R.months[R.current]or nil end
-- One counter up; only the fields of R.FIELDS.
function R.Add(field,amount)
    if not FIELD[field]then return false end
    if amount==nil then amount=1 end
    if not L.Int(amount,1,R.MAX)then return false end
    local b,now=R.Block();if not b then return false end
    add(b,field,amount);touch(b,now)
    return true
end
-- Adds to one list entry. When the list is full the smallest entry falls; a new entry not larger than it stays out.
local function bumpIn(t,max,key,amount,named,name)
    local current=t[key]
    if current~=nil then
        if named then current.c=math.min(R.MAX,current.c+amount);if name then current.n=name end
        else t[key]=math.min(R.MAX,current+amount)end
        return true
    end
    local count,low,lowKey=0,nil,nil
    for k,v in pairs(t)do
        count=count+1;local a=named and v.c or v
        if not low or a<low or a==low and tostring(k)>tostring(lowKey)then low,lowKey=a,k end
    end
    local removed
    if count>=max then
        if amount<=low then return false end
        t[lowKey]=nil;removed=lowKey
    end
    t[key]=named and{c=amount,n=name}or amount
    return true,removed
end
function R.BumpIn(b,field,key,amount,name)
    local spec=R.LISTS[field]
    if not spec or not validKey(spec.key,key)or not L.Int(amount,1,R.MAX)then return false end
    name=validName(name)
    local t=b[field];if type(t)~="table"then t={};b[field]=t end
    local ok,removed=bumpIn(t,spec.max,key,amount,spec.named,name)
    if spec.names then
        local names=b[spec.names]
        if removed~=nil and names then names[removed]=nil end
        if ok and name then names=names or{};b[spec.names]=names;names[key]=name end
    end
    if next(t)==nil then b[field]=nil end
    return ok
end
-- One list entry up in the current block.
function R.Bump(field,key,amount,name)
    local b,now=R.Block();if not b then return false end
    local ok=R.BumpIn(b,field,key,amount or 1,name)
    if ok then touch(b,now)end
    return ok
end
-- Gathered items per profession (mining, herbalism, skinning, fishing), at most GATHER_MAX items each.
function R.Gather(kind,itemID,count)
    if not L.Int(itemID,1,ID_MAX)or not L.Int(count,1,R.MAX)then return false end
    local known=false;for _,k in ipairs(R.GATHER)do if k==kind then known=true end end
    if not known then return false end
    local b,now=R.Block();if not b then return false end
    b.gathered=b.gathered or{};local t=b.gathered[kind]or{};b.gathered[kind]=t
    local ok=bumpIn(t,R.GATHER_MAX,itemID,count,false)
    if next(t)==nil then b.gathered[kind]=nil end
    if next(b.gathered)==nil then b.gathered=nil end
    if ok then touch(b,now)end
    return ok
end
-- PLAYER_MONEY: the change against the last reading. An unreadable or zero reading is a gap: nothing is counted
-- and the next reading starts a new baseline.
function R.OnMoney()
    if not R.months then return end
    local money=A.Call(GetMoney)
    if not L.Int(money,1,R.MAX)then R.lastMoney=nil;return end
    local last=R.lastMoney;R.lastMoney=money
    if R.row then R.row._money=money end
    if not last or money==last then return end
    if money>last then R.Add("moneyIn",money-last)else R.Add("moneyOut",last-money)end
end
-- TIME_PLAYED_MSG (AccountOverview.lua): total played seconds and the character level.
function R.OnPlayed(total,level)
    if not L.Int(total,1,R.MAX)then return end
    local b,now=R.Block();if not b then return end
    b.playedEnd=total
    if(b.playedStart or 0)==0 then b.playedStart=total end
    if L.Int(level,1,100)then b.levelEnd=level end
    touch(b,now)
end
function R.OnLevel(level)
    if not A.Safe(level)or not L.Int(level,1,100)then return end
    local b,now=R.Block();if not b then return end
    b.levelEnd=level;touch(b,now)
    if R.row then R.row.level=level end
end
local function itemLevel(id)
    local level=A.Call(C_Item and C_Item.GetDetailedItemLevelInfo or GetDetailedItemLevelInfo,id)
    if L.Int(level,1,10000)then return level end
    local _,_,_,base=A.Call(C_Item and C_Item.GetItemInfo or GetItemInfo,id)
    return L.Int(base,1,10000)and base or 0
end
-- An own epic or better find (RealmTicker.OnLoot); the best find has the highest quality, then item level.
function R.OnEpic(itemID,quality)
    if not L.Int(itemID,1,10000000)or not L.Int(quality,4,20)then return end
    local b,now=R.Block();if not b then return end
    b.epics=math.min(R.MAX,(b.epics or 0)+1)
    local level=itemLevel(itemID)
    local best=b.bestQuality or 0
    if quality>best or quality==best and level>(b.bestLevel or 0)then b.bestItem,b.bestQuality,b.bestLevel=itemID,quality,level>0 and level or nil end
    touch(b,now)
end

-- Dungeons and raids (RECAP-2-PLAN.md, change of 2026-12-02). A run counts at the first successful ENCOUNTER_END:
-- a new run starts when no run of this instance is open or a boss of the open run falls again (the instance was
-- reset); the same boss again in the same stay is the same kill. A ghost run after a wipe or a short trip outside keeps
-- the open run. At most RUNS_PER_DAY runs per calendar
-- day. Until this character has seen an ENCOUNTER_END in a dungeon or raid (row._encSeen), a run counts at the entry instead:
-- alive on entering and the same instance not counted for INSTANCE_GAP seconds. Dungeons count in instances and the
-- dungeons list, raids in instances only. A stay (block._stay) lasts from entering an instance until leaving it.
local function instanceInfo()local name,kind,_,_,_,_,_,id=GetInstanceInfo();return kind,id,name end
local function readInstance()
    if type(GetInstanceInfo)~="function"then return nil end
    return A.Call(instanceInfo)
end
local function countRun(b,now,kind,instance,name)
    local day=dayOf(now);if not day then return false end
    if b._dungeonDay~=day then b._dungeonDay,b._dungeonRuns=day,nil end
    local runs=b._dungeonRuns or 0;if runs>=R.RUNS_PER_DAY then return false end
    b._dungeonRuns=runs+1
    local seen=b.instanceSeen or{};b.instanceSeen=seen
    if not seen[instance]then
        local count,oldest=0,nil
        for other,at in pairs(seen)do count=count+1;if not oldest or at<seen[oldest]then oldest=other end end
        if count>=R.INSTANCE_SEEN_MAX and oldest then seen[oldest]=nil end
    end
    seen[instance]=now
    add(b,"instances",1)
    if kind=="party"then R.BumpIn(b,"dungeons",instance,1,name)end
    return true
end
-- PLAYER_ENTERING_WORLD and ZONE_CHANGED_NEW_AREA (Main.lua): entering or leaving an instance.
function R.OnInstance()
    if not R.months then return end
    local kind,id,name=readInstance();if kind==nil then return end
    local b,now=R.Block();if not b then return end
    local stay=b._stay
    if not STAY_KINDS[kind]or not L.Int(id,1,ID_MAX)then b._stay=nil;return end
    if stay and stay.id==id then return end
    stay={id=id,k=kind,t=now};b._stay=stay
    if kind=="pvp"then
        if R.OnBattlegroundEnter then R.OnBattlegroundEnter(b,now)end
        return
    end
    if R.row and R.row._encSeen then return end
    local seen=b.instanceSeen
    if seen and seen[id]and now-seen[id]<R.INSTANCE_GAP then stay.run=true;return end
    if A.IsDeadOrGhost()then return end
    if countRun(b,now,kind,id,name)then stay.run=true;touch(b,now)end
end
-- ENCOUNTER_END (encounterID, name, difficultyID, groupSize, success), Main.lua beside the realm ticker.
function R.OnEncounter(event,encounter,_,_,_,success)
    if event~="ENCOUNTER_END"or not R.months then return end
    if not A.Safe(encounter,success)or success~=1 or not L.Int(encounter,1,ID_MAX)then return end
    local kind,instance,name=readInstance()
    if kind~="party"and kind~="raid"or not L.Int(instance,1,ID_MAX)then return end
    local b,now=R.Block();if not b then return end
    local stay=b._stay
    if not stay or stay.id~=instance then stay={id=instance,k=kind,t=now};b._stay=stay end
    -- Any boss event proves that the client delivers ENCOUNTER_END; from then on only boss kills count runs.
    if R.row then R.row._encSeen=true end
    local run=b._run
    if run and run.id==instance then
        if run.b[encounter]then
            if run.t==stay.t then return end
        else
            local count=0;for _ in pairs(run.b)do count=count+1 end
            if count<R.RUN_BOSSES then run.b[encounter]=true end
            run.t=stay.t
            if kind=="party"then add(b,"dungeonBosses",1)end
            touch(b,now);return
        end
    end
    b._run={id=instance,b={[encounter]=true},t=stay.t}
    if kind=="party"then add(b,"dungeonBosses",1)end
    -- The entry rule may have counted this stay already.
    if not stay.run then countRun(b,now,kind,instance,name)end
    stay.run=true
    touch(b,now)
end

-- Session: logins (PLAYER_ENTERING_WORLD with isInitialLogin), the longest session and the night share. A /reload
-- keeps the running session; a crash loses only what was not accounted yet (never counted twice).
function R.OnEnteringWorld(initial)
    if initial==true then R.pendingLogin=true end
    if not R.months then R.pendingEnter=true;return end
    if R.live then R.pendingLogin=nil;return end
    local b,now=R.Block();if not b then return end
    if R.pendingLogin then
        b.logins=math.min(R.MAX,(b.logins or 0)+1);b._sessionStart=now;b._nightFrom=now
    else
        local start=b._sessionStart
        if not(L.Int(start,1,now)and now-start<=R.SESSION_MAX)then b._sessionStart=now end
        local from=b._nightFrom
        if not(L.Int(from,1,now)and now-from<=R.RELOAD_GAP)then b._nightFrom=now end
    end
    R.pendingLogin=nil;R.live=true
    touch(b,now)
    for _,fn in ipairs(R.startHooks)do pcall(fn,now,b)end
end
function R.OnLogout()
    if not R.months or not R.live then return end
    local b,now=R.Block();if not b then return end
    for _,fn in ipairs(R.settleHooks)do pcall(fn,b,now)end
    settleNight(b,now)
    touch(b,now)
    R.Fit(b)
end

-- AFK time and flights: running intervals in memory, settled when they end, at the logout and at a month change.
local function settleAfk(b,now)
    local from=R.afkFrom
    if from and now>from then add(b,"afkSeconds",math.min(now-from,R.SESSION_MAX))end
    if from then R.afkFrom=now end
end
local function settleFlight(b,now)
    local from=R.flightFrom
    if from and now>from then add(b,"flightSeconds",math.min(now-from,R.FLIGHT_MAX))end
    if from then R.flightFrom=now end
end
R.settleHooks[#R.settleHooks+1]=settleAfk
R.settleHooks[#R.settleHooks+1]=settleFlight
R.startHooks[#R.startHooks+1]=function(now)
    R.afkFrom=A.Call(UnitIsAFK,"player")==true and now or nil
    R.flightFrom=A.Call(UnitOnTaxi,"player")==true and now or nil
end
function R.OnFlags()
    local afk=A.Call(UnitIsAFK,"player")==true
    if afk==(R.afkFrom~=nil)then return end
    local b,now=R.Block();if not b then return end
    if afk then R.afkFrom=now else settleAfk(b,now);R.afkFrom=nil;touch(b,now)end
end
function R.OnControl(lost)
    local taxi=A.Call(UnitOnTaxi,"player")==true
    if lost and taxi and not R.flightFrom then
        local b,now=R.Block();if not b then return end
        R.flightFrom=now;add(b,"flights",1);touch(b,now)
    elseif not lost and R.flightFrom and not taxi then
        local b,now=R.Block();if not b then return end
        settleFlight(b,now);R.flightFrom=nil;touch(b,now)
    end
end
-- Hooked client functions: jumps, emotes (token only), repairs without the guild bank.
function R.OnJump()R.Add("jumps")end
function R.OnEmote(token)
    token=public(token);if type(token)~="string"then return end
    token=token:upper();if not validToken(token)then return end
    R.Bump("emotes",token,1)
end
function R.OnRepair(guildBank)
    if guildBank then return end
    local cost=A.Call(GetRepairAllCost)
    if L.Int(cost,1,R.MAX)then R.Add("repairs",cost)end
end
-- UNIT_SPELLCAST_SUCCEEDED of the player (unit, castGUID, spellID).
function R.OnSpell(unit,_,spell)
    unit,spell=public(unit),public(spell)
    if unit~="player"or not L.Int(spell,1,ID_MAX)then return end
    if R.HEARTH[spell]then R.Add("hearthstones")end
    if R.OnGatherSpell then R.OnGatherSpell(spell)end
end

-- PvP. Honor: the gain against the last reading of this load (the first reading is only the baseline); a new honor
-- level adds the rest of the old level. Honorable kills: the rise of the client's lifetime count.
local function npcOf(guid)
    guid=public(guid);if type(guid)~="string"then return nil end
    local kind,id=guid:match("^(%a+)%-[^%-]*%-[^%-]*%-[^%-]*%-[^%-]*%-(%d+)%-")
    id=tonumber(id)
    return(kind=="Creature"or kind=="Vehicle")and L.Int(id,1,ID_MAX)and id or nil
end
R.NpcID=npcOf
function R.OnHonor()
    local level,honor,max=A.Call(UnitHonorLevel,"player"),A.Call(UnitHonor,"player"),A.Call(UnitHonorMax,"player")
    if not L.Int(level,1,10000)or not L.Int(honor,0,R.MAX)or not L.Int(max,0,R.MAX)then return end
    local b,now=R.Block();if not b then return end
    if(b.honorLevelStart or 0)==0 then b.honorLevelStart=level end
    b.honorLevelEnd=level
    local last=R.honorLast;R.honorLast={level=level,honor=honor,max=max}
    if R.row then R.row._honor=R.honorLast end
    local gain=0
    if last then
        if level==last.level then gain=honor>last.honor and honor-last.honor or 0
        elseif level>last.level then gain=math.max(0,last.max-last.honor)+honor end
    end
    if gain>0 then add(b,"honor",gain)end
    touch(b,now)
end
function R.OnHonorKills()
    local kills=A.Call(GetPVPLifetimeStats)
    if not L.Int(kills,0,R.MAX)then return end
    local last=R.lastKills;R.lastKills=kills
    if R.row then R.row._hk=kills end
    if last and kills>last then R.Add("honorKills",kills-last)end
end
R.startHooks[#R.startHooks+1]=function()R.OnHonor();R.OnHonorKills()end
-- Rivalry (Rivalry.lua) reports each own PvP kill and death with its context (W open world, B battleground) and, for
-- a death, the name of the killer.
function R.OnPvP(kind,ctx,name)
    if kind=="K"then
        R.Add("pvpKills")
        if ctx=="W"then R.Add("pvpWorldKills")elseif ctx=="B"then R.Add("pvpBgKills")end
    elseif kind=="D"then
        R.Add("pvpDeaths")
        if ctx=="W"then R.Add("pvpWorldDeaths")elseif ctx=="B"then R.Add("pvpBgDeaths")end
        name=public(name);if L.Text(name,64)then R.Bump("rivals",name,1)end
    end
end
-- The fresh Death Recap of an own death (PvPDeathDetection.lua); the first entry is the fatal one. Falling and
-- drowning count as their own deaths, an NPC as killer goes to the killers list.
function R.OnDeathRecap(events)
    if not R.months or not A.PublicTable(events)then return end
    local e=events[1];if not A.PublicTable(e)then return end
    if public(e.event)=="ENVIRONMENTAL_DAMAGE"then
        local kind=public(e.environmentalType);kind=type(kind)=="string"and kind:upper()or nil
        if kind=="FALLING"then R.Add("fallDeaths")elseif kind=="DROWNING"then R.Add("drownDeaths")end
        return
    end
    if public(e.hideCaster)==true then return end
    local npc=npcOf(e.sourceGUID);if not npc then return end
    R.Bump("killers",npc,1,public(e.sourceName))
end
-- Battlegrounds: each stay in a pvp instance once (Recap.OnInstance); the result at the end of the match, at most one
-- per stay: GetBattlefieldWinner() (0 Horde, 1 Alliance) against the player's faction token.
function R.OnBattlegroundEnter(b,now)add(b,"battlegrounds",1);touch(b,now)end
local FACTION_SIDE={Horde=0,Alliance=1}
function R.OnBattlefield()
    local peek=R.Peek();local stay=peek and peek._stay
    if not stay or stay.k~="pvp"or stay.done then return end
    local winner=A.Call(GetBattlefieldWinner);if winner~=0 and winner~=1 then return end
    local side=FACTION_SIDE[A.Call(UnitFactionGroup,"player")or""];if not side then return end
    local b,now=R.Block();if not b or b._stay~=stay then return end
    stay.done=true
    add(b,winner==side and"bgWins"or"bgLosses",1);touch(b,now)
end

-- The recap's own events, registered while the file loads (Forever protects event registration afterwards). Each
-- event has a list of handlers; they stay idle until the store is ready, and an error never leaves the handler.
R.handlers={}
local function fail(step,err)
    R.lastError=err
    if Z.Diagnostics then pcall(Z.Diagnostics.Record,"recap:error",step,tostring(err):sub(1,100))end
end
function R.Listen(event,fn,unit)
    local list=R.handlers[event]
    if not list then
        list={};R.handlers[event]=list
        local f=R.frame
        if f then
            if unit then
                local ok,result=pcall(f.RegisterUnitEvent,f,event,unit)
                if not ok or result==false then pcall(f.RegisterEvent,f,event)end
            else pcall(f.RegisterEvent,f,event)end
        end
    end
    list[#list+1]=fn
end
local function hook(name,fn)
    if type(hooksecurefunc)~="function"or type(_G[name])~="function"then return end
    pcall(hooksecurefunc,name,function(...)local ok,err=pcall(fn,...);if not ok then fail(name,err)end end)
end
local function registerEvents()
    if R.frame or type(CreateFrame)~="function"then return end
    local f=CreateFrame("Frame");R.frame=f
    f:SetScript("OnEvent",function(_,event,...)
        if not R.months and event~="PLAYER_ENTERING_WORLD"then return end
        for _,fn in ipairs(R.handlers[event]or{})do
            local ok,err=pcall(fn,...)
            if not ok then fail(event,err)end
        end
    end)
    R.Listen("PLAYER_ENTERING_WORLD",function(initial)R.OnEnteringWorld(public(initial)==true)end)
    R.Listen("PLAYER_LOGOUT",R.OnLogout)
    R.Listen("PLAYER_FLAGS_CHANGED",R.OnFlags)
    R.Listen("PLAYER_CONTROL_LOST",function()R.OnControl(true)end)
    R.Listen("PLAYER_CONTROL_GAINED",function()R.OnControl(false)end)
    R.Listen("UNIT_SPELLCAST_SUCCEEDED",R.OnSpell,"player")
    hook("JumpOrAscendStart",R.OnJump)
    hook("DoEmote",R.OnEmote)
    hook("RepairAllItems",R.OnRepair)
end
registerEvents()
R.Listen("HONOR_XP_UPDATE",R.OnHonor)
R.Listen("PLAYER_PVP_KILLS_CHANGED",R.OnHonorKills)
R.Listen("UPDATE_BATTLEFIELD_STATUS",R.OnBattlefield)

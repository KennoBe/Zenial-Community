-- Monthly recap (RECAP-DESIGN.md): fixed counters per character and month, counted on game events only.
-- No timer and no OnUpdate. ZenialCommunityDB.recap keeps at most MONTHS_KEEP months per character; the
-- Companion topic "recap" passes the current and the previous month on unchanged.
local Z,L,A=ZenialCommunity,ZenialCommunity.Logic,ZenialCommunity.Adapter
local R={MONTHS_KEEP=3,INSTANCE_GAP=14400,INSTANCE_SEEN_MAX=32,VERSION=1,MAX=1e12}
Z.Recap=R
-- The only fields of a month block (whole numbers >= 0, a missing field is 0).
R.FIELDS={"firstAt","lastAt","playedStart","playedEnd","levelStart","levelEnd","moneyIn","moneyOut","quests","deaths","instances",
    "pvpKills","pvpDeaths","epics","bestItem","bestQuality","bestLevel","raidBosses","tickerReports","tickerGrats"}
local FIELD={};for _,field in ipairs(R.FIELDS)do FIELD[field]=true end

local function number(v)return L.Int(v,0,R.MAX)and v or 0 end
local function monthOf(at)local ok,month=pcall(date,"%Y-%m",at);return ok and type(month)=="string"and month:match("^%d%d%d%d%-%d%d$")and month or nil end
-- The month "count" months before the given one, as "YYYY-MM".
local function monthBefore(month,count)
    local y,m=month:match("^(%d+)%-(%d+)$");y,m=tonumber(y),tonumber(m)-count
    while m<1 do m=m+12;y=y-1 end
    return string.format("%04d-%02d",y,m)
end
-- A saved block with only the known fields; values outside 0..MAX become 0 and are left out.
local function cleanBlock(raw)
    local out={}
    for _,field in ipairs(R.FIELDS)do local v=number(raw[field]);if v>0 then out[field]=v end end
    if type(raw.instanceSeen)=="table"then
        local seen,list={},{}
        for id,at in pairs(raw.instanceSeen)do if L.Int(id,1,10000000)and L.Int(at,1,4102444800)then list[#list+1]={id=id,at=at}end end
        table.sort(list,function(a,b)return a.at>b.at end)
        for i=1,math.min(#list,R.INSTANCE_SEEN_MAX)do seen[list[i].id]=list[i].at end
        if next(seen)then out.instanceSeen=seen end
    end
    return out
end
-- Keeps the newest MONTHS_KEEP months, none older than MONTHS_KEEP months before "current".
local function trim(months,current)
    local keys={}
    local oldest=current and monthBefore(current,R.MONTHS_KEEP-1)
    for month in pairs(months)do if oldest and month<oldest then months[month]=nil else keys[#keys+1]=month end end
    table.sort(keys,function(a,b)return a>b end)
    for i=R.MONTHS_KEEP+1,#keys do months[keys[i]]=nil end
end

-- Loads and checks the store, keeps 3 months per character and drops characters without a month in that time.
-- Starts the month block of the current month and the money baseline.
function R.Initialize(root,key)
    R.months,R.lastMoney,R.key=nil,nil,nil
    -- Companion topic "recap" (Companion.lua). CompanionTelemetry.lua loads after this file, so it is attached here.
    if Z.CompanionTelemetry then Z.CompanionTelemetry.recap=R.Export end
    if Z.offlineOnly or type(root)~="table"or not L.Text(key,260)then return end
    local raw=root.recap
    local store={version=R.VERSION,characters={}}
    local current=monthOf(A.Now())
    if type(raw)=="table"and raw.version==R.VERSION and type(raw.characters)=="table"then
        for name,row in pairs(raw.characters)do
            if L.Text(name,260)and type(row)=="table"and type(row.months)=="table"then
                local months={}
                for month,block in pairs(row.months)do
                    if type(month)=="string"and month:match("^%d%d%d%d%-%d%d$")and type(block)=="table"then months[month]=cleanBlock(block)end
                end
                trim(months,current)
                if next(months)then store.characters[name]={months=months}end
            end
        end
    end
    root.recap=store
    store.characters[key]=store.characters[key]or{months={}}
    R.months,R.key=store.characters[key].months,key
    local money=A.Call(GetMoney);R.lastMoney=L.Int(money,1,R.MAX)and money or nil
    R.Block()
end

local function touch(b,now)b.lastAt=now end
-- Block of the current month; created with its start values when the month begins.
function R.Block()
    local months=R.months;if not months then return nil end
    local now=A.Now();if now<1 then return nil end
    local month=monthOf(now);if not month then return nil end
    local b=months[month]
    if b then return b,now end
    b={firstAt=now,lastAt=now}
    local level=A.Call(UnitLevel,"player");if L.Int(level,1,100)then b.levelStart=level end
    -- The played time of the newest earlier month is the start of this one.
    local previous
    for key,row in pairs(months)do if key<month and(row.playedEnd or 0)>0 and(not previous or key>previous)then previous=key end end
    if previous then b.playedStart=months[previous].playedEnd end
    months[month]=b
    trim(months,month)
    return b,now
end
-- One counter up; only the fields of R.FIELDS.
function R.Add(field,amount)
    if not FIELD[field]then return false end
    if amount==nil then amount=1 end
    if not L.Int(amount,1,R.MAX)then return false end
    local b,now=R.Block();if not b then return false end
    b[field]=math.min(R.MAX,(b[field]or 0)+amount);touch(b,now)
    return true
end
-- PLAYER_MONEY: the change against the last reading. An unreadable or zero reading is a gap: nothing is counted
-- and the next reading starts a new baseline.
function R.OnMoney()
    if not R.months then return end
    local money=A.Call(GetMoney)
    if not L.Int(money,1,R.MAX)then R.lastMoney=nil;return end
    local last=R.lastMoney;R.lastMoney=money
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
local function instanceInfo()local _,kind,_,_,_,_,_,id=GetInstanceInfo();return kind,id end
-- Entering a dungeon or raid. The same instance counts again only after INSTANCE_GAP seconds.
function R.OnInstance()
    if not R.months or type(GetInstanceInfo)~="function"then return end
    local kind,id=A.Call(instanceInfo)
    if kind~="party"and kind~="raid"or not L.Int(id,1,10000000)then return end
    local b,now=R.Block();if not b then return end
    local seen=b.instanceSeen
    if seen and seen[id]and now-seen[id]<R.INSTANCE_GAP then return end
    seen=seen or{};b.instanceSeen=seen
    if not seen[id]then
        local count,oldest=0,nil
        for other,at in pairs(seen)do count=count+1;if not oldest or at<seen[oldest]then oldest=other end end
        if count>=R.INSTANCE_SEEN_MAX and oldest then seen[oldest]=nil end
    end
    seen[id]=now
    b.instances=math.min(R.MAX,(b.instances or 0)+1);touch(b,now)
end

-- Companion topic "recap": the current and the previous month as stored, without instanceSeen.
function R.Export()
    local P=Z.CompanionProtocol
    local months=R.months;local now=A.Now();local current=now>0 and monthOf(now)
    if not months or not current or not Z.me then return{available=false}end
    local list=P.Array()
    for _,month in ipairs({current,monthBefore(current,1)})do
        local b=months[month]
        if b then
            local row={month=month}
            for _,field in ipairs(R.FIELDS)do if b[field]then row[field]=b[field]end end
            list[#list+1]=row
        end
    end
    local level=A.Call(UnitLevel,"player")
    return{available=true,version=R.VERSION,character={name=Z.me.target or"",classFile=Z.me.classFile or"",level=L.Int(level,1,100)and level or 0},months=list}
end

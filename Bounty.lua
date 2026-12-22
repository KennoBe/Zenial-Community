-- ZENIAL Bounty: enemy players who keep killing members of the community.
-- Every confirmed PvP death a member reports (PD marker, CommunityMap.lua) already names the killer. This module keeps
-- the count of what this client received, plus the own deaths. Nothing is sent and no new message exists: a client that
-- was offline does not know the deaths of that time, so the numbers are a minimum and differ between members.
-- Stored per realm and faction in ZenialCommunityDB.bounty for DAYS days.
local Z,L,A=ZenialCommunity,ZenialCommunity.Logic,ZenialCommunity.Adapter
-- KILLS within DAYS days on at least MEMBERS different members put a bounty on a player. The second number keeps one
-- member alone (a feud, a false report) from naming anybody.
local B={DAYS=30,KILLS=3,MEMBERS=2,MAX_PLAYERS=3000,MAX_KILLS=100,PRUNE_SECONDS=3600,revision=0}
Z.Bounty=B
local DAY=86400

-- Storage key and display name. Forever players have a first name and a surname; the game may join them with a hyphen.
-- A first name alone does not say who it was.
function B.Identify(name)
    if not L.Text(name,80)then return nil end
    name=((name:match("^%s*(.-)%s*$")or""):gsub("%s+"," "))
    if not name:find(" ",1,true)then name=name:gsub("%-"," ",1)end
    if not name:find("%S %S")then return nil end
    return string.lower(name),name
end

local function classToken(v)return type(v)=="string"and #v<=16 and v:match("^[A-Z_]+$")and v or nil end
local function cleanPlayer(p,now)
    if type(p)~="table"or not B.Identify(p.name)or type(p.kills)~="table"then return nil end
    local kills={}
    for _,k in ipairs(p.kills)do
        if type(k)=="table"and L.Int(k.at,1,4102444800)and k.at<=now+120 and now-k.at<B.DAYS*DAY and L.Text(k.by,160)then
            kills[#kills+1]={at=k.at,by=k.by,map=L.Int(k.map,1,1000000)and k.map or nil}
        end
    end
    if #kills==0 then return nil end
    table.sort(kills,function(a,b)return a.at<b.at end)
    while #kills>B.MAX_KILLS do table.remove(kills,1)end
    return{name=p.name,classFile=classToken(p.classFile),level=L.Int(p.level,1,100)and p.level or nil,kills=kills}
end
function B.Prune(now)
    B.prunedAt=now
    local store=B.store;if not store then return end
    local last={}
    for key,p in pairs(store)do
        local row=cleanPlayer(p,now);store[key]=row
        if row then last[#last+1]={key=key,at=row.kills[#row.kills].at}end
    end
    if #last>B.MAX_PLAYERS then
        table.sort(last,function(a,b)return a.at>b.at end)
        for i=B.MAX_PLAYERS+1,#last do store[last[i].key]=nil end
    end
    B.revision=B.revision+1
end
function B.Initialize(db)
    if type(db.bounty)~="table"then db.bounty={}end
    local scope=string.lower(((Z.me and Z.me.realm or""):gsub("%s+","")).."@"..(Z.me and Z.me.faction or""))
    if type(db.bounty[scope])~="table"then db.bounty[scope]={}end
    B.store=db.bounty[scope]
    B.Prune(A.Now())
end

-- One confirmed death. `killer`: {name,classFile,level}; `victim`: key of the member; `at`: time of death.
-- The same death arrives again after a reload (late replay); victim and time tell it apart from a new one.
function B.Add(killer,victim,at,mapID)
    local store=B.store
    if not store or type(killer)~="table"or not L.Text(victim,160)or not L.Int(at,1,4102444800)then return false end
    local key,name=B.Identify(killer.name);if not key then return false end
    local now=A.Now();if at>now+120 or now-at>=B.DAYS*DAY then return false end
    if now-(B.prunedAt or 0)>=B.PRUNE_SECONDS then B.Prune(now)end
    local p=store[key]or{kills={}}
    for _,k in ipairs(p.kills)do if k.by==victim and k.at==at then return false end end
    p.name=name;p.classFile=classToken(killer.classFile)or p.classFile
    p.level=L.Int(killer.level,1,100)and killer.level or p.level
    p.kills[#p.kills+1]={at=at,by=victim,map=L.Int(mapID,1,1000000)and mapID or nil}
    while #p.kills>B.MAX_KILLS do table.remove(p.kills,1)end
    store[key]=p;B.revision=B.revision+1;return true
end

local function tally(key,p,now)
    local kills,members,last,map,seen=0,0,0,nil,{}
    for _,k in ipairs(p.kills)do
        if now-k.at<B.DAYS*DAY then
            kills=kills+1
            if not seen[k.by]then seen[k.by]=true;members=members+1 end
            if k.at>=last then last,map=k.at,k.map end
        end
    end
    if kills<B.KILLS or members<B.MEMBERS then return nil end
    return{key=key,name=p.name,class=p.classFile,level=p.level,kills=kills,members=members,last=last,mapID=map}
end
-- Read-only interface for ZENIAL Watch. The bounty of a player, nil without one. `revision` changes with the data.
function B.Standing(name)
    local key=B.Identify(name);local p=key and B.store and B.store[key]
    return p and tally(key,p,A.Now())or nil
end
-- All bounties, most kills first.
function B.List(limit)
    local out,now={},A.Now()
    for key,p in pairs(B.store or{})do out[#out+1]=tally(key,p,now)end
    table.sort(out,function(a,b)
        if a.kills~=b.kills then return a.kills>b.kills end
        if a.last~=b.last then return a.last>b.last end
        return a.key<b.key
    end)
    while limit and #out>limit do table.remove(out)end
    return out
end
return B

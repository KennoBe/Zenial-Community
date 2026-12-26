-- Guild vault, sharing the stock of the guild bank (plan: _dev/addons/ZenialCommunity/GUILD-VAULT-PLAN.md section 10). Officers hand the tabs they
-- hold to the guild so that everybody sees a current stock; the storage and the order of readings are in GuildVaultBank.lua, the transport
-- (queue, parts, sender checks) in GuildVaultNet.lua. Messages on GUILD, formats in the header of GuildVaultNet.lua:
--   1J overview: the rule of the guild (all tabs or only public ones, with the time of its change) and tab:stamp:sum of every tab an officer
--   may share. 1K tab: name, icon, reader, public mark and items, in parts, with the checksum of the contents.
--   1G request: any member asks for tabs he lacks or holds older; an empty 1G asks for the overview.
--  * Only sure officers send 1J and 1K, and only tabs they hold a reading for (their own or one they received, with its time and reader).
--    Unless the rule of the guild says "all" (B.ShareAll), only public tabs (every rank may view them) are sent and accepted.
--    1J and 1K are accepted only from a sure officer of the guild list who is not blocked; 1G from any listed member who is not blocked.
--  * A changed tab goes out 15 s after its last change (at the latest 2 minutes after the first of a series), at most once per 60 s and tab. Every 15 to 25 minutes an officer sends the overview
--    (first 30 to 90 s after the login); he starts the interval again when he hears an overview that is as new as his stock in every tab.
--  * A client that has heard no overview asks once for it (empty 1G) 20 to 60 s after the vault network is ready, at most once per 10 minutes
--    and within the requests per hour; it keeps silent when it hears the empty request of another one first. An officer who holds stock answers
--    after 2 to 10 s with his overview, unless an overview that is as new as his stock came in the meantime (own overviews at least 60 s apart).
--  * An overview names a tab the officer holds and withholds (his reading says it is not public, the rule is "only public") with the time of
--    that reading and "-" instead of the checksum; everybody drops an older reading of somebody else of that tab and does not pass it on.
--  * Bank messages leave the last 100 messages of the hour to the requests (GuildVaultNet.lua). A tab goes out as an answer to requests at most
--    3 times an hour; whoever hears a tab of another officer that is at least as new as his own takes the parts of his own that wait in the queue.
--  * After an overview: the same contents with an older time only move the time; a missing or older tab is asked for once after 5 to 30 s
--    (unless the tab came or somebody asked already); an officer who holds a newer tab sends it after 5 to 20 s, one who holds the same
--    contents with a newer time sends the overview, unless somebody was quicker. An officer answers a request after 2 to 10 s when he holds
--    the tab at least as new as the newest overview he heard.
--  * Everything runs through the queue of GuildVaultNet.lua at the lowest priority, so only in the conditions of the vault network.
local Z,L,A=ZenialCommunity,ZenialCommunity.Logic,ZenialCommunity.Adapter
local GV=Z.GuildVault
local N,B=GV and GV.Net,GV and GV.Bank
if type(N)~="table"or type(B)~="table"or type(N.Internal)~="table"then return end
local I=N.Internal
local S={CHANGE_WAIT=15,CHANGE_MAX=120,TAB_GAP=60,FIRST_MIN=30,FIRST_MAX=90,OVERVIEW_MIN=900,OVERVIEW_MAX=1500,OVERVIEW_GAP=60,SENDER_GAP=60,
    ASK_MIN=5,ASK_MAX=30,ASK_GAP=120,JOIN_MIN=20,JOIN_MAX=60,JOIN_GAP=600,ASK_HOURLY=6,ANSWER_MIN=2,ANSWER_MAX=10,FIX_MIN=5,FIX_MAX=20,FUTURE=300,TOP_TTL=3600,ANSWER_HOURLY=3,PRIO=5}
GV.BankShare=S
N.Share=S

function S.Reset()
    S.pending,S.lastSent,S.top,S.asked,S.askTimes,S.senderJ,S.senderG,S.senderE={},{},{},{},{},{},{},{}
    S.nextOverview,S.lastOverview,S.lastAsk,S.coverAt,S.queuedAsk,S.count=nil,-1e9,-1e9,-1e9,nil,0
    S.answers,S.ruleSeen={},nil
    S.joinAt,S.joinDone,S.heardOverview,S.queuedJoin,S.lastJoin=nil,false,false,false,-1e9
end
S.Reset()

local DIGITS="0123456789abcdefghijklmnopqrstuvwxyz"
local function enc36(n)
    if n<=0 then return"0"end
    local out=""
    while n>0 do local d=n%36;out=DIGITS:sub(d+1,d+1)..out;n=(n-d)/36 end
    return out
end
local function dec36(text)
    if type(text)~="string"or#text<1 or#text>7 or not text:match("^[0-9a-z]+$")then return nil end
    local n=0
    for i=1,#text do n=n*36+(DIGITS:find(text:sub(i,i),1,true)-1)end
    return n
end
-- Time of a reading from the wire: a whole second, not later than a few minutes after the own clock.
local function stampOf(text)
    local n=dec36(text)
    if n and L.Int(n,1,4102444799)and n<=A.Now()+S.FUTURE then return n end
end
local function sumOK(v)return type(v)=="string"and v:match("^%x%x%x%x%x%x%x%x$")~=nil end
local function num(n)return string.format("%d",n)end

-- Texts ------------------------------------------------------------------------------------------------------------------------------
local function iconWire(icon)
    if type(icon)=="number"and icon==math.floor(icon)then return"n"..num(icon)end
    if type(icon)=="string"then return"s"..I.Esc(icon)end
    return""
end
local function iconRead(text)
    if text==""then return nil,true end
    local kind,rest=text:sub(1,1),text:sub(2)
    if kind=="n"and rest:match("^%d+$")and#rest<=10 then local n=tonumber(rest);if n<2147483647 then return n,true end end
    if kind=="s"then local v=I.Unesc(rest);if v and L.Text(v,120)then return v,true end end
    return nil,false
end
local function pubWire(pub)return pub==true and"1"or pub==false and"0"or""end
local function tabTexts(index,e)
    local ids={};for id in pairs(e.items)do ids[#ids+1]=id end
    table.sort(ids)
    for i,id in ipairs(ids)do ids[i]=num(id)..":"..num(e.items[id])end
    local body=table.concat({I.Esc(e.name),iconWire(e.icon),I.Esc(e.by),pubWire(e.pub),table.concat(ids,";")},",")
    return I.InParts("1K|"..num(index).."|"..enc36(e.at).."|"..e.sum.."|",body)
end
-- The contents of a tab from its text: {name,icon,by,items} or nil (nothing is taken in part).
local function parseTab(text)
    local name,icon,by,pubText,items=text:match("^([^,]*),([^,]*),([^,]*),([^,]*),([^,]*)$")
    if not name or pubText~=""and pubText~="1"and pubText~="0"then return nil end
    name,by=I.Unesc(name),I.Unesc(by)
    if not name or not by or not L.Text(name,64,true)or not L.Text(by,113)then return nil end
    local iconValue,iconFine=iconRead(icon);if not iconFine then return nil end
    local out,n={},0
    if items~=""then
        for item in(items..";"):gmatch("([^;]*);")do
            local id,qty=item:match("^(%d+):(%d+)$")
            id,qty=I.Whole(id,1,GV.ITEM_MAX),I.Whole(qty,1,B.COUNT_MAX)
            n=n+1
            if not id or not qty or out[id]or n>B.KINDS_MAX then return nil end
            out[id]=qty
        end
    end
    local pub;if pubText=="1"then pub=true elseif pubText=="0"then pub=false end
    return{name=name,icon=iconValue,by=by,pub=pub,items=out}
end
local function overviewText(g)
    local list={}
    for index=1,g and g.count or 0 do
        local info=B.Info(index)
        if info and B.Shareable(index)then list[#list+1]=num(index)..":"..enc36(info.at)..":"..info.sum
        elseif info and info.pub==false then list[#list+1]=num(index)..":"..enc36(info.at)..":-"end
    end
    local all,at=B.ShareAll()
    if#list==0 and at==0 then return nil end
    return"1J|"..num(g and g.count or 0).."|"..(all and"1"or"0").."."..enc36(at).."|"..table.concat(list,";")
end
-- count, {[tab]={stamp,sum}} and the rule (all, time) from the body of an overview, or nil.
local function parseOverview(body)
    local count,mode,atText,rest=body:match("^(%d+)|([01])%.([0-9a-z]+)|(.*)$")
    count=I.Whole(count,0,B.TAB_MAX);if not count then return nil end
    local at=atText=="0"and 0 or stampOf(atText)
    if not at or at==0 and mode=="1"then return nil end
    local list,n={},0
    if rest~=""then
        for item in(rest..";"):gmatch("([^;]*);")do
            local tab,stampText,sum=item:match("^(%d+):([0-9a-z]+):([%x%-]+)$")
            tab=I.Whole(tab,1,count)
            local stamp=stampOf(stampText)
            n=n+1
            if not tab or not stamp or sum~="-"and not sumOK(sum)or list[tab]or n>B.TAB_MAX then return nil end
            list[tab]={stamp=stamp,sum=sum,withheld=sum=="-"or nil}
        end
    end
    return count,list,mode=="1",at
end

-- Sending ---------------------------------------------------------------------------------------------------------------------------
-- The tab as it is held now, at most once per TAB_GAP. Returns whether it was queued; false and "drop" when it cannot be sent at all.
local function sendTab(c,index)
    if not c.officer then return false end
    local e=B.Shareable(index)and B.Export(index);if not e then return false,"drop"end
    local last=S.lastSent[index]
    if last and c.clock-last<S.TAB_GAP then return false end
    local texts=tabTexts(index,e);if not texts then return false,"drop"end
    if not I.Enqueue("BK:"..num(index),texts,"GUILD",nil,S.PRIO)then return false end
    S.lastSent[index]=c.clock;N.heard["K:"..num(index)..":"..e.sum]=c.clock
    return true
end
local function sendOverview(c,force)
    if not c.officer or not force and c.clock-S.lastOverview<S.OVERVIEW_GAP then return false end
    local text=overviewText(B.State());if not text then return false end
    if not I.Enqueue("BJ",{text},"GUILD",nil,S.PRIO)then return false end
    S.lastOverview=c.clock
    return true
end
local function nextInterval(c)S.nextOverview=c.clock+N.Random(S.OVERVIEW_MIN,S.OVERVIEW_MAX)end

-- A tab of the own reading changed: it goes out after the pause, once; under constant changes at the latest after CHANGE_MAX.
function S.Changed(list)
    local clock=A.Clock()
    for _,index in ipairs(list)do
        local p=S.pending[index];local first=p and p.first or clock
        S.pending[index]={due=math.min(clock+S.CHANGE_WAIT,first+S.CHANGE_MAX),t0=clock,first=first}
    end
end
B.OnTabs(function(list)S.Changed(list)end)

-- Asks, after a pause, for the tabs the newest overviews name and this client lacks or holds older (once per two minutes, 6 per hour).
local function askNow(t0)
    local c=I.Context();if not c.ready then return end
    local need,hold={},{}
    for tab,e in pairs(S.top)do
        local mine=B.Info(tab)
        if tab<=S.count and c.clock-e.at<=S.TOP_TTL and(not mine or mine.sum~=e.sum and B.Newer(e.stamp,e.sum,mine.at,mine.sum))and(S.asked[tab]or-1)<t0 then need[#need+1]=tab end
    end
    if#need==0 then return end
    table.sort(need)
    local wait=S.lastAsk+S.ASK_GAP-c.clock
    if wait>0 then I.Later("BA",wait+N.Random(0,5),askNow);return end
    local times=S.askTimes;local kept=0
    for i=1,#times do if c.clock-times[i]<3600 then kept=kept+1;times[kept]=times[i]end end
    for i=#times,kept+1,-1 do times[i]=nil end
    if kept>=S.ASK_HOURLY then return end
    for i,tab in ipairs(need)do need[i]=num(tab);hold[tab]=true end
    if not I.Enqueue("BG",{"1G|"..table.concat(need,",")},"GUILD",nil,S.PRIO)then return end
    S.lastAsk=c.clock;times[#times+1]=c.clock;S.queuedAsk=hold
    for tab in pairs(hold)do S.asked[tab]=c.clock end
end

-- Receiving ---------------------------------------------------------------------------------------------------------------------------
-- The answer to an empty request: the own overview, unless a covering one came in; within the minute of the last own overview it waits for it.
local function answerEmpty(t0)
    if S.coverAt>=t0 then return end
    local c=I.Context()
    local wait=S.lastOverview+S.OVERVIEW_GAP-c.clock
    if wait>0 then I.Later("JQ",wait+N.Random(0,5),answerEmpty);return end
    sendOverview(c)
end
-- Overview of an officer.
N.Handlers.J=function(c,id,name,channel,body)
    if channel~="GUILD"or not I.OfficerOf(id)then return false end
    local count,list,all,ruleAt=parseOverview(body);if not count then return false end
    S.heardOverview=true
    -- the rule of the guild: the newer change wins (also from an overview that is too frequent to be evaluated otherwise)
    local ownAll,ownAt=B.ShareAll()
    local ruleNewer=ownAt>ruleAt or ownAt==ruleAt and ownAll~=all and not ownAll
    if not ruleNewer then B.AdoptShare(all,ruleAt,name)end
    local last=S.senderJ[id];if last and c.clock-last<S.SENDER_GAP then return false end
    S.senderJ[id]=c.clock
    for tab,e in pairs(list)do
        if e.withheld then
            -- the officer holds a reading he may not share: older readings of others go
            S.top[tab]=nil;B.DropOlder(tab,e.stamp)
        else
            local t=S.top[tab]
            if not t or B.Newer(e.stamp,e.sum,t.stamp,t.sum)then S.top[tab]={stamp=e.stamp,sum=e.sum,at=c.clock}end
        end
    end
    if count>0 then S.count=count;B.SetCount(count)end
    local covers,held,missing,resend,answer=true,0,false,{},ruleNewer
    if ruleNewer then covers=false end
    for tab=1,count do
        local e,mine=list[tab],B.Info(tab)
        if e and e.withheld then e=nil;mine=nil end
        local share=B.Shareable(tab)
        if mine and share then held=held+1 end
        if e and mine and mine.sum==e.sum then
            if e.stamp>mine.at then B.Touch(tab,e.stamp,name)
            elseif mine.at>e.stamp then covers=false;answer=true end
        elseif e and(not mine or B.Newer(e.stamp,e.sum,mine.at,mine.sum))then missing=true
        elseif mine and share then
            covers=false
            if not e or B.Newer(mine.at,mine.sum,e.stamp,e.sum)then resend[#resend+1]=tab end
        end
    end
    -- a tab the overview does not know at all (beyond its number of tabs) keeps the sender from covering the stock
    for tab=count+1,B.TAB_MAX do if B.Info(tab)and B.Shareable(tab)then covers=false;held=held+1 end end
    if missing then I.Later("BA",N.Random(S.ASK_MIN,S.ASK_MAX),askNow)end
    if not c.officer then return true end
    if covers and held>0 then
        S.coverAt=c.clock
        if S.nextOverview then nextInterval(c)end
    end
    for _,tab in ipairs(resend)do
        I.Later("KO:"..num(tab),N.Random(S.FIX_MIN,S.FIX_MAX),function(t0)
            local c2=I.Context();local e=c2.officer and B.Shareable(tab)and B.Export(tab);if not e then return end
            local top=S.top[tab]
            if I.HeardSince("K:"..num(tab)..":"..e.sum,t0)or top and not B.Newer(e.at,e.sum,top.stamp,top.sum)then return end
            sendTab(c2,tab)
        end)
    end
    if answer then
        I.Later("JO",N.Random(S.FIX_MIN,S.FIX_MAX),function(t0)
            if S.coverAt>=t0 then return end
            sendOverview(I.Context())
        end)
    end
    return true
end
-- Contents of one tab from an officer.
N.Handlers.K=function(c,id,_,channel,body)
    if channel~="GUILD"or not I.OfficerOf(id)then return false end
    local tabText,stampText,sum,rest=body:match("^(%d+)|([0-9a-z]+)|(%x+)|(.*)$")
    local tab,stamp=I.Whole(tabText,1,B.TAB_MAX),stampOf(stampText)
    if not tab or not stamp or not sumOK(sum)then return false end
    -- another officer sends a tab that is at least as new as the own: the own parts that still wait are not needed
    local held=B.Info(tab)
    if held and not B.Newer(held.at,held.sum,stamp,sum)then I.Remove("BK:"..num(tab))end
    local text,fine=I.Gather(c,id,"K",tabText.."."..stampText,sum,rest);if not text then return fine end
    local data=parseTab(text);if not data then return false end
    data.at=stamp
    if B.Sum(data)~=sum then return false end
    N.heard["K:"..num(tab)..":"..sum]=c.clock
    return B.Receive(tab,data)~="rejected"
end
-- Request of any member.
N.Handlers.G=function(c,id,_,channel,body)
    if channel~="GUILD"or body~=""and not body:match("^%d+[%d,]*$")then return false end
    local list,seen={},{}
    for item in(body~=""and body..","or""):gmatch("([^,]*),")do
        local tab=I.Whole(item,1,B.TAB_MAX)
        if not tab or seen[tab]then return false end
        seen[tab]=true;list[#list+1]=tab
    end
    -- the empty request and the request for tabs are counted apart (a client asks for the overview first and for tabs afterwards)
    local limit=body==""and S.senderE or S.senderG
    local last=limit[id];if last and c.clock-last<S.SENDER_GAP then return false end
    limit[id]=c.clock
    if body==""then
        -- the empty request: somebody lacks the overview; whoever holds stock answers once, unless a covering overview was quicker
        S.joinDone=true
        if S.queuedJoin then I.Remove("BQ");S.queuedJoin=false end
        if c.officer then
            I.Later("JQ",N.Random(S.ANSWER_MIN,S.ANSWER_MAX),answerEmpty)
        end
        return true
    end
    for _,tab in ipairs(list)do S.asked[tab]=c.clock end
    -- an own request that has not gone out yet and is covered by this one is dropped
    if S.queuedAsk then
        local covered=true;for tab in pairs(S.queuedAsk)do if not seen[tab]then covered=false end end
        if covered then I.Remove("BG");S.queuedAsk=nil end
    end
    if not c.officer then return true end
    for _,tab in ipairs(list)do
        local mine,top=B.Shareable(tab)and B.Info(tab),S.top[tab]
        if mine and not(top and B.Newer(top.stamp,top.sum,mine.at,mine.sum))then
            I.Later("KG:"..num(tab),N.Random(S.ANSWER_MIN,S.ANSWER_MAX),function(t0)
                local c2=I.Context();local e=c2.officer and B.Shareable(tab)and B.Export(tab);if not e then return end
                -- at most 3 answers per tab and hour
                local list=S.answers[tab]or{};S.answers[tab]=list
                local kept=0;for i=1,#list do if c2.clock-list[i]<3600 then kept=kept+1;list[kept]=list[i]end end
                for i=#list,kept+1,-1 do list[i]=nil end
                if kept>=S.ANSWER_HOURLY then return end
                if not I.HeardSince("K:"..num(tab)..":"..e.sum,t0)and sendTab(c2,tab)then list[#list+1]=c2.clock end
            end)
        end
    end
    return true
end

-- Work, once per second from GuildVaultNet.lua ---------------------------------------------------------------------------------------
-- Once after the login: ask for the overview when none was heard.
local function joinAsk(c)
    if S.joinDone then return end
    if not S.joinAt then S.joinAt=c.clock+N.Random(S.JOIN_MIN,S.JOIN_MAX)end
    if c.clock<S.joinAt then return end
    S.joinDone=true
    if S.heardOverview or c.clock-S.lastJoin<S.JOIN_GAP then return end
    local times=S.askTimes;local kept=0
    for i=1,#times do if c.clock-times[i]<3600 then kept=kept+1;times[kept]=times[i]end end
    for i=#times,kept+1,-1 do times[i]=nil end
    if kept>=S.ASK_HOURLY then return end
    if I.Enqueue("BQ",{"1G|"},"GUILD",nil,S.PRIO)then S.lastJoin=c.clock;times[#times+1]=c.clock;S.queuedJoin=true end
end
function S.Tick(c)
    joinAsk(c)
    -- the rule went to "only public": tabs that wait in the queue and are not public any more are taken out
    local all,at=B.ShareAll()
    local seen=(all and"1"or"0")..num(at)
    if seen~=S.ruleSeen then
        S.ruleSeen=seen
        if not all then for index=1,B.TAB_MAX do if S.lastSent[index]and not B.Shareable(index)then I.Remove("BK:"..num(index))end end end
    end
    local role,certain=GV.Role()
    if not c.officer then
        S.nextOverview=nil
        if role=="member"and certain then S.pending={}end
        return
    end
    local clock=c.clock
    local due
    for index,p in pairs(S.pending)do if clock>=p.due then due=due or{};due[#due+1]=index end end
    if due then
        table.sort(due)
        for _,index in ipairs(due)do
            local p=S.pending[index];local e=B.Shareable(index)and B.Export(index)
            local last=S.lastSent[index]
            if not e then S.pending[index]=nil
            elseif last and clock-last<S.TAB_GAP then p.due=last+S.TAB_GAP
            elseif I.HeardSince("K:"..num(index)..":"..e.sum,p.t0)then S.pending[index]=nil
            else
                local ok,reason=sendTab(c,index)
                if ok or reason=="drop"then S.pending[index]=nil else p.due=clock+10 end
            end
        end
    end
    if not S.nextOverview then S.nextOverview=clock+N.Random(S.FIRST_MIN,S.FIRST_MAX)end
    if clock>=S.nextOverview then
        nextInterval(c);sendOverview(c)
    end
    for key,at in pairs(S.senderJ)do if clock-at>=S.SENDER_GAP then S.senderJ[key]=nil end end
    for key,at in pairs(S.senderG)do if clock-at>=S.SENDER_GAP then S.senderG[key]=nil end end
    for key,at in pairs(S.senderE)do if clock-at>=S.SENDER_GAP then S.senderE[key]=nil end end
end
-- Tabs this officer holds that the rule keeps back (for the interface; 0 for everybody else).
function S.Withheld()
    local role,certain=GV.Role()
    if role~="officer"or certain~=true or B.ShareAll()then return 0 end
    local g=B.State();local n=0
    for index=1,g and g.count or 0 do if B.Info(index)and not B.Shareable(index)then n=n+1 end end
    return n
end
-- The rule was changed here: the overview follows soon.
B.OnShare(function()
    I.Later("JS",N.Random(5,10),function()
        local c=I.Context()
        if sendOverview(c,true)then S.coverAt=c.clock end
    end)
end)
function S.Initialize()S.Reset()end
return S

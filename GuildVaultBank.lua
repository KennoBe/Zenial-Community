-- Guild vault, stock of the guild bank (plan: _dev/addons/ZenialCommunity/GUILD-VAULT-PLAN.md section 10).
-- While the guild bank of the game is open, the tabs this character may view are read. The last reading is kept per guild in
-- ZenialCommunityDB.guildBank (at most 3 guilds). Officers share the tabs with the guild (GuildVaultBankShare.lua), which also feeds readings
-- of others in through B.Receive. Reads only: nothing is withdrawn, deposited or moved, and the frames of the game are not touched.
--  * By default only public tabs (every rank may view them) are shared; a rule per guild (B.ShareAll, a register "newest change wins" kept in
--    guildBank.shares) switches to all tabs. The officer reads the public state of a tab with his reading (pub), once per visit.
--  * A tab read at the bank by a character of this account stays this account's own (own, and for good seen): the rule never takes it away.
--  * The number of tabs only grows (tabs cannot be removed in the game); no path drops a tab because of the number.
--  * Every tab is a register "newest reading wins": contents (name, icon, items), time of the reading (server seconds) and reader (by).
--    B.Newer orders two readings: the later time, and on equal time the larger checksum (B.Sum of the contents).
--  * A tab counts as read once its own query is SETTLE seconds old. An empty tab is a reading only when the game reported
--    contents after that query, or SETTLE_EMPTY seconds later if the game reported anything during the visit; without an
--    answer the last reading stays.
--  * A tab the character may not view is kept as hidden, without items, unless another character of the account has read it:
--    then that reading stays. A missing item in a hidden or unread tab is not a zero (B.Stock).
local Z,L,A=ZenialCommunity,ZenialCommunity.Logic,ZenialCommunity.Adapter
local GV=Z.GuildVault
if type(GV)~="table"then return end
local B={VERSION=1,GUILD_MAX=3,TAB_MAX=12,SLOT_MAX=196,KINDS_MAX=200,COUNT_MAX=10000000,QUERY_GAP=.35,SETTLE=1.5,SETTLE_EMPTY=4,READ_DELAY=.4,PLAN_GAP=1,listeners={},tabListeners={},shareListeners={},rev=0}
GV.Bank=B

local function count(t)local n=0;for _ in pairs(t or{})do n=n+1 end;return n end
local function iconOK(v)return type(v)=="number"and v==v and v>=0 and v<2147483647 or L.Text(v,120)==true end
-- A tab this account read at the bank itself, now or once before.
local function mine(tab)return tab.own==true or tab.seen==true end
-- Receivers drop the readings of others that the rule does not allow (a tab of this account's own reading stays).
local function purge(g)
    local gone=false
    for index=1,g.count do
        local tab=g.tabs[index]
        if tab and not tab.hidden and not mine(tab)and tab.pub~=true then g.tabs[index]=nil;gone=true end
    end
    return gone
end
local function cleanTab(raw,by)
    if type(raw)~="table"then return nil end
    local tab={name=L.Text(raw.name,64)and raw.name or"",items={},by=L.Text(raw.by,113)and raw.by or by or""}
    -- own = read at the bank by a character of this account (readings from before the sharing carry no reader and are own)
    tab.own=raw.own==true or raw.own==nil and raw.by==nil
    tab.seen=raw.seen==true or tab.own
    if raw.pub==true or raw.pub==false then tab.pub=raw.pub end
    if iconOK(raw.icon)then tab.icon=raw.icon end
    if raw.hidden==true then tab.hidden=true;return tab end
    if not L.Int(raw.at,1,4102444799)or raw.at>(A.Now()>0 and A.Now()+300 or 4102444799)then return nil end
    tab.at=raw.at
    local n=0
    for id,qty in pairs(type(raw.items)=="table"and raw.items or{})do
        if n<B.KINDS_MAX and L.Int(id,1,GV.ITEM_MAX)and L.Int(qty,1,B.COUNT_MAX)then tab.items[id]=qty;n=n+1 end
    end
    return tab
end
local function cleanGuild(raw)
    if type(raw)~="table"or not L.Text(raw.name,64)or not L.Int(raw.at,1,4102444799)or type(raw.tabs)~="table"then return nil end
    local g={name=raw.name,at=raw.at,by=L.Text(raw.by,113)and raw.by or"",count=L.Int(raw.count,0,B.TAB_MAX)and raw.count or 0,tabs={}}
    for index=1,g.count do g.tabs[index]=cleanTab(raw.tabs[index],g.by)end
    return g
end
local function root()
    if Z.offlineOnly then return nil end
    local base=ZenialCommunityDB;if type(base)~="table"then return nil end
    local s=base.guildBank
    if B.cleaned~=s or type(s)~="table"then
        local fresh={version=B.VERSION,guilds={},shares={}}
        if type(s)=="table"and s.version==B.VERSION and type(s.guilds)=="table"then
            local list={}
            for key,raw in pairs(s.guilds)do
                local g=type(key)=="string"and#key<=160 and cleanGuild(raw)
                if g then list[#list+1]={key=key,g=g}end
            end
            table.sort(list,function(x,y)if x.g.at~=y.g.at then return x.g.at>y.g.at end;return x.key<y.key end)
            for i=1,math.min(#list,B.GUILD_MAX)do fresh.guilds[list[i].key]=list[i].g end
            local rules={}
            for key,raw in pairs(type(s.shares)=="table"and s.shares or{})do
                if type(key)=="string"and#key<=160 and type(raw)=="table"and type(raw.all)=="boolean"and L.Int(raw.at,0,4102444799)then
                    rules[#rules+1]={key=key,rule={all=raw.all,at=raw.at,by=L.Text(raw.by,113)and raw.by or""}}
                end
            end
            table.sort(rules,function(x,y)if x.rule.at~=y.rule.at then return x.rule.at>y.rule.at end;return x.key<y.key end)
            for i=1,math.min(#rules,B.GUILD_MAX)do fresh.shares[rules[i].key]=rules[i].rule end
            -- without the rule "all" the readings of others that are not public do not belong here
            for key,g in pairs(fresh.guilds)do local r=fresh.shares[key];if not(r and r.all)then purge(g)end end
        end
        base.guildBank=fresh;B.cleaned=fresh;s=fresh
    end
    return s
end
local function fire()
    B.rev=B.rev+1
    local copy={};for i,fn in ipairs(B.listeners)do copy[i]=fn end
    for _,fn in ipairs(copy)do pcall(fn)end
end
function B.OnChange(fn)if type(fn)=="function"then B.listeners[#B.listeners+1]=fn end;return fn end
function B.Revision()return B.rev end
-- The game knows a guild bank at all (the functions the reading needs).
function B.Available()
    return type(GetNumGuildBankTabs)=="function"and type(GetGuildBankTabInfo)=="function"and type(GetGuildBankItemLink)=="function"and type(GetGuildBankItemInfo)=="function"
end
function B.IsOpen()return B.open==true end
-- The last reading of the own guild: {name,at,by,count,tabs={[index]={name,icon,at,items={[itemID]=count}} or {name,hidden=true}}} or nil.
-- Not to be changed by the caller.
function B.State()
    local key=GV.GuildKey();local s=key and root()
    return s and s.guilds[key]or nil
end
-- Tabs of the last reading in the order of the game: {index,name,hidden,at,kinds}. A tab that was not read yet is missing.
function B.Tabs()
    local g=B.State();local out={}
    for index=1,g and g.count or 0 do
        local tab=g.tabs[index]
        if tab then out[#out+1]={index=index,name=tab.name,icon=tab.icon,hidden=tab.hidden==true,at=tab.at,by=tab.by,pub=tab.pub,own=tab.own==true,kinds=count(tab.items)}end
    end
    return out
end
-- Stock by item: {item,count,tabs={index,...}}, unsorted. only = index of one tab, or nil for all tabs.
function B.Items(only)
    local g=B.State();local byItem,out={},{}
    for index=1,g and g.count or 0 do
        local tab=g.tabs[index]
        if tab and not tab.hidden and(only==nil or only==index)then
            for id,qty in pairs(tab.items)do
                local e=byItem[id]
                if not e then e={item=id,count=0,tabs={}};byItem[id]=e;out[#out+1]=e end
                e.count=e.count+qty;e.tabs[#e.tabs+1]=index
            end
        end
    end
    return out
end
-- Stock of one item: count, time of the oldest reading it rests on, the tabs that hold it, and whether the count is complete
-- (false while a tab is hidden from this character or was not read yet). nil without any reading.
function B.Stock(item)
    local g=B.State();if not g or not L.Int(item,1,GV.ITEM_MAX)then return nil end
    local total,oldest,tabs,complete,read=0,nil,{},true,0
    for index=1,g.count do
        local tab=g.tabs[index]
        if not tab or tab.hidden then complete=false
        else
            read=read+1
            if not oldest or tab.at<oldest then oldest=tab.at end
            local qty=tab.items[item]
            if qty then total=total+qty;tabs[#tabs+1]=index end
        end
    end
    if read==0 then return nil end
    return total,oldest,tabs,complete
end
-- Hidden and unread tabs of the last reading.
function B.Missing()
    local g=B.State();local hidden,unread=0,0
    for index=1,g and g.count or 0 do
        local tab=g.tabs[index]
        if not tab then unread=unread+1 elseif tab.hidden then hidden=hidden+1 end
    end
    return hidden,unread
end

-- Sharing ---------------------------------------------------------------------------------------------------------------------------
-- Canonical text of the contents of a tab: name, icon, items sorted by item. Reader and time are no contents.
function B.Canon(tab)
    local icon=tab.icon
    local iconText=type(icon)=="number"and icon==math.floor(icon)and"n"..string.format("%d",icon)or type(icon)=="string"and"s"..icon or""
    local ids={};for id in pairs(tab.items or{})do ids[#ids+1]=id end
    table.sort(ids)
    for i,id in ipairs(ids)do ids[i]=string.format("%d",id)..":"..string.format("%d",tab.items[id])end
    return(tab.name or"").."\n"..iconText.."\n"..table.concat(ids,";")
end
function B.Sum(tab)return GV.Sum(B.Canon(tab))end
-- Whether the reading (at,sum) a is newer than the reading b.
function B.Newer(atA,sumA,atB,sumB)
    if atA~=atB then return atA>atB end
    return sumA>sumB
end
-- Of a stored tab that holds a reading: {at,by,sum}; else nil.
function B.Info(index)
    local g=B.State();local tab=g and L.Int(index,1,B.TAB_MAX)and index<=g.count and g.tabs[index]or nil
    if not tab or tab.hidden or not tab.at then return nil end
    return{at=tab.at,by=tab.by,sum=B.Sum(tab),pub=tab.pub}
end
-- A tab that may be shared: {name,icon,at,by,sum,items}; nil for a tab without a reading or without a valid reader. Not to be changed.
function B.Export(index)
    local info=B.Info(index);if not info then return nil end
    local g=B.State();local tab=g.tabs[index]
    local by=info.by~=""and info.by or g.by
    if not L.Text(by,113)then return nil end
    return{name=tab.name,icon=tab.icon,at=info.at,by=by,sum=info.sum,pub=tab.pub,items=tab.items}
end
-- The rule of the guild: all tabs are shared (true) or only public ones (false, the default); time and name of the last change.
function B.ShareAll()
    local key=GV.GuildKey();local s=key and root();local r=s and s.shares[key]
    if not r then return false,0,""end
    return r.all,r.at,r.by
end
-- Whether the tab of this client may be sent on: it holds a reading, and it is public or the rule says all.
function B.Shareable(index)
    local info=B.Info(index);if not info then return false end
    local g=B.State();local all=B.ShareAll()
    return all==true or g.tabs[index].pub==true
end
local function setRule(all,at,by)
    local key=GV.GuildKey();local s=key and root();if not s then return false end
    s.shares[key]={all=all,at=at,by=L.Text(by,113)and by or""}
    while count(s.shares)>B.GUILD_MAX do
        local drop;for k,r in pairs(s.shares)do if k~=key and(not drop or r.at<s.shares[drop].at)then drop=k end end
        if not drop then break end
        s.shares[drop]=nil
    end
    local g=s.guilds[key]
    if all==false and g then purge(g)end
    fire()
    return true
end
-- A sure officer sets the rule. false and "right" for everybody else.
function B.SetShareAll(flag)
    local role,certain=GV.Role()
    if role~="officer"or certain~=true or type(flag)~="boolean"then return false,"right"end
    local _,mine=GV.OwnID();local _,at=B.ShareAll()
    if not setRule(flag,math.max(A.Now(),at+1),mine)then return false,"state"end
    local copy={};for i,fn in ipairs(B.shareListeners)do copy[i]=fn end
    for _,fn in ipairs(copy)do pcall(fn)end
    return true
end
-- The rule of an overview from an officer: taken over when its time is newer (equal time: "only public" wins). Returns whether it changed.
function B.AdoptShare(all,at,by)
    if type(all)~="boolean"or not L.Int(at,0,4102444799)or at>A.Now()+300 then return false end
    local was,wasAt=B.ShareAll()
    if at<wasAt or at==wasAt and(all==was or all==true)then return false end
    return setRule(all,at,by)
end
-- fn() after this client changed the rule.
function B.OnShare(fn)if type(fn)=="function"then B.shareListeners[#B.shareListeners+1]=fn end;return fn end
local function newGuild(s,key)
    local g={name=GV.lastName,tabs={}};s.guilds[key]=g
    while count(s.guilds)>B.GUILD_MAX do
        local drop;for k,other in pairs(s.guilds)do if k~=key and(not drop or(other.at or 0)<(s.guilds[drop].at or 0))then drop=k end end
        if not drop then break end
        s.guilds[drop]=nil
    end
    return g
end
-- A reading of somebody else: replaces the tab when it is newer than the stored one. data = {name,icon,at,by,items} (already checked).
-- Returns "new", or "older" when the stored reading is as new or newer.
function B.Receive(index,data)
    local key=GV.GuildKey();local s=key and root()
    if not s or not L.Text(GV.lastName,64)or not L.Int(index,1,B.TAB_MAX)then return"rejected"end
    if data.pub~=true and not B.ShareAll()then return"rejected"end
    if not L.Int(data.at,1,4102444799)or A.Now()>0 and data.at>A.Now()+300 then return"rejected"end
    local g=s.guilds[key]
    local old=g and g.tabs[index]
    if old and old.at and not B.Newer(data.at,B.Sum(data),old.at,B.Sum(old))then return"older"end
    if not g then g=newGuild(s,key);g.at,g.by,g.count=data.at,data.by,index end
    local tab={name=data.name,items=data.items,at=data.at,by=data.by,own=false,seen=old~=nil and mine(old)}
    if data.pub==true or data.pub==false then tab.pub=data.pub end
    if iconOK(data.icon)then tab.icon=data.icon end
    g.tabs[index]=tab
    if index>g.count then g.count=index end
    if data.at>(g.at or 0)then g.at,g.by=data.at,data.by end
    fire()
    return"new"
end
-- The same contents were read later elsewhere: only the time of the reading moves.
-- The reader of the time is the one who tells it (by); this is no reading of this account any more (seen stays).
function B.Touch(index,at,by)
    local g=B.State();local tab=g and L.Int(index,1,B.TAB_MAX)and g.tabs[index]or nil
    if not tab or tab.hidden or not tab.at or not L.Int(at,1,4102444799)or at<=tab.at or A.Now()>0 and at>A.Now()+300 then return false end
    tab.at=at
    if L.Text(by,113)then tab.by=by;tab.own=false end
    if at>(g.at or 0)then g.at=at end
    fire()
    return true
end
-- The number of tabs as an overview says it: it only grows, no tab goes because of it.
function B.SetCount(n)
    local g=B.State();if not g or not L.Int(n,0,B.TAB_MAX)or n<=g.count then return false end
    g.count=n;fire()
    return true
end
-- An overview says an officer withholds the tab since the reading at: a reading of somebody else that is older goes (an own one stays).
function B.DropOlder(index,at)
    local g=B.State();local tab=g and L.Int(index,1,B.TAB_MAX)and g.tabs[index]or nil
    if not tab or tab.hidden or mine(tab)or not tab.at or tab.at>=at then return false end
    g.tabs[index]=nil;fire()
    return true
end
-- The reader of the newest reading when it is not this character; else nil.
function B.Reader()
    local g=B.State();if not g or not L.Text(g.by,113)then return nil end
    local _,me=GV.OwnID()
    return g.by~=me and g.by or nil
end
-- fn(list) after an own reading changed the contents of tabs (list = their indexes).
function B.OnTabs(fn)if type(fn)=="function"then B.tabListeners[#B.tabListeners+1]=fn end;return fn end

-- Reading --------------------------------------------------------------------------------------------------------------------------
local function tabInfo(index)
    local name,icon,viewable=A.Call(GetGuildBankTabInfo,index)
    return L.Text(name,64)and name or"",iconOK(icon)and icon or nil,viewable
end
local function slots()
    local n=MAX_GUILDBANK_SLOTS_PER_TAB
    return L.Int(n,1,B.SLOT_MAX)and n or 98
end
-- Items of one tab as {[itemID]=count}; nil when a slot could not be read (then the tab is not a reading).
local function readTab(index)
    local items={}
    for slot=1,slots()do
        local link=A.Call(GetGuildBankItemLink,index,slot)
        if type(link)=="string"then
            local id=tonumber(link:match("|Hitem:(%d+)"))
            local _,qty=A.Call(GetGuildBankItemInfo,index,slot)
            if not L.Int(id,1,GV.ITEM_MAX)or not L.Int(qty,1,B.COUNT_MAX)then return nil end
            items[id]=math.min(B.COUNT_MAX,(items[id]or 0)+qty)
        end
    end
    return items
end
local function same(a,b)
    if(a==nil)~=(b==nil)then return false end
    if not a then return true end
    if a.name~=b.name or a.icon~=b.icon or(a.hidden==true)~=(b.hidden==true)then return false end
    for id,qty in pairs(a.items)do if b.items[id]~=qty then return false end end
    for id in pairs(b.items)do if a.items[id]==nil then return false end end
    return true
end
-- Which tabs every rank may view: {[index]=true/false}, nil values unknown. Outside combat and while the guild control window of the game is
-- closed (selecting a rank would disturb it). Rank 1 (guild master) may view everything and is skipped; the selected rank is put back. The
-- answer counts only when the game really switched the rank every time and the own rank gives the same "may view" as the tab list; else
-- (or when a function is missing or answers nothing clear) every tab is unknown and so counts as not public.
local function publicTabs(n)
    if A.Call(InCombatLockdown)==true then return nil end
    local ui=type(GuildControlUI)=="table"and GuildControlUI or nil
    if ui and A.Call(ui.IsShown,ui)==true then return nil end
    if type(GuildControlGetNumRanks)~="function"or type(GuildControlSetRank)~="function"or type(GuildControlGetRank)~="function"
        or type(GetGuildBankTabPermissions)~="function"then return{}end
    local ranks=A.Call(GuildControlGetNumRanks)
    local keep=A.Call(GuildControlGetRank)
    if not L.Int(ranks,2,20)or not L.Int(keep,1,20)then return{}end
    local GS=Z.GuildStatus;local rankIndex
    if GS and GS.OfficerState then local _,r=GS.OfficerState((GV.OwnID()));rankIndex=r end
    local own=L.Int(rankIndex,0,19)and rankIndex+1 or nil
    local out,bad={},{}
    for index=1,n do out[index]=true end
    local reliable=true
    for rank=2,ranks do
        A.Call(GuildControlSetRank,rank)
        if A.Call(GuildControlGetRank)~=rank then reliable=false;break end
        for index=1,n do
            local view=A.Call(GetGuildBankTabPermissions,index)
            if view==false then out[index]=false elseif view~=true then bad[index]=true end
            if rank==own then
                local _,_,viewable=tabInfo(index)
                if type(viewable)=="boolean"and view~=viewable then reliable=false end
            end
        end
        if not reliable then break end
    end
    A.Call(GuildControlSetRank,keep)
    if not reliable then return{}end
    for index in pairs(bad)do if out[index]~=false then out[index]=nil end end
    return out
end
-- Takes what the game holds right now for every tab whose query has settled. Returns whether the stored stock changed.
function B.Read(clock)
    if not B.open or not B.Available()then return false end
    local key=GV.GuildKey();local s=key and root();if not s or not L.Text(GV.lastName,64)then return false end
    local n=A.Call(GetNumGuildBankTabs);if not L.Int(n,0,B.TAB_MAX)then return false end
    local now=A.Now();if now<=0 then return false end
    local g=s.guilds[key]
    local changed,took=false,false
    local tabs,grown={},{}
    local oldCount=g and g.count or 0
    local _,by=GV.OwnID();by=L.Text(by,113)and by or""
    if not B.pubDone then
        local map=publicTabs(n)
        if map then B.pubMap,B.pubDone=map,true end
    end
    for index=1,n do
        local name,icon,viewable=tabInfo(index)
        local old=g and g.tabs[index]or nil
        local tab=old
        if viewable==false then
            if not(old and old.at)then tab={name=name,icon=icon,hidden=true,items={}}end
            took=true
        elseif viewable==true and B.asked[index]and clock-B.asked[index]>=B.SETTLE then
            local items=readTab(index)
            local answered=B.eventAt~=nil and(B.eventAt>=B.asked[index]or clock-B.asked[index]>=B.SETTLE_EMPTY)
            if items and(answered or next(items)~=nil)then
                -- a reading of somebody else that is dated later stays
                if not(old and old.at and old.at>now)then
                    tab={name=name,icon=icon,at=now,by=by,own=true,seen=true,items=items}
                    if B.pubDone then tab.pub=B.pubMap[index]elseif old and old.own then tab.pub=old.pub end
                end
                took=true
            end
        end
        -- a tab counts as changed for the sharing when its contents change or it turns public; a new reader alone is no change
        if not same(old,tab)then
            changed=true
            if tab and not tab.hidden then grown[#grown+1]=index end
        elseif old and tab~=old and(old.by~=tab.by or old.pub~=tab.pub)then
            changed=true
            if not tab.hidden and old.pub~=true and tab.pub==true then grown[#grown+1]=index end
        end
        tabs[index]=tab
    end
    -- tabs above the number of the game (readings that came in) stay, and the number never falls below them
    local top=n
    for index=n+1,math.max(oldCount,B.TAB_MAX)do
        if g and g.tabs[index]then tabs[index]=g.tabs[index];top=index end
    end
    top=math.max(top,oldCount)
    if not took then return false end
    if not g then
        g=newGuild(s,key);changed=true
    end
    if g.count~=top then changed=true end
    g.name,g.at,g.by,g.count,g.tabs=GV.lastName,now,by,top,tabs
    if changed then fire()end
    if#grown>0 then
        local copy={};for i,fn in ipairs(B.tabListeners)do copy[i]=fn end
        for _,fn in ipairs(copy)do pcall(fn,grown)end
    end
    return changed
end
-- Viewable tabs that were not asked for yet go into the queue. The game may know its tabs only a moment after the opening.
local function plan()
    local queued={};for _,index in ipairs(B.queue)do queued[index]=true end
    local n=A.Call(GetNumGuildBankTabs)
    for index=1,L.Int(n,0,B.TAB_MAX)and n or 0 do
        local _,_,viewable=tabInfo(index)
        if viewable==true and not B.asked[index]and not queued[index]then B.queue[#B.queue+1]=index end
    end
end
-- The guild bank was opened: every viewable tab is asked for once, one after the other.
function B.Opened(clock)
    if not B.Available()or not GV.GuildKey()then return end
    clock=type(clock)=="number"and clock or A.Clock()
    B.open,B.asked,B.queue,B.nextQuery,B.readAt,B.lateAt,B.eventAt,B.nextPlan=true,{},{},clock,nil,nil,nil,clock+B.PLAN_GAP
    B.pubDone,B.pubMap=nil,nil
    plan()
    if B.frame then B.frame:Show()end
    fire()
end
function B.Closed()
    if not B.open then return end
    B.open,B.queue,B.readAt,B.lateAt=false,{},nil,nil
    if B.frame then B.frame:Hide()end
    fire()
end
-- The game reported new contents of a tab.
function B.Changed(clock)
    if not B.open then return end
    clock=type(clock)=="number"and clock or A.Clock()
    B.eventAt=clock
    plan()
    local at=clock+B.READ_DELAY
    if not B.readAt or at>B.readAt then B.readAt=at end
end
function B.Tick(clock)
    if not B.open then return end
    -- The window is gone without its closing event.
    local shown=type(GuildBankFrame)=="table"and A.Call(GuildBankFrame.IsShown,GuildBankFrame)
    if shown==false and B.sawWindow then B.Closed();return end
    if shown==true then B.sawWindow=true end
    if clock>=(B.nextPlan or 0)then B.nextPlan=clock+B.PLAN_GAP;plan()end
    if B.queue[1]and clock>=B.nextQuery then
        local index=table.remove(B.queue,1)
        A.Call(QueryGuildBankTab,index)
        B.asked[index]=clock;B.nextQuery=clock+B.QUERY_GAP
        local at=clock+B.SETTLE
        if not B.readAt or at>B.readAt then B.readAt=at end
        B.lateAt=clock+B.SETTLE_EMPTY
    end
    if B.readAt and clock>=B.readAt and not B.queue[1]then B.readAt=nil;B.Read(clock)end
    if B.lateAt and clock>=B.lateAt and not B.queue[1]then B.lateAt=nil;B.Read(clock)end
end
function B.Initialize()
    B.cleaned=nil;B.open,B.asked,B.queue,B.readAt,B.sawWindow,B.eventAt=false,{},{},nil,nil,nil
    B.pubDone,B.pubMap=nil,nil
    root()
    if B.frame then B.frame:Hide()end
end
B.asked,B.queue={},{}

if type(CreateFrame)=="function"then
    local banker=type(Enum)=="table"and type(Enum.PlayerInteractionType)=="table"and Enum.PlayerInteractionType.GuildBanker or nil
    local events=CreateFrame("Frame");B.events=events
    for _,event in ipairs({"GUILDBANKFRAME_OPENED","GUILDBANKFRAME_CLOSED","GUILDBANKBAGSLOTS_CHANGED","GUILDBANK_UPDATE_TABS","PLAYER_INTERACTION_MANAGER_FRAME_SHOW","PLAYER_INTERACTION_MANAGER_FRAME_HIDE"})do pcall(events.RegisterEvent,events,event)end
    events:SetScript("OnEvent",function(_,event,kind)
        if not Z.db then return end
        if event=="GUILDBANKFRAME_OPENED"or(event=="PLAYER_INTERACTION_MANAGER_FRAME_SHOW"and banker~=nil and kind==banker)then
            if not B.open then B.sawWindow=nil;A.Guard("GuildVault: bank opened",B.Opened)end
        elseif event=="GUILDBANKFRAME_CLOSED"or(event=="PLAYER_INTERACTION_MANAGER_FRAME_HIDE"and banker~=nil and kind==banker)then
            A.Guard("GuildVault: bank closed",B.Closed)
        elseif event=="GUILDBANKBAGSLOTS_CHANGED"or event=="GUILDBANK_UPDATE_TABS"then A.Guard("GuildVault: bank changed",B.Changed)end
    end)
    -- Runs only while the bank is open.
    local frame=CreateFrame("Frame");B.frame=frame;frame:Hide()
    frame:SetScript("OnUpdate",function()A.Guard("GuildVault: bank tick",B.Tick,A.Clock())end)
end
return B

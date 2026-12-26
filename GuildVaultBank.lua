-- Guild vault, stock of the guild bank (plan: _dev/addons/ZenialCommunity/GUILD-VAULT-PLAN.md section 10).
-- While the guild bank of the game is open, the tabs this character may view are read. The last reading is kept per guild in
-- ZenialCommunityDB.guildBank (at most 3 guilds) and is never sent anywhere. Reads only: nothing is withdrawn, deposited or moved,
-- and the frames of the game are not touched.
--  * A tab counts as read once its own query is SETTLE seconds old. An empty tab is a reading only when the game reported
--    contents after that query, or SETTLE_EMPTY seconds later if the game reported anything during the visit; without an
--    answer the last reading stays.
--  * A tab the character may not view is kept as hidden, without items, unless another character of the account has read it:
--    then that reading stays. A missing item in a hidden or unread tab is not a zero (B.Stock).
local Z,L,A=ZenialCommunity,ZenialCommunity.Logic,ZenialCommunity.Adapter
local GV=Z.GuildVault
if type(GV)~="table"then return end
local B={VERSION=1,GUILD_MAX=3,TAB_MAX=12,SLOT_MAX=196,KINDS_MAX=200,COUNT_MAX=10000000,QUERY_GAP=.35,SETTLE=1.5,SETTLE_EMPTY=4,READ_DELAY=.4,PLAN_GAP=1,listeners={},rev=0}
GV.Bank=B

local function count(t)local n=0;for _ in pairs(t or{})do n=n+1 end;return n end
local function iconOK(v)return type(v)=="number"and v==v and v>=0 and v<2147483647 or L.Text(v,120)==true end
local function cleanTab(raw)
    if type(raw)~="table"then return nil end
    local tab={name=L.Text(raw.name,64)and raw.name or"",items={}}
    if iconOK(raw.icon)then tab.icon=raw.icon end
    if raw.hidden==true then tab.hidden=true;return tab end
    if not L.Int(raw.at,1,4102444799)then return nil end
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
    for index=1,g.count do g.tabs[index]=cleanTab(raw.tabs[index])end
    return g
end
local function root()
    if Z.offlineOnly then return nil end
    local base=ZenialCommunityDB;if type(base)~="table"then return nil end
    local s=base.guildBank
    if B.cleaned~=s or type(s)~="table"then
        local fresh={version=B.VERSION,guilds={}}
        if type(s)=="table"and s.version==B.VERSION and type(s.guilds)=="table"then
            local list={}
            for key,raw in pairs(s.guilds)do
                local g=type(key)=="string"and#key<=160 and cleanGuild(raw)
                if g then list[#list+1]={key=key,g=g}end
            end
            table.sort(list,function(x,y)if x.g.at~=y.g.at then return x.g.at>y.g.at end;return x.key<y.key end)
            for i=1,math.min(#list,B.GUILD_MAX)do fresh.guilds[list[i].key]=list[i].g end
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
        if tab then out[#out+1]={index=index,name=tab.name,icon=tab.icon,hidden=tab.hidden==true,at=tab.at,kinds=count(tab.items)}end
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
-- Takes what the game holds right now for every tab whose query has settled. Returns whether the stored stock changed.
function B.Read(clock)
    if not B.open or not B.Available()then return false end
    local key=GV.GuildKey();local s=key and root();if not s or not L.Text(GV.lastName,64)then return false end
    local n=A.Call(GetNumGuildBankTabs);if not L.Int(n,0,B.TAB_MAX)then return false end
    local now=A.Now();if now<=0 then return false end
    local g=s.guilds[key]
    local changed,took=false,false
    local tabs={}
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
            if items and(answered or next(items)~=nil)then tab={name=name,icon=icon,at=now,items=items};took=true end
        end
        if not same(old,tab)then changed=true end
        tabs[index]=tab
    end
    if not took then return false end
    if not g then
        g={name=GV.lastName,tabs={}};s.guilds[key]=g;changed=true
        while count(s.guilds)>B.GUILD_MAX do
            local drop;for k,other in pairs(s.guilds)do if k~=key and(not drop or(other.at or 0)<(s.guilds[drop].at or 0))then drop=k end end
            if not drop then break end
            s.guilds[drop]=nil
        end
    end
    if g.count~=n then changed=true end
    local _,by=GV.OwnID()
    g.name,g.at,g.by,g.count,g.tabs=GV.lastName,now,L.Text(by,113)and by or"",n,tabs
    if changed then fire()end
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

-- Realm ticker (REALM-TICKER-DESIGN.md): own epic finds and the maximum level as short-lived public mesh records.
-- Nothing is saved, no Events/Companion topic. The only time source is K.Tick in the 0.25 s step of Main.lua.
local Z,L,A=ZenialCommunity,ZenialCommunity.Logic,ZenialCommunity.Adapter
local K={QUALITY_MIN=4,OWN_MAX=4,OWN_WINDOW=300,SAME_ITEM_GAP=10,GRATS_OWN_MAX=8,
    QUEUE_MAX=8,ENTRY_MAX_AGE=300,ITEM_WAIT=10,SHOW_GAP=12,SEEN_MAX=64,OWN_KEEP=8,
    GRATS_BATCH=8,GRATS_GAP=30,GRATS_NAMES=50,GRATS_FROM_MAX=200}
Z.RealmTicker=K

function K.Initialize()
    K.serial=0;K.own={};K.queue={};K.seen={};K.seenOrder={};K.recent={};K.shown={};K.active=false;K.nextShow=0
end
K.Initialize()

-- Wire fields. Numbers travel as plain digits; the id stays a string.
local function session(v)return L.Text(v,32)and v:match("^%d+%.%d+%.%d+$")and v or nil end
local function whole(v,min,max)v=type(v)=="string"and#v<=10 and v:match("^%d+$")and tonumber(v);return L.Int(v,min,max)and v or nil end
local function stamp(v)local at=whole(v,1,4102444800);local now=A.Now();return at and at<=now+120 and now-at<=300 and at or nil end
local function eventID(v)return type(v)=="string"and v:match("^%d%d?%d?%d?%d?%d?$")and whole(v,1,999999)and v or nil end

-- TE: session, at, event number, type (L find / M maximum level), value (item ID or level), place (W open world / I instance), map ID, class.
function K.PackEvent(e)return Z.Network3.Pack({e.session,e.at,e.id,e.type,e.value,e.ctx,e.mapID or 0,e.classFile or""})end
-- TG: session, at, finder, finder's session, event number.
function K.PackGrats(g)return Z.Network3.Pack({g.session,g.at,g.target,g.targetSession,g.id})end
function K.Decode(kind,wire)
    local f=Z.Network3 and Z.Network3.Unpack(wire);if not f then return nil end
    if kind=="TE"then
        if#f~=8 then return nil end
        local s,at,id,t,ctx,classFile=session(f[1]),stamp(f[2]),eventID(f[3]),f[4],f[6],f[8]
        if not s or not at or not id or(t~="L"and t~="M")or(ctx~="W"and ctx~="I")then return nil end
        local value,mapID=whole(f[5],1,t=="L"and 10000000 or 100),whole(f[7],0,1000000)
        if not value or not mapID or not(classFile==""or#classFile<=16 and classFile:match("^[A-Z_]+$"))then return nil end
        return{session=s,at=at,id=id,type=t,value=value,ctx=ctx,mapID=mapID,classFile=classFile}
    elseif kind=="TG"then
        if#f~=5 then return nil end
        local s,at,target,targetSession,id=session(f[1]),stamp(f[2]),f[3],session(f[4]),eventID(f[5])
        if not s or not at or not id or not targetSession or not L.Text(target,49)or not L.Identity(target)or not target:find(" ",1,true)then return nil end
        return{session=s,at=at,target=target,targetSession=targetSession,id=id}
    end
end
function K.Token(kind,wire)
    local e=K.Decode(kind,wire);if not e then return"?"end
    if kind=="TE"then return e.id end
    return L.Identity(e.target)..":"..e.id
end

-- TE/TG from the public mesh only: the record must be the statement of the validated mesh origin about its own
-- session and time (like the guild name, Network3 receiveGuild). Accepted records never mark the window dirty.
function K.Receive(sender,kind,wire,context)
    local data=K.Decode(kind,wire)
    if not context or not data or context.session~=data.session or context.at~=data.at or L.Identity(context.origin)~=L.Identity(sender)then return false end
    K.inbox=K.inbox or{};K.inbox[#K.inbox+1]={kind=kind,sender=sender,data=data}
    while#K.inbox>K.QUEUE_MAX do table.remove(K.inbox,1)end
    return true,false
end

-- Same gate as the public profile; the player's own switch comes last.
function K.Sharing()
    local db=Z.db
    return db and db.consent and db.autoDiscovery and db.visible and(Z.ui and Z.ui.tickerShare)~=false and true or false
end
-- The one place that sends ticker records.
local function send(kind,wire,priority)return Z.Network3 and Z.Network3.QueuePublic(kind,wire,priority)end
function K.Report(kind,value,link)
    if not K.Sharing()then return false,"off"end
    local clock=A.Clock();local recent=0
    for _,o in ipairs(K.own)do if clock-o.clock<K.OWN_WINDOW then recent=recent+1 end end
    if recent>=K.OWN_MAX then return false,"limit"end
    for _,o in ipairs(K.own)do if o.type==kind and o.value==value and clock-o.clock<K.SAME_ITEM_GAP then return false,"duplicate"end end
    if not session(Z.session)then return false,"network"end
    local id,now=tostring(K.serial+1),A.Now()
    local wire=K.PackEvent({session=Z.session,at=now,id=id,type=kind,value=value,ctx=A.OpenWorld()and"W"or"I",mapID=A.CurrentMapID(),classFile=Z.me and Z.me.classFile or""})
    if not send("TE",wire,5)then return false,"network"end
    K.serial=K.serial+1
    table.insert(K.own,1,{id=id,type=kind,value=value,link=link,at=now,clock=clock,count=0,names={},from={},fromCount=0})
    for i=#K.own,K.OWN_KEEP+1,-1 do K.own[i]=nil end
    return true
end

-- CHAT_MSG_LOOT. Cheap rejection first (link, ID, quality); only an epic line is matched against the client's own
-- format strings for the player's loot. Quest rewards, purchases, crafting and trades use other format strings.
function K.OnLoot(message)
    if not K.Sharing()then return end
    if not A.Safe(message)or type(message)~="string"then return end
    local id=tonumber(message:match("|Hitem:(%d+)"));if not L.Int(id,1,10000000)then return end
    local quality=A.Call(C_Item and C_Item.GetItemQualityByID,id);local _,link
    if not L.Int(quality,0,20)then _,link,quality=A.Call(C_Item and C_Item.GetItemInfo or GetItemInfo,id)end
    if not L.Int(quality,K.QUALITY_MIN,20)then return end
    if not(A.MatchFormat(_G.LOOT_ITEM_SELF_MULTIPLE,message)or A.MatchFormat(_G.LOOT_ITEM_SELF,message))then return end
    if not link then _,link=A.Call(C_Item and C_Item.GetItemInfo or GetItemInfo,id)end
    return K.Report("L",id,type(link)=="string"and link or nil)
end
-- PLAYER_LEVEL_UP: only the maximum level of the client is reported.
function K.OnLevel(level)
    local max=A.Call(GetMaxPlayerLevel)
    if A.Safe(level)and L.Int(level,1,100)and L.Int(max,1,100)and level==max then return K.Report("M",level)end
    return false
end
-- Idle without pending work: no clock, no API call.
function K.Tick()
    if not K.active then return end
end

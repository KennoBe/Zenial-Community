-- Guild help: who in the own guild needs help right now. Open group and quest requests come from Z.ActivityBoard; new here
-- are requests for a crafter (the guild is asked, a member who can make the item offers it) and shared wishes
-- (Z.WishTracker) that the guild sees per instance as "wants loot". Help that was given is confirmed by the one who got it
-- and counts for the weekly goal "Help" of GuildProgress.lua. No interface here (GuildHelpUI.lua draws it).
-- Every client sends ONLY its own state, nothing is passed on. What a member sent counts only while the guild list says
-- the member is online. Kept per guild in ZenialCommunityDB.guildHelp (own requests, the members met in a group, the
-- confirmations that wait, what was counted); what others sent lives in memory only and is asked for again after a login.
-- Exchange: hidden addon prefix on the GUILD channel, only while the profile is visible and the membership is confirmed
-- (GuildActivity.CanShare). Messages (version 1), at most 240 bytes, only IDs and numbers, no free text:
--   1Q|                                       asks for the states once after the login
--   1C|rev|id:item:recipe:qty:expires;...     the own open requests for a crafter (at most 3, 24 h), empty = none
--   1W|rev|part/parts|instance:item,item;...  the own shared wishes (at most 60 items); only a complete rev replaces
--   1A|name of the seeker|id                  "I make this", from the helper to the seeker, others ignore it
--   1K|name of the helper|nonce|kind          the seeker confirms help (G group, Q quest)
--   1L|name of the seeker|nonce               the helper's receipt
local Z,L,A=ZenialCommunity,ZenialCommunity.Logic,ZenialCommunity.Adapter
local H={PREFIX="ZENIALGH1",GUILD_MAX=3,CHAR_MAX=12,SEND_GAP=2,HOURLY_MAX=200,MESSAGE_BYTES=240,SENDER_WINDOW=600,SENDER_MAX=250,SENDERS_KEEP=200,
    HELLO_MIN=20,HELLO_MAX=60,REPLY_MIN=3,REPLY_MAX=40,REPLY_GAP=300,CRAFT_MAX=3,CRAFT_TTL=86400,QTY_MAX=20,WISH_MAX=60,PARTS_MAX=8,OFFERS_MAX=8,
    PEERS_KEEP=500,MET_TTL=21600,MET_MAX=40,MET_SHOW=10,CONFIRM_TTL=86400,CONFIRM_GAP=60,PENDING_MAX=10,NONCE_KEEP=200,NONCE_TTL=2592000,
    GROUP_GAP=5,SEEK_GRACE=120,PURGE=300,QUEUE_MAX=24,EPOCH_MIN=1767225600,UI_GAP=1,CHECK_GAP=5}
Z.GuildHelp=H
H.rev=0
H.stats={sent=0,received=0,rejected=0}
function H.Random(min,max)return min+(max-min)*math.random()end
-- Everything that belongs to the guild of the moment and lives in memory only.
function H.Reset()
    H.peers,H.queue,H.senders,H.offered={},{},{},{};H.wishRetryAt=nil
    H.joined,H.helloAt,H.helloSent,H.replyAt,H.lastReply,H.nextSend,H.sentAt=nil,nil,false,nil,-10000,0,{}
    H.nextPurge,H.nextCheck,H.nextGroup,H.groupDirty,H.uiDirty,H.uiAt,H.wishSig,H.wishSent=0,0,0,true,false,0,nil,nil
    H.pendingCards={}
end
H.Reset()

local function fullName(v)return L.Text(v,49)and L.Identity(v)and v:find(" ",1,true)and not v:find("[,;:|]")and true or false end
local function whole(v,min,max)
    if type(v)~="string"or#v>10 or not v:match("^%d+$")then return nil end
    v=tonumber(v);return L.Int(v,min,max)and v or nil
end
local function ownID()return(L.Identity(Z.me and Z.me.target))end
local function ownName()return Z.me and Z.me.target end
local function today()return math.floor(A.Now()/86400)end
local function changed()
    H.rev=H.rev+1;H.uiDirty=true
end

-- Store --------------------------------------------------------------------------------------------------------------
local function cleanOffers(raw)
    local out,seen={},{}
    if type(raw)=="table"then for _,o in ipairs(raw)do
        if type(o)=="table"and L.Text(o.id,64)and fullName(o.name)and L.Identity(o.name)==o.id and not seen[o.id]and L.Int(o.at,H.EPOCH_MIN,4102444800)and#out<H.OFFERS_MAX then
            seen[o.id]=true;out[#out+1]={id=o.id,name=o.name,at=o.at}
        end
    end end
    return out
end
local function cleanChar(raw,now)
    local c={seen=L.Int(raw.seen,1,4102444800)and raw.seen or now,nextId=L.Int(raw.nextId,1,1000000000)and raw.nextId or 1,
        craftRev=L.Int(raw.craftRev,0,4102444800)and raw.craftRev or 0,wishRev=L.Int(raw.wishRev,0,4102444800)and raw.wishRev or 0,crafts={},met={},pend={},nonces={},daily={},seek={}}
    if type(raw.seek)=="table"then for _,kind in ipairs({"G","Q"})do if L.Int(raw.seek[kind],H.EPOCH_MIN,4102444800)then c.seek[kind]=raw.seek[kind]end end end
    if type(raw.crafts)=="table"then for _,e in ipairs(raw.crafts)do
        if type(e)=="table"and#c.crafts<H.CRAFT_MAX and L.Int(e.id,1,1000000000)and L.Int(e.item,1,10000000)and L.Int(e.recipe,0,10000000)and L.Int(e.qty,1,H.QTY_MAX)
            and L.Int(e.at,H.EPOCH_MIN,4102444800)and L.Int(e.expires,H.EPOCH_MIN,4102444800)then
            c.crafts[#c.crafts+1]={id=e.id,item=e.item,recipe=e.recipe,qty=e.qty,at=e.at,expires=math.min(e.expires,e.at+H.CRAFT_TTL),offers=cleanOffers(e.offers)}
        end
    end end
    if type(raw.met)=="table"then
        local n=0;for id,m in pairs(raw.met)do
            if n<H.MET_MAX and type(id)=="string"and#id<=64 and type(m)=="table"and fullName(m.name)and L.Identity(m.name)==id and L.Int(m.at,H.EPOCH_MIN,4102444800)then
                local row={name=m.name,at=m.at,seek={},asked={}}
                if type(m.seek)=="table"then for _,kind in ipairs({"G","Q"})do if m.seek[kind]==true then row.seek[kind]=true end end end
                if type(m.asked)=="table"then for _,kind in ipairs({"G","Q"})do if L.Int(m.asked[kind],H.EPOCH_MIN,4102444800)then row.asked[kind]=m.asked[kind]end end end
                c.met[id]=row;n=n+1
            end
        end
    end
    if type(raw.pend)=="table"then
        local n=0;for nonce,p in pairs(raw.pend)do
            if n<H.PENDING_MAX and type(nonce)=="string"and nonce:match("^%d+$")and#nonce<=10 and type(p)=="table"and fullName(p.name)and L.Identity(p.name)==p.id
                and(p.kind=="G"or p.kind=="Q")and L.Int(p.at,H.EPOCH_MIN,4102444800)then
                c.pend[nonce]={id=p.id,name=p.name,kind=p.kind,at=p.at,last=0};n=n+1
            end
        end
    end
    if type(raw.nonces)=="table"then
        local n=0;for key,at in pairs(raw.nonces)do
            if n<H.NONCE_KEEP and type(key)=="string"and#key<=80 and L.Int(at,H.EPOCH_MIN,4102444800)then c.nonces[key]=at;n=n+1 end
        end
    end
    if type(raw.daily)=="table"then
        local n=0;for id,day in pairs(raw.daily)do
            if n<H.NONCE_KEEP and type(id)=="string"and#id<=64 and L.Int(day,1,60000)then c.daily[id]=day;n=n+1 end
        end
    end
    return c
end
local function cleanGuild(raw,now)
    local g={name=raw.name,seen=L.Int(raw.seen,1,4102444800)and raw.seen or now,chars={}}
    if type(raw.chars)=="table"then
        local n=0;for key,c in pairs(raw.chars)do
            if n<H.CHAR_MAX and type(key)=="string"and#key<=160 and type(c)=="table"then g.chars[key]=cleanChar(c,now);n=n+1 end
        end
    end
    return g
end
local function store()
    if Z.offlineOnly then return nil end
    local root=ZenialCommunityDB;if type(root)~="table"then return nil end
    local s=root.guildHelp
    if H.cleaned~=s or type(s)~="table"then
        local now,fresh=A.Now(),{version=1,guilds={},wish={}}
        if type(s)=="table"and s.version==1 then
            if type(s.guilds)=="table"then
                local count=0
                for key,raw in pairs(s.guilds)do
                    if count<H.GUILD_MAX and type(key)=="string"and#key<=160 and type(raw)=="table"and L.Text(raw.name,64)then fresh.guilds[key]=cleanGuild(raw,now);count=count+1 end
                end
            end
            if type(s.wish)=="table"then
                -- At most CHAR_MAX*4 entries; when space runs out the true ones (the default) go first, the false ones stay.
                local count,max=0,H.CHAR_MAX*4
                for _,keep in ipairs({false,true})do
                    for key,on in pairs(s.wish)do
                        if on==keep and count<max and type(key)=="string"and#key<=160 then fresh.wish[key]=on;count=count+1 end
                    end
                end
            end
        end
        root.guildHelp=fresh;H.cleaned=fresh;s=fresh
    end
    return s
end
function H.Guild(create)
    local S,G=Z.Social,Z.GuildActivity;local name=S and S.GuildName and S.GuildName()
    if type(name)~="string"or not L.Text(name,64)or not G then return nil end
    local key=G.GuildKey(name);local s=key and store();if not s then return nil end
    local g=s.guilds[key]
    if not g then
        if not create then return nil end
        g={name=name,seen=A.Now(),chars={}};s.guilds[key]=g
        local count=0;for _ in pairs(s.guilds)do count=count+1 end
        while count>H.GUILD_MAX do
            local drop;for k,other in pairs(s.guilds)do if k~=key and(not drop or other.seen<s.guilds[drop].seen)then drop=k end end
            if not drop then break end
            s.guilds[drop]=nil;count=count-1
        end
    end
    g.seen=A.Now()
    if H.guildKey~=key then
        -- Another guild: everything that waits belongs to the former one.
        local first=H.guildKey==nil;H.guildKey=key
        if not first then H.Reset()end
        H.rev=H.rev+1
    end
    return g,key
end
-- The record of the logged-in character in the guild of the moment.
function H.Char(create)
    local g=H.Guild(create);local key=Z.storageKey;if not g or type(key)~="string"then return nil end
    local c=g.chars[key]
    if not c then
        if not create then return nil end
        c=cleanChar({},A.Now());c.seen=A.Now();g.chars[key]=c
        local count=0;for _ in pairs(g.chars)do count=count+1 end
        while count>H.CHAR_MAX do
            local drop;for k,other in pairs(g.chars)do if k~=key and(not drop or other.seen<g.chars[drop].seen)then drop=k end end
            if not drop then break end
            g.chars[drop]=nil;count=count-1
        end
    end
    c.seen=A.Now()
    return c,g
end
local function nextRev(prev)return math.max((prev or 0)+1,A.Now())end

-- The guild list ----------------------------------------------------------------------------------------------------
-- Members by identity {name,online}; nil while the list is not loaded.
local mapRev,mapData,mapComplete
local function memberMap()
    local S=Z.Social;local info=S and S.GuildMembers and S.GuildMembers()
    if not(info and info.loaded)then return nil end
    if mapRev~=info.revision or not mapData then
        mapData,mapRev,mapComplete={},info.revision,info.complete==true
        for _,m in ipairs(info.members)do if m.id then mapData[m.id]={name=m.name,online=m.online==true,level=m.level}else mapComplete=false end end
    end
    return mapData
end
H.Members=memberMap
local function online(id)local map=memberMap();local m=map and map[id];return m~=nil and m.online==true end

-- Own recipes -------------------------------------------------------------------------------------------------------
-- Whether the own characters know the recipe: by item, else by recipe. Built again only when the craft data changed.
local mineKey,mineData
local function mine()
    local D=Z.CraftDirectory;if not D then return{items={},recipes={}}end
    local key=D.Revision()
    if mineKey==key and mineData then return mineData end
    local data={items={},recipes={}}
    for _,id in ipairs(D.ORDER)do
        for _,row in ipairs(D.Recipes(id,{mode="mine"}))do
            if row.itemID and row.itemID>0 then data.items[row.itemID]=row end
            data.recipes[row.id]=row
        end
    end
    mineKey,mineData=D.Revision(),data
    return data
end
function H.CanCraft(item,recipe)
    local data=mine()
    return(item>0 and data.items[item]or recipe>0 and data.recipes[recipe])~=nil
end

-- Own state ---------------------------------------------------------------------------------------------------------
-- Open requests of the own character: group or quest, as far as they are not run out.
local function openRequests()
    local db=Z.db;local now=A.Now();local out={G=false,Q=false}
    if db then
        local g=db.lfg and db.lfg[1];if g and L.ValidGroup(g,now)then out.G=true end
        if db.quest and L.ValidQuest(db.quest,now)then out.Q=true end
    end
    return out
end
-- The members of the own guild that are in the own group right now.
local function groupMembers()
    local out={};local map=memberMap();if not map then return out end
    local total=A.Call(GetNumGroupMembers);total=L.Int(total,0,40)and total or 0
    if total<2 then return out end
    local units={}
    if A.Call(IsInRaid)==true then for i=1,total do units[#units+1]="raid"..i end
    else for i=1,math.min(4,total-1)do units[#units+1]="party"..i end end
    local me=ownID()
    for _,unit in ipairs(units)do
        local id,name=A.UnitIdentity(unit)
        if id and id~=me and map[id]and fullName(name)then out[id]=name end
    end
    return out
end
-- Remembers the guild members of the own group for six hours (called after a group event, never per frame).
function H.ObserveGroup()
    local c=H.Char(true);if not c then return false end
    local now=A.Now();local open=openRequests()
    -- A search for a group ends when the group forms, so a request that just ended still counts for a short while.
    local seek={}
    for _,kind in ipairs({"G","Q"})do seek[kind]=open[kind]or now-(c.seek[kind]or 0)<=H.SEEK_GRACE end
    local list=groupMembers();local any=false
    for id,name in pairs(list)do
        local row=c.met[id]
        if not row then row={name=name,at=now,seek={},asked={}};c.met[id]=row end
        row.name,row.at=name,now
        for kind in pairs(seek)do if seek[kind]then row.seek[kind]=true end end
        any=true
    end
    local n=0;for id,row in pairs(c.met)do
        if now-row.at>H.MET_TTL then c.met[id]=nil else n=n+1 end
    end
    while n>H.MET_MAX do
        local drop;for id,row in pairs(c.met)do if not drop or row.at<c.met[drop].at then drop=id end end
        c.met[drop]=nil;n=n-1
    end
    if any then changed()end
    return any
end

-- Requests for a crafter -------------------------------------------------------------------------------------------
local function liveCrafts(c)
    local now,out=A.Now(),{}
    for _,e in ipairs(c.crafts)do if e.expires>now then out[#out+1]=e end end
    return out
end
local function craftText(c)
    local parts={}
    for _,e in ipairs(c.crafts)do parts[#parts+1]=e.id..":"..e.item..":"..e.recipe..":"..e.qty..":"..e.expires end
    return"1C|"..c.craftRev.."|"..table.concat(parts,";")
end
-- Items of the open wishes with an instance: {{inst,{item,...}},...} sorted, at most WISH_MAX items.
local function wishState()
    local W=Z.WishTracker;local out,byInst={},{}
    if not(W and W.Open and W.store)then return out end
    local total=0
    local entries=W.Open();table.sort(entries,function(a,b)return a.id<b.id end)
    for _,entry in ipairs(entries)do
        local seen={}
        for _,place in ipairs(entry.src or{})do
            local i=place.i
            if L.Int(i,1,1000000)and not seen[i]and total<H.WISH_MAX then
                seen[i]=true;total=total+1
                local list=byInst[i];if not list then list={};byInst[i]=list end
                list[#list+1]=entry.id
            end
        end
    end
    for inst,list in pairs(byInst)do table.sort(list);out[#out+1]={inst,list}end
    table.sort(out,function(a,b)return a[1]<b[1]end)
    return out
end
H.WishState=wishState
local function wishSignature(state)
    local parts={};for _,row in ipairs(state)do parts[#parts+1]=row[1]..":"..table.concat(row[2],",")end
    return table.concat(parts,";")
end
function H.WishesAvailable()
    local W=Z.WishTracker;return W~=nil and W.store~=nil and type(W.store.list)=="table"and#W.store.list>0
end
-- The saved choice of this character (on is the default), also while there is no wish list.
function H.WishChoice()
    local s=store();local key=Z.storageKey
    return s~=nil and type(key)=="string"and s.wish[key]~=false
end
function H.ShareWishes()
    local s=store();local key=Z.storageKey
    return s~=nil and type(key)=="string"and s.wish[key]~=false and H.WishesAvailable()
end
-- Texts of the wish message: parts packed up to the size limit.
local function wishTexts(rev,state)
    local budget=H.MESSAGE_BYTES-#("1W|"..rev.."|00/00|")
    local pieces={}
    for _,row in ipairs(state)do
        local items=row[2];local first=1
        while first<=#items do
            local text=row[1]..":"..items[first];local last=first
            while last<#items and#text+1+#tostring(items[last+1])<=budget do last=last+1;text=text..","..items[last]end
            pieces[#pieces+1]=text;first=last+1
        end
    end
    local parts,cur={},""
    for _,piece in ipairs(pieces)do
        if cur~=""and#cur+1+#piece>budget then parts[#parts+1]=cur;cur=piece
        else cur=cur==""and piece or cur..";"..piece end
    end
    if cur~=""or#parts==0 then parts[#parts+1]=cur end
    local out={};for index,body in ipairs(parts)do out[index]="1W|"..rev.."|"..index.."/"..#parts.."|"..body end
    return out
end

-- Sending -----------------------------------------------------------------------------------------------------------
local function enqueue(tag,text,delay,prefixTag)
    local q=H.queue
    for i=#q,1,-1 do
        local t=q[i].tag
        if t==tag or prefixTag and t:sub(1,#prefixTag)==prefixTag then table.remove(q,i)end
    end
    while#q>=H.QUEUE_MAX do table.remove(q,1)end
    q[#q+1]={tag=tag,text=text,due=A.Clock()+(delay or 0)}
end
local function queueCrafts(delay)
    local c=H.Char(false);if not c then return end
    enqueue("C",craftText(c),delay or H.Random(1,3))
end
local function queueWishes(delay,empty)
    local c=H.Char(true);if not c then return end
    local state=empty and{}or wishState()
    if c.wishRev<1 then c.wishRev=nextRev(c.wishRev)end -- never sent before: a first revision
    local texts=wishTexts(c.wishRev,state)
    for index=#H.queue,1,-1 do if H.queue[index].tag:sub(1,1)=="W"then table.remove(H.queue,index)end end
    for index,text in ipairs(texts)do enqueue("W"..index,text,(delay or H.Random(1,3))+(index-1)*H.SEND_GAP)end
    H.wishSent=wishSignature(state)
end
-- The wishes changed (or the switch was turned): a new revision and the new state to the guild.
local function wishesChanged(empty)
    local c=H.Char(true);if not c then return end
    c.wishRev=nextRev(c.wishRev);queueWishes(nil,empty)
end
function H.SetShareWishes(on)
    local s=store();local key=Z.storageKey;if not s or type(key)~="string"then return false end
    on=on==true
    if on and not H.WishesAvailable()then return false end
    if(s.wish[key]~=false)==on then return true end
    s.wish[key]=on
    if H.CanShare()then wishesChanged(not on)else local c=H.Char(true);if c then c.wishRev=nextRev(c.wishRev)end end
    if not on then H.wishSig=nil else H.wishSig=wishSignature(wishState())end
    changed();return true
end
function H.CanShare()local G=Z.GuildActivity;return G~=nil and G.CanShare()end
function H.RequestCraft(item,recipe,qty)
    if not(L.Int(item,1,10000000)and L.Int(recipe or 0,0,10000000)and L.Int(qty,1,H.QTY_MAX))then return nil,"Invalid request."end
    local c=H.Char(true);if not c then return nil,"You are not in a guild."end
    if not H.CanShare()then return nil,"Your profile is hidden, the guild would not see the request."end
    local live=liveCrafts(c)
    if#live>=H.CRAFT_MAX then return nil,"At most three open requests."end
    for _,e in ipairs(live)do if e.item==item then return nil,"This request is already open."end end
    local now=A.Now();local id=c.nextId;c.nextId=id+1
    c.crafts=live;c.crafts[#c.crafts+1]={id=id,item=item,recipe=recipe or 0,qty=qty,at=now,expires=now+H.CRAFT_TTL,offers={}}
    c.craftRev=nextRev(c.craftRev)
    if H.CanShare()then queueCrafts()end
    changed();return id
end
function H.CancelCraft(id)
    local c=H.Char(false);if not c then return false end
    for index,e in ipairs(c.crafts)do if e.id==id then
        table.remove(c.crafts,index);c.craftRev=nextRev(c.craftRev)
        if H.CanShare()then queueCrafts()end
        changed();return true
    end end
    return false
end
-- "I make this": the helper answers a request (never twice for the same request in a session).
function H.Offer(peerID,craftID)
    local peer=H.peers[peerID];if not peer or not online(peerID)or not H.CanShare()then return false end
    local craft;for _,e in ipairs(peer.crafts or{})do if e.id==craftID then craft=e end end
    if not craft or craft.expires<=A.Now()then return false end
    if not H.CanCraft(craft.item,craft.recipe)then return false end
    local key=peerID..":"..craftID;if H.offered[key]then return true end
    H.offered[key]=true
    enqueue("A:"..key,"1A|"..peer.name.."|"..craftID,0);changed();return true
end
function H.Offered(peerID,craftID)return H.offered[peerID..":"..craftID]==true end

-- Confirmed help ----------------------------------------------------------------------------------------------------
local function newNonce(c)
    for _=1,20 do
        local n=tostring(math.random(100000000,999999999))
        if not c.pend[n]then return n end
    end
end
-- Candidates the seeker may thank: members met in the group while a request of the kind was open.
function H.Candidates()
    local out={};local c=H.Char(false);if not c then return out end
    local now=A.Now();local map=memberMap()
    for id,m in pairs(c.met)do
        if now-m.at<=H.MET_TTL then
            for _,kind in ipairs({"G","Q"})do
                -- One question per member, also when a group and a quest were open.
                if m.seek[kind]and not next(m.asked)then out[#out+1]={id=id,name=m.name,kind=kind,at=m.at,online=map~=nil and map[id]~=nil and map[id].online};break end
            end
        end
    end
    table.sort(out,function(a,b)if a.at~=b.at then return a.at>b.at end;if a.id~=b.id then return a.id<b.id end;return a.kind<b.kind end)
    for i=#out,H.MET_SHOW+1,-1 do out[i]=nil end
    return out
end
function H.Confirm(id,kind)
    local c=H.Char(false);local m=c and c.met[id]
    if not m or(kind~="G"and kind~="Q")or next(m.asked)then return false end
    local n=0;for _ in pairs(c.pend)do n=n+1 end
    if n>=H.PENDING_MAX then return false end
    local nonce=newNonce(c);if not nonce then return false end
    c.pend[nonce]={id=id,name=m.name,kind=kind,at=A.Now(),last=0};m.asked[kind]=A.Now()
    changed();return true,nonce
end
-- Repeats the confirmations that wait, at most every CONFIRM_GAP seconds, while the helper is online; drops old ones.
local function resend(c,clock)
    local now=A.Now()
    for nonce,p in pairs(c.pend)do
        if now-p.at>H.CONFIRM_TTL then c.pend[nonce]=nil;changed()
        elseif clock-(p.last or 0)>=H.CONFIRM_GAP and online(p.id)then
            p.last=clock;enqueue("K:"..nonce,"1K|"..p.name.."|"..nonce.."|"..p.kind,0)
        end
    end
end
-- The helper's side: what a confirmation counts.
local function help(c,seekerID,seekerName,nonce)
    local key=seekerID.."|"..nonce
    local fresh=c.nonces[key]==nil
    if fresh then
        c.nonces[key]=A.Now()
        local n=0;for _ in pairs(c.nonces)do n=n+1 end
        while n>H.NONCE_KEEP do
            local drop;for k,at in pairs(c.nonces)do if not drop or at<c.nonces[drop]then drop=k end end
            c.nonces[drop]=nil;n=n-1
        end
        local met=c.met[seekerID]
        if met and A.Now()-met.at<=H.MET_TTL then
            if c.daily[seekerID]~=today()then
                c.daily[seekerID]=today()
                local P=Z.GuildProgress;if P and P.OnHelp then A.Guard("GuildHelp: OnHelp",P.OnHelp)end
            end
            local U=Z.UI;if U and U.GuildHelpCard then H.pendingCards[#H.pendingCards+1]={kind="thanks",name=seekerName}end
        end
    end
    enqueue("L:"..key,"1L|"..seekerName.."|"..nonce,0)
    return fresh
end

-- Tick --------------------------------------------------------------------------------------------------------------
local function transportReady()
    local fn=C_ChatInfo and C_ChatInfo.SendAddonMessage
    return type(fn)=="function"and A.Call(C_ChatInfo.InChatMessagingLockdown)==false
end
local function send(text,clock)
    H.nextSend=clock+H.SEND_GAP
    local called,r=pcall(C_ChatInfo.SendAddonMessage,H.PREFIX,text,"GUILD")
    local e=Enum and Enum.SendAddonMessageResult
    if called and A.Safe(r)and(r==nil or r==true or r==(e and e.Success or 0))then
        H.sentAt[#H.sentAt+1]=clock;H.stats.sent=H.stats.sent+1;return true
    end
    H.nextSend=clock+30
    return false
end
function H.Register()
    if H.registered then return true end
    local fn=C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix
    if type(fn)~="function"then return false end
    local r=A.Call(fn,H.PREFIX);local e=Enum and Enum.RegisterAddonMessagePrefixResult
    H.registered=r==true or r~=nil and(r==(e and e.Success or 0)or e~=nil and r==e.DuplicatePrefix)or false
    return H.registered
end
-- Orders the own character created for an offer of a helper close the request.
local function closeOrdered(c)
    local O=Z.CraftOrders;if not(O and O.orders)then return end
    local S=Z.Social;local done
    for index=#c.crafts,1,-1 do
        local e=c.crafts[index]
        if#e.offers>0 then
            for _,order in pairs(O.orders)do
                if order.direction=="outgoing"and(order.createdAt or 0)>=e.at and(order.itemID==e.item or e.recipe>0 and order.recipeID==e.recipe)then
                    local id=S and S.KeyIdentity(order.peer)
                    for _,o in ipairs(e.offers)do if o.id==id then done=true end end
                end
            end
            if done then table.remove(c.crafts,index);c.craftRev=nextRev(c.craftRev);done=nil;changed();if H.CanShare()then queueCrafts()end end
        end
    end
end
local function expire(c)
    local now=A.Now();local any=false
    for index=#c.crafts,1,-1 do if c.crafts[index].expires<=now then table.remove(c.crafts,index);any=true end end
    if any then c.craftRev=nextRev(c.craftRev);changed();if H.CanShare()then queueCrafts()end end
end
local function showCards()
    local U=Z.UI;if not(U and U.GuildHelpCard)then H.pendingCards={};return end
    if U.GuildHelpCardsTick then A.Guard("GuildHelp view: GuildHelpCardsTick",U.GuildHelpCardsTick)end
    local list=H.pendingCards;if#list==0 then return end
    if A.Call(InCombatLockdown)==true then return end
    H.pendingCards={}
    for _,card in ipairs(list)do A.Guard("GuildHelp view: GuildHelpCard",U.GuildHelpCard,card)end
end
function H.Tick()
    local G=Z.GuildActivity;if not Z.db or not G then return false end
    local clock=A.Clock()
    if clock>=H.nextPurge then
        H.nextPurge=clock+H.PURGE
        for id,row in pairs(H.senders)do if clock-row.at>H.SENDER_WINDOW then H.senders[id]=nil end end
    end
    if H.uiDirty and clock>=H.uiAt then
        H.uiDirty,H.uiAt=false,clock+H.UI_GAP
        local U=Z.UI;if U and U.OnGuildHelpChanged then A.Guard("GuildHelp view: OnGuildHelpChanged",U.OnGuildHelpChanged)end
    end
    showCards()
    if not G.CanShare()or not H.Register()then return false end
    local g=H.Guild(true);if not g then return false end
    local c=H.Char(true);if not c then return false end
    local open=openRequests();local at=A.Now()
    if open.G then c.seek.G=at end
    if open.Q then c.seek.Q=at end
    if not H.joined then
        H.joined=clock;H.helloAt=clock+H.Random(H.HELLO_MIN,H.HELLO_MAX)
    end
    if clock>=H.nextGroup and H.groupDirty then
        H.nextGroup=clock+H.GROUP_GAP;H.groupDirty=false;H.ObserveGroup()
    end
    if clock>=H.nextCheck then
        H.nextCheck=clock+H.CHECK_GAP
        expire(c);closeOrdered(c);resend(c,clock)
        if H.ShareWishes()then
            local sig=wishSignature(wishState())
            if H.wishSig==nil then H.wishSig=sig elseif sig~=H.wishSig then H.wishSig=sig;wishesChanged(false)end
        end
    end
    if H.helloAt and clock>=H.helloAt then H.helloAt=nil;enqueue("Q","1Q|",0)end
    if H.wishRetryAt and clock>=H.wishRetryAt then H.wishRetryAt=nil;queueWishes(0,not H.ShareWishes())end -- switched off meanwhile: the empty list goes out
    if H.replyAt and clock>=H.replyAt then
        H.replyAt=nil;H.lastReply=clock
        if#c.crafts>0 then queueCrafts(0)end
        if H.ShareWishes()then queueWishes(0,false)end
    end
    if clock<H.nextSend or not transportReady()then return false end
    local sent,w=H.sentAt,0
    for i=1,#sent do if clock-sent[i]<3600 then w=w+1;sent[w]=sent[i]end end
    for i=#sent,w+1,-1 do sent[i]=nil end
    if w>=H.HOURLY_MAX then return false end
    local q=H.queue
    for index,item in ipairs(q)do
        if item.due<=clock then
            -- The item leaves the queue only when the game has taken it; a refused one is tried again after a pause, a few times.
            if send(item.text,clock)then table.remove(q,index);return true end
            item.tries=(item.tries or 0)+1
            if item.tries>=5 then
                table.remove(q,index)
                -- A part of the wish list is gone: the other parts of the set go too (a half set helps nobody) and the list is queued
                -- again later, whole.
                if item.tag:sub(1,1)=="W"then
                    for i=#q,1,-1 do if q[i].tag:sub(1,1)=="W"then table.remove(q,i)end end
                    H.wishRetryAt=clock+300
                end
            else item.due=clock+30 end
            return false
        end
    end
    return false
end

-- Receiving ---------------------------------------------------------------------------------------------------------
local function senderAllowed(id,clock)
    local s=H.senders;local row=s[id]
    if not row or clock-row.at>H.SENDER_WINDOW then
        local n=0;for _ in pairs(s)do n=n+1 end;if not row and n>=H.SENDERS_KEEP then return false end
        row={at=clock,n=0};s[id]=row
    end
    if row.n>=H.SENDER_MAX then return false end
    row.n=row.n+1;return true
end
local function peerOf(id,name)
    local p=H.peers[id]
    if p then p.name=name;return p end
    local n=0;for _ in pairs(H.peers)do n=n+1 end
    if n>=H.PEERS_KEEP then return nil end
    p={name=name,crafts={},craftRev=0,wishes={},wishRev=0};H.peers[id]=p
    return p
end
local function parseCrafts(body)
    local rev,list=body:match("^(%d+)|(.*)$");rev=whole(rev,1,4102444800)
    if not rev then return nil end
    local out,now={},A.Now()
    for part in(list..";"):gmatch("([^;]*);")do
        if part~=""then
            local id,item,recipe,qty,expires=part:match("^(%d+):(%d+):(%d+):(%d+):(%d+)$")
            id,item,recipe,qty,expires=whole(id,1,1000000000),whole(item,1,10000000),whole(recipe,0,10000000),whole(qty,1,H.QTY_MAX),whole(expires,1,4102444800)
            if not(id and item and recipe and qty and expires)or expires>now+H.CRAFT_TTL+300 or#out>=H.CRAFT_MAX then return nil end
            out[#out+1]={id=id,item=item,recipe=recipe,qty=qty,expires=expires}
        end
    end
    return rev,out
end
local function parseWish(body)
    local rev,part,parts,list=body:match("^(%d+)|(%d+)/(%d+)|(.*)$")
    rev,part,parts=whole(rev,1,4102444800),whole(part,1,H.PARTS_MAX),whole(parts,1,H.PARTS_MAX)
    if not(rev and part and parts)or part>parts then return nil end
    local out,count={},0
    for piece in(list..";"):gmatch("([^;]*);")do
        if piece~=""then
            local inst,items=piece:match("^(%d+):([%d,]+)$");inst=whole(inst,1,1000000)
            if not inst then return nil end
            local row={};for item in(items..","):gmatch("([^,]*),")do
                item=whole(item,1,10000000);count=count+1
                if not item or count>H.WISH_MAX then return nil end
                row[#row+1]=item
            end
            out[#out+1]={inst,row}
        end
    end
    return rev,part,parts,out
end
local function receiveWish(peer,rev,part,parts,rows)
    if rev<peer.wishRev or rev==peer.wishRev and peer.wishDone then return end
    local asm=peer.asm
    if not asm or rev>asm.rev or asm.n~=parts then asm={rev=rev,n=parts,got={}};peer.asm=asm
    elseif rev<asm.rev then return end
    asm.got[part]=rows
    for i=1,asm.n do if not asm.got[i]then return end end
    local merged,total={},0
    for i=1,asm.n do for _,row in ipairs(asm.got[i])do
        local list=merged[row[1]];if not list then list={};merged[row[1]]=list end
        for _,item in ipairs(row[2])do if total<H.WISH_MAX then list[#list+1]=item;total=total+1 end end
    end end
    peer.wishes,peer.wishRev,peer.wishDone,peer.asm=merged,rev,true,nil
    changed()
end
function H.OnAddon(prefix,text,channel,sender)
    if not A.Safe(prefix)or prefix~=H.PREFIX or not A.Safe(text,channel,sender)or channel~="GUILD"or type(sender)~="string"then return false end
    local db,G=Z.db,Z.GuildActivity
    if not(db and db.consent)or Z.offlineOnly or not G or not G.Confirmed()or type(text)~="string"or#text>H.MESSAGE_BYTES then return false end
    local id,name=L.Identity(sender);if not id or not fullName(name)or id==ownID()then return false end
    local clock=A.Clock()
    if not senderAllowed(id,clock)then H.stats.rejected=H.stats.rejected+1;return false end
    local kind,body=text:match("^1(%u)|(.*)$")
    if not(kind=="Q"or kind=="C"or kind=="W"or kind=="A"or kind=="K"or kind=="L")then
        -- Unknown kinds of later versions are ignored without a count of errors.
        if not text:match("^%d%u|")then H.stats.rejected=H.stats.rejected+1 end
        return false
    end
    if H.Guild(true)==nil then return false end
    -- Only a complete list that does not show the sender rejects him: with the offline members hidden the list cannot tell, and
    -- the guild channel itself shows that the sender is a member right now.
    local map=memberMap()
    if map and mapComplete and not map[id]then H.stats.rejected=H.stats.rejected+1;return false end
    local own=ownID();local c=H.Char(true)
    if kind=="Q"then
        if body~=""then H.stats.rejected=H.stats.rejected+1;return false end
        H.stats.received=H.stats.received+1
        local has=c and(#c.crafts>0 or H.ShareWishes())
        if has and not H.replyAt then H.replyAt=math.max(clock,H.lastReply+H.REPLY_GAP)+H.Random(H.REPLY_MIN,H.REPLY_MAX)end
        return true
    elseif kind=="C"then
        local rev,list=parseCrafts(body)
        if not rev then H.stats.rejected=H.stats.rejected+1;return false end
        H.stats.received=H.stats.received+1
        local peer=peerOf(id,name);if not peer then H.stats.rejected=H.stats.rejected+1;return false end
        if rev<=peer.craftRev then return true end
        peer.craftRev,peer.crafts=rev,list;changed();return true
    elseif kind=="W"then
        local rev,part,parts,rows=parseWish(body)
        if not rev then H.stats.rejected=H.stats.rejected+1;return false end
        H.stats.received=H.stats.received+1
        local peer=peerOf(id,name);if not peer then H.stats.rejected=H.stats.rejected+1;return false end
        receiveWish(peer,rev,part,parts,rows);return true
    elseif kind=="A"then
        local who,craftID=body:match("^([^|]+)|(%d+)$");craftID=whole(craftID,1,1000000000)
        if not who or not craftID or not fullName(who)then H.stats.rejected=H.stats.rejected+1;return false end
        H.stats.received=H.stats.received+1
        if L.Identity(who)~=own or not c then return true end
        for _,e in ipairs(c.crafts)do if e.id==craftID and e.expires>A.Now()then
            for _,o in ipairs(e.offers)do if o.id==id then return true end end
            if#e.offers>=H.OFFERS_MAX then return true end
            e.offers[#e.offers+1]={id=id,name=name,at=A.Now()}
            H.pendingCards[#H.pendingCards+1]={kind="offer",name=name,item=e.item,craft=e.id,helper=id}
            changed();return true
        end end
        return true
    elseif kind=="K"then
        local who,nonce,art=body:match("^([^|]+)|(%d+)|(%u)$")
        if not who or#nonce>10 or(art~="G"and art~="Q")or not fullName(who)then H.stats.rejected=H.stats.rejected+1;return false end
        H.stats.received=H.stats.received+1
        if L.Identity(who)~=own or not c then return true end
        help(c,id,name,nonce);return true
    end
    -- 1L
    local who,nonce=body:match("^([^|]+)|(%d+)$")
    if not who or#nonce>10 or not fullName(who)then H.stats.rejected=H.stats.rejected+1;return false end
    H.stats.received=H.stats.received+1
    if L.Identity(who)~=own or not c then return true end
    local p=c.pend[nonce]
    if p and p.id==id then c.pend[nonce]=nil;changed()end
    return true
end

-- View model --------------------------------------------------------------------------------------------------------
local function itemName(id)
    local item=Z.Items and Z.Items.Get and Z.Items.Get(id)
    if type(item)=="table"and type(item.name)=="string"and item.name~=""then return item.name end
    return"#"..id
end
H.ItemName=itemName
local function instanceName(inst,activity)
    if activity and Z.Locale and Z.Locale.Activity then
        local name=Z.Locale.Activity(activity);if type(name)=="string"and name~=""then return name end
    end
    local zone=A.Call(GetRealZoneText,inst)
    if A.Safe(zone)and type(zone)=="string"and zone~=""then return zone end
    return Z.T("Instance %d",inst)
end
local function ownLevel()return L.Int(Z.me and Z.me.level,1,100)and Z.me.level or nil end
local function fits(min,max)local level=ownLevel();return level~=nil and type(min)=="number"and level>=min and level<=max end
local function sortRows(list)
    table.sort(list,function(a,b)
        if(a.fit==true)~=(b.fit==true)then return a.fit==true end
        if a.sort~=b.sort then return a.sort<b.sort end
        return a.key<b.key
    end)
end
local function lootGroups(include)
    -- include(id) says which peers count. Returns {[inst]={members={{name,items}}}}.
    local out={}
    for id,peer in pairs(H.peers)do
        if include(id)then for inst,items in pairs(peer.wishes)do
            if#items>0 then
                local g=out[inst];if not g then g={members={}};out[inst]=g end
                g.members[#g.members+1]={name=peer.name,items=items,id=id}
            end
        end end
    end
    return out
end
-- {mine={...},groups={...},quests={...},crafts={...},loot={...}}; every row has key, text data and a fit mark.
function H.View()
    local S,B=Z.Social,Z.ActivityBoard
    local map=memberMap();local g=H.Guild(false)
    local key=table.concat({H.rev,tostring(Z.viewRevision),tostring(Z.memberRevision),S and S.GuildMembers().revision or"",math.floor(A.Now()/60),tostring(g),tostring(S and S.GuildName()),tostring(Z.WishTracker and Z.WishTracker.store),tostring(Z.me and Z.me.level),tostring(H.ShareWishes()),tostring(H.WishChoice())},"|")
    if H.viewKey==key then return H.view end
    local view={mine={},groups={},quests={},crafts={},loot={},share=H.ShareWishes(),choice=H.WishChoice(),available=H.WishesAvailable()}
    local now=A.Now()
    if S and S.InGuild()and Z.db and B then
        for _,r in ipairs(B.List({when="ALL"}))do
            if r.own and(r.kind=="LIVE"or r.kind=="QUEST")then
                view.mine[#view.mine+1]={kind=r.kind=="LIVE"and"G"or"Q",row=r,key=r.key,sort=r.startsAt or 0}
            elseif not r.own and(r.kind=="LIVE"or r.kind=="QUEST")and S.InGuildList(r.owner)then
                local data=r.data;local fit=type(data)=="table"and fits(data.min,data.max)
                local row={kind=r.kind=="LIVE"and"G"or"Q",row=r,key=r.key,fit=fit,sort=string.lower(r.ownerName or"")}
                local list=r.kind=="LIVE"and view.groups or view.quests
                list[#list+1]=row
            end
        end
        local c=H.Char(false)
        if c then
            for _,e in ipairs(c.crafts)do if e.expires>now then
                view.mine[#view.mine+1]={kind="C",craft=e,key="C"..e.id,sort=e.at}
                for _,o in ipairs(e.offers)do
                    view.mine[#view.mine+1]={kind="O",craft=e,offer=o,key="O"..e.id..":"..o.id,sort=o.at,online=online(o.id)}
                end
            end end
            for _,cand in ipairs(H.Candidates())do
                view.mine[#view.mine+1]={kind="H",cand=cand,key="H"..cand.id..cand.kind,sort=cand.at}
            end
        end
        if map then
            local mineMap=mine()
            for id,peer in pairs(H.peers)do
                if map[id]and map[id].online then
                    for _,e in ipairs(peer.crafts)do if e.expires>now then
                        local can=(e.item>0 and mineMap.items[e.item]or e.recipe>0 and mineMap.recipes[e.recipe])~=nil
                        view.crafts[#view.crafts+1]={kind="C",peer=id,name=peer.name,craft=e,can=can,offered=H.Offered(id,e.id),fit=can,sort=string.lower(peer.name),key="C"..id..":"..e.id}
                    end end
                end
            end
            local groups=lootGroups(function(id)return map[id]and map[id].online end)
            local M,C=Z.PublicLFGMap,Z.GroupFinderCatalog
            for inst,grp in pairs(groups)do
                local activity=M and M.ActivityForInstance(inst);local e=activity and C and C.Get(activity)
                table.sort(grp.members,function(a,b)return a.name<b.name end)
                view.loot[#view.loot+1]={kind="L",inst=inst,activity=activity,name=instanceName(inst,activity),members=grp.members,fit=e~=nil and fits(e.min,e.max),sort=string.lower(instanceName(inst,activity)),key="L"..inst}
            end
        end
        -- The own shared wishes.
        if view.share then
            local M,C=Z.PublicLFGMap,Z.GroupFinderCatalog
            for _,row in ipairs(wishState())do
                view.mine[#view.mine+1]={kind="L",inst=row[1],activity=M and M.ActivityForInstance(row[1]),name=instanceName(row[1],M and M.ActivityForInstance(row[1])),items=row[2],key="L"..row[1],sort=row[1],own=true}
            end
        end
    end
    -- Own entries by kind (requests, offers directly below their request), then the rest by fit.
    local function order(row)
        local k=row.kind
        if k=="G"then return 1,row.sort,0 elseif k=="Q"then return 2,row.sort,0
        elseif k=="C"then return 3,row.craft.id,0 elseif k=="O"then return 3,row.craft.id,row.offer.at
        elseif k=="H"then return 4,-row.cand.at,0 end
        return 5,row.inst,0
    end
    table.sort(view.mine,function(a,b)
        local a1,a2,a3=order(a);local b1,b2,b3=order(b)
        if a1~=b1 then return a1<b1 end
        if a2~=b2 then return a2<b2 end
        if a3~=b3 then return a3<b3 end
        return a.key<b.key
    end)
    sortRows(view.groups);sortRows(view.quests);sortRows(view.crafts);sortRows(view.loot)
    H.viewKey,H.view=key,view
    return view
end
-- Number of entries that wait for the player (for tests and the tab).
function H.Count()
    local v=H.View();return#v.groups+#v.quests+#v.crafts+#v.loot
end

-- Entry points of the game -----------------------------------------------------------------------------------------
function H.OpenOrder(craftID,helperID)
    local c=H.Char(false);local craft,offer
    if c then for _,e in ipairs(c.crafts)do if e.id==craftID then craft=e end end end
    if craft then for _,o in ipairs(craft.offers)do if o.id==helperID then offer=o end end end
    if not offer then return false,"This offer is no longer available."end
    local S,D,U=Z.Social,Z.CraftDirectory,Z.UI
    local contact
    for key in pairs(Z.db.contacts or{})do
        if not Z.db.blocked[key]and S.KeyIdentity(key)==helperID then contact=key;break end
    end
    local recipe
    if D then
        for _,pid in ipairs(D.ORDER)do
            for _,row in ipairs(D.Recipes(pid,{}))do
                if row.itemID==craft.item and craft.item>0 or craft.recipe>0 and row.id==craft.recipe then
                    local item=row.itemID and row.itemID>0 and Z.Items and Z.Items.Get(row.itemID)
                    recipe={id=row.id,itemID=row.itemID or 0,name=row.name,itemName=type(item)=="table"and type(item.name)=="string"and item.name or"",
                        profession=L.PROFESSION_NAMES[pid]or"",materials=row.materials or""}
                    break
                end
            end
            if recipe then break end
        end
    end
    if not recipe and D and craft.recipe>0 then
        -- The directory does not know the recipe (any more): the request has everything the form needs.
        local item=Z.Items and Z.Items.Get(craft.item)
        recipe={id=craft.recipe,itemID=craft.item,name=(D.RecipeName(craft.recipe,craft.item,nil)),itemName=type(item)=="table"and type(item.name)=="string"and item.name or"",profession="",materials=""}
    end
    local peer=contact and Z.db.peers[contact]
    if U and U.Create then A.Guard("GuildHelp view: Create",U.Create)end
    if contact and recipe and L.ValidRecipe(recipe)and peer and peer.cap30 and Z.IsOnline(contact)and U and U.OpenCraftOrderForm then
        if U.frame and not U.frame:IsShown()then U.frame:Show()end
        if U.Navigate then U.Navigate("craft","search")end
        if U.OpenCraftOrderForm({recipe=recipe,peer=contact})then
            if U.craftOrderQuantity then U.craftOrderQuantity:SetText(tostring(craft.qty))end
            return true
        end
    end
    -- Not a reachable contact (or no recipe data): the conversation opens, the order is made by hand.
    H.whispered=offer.name
    if not A.Whisper(offer.name)and U and U.Message then U.Message("Whisper is unavailable.")end
    return false,"The player is not a ZENIAL contact yet."
end
function H.OnGroupEvent()H.groupDirty=true end

if type(CreateFrame)=="function"then
    local frame=CreateFrame("Frame");H.frame=frame
    pcall(frame.RegisterEvent,frame,"CHAT_MSG_ADDON")
    pcall(frame.RegisterEvent,frame,"GROUP_ROSTER_UPDATE")
    frame:SetScript("OnEvent",function(_,event,...)
        if not Z.db then return end
        if event=="GROUP_ROSTER_UPDATE"then H.groupDirty=true;return end
        local prefix=...
        if A.Safe(prefix)and prefix==H.PREFIX then A.Guard("GuildHelp: OnAddon",H.OnAddon,...)end
    end)
    local acc=0
    frame:SetScript("OnUpdate",function(_,dt)
        if type(dt)~="number"or not Z.db then return end
        acc=acc+dt
        if acc>=1 then acc=0;A.Guard("GuildHelp: Tick",H.Tick)end
    end)
end
return H

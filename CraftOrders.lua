local Z,L,A=ZenialCommunity,ZenialCommunity.Logic,ZenialCommunity.Adapter
local O={}
Z.CraftOrders=O
local TERMINAL={COMPLETED=true,DECLINED=true,CANCELLED=true,EXPIRED=true}
local STATES={REQUESTED=true,ACCEPTED=true,READY=true,COMPLETED=true,DECLINED=true,CANCELLED=true,EXPIRED=true}
-- Normal admission remains capped at 100. A delayed acceptance may additionally
-- restore any of the 1,000 retained local expirations without losing an order.
local MAX_RETAINED_ACTIVE=1100
-- An accepted order that has not changed for this long is marked expired locally (frees its place; the history stays).
O.STALE_AFTER=14*86400
local function orderKey(direction,peer,id)return direction=="incoming"and peer..":"..id or id end
O.Key=orderKey
-- Orders that name a crafter character (kind OD) are kept account-wide: ZenialCommunityDB.account.craftOrders[scope] =
-- {orders,history,ops} with scope = realm@faction. O.orders merges them with the orders of this character.
O.SupportsAccount=true
local NOT_KNOWN="Spieler nicht bekannt."
local CHAR_GONE="Charakter nicht mehr vorhanden."
local function scopeName()return string.lower(((Z.me.realm or""):gsub("%s+","")))
    .."@"..string.lower(Z.me.faction or"")end
-- Key of the own character of this world and faction with this target, else nil.
local function ownCharacter(target)
    local key=L.ScopeKey(target,Z.me.realm,Z.me.faction);local list=Z.account and Z.account.characters
    local c=key and type(list)=="table"and list[key]
    if type(c)=="table"and c.realm==Z.me.realm and c.faction==Z.me.faction then return key end
end
local function accountStore()
    local a=Z.account;if type(a.craftOrders)~="table"then a.craftOrders={}end
    local scope=scopeName();local s=a.craftOrders[scope];if type(s)~="table"then s={};a.craftOrders[scope]=s end
    for _,field in ipairs({"orders","history","ops"})do if type(s[field])~="table"then s[field]={}end end
    return s
end
-- The linked main a member states (as identity): how the requester names the player of an order (field group).
local function groupOf(key)
    local peer=Z.db.peers[key];local main=peer and type(peer.data)=="table"and peer.data.linkMain
    return type(main)=="string"and L.Identity(main)or nil
end
function O.Get(id,peer,direction)
    local key=orderKey(direction or"incoming",peer,id)
    return O.orders[key]or Z.db.craftOrderHistory[key]or O.account.history[key]
end
local function hasRecipe(id,profession,list)
    for _,r in ipairs(type(list)=="table"and list or{})do if r.id==id and(not profession or profession==""or L.ProfessionName(r.profession)==L.ProfessionName(profession))then return true end end
    return false
end
local function contactTarget(key)local c=Z.db.contacts[key];return c and c.target end
local function scopeKeyOf(target)return type(target)=="string"and L.ScopeKey(target,Z.me.realm,Z.me.faction)or nil end
-- Characters that may answer or receive an order with group for its addressee (order.origin): the origin itself, the
-- named crafter, and what the ORIGIN states or reported (its main, its alts, lists it reported as its own). The claim of
-- the sender itself (its own linkMain) is never evidence.
local function trusted(order,key)
    if type(key)~="string"or Z.db.blocked[key]or not Z.db.contacts[key]then return false end
    local origin=order.origin or order.peer
    if key==origin or key==order.crafter then return true end
    local function dataOf(k)local p=Z.db.peers[k];return p and type(p.data)=="table"and p.data or nil end
    local od=dataOf(origin);local main=od and scopeKeyOf(od.linkMain)
    if main and key==main then return true end
    for _,anchor in ipairs(main and{origin,main}or{origin})do
        local d=dataOf(anchor)
        for _,alt in ipairs(d and type(d.linkAlts)=="table"and d.linkAlts or{})do if scopeKeyOf(alt)==key then return true end end
    end
    for _,e in pairs(Z.RecipeCache and Z.RecipeCache.Lists(key)or{})do
        if type(e)=="table"and e.source=="account"and(e.via==origin or main and e.via==main)then return true end
    end
    return false
end
-- Saved recipes an order is checked against: an account order names the character that has to know the recipe.
local function recipesOf(order)
    if not order.account or not order.crafter or order.crafter==Z.storageKey then return Z.db.recipes end
    local all=type(ZenialCommunityDB)=="table"and ZenialCommunityDB.characters;local p=type(all)=="table"and all[order.crafter]
    return type(p)=="table"and p.recipes or nil
end
local function opsOf(order)return order.account and O.account.ops or Z.db.craftOrderOps end
-- Where the requester sends an order: its peer while online, else (order with group) one other online contact of the same player.
local function routeKey(order)
    local peer=order.peer
    if Z.IsOnline(peer)and contactTarget(peer)and not Z.db.blocked[peer]then return peer end
    if not order.group or not Z.RecipeSync then return nil end
    local best
    for key in pairs(Z.db.contacts)do
        if key~=peer and Z.IsOnline(key)and trusted(order,key)and Z.RecipeSync.Supports(key)and(not best or key<best)then best=key end
    end
    return best
end
local function setOrder(order)O.orders[order.key]=order;if order.account then O.account.orders[order.key]=order else Z.db.craftOrders[order.key]=order end end
local function dropOrder(key)local order=O.orders[key];O.orders[key]=nil;if order and order.account then O.account.orders[key]=nil else Z.db.craftOrders[key]=nil end end
-- An incoming account order needs the requester as a contact on the character that answers it. If it is missing it is
-- created like an automatic discovery; if that is not possible (blocked, invalid target) the order stays visible, locked.
-- create=true (receipt, Initialize, the user serving the order) may create the missing contact; the tick only derives the state.
local function updateLock(order,create)
    if not order.account or order.direction~="incoming"then return end
    if not order.crafter then order.locked,order.lockReason=true,CHAR_GONE;return end
    local ok=Z.db.contacts[order.peer]~=nil
    if not ok and create and not Z.db.blocked[order.peer]and type(order.requesterTarget)=="string"then
        local key=L.Discover(Z.db,order.requesterTarget,Z.me.realm,"Craft request",A.Now(),Z.me.faction);ok=key==order.peer and Z.db.contacts[order.peer]~=nil
    end
    if ok then order.locked,order.lockReason=nil,nil else order.locked,order.lockReason=true,NOT_KNOWN end
end
-- Name of a character for the wire: contact, else the target of its cached list, else the name inside the key.
local function targetOfKey(key)
    local c=Z.db.contacts[key];if c and L.Identity(c.target)then return c.target end
    local root=type(ZenialCommunityDB)=="table"and ZenialCommunityDB.recipeCache;local lists=type(root)=="table"and root.lists;local by=type(lists)=="table"and lists[key]
    for _,e in pairs(type(by)=="table"and by or{})do if type(e)=="table"and type(e.target)=="string"and L.Identity(e.target)then return e.target end end
    local name=key:match("^[^@]*@[^@]+@(.+)$")or key;return L.Identity(name)and name or nil
end
local function queueOperation(order,kind,values,opSeq)
    local target=contactTarget(order.group and routeKey(order)or order.peer);if not target then return nil,NOT_KNOWN end
    local wire=Z.Network3.Pack(values);local token="ORDER:"..order.key..":"..tostring(opSeq or 0)
    local op={kind=kind,wire=wire,target=target,opSeq=opSeq or 0,attempts=0,next=A.Clock()};opsOf(order)[order.key]=op
    local sent,err=Z.Network3.QueueDirect(target,kind,wire,95,token)
    if sent then op.attempts=1;op.next=A.Clock()+20;order.delivery="sending"else order.delivery="queued"end
    return sent or true,err
end
local function sendStatus(order,opSeq,result)
    local target=contactTarget(order.peer);if not target then return false end
    local sent=Z.Network3.QueueDirect(target,"OS",Z.Network3.Pack({order.id,opSeq or 0,result or"OK",order.state,order.revision,order.updatedAt}),100,"ORDERSTATUS:"..order.key);order.statusPending=true;order.statusAttempts=(order.statusAttempts or 0)+1;order.statusRetry=A.Clock()+(order.statusAttempts<=3 and 20 or 120);return sent
end
local function validOrder(id,row)
    return type(row)=="table"and L.Text(id,32)and id:match("^[%d%.]+$")and(row.direction=="incoming"or row.direction=="outgoing")
        and L.ValidIdentityKey(row.peer)and L.Int(row.recipeID,1,10000000)and L.Int(row.itemID or 0,0,10000000)
        and L.Text(row.recipeName,96)and L.Text(row.profession or"",64,true)and L.Int(row.quantity,1,100000)
        and type(row.materialsProvided)=="boolean"and L.Int(row.tip or 0,0,2147483646)and L.Text(row.note or"",192,true)
        and L.Int(row.createdAt,1,4102444800)and L.Int(row.expires,1,4102444800)and row.expires==row.createdAt+86400
        and STATES[row.state]and L.Int(row.revision or 0,0,2147483646)and L.Int(row.operationSeq or 0,0,2147483646)
        and L.Int(row.updatedAt or row.createdAt,1,4102444800)
        and(row.group==nil or L.Identity(row.group))and(row.crafterTarget==nil or L.Text(row.crafterTarget,113)and L.Identity(row.crafterTarget))and(row.crafter==nil or L.ValidIdentityKey(row.crafter))
        and(row.origin==nil or L.ValidIdentityKey(row.origin))
end
-- An account order is incoming, names a crafter character and carries the requester's target. A crafter that is no own
-- character any more is not a reason to drop it: the order stays, locked (see updateLock).
local function validAccountOrder(id,row)
    return validOrder(id,row)and row.account==true and row.direction=="incoming"and type(row.crafterTarget)=="string"
        and L.Text(row.requesterTarget or"",113,true)
end
local function pruneTable(history,now)
    local rows={};for id,row in pairs(history)do if validOrder(row.id,row)and TERMINAL[row.state]and(row.updatedAt or 0)>=now-90*86400 then rows[#rows+1]=row else history[id]=nil end end
    table.sort(rows,function(a,b)return(a.updatedAt or 0)>(b.updatedAt or 0)end);for i=1001,#rows do history[rows[i].key]=nil end
end
local function pruneHistory(now)pruneTable(Z.db.craftOrderHistory,now);pruneTable(O.account.history,now)end
local function rememberTerminal(order)
    if not TERMINAL[order.state]then return end;local row={};for k,v in pairs(order)do if type(v)~="table"then row[k]=v end end;(order.account and O.account.history or Z.db.craftOrderHistory)[order.key]=row;pruneHistory(A.Now())
end
-- The same key in the character store and in the account store would hide one row: the older creation stays, an active
-- row of the other store moves to its history (cancelled).
local function resolveSharedKeys(acct)
    local function rowKey(oldKey,row)
        if type(row)~="table"or row.direction~="incoming"or type(row.peer)~="string"then return nil end
        local id=row.id or oldKey;return type(id)=="string"and orderKey("incoming",row.peer,id)or nil
    end
    local seen={}
    local function collect(source,account,active,history)
        for oldKey,row in pairs(type(source)=="table"and source or{})do
            local key=rowKey(oldKey,row)
            if key then local e=seen[key]or{};seen[key]=e;e[#e+1]={row=row,oldKey=oldKey,account=account,source=source,active=active,history=history}end
        end
    end
    collect(Z.db.craftOrders,false,true,Z.db.craftOrderHistory);collect(Z.db.craftOrderHistory,false,false)
    collect(acct.orders,true,true,acct.history);collect(acct.history,true,false)
    for _,entries in pairs(seen)do
        local winner,mixed;for _,e in ipairs(entries)do
            if winner and winner.account~=e.account then mixed=true end
            if not winner or(tonumber(e.row.createdAt)or math.huge)<(tonumber(winner.row.createdAt)or math.huge)then winner=e end
        end
        if mixed then for _,e in ipairs(entries)do
            if e.account~=winner.account and e.active and type(e.history)=="table"then
                local row=e.row;e.source[e.oldKey]=nil
                if not TERMINAL[row.state]and STATES[row.state]then row.state="CANCELLED";row.updatedAt=A.Now();row.localAbandoned=nil;e.history[e.oldKey]=row end
            end
        end end
    end
end
function O.Initialize()
    local acct=accountStore();O.account=acct
    resolveSharedKeys(acct)
    local orders,history,redirects={},{},{};local own,accOrders,accHistory={},{},{};local active=0
    local function normalize(oldKey,row,account)
        local id=type(row)=="table"and(row.id or oldKey)
        if not validOrder(id,row)or(row.account==true)~=account or account and not validAccountOrder(id,row)then return end
        row.id=id;row.key=orderKey(row.direction,row.peer,id);row.updatedAt=row.updatedAt or row.createdAt;row.operationSeq=row.operationSeq or 0;row.revision=row.revision or 0;row.profession=L.ProfessionName(row.profession);row.lastOpSeq=L.Int(row.lastOpSeq,1,2147483646)and row.lastOpSeq or nil;row.lastOpResult=(row.lastOpResult=="OK"or row.lastOpResult=="STALE"or row.lastOpResult=="INVALID")and row.lastOpResult or nil
        if account then row.crafter=ownCharacter(row.crafterTarget)end
        if row.group and not row.origin then row.origin=row.peer end
        -- Pre-fix saves did not record who expired a request. Recheck those
        -- outgoing archives once the owner is reachable instead of freezing
        -- potentially accepted work forever.
        row.localExpired=row.direction=="outgoing"and row.state=="EXPIRED"and row.expiryConfirmed~=true or nil
        -- An order the requester gave up locally (O.Abandon) stays provisional until the crafter answers.
        row.localAbandoned=row.direction=="outgoing"and row.state=="CANCELLED"and row.localAbandoned==true and(row.abandonedFrom=="ACCEPTED"or row.abandonedFrom=="READY")or nil
        if not row.localAbandoned then row.abandonedFrom,row.abandonedAt=nil,nil end
        if row.localExpired or row.localAbandoned then row.nextQuery=A.Clock()+2 end
        redirects[oldKey]=row.key;return row
    end
    local function load(source,kept,closed,account)
        for key,row in pairs(type(source)=="table"and source or{})do
            row=normalize(key,row,account)
            if row then
                if TERMINAL[row.state]then closed[row.key]=row
                elseif active<MAX_RETAINED_ACTIVE then orders[row.key]=row;kept[row.key]=row;closed[row.key]=nil;active=active+1;row.nextQuery=A.Clock()+2;if row.direction=="incoming"then row.statusPending=true;row.statusAttempts=0;row.statusRetry=A.Clock()+2 end end
            end
        end
    end
    for key,row in pairs(type(Z.db.craftOrderHistory)=="table"and Z.db.craftOrderHistory or{})do row=normalize(key,row,false);if row and TERMINAL[row.state]then history[row.key]=row end end
    for key,row in pairs(type(acct.history)=="table"and acct.history or{})do row=normalize(key,row,true);if row and TERMINAL[row.state]then accHistory[row.key]=row end end
    load(Z.db.craftOrders,own,history,false);load(acct.orders,accOrders,accHistory,true)
    -- The history of the account is found through the usual lookup of the character, too.
    Z.db.craftOrders=own;Z.db.craftOrderHistory=setmetatable(history,{__index=function(_,key)return O.account.history[key]end});acct.orders=accOrders;acct.history=accHistory;O.orders=orders
    for _,order in pairs(accOrders)do updateLock(order,true)end
    pruneHistory(A.Now())
    local ops,accOps={},{}
    local function restore(source,kept,account)
        for oldKey,op in pairs(type(source)=="table"and source or{})do
            local key=redirects[oldKey]or oldKey;local order=orders[key]
            if order and type(op)=="table"and(order.account==true)==account then
                if order.direction=="outgoing"and(op.kind=="OC"or op.kind=="OD"or op.kind=="OO")and type(op.wire)=="string"and#op.wire<=4096 and(order.group or op.target==contactTarget(order.peer))and L.Int(op.opSeq,1,2147483646)then
                    kept[key]={kind=op.kind,wire=op.wire,target=op.target,opSeq=op.opSeq,attempts=0,next=A.Clock()+2}
                elseif order.direction=="incoming"and L.Int(op.receivedSeq,1,2147483646)and(op.result=="OK"or op.result=="STALE"or op.result=="INVALID")then kept[key]={receivedSeq=op.receivedSeq,result=op.result}end
            end
        end
    end
    restore(Z.db.craftOrderOps,ops,false);restore(acct.ops,accOps,true)
    Z.db.craftOrderOps=ops;O.ops=ops;acct.ops=accOps;O.syncedSessions={};O.nextPrune=A.Clock()+60;O.nextHistoryQuery=A.Clock()+1
end
function O.Create(peer,recipe,quantity,materialsProvided,tip,note,crafterKey)
    if Z.db.blocked[peer]then return nil,"Der Handwerker ist blockiert."end
    if not Z.IsOnline(peer)then return nil,"Der Handwerker ist nicht erreichbar."end
    local p=Z.db.peers[peer];if not p or not p.cap30 then return nil,"Für Herstellungsaufträge ist ZenialCommunity 3.0 erforderlich."end
    if type(recipe)~="table"or not L.ValidRecipe(recipe)or not L.Int(quantity,1,100000)or not L.Int(tip or 0,0,2147483646)or not L.Text(note or"",192,true)then return nil,"Auftragsdaten sind ungültig."end
    -- With a crafter character and a peer that knows the account exchange the request is an OD; otherwise an OC as before.
    local account=crafterKey~=nil and Z.RecipeSync~=nil and Z.RecipeSync.Supports(peer)==true
    if crafterKey~=nil and crafterKey~=peer and not account then return nil,"Dieser Spieler kann Anfragen für andere Charaktere noch nicht annehmen."end
    local crafterTarget,group
    if account then
        crafterTarget=type(crafterKey)=="string"and L.ValidIdentityKey(crafterKey)and targetOfKey(crafterKey)or nil;group=groupOf(peer)or L.Identity(contactTarget(peer))
        if not crafterTarget or not group then return nil,"Auftragsdaten sind ungültig."end
    end
    local active,pair=0,0;for _,row in pairs(O.orders)do if not TERMINAL[row.state]then active=active+1;if row.peer==peer or group and row.group==group then pair=pair+1 end end end
    if active>=100 then return nil,"Maximal 100 laufende Herstellungsaufträge."end;if pair>=5 then return nil,"Maximal fünf offene Anfragen je Handwerker."end
    local now=A.Now();local id=L.NextID(Z.db,now);local order={id=id,key=id,nextQuery=A.Clock()+30,direction="outgoing",peer=peer,recipeID=recipe.id,itemID=recipe.itemID or 0,recipeName=recipe.name,profession=L.ProfessionName(recipe.profession or""),quantity=quantity,materialsProvided=materialsProvided==true,tip=tip or 0,note=note or"",createdAt=now,expires=now+86400,state="REQUESTED",revision=0,operationSeq=1,updatedAt=now,delivery="sending"}
    if account then order.crafter,order.crafterTarget,order.group,order.origin=crafterKey,crafterTarget,group,peer end
    setOrder(order);local values={id,order.recipeID,order.itemID,order.recipeName,order.profession,quantity,order.materialsProvided and 1 or 0,order.tip,order.note,now,order.expires,order.operationSeq};if account then values[13]=crafterTarget end
    local sent,err=queueOperation(order,account and"OD"or"OC",values,order.operationSeq);if not sent then order.delivery="queued";return id,err end;return id
end
local function validTransition(state,action,actor)
    if actor=="crafter"then
        if action=="ACCEPT"then return state=="REQUESTED","ACCEPTED"end
        if action=="DECLINE"then return state=="REQUESTED","DECLINED"end
        if action=="READY"then return state=="ACCEPTED","READY"end
        if action=="CANCEL"then return state=="ACCEPTED"or state=="READY","CANCELLED"end
    else
        if action=="CONFIRM"then return state=="READY","COMPLETED"end
        if action=="CANCEL"then return state=="REQUESTED"or state=="ACCEPTED"or state=="READY","CANCELLED"end
    end
    return false
end
function O.Transition(id,action)
    local order=O.orders[id]
    if not order then for _,row in pairs(O.orders)do if row.id==id then if order then return nil,"Auftrag ist mehrdeutig."end;order=row end end end;if not order then return nil,"Auftrag nicht gefunden."end
    local actor=order.direction=="incoming"and"crafter"or"requester";local allowed,nextState=validTransition(order.state,action,actor);if not allowed then return nil,"Dieser Statuswechsel ist nicht möglich."end
    if actor=="crafter"then
        if order.account then updateLock(order,true)end;if order.locked then return nil,order.lockReason end
        if action=="ACCEPT"and not hasRecipe(order.recipeID,order.profession,recipesOf(order))then return nil,"Das Rezept ist nicht mehr im eigenen Katalog."end
        order.state=nextState;order.revision=order.revision+1;order.updatedAt=A.Now();order.statusAttempts=0;sendStatus(order,0,"OK");rememberTerminal(order)
    else
        order.operationSeq=(order.operationSeq or 0)+1;local sent,err=queueOperation(order,"OO",{order.id,order.operationSeq,order.revision,action},order.operationSeq);if not sent then return nil,err end;order.delivery="sending"
    end
    if Z.MarkDirty then Z.MarkDirty("order")end;return true
end
-- Local giving up of an own order (requester) that the crafter cannot close any more: the contact is blocked or gone,
-- or the cancel never arrived. Whether the UI offers it: O.CanAbandon(order).
function O.CanAbandon(order)
    if type(order)~="table"or order.direction~="outgoing"or order.state~="ACCEPTED"and order.state~="READY"then return false end
    return Z.db.contacts[order.peer]==nil or Z.db.blocked[order.peer]==true or order.delivery=="failed"or order.delivery=="blocked"
end
-- Returns true, or nil and the reason. The order becomes CANCELLED locally, leaves the limits and releases a
-- shopping list; a later answer of the crafter is reconciled in receiveStatus like a local expiry.
function O.Abandon(id)
    local order=O.orders[id]
    if not order then for _,row in pairs(O.orders)do if row.id==id then if order then return nil,"Auftrag ist mehrdeutig."end;order=row end end end
    if not order then return nil,"Auftrag nicht gefunden."end
    if not O.CanAbandon(order)then return nil,"Dieser Auftrag kann nicht lokal aufgegeben werden."end
    local now=A.Now();order.abandonedFrom=order.state;order.state="CANCELLED";order.localAbandoned=true;order.abandonedAt=now;order.delivery="abandoned";order.nextQuery=A.Clock()+300
    O.ops[order.key]=nil;rememberTerminal(order);dropOrder(order.key)
    if Z.MarkDirty then Z.MarkDirty("order")end;return true
end
local function receiveCreate(sender,wire,account)
    local f=Z.Network3.Unpack(wire);if not f or#f~=(account and 13 or 12)then return false end;local key=Z.ResolvePeerKey(sender);if not key or not Z.db.contacts[key]then return false end
    local id=f[1];local existing=O.Get(id,key,"incoming");if existing then if existing.peer==key and(existing.account==true)==account then sendStatus(existing,tonumber(f[12])or 0,"DUPLICATE");return true end;return false end
    local recipeID,itemID,quantity,materials,tip,created,expires,opSeq=tonumber(f[2]),tonumber(f[3]),tonumber(f[6]),tonumber(f[7]),tonumber(f[8]),tonumber(f[10]),tonumber(f[11]),tonumber(f[12])
    if not L.Text(id,32)or not id:match("^[%d%.]+$")or not L.Int(recipeID,1,10000000)or not L.Int(itemID,0,10000000)or not L.Text(f[4],96)or not L.Text(f[5],64,true)or not L.Int(quantity,1,100000)or not L.Int(materials,0,1)or not L.Int(tip,0,2147483646)or not L.Text(f[9],192,true)or not L.Int(created,1,4102444800)or not L.Int(expires,1,4102444800)or expires~=created+86400 or not L.Int(opSeq,1,2147483646)or created>A.Now()+300 or account and(not L.Text(f[13],113)or not ownCharacter(f[13]))then return false end
    -- An order that has already run out is not stored: it would only fill the history and raise a notification.
    if A.Now()>=expires then return false end
    local active,pair=0,0;for _,row in pairs(O.orders)do if not TERMINAL[row.state]then active=active+1;if row.peer==key then pair=pair+1 end end end;if active>=100 or pair>=5 then return false end
    local state=A.Now()>=expires and"EXPIRED"or"REQUESTED";local order={id=id,key=orderKey("incoming",key,id),direction="incoming",peer=key,recipeID=recipeID,itemID=itemID,recipeName=f[4],profession=L.ProfessionName(f[5]),quantity=quantity,materialsProvided=materials==1,tip=tip,note=f[9],createdAt=created,expires=expires,state=state,revision=1,operationSeq=opSeq,updatedAt=A.Now(),delivery="received"}
    if account then order.account,order.crafterTarget,order.crafter,order.requesterTarget=true,f[13],ownCharacter(f[13]),Z.db.contacts[key].target end
    setOrder(order);updateLock(order,true);sendStatus(order,opSeq,"OK");if Z.Notifications then Z.Notifications.Craft(order)end;if Z.MarkDirty then Z.MarkDirty("order")end;return true
end
-- The order of a guild member became COMPLETED at this character as the crafter: help for the weekly goal (once, the state
-- cannot become COMPLETED again).
local function countHelp(order)
    local S,P=Z.Social,Z.GuildProgress
    if not(S and P and P.OnHelp)or order.direction~="incoming"or order.account and order.crafter~=Z.me.key then return end
    if S.InGuildList(order.peer)then pcall(P.OnHelp)end
end
local function receiveOperation(sender,wire)
    local f=Z.Network3.Unpack(wire);if not f or#f~=4 then return false end;local key=Z.ResolvePeerKey(sender);local order=key and O.Get(f[1],key,"incoming");if not order or order.direction~="incoming"or order.peer~=key then return false end;updateLock(order)
    local opSeq,expected=tonumber(f[2]),tonumber(f[3]);if not L.Int(opSeq,1,2147483646)or not L.Int(expected,0,2147483646)then return false end
    local old=opsOf(order)[order.key]or(order.lastOpSeq and{receivedSeq=order.lastOpSeq,result=order.lastOpResult});if old and old.receivedSeq and old.receivedSeq>=opSeq then sendStatus(order,opSeq,old.result);return true end
    if expected~=order.revision then opsOf(order)[order.key]={receivedSeq=opSeq,result="STALE"};order.lastOpSeq,order.lastOpResult=opSeq,"STALE";sendStatus(order,opSeq,"STALE");return true end
    local allowed,nextState=validTransition(order.state,f[4],"requester");if not allowed then opsOf(order)[order.key]={receivedSeq=opSeq,result="INVALID"};order.lastOpSeq,order.lastOpResult=opSeq,"INVALID";sendStatus(order,opSeq,"INVALID");return true end
    local was=order.state;order.state=nextState;order.revision=order.revision+1;order.operationSeq=opSeq;order.updatedAt=A.Now();opsOf(order)[order.key]={receivedSeq=opSeq,result="OK"};order.lastOpSeq,order.lastOpResult=opSeq,"OK";sendStatus(order,opSeq,"OK");rememberTerminal(order);if nextState=="COMPLETED"and was~="COMPLETED"then countHelp(order)end;if Z.Notifications then Z.Notifications.Craft(order)end;if Z.MarkDirty then Z.MarkDirty("order")end;return true
end
local function receiveStatus(sender,wire)
    local f=Z.Network3.Unpack(wire);if not f or#f~=6 then return false end;local key=Z.ResolvePeerKey(sender);local order=key and O.Get(f[1],key,"outgoing");if not order or order.direction~="outgoing"then return false end
    -- An order with group also takes the answer of another character tied to its addressee (see trusted).
    local follow=order.peer~=key;if follow and(not order.group or not trusted(order,key))then return false end
    local opSeq,revision,updated=tonumber(f[2]),tonumber(f[5]),tonumber(f[6]);if not L.Int(opSeq,0,2147483646)or not L.Int(revision,0,2147483646)or not L.Int(updated,1,4102444800)then return false end
    if not STATES[f[4]]or(f[3]~="OK"and f[3]~="DUPLICATE"and f[3]~="STALE"and f[3]~="INVALID")or updated>A.Now()+300 then return false end
    local previous=order.state;local provisional=order.localExpired or order.localAbandoned
    local knownState=order.localExpired and(order.expiredFrom or"REQUESTED")or order.localAbandoned and order.abandonedFrom or order.state
    local equivalent=revision==order.revision and(f[4]==knownState or order.localExpired and f[4]=="EXPIRED")and updated==order.updatedAt
    -- Only the crafter owns revisions. Local request expiry is provisional;
    -- never ACK a revision that was discarded, or the owner stops retrying it.
    if not equivalent then
        if revision<=order.revision or(TERMINAL[order.state]and not provisional)then return false end
        if not TERMINAL[f[4]]and not O.orders[order.key]and L.Count(O.orders)>=MAX_RETAINED_ACTIVE then return false end
        order.state=f[4];order.revision=revision;order.updatedAt=updated;order.localExpired=nil;order.localExpiredAt=nil;order.expiredFrom=nil;order.localAbandoned,order.abandonedFrom,order.abandonedAt=nil,nil,nil
        if order.state=="REQUESTED"and A.Now()>=order.expires then order.state="EXPIRED";order.localExpired=true end
        if not TERMINAL[order.state]then setOrder(order);Z.db.craftOrderHistory[order.key]=nil end
    end
    if follow then order.peer=key end
    if f[4]=="EXPIRED"then order.localExpired=nil;order.localExpiredAt=nil;order.expiryConfirmed=true end
    if order.state~=previous and Z.Notifications then Z.Notifications.Craft(order)end
    local pending=O.ops[order.key];if pending and pending.opSeq==opSeq then O.ops[order.key]=nil end;order.delivery=(f[3]=="OK"or f[3]=="DUPLICATE")and"confirmed"or string.lower(f[3]);order.nextQuery=A.Clock()+((order.localExpired or order.localAbandoned)and 300 or 60);rememberTerminal(order)
    local target=contactTarget(order.peer);if target then Z.Network3.QueueDirect(target,"OA",Z.Network3.Pack({order.id,revision}),100,"ORDERACK:"..order.key)end;if Z.MarkDirty then Z.MarkDirty("order")end;return true
end
local function receiveQuery(sender,wire)
    local f=Z.Network3.Unpack(wire);if not f or#f~=1 then return false end;local key=Z.ResolvePeerKey(sender);local order=key and O.Get(f[1],key,"incoming")
    if not order or order.peer~=key or order.direction~="incoming"then return false end;updateLock(order);sendStatus(order,order.operationSeq or 0,"OK");return true
end
function O.OnPeerOnline(key,session)
    if Z.db.blocked[key]then return end
    if O.syncedSessions[key]==session then return end;O.syncedSessions[key]=session
    local target=contactTarget(key);if not target then return end
    local sent=0
    for _,source in ipairs({O.orders,Z.db.craftOrderHistory})do for id,order in pairs(source)do
        if(order.peer==key or order.group and routeKey(order)==key)and order.direction=="outgoing"and(not TERMINAL[order.state]or order.localExpired or order.localAbandoned)then
            order.nextQuery=A.Clock()
            if sent<5 then local queued=Z.Network3.QueueDirect(target,"OQ",Z.Network3.Pack({order.id}),90,"ORDERQUERY:"..id);if queued then sent=sent+1;order.nextQuery=A.Clock()+((order.localExpired or order.localAbandoned)and 300 or 60)else O.syncedSessions[key]=nil end end
        end
    end end
end
function O.Receive(sender,kind,wire)
    local key=Z.ResolvePeerKey(sender);if not key or Z.db.blocked[key]then return false end
    if kind=="OC"then return receiveCreate(sender,wire,false)elseif kind=="OD"then return receiveCreate(sender,wire,true)elseif kind=="OO"then return receiveOperation(sender,wire)elseif kind=="OS"then return receiveStatus(sender,wire)elseif kind=="OQ"then return receiveQuery(sender,wire)
    elseif kind=="OA"then
        local f=Z.Network3.Unpack(wire);if not f or#f~=2 then return false end
        local order=O.Get(f[1],key,"incoming");local revision=tonumber(f[2])
        if order and L.Int(revision,0,2147483646)and revision==order.revision then order.statusPending=false;return true end
    end
    return false
end
function O.Block(key)
    for id,order in pairs(O.orders)do if order.peer==key then opsOf(order)[id]=nil;order.statusPending=false;order.delivery="blocked";updateLock(order)end end
    O.syncedSessions[key]=nil
end
function O.Tick()
    local clock,now=A.Clock(),A.Now()
    for id in pairs(O.ops)do if not O.orders[id]then O.ops[id]=nil end end
    for id in pairs(O.account.ops)do if not O.orders[id]then O.account.ops[id]=nil end end
    for id,op in pairs(O.ops)do if op.wire and clock>=(op.next or 0)then
        local order=O.orders[id]
        if not order or TERMINAL[order.state]or Z.db.blocked[order.peer]or not contactTarget(order.peer)then O.ops[id]=nil
        elseif op.attempts>=3 then order.delivery="failed";O.ops[id]=nil
        elseif routeKey(order)then
            local queued=Z.Network3.QueueDirect(order.group and contactTarget(routeKey(order))or op.target,op.kind,op.wire,95,"ORDER:"..id..":"..op.opSeq)
            if queued then op.attempts=op.attempts+1;op.next=clock+20 else order.delivery="queued";op.next=clock+2 end
        else order.delivery="offline";op.next=clock+20 end
    end end
    local queried=0
    for id,order in pairs(O.orders)do
        if order.account and not TERMINAL[order.state]then updateLock(order)end
        if(order.state=="ACCEPTED"or order.state=="READY")and now-(order.updatedAt or order.createdAt)>=O.STALE_AFTER then
            local from=order.state;order.state="EXPIRED";opsOf(order)[id]=nil
            if order.direction=="incoming"then order.updatedAt=now;order.revision=order.revision+1;order.statusAttempts=0;sendStatus(order,0,"OK")
            else order.localExpired=true;order.expiredFrom=from;order.expiryConfirmed=nil;order.localExpiredAt=now;order.nextQuery=clock end
            rememberTerminal(order);if Z.Notifications then Z.Notifications.Craft(order)end;Z.MarkDirty("order")
        end
        if order.state=="REQUESTED"and now>=order.expires then
            order.state="EXPIRED";opsOf(order)[id]=nil
            if order.direction=="incoming"then order.updatedAt=now;order.revision=order.revision+1;order.statusAttempts=0;sendStatus(order,0,"OK")
            else order.localExpired=true;order.expiryConfirmed=nil;order.localExpiredAt=now;order.nextQuery=clock end
            rememberTerminal(order);if Z.Notifications then Z.Notifications.Craft(order)end;Z.MarkDirty("order")
        end
        if order.direction=="incoming"and order.statusPending and clock>=(order.statusRetry or 0)and Z.IsOnline(order.peer)then sendStatus(order,order.operationSeq or 0,"OK")end
        if order.direction=="outgoing"and not TERMINAL[order.state]and clock>=(order.nextQuery or 0)and queried<4 then
            local routed=routeKey(order);local target=routed and contactTarget(routed)
            if target then Z.Network3.QueueDirect(target,"OQ",Z.Network3.Pack({order.id}),90,"ORDERQUERY:"..id);order.nextQuery=clock+60;queried=queried+1 elseif order.group then order.nextQuery=clock+10 end
        end
        if TERMINAL[order.state]and(not order.statusPending or now-order.updatedAt>=300)then rememberTerminal(order);dropOrder(id);opsOf(order)[id]=nil end
    end
    -- Reconcile archived requester timeouts too, including after a reload. The
    -- oldest due query wins so large archives cannot starve their later rows.
    if clock>=O.nextHistoryQuery then
        O.nextHistoryQuery=clock+1;local due
        for _,order in pairs(Z.db.craftOrderHistory)do
            if(order.localExpired or order.localAbandoned)and clock>=(order.nextQuery or 0)and(not due or(order.nextQuery or 0)<(due.nextQuery or 0))and not O.orders[order.key]and not Z.db.blocked[order.peer]and routeKey(order)then due=order end
        end
        if due then local queued=Z.Network3.QueueDirect(contactTarget(routeKey(due)),"OQ",Z.Network3.Pack({due.id}),90,"ORDERQUERY:"..due.key);due.nextQuery=clock+(queued and 300 or 2)end
    end
    if clock>=O.nextPrune then O.nextPrune=clock+60;pruneHistory(now)end
end
function O.List(direction)local out={};local seen={};for _,source in ipairs({O.orders,Z.db.craftOrderHistory,O.account.history})do for id,order in pairs(source)do if not seen[id]and(not direction or order.direction==direction)then out[#out+1]=order;seen[id]=true end end end;table.sort(out,function(a,b)return(a.updatedAt or 0)>(b.updatedAt or 0)end);return out end
return O

local Z,L,A=ZenialCommunity,ZenialCommunity.Logic,ZenialCommunity.Adapter
local Y={}
Z.RecipeSync=Y

-- Recipe list exchange. This part is pure: wire format (kinds KI/KJ/KQ/KS/KB, all through Network3.Pack, first field the
-- schema "1") and the lists of the player's own characters. Only IDs travel; names are resolved by the receiving client.
Y.SCHEMA="1"
Y.MAX_CHARACTERS=11 -- the sender and up to ten alts
Y.PAGE_BYTES=3600
local TIME_MAX=4102444800

local PROFESSION_IDS={}
for id,name in pairs(L.PROFESSION_NAMES)do PROFESSION_IDS[name]=id end

local function pack(values)return Z.Network3.Pack(values)end
local function unpack(wire)return type(wire)=="string"and Z.Network3.Unpack(wire)or nil end
-- Plain decimal text only (no sign, no fraction, no spaces).
local function number(text,min,max)
    if type(text)~="string"or#text>10 or not text:match("^%d+$")then return nil end
    local n=tonumber(text)
    return L.Int(n,min,max)and n or nil
end
local function flag(text)if text=="0"then return false elseif text=="1"then return true end end
local function requestID(value)return type(value)=="string"and L.Text(value,32)and not value:find("[\t\n\r]")end
local function target(value)return type(value)=="string"and L.Identity(value)~=nil end

-- ===== Index (KI request, KJ answer) =====
local function listText(list)
    return list.professionID..":"..list.count..":"..list.digest..":"..list.scanAt..":"..(list.complete and"1"or"0")
end
function Y.EncodeIndex(id,index)
    local out={Y.SCHEMA,id,0}
    local n=0
    for _,character in ipairs(type(index)=="table"and index or{})do
        if n>=Y.MAX_CHARACTERS then break end
        local texts={}
        for _,list in ipairs(character.lists or{})do texts[#texts+1]=listText(list)end
        out[#out+1]=character.target;out[#out+1]=table.concat(texts,";");n=n+1
    end
    out[3]=tostring(n)
    return pack(out)
end
local function decodeList(text)
    local pid,count,digest,scanAt,complete=text:match("^(%d+):(%d+):(%d+):(%d+):([01])$")
    pid=number(pid,1,100000)
    if not pid or not L.PROFESSION_NAMES[pid]or not digest or#digest>10 then return nil end
    count,scanAt=number(count,0,L.MAX_RECIPES_PER_PROFESSION),number(scanAt,0,TIME_MAX)
    if not count or not scanAt then return nil end
    return{professionID=pid,count=count,digest=digest,scanAt=scanAt,complete=flag(complete)}
end
function Y.DecodeIndex(wire)
    local f=unpack(wire)
    if not f or f[1]~=Y.SCHEMA or not requestID(f[2])then return nil end
    local n=number(f[3],0,Y.MAX_CHARACTERS)
    if not n or#f~=3+2*n then return nil end
    local characters={}
    for i=1,n do
        local name,texts=f[2+2*i],f[3+2*i]
        if not target(name)or#texts>1024 then return nil end
        local lists,seen={},{}
        if texts~=""then
            for text in(texts..";"):gmatch("([^;]*);")do
                local list=decodeList(text)
                if not list or seen[list.professionID]then return nil end
                seen[list.professionID]=true;lists[#lists+1]=list
            end
        end
        characters[i]={target=name,lists=lists}
    end
    return{id=f[2],characters=characters}
end

-- ===== Page (KS answer to KQ) =====
-- list: {rows,count,digest,scanAt,complete} as from Y.OwnList. Returns the wire and the offset of the next recipe.
function Y.EncodePage(id,name,professionID,offset,list)
    local rows={}
    for row in((list.rows or"")..";"):gmatch("([^;]*);")do if row~=""then rows[#rows+1]=row end end
    local total=#rows
    if type(offset)~="number"or offset<0 then offset=0 end
    offset=math.min(offset,total)
    local head={Y.SCHEMA,id,name,tostring(professionID),tostring(offset),tostring(total),list.digest,tostring(list.scanAt),list.complete and"1"or"0",""}
    -- Rows contain only digits and "/:,;", which Network3 does not escape, so their text length is their wire length.
    local used=#pack(head)
    local last=offset
    while last<total and(last==offset or used+1+#rows[last+1]<=Y.PAGE_BYTES)do
        used=used+(last==offset and 0 or 1)+#rows[last+1];last=last+1
    end
    head[10]=table.concat(rows,";",offset+1,last)
    return pack(head),last
end
function Y.DecodePage(wire)
    local f=unpack(wire)
    if not f or#f~=10 or f[1]~=Y.SCHEMA or not requestID(f[2])or not target(f[3])then return nil end
    local pid=number(f[4],1,100000)
    if not pid or not L.PROFESSION_NAMES[pid]then return nil end
    local offset,total=number(f[5],0,L.MAX_RECIPES_PER_PROFESSION),number(f[6],0,L.MAX_RECIPES_PER_PROFESSION)
    local scanAt,complete=number(f[8],0,TIME_MAX),flag(f[9])
    if not offset or not total or not scanAt or complete==nil or not f[7]:match("^%d+$")or#f[7]>10 then return nil end
    local recipes=Z.RecipeCache.Unpack(f[10])
    if not recipes or offset+#recipes>total then return nil end
    return{id=f[2],target=f[3],professionID=pid,offset=offset,total=total,digest=f[7],scanAt=scanAt,complete=complete,recipes=recipes}
end

-- ===== Own lists =====
local function profile(key)
    if Z.db and key==Z.storageKey then return Z.db end
    local all=type(ZenialCommunityDB)=="table"and ZenialCommunityDB.characters;local p=type(all)=="table"and all[key]
    return type(p)=="table"and p or nil
end
local function stateFor(p,name)
    local at
    for state,value in pairs(type(p.recipeStates)=="table"and p.recipeStates or{})do
        if L.ProfessionName(state)==name and type(value)=="table"then
            return L.Int(value.at,1,TIME_MAX)and value.at or 0,value.complete==true
        end
    end
    for state,value in pairs(type(p.recipeScans)=="table"and p.recipeScans or{})do
        if L.ProfessionName(state)==name and L.Int(value,1,TIME_MAX)then at=value end
    end
    return at or 0,false
end
-- One character: lists with count>0 sorted by profession ID, rows included.
local function listsOf(p)
    local byID={}
    for _,row in ipairs(type(p.recipes)=="table"and p.recipes or{})do
        if type(row)=="table"and type(row.profession)=="string"then
            local name=L.ProfessionName(row.profession);local pid=PROFESSION_IDS[name]
            if pid then
                byID[pid]=byID[pid]or{name=name,recipes={}}
                local recipes=byID[pid].recipes;recipes[#recipes+1]=row
            end
        end
    end
    local ids={};for pid in pairs(byID)do ids[#ids+1]=pid end
    table.sort(ids)
    local out={}
    for _,pid in ipairs(ids)do
        local rows,count=Z.RecipeCache.Pack(byID[pid].recipes)
        if count>0 then
            local scanAt,complete=stateFor(p,byID[pid].name)
            out[#out+1]={professionID=pid,count=count,digest=Z.RecipeCache.Digest(rows),scanAt=scanAt,complete=complete,rows=rows}
        end
    end
    return out
end
local function collect()
    local db=Z.db
    if not db or not db.visible or not Z.me or not Z.account or type(Z.account.characters)~="table"then return{}end
    local out={}
    -- The sender always comes first, also without lists of its own: the receiver tells its alts from it by position.
    if not target(Z.me.target)then return{}end
    out[1]={target=Z.me.target,key=Z.storageKey,lists=listsOf(db)}
    local alts={}
    for key,c in pairs(Z.account.characters)do
        if type(c)=="table"and key~=Z.storageKey and key~=Z.accountCharacterKey and c.realm==Z.me.realm and c.faction==Z.me.faction and target(c.target)then
            alts[#alts+1]={key=key,target=c.target}
        end
    end
    table.sort(alts,function(a,b)if a.target~=b.target then return a.target<b.target end return a.key<b.key end)
    local taken=0
    for _,alt in ipairs(alts)do
        if taken>=Y.MAX_CHARACTERS-1 then break end -- at most ten alts, whether or not the current character has lists
        local p=profile(alt.key)
        local lists=p and listsOf(p)or{}
        if#lists>0 then out[#out+1]={target=alt.target,key=alt.key,lists=lists};taken=taken+1 end
    end
    return out
end
-- Packing every list is costly: keep the result until the recipe revision, the sharing switches or the set of own characters change.
local memo
local function cached()
    local db=Z.db;local characters=0
    for _ in pairs(Z.account and type(Z.account.characters)=="table"and Z.account.characters or{})do characters=characters+1 end
    local rev,visible=db and db.recipeRev,db and db.visible
    if not memo or memo.db~=db or memo.me~=Z.me or memo.rev~=rev or memo.visible~=visible or memo.characters~=characters then
        memo={db=db,me=Z.me,rev=rev,visible=visible,characters=characters,full=collect()}
    end
    return memo.full
end
-- {{target,key,lists={{professionID,count,digest,scanAt,complete}}}}; empty while the profile is hidden.
function Y.OwnIndex()
    local out={}
    for i,character in ipairs(cached())do
        local lists={}
        for j,list in ipairs(character.lists)do lists[j]={professionID=list.professionID,count=list.count,digest=list.digest,scanAt=list.scanAt,complete=list.complete}end
        out[i]={target=character.target,key=character.key,lists=lists}
    end
    return out
end
-- {rows,count,digest,scanAt,complete} for a character and profession that Y.OwnIndex lists.
function Y.OwnList(name,professionID)
    if type(name)~="string"or type(professionID)~="number"then return nil end
    for _,character in ipairs(cached())do
        if character.target==name then
            for _,list in ipairs(character.lists)do
                if list.professionID==professionID then return{rows=list.rows,count=list.count,digest=list.digest,scanAt=list.scanAt,complete=list.complete}end
            end
        end
    end
    return nil
end

-- ===== Exchange =====
-- Requester: one open request at a time (KI -> KJ, then KQ -> KS per page), started in the background once per session of
-- a member and again when its recipe revision changes. Responder: one page per SERVE_GAP over all requesters, "busy" (KB)
-- for the rest. Both stay silent in combat and inside instances. Everything is bounded by the contact list.
Y.START_DELAY=90;Y.REQUEST_GAP=8;Y.TIMEOUT=45;Y.SERVE_GAP=6;Y.BUSY_RETRY=60;Y.TRIES=3;Y.PRIORITY_REQUEST=30;Y.PRIORITY_REPLY=25
Y.startAt=math.huge -- set by Y.Initialize
local LEGACY_FRESH=600
local LEGACY_TIMEOUT=60
local S

local function reset()
    S={fetched={},stale={},failed={},tries={},retryAt={},supports={},touched={},lastKI={},legacy={},served=0,queued=0,gapUntil=0,serveAt=0,nextScan=0,sweepAt=0,lastTick=A.Clock()}
end
reset()
local function cache()return Z.RecipeCache end
local function paused()return A.Call(InCombatLockdown)==true or not A.OpenWorld()end
local function sendWire(key,kind,wire,priority,dedupe)
    local contact=Z.db and Z.db.contacts[key]
    if not contact or type(wire)~="string"then return nil end
    return Z.Network3.QueueDirect(contact.target,kind,wire,priority,dedupe)
end
local function send(key,kind,values,priority,dedupe)return sendWire(key,kind,pack(values),priority,dedupe)end
local function busy(key,id,seconds)return send(key,"KB",{Y.SCHEMA,id,tostring(seconds or Y.BUSY_RETRY)},Y.PRIORITY_REPLY,"KB:"..key)end
-- A contact that is not blocked, not us and not one of our own characters.
local function contactOf(sender)
    local key=Z.ResolvePeerKey(sender)
    if not key or not Z.me or key==Z.me.key or not Z.db.contacts[key]or Z.db.blocked[key]then return nil end
    return key,Z.db.contacts[key],Z.db.peers[key]
end
local function ownCharacter(key)return Z.account and type(Z.account.characters)=="table"and Z.account.characters[key]~=nil end

function Y.Initialize()
    reset();Y.startAt=A.Clock()+Y.START_DELAY;memo=nil
end

-- ----- Requester -----
local function abort(failed)
    local a=S.active;if not a then return end
    S.active=nil;S.gapUntil=A.Clock()+Y.REQUEST_GAP
    if failed then S.failed[a.key]=a.session end
end
-- No answer, or the member went offline in between: one lost message must not cost the list for the whole session. Asked
-- again after one, then two minutes; the third time in a session counts as failed.
local function interrupted()
    local a=S.active;local t=S.tries[a.key]
    if not t or t.session~=a.session then t={session=a.session,n=0};S.tries[a.key]=t end
    t.n=t.n+1
    if t.n<Y.TRIES then S.retryAt[a.key]=A.Clock()+Y.BUSY_RETRY*t.n end
    abort(t.n>=Y.TRIES)
end
local function finish(a)
    S.active=nil;S.gapUntil=A.Clock()+Y.REQUEST_GAP
    S.fetched[a.key]=a.session;S.stale[a.key]=nil;S.tries[a.key]=nil
    if cache().revision~=a.revision then Z.MarkDirty("profession")end
end
local function askPage(a)
    local t=a.task
    if not send(a.key,"KQ",{Y.SCHEMA,a.id,t.target,tostring(t.professionID),tostring(t.offset)},Y.PRIORITY_REQUEST,"KQ:"..a.key)then
        S.retryAt[a.key]=A.Clock()+Y.BUSY_RETRY;abort(false);return
    end
    a.phase="page";a.deadline=A.Clock()+Y.TIMEOUT
end
local function nextTask(a)
    a.task=table.remove(a.tasks,1)
    if not a.task then finish(a);return end
    a.task.offset=0;a.task.recipes={}
    askPage(a)
end
-- The reporter's linked main, if it states one.
local function mainOf(key)
    local peer=Z.db.peers[key];local main=peer and type(peer.data)=="table"and peer.data.linkMain
    return type(main)=="string"and L.Identity(main)or nil
end
-- A member we know who states another main than the reporter cannot be this reporter's alt.
local function conflicting(altKey,reporterKey)
    if not Z.db.contacts[altKey]then return false end
    local a,b=mainOf(altKey),mainOf(reporterKey)
    return a~=nil and b~=nil and a~=b
end
-- Takes the announced lists of the reporter and of its alts: refreshes equal ones, queues the differing ones, drops the rest.
local function takeIndex(a,index)
    local key,store=a.key,cache()
    local tasks,listed={},{}
    for i,character in ipairs(index.characters)do
        local memberKey,source,via=key,"direct",nil
        if i>1 then
            memberKey=L.ScopeKey(character.target,Z.me.realm,Z.me.faction)
            if memberKey==key or memberKey==Z.me.key or ownCharacter(memberKey)or conflicting(memberKey,key)then memberKey=nil end
            source,via="account",key
        end
        for _,list in ipairs(memberKey and character.lists or{})do
            if list.count>0 then
                listed[memberKey.."\0"..list.professionID]=true
                local old=store.Get(memberKey,list.professionID)
                local nowAt=A.Now()
                if old and old.digest==list.digest then
                    old.receivedAt=nowAt
                    if source=="direct"then old.source,old.via,old.names,old.scanAt,old.complete="direct",nil,nil,list.scanAt,list.complete
                    elseif old.source=="account"then old.via,old.target,old.scanAt,old.complete=via,character.target,list.scanAt,list.complete end
                elseif source=="account"and old and old.source=="direct"and list.scanAt<=old.scanAt then -- the direct list wins unless the report is newer
                else
                    tasks[#tasks+1]={memberKey=memberKey,target=character.target,professionID=list.professionID,count=list.count,digest=list.digest,
                        scanAt=list.scanAt,complete=list.complete,source=source,via=via,name=source=="account"and character.target or nil}
                end
            end
        end
    end
    -- Lists of the member itself that its directory no longer names, and lists that came through it and are not named.
    local drop={}
    for professionID,entry in pairs(store.Lists(key))do
        if entry.source~="account"and not listed[key.."\0"..professionID]then drop[#drop+1]=professionID end
    end
    for _,professionID in ipairs(drop)do store.Remove(key,professionID)end
    store.RemoveVia(key,listed)
    a.tasks=tasks;nextTask(a)
end
local function storeList(task,rows,count)
    local store=cache()
    if task.source=="account"then
        local old=store.Get(task.memberKey,task.professionID)
        if old and old.source=="direct"and not(task.scanAt>old.scanAt)then return end
    end
    store.Put(task.memberKey,task.professionID,{rows=rows,count=count,scanAt=task.scanAt,complete=task.complete,source=task.source,via=task.via,target=task.name,receivedAt=A.Now(),usedAt=A.Now()})
end
local function takePage(a,page)
    local task=a.task
    if a.phase~="page"or not task or page.id~=a.id or L.Identity(page.target)~=L.Identity(task.target)or page.professionID~=task.professionID or page.offset~=task.offset then return false end
    -- A list that changed under us, or a page without progress, ends this request for the session (never loops).
    if page.digest~=task.digest or page.total~=task.count or#page.recipes==0 and task.offset<task.count then abort(true);return false end
    for _,recipe in ipairs(page.recipes)do task.recipes[#task.recipes+1]=recipe end
    task.offset=task.offset+#page.recipes
    if task.offset<task.count then
        -- Leave the responder its serve gap before asking for the next page.
        a.phase="wait";a.sendAt=A.Clock()+Y.REQUEST_GAP;a.deadline=a.sendAt+Y.TIMEOUT
        return true
    end
    local rows,count=cache().Pack(task.recipes)
    if count==task.count and cache().Digest(rows)==task.digest then storeList(task,rows,count);nextTask(a)else abort(true);return false end
    return true
end
local function eligible(key,peer)
    return peer and peer.cap30 and peer.session and not Z.db.blocked[key]and not ownCharacter(key)and Z.IsOnline(key)
        and S.failed[key]~=peer.session and(S.retryAt[key]or 0)<=A.Clock()and(S.fetched[key]~=peer.session or S.stale[key])
end
local function scan()
    local pick,waiting
    waiting=0
    for key in pairs(Z.db.contacts)do
        local peer=Z.db.peers[key]
        if not S.touched[key]and next(cache().Lists(key))then cache().Touch(key,A.Now());S.touched[key]=true end
        -- The smallest key first: a stable order without sorting the whole contact list on every pass.
        if key~=Z.me.key and eligible(key,peer)then waiting=waiting+1;if not pick or key<pick then pick=key end end
    end
    S.queued=waiting
    -- Nobody to ask: look again later, not every second.
    if not pick then S.nextScan=A.Clock()+5;return end
    local peer=Z.db.peers[pick];local id=L.NextID(Z.db,A.Now())
    if not send(pick,"KI",{Y.SCHEMA,id},Y.PRIORITY_REQUEST,"KI:"..pick)then S.retryAt[pick]=A.Clock()+Y.BUSY_RETRY;return end
    S.active={key=pick,session=peer.session,id=id,phase="index",deadline=A.Clock()+Y.TIMEOUT,revision=cache().revision}
end

-- ----- Legacy fallback (old clients: CQ/CS catalogs, with names) -----
local function hasProfession(peer,professionID)
    for _,id in ipairs(peer.presence and peer.presence.professionIDs or{})do if id==professionID then return true end end
    for _,p in ipairs(peer.data and peer.data.professions or{})do if p.id==professionID then return true end end
    return false
end
function Y.Supports(key)
    local peer=Z.db and Z.db.peers[key]
    return peer~=nil and S.supports[key]~=nil and S.supports[key]==peer.session
end
-- Queues the old catalog of this profession for every online member without the new exchange and without a fresh list.
function Y.RequestLegacy(professionID)
    if not Z.db or type(professionID)~="number"or not L.PROFESSION_NAMES[professionID]then return 0 end
    local keys={}
    for key in pairs(Z.db.contacts)do keys[#keys+1]=key end
    table.sort(keys)
    local added=0
    for _,key in ipairs(keys)do
        local peer=Z.db.peers[key]
        local queued=S.legacyActive and S.legacyActive.key==key and S.legacyActive.professionID==professionID
        for _,item in ipairs(S.legacy)do if item.key==key and item.professionID==professionID then queued=true end end
        local entry=cache().Get(key,professionID)
        local fresh=entry and not S.stale[key]and A.Now()-entry.receivedAt<LEGACY_FRESH
        if not queued and not fresh and peer and key~=Z.me.key and not Z.db.blocked[key]and not ownCharacter(key)and #S.legacy<64
            and Z.IsOnline(key)and hasProfession(peer,professionID)and not Y.Supports(key)then
            S.legacy[#S.legacy+1]={key=key,professionID=professionID};added=added+1
        end
    end
    return added
end
-- A finished old catalog goes into the cache (called from the engine when a page arrives).
function Y.CatalogUpdated(key,profession)
    local byProfession=Z.db and Z.db.recipeCatalogs and Z.db.recipeCatalogs[key]
    local catalog=byProfession and byProfession[profession]
    if not catalog or not catalog.complete or catalog.absorbed then return end
    local professionID=PROFESSION_IDS[L.ProfessionName(profession)]
    if not professionID then return end
    local recipes,names={},{}
    for _,r in ipairs(catalog.results or{})do
        if type(r)=="table"then
            recipes[#recipes+1]={id=r.id,itemID=r.itemID or 0,materials=r.materials or""}
            if type(r.name)=="string"and r.name~=""and not r.name:find("[\r\n]")and L.Int(r.id,1,10000000)then names[#names+1]=r.id.."="..r.name end
        end
    end
    local rows,count=cache().Pack(recipes)
    if count==0 then return end
    catalog.absorbed=true
    if cache().Put(key,professionID,{rows=rows,count=count,scanAt=L.Int(catalog.at,0,TIME_MAX)and catalog.at or 0,complete=true,source="legacy",
        names=table.concat(names,"\n"),receivedAt=A.Now(),usedAt=A.Now()})then
        S.stale[key]=nil;Z.MarkDirty("profession")
    end
end
local function legacyTick(t)
    local current=S.legacyActive
    if current then
        local byProfession=Z.db.recipeCatalogs and Z.db.recipeCatalogs[current.key]
        local catalog=byProfession and byProfession[current.profession]
        if t>=current.deadline or not Z.IsOnline(current.key)or not catalog or catalog.complete then S.legacyActive=nil end
        return
    end
    local item=table.remove(S.legacy,1)
    if not item then return end
    local profession=L.PROFESSION_NAMES[item.professionID]
    if profession and Z.IsOnline(item.key)and Z.RequestRecipeCatalog(item.key,profession)then
        S.legacyActive={key=item.key,professionID=item.professionID,profession=L.ProfessionName(profession),deadline=t+LEGACY_TIMEOUT}
    end
end

-- ----- Housekeeping -----
-- Lists of members that left the contacts or that report no professions any more fall away.
local function sweep()
    local store=type(ZenialCommunityDB)=="table"and ZenialCommunityDB.recipeCache
    local all=type(store)=="table"and type(store.lists)=="table"and store.lists
    if not all then return end
    local gone,vias={},{}
    for memberKey,byProfession in pairs(all)do
        for _,entry in pairs(type(byProfession)=="table"and byProfession or{})do
            if type(entry)=="table"then
                if entry.source=="account"then
                    if type(entry.via)=="string"and not Z.db.contacts[entry.via]then vias[entry.via]=true end
                elseif not Z.db.contacts[memberKey]then gone[memberKey]=true end
            end
        end
    end
    local before=cache().revision
    -- A profession that a member we know directly no longer reports loses its list. Lists reported through the member
    -- are not judged here: a character without professions can still report its alts, and its directory decides.
    for key,peer in pairs(Z.db.peers)do
        local ids=Z.db.contacts[key]and peer.presence and peer.presence.professionIDs
        if type(ids)=="table"and all[key]then
            local has={};for _,id in ipairs(ids)do has[id]=true end
            local drop={}
            for professionID,entry in pairs(cache().Lists(key))do
                if type(entry)=="table"and entry.source~="account"and not has[professionID]then drop[#drop+1]=professionID end
            end
            for _,professionID in ipairs(drop)do cache().Remove(key,professionID)end
        end
    end
    for key in pairs(gone)do cache().Remove(key)end
    for key in pairs(vias)do cache().RemoveVia(key)end
    if cache().revision~=before then Z.MarkDirty("profession")end
end

function Y.Tick()
    if not Z.db or not Z.me then return end
    local t=A.Clock();local elapsed=math.max(0,math.min(2,t-S.lastTick));S.lastTick=t
    local isPaused=paused();S.paused=isPaused
    local a=S.active
    if a then
        local peer=Z.db.peers[a.key]
        if not Z.db.contacts[a.key]or Z.db.blocked[a.key]or not peer or peer.session~=a.session then abort(false)
        elseif not Z.IsOnline(a.key)then interrupted()
        elseif isPaused then a.deadline=a.deadline+elapsed;if a.sendAt then a.sendAt=a.sendAt+elapsed end
        elseif a.phase=="wait"then if t>=a.sendAt then askPage(a)end
        elseif t>=a.deadline then interrupted()end
    end
    if not isPaused and not S.active and t>=Y.startAt and t>=S.gapUntil and t>=S.nextScan then S.nextScan=t+1;scan()end
    legacyTick(t)
    if t>=S.sweepAt then S.sweepAt=t+20;sweep()end
end
-- The member's recipe revision changed: ask again, delete nothing. Unfinished old-style catalogs of the member are dropped.
function Y.MarkStale(key)
    if type(key)~="string"then return end
    S.stale[key]=true;S.failed[key]=nil;S.retryAt[key]=nil;S.tries[key]=nil
    if S.active and S.active.key==key then abort(false)end
    if Z.db and Z.db.recipeCatalogs then Z.db.recipeCatalogs[key]=nil end
end
function Y.Status()
    return{queued=S.queued+#S.legacy,active=S.active~=nil or S.legacyActive~=nil,paused=S.paused==true,served=S.served}
end

-- ----- Receiving -----
local function decodeFields(wire,count)
    local f=unpack(wire)
    if not f or#f~=count or f[1]~=Y.SCHEMA or not requestID(f[2])then return nil end
    return f
end
local function onRequest(key,wire)
    local f=decodeFields(wire,2);if not f then return false end
    local t=A.Clock()
    if paused()or t<(S.lastKI[key]or 0)+2 then busy(key,f[2]);return true,false end
    S.lastKI[key]=t
    sendWire(key,"KJ",Y.EncodeIndex(f[2],Y.OwnIndex()),Y.PRIORITY_REPLY,"KJ:"..key)
    return true,false
end
local function onPageRequest(key,wire)
    local f=decodeFields(wire,5);if not f or not target(f[3])then return false end
    local professionID,offset=number(f[4],1,100000),number(f[5],0,L.MAX_RECIPES_PER_PROFESSION)
    if not professionID or not L.PROFESSION_NAMES[professionID]or not offset then return false end
    if paused()then busy(key,f[2]);return true,false end
    local list=Y.OwnList(f[3],professionID)
    if not list then return false end
    local t=A.Clock()
    if t<S.serveAt then busy(key,f[2]);return true,false end
    local page=Y.EncodePage(f[2],f[3],professionID,offset,list)
    if not sendWire(key,"KS",page,Y.PRIORITY_REPLY,"KS:"..key)then busy(key,f[2]);return true,false end
    S.serveAt=t+Y.SERVE_GAP;S.served=S.served+1
    return true,false
end
local function onBusy(key,wire)
    local f=decodeFields(wire,3);local a=S.active
    local seconds=f and number(f[3],0,86400)
    if not seconds or not a or a.key~=key or a.id~=f[2]then return false end
    S.retryAt[key]=A.Clock()+math.min(math.max(seconds,Y.BUSY_RETRY),3600);abort(false)
    return true,false
end
-- sender: the whisper sender; returns true when the message was meant for us (false = ignored).
function Y.Receive(sender,kind,wire)
    if not Z.db or type(sender)~="string"or type(wire)~="string"then return false end
    local key,_,peer=contactOf(sender)
    if not key then return false end
    if kind=="KI"then return onRequest(key,wire)
    elseif kind=="KQ"then return onPageRequest(key,wire)
    elseif kind=="KB"then return onBusy(key,wire)end
    local a=S.active
    if not a or a.key~=key or not peer or peer.session~=a.session then return false end
    if kind=="KJ"then
        local index=a.phase=="index"and Y.DecodeIndex(wire)
        if not index or index.id~=a.id then return false end
        local first=index.characters[1]
        if first and L.Identity(first.target)~=L.Identity(Z.db.contacts[key].target)then return false end
        S.supports[key]=a.session
        takeIndex(a,index)
        return true,false
    elseif kind=="KS"then
        local page=Y.DecodePage(wire)
        if not page or not takePage(a,page)then return false end
        return true,false
    end
    return false
end

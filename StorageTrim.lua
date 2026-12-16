local Z,L,A=ZenialCommunity,ZenialCommunity.Logic,ZenialCommunity.Adapter
local T={}
Z.StorageTrim=T

-- What the saved variables keep: the record of the character is written without runtime fields (peers reduced to the
-- fields Logic.Load reads, no copies of the account-wide stores), and old backups, copies and the world probe expire.
T.BACKUP_DAYS=180
T.PROBE_DAYS=14
T.CONTACT_DAYS=180

local function inCombat()return A.Call(InCombatLockdown)==true end

-- ===== Saved record =====
-- Exactly the fields loadMemberPeer (Core.lua) reads; the decoded profile is rebuilt from the wire string.
local PEER_FIELDS={"cap4","memberSeenAt","lastContact","reportedAt","received","wire","session","publicGuild","guildRank","profileExtras","guildLevel","location"}
local function slimPeer(peer)
    if type(peer)~="table"then return peer end
    local out={}
    for _,field in ipairs(PEER_FIELDS)do if peer[field]~=nil then out[field]=peer[field]end end
    if type(peer.data)=="table"and peer.data.publicOnly==true then out.data={publicOnly=true}end
    local presence=peer.presence
    if type(presence)=="table"then
        out.presence={classFile=presence.classFile,level=presence.level,role=presence.role,rev=presence.rev,recipeRev=presence.recipeRev,professionIDs=presence.professionIDs}
    end
    return out
end
-- The aliases of the account-wide stores (favorites, private notes, private categories) stay out of the record while
-- they still are those stores; a changed alias is kept as it is.
local function aliasOf(d)
    local social=Z.Social and Z.Social.store;local categories=Z.SocialCategories and Z.SocialCategories.store
    return{favorites=social and d.favorites==social.favorites,privateNotes=social and d.privateNotes==social.notes,
        privateCategories=categories and d.privateCategories==categories.contacts}
end
function T.Slim(d)
    local out={};for key,value in pairs(d)do out[key]=value end
    local peers={};for key,peer in pairs(type(d.peers)=="table"and d.peers or{})do peers[key]=slimPeer(peer)end
    out.peers=peers
    local alias=aliasOf(d)
    for field,isAlias in pairs(alias)do if isAlias then out[field]=nil end end
    return out
end
function T.Save()
    local root=ZenialCommunityDB
    if type(root)~="table"or Z.offlineOnly or not Z.db or type(root.characters)~="table"or root.characters[Z.storageKey]~=Z.db then return end
    local ok,slim=pcall(T.Slim,Z.db)
    if ok and type(slim)=="table"then root.characters[Z.storageKey]=slim end
end
-- Registered last (end of the login) so that every other logout handler has written its data into the record first.
function T.Arm()
    if T.frame or type(CreateFrame)~="function"then return end
    local ok,frame=pcall(CreateFrame,"Frame")
    if not ok or type(frame)~="table"then return end
    T.frame=frame;frame:RegisterEvent("PLAYER_LOGOUT");frame:SetScript("OnEvent",function()T.Save()end)
end

-- ===== Contacts without contact =====
-- Automatic contacts (mesh, gateway, roster) that were not seen for 180 days vanish with their peer. Kept: favorites,
-- private notes, categories, ratings, contacts that were added by hand and everything an order or an event needs.
local function lastSeen(contact,peer)
    local seen=tonumber(contact.seenAt)or 0
    if type(peer)=="table"then
        seen=math.max(seen,tonumber(peer.memberSeenAt)or 0,tonumber(peer.lastContact)or 0,tonumber(peer.reportedAt)or 0,not peer.cap4 and(tonumber(peer.received)or 0)or 0)
    end
    return seen
end
local function protectedKeys(d)
    local out={}
    for _,order in pairs(d.craftOrders or{})do if type(order)=="table"and order.peer then out[order.peer]=true end end
    for _,order in pairs(d.craftOrderHistory or{})do if type(order)=="table"and order.peer then out[order.peer]=true end end
    local scheduled=d.scheduledGroups
    if type(scheduled)=="table"then
        for _,event in pairs(type(scheduled.owned)=="table"and scheduled.owned or{})do
            if type(event)=="table"and type(event.participants)=="table"then for peer in pairs(event.participants)do out[peer]=true end end
        end
        for _,following in pairs(type(scheduled.following)=="table"and scheduled.following or{})do
            if type(following)=="table"and type(following.ownerKey)=="string"then out[following.ownerKey]=true end
        end
    end
    return out
end
function T.ExpireContacts()
    local d=Z.db;if type(d)~="table"or Z.offlineOnly or type(d.contacts)~="table"or inCombat()then return 0 end
    local now=A.Now();if not L.Int(now,1,4102444800)then return 0 end
    local cutoff=now-T.CONTACT_DAYS*86400
    local keep=protectedKeys(d);local dropped=0
    local social,categories,diary=Z.Social,Z.SocialCategories,Z.SocialDiary
    local cache=Z.RecipeCache
    local list={};for key in pairs(d.contacts)do list[#list+1]=key end;table.sort(list)
    for _,key in ipairs(list)do
        local contact=d.contacts[key]
        if type(contact)=="table"and contact.automatic==true then
            local peer=d.peers and d.peers[key];local seen=lastSeen(contact,peer)
            if seen<=0 then contact.seenAt=now
            elseif seen>=cutoff then if contact.seenAt~=seen then contact.seenAt=seen end
            else
                local kept=keep[key]or d.favorites and d.favorites[key]or d.privateNotes and d.privateNotes[key]
                    or social and social.IsFavorite and social.IsFavorite(key)or social and social.GetNote and social.GetNote(key)~=""
                    or categories and categories.Has and categories.Has(key)
                    or diary and diary.Rating and diary.Rating(key)~=nil
                if kept then contact.seenAt=seen
                else
                    d.contacts[key]=nil;if d.peers then d.peers[key]=nil end
                    if d.groupFollowSeen then d.groupFollowSeen[key]=nil end
                    if d.recipeCatalogs then d.recipeCatalogs[key]=nil end
                    dropped=dropped+1
                end
            end
        end
    end
    -- Every own character that still has the member as a contact renews the "last used" of the member's recipe lists.
    if cache then for key in pairs(d.contacts)do cache.Touch(key,now)end;cache.Trim(now)end
    if dropped>0 then L.Touch(d)end
    return dropped
end

-- ===== Backups, old copies and the world probe =====
-- The saved variables carry no date for most backups. A date registry (root.backupDates) gets "now" the first time
-- an entry is seen; an entry expires 180 days after that.
local function dates(root)
    if type(root.backupDates)~="table"then root.backupDates={}end
    return root.backupDates
end
local function liveKeys(root)
    local live={}
    if Z.storageKey then live[Z.storageKey]=true end
    local account=type(root.account)=="table"and root.account or{}
    for key,row in pairs(type(account.characters)=="table"and account.characters or{})do
        live[key]=true;if type(row)=="table"then local scoped=L.ScopeKey(row.target,row.realm,row.faction);if scoped then live[scoped]=true end end
    end
    for _,canonical in pairs(type(account.characterAliases)=="table"and account.characterAliases or{})do live[canonical]=true end
    return live
end
local function dropCopy(root,key)
    if type(root.characters)=="table"then root.characters[key]=nil end
    if type(root.ui)=="table"and type(root.ui.characters)=="table"then root.ui.characters[key]=nil end
    if type(root.pvpHelp)=="table"then root.pvpHelp[key]=nil end
end
function T.Expire(root)
    if type(root)~="table"or Z.offlineOnly or inCombat()then return end
    local now=A.Now();if not L.Int(now,1,4102444800)then return end
    local limit=T.BACKUP_DAYS*86400;local registry=dates(root);local seen={}
    local function age(id)
        seen[id]=true
        if type(registry[id])~="number"then registry[id]=now end
        return now-registry[id]>limit
    end
    -- Whole backups of earlier migrations.
    for _,name in ipairs({"foreverLiveBackup","realmCorrectionBackup"})do
        if root[name]~=nil then
            local own=type(root[name])=="table"and L.Int(root[name].backupAt,1,4102444800)and root[name].backupAt or nil
            if own and type(registry[name])~="number"then registry[name]=own end
            if age(name)then root[name]=nil;registry[name]=nil;seen[name]=nil end
        end
    end
    -- Per character: the backup and, when no account row uses its key any more, the old copy beside it.
    local live=liveKeys(root)
    for _,name in ipairs({"migrationBackup"})do
        local bucket=type(root[name])=="table"and root[name]or nil
        for key in pairs(bucket or{})do
            local id=name.."/"..tostring(key)
            if age(id)then
                bucket[key]=nil;registry[id]=nil;seen[id]=nil
                if not live[key]then dropCopy(root,key)end
            end
        end
    end
    local account=type(root.account)=="table"and root.account or nil
    local bucket=account and type(account.characterBackup)=="table"and account.characterBackup or nil
    for key in pairs(bucket or{})do
        local id="characterBackup/"..tostring(key)
        if age(id)then bucket[key]=nil;registry[id]=nil;seen[id]=nil end
    end
    for id in pairs(registry)do if not seen[id]then registry[id]=nil end end
    if next(registry)==nil then root.backupDates=nil end
    -- Diagnostic world probe (Diagnostics.lua).
    if root.worldProbe~=nil then
        if type(root.worldProbeAt)~="number"then root.worldProbeAt=now
        elseif now-root.worldProbeAt>T.PROBE_DAYS*86400 then root.worldProbe,root.worldProbeAt=nil,nil end
    elseif root.worldProbeAt~=nil then root.worldProbeAt=nil end
    if Z.WorldMerge then Z.WorldMerge.ExpireBackup(root)end
end

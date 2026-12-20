-- Detection of other ZENIAL players of the own faction: account-wide settings, registry, status and listeners.
-- The chat with the other faction was removed on 2026-12-20 (owner's decision); the module keeps its name because other
-- ZENIAL addons use it. Nothing here sends chat.
local Z,A=ZenialCommunity,ZenialCommunity.Adapter
local R=Z.CrossFactionRegistry
local XF={API_VERSION=1,ICON_PATH='Interface\\AddOns\\ZenialCommunity\\Media\\Icon.tga'};Z.CrossFaction=XF
-- Detecting ZENIAL players is always on since 6.14.0-alpha.3 (owner's decision); it has no switch any more.
local DEFAULTS={chatIcons=true,targetIcon=true}
local NAMES={'chatIcons','targetIcon'}
local listeners={}
local fire,ensureRegistry,expireRegistry
-- Always read the saved-variable root fresh: Z.Initialize may swap it in offline mode.
function XF.Settings()
    local root=ZenialCommunityDB
    local s
    if type(root)=='table'then
        s=root.crossFaction
        if type(s)~='table'then s={};root.crossFaction=s end
    else
        s={}
    end
    for _,name in ipairs(NAMES)do
        if type(s[name])~='boolean'then s[name]=DEFAULTS[name]end
    end
    s.discovery,s.enabled,s.bnetDiscovery=nil,nil,nil -- values of removed switches, so that nothing of them stays in the saved file
    return s
end
function XF.SetSetting(name,value)
    if type(value)~='boolean'or type(name)~='string'or DEFAULTS[name]==nil then return false end
    XF.Settings()[name]=value
    return true
end
function XF.Initialize()
    XF.Settings()
    ensureRegistry()
    -- Neighbour modules (idempotent themselves); some may not exist yet.
    for _,name in ipairs({'CrossFactionChatBadge','CrossFactionTargetBadge','CrossFactionPresence'})do
        local module=Z[name]
        if type(module)=='table'and type(module.Initialize)=='function'then pcall(module.Initialize)end
    end
end
function XF.Tick()
    expireRegistry(A.Clock())
    local N=Z.CrossFactionPresence
    if type(N)=='table'and type(N.Tick)=='function'then pcall(N.Tick)end
end
-- ===== Listeners (7.1) =====
local function copy(v)
    if type(v)~='table'then return v end
    local t={};for k,x in pairs(v)do t[k]=copy(x)end
    return t
end
function XF.RegisterListener(owner,fn)
    if owner==nil or type(fn)~='function'then return false end
    for _,l in ipairs(listeners)do if l.owner==owner then l.fn=fn;return true end end
    listeners[#listeners+1]={owner=owner,fn=fn};return true
end
function XF.UnregisterListener(owner)
    for i,l in ipairs(listeners)do if l.owner==owner then table.remove(listeners,i);return true end end
    return false
end
function fire(event,payload)
    local list={};for i,l in ipairs(listeners)do list[i]=l.fn end
    for _,fn in ipairs(list)do pcall(fn,event,copy(payload))end
end
-- ===== Registry binding, status and PLAYER events (7.1) =====
local registryStore,registrySelf,lastRegistryExpire
local function currentGuid()
    local g=Z.me and Z.me.guid
    if type(g)~='string'or g==''then g=A.Call(UnitGUID,'player')end
    if type(g)=='string'and g~=''then return g end
end
-- The registry hangs on the table XF.Settings() returns right now (Z.Initialize may swap the saved-variable root).
function ensureRegistry()
    if type(R)~='table'or type(ZenialCommunityDB)~='table'then return false end
    local store=XF.Settings()
    local mine=currentGuid()
    if store~=registryStore then
        registryStore,registrySelf,lastRegistryExpire=store,mine,nil
        R.Attach(store,A.Now(),mine)
    elseif mine and mine~=registrySelf then
        registrySelf=mine;R.SetSelf(mine)
    end
    return true
end
local function statusOf(guid,now)
    local e=R.Get(guid,now)
    return e and e.status or nil
end
function XF.NotifyPlayer(guid)
    if not ensureRegistry()then return end
    fire('PLAYER',{guid=guid,status=statusOf(guid,A.Now())})
end
-- Writes a confirmed signal and fires PLAYER once per status change (or first confirmation of a remembered player this session).
function XF.Confirm(guid,info)
    if not ensureRegistry()then return false end
    local now=A.Now()
    local before=R.Get(guid,now)
    if not R.Confirm(guid,info,now)then return false end
    local after=R.Get(guid,now)
    if(before and before.status)~=(after and after.status)or(after and after.verified and not(before and before.verified))then
        fire('PLAYER',{guid=guid,status=after and after.status or nil})
    end
    return true
end
function XF.MarkIncompatible(guid,info)
    if not ensureRegistry()then return end
    local now=A.Now()
    local before=R.Get(guid,now)
    R.Incompatible(guid,info,now)
    local after=R.Get(guid,now)
    if(before and before.status)~=(after and after.status)then
        fire('PLAYER',{guid=guid,status=after and after.status or nil})
    end
end
-- At most every 60 s (A.Clock base); reports every GUID whose status changed through expiry.
function expireRegistry(clock)
    if lastRegistryExpire and clock>=lastRegistryExpire and clock-lastRegistryExpire<60 then return end
    if not ensureRegistry()then return end
    lastRegistryExpire=clock
    local list=R.Expire(A.Now())
    for _,guid in ipairs(list)do fire('PLAYER',{guid=guid,status=statusOf(guid,A.Now())})end
end
-- Source "community": read-only lookup GUID -> peer key in Z.db.peers, index rebuilt at most every 5 s.
local peerIndex,peerIndexDb,peerIndexAt
local function peerKey(db,guid)
    local clock=A.Clock()
    if not peerIndex or peerIndexDb~=db or clock<peerIndexAt or clock-peerIndexAt>=5 then
        peerIndex,peerIndexDb,peerIndexAt={},db,clock
        for key,peer in pairs(db.peers)do
            local data=type(peer)=='table'and peer.data
            local g=type(data)=='table'and data.guid
            if type(g)=='string'and g~=''then peerIndex[g]=key end
        end
    end
    return peerIndex[guid]
end
local function communityStatus(guid)
    local db=Z.db
    if type(db)~='table'or type(db.peers)~='table'then return nil end
    local key=peerKey(db,guid)
    local peer=key and db.peers[key]
    if type(peer)~='table'or type(peer.data)~='table'or peer.data.guid~=guid then return nil end
    if not Z.Logic.PeerOnline(db,key,A.Now())then return nil end
    local name=peer.name
    if type(name)~='string'or name==''then
        local contact=type(db.contacts)=='table'and db.contacts[key]
        name=type(contact)=='table'and contact.target or nil
    end
    if type(name)~='string'or name==''then name=nil end
    local faction=Z.me and Z.me.faction
    if type(faction)~='string'then faction=nil end
    return{status='CONFIRMED',addon=true,source='community',recent=true,verified=true,faction=faction,name=name,
        lastSeen=type(peer.lastContact)=='number'and peer.lastContact or nil}
end
-- nil = UNKNOWN (never "no addon"). Always returns a fresh table.
function XF.GetPlayerStatus(guid)
    local ok,result=pcall(function()
        if not A.Safe(guid)or type(guid)~='string'then return nil end
        ensureRegistry()
        local e=type(R)=='table'and R.Get(guid,A.Now())
        if e then
            -- Players of the other faction remembered by an older version are no longer shown.
            local mine=Z.me and Z.me.faction
            if e.faction and e.faction~=''and mine and e.faction~=mine then return nil end
            return{status=e.status,addon=true,proto=e.proto,lastSeen=e.lastSeen,recent=e.recent,
                verified=e.verified,name=e.name~=''and e.name or nil,faction=e.faction,source=e.source}
        end
        return communityStatus(guid)
    end)
    if ok and type(result)=='table'then return result end
    return nil
end
-- Addon version (major, minor) from the TOC; 0.0 when unreadable.
local function tocVersion()
    local get=C_AddOns and C_AddOns.GetAddOnMetadata or GetAddOnMetadata
    local v=A.Call(get,'ZenialCommunity','Version')
    if type(v)=='string'then
        local major,minor=v:match('^(%d+)%.(%d+)')
        if major then return tonumber(major),tonumber(minor)end
    end
    return 0,0
end
function XF.Version()return tocVersion()end

local Z,L,A=ZenialCommunity,ZenialCommunity.Logic,ZenialCommunity.Adapter
local C={revision=0}
Z.RecipeCache=C

-- Account-wide store of the recipe lists of other members (and of their reported alts), kept in
-- ZenialCommunityDB.recipeCache = {version=1, lists={[memberKey]={[professionID]=entry}}}. No network, no frames.
-- A list is one string ("id/itemID/materials;..." ascending by id) so that the saved variables stay small; it is unpacked
-- on demand. Everything read from the saved variables or the wire is checked and dropped when it does not fit.
C.UNUSED_DAYS=180
C.MAX_LISTS=600
C.MAX_ROWS=120000
local VERSION=1
local SOURCES={direct=true,account=true,legacy=true}
local MAX_NAMES=400000
local TIME_MAX=4102444800

local function int(value,min,max)return type(value)=="number"and L.Int(value,min,max)and value or nil end
local function bump()C.revision=C.revision+1 end

-- ===== Rows =====
local function parseRow(row)
    local id,item,materials=row:match("^(%d+)/(%d+)/([%d:,]*)$")
    id,item=tonumber(id),tonumber(item)
    if not id or not item or not L.Int(id,1,10000000)or not L.Int(item,0,10000000)or#materials>320 then return nil end
    return{id=id,itemID=item,materials=materials}
end
-- recipes: rows with id, itemID, materials. Duplicate ids count once, rows outside the recipe limits drop out.
function C.Pack(recipes)
    local list,seen={},{}
    for _,recipe in ipairs(type(recipes)=="table"and recipes or{})do
        if type(recipe)=="table"and#list<L.MAX_RECIPES_PER_PROFESSION then
            local id,item,materials=recipe.id,recipe.itemID or 0,recipe.materials or""
            if int(id,1,10000000)and int(item,0,10000000)and type(materials)=="string"and#materials<=320 and not materials:find("[^%d:,]")and not seen[id]then
                seen[id]=true;list[#list+1]={id=id,itemID=item,materials=materials}
            end
        end
    end
    table.sort(list,function(a,b)return a.id<b.id end)
    local out={};for i,r in ipairs(list)do out[i]=r.id.."/"..r.itemID.."/"..r.materials end
    return table.concat(out,";"),#list
end
-- Strict: every row must parse, ids must ascend, so equal content always has equal text (and equal digest).
function C.Unpack(rows)
    if type(rows)~="string"then return nil end
    local list={}
    if rows==""then return list end
    local last=0
    for row in(rows..";"):gmatch("([^;]*);")do
        local recipe=parseRow(row)
        if not recipe or recipe.id<=last or#list>=L.MAX_RECIPES_PER_PROFESSION then return nil end
        last=recipe.id;list[#list+1]=recipe
    end
    return list
end
-- djb2 hash of the packed rows, as decimal text.
function C.Digest(rows)
    rows=type(rows)=="string"and rows or""
    local n=5381;for i=1,#rows do n=(n*33+rows:byte(i))%2147483647 end
    return string.format("%d",n)
end

-- ===== Store =====
local function lists(create)
    local root=type(ZenialCommunityDB)=="table"and ZenialCommunityDB or nil
    if not root then return nil end
    local store=root.recipeCache
    if type(store)~="table"or type(store.lists)~="table"then
        if not create then return nil end
        store={version=VERSION,lists={}};root.recipeCache=store
    end
    return store.lists
end
local function sortedKeys(t)
    local out={};for key in pairs(t)do out[#out+1]=key end
    table.sort(out,function(a,b)
        if type(a)==type(b)then return a<b end
        return type(a)<type(b)
    end)
    return out
end
-- A clean entry for memberKey/professionID or nil. Fields the caller does not give get defaults.
local function normalize(memberKey,professionID,entry)
    if type(memberKey)~="string"or not L.ValidIdentityKey(memberKey)or type(professionID)~="number"or not L.PROFESSION_NAMES[professionID]then return nil end
    if type(entry)~="table"or type(entry.rows)~="string"then return nil end
    local list=C.Unpack(entry.rows)
    if not list or entry.count~=#list then return nil end
    local source=entry.source==nil and"direct"or entry.source
    if type(source)~="string"or not SOURCES[source]then return nil end
    local via
    if source=="account"then
        if type(entry.via)~="string"or not L.ValidIdentityKey(entry.via)then return nil end
        via=entry.via
    end
    local now=A.Now()
    -- The name of a reported alt as its reporter spelled it (the key itself is lower case).
    local target
    if source=="account"and type(entry.target)=="string"and#entry.target<=113 and L.Identity(entry.target)then target=entry.target end
    local names
    if source=="legacy"and type(entry.names)=="string"and#entry.names<=MAX_NAMES then names=entry.names end
    return{rows=entry.rows,count=#list,digest=C.Digest(entry.rows),scanAt=int(entry.scanAt,0,TIME_MAX)or 0,complete=entry.complete==true,
        receivedAt=int(entry.receivedAt,0,TIME_MAX)or now,usedAt=int(entry.usedAt,0,TIME_MAX)or now,source=source,via=via,target=target,names=names}
end
function C.Initialize()
    local root=type(ZenialCommunityDB)=="table"and ZenialCommunityDB or nil
    if not root then return end
    local store=root.recipeCache
    if type(store)~="table"or type(store.lists)~="table"then root.recipeCache={version=VERSION,lists={}};bump();return end
    store.version=VERSION
    local all=store.lists
    for _,memberKey in ipairs(sortedKeys(all))do
        local byProfession=all[memberKey];local keep={}
        if type(byProfession)=="table"then
            for _,professionID in ipairs(sortedKeys(byProfession))do
                local clean=normalize(memberKey,professionID,byProfession[professionID])
                if clean then keep[professionID]=clean end
            end
        end
        all[memberKey]=next(keep)~=nil and keep or nil
    end
    bump()
end

local rowMemo=setmetatable({},{__mode="k"})
local nameMemo=setmetatable({},{__mode="k"})
function C.Put(memberKey,professionID,entry)
    local clean=normalize(memberKey,professionID,entry)
    if not clean then return false end
    local all=lists(true);if not all then return false end
    if type(all[memberKey])~="table"then all[memberKey]={}end
    all[memberKey][professionID]=clean;bump()
    return true
end
function C.Get(memberKey,professionID)
    local all=lists(false);local byProfession=all and all[memberKey]
    local entry=type(byProfession)=="table"and byProfession[professionID]
    return type(entry)=="table"and entry or nil
end
function C.Lists(memberKey)
    local all=lists(false);local byProfession=all and all[memberKey]
    return type(byProfession)=="table"and byProfession or{}
end
-- Unpacked rows, kept until the entry changes.
function C.Rows(memberKey,professionID)
    local entry=C.Get(memberKey,professionID)
    if not entry then return{}end
    local memo=rowMemo[entry]
    if not memo or memo.rows~=entry.rows then memo={rows=entry.rows,list=C.Unpack(entry.rows)or{}};rowMemo[entry]=memo end
    return memo.list
end
-- Names of legacy lists: {[recipeID]=name}.
function C.Names(memberKey,professionID)
    local entry=C.Get(memberKey,professionID)
    if not entry or type(entry.names)~="string"then return{}end
    local memo=nameMemo[entry]
    if not memo or memo.names~=entry.names then
        local out={}
        for line in(entry.names.."\n"):gmatch("([^\n]*)\n")do
            local id,name=line:match("^(%d+)=(.+)$");id=tonumber(id)
            if id and name then out[id]=name end
        end
        memo={names=entry.names,list=out};nameMemo[entry]=memo
    end
    return memo.list
end

function C.Remove(memberKey,professionID)
    local all=lists(false);local byProfession=all and all[memberKey]
    if type(byProfession)~="table"then return end
    local changed=false
    if professionID==nil then all[memberKey]=nil;changed=true
    elseif byProfession[professionID]~=nil then
        byProfession[professionID]=nil;changed=true
        if next(byProfession)==nil then all[memberKey]=nil end
    end
    if changed then bump()end
end
-- Drops the lists that came through reporterKey (source "account"); keep is a set of memberKey.."\0"..professionID.
function C.RemoveVia(reporterKey,keep)
    local all=lists(false);if not all then return end
    local changed=false
    for _,memberKey in ipairs(sortedKeys(all))do
        local byProfession=all[memberKey]
        if type(byProfession)=="table"then
            for _,professionID in ipairs(sortedKeys(byProfession))do
                local entry=byProfession[professionID]
                if type(entry)=="table"and entry.source=="account"and entry.via==reporterKey and not(type(keep)=="table"and keep[memberKey.."\0"..tostring(professionID)])then
                    byProfession[professionID]=nil;changed=true
                end
            end
            if next(byProfession)==nil then all[memberKey]=nil end
        end
    end
    if changed then bump()end
end
-- "Last used": renewed by every own character that has the member as a contact. Not a change of content.
function C.Touch(memberKey,now)
    now=int(now,1,TIME_MAX)or A.Now()
    for _,entry in pairs(C.Lists(memberKey))do
        if type(entry)=="table"and(int(entry.usedAt,0,TIME_MAX)or 0)<now then entry.usedAt=now end
    end
end
-- Unused for 180 days drops; beyond the list or row limit the least recently used lists drop first.
function C.Trim(now)
    now=int(now,1,TIME_MAX)or A.Now()
    local all=lists(false);if not all then return end
    local cutoff=now-C.UNUSED_DAYS*86400
    local live,rows,changed={},0,false
    for _,memberKey in ipairs(sortedKeys(all))do
        local byProfession=all[memberKey]
        if type(byProfession)=="table"then
            for _,professionID in ipairs(sortedKeys(byProfession))do
                local entry=byProfession[professionID];local used=type(entry)=="table"and(tonumber(entry.usedAt)or 0)or nil
                if used==nil or used<cutoff then byProfession[professionID]=nil;changed=true
                else
                    local count=tonumber(entry.count)or 0
                    live[#live+1]={memberKey,professionID,used,count};rows=rows+count
                end
            end
            if next(byProfession)==nil then all[memberKey]=nil end
        else all[memberKey]=nil;changed=true end
    end
    if#live>C.MAX_LISTS or rows>C.MAX_ROWS then
        table.sort(live,function(a,b)
            if a[3]~=b[3]then return a[3]<b[3]end
            if a[1]~=b[1]then return a[1]<b[1]end
            return a[2]<b[2]
        end)
        local total=#live;local i=1
        while(total>C.MAX_LISTS or rows>C.MAX_ROWS)and i<=#live do
            local item=live[i];local byProfession=all[item[1]]
            byProfession[item[2]]=nil;if next(byProfession)==nil then all[item[1]]=nil end
            total=total-1;rows=rows-item[4];i=i+1;changed=true
        end
    end
    if changed then bump()end
end
-- map: table {[old]=new} or function(key)->key. Moves the lists and the reporter key of lists that came through someone.
-- Works on the raw saved store as well, because the world merge and the realm migration run before Initialize.
-- Under a key that is taken already the existing list stays.
function C.Rekey(map)
    local all=lists(false);if not all then return end
    local function target(key)
        local dest
        if type(map)=="function"then dest=map(key)elseif type(map)=="table"then dest=map[key]end
        if type(dest)=="string"and dest~=""then return dest end
        return key
    end
    local changed=false
    for _,memberKey in ipairs(sortedKeys(all))do
        local byProfession=all[memberKey];local dest=type(memberKey)=="string"and target(memberKey)or memberKey
        if type(byProfession)=="table"and dest~=memberKey then
            if type(all[dest])~="table"then all[dest]={}end
            for _,professionID in ipairs(sortedKeys(byProfession))do
                if all[dest][professionID]==nil then all[dest][professionID]=byProfession[professionID]end
            end
            all[memberKey]=nil;changed=true
        end
    end
    for _,byProfession in pairs(all)do
        if type(byProfession)=="table"then
            for _,entry in pairs(byProfession)do
                if type(entry)=="table"and type(entry.via)=="string"then
                    local via=target(entry.via);if via~=entry.via then entry.via=via;changed=true end
                end
            end
        end
    end
    if changed then bump()end
end

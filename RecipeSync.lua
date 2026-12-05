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
    if not db or not db.visible or not db.shareProfessions or not Z.me or not Z.account or type(Z.account.characters)~="table"then return{}end
    local out={}
    local own=listsOf(db)
    if#own>0 and target(Z.me.target)then out[1]={target=Z.me.target,key=Z.storageKey,lists=own}end
    local alts={}
    for key,c in pairs(Z.account.characters)do
        if type(c)=="table"and key~=Z.storageKey and key~=Z.accountCharacterKey and c.realm==Z.me.realm and c.faction==Z.me.faction and target(c.target)then
            alts[#alts+1]={key=key,target=c.target}
        end
    end
    table.sort(alts,function(a,b)if a.target~=b.target then return a.target<b.target end return a.key<b.key end)
    for _,alt in ipairs(alts)do
        if#out>=Y.MAX_CHARACTERS then break end
        local p=profile(alt.key)
        local lists=p and listsOf(p)or{}
        if#lists>0 then out[#out+1]={target=alt.target,key=alt.key,lists=lists}end
    end
    return out
end
-- {{target,key,lists={{professionID,count,digest,scanAt,complete}}}}; empty unless professions are shared and visible.
function Y.OwnIndex()
    local out=collect()
    for _,character in ipairs(out)do
        for _,list in ipairs(character.lists)do list.rows=nil end
    end
    return out
end
-- {rows,count,digest,scanAt,complete} for a character and profession that Y.OwnIndex lists.
function Y.OwnList(name,professionID)
    if type(name)~="string"or type(professionID)~="number"then return nil end
    for _,character in ipairs(collect())do
        if character.target==name then
            for _,list in ipairs(character.lists)do
                if list.professionID==professionID then return{rows=list.rows,count=list.count,digest=list.digest,scanAt=list.scanAt,complete=list.complete}end
            end
        end
    end
    return nil
end

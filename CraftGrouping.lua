local Z=ZenialCommunity
local G={itemRev=0}
Z.CraftGrouping=G

-- Logic of the recipe lists of the craft page: groups by kind of the crafted item, sort orders, the skill data of
-- CraftRecipeData.lua and the item data (quality, required level) of the client. No frames. Groups come from ids only (item
-- class, subclass, inventory type, enchantment slot of the game data); the words come from the client.

-- ===== Skill data =====
local parsed={}
-- {min,yellow,grey,slot,itemID,recipeItem,recipeRank,materials} of a crafting spell, or nil. Parsed per profession on first use.
-- itemID: the item it creates (0 = enchantment); recipeItem/recipeRank: the recipe item that teaches it and its skill (0 = trainer);
-- materials: "item:amount,item:amount", the form of the shared recipe lists.
function G.Info(professionID,spellID)
    local list=parsed[professionID]
    if not list then
        list={}
        local text=Z.CraftRecipeData and Z.CraftRecipeData[professionID]
        if type(text)=="string"then
            for spell,min,yellow,grey,slot,item,recipe,rank,need in text:gmatch("(%d+),(%d+),(%d+),(%d+),(%d+),(%d+),(%d+),(%d+),?([%d: ]*)")do
                list[tonumber(spell)]={min=tonumber(min),yellow=tonumber(yellow),grey=tonumber(grey),slot=tonumber(slot),
                    itemID=tonumber(item),recipeItem=tonumber(recipe),recipeRank=tonumber(rank),materials=(need:gsub(" ",","))}
            end
        end
        parsed[professionID]=list
    end
    return list[spellID]
end

-- "orange" | "yellow" | "green" | "grey" for a skill; nil when the recipe has no thresholds or the skill is unknown.
function G.Difficulty(info,rank)
    rank=tonumber(rank)or 0
    if not info or rank<=0 or info.grey<=0 then return nil end
    if rank>=info.grey then return"grey"end
    if rank>=math.floor((info.yellow+info.grey)/2)then return"green"end
    if rank>=info.yellow then return"yellow"end
    return"orange"
end

-- ===== Item data =====
local items,pending={},{}
local function itemFn(name)
    local c=C_Item
    return c and type(c[name])=="function"and c[name]or _G[name]
end
-- {quality,minLevel,name,link} once the client has the item; nil until then (the item is requested once).
function G.ItemData(itemID)
    if type(itemID)~="number"or itemID<=0 then return nil end
    local hit=items[itemID];if hit then return hit end
    local fn=itemFn("GetItemInfo")
    if type(fn)=="function"then
        local ok,name,link,quality,_,minLevel=pcall(fn,itemID)
        if ok and type(name)=="string"then
            hit={quality=tonumber(quality)or 1,minLevel=tonumber(minLevel)or 0,name=name,link=type(link)=="string"and link or nil};items[itemID]=hit;pending[itemID]=nil;return hit
        end
    end
    if not pending[itemID]then
        pending[itemID]=true
        local request=C_Item and C_Item.RequestLoadItemDataByID
        if type(request)=="function"then pcall(request,itemID)end
    end
    return nil
end
-- GET_ITEM_INFO_RECEIVED: true when the item was one this module asked for.
function G.OnItemInfo(itemID)
    itemID=tonumber(itemID)
    if itemID and pending[itemID]then
        pending[itemID]=nil;G.itemRev=G.itemRev+1;return true
    end
    return false
end
-- Requests a list of items at once (level sort needs all of them); at most `limit` new requests per call.
function G.Prefetch(rows,limit)
    local n=0
    for _,row in ipairs(rows)do
        if row.itemID and row.itemID>0 and not items[row.itemID]and not pending[row.itemID]then
            G.ItemData(row.itemID);n=n+1;if n>=(limit or 400)then break end
        end
    end
end
function G.QualityColor(quality)
    local fn=type(GetItemQualityColor)=="function"and GetItemQualityColor
    if not fn then return nil end
    local ok,r,g,b=pcall(fn,quality)
    if not ok or type(r)~="number"then return nil end
    return string.format("|cff%02x%02x%02x",math.floor(r*255+.5),math.floor(g*255+.5),math.floor(b*255+.5))
end

-- ===== Groups =====
local INV_TOKEN={"HEAD","NECK","SHOULDER","BODY","CHEST","WAIST","LEGS","FEET","WRIST","HAND","FINGER","TRINKET","WEAPON","SHIELD","RANGED",
    "CLOAK","2HWEAPON","BAG","TABARD","ROBE","WEAPONMAINHAND","WEAPONOFFHAND","HOLDABLE","AMMO","THROWN","RANGEDRIGHT","QUIVER","RELIC"}
local INV_ID={};for id,token in ipairs(INV_TOKEN)do INV_ID["INVTYPE_"..token]=id end
INV_ID.INVTYPE_ROBE=5 -- a robe is a chest piece
-- Display order of armour slots (inventory type ids).
local SLOT_ORDER={}
for index,id in ipairs({1,2,3,16,5,4,9,10,6,7,8,11,12,14,23})do SLOT_ORDER[id]=index end
local ARMOR_SUB_ORDER={[4]=1,[3]=2,[2]=3,[1]=4,[0]=5,[6]=6}
local CLASS_ORDER={[4]=2,[2]=3,[0]=4,[1]=5,[6]=6,[3]=7,[7]=8,[9]=9}
local ORDER_ENCHANT,ORDER_OTHER=1,999999999

local function className(classID)
    local fn=type(GetItemClassInfo)=="function"and GetItemClassInfo or C_Item and C_Item.GetItemClassInfo
    local ok,name=pcall(fn or function()end,classID)
    return ok and type(name)=="string"and name~=""and name or nil
end
local function subClassName(classID,subclassID)
    local fn=type(GetItemSubClassInfo)=="function"and GetItemSubClassInfo or C_Item and C_Item.GetItemSubClassInfo
    local ok,name=pcall(fn or function()end,classID,subclassID)
    return ok and type(name)=="string"and name~=""and name or nil
end
local function slotName(id)
    if id==100 then return className(2)or"?"end
    local token=INV_TOKEN[id]
    return token and(_G["INVTYPE_"..token]or token)or"?"
end

local groupCache={}   -- itemID -> group descriptor (static game data)
local function describe(classID,subclassID,equipLoc)
    local slot=INV_ID[equipLoc or""]
    if classID==4 then
        local sub=subclassID or 0
        local subOrder=ARMOR_SUB_ORDER[sub]or(10+sub)
        if sub>=1 and sub<=4 then
            return{key="4:"..sub..":"..(slot or 0),order=CLASS_ORDER[4]*1000000+subOrder*1000+(SLOT_ORDER[slot]or 99),classID=4,sub=sub,slot=slot}
        elseif sub==0 then
            return{key="4:0:"..(slot or 0),order=CLASS_ORDER[4]*1000000+subOrder*1000+(SLOT_ORDER[slot]or 99),classID=4,sub=0,slot=slot}
        end
        return{key="4:"..sub,order=CLASS_ORDER[4]*1000000+subOrder*1000,classID=4,sub=sub}
    end
    local class=CLASS_ORDER[classID]or(20+(classID or 0))
    return{key=tostring(classID)..":"..tostring(subclassID or 0),order=class*1000000+(subclassID or 0)*1000,classID=classID,sub=subclassID or 0}
end
local function label(g)
    if g.label then return g.label end
    local text
    if g.enchant then
        text=Z.T("Enchantments")..(g.slot and" · "..slotName(g.slot)or"")
    elseif g.other then
        text=Z.T("Other")
    elseif g.classID==4 and g.sub>=1 and g.sub<=4 then
        text=(subClassName(4,g.sub)or"?")..(g.slot and" · "..slotName(g.slot)or"")
    elseif g.classID==4 and g.sub==0 then
        text=g.slot and slotName(g.slot)or subClassName(4,0)or className(4)or"?"
    else
        text=subClassName(g.classID,g.sub)or className(g.classID)or"?"
    end
    g.label=text;return text
end
G.Label=label

local OTHER={key="other",order=ORDER_OTHER,other=true}
-- Group descriptor of a recipe row {id,itemID,professionID}: {key,order,label via G.Label}.
function G.Classify(row)
    local itemID=row.itemID or 0
    if itemID>0 then
        local hit=groupCache[itemID]
        if hit==nil then
            hit=false
            local fn=itemFn("GetItemInfoInstant")
            if type(fn)=="function"then
                local ok,id,_,_,equipLoc,_,classID,subclassID=pcall(fn,itemID)
                if ok and id and type(classID)=="number"then hit=describe(classID,subclassID,equipLoc)end
            end
            groupCache[itemID]=hit
        end
        if hit then return hit end
        return OTHER
    end
    local info=G.Info(row.professionID,row.id)
    if info and info.slot>0 then
        local key="E:"..info.slot
        local hit=groupCache[key]
        if not hit then hit={key=key,order=ORDER_ENCHANT*1000000+(SLOT_ORDER[info.slot]or(info.slot==100 and 98 or 99)),enchant=true,slot=info.slot};groupCache[key]=hit end
        return hit
    end
    return OTHER
end

-- ===== Sorting =====
G.SORTS={"skill","level","name"}
local function sortRows(list,mode)
    local wrapped={}
    for i,row in ipairs(list)do
        local info=G.Info(row.professionID,row.id)
        local data=row.itemID and row.itemID>0 and items[row.itemID]or nil
        wrapped[i]={row=row,skill=info and info.yellow or 0,level=data and data.minLevel or-1,lname=string.lower(row.name or"")}
    end
    table.sort(wrapped,function(a,b)
        if mode=="skill"then
            if a.skill~=b.skill then return a.skill>b.skill end
        elseif mode=="level"then
            if a.level~=b.level then return a.level>b.level end
            if a.skill~=b.skill then return a.skill>b.skill end
        end
        if a.lname~=b.lname then return a.lname<b.lname end
        return a.row.id<b.row.id
    end)
    for i,w in ipairs(wrapped)do list[i]=w.row end
    return list
end

-- Tree of the group column: { {key,label,count,children={ {key,label,count}, ... }}, ... }. Armour types and enchantments hold their
-- slots; every other group stands alone. The key of a parent matches all groups below it (G.InGroup).
function G.Tree(groups)
    local out,byKey={},{}
    for _,g in ipairs(groups)do
        local d=g.desc
        local parent=d.enchant and"E"or d.classID==4 and d.sub>=1 and d.sub<=4 and"4:"..d.sub or nil
        if parent then
            local node=byKey[parent]
            if not node then
                node={key=parent,label=d.enchant and Z.T("Enchantments")or subClassName(4,d.sub)or"?",count=0,children={}}
                byKey[parent]=node;out[#out+1]=node
            end
            node.count=node.count+#g.rows
            node.children[#node.children+1]={key=g.key,label=d.slot and slotName(d.slot)or node.label.." · "..Z.T("Other"),count=#g.rows}
        else out[#out+1]={key=g.key,label=g.label,count=#g.rows}end
    end
    return out
end
function G.InGroup(key,selected)return key==selected or key:sub(1,#selected+1)==selected..":"end

local built=setmetatable({},{__mode="k"})
-- Groups of a recipe list: { {key,label,order,rows}, ... } ordered by group, rows ordered by `mode` ("skill" | "level" | "name").
-- The result is kept per list and mode; the level sort also depends on the item data that has arrived.
function G.Build(rows,mode)
    if mode~="level"and mode~="name"then mode="skill"end
    local stamp=mode=="level"and G.itemRev or 0
    local slot=built[rows]
    if slot and slot.mode==mode and slot.stamp==stamp then return slot.groups end
    if mode=="level"then G.Prefetch(rows)end
    local byKey,groups={},{}
    for _,row in ipairs(rows)do
        local d=G.Classify(row)
        local g=byKey[d.key]
        if not g then g={key=d.key,order=d.order,desc=d,rows={}};byKey[d.key]=g;groups[#groups+1]=g end
        g.rows[#g.rows+1]=row
    end
    table.sort(groups,function(a,b)if a.order~=b.order then return a.order<b.order end;return a.key<b.key end)
    for _,g in ipairs(groups)do g.label=label(g.desc);sortRows(g.rows,mode)end
    built[rows]={mode=mode,stamp=stamp,groups=groups}
    return groups
end

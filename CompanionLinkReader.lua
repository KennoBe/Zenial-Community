-- The Companion link file (CompanionLink.lua, written by the ZENIAL Companion; COMPANION-LINK-DESIGN.md) names
-- the bags, item texts and maps the Companion already holds. The first export session after loading confirms
-- them instead of sending them again. The file is read once here and the global cleared at once. Anything
-- missing or unexpected leaves the export exactly as before.
local Z,A=ZenialCommunity,ZenialCommunity.Adapter
local P=Z.CompanionProtocol
local K={};Z.CompanionLink=K
local raw=ZenialCompanionLink;ZenialCompanionLink=nil
local MAX_TEXT=65536
local function hex(s,min,max)return type(s)=='string'and#s>=min and#s<=max and not s:find('[^0-9a-f]')end
local function int(v,min,max)return type(v)=='number'and v==math.floor(v)and v>=min and v<=max end
local FIELDS={
    build=function(s)return type(s)=='string'and#s>=1 and#s<=10 and not s:find('%D')end,
    inv=function(s)return hex(s,8,16)end,
    slots=function(s)return hex(s,8,16)end,
    items=function(s)return hex(s,8,MAX_TEXT)and#s%8==0 end,
    maps=function(s)return type(s)=='string'and#s<=MAX_TEXT and not s:find('[^0-9,]')end,
}
local TOP={v=true,gen=true,at=true,caps=true,chars=true}
-- Fixed keys, types and patterns only; one wrong value voids the whole file.
local function parse(t)
    if type(t)~='table'then return nil end
    for k in pairs(t)do if not TOP[k]then return nil end end
    if t.v~=1 or not hex(t.gen,8,8)or not int(t.at,0,9999999999)or type(t.caps)~='string'or#t.caps>64 or t.caps:find('[^0-9a-z,]')or type(t.chars)~='table'then return nil end
    local chars,count={},0
    for source,entry in pairs(t.chars)do
        count=count+1
        if count>16 or not hex(source,16,16)or type(entry)~='table'then return nil end
        local row={}
        for k,v in pairs(entry)do local check=FIELDS[k];if not check or not check(v)then return nil end;row[k]=v end
        chars[source]=row
    end
    local caps={};for cap in t.caps:gmatch('[^,]+')do caps[cap]=true end
    return{gen=t.gen,chars=chars,caps=caps}
end
do local ok,file=pcall(parse,raw);K.file=ok and file or nil end
-- What the Companion that wrote the file understands ("digest": COMPANION-STRIP-STEP2-DESIGN.md). It stays for the whole
-- load session, also without an own character entry and after the first export session; no valid file: nothing.
K.caps=K.file and K.file.caps or{}
function K.Caps()return K.caps end
raw=nil

-- Called when an export session starts: only the first session after loading and only the own entry.
function K.Begin(source)
    local file=K.file;K.file=nil;K.active=nil
    local entry=file and type(source)=='string'and file.chars[source]
    if not entry then return end
    local a={gen=file.gen,itemsTouched={}}
    if entry.inv and entry.slots then a.inv,a.slots=entry.inv,entry.slots end
    if entry.items then a.items={};for i=1,#entry.items,8 do a.items[entry.items:sub(i,i+7)]=true end end
    -- Map art belongs to the client build: a catalog of another build is not used.
    local _,build=A.Call(GetBuildInfo)
    if entry.maps and entry.build and(type(build)=='string'or type(build)=='number')and tostring(build)==entry.build then
        a.maps={};for id in entry.maps:gmatch('%d+')do a.maps[tonumber(id)]=true end
    end
    K.active=a
end
-- The generation of the file this session used, for identity.
function K.Gen()return K.active and K.active.gen end
-- A changed category makes the Companion drop data: nothing of the file is used from then on.
function K.Forget()local a=K.active;if a then a.inv,a.slots,a.items,a.maps=nil,nil,nil,nil end end
-- The held inventory and its place code, once per session (at the first inventory).
function K.TakeInventory()
    local a=K.active;if not a or not a.inv then return nil end
    local inv,slots=a.inv,a.slots;a.inv,a.slots=nil,nil
    return inv,slots
end
-- The place code of the inventory data as T.inventory builds it: P.Source of every bag as "bag:size" and every
-- occupied place as "bag:slot:itemID:quantity:instance", both sorted. Nil unless every place is known.
function K.Slots(data)
    if type(data)~='table'or data.available~=true or type(data.bags)~='table'or#data.bags==0 or#data.bags>16 or type(data.slots)~='table'then return nil end
    local sizes,bags={},{}
    for _,b in ipairs(data.bags)do
        if type(b)~='table'or not int(b.bag,0,16)or not int(b.size,0,200)or sizes[b.bag]then return nil end
        sizes[b.bag]=b.size;bags[#bags+1]=b.bag
    end
    table.sort(bags)
    local head={};for i,bag in ipairs(bags)do head[i]=string.format('%d:%d',bag,sizes[bag])end
    local places,seen={},{}
    for _,r in ipairs(data.slots)do
        if type(r)~='table'or r.available~=true or not int(r.bag,0,16)or not int(r.slot,1,200)or not int(r.itemID,1,10000000)or not int(r.quantity,1,2147483646)
            or not sizes[r.bag]or r.slot>sizes[r.bag]then return nil end
        local instance=r.instance
        if instance~=nil and not hex(instance,16,16)then return nil end
        local id=r.bag*1000+r.slot;if seen[id]then return nil end;seen[id]=true
        places[#places+1]={id=id,text=string.format('%d:%d:%d:%d:%s',r.bag,r.slot,r.itemID,r.quantity,instance or'')}
    end
    table.sort(places,function(x,y)return x.id<y.id end)
    local list={};for i,p in ipairs(places)do list[i]=p.text end
    return P.Source(table.concat(head,',')..';'..table.concat(list,','))
end
-- Whether the Companion holds this item text (key and signature as CompanionItemDetails builds them). A key sent
-- in this session is never taken from the file again: the Companion now holds what was sent.
function K.ItemKnown(key,signature)
    local a=K.active;local items=a and a.items
    if not items or a.itemsTouched[key]then return false end
    return items[P.Source(key..'|'..signature):sub(1,8)]==true
end
function K.ItemSent(key)local a=K.active;if a then a.itemsTouched[key]=true end end
-- Whether the Companion holds the art of this map for the running client build.
function K.MapKnown(id)local a=K.active;return a~=nil and a.maps~=nil and a.maps[id]==true end
function K.HasMaps()local a=K.active;return a~=nil and a.maps~=nil and next(a.maps)~=nil end

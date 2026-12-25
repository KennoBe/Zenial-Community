-- The path of ZENIAL Quest for the Companion (topic questpath): the current step and the next ones, read from
-- ZenialQuest.Path. Without that addon the topic is never sent. It shares the opt-in of the quests.
-- One message stays within six strip lines, so the export shows it once instead of twice: the coming steps that do not
-- fit are left out, the last ones first. No distance is sent (it changes with every step the character takes): the
-- Companion works it out from the position and the size of the map.
local Z,A=ZenialCommunity,ZenialCommunity.Adapter
local T,P=Z.CompanionTelemetry,Z.CompanionProtocol
local MAX_NEXT,MAX_TEXT,MAX_BYTES=5,60,600
local TYPES={}
for name in('accept turnin kill collect use useitem talk explore ship zeppelin fly hearth grind goal'):gmatch('%a+')do TYPES[name]=true end
local function text(v)
    if not A.Safe(v)or type(v)~='string'or v==''then return nil end
    v=v:gsub('[%c|]',' ')
    -- A cut never leaves half of a letter behind.
    if#v>MAX_TEXT then v=v:sub(1,MAX_TEXT):gsub('[\194-\244][\128-\191]*$','')end
    return v
end
local function within(v,low,high)return A.Safe(v)and type(v)=='number'and v>=low and v<=high and v or nil end
local function whole(v,low,high)v=within(v,low,high);return v and math.floor(v+.5)end
local function fraction(v)v=within(v,0,1);return v and math.floor(v*10000+.5)/10000 end
-- Short keys, the strip is narrow: t type, n name, h have, r required, m map, x and y; d detail of a coming step;
-- q quest, p place, w and v width and height of the map in yards of the current one.
local function entry(from)
    if type(from)~='table'or not A.Safe(from.type)or not TYPES[from.type]then return nil end
    local name=text(from.title);if not name then return nil end
    local out={t=from.type,n=name}
    local need=whole(from.need,1,100000);if need then out.r=need;out.h=whole(from.have,0,need)or 0 end
    local map,x,y=whole(from.mapID,1,1000000),fraction(from.x),fraction(from.y)
    if map and x and y then out.m,out.x,out.y=map,x,y end
    return out
end
function T.questpath()
    local quest=_G.ZenialQuest
    if type(quest)~='table'or type(quest.Path)~='function'then return nil end
    local ok,path=pcall(quest.Path,MAX_NEXT)
    local now=ok and type(path)=='table'and entry(path.now)
    -- Not available=false: that would keep the last path on the screen.
    if not now then return{active=false}end
    now.q,now.p=text(path.now.quest),text(path.now.place)
    if now.m then now.w,now.v=whole(path.now.wide,1,100000),whole(path.now.high,1,100000)end
    local data={active=true,now=now,next=P.Array()}
    local size=#P.Json(data)
    for i=1,math.min(#(type(path.next)=='table'and path.next or{}),MAX_NEXT)do
        local row=entry(path.next[i])
        if row then
            row.d=text(path.next[i].detail)
            size=size+#P.Json(row)+1
            if size>MAX_BYTES then break end
            data.next[#data.next+1]=row
        end
    end
    return data
end

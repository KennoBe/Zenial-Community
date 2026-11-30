-- Optional native display sink, read optically by the companion. Protected
-- health/power is never compared, formatted, converted or serialized in addon Lua.
local Z,A=ZenialCommunity,ZenialCommunity.Adapter
local C,P=Z.Companion,Z.CompanionProtocol
local V={ROWS=17};C.Vitals=V
local MAGIC=string.char(90,67,86,84,1,254,129,126)
-- A cell is only coloured again when its byte differs from the one it shows (V.last); the health and resource cells hold
-- opaque values and are set on every run.
local function byte(index,value)
    local last=V.last;if last[index]==value then return end
    last[index]=value;local r,g,b=C.Pixel.Color(value);V.cells[index]:SetColorTexture(r,g,b,1)
end
local function healthCell(cell,unit)local color=UnitHealthPercent(unit,true,V.curve);cell:SetColorTexture(color:GetRGB())end
local function powerCell(cell,unit)
    local power=A.Call(UnitPowerType,unit)
    if A.Safe(power)and type(power)=='number'then local color=UnitPowerPercent(unit,power,false,V.curve);cell:SetColorTexture(color:GetRGB())end
end
function V.Hide()V.shown=false;for _,cell in ipairs(V.cells or{})do cell:Hide()end end
local function u32(n)return string.char(n%256,math.floor(n/256)%256,math.floor(n/65536)%256,math.floor(n/16777216)%256)end
function V.Render()
    local X=C.Pixel;if not X.frame or V.failed or A.Clock()<(V.due or 0)then return end;V.due=A.Clock()+.25
    if type(UnitHealthPercent)~='function'or not C_CurveUtil or type(C_CurveUtil.CreateColorCurve)~='function'or type(CreateColor)~='function'then return end
    local ok=pcall(function()
        if not V.curve then
            V.curve=C_CurveUtil.CreateColorCurve();V.curve:AddPoint(0,CreateColor(0,128/255,1));V.curve:AddPoint(1,CreateColor(1,128/255,1))
        end
        if not V.cells then
            V.cells,V.last,V.shown={},{},false;X.frame:SetHeight(V.ROWS)
            for i=1,320 do local t=X.frame:CreateTexture(nil,'OVERLAY');t:SetSize(1,1);t:SetPoint('TOPLEFT',X.frame,'TOPLEFT',(i-1)%64,-(12+math.floor((i-1)/64)));V.cells[i]=t end
        end
        local units={};local seen={}
        local function add(unit)
            local key,target,realm=A.UnitIdentity(unit);if key then key=Z.Logic.ScopeKey(target,realm,Z.me.faction)or key end;if not key or seen[key]then return end;seen[key]=true
            units[#units+1]={unit=unit,key=key}
        end
        if C.settings.categories.player then add('player')end
        if C.settings.categories.groups then
            local raid=A.Call(IsInRaid)==true;local total=A.Call(GetNumGroupMembers)
            if A.Safe(total)and type(total)=='number'then for i=1,math.min(40,raid and total or math.max(0,total-1))do add((raid and'raid'or'party')..i)end end
        end
        V.counter=((V.counter or 0)+1)%4294967296
        local header=MAGIC..P.Source(Z.me.key)..P.Source(C.session)..u32(V.counter)..string.char(#units)
        for i=1,64 do byte(i,header:byte(i)or 0)end
        V.hashes=V.hashes or{};local hashCount=V.hashCount or 0
        for i=1,41 do
            local start=64+(i-1)*6;local row=units[i];local hash='00000000'
            if row then
                hash=V.hashes[row.key]
                if not hash then
                    if hashCount>=200 then V.hashes,hashCount={},0 end
                    hash=P.Source(row.key);V.hashes[row.key]=hash;hashCount=hashCount+1
                end
            end
            for j=1,4 do byte(start+j,tonumber(hash:sub(j*2-1,j*2),16))end
            if row then
                V.last[start+5],V.last[start+6]=nil,nil
                V.cells[start+5]:SetColorTexture(0,0,0,1);V.cells[start+6]:SetColorTexture(0,0,0,1)
                -- The native color curve and texture consume the opaque value.
                -- A failed native sink only removes that value, never the main export.
                pcall(healthCell,V.cells[start+5],row.unit)
                if type(UnitPowerPercent)=='function'then pcall(powerCell,V.cells[start+6],row.unit)end
            else byte(start+5,0);byte(start+6,0)end
        end
        V.hashCount=hashCount
        if not V.shown then V.shown=true;for _,cell in ipairs(V.cells)do cell:Show()end end
    end)
    if not ok then V.failed=true end
end

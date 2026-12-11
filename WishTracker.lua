-- Wish list of the ZENIAL Companion in the game: a small movable window with the items the player marked with the
-- star, what is available in the current zone on top. An item that reaches the bags or is worn is ticked off.
--
-- The list comes from CompanionWishes.lua, written by the Companion and read once at loading; the last list is kept
-- in the saved variables, so it stays without the Companion and after an update of the addon. Zones are recognised by
-- map and instance IDs, items by item ID. Own frames on UIParent, nothing protected.
local Z,A,L=ZenialCommunity,ZenialCommunity.Adapter,ZenialCommunity.Logic
local T,K=Z.Theme,Z.Kit
local W={WIDTH=270,HEADER=26,ROW=40,ROWS=8,DONE_FOR=6,QUIET=8,done={},offset=0}
Z.WishTracker=W
local function tr(...)return Z.T(...)end

-- ---- Reading the file: only fixed keys and types; a wish that does not fit is left out ----
local raw=ZenialCompanionWishes;ZenialCompanionWishes=nil
local function text(v)return type(v)=="string"and#v>0 and#v<=512 and not v:find("[%z\1-\31\127|]")and v or nil end
local function wish(row)
    if type(row)~="table"or not L.Int(row.id,1,10000000)or not L.Int(row.at,0,9999999999)then return nil end
    local out={id=row.id,at=row.at,de=text(row.de),en=text(row.en),icon=L.Int(row.icon,1,2147483647)and row.icon or nil,q=L.Int(row.q,0,7)and row.q or nil,level=L.Int(row.level,1,60)and row.level or nil,src={}}
    for _,place in ipairs(type(row.src)=="table"and row.src or{})do
        if #out.src<8 and type(place)=="table"and text(place.de)and text(place.en)then
            out.src[#out.src+1]={de=place.de,en=place.en,m=L.Int(place.m,1,1000000)and place.m or nil,i=L.Int(place.i,1,1000000)and place.i or nil}
        end
    end
    return out
end
local function list(rows)
    local out,seen={},{}
    for _,row in ipairs(type(rows)=="table"and rows or{})do
        local entry=#out<200 and wish(row)
        if entry and not seen[entry.id]then seen[entry.id]=true;out[#out+1]=entry end
    end
    return out
end
W.file=type(raw)=="table"and raw.v==1 and type(raw.chars)=="table"and raw.chars or nil
raw=nil

function W.Initialize()
    local root=ZenialCommunityDB;if type(root)~="table"or not Z.me or not Z.CompanionProtocol then return end
    if type(root.wishes)~="table"then root.wishes={}end
    local saved=root.wishes[Z.storageKey];saved=type(saved)=="table"and saved or{}
    local store={list=list(W.file and W.file[Z.CompanionProtocol.Source(Z.me.key)]or not W.file and saved.list or nil),got={}}
    -- When a wish was ticked off; only for wishes that are still on the list.
    for _,entry in ipairs(store.list)do
        local at=type(saved.got)=="table"and saved.got[entry.id]
        if L.Int(at,1,9999999999)then store.got[entry.id]=at end
    end
    W.file=nil;W.store=store
    root.wishes[Z.storageKey]=(#store.list>0)and store or nil
    -- What the character already has right after loading is ticked off without a notice.
    W.quietUntil=A.Clock()+W.QUIET
    W.Check()
end

-- The wishes that are still open: a star set again after the item was received opens it again.
function W.Open()
    local out={}
    for _,entry in ipairs(W.store and W.store.list or{})do
        local got=W.store.got[entry.id]
        if not got or got<entry.at then out[#out+1]=entry end
    end
    return out
end

local function have(id)
    local count=A.Call(C_Item and C_Item.GetItemCount or GetItemCount,id,true)
    if A.Safe(count)and type(count)=="number"and count>0 then return true end
    local worn=A.Call(C_Item and C_Item.IsEquippedItem or IsEquippedItem,id)
    return A.Safe(worn)and worn==true
end
local function german()return A.Call(GetLocale)=="deDE"end
function W.Name(entry)
    local name=(german()and entry.de or entry.en)or A.Call(C_Item and C_Item.GetItemInfo or GetItemInfo,entry.id)
    return A.Safe(name)and type(name)=="string"and name~=""and name or"#"..entry.id
end
local function qualityColor(quality)
    local color=type(ITEM_QUALITY_COLORS)=="table"and ITEM_QUALITY_COLORS[quality or 1]
    if type(color)=="table"and type(color.r)=="number"then return color.r,color.g,color.b end
end
local function colored(entry)
    local r,g,b=qualityColor(entry.q);local name=W.Name(entry)
    return r and string.format("|cff%02x%02x%02x%s|r",math.floor(r*255+.5),math.floor(g*255+.5),math.floor(b*255+.5),name)or name
end

-- Ticks off what the character has now.
function W.Check()
    if not W.store then return end
    local now,quiet,names=A.Clock(),A.Clock()<(W.quietUntil or 0),{}
    for _,entry in ipairs(W.Open())do
        if have(entry.id)then
            W.store.got[entry.id]=math.max(A.Now(),entry.at)
            if not quiet and W.Enabled()then
                W.done[#W.done+1]={entry=entry,untilAt=now+W.DONE_FOR};names[#names+1]=tr("%s received",colored(entry))
            end
        end
    end
    if names[1]and Z.UI and Z.UI.ShowWish then Z.UI.ShowWish(table.concat(names,"\n"))end
    W.Refresh()
end

-- The maps the character is on (with the zones around a cave or house) and the instance.
function W.Here()
    local maps,instance={},nil
    local id=A.Call(C_Map and C_Map.GetBestMapForUnit,"player")
    for _=1,6 do
        if not A.Safe(id)or not L.Int(id,1,1000000)then break end
        local info=A.Call(C_Map and C_Map.GetMapInfo,id)
        -- Map type 3 is a zone; above it are continents and the world.
        if type(info)=="table"and type(info.mapType)=="number"and info.mapType<3 then break end
        maps[id]=true
        if type(info)~="table"or info.mapType==3 then break end
        id=info.parentMapID
    end
    if A.Call(IsInInstance)==true and type(GetInstanceInfo)=="function"then
        local ok,_,_,_,_,_,_,_,number=pcall(GetInstanceInfo)
        if ok and A.Safe(number)and type(number)=="number"then instance=number end
    end
    return maps,instance
end
-- The lines of the window: what was just received, then what is here, then what the character can wear, by level.
function W.Lines()
    local out,maps,instance={},W.Here()
    local level=A.Call(UnitLevel,"player");level=A.Safe(level)and type(level)=="number"and level or 60
    for _,row in ipairs(W.done)do out[#out+1]={entry=row.entry,done=true,place=tr("Obtained")}end
    local open={}
    for _,entry in ipairs(W.Open())do
        local line={entry=entry,high=entry.level and entry.level>level or false}
        for _,place in ipairs(entry.src)do
            if place.m and maps[place.m]or place.i and place.i==instance then line.here=true;line.place=german()and place.de or place.en;break end
        end
        if not line.place then local first=entry.src[1];line.place=first and(german()and first.de or first.en)or tr("Source unknown")end
        open[#open+1]=line
    end
    table.sort(open,function(a,b)
        if(a.here==true)~=(b.here==true)then return a.here==true end
        if a.high~=b.high then return b.high end
        local x,y=a.entry.level or 0,b.entry.level or 0
        if x~=y then return x<y end
        return a.entry.id<b.entry.id
    end)
    for _,line in ipairs(open)do out[#out+1]=line end
    return out,#open
end

-- ---- Settings ----
function W.Enabled()return not Z.ui or Z.ui.wishTracker~=false end
function W.SetShown(on)
    if Z.ui then Z.ui.wishTracker=on==true end
    if Z.UI and Z.UI.wishOption then Z.UI.wishOption:SetChecked(on==true)end
    W.Refresh()
end
local function say(message)if DEFAULT_CHAT_FRAME and DEFAULT_CHAT_FRAME.AddMessage then DEFAULT_CHAT_FRAME:AddMessage("ZENIAL: "..message)end end
function W.Toggle()
    W.SetShown(not W.Enabled())
    if not W.Enabled()then say(tr("The wish list is hidden. /zenial wishlist shows it again."))
    elseif #W.Open()==0 then say(tr("Your wish list is empty."))end
end

-- ---- Window ----
local function place()
    local f,pos=W.window,Z.ui and Z.ui.wishPos
    f:ClearAllPoints()
    if pos then f:SetPoint("TOP",UIParent,"CENTER",pos.x,pos.y)
    -- Right half, beside the quest tracker: clear of the Companion strip at the top left.
    else f:SetPoint("TOPRIGHT",UIParent,"RIGHT",-290,140)end
end
local function savePlace()
    local f=W.window
    if type(f.GetLeft)=="function"and type(f.GetTop)=="function"then
        local left,top=A.Call(f.GetLeft,f),A.Call(f.GetTop,f)
        local ok,x,y=pcall(UIParent.GetCenter,UIParent)
        if ok and A.Safe(left,top,x,y)and type(left)=="number"and type(top)=="number"and type(x)=="number"and Z.ui then
            Z.ui.wishPos={x=math.floor(left+W.WIDTH/2-x+.5),y=math.floor(top-y+.5)}
        end
    end
    place()
end
local function tooltip(owner,id)
    if not id or not GameTooltip or not GameTooltip.SetOwner then return end
    GameTooltip:SetOwner(owner,"ANCHOR_LEFT")
    if GameTooltip.SetItemByID then pcall(GameTooltip.SetItemByID,GameTooltip,id)end
    if GameTooltip.Show then GameTooltip:Show()end
end
local function hideTooltip()if GameTooltip and GameTooltip.Hide then GameTooltip:Hide()end end
local function row(index)
    local f=CreateFrame("Frame",nil,W.window)
    f:SetSize(W.WIDTH,W.ROW);f:SetPoint("TOPLEFT",W.window,"TOPLEFT",0,-W.HEADER-(index-1)*W.ROW);f:EnableMouse(true)
    f.glow=f:CreateTexture(nil,"BORDER");f.glow:SetAllPoints(f);T.Tint(f.glow,"SetColorTexture","gold",.1)
    f.bar=f:CreateTexture(nil,"ARTWORK");f.bar:SetPoint("TOPLEFT");f.bar:SetPoint("BOTTOMLEFT");f.bar:SetWidth(3);T.Tint(f.bar,"SetColorTexture","gold")
    f.slot=K.ItemSlot(f,30);f.slot:SetPoint("LEFT",f,"LEFT",10,0)
    f.check=K.Icon(f.slot,"check",22,"success");f.check:SetPoint("CENTER")
    f.name=K.Text(f,"","body","text");f.name:SetPoint("TOPLEFT",f,"TOPLEFT",48,-5);f.name:SetWidth(W.WIDTH-58);f.name:SetJustifyH("LEFT");f.name:SetWordWrap(false)
    f.place=K.Text(f,"","caption","dim");f.place:SetPoint("BOTTOMLEFT",f,"BOTTOMLEFT",48,6);f.place:SetWidth(W.WIDTH-58);f.place:SetJustifyH("LEFT");f.place:SetWordWrap(false)
    f.level=K.Text(f,"","caption","warning");f.level:SetPoint("TOPRIGHT",f,"TOPRIGHT",-10,-6);f.level:SetJustifyH("RIGHT")
    f:SetScript("OnEnter",function(self)tooltip(self,self.slot.zenialItemID)end)
    f:SetScript("OnLeave",hideTooltip)
    return f
end
local function build()
    if W.window then return W.window end
    if not(T and K and type(CreateFrame)=="function"and UIParent)then return nil end
    local f=CreateFrame("Frame",nil,UIParent);W.window=f;W.rows={}
    f:SetSize(W.WIDTH,W.HEADER);f:SetFrameStrata("MEDIUM");f:SetClampedToScreen(true);f:SetMovable(true);f:EnableMouseWheel(true)
    f.bg=f:CreateTexture(nil,"BACKGROUND");f.bg:SetAllPoints(f);T.Tint(f.bg,"SetColorTexture","overlay",.78)
    local head=CreateFrame("Button",nil,f);f.head=head
    head:SetPoint("TOPLEFT");head:SetSize(W.WIDTH,W.HEADER);head:RegisterForDrag("LeftButton")
    head.bg=head:CreateTexture(nil,"BORDER");head.bg:SetAllPoints(head);T.Tint(head.bg,"SetColorTexture","side",.9)
    head.line=head:CreateTexture(nil,"ARTWORK");head.line:SetPoint("BOTTOMLEFT");head.line:SetPoint("BOTTOMRIGHT");head.line:SetHeight(1);T.Tint(head.line,"SetColorTexture","gold",.5)
    head.title=K.Text(head,tr("Wish list"),"body","goldBright");head.title:SetPoint("LEFT",10,0)
    head.count=K.Text(head,"","caption","dim");head.count:SetPoint("LEFT",head.title,"RIGHT",8,0)
    head:SetScript("OnDragStart",function()f:StartMoving()end)
    head:SetScript("OnDragStop",function()f:StopMovingOrSizing();savePlace()end)
    head:SetScript("OnClick",function()if Z.ui then Z.ui.wishCollapsed=not Z.ui.wishCollapsed end;W.Refresh()end)
    f.close=K.IconButton(head,"close",20,function()W.Toggle()end,tr("Close"));f.close:SetPoint("RIGHT",head,"RIGHT",-4,0)
    f.more=K.Text(f,"","caption","dim");f.more:SetPoint("BOTTOMLEFT",f,"BOTTOMLEFT",10,5)
    f:SetScript("OnMouseWheel",function(_,delta)W.offset=W.offset-delta;W.Refresh()end)
    f:Hide();place()
    return f
end
function W.Refresh()
    if not W.store then return end
    local lines,open=W.Lines()
    if #lines==0 or not W.Enabled()then if W.window then W.window:Hide()end;return end
    local f=build();if not f then return end
    local collapsed=Z.ui and Z.ui.wishCollapsed==true and #W.done==0
    W.offset=math.max(0,math.min(W.offset,#lines-W.ROWS))
    local shown=collapsed and 0 or math.min(W.ROWS,#lines)
    for index=1,math.max(shown,#W.rows)do
        local line=index<=shown and lines[W.offset+index]
        local r=W.rows[index]
        if line then
            if not r then r=row(index);W.rows[index]=r end
            local entry=line.entry
            r.slot:SetItem({itemID=entry.id,icon=entry.icon or A.Call(C_Item and C_Item.GetItemIconByID,entry.id),quality=entry.q})
            r.slot:SetAlpha(line.done and .5 or 1)
            r.check:SetShown(line.done==true)
            r.name:SetText(colored(entry))
            r.place:SetText(line.place);T.Tint(r.place,"SetTextColor",line.done and"success"or line.here and"goldBright"or"dim")
            r.level:SetText(line.high and tr("Level %d",entry.level)or"")
            r.name:SetWidth(W.WIDTH-58-(line.high and 56 or 0))
            r.glow:SetShown(line.here==true);r.bar:SetShown(line.here==true)
            r:Show()
        elseif r then r:Hide()end
    end
    local rest=collapsed and 0 or #lines-shown
    f.more:SetText(rest>0 and tr("%d more",rest)or"");f.more:SetShown(rest>0)
    f.head.count:SetText(tostring(open))
    f:SetHeight(W.HEADER+shown*W.ROW+(rest>0 and 20 or 0))
    f:Show()
end

-- ---- Events ----
local driver=CreateFrame("Frame");W.driver=driver
local CHECKS={BAG_UPDATE_DELAYED=true,PLAYER_EQUIPMENT_CHANGED=true}
for _,event in ipairs({"BAG_UPDATE_DELAYED","PLAYER_EQUIPMENT_CHANGED","PLAYER_ENTERING_WORLD","ZONE_CHANGED_NEW_AREA","ZONE_CHANGED","ZONE_CHANGED_INDOORS","PLAYER_LEVEL_UP"})do pcall(driver.RegisterEvent,driver,event)end
local function expire()
    local now,kept=A.Clock(),{}
    for _,entry in ipairs(W.done)do if entry.untilAt>now then kept[#kept+1]=entry end end
    if #kept==#W.done then return end
    W.done=kept
    if #kept==0 then driver:SetScript("OnUpdate",nil)end
    W.Refresh()
end
driver:SetScript("OnEvent",function(_,event)
    if not W.store then return end
    if CHECKS[event]then
        W.Check()
        if #W.done>0 then driver:SetScript("OnUpdate",expire)end
    else W.Refresh()end
end)
return W

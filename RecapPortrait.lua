-- Model picture for the monthly recap (RECAP-2-DESIGN.md, way A; contract in RECAP-2-PLAN.md, topic "portrait").
-- "Save for recap" with the Companion export on and the character consent given: a field above everything shows the
-- own character model, first on black, then on white. Each background is announced in one pixel-strip line with the
-- field's rectangle in physical window pixels; the Companion takes its pictures of that rectangle and cuts the model
-- free. Then the field offers the reload; the X closes it without one. OnUpdate runs only while the field is shown.
local Z,L,A=ZenialCommunity,ZenialCommunity.Logic,ZenialCommunity.Adapter
-- PREPARE gives the model time to load its gear textures; HOLD leaves the Companion room for a second pair of shots.
local P={MAX_W=640,MAX_H=960,PREPARE=1.5,HOLD=1.5,DONE_HOLD=.5,WAIT_MAX=10}
Z.RecapPortrait=P
local function tr(text)return Z.T and Z.T(text)or text end

-- Export running, character consent given and the portrait topic following it.
function P.Available()
    local C=Z.Companion;local s=C and C.settings
    return C~=nil and C.running==true and type(s)=="table"and s.enabled==true and type(s.categories)=="table"
        and s.categories.character==true and s.categories.portrait==true and type(CreateFrame)=="function"
end
-- Field size in physical pixels: half the window height at 2:3, within the contract limits.
function P.Size(width,height)
    local h=math.min(P.MAX_H,math.floor(height*.5))
    local w=math.min(P.MAX_W,math.floor(h*2/3),width)
    h=math.min(h,math.floor(w*3/2))
    return w,h
end
local function screen()
    local width,height=A.Call(GetPhysicalScreenSize)
    if not L.Int(width,64,100000)or not L.Int(height,64,100000)then return nil end
    return width,height
end
-- Rectangle of a frame in physical pixels from the window's top left corner; nil when it leaves the window or breaks a
-- contract limit. A frame unit is effectiveScale * physicalHeight / 768 pixels.
function P.Rect(frame)
    local width,height=screen();if not width or type(frame)~="table"then return nil end
    local scale=A.Call(frame.GetEffectiveScale,frame)
    local left,top=A.Call(frame.GetLeft,frame),A.Call(frame.GetTop,frame)
    local w,h=A.Call(frame.GetWidth,frame),A.Call(frame.GetHeight,frame)
    for _,v in ipairs({scale,left,top,w,h})do if type(v)~="number"or v~=v then return nil end end
    if scale<=0 then return nil end
    local k=scale*height/768
    local rect={x=math.floor(left*k+.5),y=math.floor(height-top*k+.5),w=math.floor(w*k+.5),h=math.floor(h*k+.5)}
    if rect.x<0 or rect.y<0 or rect.w<1 or rect.h<1 or rect.w>P.MAX_W or rect.h>P.MAX_H or rect.x+rect.w>width or rect.y+rect.h>height then return nil end
    return rect
end

local function call(object,method,...)
    local fn=object and object[method]
    if type(fn)=="function"then return pcall(fn,object,...)end
    return false
end
local function build()
    local T=Z.Theme
    local canvas=CreateFrame("Frame",nil,UIParent);P.canvas=canvas
    canvas:SetFrameStrata("TOOLTIP");canvas:SetFrameLevel(9000);canvas:EnableMouse(false)
    if type(canvas.SetIgnoreParentAlpha)=="function"then canvas:SetIgnoreParentAlpha(true)end
    local background=canvas:CreateTexture(nil,"BACKGROUND");background:SetAllPoints(canvas);P.background=background
    local ok,model=pcall(CreateFrame,"PlayerModel",nil,canvas)
    if ok and model then model:SetAllPoints(canvas);P.model=model end
    local panel=CreateFrame("Frame","ZenialCommunityRecapPortrait",UIParent,BackdropTemplateMixin and"BackdropTemplate"or nil);P.panel=panel
    panel:SetFrameStrata("FULLSCREEN_DIALOG");panel:EnableMouse(true)
    panel:SetPoint("TOPLEFT",canvas,"TOPLEFT",-18,72);panel:SetPoint("BOTTOMRIGHT",canvas,"BOTTOMRIGHT",18,-64)
    if UISpecialFrames then UISpecialFrames[#UISpecialFrames+1]="ZenialCommunityRecapPortrait"end
    if T and T.Shell then T.Shell(panel)end
    local title=panel:CreateFontString(nil,"OVERLAY","GameFontNormalLarge");title:SetPoint("TOPLEFT",24,-24);title:SetText(tr("Picture for the recap"))
    if Z.Kit and Z.Kit.DialogHeader then pcall(Z.Kit.DialogHeader,panel,title)end
    P.closeButton=Z.UI and Z.UI.CloseButton and Z.UI.CloseButton(panel,-5,-5,function()panel:Hide()end)
    local status=panel:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall");status:SetPoint("BOTTOMLEFT",24,40);status:SetPoint("BOTTOMRIGHT",-24,40)
    status:SetJustifyH("LEFT");P.status=status
    local reload=T and T.Button and T.Button(panel,tr("Reload"),140,26,function()ReloadUI()end,"primary")
    if not reload then reload=CreateFrame("Button",nil,panel,"UIPanelButtonTemplate");reload:SetSize(140,26);reload:SetText(tr("Reload"));reload:SetScript("OnClick",function()ReloadUI()end)end
    reload:SetPoint("BOTTOMRIGHT",-20,10);P.reload=reload
    panel:SetScript("OnHide",function()P.Stop()end)
end
-- Fixed pose: the front of the character, the whole body, the stand animation frozen where the client allows it.
local function pose(model)
    if not model then return end
    call(model,"ClearModel");call(model,"SetUnit","player")
    call(model,"SetPortraitZoom",0);call(model,"SetCamDistanceScale",1);call(model,"SetPosition",0,0,0);call(model,"SetFacing",0)
    call(model,"SetAnimation",0);call(model,"FreezeAnimation",0,0,0);call(model,"SetPaused",true)
end
local function background(r,g,b)P.background:SetColorTexture(r,g,b,1);P.background:Show()end
local function finish(ok)
    P.canvas:SetScript("OnUpdate",nil);P.state=ok and"done"or"failed"
    if Z.Companion then Z.Companion.portrait=nil end
    P.background:Hide()
    P.status:SetText(tr(ok and"Done. Reload to save the recap."or"No picture possible. Reload saves the recap without it."))
    P.reload:Enable()
end
-- Sends the line of the next phase; the field holds it until HOLD seconds after the line was first shown.
local function phase(name)
    P.state,P.since=name,A.Clock()
    local data={id=P.id,phase=name,x=P.rect.x,y=P.rect.y,w=P.rect.w,h=P.rect.h}
    if not Z.Companion.SendPortrait(data)then finish(false)end
end
local function step()
    local clock=A.Clock()
    if P.state=="prepare"then
        if clock-P.since<P.PREPARE then return end
        P.rect=P.Rect(P.canvas)
        if not P.rect or not P.Available()then finish(false);return end
        background(0,0,0);phase("black");return
    end
    local sent=Z.Companion.PortraitSentAt and Z.Companion.PortraitSentAt()
    if not sent then if clock-P.since>P.WAIT_MAX then finish(false)end;return end
    if P.state=="black"then if clock-sent>=P.HOLD then background(1,1,1);phase("white")end
    elseif P.state=="white"then if clock-sent>=P.HOLD then phase("done")end
    elseif P.state=="done"then if clock-sent>=P.DONE_HOLD then finish(true)end end
end
-- The button "Save for recap": false when the field cannot be shown (the caller reloads at once).
function P.Start()
    if not P.Available()or A.Call(InCombatLockdown)==true then return false end
    local width,height=screen();if not width then return false end
    if not P.panel then build()end
    local w,h=P.Size(width,height)
    local scale=A.Call(UIParent.GetEffectiveScale,UIParent)
    if type(scale)~="number"or scale<=0 then return false end
    -- One canvas unit is one physical pixel; the field sits in the middle of the window on whole pixels.
    local canvas=P.canvas
    canvas:SetScale(768/height/scale);canvas:SetSize(w,h)
    canvas:ClearAllPoints();canvas:SetPoint("TOPLEFT",UIParent,"TOPLEFT",math.floor((width-w)/2),-math.floor((height-h)/2))
    P.id=Z.CompanionProtocol.Source(tostring(A.Now())..":"..tostring(A.Clock())):sub(1,8)
    P.rect=nil;P.state,P.since="prepare",A.Clock()
    if GameTooltip and GameTooltip.Hide then pcall(GameTooltip.Hide,GameTooltip)end
    background(.05,.05,.05);pose(P.model)
    P.status:SetText(tr("Please wait a moment ..."));P.reload:Disable()
    canvas:Show();P.panel:Show()
    canvas:SetScript("OnUpdate",step)
    return true
end
-- "Save for recap" (settings button and /zenial rueckblick): not in combat; the model picture first when possible, else
-- the reload at once. say: shows a short message to the player.
function P.Save(say)
    if A.Call(InCombatLockdown)==true then if say then say(tr("Not possible in combat."))end;return end
    if P.Start()then return end
    ReloadUI()
end
-- Closing the field: the capture stops, nothing is sent any more.
function P.Stop()
    if P.canvas then P.canvas:SetScript("OnUpdate",nil);P.canvas:Hide()end
    if P.state~="done"and P.state~="failed"then P.state="closed"end
    if Z.Companion then Z.Companion.portrait=nil end
end

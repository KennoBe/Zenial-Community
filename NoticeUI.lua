-- Local notification cards. Dismissing a card never clears unread activity data.
local Z,U,T,A=ZenialCommunity,ZenialCommunity.UI,ZenialCommunity.Theme,ZenialCommunity.Adapter
local frames,sequence,layingOut={},0,false
local function noticeTop()return math.min(240,math.floor(UIParent:GetHeight()*.28))end
function U.LayoutNotices()
    if layingOut then return end;layingOut=true
    local active={};for _,f in ipairs(frames)do if f:IsShown()then active[#active+1]=f end end
    -- A pinned card (active PvP help call) keeps the first place; short messages never push it out.
    table.sort(active,function(a,b)
        if(a.noticePinned==true)~=(b.noticePinned==true)then return a.noticePinned==true end
        return(a.noticeSequence or 0)>(b.noticeSequence or 0)
    end)
    local screen=UIParent:GetHeight();local top=noticeTop()
    -- On a holder of ZENIAL UI the cards start there; in the lower half of the screen they stack upwards.
    local host,y,room,corner,sign=U.noticeHost,top,screen-24,'TOPRIGHT',-1
    if host then
        local ratio=host:GetEffectiveScale()/UIParent:GetEffectiveScale()
        local high,low=host:GetTop(),host:GetBottom()
        y=0;room=screen-top-24
        if high and low then
            high,low=high*ratio,low*ratio
            if(high+low)/2<screen/2 then corner='BOTTOMRIGHT';sign=1;room=screen-low-24 else room=high-24 end
        end
    end
    for i,f in ipairs(active)do
        local measured=A.Call(f.text.GetStringHeight,f.text)or 44
        local extra=54+(f.noticeFooter or 0) -- heading, margins and a row of buttons below the text
        local height=math.max(f.noticeMinHeight,math.ceil(measured)+extra)
        if i>3 or y+height>room or U.noticesHidden then f:Hide()
        else
            f:SetHeight(height);f.text:SetHeight(height-extra)
            f:ClearAllPoints();f:SetPoint(corner,host or UIParent,corner,host and 0 or -20,sign*y);y=y+height+10
        end
    end
    layingOut=false
end
function U.NewNotice(name,height)
    local f=CreateFrame('Button',name,UIParent,BackdropTemplateMixin and'BackdropTemplate'or nil)
    local width=340;f.noticeMinHeight=math.max(96,height)
    f:SetSize(width,f.noticeMinHeight);f:SetFrameStrata('DIALOG');f:SetClampedToScreen(true);f:RegisterForClicks('LeftButtonUp')
    -- Raised card with a shadow and a gold marker on the left (palette only).
    if T then T.Panel(f,'raised');if T.Shadow then T.Shadow(f,10,.5)end;if Z.Kit then Z.Kit.Accent(f,'gold')end elseif f.SetBackdrop then
        f:SetBackdrop({bgFile='Interface\\Tooltips\\UI-Tooltip-Background',edgeFile='Interface\\Tooltips\\UI-Tooltip-Border',tile=true,tileSize=16,edgeSize=12,insets={left=4,right=4,top=4,bottom=4}})
        f:SetBackdropColor(.045,.031,.021,.99);f:SetBackdropBorderColor(.72,.49,.18,1)
    end
    local function text(font,x,y,w)
        local t=f:CreateFontString(nil,'OVERLAY',font);t:SetPoint('TOPLEFT',x,y);t:SetWidth(w);t:SetJustifyH('LEFT');t:SetJustifyV('TOP');t:SetWordWrap(true);return t
    end
    f.heading=text('GameFontNormal',16,-12,width-60);f.heading:SetHeight(18);if T then T.Tint(f.heading,'SetTextColor','goldBright')else f.heading:SetTextColor(1,.8,.27,1)end;f.heading:SetText(Z.T('New update'))
    f.text=text('GameFontHighlightSmall',16,-38,width-32);f.text:SetHeight(f.noticeMinHeight-54);if T then T.Tint(f.text,'SetTextColor','text')else f.text:SetTextColor(.96,.9,.76,1)end
    local close=Z.UI.CloseButton(f,-6,-6,function()f:Hide()end,24);f.closeButton=close
    f:SetScript('OnShow',function(self)
        sequence=sequence+1;self.noticeSequence=sequence
        if not self.skipHistory and Z.Notifications then Z.Notifications.Log(self.heading:GetText(),self.text:GetText())end
        U.LayoutNotices()
    end)
    f:SetScript('OnHide',function(self)self.hovered=false;U.LayoutNotices()end)
    f:SetScript('OnEnter',function(self)self.hovered=true end)
    f:SetScript('OnLeave',function(self)self.hovered=false;if self.hideAt then self.hideAt=math.max(self.hideAt,A.Clock()+3)end end)
    frames[#frames+1]=f;f:Hide();return f
end
-- ZENIAL UI: while it runs, the cards are one element of its layout editor and start at a holder there.
local function example(open)
    local f=U.noticeSample
    if not open then if f then f:Hide()end;return end
    if not f then
        f=U.NewNotice(nil,96);U.noticeSample=f;f.skipHistory=true
        f.heading:SetText(Z.T('Info cards'));f.text:SetText(Z.T('Messages from ZENIAL Community appear here.'))
    end
    f:Show()
end
function U.ConnectNotices()
    local ui=_G.ZenialUI
    if not ui or not ui.AddElement then return end
    ui.AddElement('community_notices',{title=Z.T('Info cards'),size={340,96},place={point='TOPRIGHT',x=-20,y=-noticeTop()},
        apply=function(holder,shown)U.noticeHost=holder;U.noticesHidden=not shown or nil;U.LayoutNotices()end,editor=example})
end
if type(CreateFrame)=='function'then
    local login=CreateFrame('Frame');login:RegisterEvent('PLAYER_LOGIN');login:SetScript('OnEvent',U.ConnectNotices)
end

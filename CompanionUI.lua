local Z,C,A=ZenialCommunity,ZenialCommunity.Companion,ZenialCommunity.Adapter
local function tr(...)return Z.T(...)end
-- Shown texts go through Z.T (Locale.lua); the state and reason keys below are the English originals.
local states={disabled='Disabled',blocked='Export stopped',unverified='Export active'}
local reasons={['Pixel transport requires verification in the companion.']='Pixel strip transmitting.'}
local function label(parent,value,x,y,w,h)
    local f=parent:CreateFontString(nil,'OVERLAY','GameFontHighlight');f:SetPoint('TOPLEFT',x,y);f:SetSize(w,h);f:SetJustifyH('LEFT');f:SetJustifyV('TOP');f:SetText(value);return f
end
local function button(parent,value,x,y,w,fn)
    local b=CreateFrame('Button',nil,parent,'UIPanelButtonTemplate');b:SetPoint('TOPLEFT',x,y);b:SetSize(w,28);b:SetText(value);b:SetScript('OnClick',fn);if Z.Theme then Z.Theme.StyleButton(b)end;return b
end
function C.PageShown()
    local page=Z.UI and Z.UI.companionPage
    return page~=nil and page:IsVisible()==true
end
function C.RefreshUI()
    if Z.UI and Z.UI.RefreshSettingsCompanionSummary then Z.UI.RefreshSettingsCompanionSummary()end
    local join=Z.NetworkSetup and Z.NetworkSetup.joinFrame;if join and join.companionEnable then join.companionEnable:SetChecked(C.settings and C.settings.enabled==true)end
    C.RefreshEvents()
    if Z.UI and Z.UI.RefreshCompanionPage then Z.UI.RefreshCompanionPage()end
end
-- The Companion page of the Community window (page 14): the only place with the export switch. Opening it changes
-- nothing about the export state; only the buttons on it do.
local DOWNLOAD_LINK='https://discord.zenial.net/zenial-companion'
function Z.UI.CreateCompanionPage(helpers)
    local U=Z.UI;local T,K=Z.Theme,Z.Kit
    local page=U.pages and U.pages[14];if not page then return end
    local pLabel,pButton,pCheck=helpers.label,helpers.button,helpers.checkbox
    page.zenialOwnLayout=true;U.companionPage=page
    local specs,plates={},{}
    local function put(frame,x,y,w,extra)specs[#specs+1]={frame=frame,x=x,y=y,w=w,extra=extra};return frame end
    local function plate(x,y,w,h)if K and K.Plate then plates[#plates+1]={K.Plate(page,'surface'),x,y,w,h}end end
    local function heading(key,x,y,w)
        local text=tr(key);local caption=pLabel(page,K and K.Upper(text)or text,0,0,w,'GameFontHighlightSmall');caption:SetHeight(12)
        if T and T.Font then T.Font(caption,'overline','goldDim')end
        return put(caption,x,y,w)
    end
    local function text(value,x,y,w,height,font)
        local line=pLabel(page,value,0,0,w,font or 'GameFontHighlightSmall');line:SetHeight(height)
        if line.SetWordWrap then line:SetWordWrap(true)end
        if T and T.Tint then T.Tint(line,'SetTextColor','dim')end
        return put(line,x,y,w)
    end
    plate(0,0,850,118);plate(0,130,414,160);plate(426,130,424,160);plate(0,302,850,104)
    -- Export
    heading('Export',16,14,300)
    page.exportStatus=put(pLabel(page,'',0,0,540,'GameFontNormalLarge'),16,32,540);page.exportStatus:SetHeight(18)
    text('Account and character data are exported, including chat and private notes.',16,58,560,28,'GameFontHighlight')
    page.introText=text('',16,92,560,14);page.introText:Hide()
    page.exportButton=put(pButton(page,tr('Enable export'),0,0,234,function()
        C.SetExportEnabled(not(C.settings and C.settings.enabled==true));C.RefreshUI()
    end,'primary'),600,34,234);page.exportButton:SetHeight(44)
    -- Download and PC
    heading('Companion on your PC',16,142,380)
    text('Download companion:',16,164,380,14,'GameFontHighlight')
    local link=CreateFrame('EditBox',nil,page,'InputBoxTemplate');page.downloadLink=link;link:SetHeight(24);link:SetAutoFocus(false);link:SetText(DOWNLOAD_LINK)
    link:SetScript('OnEditFocusGained',function(self)self:HighlightText()end);link:SetScript('OnEscapePressed',function(self)self:ClearFocus()end)
    put(link,22,184,378)
    text('Pairing happens in the Companion on your PC.',16,216,382,28)
    text('Read only: the browser and external devices execute nothing in the game. Pixels must be visibly rendered. The companion marks data as stale when minimized or reception stops.',16,246,382,40)
    -- Options
    heading('Options',442,142,380)
    local areas=pCheck(page,tr('Show quest objective areas · paused in combat'),0,0,396,function(self)C.SetQuestAreasEnabled(self:GetChecked()==true);C.RefreshUI()end)
    page.questAreaEnable=areas;put(areas,438,164,396,'check')
    page.eventsButton=put(pButton(page,tr('Choose events'),0,0,190,function()C.ShowEvents()end),442,196,190)
    page.detailsToggle=put(pButton(page,tr('Technical details'),0,0,190,function()
        page.detailsExpanded=not page.detailsExpanded
        page.status:SetShown(page.detailsExpanded)
        page.detailsToggle:SetText(tr(page.detailsExpanded and 'Hide technical details' or 'Technical details'))
    end),642,196,190)
    page.detailsExpanded=false
    page.status=text('',442,232,392,56);page.status:Hide()
    -- Recap and wish list
    heading('Recap and wish list',16,314,400)
    page.recapSave=put(pButton(page,tr('Save for recap'),0,0,230,function()Z.RecapPortrait.Save(U.Message)end),16,336,230)
    text('Recap values come from the game file after /reload or logging out.',262,340,572,28)
    text('New wishes from the browser arrive in the game when you log in or /reload.',16,376,818,14)
    function U.LayoutCompanionPage()
        local f=page:GetWidth();f=(type(f)=='number'and f>0)and f/856 or 1
        for _,spec in ipairs(plates)do spec[1]:Place(spec[2]*f,spec[3],spec[4]*f,spec[5])end
        for _,spec in ipairs(specs)do
            local frame=spec.frame;frame:ClearAllPoints();frame:SetPoint('TOPLEFT',page,'TOPLEFT',spec.x*f,-spec.y)
            if spec.extra=='check'then
                frame:SetWidth(24);local caption=frame.text
                if caption then caption:ClearAllPoints();caption:SetPoint('TOPLEFT',page,'TOPLEFT',(spec.x+27)*f,-(spec.y+4));caption:SetWidth((spec.w-27)*f)end
            else frame:SetWidth(spec.w*f)end
        end
    end
    function U.RefreshCompanionPage()
        if not C.settings or not page:IsShown()then return end
        local s=C.Status();local on=C.settings.enabled==true
        page.exportStatus:SetText(tr(on and(s.state=='blocked'and'Export stopped'or'Export active')or'Export disabled'))
        page.exportButton:SetText(tr(on and'Disable export'or'Enable export'))
        page.questAreaEnable:SetChecked(C.settings.questAreasEnabled==true)
        local state=tr(states[s.state]or s.state);local reason=s.reason;if reasons[reason]then reason=tr(reasons[reason])end
        page.status:SetText(state..'\n'..tr('Pixel packets: %d · data lines: %d · timer-origin: %d',s.pixelPackets,s.sent,s.automatic)..'\n'..reason..(C.settings.questAreasEnabled and'\n'..tr('Quest areas: ')..(C.QuestAreas.state or'waiting')..' · '..tostring(C.QuestAreas.completed or 0)..'/'..tostring(#(C.QuestAreas.ids or{}))..' · '..string.format('%.2f ms',C.QuestAreas.maxStepMs or 0)..(C.QuestAreas.reason and' · '..C.QuestAreas.reason or'')or''))
    end
    page:HookScript('OnShow',function()U.LayoutCompanionPage();U.RefreshCompanionPage()end)
    page:HookScript('OnHide',function()page.introText:Hide();page.downloadLink:ClearFocus()end)
    if U.frame and U.frame.HookScript then U.frame:HookScript('OnHide',function()page.introText:Hide()end)end
    U.LayoutCompanionPage()
end
-- Opens the Companion page in the Community window (the window opens if it is closed). `introduction` adds the
-- sentence for the one-time introduction.
function C.Show(introduction)
    if Z.NetworkSetup and Z.NetworkSetup.IsUnsupportedBeta()then return Z.NetworkSetup.ShowBetaNotice()end
    if not C.settings then if Z.Initialize then Z.Initialize()end;if not C.settings then return end end
    local U=Z.UI;if not U or not U.Create then return end
    U.Create();if not U.frame:IsShown()then U.frame:Show()end
    local page=U.companionPage;if not page then return end
    if introduction then page.introText:SetText(tr('New in 5.x: your WoW in a browser and on external devices. The companion is optional.'));page.introText:Show()else page.introText:Hide()end
    if not U.Navigate('companion')then return end
    if U.frame.Raise then U.frame:Raise()end
    C.MarkIntroductionSeen();C.RefreshUI()
end

-- Event selection: a main switch and one check per event type, grouped by source. The types come from the
-- generated catalog; a group is shown only while its addon is loaded. Texts are the fixed names the companion
-- dashboard uses too.
local EVENT_LABELS={
    {'community.player.died','Death'},{'community.player.level_up','Level up'},
    {'community.pvp.help_received','PvP call for help'},{'community.rivalry.kill','Enemy defeated'},
    {'community.rivalry.death','Defeated by enemy'},{'community.rivalry.duel','Duel'},
    {'watch.enemy_targets_me','Enemy is targeting you'},{'watch.stealth_detected','Stealthed enemy spotted'},
    {'watch.rival_detected','Rival nearby'},{'crit.kill','Kill'},{'crit.streak','Killing streak'},
    {'crit.crit','Critical hit'},{'crit.proc','Proc'}}
local EVENT_GROUPS={{source='community',title='ZENIAL Community'},{source='watch',title='ZENIAL Watch',addon='ZenialWatch'},{source='crit',title='ZENIAL Crit',addon='ZenialCrit'}}
local eventOrder,eventLabel={},{}
for index,row in ipairs(EVENT_LABELS)do eventOrder[row[1]]=index;eventLabel[row[1]]=row end
function C.EventLabel(eventType)local row=eventLabel[eventType];return row and tr(row[2])or eventType end
local function addonLoaded(name)
    if not name then return true end
    local state=Z.UI and Z.UI.GetAddonState and Z.UI.GetAddonState({addon=name})
    return state~=nil and(state.kind=='ready'or state.kind=='legacy'or state.kind=='window')
end
-- Visible groups with their event types in display order.
function C.EventGroups()
    local out={};local catalog=Z.EventCatalog;if not catalog then return out end
    for _,group in ipairs(EVENT_GROUPS)do
        if addonLoaded(group.addon)then
            local types={};for name,entry in pairs(catalog.types)do if entry.source==group.source then types[#types+1]=name end end
            table.sort(types,function(a,b)local x,y=eventOrder[a]or 1000,eventOrder[b]or 1000;if x~=y then return x<y end;return a<b end)
            if#types>0 then out[#out+1]={source=group.source,title=group.title,types=types}end
        end
    end
    return out
end
function C.RefreshEvents()
    local f=C.eventUI;if not f or not f:IsShown()or not C.settings then return end
    local on=C.settings.eventsEnabled==true
    f.main:SetChecked(on)
    local visible={};for _,group in ipairs(C.EventGroups())do visible[group.source]=group end
    local column,rows=0,0
    for _,group in ipairs(EVENT_GROUPS)do
        local block=f.groups[group.source];local data=visible[group.source]
        block.title:SetShown(data~=nil)
        for _,check in pairs(block.checks)do check:Hide();check.label:Hide()end
        if data then
            local x=24+column*236;column=column+1;rows=math.max(rows,#data.types)
            block.title:ClearAllPoints();block.title:SetPoint('TOPLEFT',x,-150)
            for index,name in ipairs(data.types)do
                local check=block.checks[name]
                check:ClearAllPoints();check:SetPoint('TOPLEFT',x,-174-(index-1)*28);check:Show()
                check:SetChecked(C.EventTypeEnabled(name));check:SetEnabled(on)
                check.label:ClearAllPoints();check.label:SetPoint('TOPLEFT',x+34,-178-(index-1)*28);check.label:SetAlpha(on and 1 or .5);check.label:Show()
            end
        end
    end
    rows=math.max(rows,1)
    f.close:ClearAllPoints();f.close:SetPoint('TOPLEFT',590,-(184+rows*28))
    f:SetHeight(240+rows*28)
end
function C.ShowEvents()
    if not C.settings then if Z.Initialize then Z.Initialize()end;if not C.settings then return end end
    if not C.eventUI then
        local f=CreateFrame('Frame','ZenialCompanionEvents',UIParent,BackdropTemplateMixin and'BackdropTemplate'or nil);C.eventUI=f
        f:SetSize(750,420);f:SetPoint('CENTER');f:SetFrameStrata('FULLSCREEN_DIALOG');f:SetFrameLevel(310);f:SetToplevel(true);f:EnableMouse(true);f:SetMovable(true);f:SetClampedToScreen(true);f:RegisterForDrag('LeftButton')
        f:SetScript('OnDragStart',function(self)self:StartMoving()end);f:SetScript('OnDragStop',function(self)self:StopMovingOrSizing()end)
        if Z.Theme then Z.Theme.Shell(f)end
        label(f,tr('Events'),24,-22,630,28)
        f.note=label(f,tr('Events go to the companion, where they can trigger actions.'),24,-60,700,24)
        local main=CreateFrame('CheckButton',nil,f,'UICheckButtonTemplate');f.main=main;main:SetPoint('TOPLEFT',24,-96);main:SetSize(26,26)
        label(f,tr('Send events'),58,-100,400,24)
        main:SetScript('OnClick',function(self)C.SetCategory('events',self:GetChecked()==true);C.RefreshUI()end)
        if Z.Theme then Z.Theme.StyleCheckbox(main)end
        f.groups={}
        for _,group in ipairs(EVENT_GROUPS)do
            local block={checks={},title=label(f,group.title,24,-150,220,22)};f.groups[group.source]=block
            for name,entry in pairs(Z.EventCatalog and Z.EventCatalog.types or{})do
                if entry.source==group.source then
                    local check=CreateFrame('CheckButton',nil,f,'UICheckButtonTemplate');check:SetSize(26,26);block.checks[name]=check
                    check.label=label(f,C.EventLabel(name),58,-178,196,24)
                    check:SetScript('OnClick',function(self)C.SetEventType(name,self:GetChecked()==true)end)
                    if Z.Theme then Z.Theme.StyleCheckbox(check)end
                end
            end
        end
        f.close=button(f,tr('Close'),590,-300,125,function()f:Hide()end)
        f:SetScript('OnShow',C.RefreshEvents);UISpecialFrames=UISpecialFrames or{};UISpecialFrames[#UISpecialFrames+1]='ZenialCompanionEvents'
    end
    C.eventUI:SetFrameStrata('FULLSCREEN_DIALOG');C.eventUI:SetFrameLevel(310);C.eventUI:Show();C.RefreshEvents()
end

-- Per-character introduction: new installations and existing 4.x characters have
-- no major-5 acknowledgement. No activation, focus acquisition or game action.
function C.InitializeIntroduction()
    local store=Z.db
    C.introductionPending=type(store)=='table'and(type(store.companionIntroductionMajor)~='number'or store.companionIntroductionMajor<5)
    C.introductionDue=A.Clock()+6
end
function C.MarkIntroductionSeen()
    local store=Z.db
    if type(store)=='table'and(type(store.companionIntroductionMajor)~='number'or store.companionIntroductionMajor<5)then store.companionIntroductionMajor=5 end
    C.introductionPending=false
end
function C.TickIntroduction()
    if Z.NetworkSetup and Z.NetworkSetup.IsUnsupportedBeta()then return end
    if not C.introductionPending or not C.settings or not Z.db or not Z.db.consent or not Z.db.autoDiscovery or not Z.identityReady or Z.offlineOnly or A.Clock()<(C.introductionDue or 0)or A.Call(InCombatLockdown)~=false then return end
    local S=Z.NetworkSetup
    if S and((S.joinFrame and S.joinFrame:IsShown())or(S.frame and S.frame:IsShown()))then return end
    if Z.UI and Z.UI.frame and Z.UI.frame:IsShown()then return end
    -- Give asynchronous lounge membership metadata its normal first opportunity.
    if S and S.MissingGroup then local _,ready=S.MissingGroup();if not ready and A.Clock()<C.introductionDue+10 then return end end
    C.Show(true)
end
function C.AddIntroductionToJoin(f,top)
    label(f,tr('ZENIAL Companion · optional'),20,top,480,22)
    label(f,tr('Read only. Export applies to your whole account, including chat and private notes.'),20,top-26,480,38)
    local check=CreateFrame('CheckButton',nil,f,'UICheckButtonTemplate');f.companionEnable=check;check:SetPoint('TOPLEFT',20,top-66);check:SetSize(26,26)
    label(f,tr('Enable companion export'),52,top-70,440,22)
    check:SetScript('OnClick',function(self)C.SetExportEnabled(self:GetChecked()==true);C.RefreshUI()end)
    if Z.Theme then Z.Theme.StyleCheckbox(check)end
    label(f,tr('Download companion:'),20,top-100,480,22)
    local link=CreateFrame('EditBox',nil,f,'InputBoxTemplate');f.companionDownload=link;link:SetPoint('TOPLEFT',26,top-126);link:SetSize(470,24);link:SetAutoFocus(false);link:SetText('https://discord.zenial.net/zenial-companion')
    link:SetScript('OnEditFocusGained',function(self)self:HighlightText()end);link:SetScript('OnEscapePressed',function(self)self:ClearFocus()end)
    button(f,tr('Set up companion'),20,top-166,220,function()C.Show()end)
end

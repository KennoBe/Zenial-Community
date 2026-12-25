-- User-facing navigation over the existing workflows. No transport changes.
local Z,U,L,A=ZenialCommunity,ZenialCommunity.UI,ZenialCommunity.Logic,ZenialCommunity.Adapter
local H
local function tr(s)return Z.T(s)end
function U.OpenActivityCreator()
    U.CloseDialogs();Z.UIState.activityInputs={}
    U.ShowActivityStep(1);U.ConfigureActivityCreator()
end
function U.ConfigureActivityCreator()
    local kind=U.creatorKind:GetText();local values=Z.GroupFinder.Activities[kind]or(kind=='QUEST'and{'Questing','Level together'}or{})
    U.creatorGoal:SetOptions(values,U.creatorGoal:GetText());H.showControl(U.creatorGoal,kind~='CUSTOM');H.showControl(U.creatorText,kind=='CUSTOM')
    local names={};for name in pairs(Z.db.groupTemplates or{})do names[#names+1]=name end;table.sort(names)
    if U.creatorTemplate then
        local options={'Choose template'};for _,name in ipairs(names)do options[#options+1]=name end
        U.creatorTemplate:SetOptions(options,U.creatorTemplate:GetText())
        H.showControl(U.creatorTemplate,U.creatorWhen:GetText()=='NOW'and kind~='QUEST')
    end
    if U.creatorHint then
        U.creatorHint:SetText(tr(U.creatorWhen:GetText()=='NOW'and'Creates a live request that you review before it is published.'or'Creates a scheduled event that others can apply to after you publish it.'))
        U.creatorHint:SetShown(U.activityStep==1 or U.activityStepBody==nil)
    end
end
function U.ContinueActivityCreator()
    local kind,when=U.creatorKind:GetText(),U.creatorWhen:GetText();local goal=kind=='CUSTOM'and U.creatorText:GetText()or U.creatorGoal:GetText()
    local template=U.creatorTemplate and U.creatorTemplate:GetText()
    if when=='NOW'and kind~='QUEST'and template and template~=''and template~='Choose template'then
        local g=Z.GroupFinder.FromTemplate(template)
        if not g then U.Message(tr('Choose a template first.'));return end
        U.creatorFlow=true;U.OpenGroupEditor(g);return
    end
    if not L.Text(goal,64)or not goal:find('%S')then U.Message(tr('Enter an activity.'));return end
    U.creatorFlow=true
    if when=='PLANNED'then U.OpenScheduledEditor(nil);U.scheduledActivity:SetText(goal);U.ConfigureScheduledActivity(kind,goal)
    elseif kind=='QUEST'then
        U.OpenQuestEditor(Z.db.quest);U.questFields.title:SetText(goal)
    else
        U.OpenGroupEditor(Z.db.lfg[1])
        U.groupKind:SetText(kind);U.GroupKind(kind,goal);if kind=='CUSTOM'then U.groupCustom:SetText(goal)end
    end
end
-- Lays out the member detail card (header, facts, private-category chips, note, actions). Everything that
-- belongs to the selected member is placed here, for the two-column and the compact (full width) page.
function U.RefreshMemberCategories()
    if not U.memberCategoryFrame then return end;if U.SyncCategoryControls then U.SyncCategoryControls()end
    U.categoryKey=U.memberKey;U.RefreshCategoryPanel()
    local page=U.pages[1];local compact=U.compactArea=='members';local h=page:GetHeight();local horizontal=page:GetWidth()/856
    local x0=(compact and 0 or 570)*horizontal;local W=(compact and 820 or 280)*horizontal;local pad=12;local inner=W-pad*2
    local top=compact and 46 or 70;local bottom=h-6;local card=U.memberCard
    -- In the compact layout the card spans the page width, so it has to end above the page's footer buttons
    -- (in the wide layout they sit left of the card).
    if compact and U.memberContactDiary then
        local _,_,_,_,footerY=U.memberContactDiary:GetPoint(1)
        if type(footerY)=='number'then bottom=math.min(bottom,-footerY-8)end
    end
    if U.memberFilterBar then U.memberFilterBar:SetShown(not compact)end
    -- The diary button of the filter bar is hidden in the full-width card: the footer one stands in for it there only.
    if U.memberContactDiary then U.memberContactDiary:SetShown(compact)end
    local showCategories=U.memberKey~=nil and U.memberKey~=Z.me.key and not Z.db.blocked[U.memberKey]
    local headerHeight=U.memberCardHasMember and 82 or 12
    -- Private categories are one multi-select field: a dropdown button on the card and a popup that lists
    -- every category as a toggle (the same chips as before, stacked; several can be on at once).
    local C=Z.SocialCategories
    local scroll=U.memberCategoryScroll;local chipRow,chipGap=22,4;local count=0
    local popup=U.memberCategoryPopup
    if not popup and scroll then
        popup=CreateFrame('Frame',nil,page,BackdropTemplateMixin and'BackdropTemplate'or nil);U.memberCategoryPopup=popup
        popup:SetFrameStrata('TOOLTIP');popup:SetClampedToScreen(true);popup:EnableMouse(true)
        if Z.Theme then Z.Theme.Panel(popup,'raised')end
        scroll:SetParent(popup);popup:Hide()
        popup:SetScript('OnHide',function(self)if U.Shared.openPopup==self then U.Shared.openPopup=nil end end)
    end
    local chosen={}
    for _,id in ipairs(C.ORDER)do
        local chip=U.categoryChecks[id]
        if chip then
            chip:SetSize(math.max(60,inner-8-18),chipRow);chip:ClearAllPoints();chip:SetPoint('TOPLEFT',0,-count*(chipRow+chipGap))
            count=count+1
        end
        if showCategories and C.Has(U.memberKey,id)then chosen[#chosen+1]=C.Label(id)end
    end
    local listHeight=math.max(chipRow,count*(chipRow+chipGap)-chipGap);local visibleHeight=math.min(listHeight,8*(chipRow+chipGap)-chipGap)
    if popup then
        popup:ClearAllPoints();popup:SetPoint('TOPLEFT',U.memberCategoryButton,'BOTTOMLEFT',0,-2);popup:SetSize(inner,visibleHeight+8)
        scroll:ClearAllPoints();scroll:SetPoint('TOPLEFT',4,-4);scroll:SetSize(inner-8,visibleHeight);scroll.height=visibleHeight;scroll.width=inner-8-18
        scroll.child:SetWidth(inner-8-18);scroll.child:SetHeight(listHeight)
        -- A popup opened for another member, or for one without categories, closes.
        if popup:IsShown()and(not showCategories or U.memberCategoryPopupKey~=U.memberKey)then popup:Hide()end
    end
    if U.memberCategoryButton then
        U.memberCategoryButton:SetText(#chosen>0 and table.concat(chosen,', ')or tr('Select'))
        U.memberCategoryButton:SetEnabled(showCategories and not C.readOnly)
    end
    -- Bottom-up stack: whisper / invite, note, category field; the fact list takes what remains.
    local buttonHeight,fieldHeight=26,24;local rowActions=bottom-pad-buttonHeight
    local noteTop=rowActions-10-46;local noteCaption=noteTop-16
    local chipsHeight=showCategories and fieldHeight or 0
    local chipsTop=showCategories and(noteCaption-12-fieldHeight)or noteCaption
    local factsBottom=(showCategories and chipsTop-18 or noteCaption)-8;local factsTop=top+headerHeight
    local factsHeight=math.max(40,factsBottom-factsTop)
    if card then
        card:ClearAllPoints();card:SetPoint('TOPLEFT',x0,-top);card:SetSize(W,math.max(1,bottom-top))
        -- The name leaves room for the favourite star in the top right corner.
        for _,region in ipairs({card.name,card.classLine})do region:SetWidth(math.max(40,W-86-30))end
        card.status:SetWidth(math.max(40,math.min(120,W-100)))
    end
    local profile=U.memberProfileScroll
    profile:ClearAllPoints();profile:SetPoint('TOPLEFT',x0+pad,-factsTop);profile:SetSize(inner-6,factsHeight)
    -- The fact list is a page child like the card: it lies above the card background, never under it.
    if card and profile.SetFrameLevel then profile:SetFrameLevel(card:GetFrameLevel()+1)end
    local w=profile:GetWidth()-24;U.memberProfileChild:SetWidth(w);U.memberDetail:ClearAllPoints();U.memberDetail:SetPoint('TOPLEFT',0,0);U.memberDetail:SetWidth(w)
    -- Free height before measuring: a height left from the previous member must not cut the text or the measurement.
    U.memberDetail:SetHeight(0)
    local measured=U.memberDetail.GetStringHeight and A.Call(U.memberDetail.GetStringHeight,U.memberDetail)or nil
    local textHeight=type(measured)=='number'and measured or math.ceil(#(U.memberDetail:GetText()or'')/35)*14
    U.memberDetail:SetHeight(math.max(40,textHeight+8));U.memberProfileChild:SetHeight(math.max(40,textHeight+8))
    local f=U.memberCategoryFrame;f:ClearAllPoints();f:SetPoint('TOPLEFT',x0,-chipsTop);f:SetSize(W,math.max(1,chipsHeight))
    f:SetShown(showCategories);U.memberCategories:Hide()
    if U.memberCategoryButton then U.memberCategoryButton:ClearAllPoints();U.memberCategoryButton:SetPoint('TOPLEFT',pad,0);U.memberCategoryButton:SetSize(inner,fieldHeight)end
    H.showControl(U.memberPrivateNote,true);U.memberFavorite:SetShown(U.memberCardHasMember==true)
    local function position(control,x,y,width)control:ClearAllPoints();control:SetPoint('TOPLEFT',x,y);if width then control:SetWidth(width)end end
    position(U.memberPrivateNote,x0+pad,-noteTop,inner);position(U.memberPrivateNote.caption,x0+pad,-noteCaption,inner);U.memberPrivateNote.caption:SetHeight(14)
    -- The note caption is a region of the page and the card is a child frame drawn above page regions:
    -- the caption belongs to the card (draw order) but keeps its anchor on the page (layout).
    local noteCaptionText=U.memberPrivateNote.caption
    if card and noteCaptionText.SetParent then
        noteCaptionText:SetParent(card);noteCaptionText:ClearAllPoints();noteCaptionText:SetPoint('TOPLEFT',page,'TOPLEFT',x0+pad,-noteCaption)
    end
    local buttonWidth=compact and math.min(190,(inner-8)/2)or(inner-8)/2
    position(U.memberWhisper,x0+pad,-rowActions,buttonWidth);position(U.memberInvite,x0+pad+buttonWidth+8,-rowActions,buttonWidth)
    -- Favourite: a star in the top right corner of the card, right of the name.
    position(U.memberFavorite,x0+W-10-26,-(top+11));U.memberFavorite:SetSize(26,26)
    if card and U.memberFavorite.SetFrameLevel then U.memberFavorite:SetFrameLevel(card:GetFrameLevel()+2)end
    -- Saved marker of the private note, at the right end of its caption line.
    if U.memberNoteSaved then U.memberNoteSaved:ClearAllPoints();U.memberNoteSaved:SetPoint('TOPRIGHT',page,'TOPLEFT',x0+pad+inner,-(noteCaption+1))end
    -- Action symbols: the caption never loses characters to the symbol. Per button: normal layout, then a
    -- tighter one, finally no symbol (the caption is centred again).
    if Z.Theme and Z.Theme.AlignButtonText then
        local function textWidth(button)
            local fs=button.GetFontString and button:GetFontString()
            local width=fs and fs.GetStringWidth and A.Call(fs.GetStringWidth,fs)
            if type(width)=='number'then return width end
            -- Without a font string (test mock): about 6 px per character.
            local text=button.GetText and button:GetText()or''
            return #text:gsub('[\128-\191]','')*6
        end
        for _,button in ipairs({U.memberWhisper,U.memberInvite})do
            local icon=button.zenialActionIcon
            if icon then
                local width=textWidth(button)
                local level=width+38<=buttonWidth and 1 or width+24<=buttonWidth and 2 or 3
                icon:SetShown(level<3);icon:ClearAllPoints()
                if level==1 then icon:SetSize(14,14);icon:SetPoint('LEFT',10,0);Z.Theme.AlignButtonText(button,30)
                elseif level==2 then icon:SetSize(12,12);icon:SetPoint('LEFT',6,0);Z.Theme.AlignButtonText(button,22,2)
                else
                    Z.Theme.AlignButtonText(button,4,4)
                    local fs=button.GetFontString and button:GetFontString();if fs then fs:SetJustifyH('CENTER')end
                end
            end
        end
    end
    if not U.memberCardCaptionsStyled and Z.Theme and Z.Theme.Font then
        U.memberCardCaptionsStyled=true
        for _,caption in ipairs({U.memberPrivateNote.caption,U.memberCategoryCaption})do
            Z.Theme.Font(caption,'overline','goldDim')
            if Z.Kit and caption:GetText()then caption:SetText(Z.Kit.Upper(caption:GetText()))end
        end
    end
    if card and card.empty then
        card.empty:ClearAllPoints();card.empty:SetPoint('TOP',card,'TOP',0,-(headerHeight+16));card.empty:SetWidth(math.max(120,W-24))
    end
end
-- Page 9 is drawn by UXStart.lua, which replaces this. Without that file the page stays empty.
function U.RefreshCommunityHome()end
function U.CreateCommunityHome(helpers)
    H=helpers;local label,button,selector,edit=H.label,H.button,H.selector,H.edit
    local home=U.pages[9]
    -- Figures first: what needs me, what fits now, what is planned, who fits. Each tile opens its area.
    local kindLabels={ALL='All activities',QUEST='Questing',DUNGEON='Dungeon',RAID='Raid',PVP='PvP',CUSTOM='Other'}
    if U.CreateFinder then U.CreateFinder()end
    U.activityCreator=H.panel(U.frame);local f=U.activityCreator;f:ClearAllPoints();f:SetPoint('CENTER');f:SetSize(650,330)
    U.creatorTitle=label(f,tr('Create activity'),16,-18,618,'GameFontNormalLarge')
    U.creatorWhen=selector(f,'When',16,-66,300,{'NOW','PLANNED'},U.ConfigureActivityCreator,function(v)return tr(v=='NOW'and'Now'or'Planned')end)
    U.creatorKind=selector(f,'Activity',334,-66,284,{'DUNGEON','RAID','PVP','QUEST','CUSTOM'},U.ConfigureActivityCreator,function(v)return tr(kindLabels[v])end)
    U.creatorGoal=selector(f,'Goal',16,-124,602,{})
    U.creatorText=edit(f,'Activity',16,-124,602,64)
    U.creatorTemplate=selector(f,'Use template',16,-178,602,{'Choose template'},nil,function(v)return v=='Choose template'and tr(v)or v end)
    U.creatorHint=label(f,'',16,-272,602);U.creatorHint:SetHeight(42);U.creatorHint:SetWordWrap(true);U.creatorHint:Hide()
    U.creatorContinue=button(f,tr('Continue'),16,-272,294,U.ContinueActivityCreator,'primary');U.creatorCancel=button(f,tr('Cancel'),324,-272,294,function()f:Hide()end)
    H.makeModal(f);f:Hide()
    U.CreateSettings(helpers)
    -- Categories belong to the selected contact. No category popup remains in the user flow.
    U.memberCategoryFrame=CreateFrame('Frame',nil,U.pages[1]);U.categoryChecks={}
    U.memberCategoryCaption=label(U.memberCategoryFrame,tr('Private categories'),12,16,256,'GameFontHighlightSmall');U.memberCategoryCaption:SetHeight(12)
    -- The multi-select field: opens the popup with the category toggles (built in U.RefreshMemberCategories).
    U.memberCategoryButton=button(U.memberCategoryFrame,'',12,0,256,function()
        local popup=U.memberCategoryPopup;if not popup then return end
        local shared=U.Shared
        if popup:IsShown()then popup:Hide();return end
        if shared.openPopup and shared.openPopup~=popup then shared.openPopup:Hide()end
        U.memberCategoryPopupKey=U.memberKey;popup:Show();shared.openPopup=popup
        if U.memberCategoryScroll and U.memberCategoryScroll.zenialRender then U.memberCategoryScroll.zenialRender()end
    end)
    if Z.Theme and Z.Theme.StyleDropdown then Z.Theme.StyleDropdown(U.memberCategoryButton);Z.Theme.AlignButtonText(U.memberCategoryButton,8,28)end
    for _,id in ipairs(Z.SocialCategories.ORDER)do U.categoryChecks[id]=U.NewCategoryChip(U.memberCategoryFrame,id,H)end
    U.memberProfileScroll=CreateFrame('ScrollFrame',nil,U.pages[1],'UIPanelScrollFrameTemplate');U.memberProfileChild=CreateFrame('Frame',nil,U.memberProfileScroll);U.memberProfileScroll:SetScrollChild(U.memberProfileChild);U.memberDetail:SetParent(U.memberProfileChild)
    if Z.Theme and Z.Theme.Font then Z.Theme.Font(U.memberDetail,'body','textSoft')end
    if U.memberDetail.SetSpacing then U.memberDetail:SetSpacing(3)end
    -- Text from the top; the buttons hang from the bottom edge of the label (UXMembers.lua applyDetailActions).
    if U.memberDetail.SetJustifyV then U.memberDetail:SetJustifyV('TOP')end
    if Z.Theme then Z.Theme.StyleScroll(U.memberProfileScroll);Z.Theme.AttachScrollWheel(U.memberProfileScroll,32)end
    U.memberCategories:Hide();button(U.pages[1],tr('Contact history'),140,-407,180,function()if U.memberKey then U.OpenHistory(U.memberKey)end end)
    U.memberContactDiary=button(U.pages[1],tr('Social diary'),330,-407,180,function()local m=U.memberKey and U.Shared.memberFor(U.memberKey);U.OpenSocialDiary(U.memberKey,m and m.target)end)
    U.OpenPrivateCategories=function()
        U.CloseDialogs();U.Navigate('members');U.Refresh();U.OpenCompactArea('members')
    end
    -- Existing details retain their actions, with one route back to the shared board.
    for _,tab in ipairs({U.groupBrowseTab,U.groupMineTab,U.groupOutgoingTab,U.groupFollowTab,U.pvpTab})do tab:Hide()end
    button(U.pages[4],tr('Back to today'),630,-444,220,function()U.Navigate('today')end)
    button(U.pages[7],tr('Settings'),690,-444,160,function()U.Navigate('settings')end)
    button(U.craftOrderFilterBar,tr('All shopping lists'),650,0,200,function()U.SetCraftView('materials')end)
    U.materialBackOrders=button(U.materialPlanFrame,tr('Back to orders'),636,-350,220,function()
        local plan=Z.MaterialPlanner.Get(U.materialPlanID);local order=plan and Z.MaterialPlanner.Order(plan)
        if order and order.key then U.craftOrderID=order.key;U.craftOrderFilter='all' end
        U.SetCraftView('orders')
    end);U.materialBackOrders:Hide()
    U.CreateProfessionHistory(helpers);U.ApplyFormLayouts(helpers);if U.StyleGroupForm then U.StyleGroupForm()end;if U.StyleActivityForms then U.StyleActivityForms()end;U.CreateCategorySettings(helpers);U.CreateActivityDetails(helpers);U.CreateActivityArchive(helpers);U.CreateSocialDiary(helpers);U.CreateNotificationInbox(helpers);U.CreatePvPHelpPage(helpers);U.CreateRivalry(helpers);if U.CreateCompanionPage then U.CreateCompanionPage(helpers)end;if U.CreateGuildPage then U.CreateGuildPage(helpers)end;U.CreateResponsiveLayout(helpers)
end
return U

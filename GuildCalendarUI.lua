-- Views of the WoW guild calendar inside the guild page (Termine): the detail of an appointment with participants and
-- answers, and the form to create or edit one. Data and actions live in GuildCalendar.lua; the page itself in GuildUI.lua.
-- Both views take the place of the appointment list (no dialog), so they follow the page size. The planner shows the same two
-- views in its right column (U.guildEventHost=='planner').
local Z,U=ZenialCommunity,ZenialCommunity.UI
local T,K=Z.Theme,Z.Kit
if type(T)~='table'or type(K)~='table'then return U end
local H
local GAP,TOP_AREA,ACTION_H,ROW,BUTTON_W=12,118,30,40,140
local function tr(s,...)return Z.T(s,...)end
local function place(f,x,y,w,h)
    f:ClearAllPoints();f:SetPoint('TOPLEFT',x,y);if w then f:SetWidth(w)end;if h then f:SetHeight(h)end
end
local function oneLine(fs)if fs.SetWordWrap then fs:SetWordWrap(false)end;return fs end
local function sizeList(f,x,y,w,h)
    local changed=f:GetWidth()~=w or f:GetHeight()~=h
    place(f,x,y,w,h);f.width=w-24;f.height=h;f.child:SetWidth(f.width);if changed and f.zenialRender then f.zenialRender()end
end
local STATUS_TEXT={Invited='Invited',Available='Accepted',Declined='Declined',Confirmed='Confirmed',Out='Out',Standby='Standby',Signedup='Signed up',NotSignedup='Not signed up',Tentative='Tentative'}
local TYPE_TEXT={RAID='Raid',DUNGEON='Dungeon',PVP='PvP',MEETING='Meeting',OTHER='Other'}
local KIND_TEXT={SIGNUP='Sign-up',ANNOUNCEMENT='Announcement'}
local GROUP_TEXT={YES='Accepted',TENTATIVE='Tentative',NO='Declined',INVITED='Invited'}
local function GC()return Z.GuildCalendar end
local function tint(fs,key)if T.Tint then T.Tint(fs,'SetTextColor',key)end end
-- A disabled button explains itself in its tooltip (a disabled button still receives the mouse).
local function reasonTooltip(button)
    if not button.HookScript then return end
    button:HookScript('OnEnter',function(self)
        if self.zenialReason and GameTooltip and GameTooltip.SetOwner then
            GameTooltip:SetOwner(self,'ANCHOR_TOP');GameTooltip:AddLine(tr(self.zenialReason),1,0.9,0.7,true);GameTooltip:Show()
        end
    end)
    button:HookScript('OnLeave',function()if GameTooltip and GameTooltip.Hide then GameTooltip:Hide()end end)
end
U.GuildEventReasonTooltip=reasonTooltip
local function setReason(button,enabled,reason)
    button:SetEnabled(enabled==true);button.zenialReason=not enabled and reason or nil
end

-- Mode of the page: nil = list, 'detail', 'form' --------------------------------------------------------------------
U.guildEventMode=nil
function U.GuildEventMode()return U.guildEventMode end
local function writeNotice(fs)
    local n=GC()and GC().notice
    if n then fs:SetText(tr(n.text));tint(fs,n.kind=='error'and'warning'or'success')else fs:SetText('')end
end

-- Where the two views stand: on the guild page, or in the right column of the planner.
local function host(planner)
    U.guildEventHost=planner and'planner'or nil
    local parent=planner and U.scheduledFrame or U.guildPage
    for _,f in ipairs({U.guildEvent,U.guildEventForm})do f:Hide();f:SetParent(parent)end
end
local function redraw()
    if U.guildEventHost=='planner'then U.RefreshScheduledGroups()else U.guildSig=nil;U.RefreshGuildPage()end
end
-- Opening and closing --------------------------------------------------------------------------------------------------
-- row: a WoW row of the appointment list (carries the calendar reference). Opens the detail inside the page.
function U.OpenGuildCalendarEvent(row)
    local G=GC()
    if not(G and row and row.ref and G.Available())then U.OpenGuildCalendar();return false end
    U.SetGuildView('appointments')
    local ok,why=G.Open(row.ref)
    if not ok then
        if why then U.Message(tr(why))end
        U.guildSig=nil;U.RefreshGuildPage();return false
    end
    U.guildEventMode='detail';U.guildEventConfirm=false
    U.guildSig=nil;U.RefreshGuildPage();return true
end
-- From the list of the planner: the detail stands in its right column.
function U.OpenPlannerCalendarEvent(row)
    local G=GC()
    if not(G and row and row.ref and G.Available())then U.OpenGuildCalendar();return false end
    local ok,why=G.Open(row.ref)
    if not ok then if why then U.Message(tr(why))end;return false end
    U.scheduledOwner,U.scheduledID,U.scheduledParticipant,U.scheduledParticipantRevision=nil,nil,nil,nil
    host(true);U.guildEventMode='detail';U.guildEventConfirm=false
    redraw();return true
end
function U.PlannerCalendarSelected(row)
    local view=U.guildEventHost=='planner'and U.guildEventMode and GC().view;local a,b=view and view.ref,row.ref
    if not a or not b then return false end
    if a.eventID~=nil and b.eventID~=nil then return a.eventID==b.eventID end
    return a.title==b.title and a.year==b.year and a.month==b.month and a.day==b.day and a.hour==b.hour and a.min==b.min
end
-- The right column of the planner: from the top of the details to the last row of buttons.
function U.LayoutPlannerCalendarEvent()
    if U.guildEventHost~='planner'then return end
    local _,_,_,x,y=U.scheduledDetails:GetPoint(1);local _,_,_,_,bottom=U.scheduledEdit:GetPoint(1)
    local W,Hh=U.scheduledDetails:GetWidth(),y-bottom+U.scheduledEdit:GetHeight()
    place(U.guildEvent,x,y,W,Hh);place(U.guildEventForm,x,y,W,Hh)
    U.LayoutGuildEvent(W,Hh);U.LayoutGuildEventForm(W,Hh)
end
-- Draws it there; false: nothing of the calendar is open.
function U.FillPlannerCalendarEvent()
    local mode=U.guildEventHost=='planner'and U.guildEventMode or nil
    if mode=='detail'and not GC().view then U.LeaveGuildEvent();mode=nil end
    if not mode then return false end
    U.guildEvent:SetShown(mode=='detail');U.guildEventForm:SetShown(mode=='form')
    U.LayoutPlannerCalendarEvent();U.FillGuildEvent();return true
end
-- Back to the list; refused while a write waits for its confirmation.
function U.CloseGuildEvent()
    local G=GC()
    if G and not G.Close(true)then U.Message(tr(G.MSG.busy));return false end
    local planner=U.guildEventHost=='planner'
    U.guildEventMode=nil;U.guildEventConfirm=false;redraw()
    if planner then host(false)end
    return true
end
-- Leaving the appointments view or the window: drops the open event without a message.
function U.LeaveGuildEvent()
    local G=GC()
    if U.guildEventMode and G then G.Close(true)end
    U.guildEventMode=nil;U.guildEventConfirm=false
    if U.guildEventHost then host(false)end
end
function U.OnGuildEventChanged()
    local G=GC();if not G then return end
    if G.finished then
        G.finished=nil;U.guildEventMode=nil;U.guildEventConfirm=false
        if U.guildEventHost then host(false);if G.notice then U.Message(tr(G.notice.text))end end
        U.ReadGuildCalendar()
    end
    if U.guildEventMode=='detail'and not G.view then U.guildEventMode=nil end
    U.guildSig=nil
    if U.page==15 and U.guildPage and U.guildPage:IsShown()and U.RefreshGuildPage then U.RefreshGuildPage()
    elseif U.page==16 and U.plannerView=='appointments'and U.scheduledFrame and U.scheduledFrame:IsShown()then U.RefreshScheduledGroups()end
end

-- Detail ---------------------------------------------------------------------------------------------------------------
local function buildDetail(page)
    local d=CreateFrame('Frame',nil,page);U.guildEvent=d
    d.back=H.button(d,'← Back to list',0,0,170,function()U.CloseGuildEvent()end)
    d.calendar=K.IconButton(d,'calendar',26,function()U.OpenGuildCalendar()end,tr('Open calendar'))
    d.title=oneLine(K.Text(d,'','title'));d.title:SetHeight(22);d.title:SetJustifyH('LEFT')
    d.when=oneLine(K.Text(d,'','heading'));d.when:SetHeight(16);d.when:SetJustifyH('LEFT')
    d.meta=oneLine(K.Text(d,'','body','textSoft'));d.meta:SetHeight(14);d.meta:SetJustifyH('LEFT')
    d.answer=oneLine(K.Text(d,'','body'));d.answer:SetHeight(14);d.answer:SetJustifyH('LEFT')
    d.descCard=K.Card(d,'surface')
    d.descCard.header=K.SectionHeader(d.descCard,tr('Description'));d.descCard.header:SetPoint('TOPLEFT',12,-10)
    d.desc=K.Text(d.descCard,'','body','textSoft');d.desc:SetPoint('TOPLEFT',14,-34);d.desc:SetJustifyH('LEFT');d.desc:SetJustifyV('TOP')
    if d.desc.SetWordWrap then d.desc:SetWordWrap(true)end
    if d.descCard.SetClipsChildren then d.descCard:SetClipsChildren(true)end
    d.counts=oneLine(K.Text(d,'','caption','dim'));d.counts:SetHeight(14);d.counts:SetJustifyH('LEFT')
    d.list=H.list(d,0,0,400,200)
    d.respond={}
    for index=1,3 do
        local key
        d.respond[index]=H.button(d,'Accept',0,0,BUTTON_W,function(self)
            local ok,why=GC().Respond(self.zenialKey);if not ok and why then U.Message(tr(why))end
        end)
        reasonTooltip(d.respond[index])
    end
    d.edit=H.button(d,'Edit',0,0,BUTTON_W,function()U.OpenGuildEventForm(true)end);reasonTooltip(d.edit)
    d.delete=H.button(d,'Delete',0,0,BUTTON_W,function()U.guildEventConfirm=true;redraw()end,'danger');reasonTooltip(d.delete)
    d.confirmText=K.Text(d,tr('Delete this appointment?'),'body','warning');d.confirmText:SetHeight(28);d.confirmText:SetJustifyH('LEFT')
    if d.confirmText.SetWordWrap then d.confirmText:SetWordWrap(true)end
    d.confirmYes=H.button(d,'Delete',0,0,BUTTON_W,function()
        U.guildEventConfirm=false
        local ok,why=GC().Delete();if not ok and why then U.Message(tr(why))end
        redraw()
    end,'danger')
    d.confirmNo=H.button(d,'Cancel',0,0,BUTTON_W,function()U.guildEventConfirm=false;redraw()end)
    d.note=K.Text(d,'','body','textSoft');d.note:SetJustifyH('LEFT');d.note:SetJustifyV('MIDDLE')
    if d.note.SetWordWrap then d.note:SetWordWrap(true)end
    return d
end
function U.LayoutGuildEvent(W,Hh)
    local d=U.guildEvent;if not d then return end
    -- In the planner: no way back (the list stands beside it), and the messages get their own line above the buttons.
    local planner=U.guildEventHost=='planner'
    local up,noteH=planner and 34 or 0,planner and 28+GAP or 0
    place(d.back,0,0,170);place(d.calendar,W-26,0)
    place(d.title,0,up-34,planner and W-34 or W);place(d.when,0,up-60,W);place(d.meta,0,up-80,W);place(d.answer,0,up-98,W)
    local top=TOP_AREA-up
    local actionY=Hh-ACTION_H;local body=math.max(120,actionY-top-GAP-noteH)
    local cw=math.floor(W*0.38)
    place(d.descCard,0,-top,cw,body);d.descCard.header:SetWidth(cw-24);d.desc:SetWidth(cw-28);d.desc:SetHeight(math.max(20,body-44))
    place(d.counts,cw+GAP,-top,W-cw-GAP)
    sizeList(d.list,cw+GAP,-(top+18),W-cw-GAP,body-18)
    local y=-(top+body+GAP+noteH)
    for index,b in ipairs(d.respond)do place(b,(index-1)*(BUTTON_W+8),y,BUTTON_W)end
    place(d.edit,0,y,BUTTON_W);place(d.delete,BUTTON_W+8,y,BUTTON_W)
    local ask=math.min(300,W-2*(BUTTON_W+8))
    place(d.confirmText,0,y,ask,28);place(d.confirmYes,ask+8,y,BUTTON_W);place(d.confirmNo,ask+8+BUTTON_W+8,y,BUTTON_W)
    local noteX=3*(BUTTON_W+8)+8
    if planner then place(d.note,0,y+28+GAP,W,28)else place(d.note,noteX,y,math.max(120,W-noteX),28)end
end
local function memberItem(inv,model)
    local G=GC()
    local hex=inv.classFile and T.ClassColorHex(inv.classFile)
    local display=hex and('|cff'..hex..inv.name..'|r')or K.Paint('text',inv.name)
    local parts={}
    if inv.level then parts[#parts+1]=tr('Level %d',inv.level)end
    parts[#parts+1]=tr(STATUS_TEXT[inv.status]or'Invited')
    local zenial,role=false,nil
    if U.GuildZenialRole then zenial,role=U.GuildZenialRole(inv.name)end
    if zenial then parts[#parts+1]=role and('ZENIAL · '..role)or'ZENIAL'end
    return{text=inv.name,display=display,subtitle=table.concat(parts,' · '),height=ROW,
        icon=inv.classFile and T.ClassIcon(inv.classFile)or T.IconSpec('characters'),iconColor=not inv.classFile and'muted'or nil,iconSize=24,
        accent=(inv.group=='YES')and{T.PaletteColor('success')}or nil}
end
local function fillDetail()
    local G=GC();local d=U.guildEvent;local view=G.view
    local model=view.status=='READY'and view.model or nil
    local ref=view.ref
    d.title:SetText(model and model.title or ref.title)
    local startsAt=model and model.startsAt or G.StartsAt({year=ref.year,month=ref.month,day=ref.day,hour=ref.hour,min=ref.min})
    d.when:SetText(startsAt and Z.ScheduleTime.Format(startsAt)or'')
    local actions=G.Actions()
    for index,b in ipairs(d.respond)do
        local a=actions[index];b:SetShown(a~=nil)
        if a then b:SetText(tr(a.label));b.zenialKey=a.key;setReason(b,a.enabled,a.reason)end
    end
    d.answer:SetText('');d.meta:SetText('');d.counts:SetText('')
    local listItems={}
    if view.status=='LOADING'then
        d.meta:SetText(tr('Loading…'));d.desc:SetText('')
        U.SetEmptyHint(d.list,'Loading…','calendar')
    elseif view.status=='ERROR'then
        d.meta:SetText(tr(view.reason or G.MSG.cant));tint(d.meta,'warning')
        d.desc:SetText('');U.SetEmptyHint(d.list,nil)
    else
        tint(d.meta,'textSoft')
        local parts={}
        if model.creator~=''then parts[#parts+1]=tr('Organizer')..': '..model.creator end
        parts[#parts+1]=tr(TYPE_TEXT[G.TypeKey(model.eventType)]or'Other')
        if model.announcement then parts[#parts+1]=tr(KIND_TEXT.ANNOUNCEMENT)elseif model.signup then parts[#parts+1]=tr(KIND_TEXT.SIGNUP)end
        d.meta:SetText(table.concat(parts,' · '))
        if not model.announcement and not model.canEdit and model.status then
            d.answer:SetText(tr('Your answer: %s',tr(STATUS_TEXT[model.status]or'Invited')))
        end
        d.desc:SetText(model.description~=''and model.description or tr('No description.'))
        local counts={}
        for _,group in ipairs(G.GROUP_ORDER)do
            local label=group=='YES'and model.signup and'Signed up'or GROUP_TEXT[group]
            counts[#counts+1]=tr(label)..' '..(model.counts[group]or 0)
        end
        if not model.announcement then d.counts:SetText(table.concat(counts,' · '))end
        for index,inv in ipairs(model.invites)do listItems[index]=memberItem(inv,model)end
        if model.inviteTotal>#model.invites then
            listItems[#listItems+1]={text=Z.T('%d more entries not shown',model.inviteTotal-#model.invites),height=ROW,icon=T.IconSpec('bell'),iconColor='muted',iconSize=22}
        end
        U.SetEmptyHint(d.list,model.announcement and'This is an announcement without sign-ups.'or'Nobody has answered yet.','members')
    end
    H.rows(d.list,listItems,ROW)
    -- Own actions of the appointment: edit and delete only with the right to edit it.
    local editor=model and model.canEdit
    local can=G.CanEdit()
    local busyReason=G.Busy()and G.MSG.busy or G.WindowOpen()and G.MSG.window or nil
    local confirming=editor and U.guildEventConfirm==true
    d.edit:SetShown(editor==true and not confirming);d.delete:SetShown(editor==true and not confirming)
    if editor then
        local noID=view.ref.eventID==nil
        setReason(d.edit,can and not noID,noID and G.MSG.cant or busyReason);setReason(d.delete,can and not noID,noID and G.MSG.cant or busyReason)
    end
    d.confirmText:SetShown(confirming);d.confirmYes:SetShown(confirming);d.confirmNo:SetShown(confirming)
    d.back:SetShown(U.guildEventHost~='planner');d.back:SetEnabled(G.pending==nil)
    local pendingText=G.pending and tr('Waiting for confirmation…')
    d.note:SetShown(not confirming)
    if pendingText then d.note:SetText(pendingText);tint(d.note,'textSoft')else writeNotice(d.note)end
    d.calendar:SetShown(true)
end

-- Form -----------------------------------------------------------------------------------------------------------------
local function buildForm(page)
    local f=CreateFrame('Frame',nil,page);U.guildEventForm=f
    f.head=oneLine(K.Text(f,'','heading'));f.head:SetHeight(22);f.head:SetJustifyH('LEFT')
    f.titleEdit=H.edit(f,'Title',0,0,300,31)
    f.dateEdit=H.edit(f,'Date (YYYY-MM-DD)',0,0,150,10)
    f.timeEdit=H.edit(f,'Time (HH:MM)',0,0,100,5)
    f.typeSel=H.selector(f,'Type',0,0,190,GC()and GC().TYPE_ORDER or{'OTHER'},nil,function(v)return tr(TYPE_TEXT[v]or v)end)
    f.descEdit=H.edit(f,'Description (optional)',0,0,300,255,true)
    f.hint=oneLine(K.Text(f,tr('The time is your local time.'),'caption','dim'));f.hint:SetHeight(14);f.hint:SetJustifyH('LEFT')
    f.msg=K.Text(f,'','body','warning');f.msg:SetJustifyH('LEFT');f.msg:SetJustifyV('TOP')
    if f.msg.SetWordWrap then f.msg:SetWordWrap(true)end
    f.save=H.button(f,'Save changes',0,0,200,function()U.SaveGuildEventForm()end,'primary');reasonTooltip(f.save)
    f.cancel=H.button(f,'Cancel',0,0,140,function()U.CancelGuildEventForm()end)
    return f
end
local function placeField(field,x,y,w)place(field.caption,x,y,w);place(field,x,y-17,w)end
local function placeSelector(s,x,y,w)s:SetWidth(w);place(s.caption,x,y,w);place(s.button,x,y-17,w)end
-- Returns the vertical extent the fields use, for the layout test.
function U.LayoutGuildEventForm(W,Hh)
    local f=U.guildEventForm;if not f then return end
    place(f.head,0,0,W)
    placeField(f.titleEdit,0,-30,W)
    local y=-84
    placeField(f.dateEdit,0,y,150);placeField(f.timeEdit,160,y,100)
    placeSelector(f.typeSel,270,y,190)
    y=y-58
    placeField(f.descEdit,0,y,W)
    local hintY=y-17-54-4
    place(f.hint,0,hintY,W)
    local bottom=Hh-30;local msgY=hintY-20
    place(f.msg,0,msgY,W,math.max(20,bottom+msgY-GAP))
    place(f.save,0,-bottom,200);place(f.cancel,208,-bottom,140)
end
-- Changes the open WoW calendar appointment. New appointments are made in the planner (ScheduledGroupsUI.lua, "For: Guild").
function U.OpenGuildEventForm()
    local G=GC();local f=U.guildEventForm;if not(G and f)then return false end
    f.editing=true
    do
        local view=G.view;local m=view and view.status=='READY'and view.model;if not(m and m.canEdit)then return false end
        f.titleEdit:SetText(m.title);f.descEdit:SetText(m.rawDescription or'')
        local input=m.startsAt and Z.ScheduleTime.Input(m.startsAt,'LOCAL')
        local day,clock=(input or''):match('^(%S+)%s+(%S+)$')
        f.dateEdit:SetText(day or'');f.timeEdit:SetText(clock or'')
        f.typeSel:SetText(G.TypeKey(m.eventType))
    end
    f.error=nil;U.guildEventMode='form';redraw();return true
end
function U.CancelGuildEventForm()
    local G=GC()
    if G and G.pending then return end
    U.guildEventMode='detail'
    redraw()
end
function U.SaveGuildEventForm()
    local G=GC();local f=U.guildEventForm;if not(G and f)then return false end
    local startsAt,why=Z.ScheduleTime.Parse((f.dateEdit:GetText()or'')..' '..(f.timeEdit:GetText()or''),'LOCAL')
    local form={title=f.titleEdit:GetText(),description=f.descEdit:GetText(),startsAt=startsAt,typeKey=f.typeSel:GetText()}
    local ok,reason
    if not startsAt then ok,reason=false,why else
        ok,reason=G.Update(form)
    end
    f.error=not ok and reason or nil
    redraw();return ok
end
local function fillForm()
    local G=GC();local f=U.guildEventForm
    f.head:SetText(tr('Edit guild appointment'))
    f.save:SetText(tr('Save changes'))
    local pending=G.pending~=nil
    local can,reason=G.view~=nil and not pending,nil
    setReason(f.save,can,reason);f.cancel:SetEnabled(not pending)
    if pending then f.msg:SetText(tr('Waiting for confirmation…'));tint(f.msg,'textSoft')
    elseif f.error then f.msg:SetText(tr(f.error));tint(f.msg,'warning')
    else writeNotice(f.msg)if f.msg:GetText()==''and not can and reason then f.msg:SetText(tr(reason));tint(f.msg,'warning')end end
    U.LayoutGuildEventForm(f:GetWidth(),f:GetHeight())
end

-- Page hooks -----------------------------------------------------------------------------------------------------------
function U.BuildGuildEventViews(page,helpers)
    H=helpers
    buildDetail(page);buildForm(page)
    U.guildEvent:Hide();U.guildEventForm:Hide()
    if page.HookScript then page:HookScript('OnHide',function()U.LeaveGuildEvent()end)end
    local G=GC()
    if G then G.onChange=function()U.OnGuildEventChanged()end end
end
-- Draws the visible one of the two views; called by the page after its layout.
function U.FillGuildEvent()
    local G=GC();if not G then return end
    if U.guildEventMode=='detail'then
        if G.view then fillDetail()else U.guildEventMode=nil;redraw()end
    elseif U.guildEventMode=='form'then fillForm()end
end
-- Names, sizes and places of the parts of both views, for the layout test: {name={x=,y=,w=,h=}}.
function U.GuildEventRects(which)
    local out={}
    local function add(name,frame,h)
        local _,_,_,x,y=frame:GetPoint();out[name]={x=x,y=-y,w=frame:GetWidth(),h=h or frame:GetHeight()}
    end
    if which=='form'then
        local f=U.guildEventForm
        add('head',f.head,22);add('titleCaption',f.titleEdit.caption,14);add('title',f.titleEdit,24)
        add('dateCaption',f.dateEdit.caption,14);add('date',f.dateEdit,24);add('timeCaption',f.timeEdit.caption,14);add('time',f.timeEdit,24)
        add('typeCaption',f.typeSel.caption,14);add('type',f.typeSel.button,24)
        add('descCaption',f.descEdit.caption,14);add('desc',f.descEdit,54);add('hint',f.hint,14);add('msg',f.msg)
        add('save',f.save,26);add('cancel',f.cancel,26)
    else
        local d=U.guildEvent
        add('back',d.back,26);add('calendar',d.calendar,26);add('title',d.title,22);add('when',d.when,16);add('meta',d.meta,14);add('answer',d.answer,14)
        add('descCard',d.descCard);add('counts',d.counts,14);add('list',d.list)
        for index,b in ipairs(d.respond)do add('respond'..index,b,26)end
        add('edit',d.edit,26);add('delete',d.delete,26);add('note',d.note,28)
        add('confirmText',d.confirmText,28);add('confirmYes',d.confirmYes,26);add('confirmNo',d.confirmNo,26)
    end
    return out
end
return U

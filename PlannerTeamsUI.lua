-- Planner page, view "Teams": the fixed teams of the player (PlannerTeams.lua) and the dialogs for people and questions that
-- the appointments view and the event dialog use as well. Domain decisions stay in PlannerTeams / ScheduledPlaces.
local Z,L,A,S,P,U=ZenialCommunity,ZenialCommunity.Logic,ZenialCommunity.Adapter,ZenialCommunity.ScheduledGroups,ZenialCommunity.PlannerTeams,ZenialCommunity.UI
local K,T=Z.Kit,Z.Theme
local H
local ROLES={'TANK','HEALER','DAMAGER'}
local VIEWS={appointments=true,teams=true,raidnight=true,attendance=true}
local function tr(v)return Z.T(v)end
local function trim(v)return(v or''):match('^%s*(.-)%s*$')or''end
-- A name without a realm belongs to the realm of the player.
local function fullName(v)
    v=trim(v);if v~=''and not v:find('-',1,true)and Z.me and type(Z.me.realm)=='string'and Z.me.realm~=''then v=v..'-'..(Z.me.realm:gsub('[%s%-]',''))end
    return v
end
local function classLabel(value)
    if not value or value=='NONE'then return tr('Unknown')end
    return Z.Locale.Class(nil,value)
end
local function kindLabel(kind)return tr(kind=='SUB'and'Substitute'or'Core')end
-- ---------------------------------------------------------------------------------------------
-- View switch
-- ---------------------------------------------------------------------------------------------
local function applyView()
    local view=U.plannerView
    if U.scheduledFrame then U.scheduledFrame:SetShown(view=='appointments')end
    if U.plannerTeamsFrame then U.plannerTeamsFrame:SetShown(view=='teams')end
    if U.raidNightFrame then U.raidNightFrame:SetShown(view=='raidnight')end
    if U.attendanceFrame then U.attendanceFrame:SetShown(view=='attendance')end
    if U.plannerTabs then U.plannerTabs:Select(U.plannerView)end
end
function U.SetPlannerView(view)
    view=VIEWS[view]and view or'appointments'
    if U.plannerView~=view then U.CloseDropdowns()end
    U.plannerView=view;applyView()
    if Z.UIState then Z.UIState.Route('planner',view)end
    if U.RefreshScheduledGroups then U.RefreshScheduledGroups()end
end
-- ---------------------------------------------------------------------------------------------
-- Dialogs: a name, a person, a question
-- ---------------------------------------------------------------------------------------------
local function dialog(title,width,height,closer)
    local d=H.panel(U.frame);d:ClearAllPoints();d:SetPoint('CENTER',U.frame,'CENTER',0,0);d:SetSize(width,height)
    d.titleLabel=H.label(d,title,16,-18,width-70,'GameFontNormalLarge')
    d.closeFn=function()d:Hide()end
    return d
end
local function finish(d)
    K.DialogHeader(d,d.titleLabel,d.closeFn);H.makeModal(d);d:SetFrameLevel(U.frame:GetFrameLevel()+80);d:Hide()
end
-- After a change: every view that shows teams or entries draws again.
local function refreshAll()
    if U.RefreshPlannerTeams then U.RefreshPlannerTeams()end
    if U.RefreshScheduledTeams then U.RefreshScheduledTeams()end
    if U.RefreshScheduledGroups then U.RefreshScheduledGroups()end
    if U.activityDetails and U.activityDetails:IsShown()and U.RefreshActivityDetails then U.RefreshActivityDetails()end
end
U.RefreshPlannerAll=refreshAll
local function say(ok,why,done)
    if ok then if done then U.Message(done)end;return true end
    U.Message(tr(why or'Scheduled event fields are invalid.'));return false
end
-- A question with two answers. fn runs after the confirmation.
function U.PlannerConfirm(text,yes,fn)
    local d=U.plannerConfirm;d.textLabel:SetText(text);d.yesButton:SetText(tr(yes));d.fn=fn;d:Show()
end
local function buildConfirm()
    local d=dialog('Please confirm',420,200);U.plannerConfirm=d
    d.textLabel=H.label(d,'',16,-62,388);d.textLabel:SetHeight(60)
    d.yesButton=H.button(d,tr('Confirm'),16,-146,196,function()local fn=d.fn;d.fn=nil;d:Hide();if fn then fn()end end,'danger')
    H.button(d,tr('Cancel'),224,-146,180,d.closeFn);finish(d)
end
-- Name of a team (new or renamed).
local function openTeamName(id)
    local d=U.plannerTeamDialog;d.teamID=id;local team=id and P.Get(id)
    d.titleLabel:SetText(tr(team and'Rename team'or'New team'));d.nameField:SetText(team and team.name or'');d:Show()
end
local function buildTeamName()
    local d=dialog('New team',420,190);U.plannerTeamDialog=d
    d.nameField=H.edit(d,'Team name',16,-58,388,P.NAME_MAX)
    d.saveButton=H.button(d,tr('Save'),16,-136,196,function()
        local id,why
        if d.teamID then id=d.teamID;local ok;ok,why=P.Rename(id,d.nameField:GetText());if not ok then id=nil end
        else id,why=P.Create(d.nameField:GetText())end
        if not id then U.Message(tr(why));return end
        d:Hide();U.plannerTeam=id;U.plannerMember=nil;refreshAll()
    end,'primary')
    H.button(d,tr('Cancel'),224,-136,180,d.closeFn);finish(d)
end
-- A person: for a team (add or change) or an entry of an event (name, class, role).
local function classOptions()
    local out={'NONE'};for _,class in ipairs(U.Shared.CLASSES)do if class~='ALL_CLASSES'then out[#out+1]=class end end;return out
end
local function openPerson(mode,subject,member)
    local d=U.plannerPersonDialog;d.mode,d.subject,d.original=mode,subject,member
    local edit=mode=='team-edit'
    d.titleLabel:SetText(tr(mode=='place'and'Enter player'or edit and'Change player'or'Add player'))
    H.showControl(d.nameField,not edit);d.fixed:SetShown(edit);d.fixed:SetText(edit and member.name or'')
    d.nameField:SetText(edit and''or'');d.classField:SetText(member and member.classFile or'NONE');d.roleField:SetText(member and member.role or L.Role(Z.db.roles)or'DAMAGER')
    d.kindField:SetText(member and member.kind or'CORE');H.showControl(d.kindField,mode~='place')
    -- Without the team choice the buttons move up and the dialog gets shorter.
    local buttonY=mode=='place'and-182 or-254
    d.saveButton:ClearAllPoints();d.saveButton:SetPoint('TOPLEFT',16,buttonY);d.cancelButton:ClearAllPoints();d.cancelButton:SetPoint('TOPLEFT',230,buttonY)
    d:SetHeight(-buttonY+54)
    d:Show()
end
local function buildPerson()
    local d=dialog('Add player',440,310);U.plannerPersonDialog=d
    d.nameField=H.edit(d,'Name',16,-58,408,49)
    d.fixed=H.label(d,'',16,-62,408,'GameFontHighlight');d.fixed:Hide()
    d.classField=H.selector(d,'Class',16,-120,200,classOptions(),nil,classLabel)
    d.roleField=H.selector(d,'Role',230,-120,194,ROLES,nil,function(v)return Z.Locale.Role(v)end)
    d.kindField=H.selector(d,'In the team as',16,-182,200,{'CORE','SUB'},nil,kindLabel)
    d.saveButton=H.button(d,tr('Save'),16,-254,196,function()
        local class=d.classField:GetText();class=class~='NONE'and class or nil
        local ok,why
        if d.mode=='team-add'then ok,why=P.Add(d.subject,{name=fullName(d.nameField:GetText()),classFile=class,role=d.roleField:GetText(),kind=d.kindField:GetText()})
            if ok then U.plannerMember=P.Who(fullName(d.nameField:GetText()))end
        elseif d.mode=='team-edit'then ok,why=P.Set(d.subject,d.original.name,{role=d.roleField:GetText(),kind=d.kindField:GetText(),classFile=class or false})
        else ok,why=S.AddPlace(d.subject,{name=fullName(d.nameField:GetText()),classFile=class,role=d.roleField:GetText()})
            if ok then U.scheduledPlace,U.scheduledParticipant,U.activityPlaceKey=why,nil,why end end
        if not ok then U.Message(tr(why));return end
        d:Hide();refreshAll()
    end,'primary')
    d.cancelButton=H.button(d,tr('Cancel'),230,-254,194,d.closeFn);finish(d)
end
-- Enter a player on an own event (planner page and event dialog).
function U.OpenPlannerPlace(eventID)
    local e=eventID and S.GetOwned(eventID);if not e then U.Message(tr('This activity is no longer available.'));return end
    openPerson('place',eventID)
end
-- Gives back the reserved places of an own event, after a question.
function U.ReleaseReservedPlaces(eventID)
    local e=eventID and S.GetOwned(eventID);local n=e and S.ReservedCount(e)or 0
    if n<1 then U.Message(tr('Nothing is reserved.'));return end
    U.PlannerConfirm(Z.T('Release %d reserved places?',n),'Release places',function()
        local released,why=S.ReleaseReserved(eventID)
        if released==nil then U.Message(tr(why))else U.Message(Z.T('%d places released.',released))end
        refreshAll()
    end)
end
-- ---------------------------------------------------------------------------------------------
-- The view
-- ---------------------------------------------------------------------------------------------
local function ownEvent()
    local e=U.scheduledOwner==Z.me.key and U.scheduledID and S.GetOwned(U.scheduledID);return e or nil
end
local function sortedMembers(team)
    local order={TANK=1,HEALER=2,DAMAGER=3};local list={}
    for _,m in ipairs(team.members)do list[#list+1]=m end
    table.sort(list,function(a,b)
        if a.role~=b.role then return order[a.role]<order[b.role]end
        if a.kind~=b.kind then return a.kind=='CORE'end
        return string.lower(a.name)<string.lower(b.name)
    end)
    return list
end
-- A name in the colour of its class, plain when the class is unknown (also used by the lists of an event).
local function coloredName(name,classFile)
    local hex=classFile and T.ClassColorHex(classFile)
    return hex and('|cff'..hex..name..'|r')or K.Paint('text',name)
end
U.ColoredName=coloredName
function U.RefreshPlannerTeams()
    if not U.plannerTeamsFrame then return end
    local usable=P.store~=nil
    local teams=usable and P.List()or{}
    if U.plannerTeam and not P.Get(U.plannerTeam)then U.plannerTeam,U.plannerMember=nil,nil end
    if not U.plannerTeam and teams[1]then U.plannerTeam=teams[1].id end
    local team=P.Get(U.plannerTeam)
    local items={}
    for _,t in ipairs(teams)do
        local id=t.id
        items[#items+1]={selected=id==U.plannerTeam,text=t.name..'\n'..Z.T('%d players',#t.members),height=48,click=function()
            U.plannerTeam,U.plannerMember=id,nil;U.RefreshPlannerTeams()
        end}
    end
    for _,item in ipairs(items)do item.display=K.Lines(item.text) end
    U.SetEmptyHint(U.plannerTeamList,usable and'No teams yet.'or'Saved teams are unavailable. Data was preserved.')
    H.rows(U.plannerTeamList,items,48)
    U.plannerTeamCount:SetText(Z.T('%d teams',#teams))
    -- Right: the players by role.
    local people={}
    if team then
        local current
        for _,m in ipairs(sortedMembers(team))do
            if m.role~=current then
                current=m.role;local n=0;for _,x in ipairs(team.members)do if x.role==m.role then n=n+1 end end
                local head=Z.Locale.Role(m.role)..' · '..n
                people[#people+1]={text=head,flat=true,textInset=0,height=24,display=K.Paint(T.roleColors[m.role]or'text',head)}
            end
            local who=P.Who(m.name);local line=(m.classFile and classLabel(m.classFile)..' · 'or'')..kindLabel(m.kind)
            people[#people+1]={selected=who==U.plannerMember,text=m.name..'\n'..line,height=44,display=coloredName(m.name,m.classFile)..'\n'..K.Paint('dim',line),click=function()
                U.plannerMember=who;U.RefreshPlannerTeams()
            end}
        end
    end
    U.SetEmptyHint(U.plannerMemberList,team and'No players yet.'or nil)
    H.rows(U.plannerMemberList,people,44)
    U.plannerTeamTitle:SetText(team and Z.T('%s · %d players',team.name,#team.members)or tr(usable and'No team selected.'or'Saved teams are unavailable. Data was preserved.'))
    local member;if team and U.plannerMember then local _,m=P.Find(team,U.plannerMember);member=m end
    if U.plannerMember and not member then U.plannerMember=nil end
    local event=ownEvent()
    U.plannerTeamNew:SetEnabled(usable);U.plannerTeamRename:SetEnabled(team~=nil);U.plannerTeamDelete:SetEnabled(team~=nil)
    U.plannerAdd:SetEnabled(team~=nil);U.plannerChange:SetEnabled(member~=nil);U.plannerRemove:SetEnabled(member~=nil)
    U.plannerFromGroup:SetEnabled(team~=nil);U.plannerFromEvent:SetEnabled(team~=nil and event~=nil)
end
local function groupResult(added,left)
    if added==nil then return tr(left)end
    if added==0 and left==0 then return tr('Nobody to add.')end
    return Z.T('%d players added.',added)..(left>0 and' '..Z.T('%d left out.',left)or'')
end
function U.LayoutPlannerTeams()
    local page=U.pages and U.pages[16]
    if U.plannerTabs and page then U.plannerTabs:Fit(page:GetWidth())end
end
function U.CreatePlannerTeams(page,helpers)
    H=helpers;local label,button,list=H.label,H.button,H.list
    local state=Z.uiCharacter;local saved=state and state.subviews and state.subviews.planner
    U.plannerView=VIEWS[saved]and saved or'appointments'
    local f=CreateFrame('Frame',nil,page);U.plannerTeamsFrame=f;f:SetPoint('TOPLEFT',0,-(K.TabMetrics.rowHeight+K.TabMetrics.contentGap));f:SetSize(856,414)
    U.plannerTeamCount=label(f,'',0,0,238,'GameFontNormal')
    U.plannerTeamTitle=label(f,'',262,0,570,'GameFontNormal');U.plannerTeamTitle:SetHeight(18)
    U.plannerTeamList=list(f,0,-22,238,300);U.plannerMemberList=list(f,262,-22,570,300)
    U.plannerTeamNew=button(f,tr('New team'),0,-340,114,function()openTeamName(nil)end,'primary')
    U.plannerTeamRename=button(f,tr('Rename'),124,-340,114,function()if U.plannerTeam then openTeamName(U.plannerTeam)end end)
    U.plannerTeamDelete=button(f,tr('Delete team'),0,-374,238,function()
        local team=P.Get(U.plannerTeam);if not team then return end
        local id=team.id
        U.PlannerConfirm(Z.T('Delete team %s?',team.name),'Delete team',function()
            local ok,why=P.Delete(id);if say(ok,why,tr('Team deleted.'))then U.plannerTeam,U.plannerMember=nil,nil end;refreshAll()
        end)
    end,'danger')
    U.plannerAdd=button(f,tr('Add player'),262,-340,184,function()if U.plannerTeam then openPerson('team-add',U.plannerTeam)end end,'primary')
    U.plannerChange=button(f,tr('Change'),456,-340,184,function()
        local team=P.Get(U.plannerTeam);if not team then return end
        local _,m=P.Find(team,U.plannerMember);if m then openPerson('team-edit',team.id,m)end
    end)
    U.plannerRemove=button(f,tr('Remove'),650,-340,182,function()
        local team=P.Get(U.plannerTeam);if not team then return end
        local _,m=P.Find(team,U.plannerMember)
        if m then local ok,why=P.Remove(team.id,m.name);say(ok,why);U.plannerMember=nil;refreshAll()end
    end,'danger')
    U.plannerFromGroup=button(f,tr('From current group'),262,-374,284,function()
        if not U.plannerTeam then return end
        local added,left=P.FromGroup(U.plannerTeam);U.Message(groupResult(added,left));refreshAll()
    end)
    U.plannerFromEvent=button(f,tr('From selected event'),556,-374,276,function()
        local event=ownEvent();if not U.plannerTeam or not event then return end
        local added,left=P.FromEvent(U.plannerTeam,event.id);U.Message(groupResult(added,left));refreshAll()
    end)
    U.plannerTabs=K.Tabs(page,{{key='appointments',label=tr('Appointments')},{key='teams',label=tr('Teams')},{key='raidnight',label=tr('Raid night')},{key='attendance',label=tr('Attendance')}},function(key)U.SetPlannerView(key)end)
    U.plannerTabs:ClearAllPoints();U.plannerTabs:SetPoint('TOPLEFT',0,0);U.plannerTabs.zenialOwnLayout=true
    U.plannerTabs:Fit(page:GetWidth())
    U.plannerTabs:Select(U.plannerView)
    buildConfirm();buildTeamName();buildPerson()
    if U.CreateRaidNight then U.CreateRaidNight(page,helpers)end
    if U.CreateAttendance then U.CreateAttendance(page,helpers)end
    applyView()
end

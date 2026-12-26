-- Uses the established theme/controls and virtual scrolling. Domain and network
-- decisions remain in ScheduledGroups; open inputs are never overwritten by refresh.
local Z,L,A,S,T,U=ZenialCommunity,ZenialCommunity.Logic,ZenialCommunity.Adapter,ZenialCommunity.ScheduledGroups,ZenialCommunity.ScheduleTime,ZenialCommunity.UI
local H
local function tr(v)return Z.T(v)end
local function selected()return S.Get(U.scheduledOwner,U.scheduledID)end
-- The role an application starts with: the one the organizer reserved for the invited player, otherwise the one of the profile.
local function startRole(owner,id)local invitation=S.Invitation(owner,id);return invitation and invitation.role or L.Role(Z.db.roles)or'DAMAGER'end
local function message(ok,reason)U.Message(ok and tr('Scheduled change saved.')or tr(reason));U.RefreshScheduledGroups()end
function U.CanForgetScheduled(e)
    if not e or e.ownerKey==Z.me.key then return false end
    local following=S.Follow(e.ownerKey,e.id)
    return following and not following.pending and(following.state=='NONE'or following.state=='WITHDRAWN'or following.state=='DECLINED'or e.status~='OPEN'or e.endsAt<=A.Now())or false
end
function U.ForgetScheduledActivity(key)
    local r=key and Z.ActivityBoard.Get(key)
    if not r or r.kind~='EVENT'or r.own then U.Message(tr('This activity is no longer available.'));return end
    local e=S.Get(r.owner,r.id)
    if not e or e.ownerKey~=r.owner or e.ownerKey==Z.me.key or not U.CanForgetScheduled(e)then U.Message(tr('This activity is no longer available.'));return end
    local ok,why=S.Forget(e.ownerKey,e.id)
    if not ok then U.Message(tr(why))end
    U.Refresh()
end
function U.OpenScheduledEditor(e)
    U.scheduledEditingID=e and e.id;U.scheduledEditingRevision=e and e.contentRevision -- the content revision: applications that arrive while editing do not block saving
    U.scheduledActivity:SetText(e and e.activity or'Blackrock Depths')
    local draft=not e and Z.UIState.ActivityInput('scheduled')
    local at=e and e.startsAt or math.floor((A.Now()+3600)/60)*60
    local mode=T.Local(at)and'LOCAL'or'UTC';U.scheduledClock:SetText(mode);U.scheduledDate:SetText(T.Input(at,mode)or'')
    U.scheduledDuration:SetText(tostring(e and(e.endsAt-e.startsAt)/60 or 120));local ownRole=e and e.organizerRole or (L.Role(Z.db.roles)or'')
    for role,field in pairs(U.scheduledSlots)do field:SetText(tostring(math.max(0,(e and e.roleSlots[role]or(role=='DAMAGER'and 3 or 1))-(ownRole==role and 1 or 0))))end
    U.scheduledOrganizerRole:SetText(ownRole~=''and ownRole or'NONE');U.scheduledNote:SetText(e and e.note or'')
    U.scheduledEditorNotice:SetText(tr(e and'Editing a published event invalidates existing applications. Participants must apply again.'or''))
    if draft then
        U.scheduledEditingID=draft.editID~=''and draft.editID or nil;U.scheduledEditingRevision=draft.revision
        U.scheduledActivity:SetText(draft.activity or'');U.scheduledDate:SetText(draft.date or'');U.scheduledClock:SetText(draft.clock or'LOCAL')
        U.scheduledDuration:SetText(draft.duration or'120');U.scheduledOrganizerRole:SetText(draft.organizerRole or'NONE');U.scheduledNote:SetText(draft.note or'')
        for role,f in pairs(U.scheduledSlots)do f:SetText(draft[role]or'0')end
    end
    if U.scheduledEditingID then U.scheduledEditorNotice:SetText(tr('Editing a published event invalidates existing applications. Participants must apply again.'))end
    -- Team: chosen when the event is made (the reserved places and the invitations come from it); an existing event shows no choice.
    local ids,team={'NONE'},'NONE';local teamHint=not e and U.scheduledTeamHint or nil;U.scheduledTeamHint=nil
    for _,t in ipairs(Z.PlannerTeams and Z.PlannerTeams.List()or{})do ids[#ids+1]=t.id;if draft and draft.team==t.id or teamHint==t.id then team=t.id end end
    -- For whom: fixed when the event is made. A new one starts with "All", from Guild > Appointments (or a guild event used as a template) with "Guild".
    -- "Team only" needs the team: it stays chosen without one (saving is refused with a short message until the player changes it).
    local want=e and e.scope or not e and(U.scheduledScopeHint or draft and draft.scope)or nil;U.scheduledScopeHint=nil
    local scope=want=='GUILD'and'GUILD'or want=='TEAM'and'TEAM'or'ALL'
    local entered=e and Z.GuildCalendarPublish and Z.GuildCalendarPublish.Ref(e)~=nil
    U.scheduledScope:SetText(scope);U.scheduledScopeSig=nil
    U.scheduledTeam:SetOptions(ids,team);U.scheduledTeamAvailable=not e and #ids>1
    local tick=not e or entered==true;if draft and draft.calendar~=nil then tick=draft.calendar end
    if scope=='TEAM'then tick=false end
    U.scheduledCalendarCheck:SetChecked(tick)
    U.ConfigureScheduledActivity(nil,U.scheduledActivity:GetText());U.RefreshScheduledScope();U.scheduledEditor:Show();U.Navigation.Pristine('scheduledEditor')
end
-- The choice "For" (All / Guild) and the guild calendar tick. "Guild" can be chosen in a guild only; an existing event shows its
-- scope but cannot change it; the tick appears only for a guild event while the calendar allows entering one.
function U.RefreshScheduledScope()
    local select=U.scheduledScope;if not select then return end
    local editing=U.scheduledEditingID~=nil;local owned=editing and S.GetOwned(U.scheduledEditingID)
    local text=select:GetText()
    local current=owned and(owned.scope=='GUILD'and'GUILD'or owned.scope=='TEAM'and'TEAM'or'ALL')or text=='GUILD'and'GUILD'or text=='TEAM'and'TEAM'or'ALL'
    -- A chosen "Guild" stays even when the guild name cannot be read just now (or the form comes from the archive outside a
    -- guild); saving is then refused with a short message. Only the user changes it back to "All".
    local sig=(editing and'E'or'N')..current
    if U.scheduledScopeSig~=sig then
        U.scheduledScopeSig=sig
        if editing then select:SetOptions({current},current)else select:SetOptions({'ALL','GUILD','TEAM'},current)end
        select.button:SetEnabled(not editing)
    end
    local P=Z.GuildCalendarPublish
    local show=select:GetText()=='GUILD'and P~=nil and P.Available()and P.Rights()==true
    H.showControl(U.scheduledCalendarCheck,show)
    if show and P.Load then P.Load()end -- the calendar list is fetched while the tick is offered (the window stays closed)
end
function U.SaveScheduledEditor()
    local starts,why=T.Parse(U.scheduledDate:GetText(),U.scheduledClock:GetText());if not starts then U.Message(tr(U.scheduledClock:GetText()=='LOCAL'and'Local date or time is invalid or ambiguous. Choose another time.'or why));return end
    if not L.Text(U.scheduledNote:GetText(),96,true)then if U.SetScheduledFormMore then U.SetScheduledFormMore(true)end;U.Message(tr('Comment must be no more than 96 bytes.'));return end
    if starts<=A.Now()then U.Message(tr('The start time has already passed.'));return end
    local minutes=tonumber(U.scheduledDuration:GetText())
    if not L.Int(minutes,15,480)then if U.SetScheduledFormMore then U.SetScheduledFormMore(true)end;U.Message(tr('The duration must be between 15 and 480 minutes.'));return end
    local owned=U.scheduledEditingID and S.GetOwned(U.scheduledEditingID)
    local text=U.scheduledScope:GetText()
    local scope=owned and owned.scope or text=='GUILD'and'GUILD'or text=='TEAM'and'TEAM'or nil
    if scope=='GUILD'and not(Z.GuildSchedule and Z.GuildSchedule.GuildName())then U.Message(tr('Guild events need a guild.'));return end
    if scope=='TEAM'and not owned and(not U.scheduledTeam or U.scheduledTeam:GetText()=='NONE')then U.Message(tr('Team only needs a team.'));return end
    if not S.EnabledFor({scope=scope})then U.Message(tr('Publishing scheduled groups is unavailable.'));return end
    if not(owned and S.Published(owned))and S.PublishedCount()>=S.MAX_PUBLIC then U.Message(tr('Publish no more than ten upcoming events.'));return end
    local team=U.scheduledTeam and U.scheduledTeam:GetText()
    local input={teamID=not U.scheduledEditingID and team and team~='NONE'and team or nil,scope=scope,activity=U.scheduledActivity:GetText(),startsAt=starts,duration=tonumber(U.scheduledDuration:GetText()),roleSlots={},note=U.scheduledNote:GetText(),organizerRole=U.scheduledOrganizerRole:GetText()}
    if input.organizerRole=='NONE'then input.organizerRole=''end
    if input.organizerRole~=''and input.organizerRole~='TANK'and input.organizerRole~='HEALER'and input.organizerRole~='DAMAGER'then U.Message(tr('Scheduled event fields are invalid.'));return end
    local places=0
    for role,field in pairs(U.scheduledSlots)do local n=tonumber(field:GetText());if not L.Int(n,0,40)then U.Message(tr("Scheduled event fields are invalid."));return end;input.roleSlots[role]=n;places=places+n end
    if input.organizerRole~=""then input.roleSlots[input.organizerRole]=input.roleSlots[input.organizerRole]+1;places=places+1 end
    if places>40 then U.Message(tr('No more than 40 places in total.'));return end
    local key,err
    if U.scheduledEditingID then local ok;ok,err=S.Edit(U.scheduledEditingID,input,U.scheduledEditingRevision,true);if ok then key=U.scheduledEditingID end
    else key,err=S.Create(input)end
    if key and not U.scheduledEditingID and err then U.Message(tr(err))end
    if key then
        local published,why=S.Publish(key);if not published then if not U.scheduledEditingID then S.DeleteDraft(key)end;U.Message(tr(why));return end
        -- The guild calendar in the same click: with a tick, a guild event is entered or updated there. If the calendar says no, the
        -- ZENIAL event stays and the calendar's own message shows.
        local calendarWhy
        local P=Z.GuildCalendarPublish
        if scope=='GUILD'and U.scheduledCalendarCheck:IsShown()and U.scheduledCalendarCheck:GetChecked()and P then
            local entered,reason=P.Click(S.GetOwned(key));if not entered then calendarWhy=reason end
        end
        U.scheduledOwner,U.scheduledID=Z.me.key,key;U.scheduledEditor:Hide();Z.UIState.ActivityInput('scheduled',false);U.RefreshScheduledGroups();U.Refresh()
        if calendarWhy then U.Message(tr(calendarWhy))
        elseif scope=='GUILD'and not Z.db.autoDiscovery then U.Message(tr('Member search is paused. Sign-ups for this guild event will not arrive.'))end
    else U.Message(tr(err))end
end
-- A new event from Guild > Appointments: the planner form, with "Guild" chosen.
function U.NewGuildEvent()
    U.OpenActivityCreator();U.creatorWhen:SetText('PLANNED');U.ConfigureActivityCreator();U.scheduledScopeHint='GUILD'
end
-- A scheduled event chosen elsewhere (Guild > Appointments) opens on the planner page, selected.
function U.OpenScheduledEvent(owner,id)
    if not U.Navigate('planner','appointments')then return false end
    U.scheduledFilter:SetText('ALL_EVENTS');U.scheduledPage=1;U.scheduledReveal={owner=owner,id=id}
    U.RefreshScheduledGroups();return true
end
function U.OpenScheduledRecurrence(e)
    if not e then return end
    local key,why=S.SaveTemplate(e.id);if not key then U.Message(tr(why));return end
    U.scheduledTemplateID=key;U.scheduledSeriesCount:SetText('2');U.scheduledProposal=nil;U.scheduledSeriesCreate:SetEnabled(false);H.rows(U.scheduledSeriesPreview,{},64);U.scheduledSeries:Show();U.Navigation.Pristine('scheduledSeries')
end
function U.PreviewScheduledSeries()
    local preview,why=S.Preview(U.scheduledTemplateID,tonumber(U.scheduledSeriesCount:GetText()));U.scheduledProposal=preview;U.scheduledSeriesCreate:SetEnabled(preview~=nil)
    local rows={};for _,instance in ipairs(preview or{})do rows[#rows+1]={text=T.Format(instance.startsAt),height=66}end
    if not preview then rows={{text=tr(why),height=76}}end
    for _,row in ipairs(rows)do row.flat,row.textInset,row.height=true,0,preview and 26 or row.height;row.display=Z.Kit.Paint(preview and'text'or'warning',row.text)end
    H.rows(U.scheduledSeriesPreview,rows,66)
end
function U.LayoutScheduledDetails(infoHeight,peopleHeight,own)
    -- Fill the right column up to its action row. Reserve participant space
    -- only when there are participants; short information needs no scrollbar.
    U.scheduledDetailSpec={infoHeight,peopleHeight,own}
    -- The height comes from where the first row of buttons really is (they move down with the window); the old fixed value is the fallback.
    local available=own and 280 or 264
    local top
    for _,f in ipairs(own and{U.scheduledPlaceAdd}or{U.scheduledRole and U.scheduledRole.caption,U.scheduledRole and U.scheduledRole.button,U.scheduledApply})do
        if f and f.GetPoint then local _,_,_,_,v=f:GetPoint(1);if type(v)=='number'and(not top or v>top)then top=v end end
    end
    if top then available=math.max(120,math.min(600,math.floor(-top-40-8)))end
    -- With many people the details take at most about half.
    local people=peopleHeight>0 and math.min(peopleHeight,math.max(56,available-math.min(infoHeight,math.floor(available/2))-8))or 0
    local height=available-(people>0 and people+8 or 0)
    U.scheduledDetails:SetHeight(height);U.scheduledDetails.height=height
    U.scheduledParticipants:SetShown(people>0)
    U.scheduledParticipants:SetHeight(math.max(1,people));U.scheduledParticipants.height=math.max(1,people)
    U.scheduledParticipants:ClearAllPoints();U.scheduledParticipants:SetPoint('TOPLEFT',284,-40-height-8)
end
-- The responsive layout puts both lists back to their design places on every resize; the sizes of the last refresh are put on again.
function U.LayoutScheduledGroups()
    local spec=U.scheduledDetailSpec;if not spec then return end
    U.LayoutScheduledDetails(spec[1],spec[2],spec[3])
    if U.LayoutPlannerCalendarEvent then U.LayoutPlannerCalendarEvent()end
    for _,view in ipairs({U.scheduledDetails,U.scheduledParticipants})do if view.zenialRender then view.zenialRender()end end
end
-- An event only looked at leaves an entry in the following list (state NONE, nothing pending); it is no application.
local function applied(e)
    local follow=S.Follow(e.ownerKey,e.id);if not follow then return false end
    if follow.pending then return true end
    if follow.state=='NONE'and S.Invitation(e.ownerKey,e.id)then return true end -- an open invitation counts
    local state=follow.state;if Z.ScheduledRelay then state=Z.ScheduledRelay.Effective(follow)end
    return state~='NONE'
end
function U.RefreshScheduledGroups()
    if not U.scheduledFrame then return end
    -- The Teams view of the planner has its own page content.
    if U.plannerView=='teams'and U.RefreshPlannerTeams then U.RefreshPlannerTeams();return end
    if U.plannerView=='raidnight'and U.RefreshRaidNight then U.RefreshRaidNight();return end
    if U.plannerView=='attendance'and U.RefreshAttendance then U.RefreshAttendance();return end
    local source=S.List(U.scheduledArchive:GetChecked());local filter=U.scheduledFilter:GetText();local data={};local visibleSelection=false
    for _,e in ipairs(source)do if e.status~='DRAFT'and(filter=='ALL_EVENTS'or filter=='MY_EVENTS'and e.ownerKey==Z.me.key or filter=='MY_APPLICATIONS'and applied(e)or filter=='GUILD_EVENTS'and e.scope=='GUILD')then
        data[#data+1]=e;if e.ownerKey==U.scheduledOwner and e.id==U.scheduledID then visibleSelection=true end
    end end
    -- The guild events of the WoW calendar stand between them by time; a click shows their detail in the right column.
    if(filter=='ALL_EVENTS'or filter=='GUILD_EVENTS')and U.GuildCalendarRows then
        local order={}
        for _,r in ipairs(U.GuildCalendarRows())do data[#data+1]={calendarRow=r,startsAt=r.startsAt}end
        for index,e in ipairs(data)do order[e]=index end
        table.sort(data,function(a,b)if a.startsAt~=b.startsAt then return a.startsAt<b.startsAt end;return order[a]<order[b]end)
    end
    -- An event asked for from elsewhere (Guild > Appointments): its page, its selection.
    local reveal=U.scheduledReveal;U.scheduledReveal=nil
    if reveal then for index,e in ipairs(data)do if e.ownerKey==reveal.owner and e.id==reveal.id then
        U.scheduledPage=math.ceil(index/25);U.scheduledParticipant=nil
        if e.ownerKey~=Z.me.key and(U.scheduledOwner~=e.ownerKey or U.scheduledID~=e.id)then U.scheduledRole:SetText(startRole(e.ownerKey,e.id));S.Query(e.ownerKey,e.id)end
        U.scheduledOwner,U.scheduledID=e.ownerKey,e.id;visibleSelection=true;break
    end end end
    local maxPage=math.max(1,math.ceil(#data/25));U.scheduledPage=math.min(U.scheduledPage or 1,maxPage)
    local first=(U.scheduledPage-1)*25+1;local items={}
    for i=first,math.min(first+24,#data)do if data[i].calendarRow then
        local r=data[i].calendarRow
        items[#items+1]={sameGuild=true,selected=U.PlannerCalendarSelected(r)or nil,text=r.title..'\n'..T.Format(r.startsAt)..'\n'..tr('WoW calendar')..(r.creator and' · '..r.creator or''),height=82,click=function()U.OpenPlannerCalendarEvent(r)end}
    else local e=data[i];local own=e.ownerKey==Z.me.key;local c=Z.db.contacts[e.ownerKey];local name=own and Z.me.target or c and c.target or e.ownerTarget or e.ownerKey
        items[#items+1]={sameGuild=e.scope=='GUILD'or nil,selected=e.ownerKey==U.scheduledOwner and e.id==U.scheduledID,text=U.ActivityName(e.activity)..' · '..S.StateLabel(e.status)..'\n'..T.Format(e.startsAt)..'\n'..name..' · '..S.Participation(e.ownerKey,e.id),height=82,click=function()
            if U.guildEventHost=='planner'and not U.CloseGuildEvent()then return end -- a change in the WoW calendar still waits
            -- The role of the application starts with the role of the profile, for each event chosen anew.
            if not own and(U.scheduledOwner~=e.ownerKey or U.scheduledID~=e.id)then U.scheduledRole:SetText(startRole(e.ownerKey,e.id))end
            U.scheduledOwner,U.scheduledID=e.ownerKey,e.id;U.scheduledParticipant=nil
            if not own then S.Query(e.ownerKey,e.id)end;U.RefreshScheduledGroups()
        end}
    end end
    if not visibleSelection then U.scheduledOwner,U.scheduledID,U.scheduledParticipant,U.scheduledParticipantRevision=nil,nil,nil,nil end
    if U.scheduledDisplayedOwner~=U.scheduledOwner or U.scheduledDisplayedID~=U.scheduledID then
        for _,view in ipairs({U.scheduledDetails,U.scheduledParticipants})do view.zenialOffset=0;view:SetVerticalScroll(0)end
        U.scheduledDisplayedOwner,U.scheduledDisplayedID=U.scheduledOwner,U.scheduledID;U.scheduledPlace=nil
    end
    for _,item in ipairs(items)do item.display=Z.Kit.Lines(item.text);item.icon,item.iconColor,item.iconSize,item.textInset=Z.Theme.IconSpec('calendar'),item.selected and'gold'or'dim',18,36 end
    H.rows(U.scheduledList,items,82);U.scheduledCount:SetText(Z.T('%d events · page %d/%d',#data,U.scheduledPage,maxPage)..(S.Loading()and' · '..tr('Loading')or''))
    U.scheduledPrev:SetEnabled(U.scheduledPage>1);U.scheduledNext:SetEnabled(U.scheduledPage<maxPage)
    U.scheduledStoreState:SetText(tr(not S.store and'Saved scheduled groups are unavailable. Data was preserved.'or S.loadError and'Invalid scheduled data was rejected.'or''))
    local e=selected();local own=e and e.ownerKey==Z.me.key
    if e and not own then S.KeepFresh(e.ownerKey,e.id)end
    if e and U.guildEventHost=='planner'then U.LeaveGuildEvent()end
    U.scheduledDetails:SetShown(U.guildEventHost~='planner'or not U.guildEventMode)
    local storeUnavailable=U.scheduledStoreState:GetText()~=''
    U.scheduledReminderHint:SetShown(e~=nil and not own and not storeUnavailable)
    U.scheduledConfirmHint:SetShown(not storeUnavailable and own==true)
    U.scheduledRecreate:SetShown(own==true and(e.status=='CANCELLED'or e.status=='FINISHED'))
    U.scheduledRecreate:SetEnabled(own==true and(e.status=='CANCELLED'or e.status=='FINISHED'))
    U.scheduledRepeat:SetText(tr('Repeat weekly'))
    U.scheduledDelete:SetText(tr('Remove'));U.scheduledDelete.zenialReason='Remove from my list';U.scheduledDelete:SetShown(e~=nil and not own)
    for _,button in ipairs({U.scheduledApply,U.scheduledWithdraw,U.scheduledEdit,U.scheduledPublish,U.scheduledCancel,U.scheduledRepeat,U.scheduledConfirm,U.scheduledWaitlist,U.scheduledDecline,U.scheduledDelete,U.scheduledRecreate,U.scheduledPlaceAdd,U.scheduledPlaceRemove,U.scheduledPlaceRelease})do button:SetEnabled(false)end
    for _,button in ipairs({U.scheduledPlaceAdd,U.scheduledPlaceRemove,U.scheduledPlaceRelease})do button:SetShown(own==true)end
    H.showControl(U.scheduledRole,e~=nil and not own);U.scheduledApply:SetShown(e~=nil and not own);U.scheduledWithdraw:SetShown(e~=nil and not own)
    for _,button in ipairs({U.scheduledConfirm,U.scheduledWaitlist,U.scheduledDecline})do button:SetShown(own==true)end
    for _,button in ipairs({U.scheduledEdit,U.scheduledPublish,U.scheduledCancel,U.scheduledRepeat})do button:SetShown(own==true)end
    if U.scheduledRecreate:IsShown()then U.scheduledCancel:Hide()end -- the same place: an ended event has nothing to cancel
    -- Guild calendar: only for an own event, in a guild, with the calendar functions present. A missing right keeps the
    -- button clickable: the click then opens the native calendar and says why (a disabled button could not do that).
    local calendar=own and not storeUnavailable and Z.GuildCalendarPublish and Z.GuildCalendarPublish.View(e)or nil
    U.scheduledCalendar:SetShown(calendar~=nil);U.scheduledCalendar.zenialReason=calendar and calendar.reason or nil
    U.scheduledConfirmHint:SetWidth(calendar and 380 or 548)
    if calendar then U.scheduledCalendar:SetText(tr(calendar.label));U.scheduledCalendar:SetEnabled(true)end
    if not e and U.FillPlannerCalendarEvent and U.FillPlannerCalendarEvent()then return end
    U.scheduledDetails:Show()
    if not e then local hint=tr('Select a scheduled event.');U.LayoutScheduledDetails(48,0,false);H.rows(U.scheduledDetails,{{text=hint,display=Z.Kit.Paint('muted',hint),flat=true,textInset=0,height=48}},48);H.rows(U.scheduledParticipants,{},56);return end
    local following=S.Follow(e.ownerKey,e.id);local used=e.participants and S.Counts(e)or e.used
    local reach,part=tr(S.Reach(e.ownerKey,e.id)),S.Participation(e.ownerKey,e.id)
    local details={{text=U.ActivityName(e.activity)..' · '..S.StateLabel(e.status),height=40},{text=T.Format(e.startsAt)..' – '..T.Format(e.endsAt),height=56},
        {text=reach==part and reach or reach..'\n'..part,height=48}}
    if not own and not storeUnavailable then details[#details+1]={text=tr('Local reminders run only while WoW and the addon are running.'),height=36}end

    if e.scope=='GUILD'then details[#details+1]={text=tr('For')..': '..tr('Guild'),height=26}
    elseif e.scope=='TEAM'then details[#details+1]={text=tr('For')..': '..tr('Team only'),height=26}end
    local free={};for _,role in ipairs({'TANK','HEALER','DAMAGER'})do free[#free+1]=Z.Locale.Role(role)..': '..(used and tostring(math.max(0,e.roleSlots[role]-used[role]))or tr('Unknown'))..'/'..e.roleSlots[role]end
    details[#details+1]={text=tr('Free roles: ')..table.concat(free,' · '),height=40}
    if following then details[#details+1]={text=tr('Delivery: ')..S.DeliveryLabel(following.delivery),height=40}end
    local calendarState=own and Z.GuildCalendarPublish and Z.GuildCalendarPublish.StatusText(e)
    if calendarState then details[#details+1]={text=tr(calendarState),height=56}end
    -- The comment gets a caption so a bare note is not mistaken for another fact.
    if e.note~=''then local caption=tr('Comment');details[#details+1]={text=e.note,measure=caption..'\n'..e.note,display=Z.Kit.Paint('goldDim',Z.Kit.Upper(caption))..'\n'..Z.Kit.Paint('text',e.note),height=96}end
    local infoHeight=0
    for _,row in ipairs(details)do
        U.scheduledMeasure:SetText(row.measure or row.text);row.height=math.max(26,U.scheduledMeasure:GetStringHeight()+10);infoHeight=infoHeight+row.height
    end
    local people={};if own then
        if U.scheduledPlace and not S.FindPlace(e,U.scheduledPlace)and not S.HasInvite(e,U.scheduledPlace)then U.scheduledPlace=nil end
        for _,item in ipairs(S.OrderedPeople(e))do
            if item.kind=='SUG'then
                -- A substitute for a place that became free: one click reserves it.
                local name=item.name
                people[#people+1]={text=tr('Substitute')..': '..name..' · '..Z.Locale.Role(item.role)..'\n'..tr('Click to reserve a place'),height=56,click=function()message(S.UseSubstitute(e.id,name))end}
            elseif item.kind=='ORG'then
                people[#people+1]={text=item.name..' · '..Z.Locale.Role(item.role)..' · '..tr('Organizer'),height=48}
            elseif item.kind=='PART'then
                local key,p=item.key,item.data
                people[#people+1]={selected=key==U.scheduledParticipant,text=item.name..' · '..Z.Locale.Role(p.role)..'\n'..(S.InviteLabel(e,key,p.state)or S.StateLabel(p.state))..' · '..tr(S.ParticipantStatus(key))..(p.via and' · '..Z.T('Handed over by %s',Z.db.contacts[p.via]and Z.db.contacts[p.via].target or p.via)or''),height=56,click=function()U.scheduledParticipant=key;U.scheduledPlace=nil;U.scheduledParticipantRevision=p.revision;U.RefreshScheduledGroups()end}
            elseif item.kind=='INV'then
                -- Invited without a place and without an application (a substitute, a guest): a row at the end; Remove takes the invitation back.
                local key,inv=item.key,item.data
                local line=Z.Locale.Role(inv.role)..' · '..tr(inv.kind=='SUB'and'Substitute'or'Guest')..' · '..tr(inv.seen and'Invitation arrived'or'Not reached yet')
                people[#people+1]={selected=key==U.scheduledPlace,text=inv.name..'\n'..line,display=U.ColoredName(inv.name,item.classFile)..'\n'..Z.Kit.Paint('dim',line),height=56,click=function()U.scheduledPlace=key;U.scheduledParticipant=nil;U.RefreshScheduledGroups()end}
            else
                -- Entered players (no application): their status and a short mark; guests say so; the name in the class colour.
                local key,pl=item.key,item.data
                local line=Z.Locale.Role(pl.role)..' · '..S.StateLabel(pl.state)..' · '..tr('No application')..(pl.from=='GUEST'and' · '..tr('Guest')or'')..(S.InviteLabel(e,key,pl.state)and' · '..S.InviteLabel(e,key,pl.state)or'')
                people[#people+1]={selected=key==U.scheduledPlace,text=pl.name..'\n'..line,display=U.ColoredName(pl.name,pl.classFile)..'\n'..Z.Kit.Paint('dim',line),height=56,click=function()U.scheduledPlace=key;U.scheduledParticipant=nil;U.RefreshScheduledGroups()end}
            end
        end
        local selectedPlace=U.scheduledPlace
        if selectedPlace then
            U.scheduledConfirm:SetEnabled(S.CanPlaceDecide(e.id,selectedPlace,'CONFIRMED')==true)
            U.scheduledWaitlist:SetEnabled(S.CanPlaceDecide(e.id,selectedPlace,'WAITLIST')==true)
            U.scheduledDecline:SetEnabled(S.CanPlaceDecide(e.id,selectedPlace,'DECLINED')==true)
        else
            U.scheduledConfirm:SetEnabled(S.CanDecide(e.id,U.scheduledParticipant,'CONFIRMED',U.scheduledParticipantRevision)==true)
            U.scheduledWaitlist:SetEnabled(S.CanDecide(e.id,U.scheduledParticipant,'WAITLIST',U.scheduledParticipantRevision)==true)
            U.scheduledDecline:SetEnabled(S.CanDecide(e.id,U.scheduledParticipant,'DECLINED',U.scheduledParticipantRevision)==true)
        end
        local live=(e.status=='OPEN'or e.status=='DRAFT')and e.startsAt>A.Now()
        -- Remove: a selected place or invitation, or a declined player whose invitation is still open.
        local pk=U.scheduledParticipant;local pp=pk and e.participants[pk]
        local takeBack=pp and(pp.state=='WITHDRAWN'or pp.state=='DECLINED')and S.HasInvite(e,pk)
        U.scheduledPlaceAdd:SetEnabled(live);U.scheduledPlaceRemove:SetEnabled(live and(selectedPlace~=nil or takeBack==true));U.scheduledPlaceRelease:SetEnabled(live and S.ReservedCount(e)>0)
        U.scheduledEdit:SetEnabled(e.status=='OPEN'and e.startsAt>A.Now());U.scheduledPublish:Hide()
        U.scheduledCancel:SetEnabled(e.status=='OPEN');U.scheduledRepeat:SetEnabled(true)
        U.scheduledRecreate:SetEnabled(e.status=='CANCELLED'or e.status=='FINISHED')
    else
        U.scheduledDelete:SetEnabled(U.CanForgetScheduled(e))
        if following then
            local invitation=S.Invitation(e.ownerKey,e.id);local role=following.role~=''and following.role or invitation and invitation.role or''
            people={{text=(role~=''and Z.Locale.Role(role)..' · 'or'')..S.Participation(e.ownerKey,e.id),height=56}}
        end
        U.scheduledApply:SetEnabled(S.CanApply(e.ownerKey,e.id)==true or Z.ScheduledRelay~=nil and Z.ScheduledRelay.CanApply(e.ownerKey,e.id)==true);U.scheduledWithdraw:SetEnabled(S.CanDecline(e.ownerKey,e.id)==true)
        -- With an invitation the two buttons answer it.
        local invited=S.Invitation(e.ownerKey,e.id)~=nil
        U.scheduledApply:SetText(tr(invited and'Accept invitation'or'Apply'));U.scheduledWithdraw:SetText(tr(invited and'Decline invitation'or'Withdraw'))
    end
    local peopleHeight=0;for _,row in ipairs(people)do peopleHeight=peopleHeight+row.height end
    U.LayoutScheduledDetails(infoHeight,peopleHeight,own)
    -- The details are facts (a block, no cells); participants stay a list where they can be chosen.
    Z.Kit.FactRows(details,true);Z.Kit.FactRows(people)
    H.rows(U.scheduledDetails,details,48);H.rows(U.scheduledParticipants,people,56)
end
function U.CreateScheduledGroups(parent,helpers)
    H=helpers;local label,button,list,edit,selector=H.label,H.button,H.list,H.edit,H.selector
    local f=CreateFrame('Frame',nil,parent);U.scheduledFrame=f;f:SetPoint('TOPLEFT',0,-4);f:SetSize(856,450) -- its content starts 36 below its top, so 40 below the tab row
    if f.HookScript then f:HookScript('OnHide',function()if U.guildEventHost=='planner'then U.LeaveGuildEvent()end end)end
    U.scheduledFilter=selector(f,'Events',0,-36,250,{'ALL_EVENTS','MY_EVENTS','MY_APPLICATIONS','GUILD_EVENTS'},function()U.scheduledPage=1;if U.guildEventHost=='planner'then U.CloseGuildEvent()end;U.RefreshScheduledGroups()end,function(v)return tr(({ALL_EVENTS='All scheduled events',MY_EVENTS='My scheduled events',MY_APPLICATIONS='My scheduled applications',GUILD_EVENTS='Guild events'})[v])end)
    U.scheduledCount=label(f,'',0,-83,150);U.scheduledArchiveOpen=button(f,tr('Archive'),158,-84,92,function()U.OpenActivityArchive()end);U.scheduledArchiveOpen:SetHeight(22);U.scheduledList=list(f,0,-108,238,218)
    U.scheduledPrev=button(f,tr('Previous'),0,-380,118,function()U.scheduledPage=(U.scheduledPage or 1)-1;U.scheduledOwner,U.scheduledID,U.scheduledParticipant,U.scheduledParticipantRevision=nil,nil,nil,nil;U.RefreshScheduledGroups()end)
    U.scheduledNext=button(f,tr('Next'),132,-380,118,function()U.scheduledPage=(U.scheduledPage or 1)+1;U.scheduledOwner,U.scheduledID,U.scheduledParticipant,U.scheduledParticipantRevision=nil,nil,nil,nil;U.RefreshScheduledGroups()end)
    U.scheduledArchive=H.checkbox(f,'Show archived events',0,-411,260,function()U.scheduledPage=1;U.RefreshScheduledGroups()end)
    U.scheduledNew=button(f,tr('New event'),0,-450,118,function()U.scheduledScopeHint=nil;U.OpenActivityCreator();U.creatorWhen:SetText('PLANNED');U.ConfigureActivityCreator()end)
    U.scheduledDelete=button(f,tr('Remove'),132,-450,118,function()local e=selected();if e and e.ownerKey~=Z.me.key then message(S.Forget(e.ownerKey,e.id))end end,'danger')
    U.scheduledStoreState=label(f,'',284,-411,548);U.scheduledStoreState:SetHeight(30)
    U.scheduledDetails=Z.Kit.InfoBlock(list(f,284,-40,548,134));U.scheduledParticipants=list(f,284,-184,548,124)
    U.scheduledMeasure=label(f,'',0,0,500);U.scheduledMeasure:SetWordWrap(true);U.scheduledMeasure:Hide()
    U.scheduledRole=selector(f,'My role',284,-354,140,{'TANK','HEALER','DAMAGER'})
    U.scheduledApply=button(f,tr('Apply'),438,-371,126,function()local e=selected();if e then message(S.Apply(e.ownerKey,e.id,U.scheduledRole:GetText()))end end,'primary')
    U.scheduledWithdraw=button(f,tr('Withdraw'),578,-371,254,function()local e=selected();if e then message(S.Decline(e.ownerKey,e.id))end end)
    local function decision(state)local e=selected();if e then
        if U.scheduledPlace then message(S.PlaceDecide(e.id,U.scheduledPlace,state));return end
        local ok,why=S.Decide(e.id,U.scheduledParticipant,state,U.scheduledParticipantRevision)
        if ok then U.scheduledParticipantRevision=e.participants[U.scheduledParticipant].revision end
        message(ok,why)
    end end
    -- Entries of players without an application: enter one, remove the selected one, give the reserved places back.
    U.scheduledPlaceAdd=button(f,tr('Enter player'),284,-331,160,function()local e=selected();if e then U.OpenPlannerPlace(e.id)end end)
    U.scheduledPlaceRemove=button(f,tr('Remove'),454,-331,110,function()local e=selected();if not e then return end
        if U.scheduledPlace then local place=U.scheduledPlace;U.scheduledPlace=nil;message(S.PlaceRemove(e.id,place))
        elseif U.scheduledParticipant then message(S.TakeBackInvite(e.id,U.scheduledParticipant))end end)
    U.scheduledPlaceRelease=button(f,tr('Release reserved'),574,-331,258,function()local e=selected();if e then U.ReleaseReservedPlaces(e.id)end end)
    U.scheduledConfirm=button(f,tr('Confirm participant'),284,-371,174,function()decision('CONFIRMED')end,'primary')
    U.scheduledWaitlist=button(f,tr('Waitlist'),468,-371,174,function()decision('WAITLIST')end)
    U.scheduledDecline=button(f,tr('Decline'),652,-371,180,function()decision('DECLINED')end,'danger')
    local hint=label(f,tr('Local reminders run only while WoW and the addon are running.'),284,-411,548);hint:SetHeight(30);U.scheduledReminderHint=hint;hint:Hide()
    U.scheduledEdit=button(f,tr('Edit'),284,-450,174,function()U.OpenScheduledEditor(selected())end)
    U.scheduledPublish=button(f,tr('Publish'),468,-450,174,function()local e=selected();if e then message(S.Publish(e.id))end end,'primary')
    U.scheduledCancel=button(f,tr('Cancel event'),468,-450,174,function()local e=selected();if e then message(S.Cancel(e.id,e.revision))end end,'danger')
    U.scheduledRepeat=button(f,tr('Repeat weekly'),652,-450,180,function()U.OpenScheduledRecurrence(selected())end)
    U.scheduledRecreate=button(f,tr('Create again'),468,-450,174,function()local e=selected();if e then U.RecreateActivity('EVENT:'..e.ownerKey..':'..e.id)end end,'primary')
    U.scheduledCalendar=button(f,'',674,-411,158,function()
        local e=selected();local G=Z.GuildCalendarPublish
        if e and G then local ok,why=G.Click(e);if why then U.Message(tr(why))end;U.RefreshScheduledGroups()end
    end);U.scheduledCalendar:Hide()
    if U.scheduledDelete.HookScript then
        U.scheduledDelete:HookScript('OnEnter',function(self)
            if self.zenialReason and GameTooltip then GameTooltip:SetOwner(self,'ANCHOR_TOP');GameTooltip:AddLine(tr(self.zenialReason),1,0.9,0.7,true);GameTooltip:Show()end
        end)
        U.scheduledDelete:HookScript('OnLeave',function()if GameTooltip then GameTooltip:Hide()end end)
    end
    if U.scheduledCalendar.HookScript then
        U.scheduledCalendar:HookScript('OnEnter',function(self)
            if self.zenialReason and GameTooltip then GameTooltip:SetOwner(self,'ANCHOR_TOP');GameTooltip:AddLine(tr(self.zenialReason),1,0.9,0.7,true);GameTooltip:Show()end
        end)
        U.scheduledCalendar:HookScript('OnLeave',function()if GameTooltip then GameTooltip:Hide()end end)
    end
    U.scheduledConfirmHint=label(f,tr('Confirming records attendance only. It does not invite anyone to your group.'),284,-411,548,'GameFontHighlightSmall');U.scheduledConfirmHint:SetHeight(30);U.scheduledConfirmHint:SetWordWrap(true);U.scheduledConfirmHint:Hide()
    U.scheduledEditor=H.panel(U.frame);local form=U.scheduledEditor;form:ClearAllPoints();form:SetPoint('CENTER',U.frame,'CENTER',0,0);form:SetSize(650,510)
    U.scheduledFormTitle=label(form,tr('Scheduled event'),16,-16,618,'GameFontNormalLarge')
    U.scheduledActivity=edit(form,'Activity',16,-58,618,64)
    U.scheduledDate=edit(form,'Date and time: YYYY-MM-DD HH:MM',16,-116,300,32)
    U.scheduledClock=selector(form,'Input timezone',338,-116,280,{'LOCAL','UTC'},nil,function(v)return tr(v=='LOCAL'and'Client local time'or'UTC')end)
    U.scheduledDuration=edit(form,'Duration (minutes)',16,-176,180,3);U.scheduledOrganizerRole=selector(form,'Organizer role',216,-176,402,{'NONE','TANK','HEALER','DAMAGER'})
    U.scheduledSlots={};for i,role in ipairs({'TANK','HEALER','DAMAGER'})do U.scheduledSlots[role]=edit(form,Z.Locale.Role(role)..' '..tr('slots'),16+(i-1)*208,-238,194,2)end
    U.scheduledNote=edit(form,'Note',16,-300,618,96,true);U.scheduledNote:SetHeight(54)
    U.scheduledEditorNotice=label(form,'',16,-388,618);U.scheduledEditorNotice:SetHeight(62)
    U.scheduledScope=selector(form,'For',16,-420,150,{'ALL','GUILD'},function()U.scheduledScopeSig=nil;if U.scheduledCalendarCheck then U.scheduledCalendarCheck:SetChecked(U.scheduledScope:GetText()~='TEAM')end;if U.RefreshScheduledForm then U.RefreshScheduledForm()else U.RefreshScheduledScope()end end,function(v)return tr(v=='GUILD'and'Guild'or v=='TEAM'and'Team only'or'All')end)
    U.scheduledTeam=selector(form,'Team',16,-420,150,{'NONE'},function()if U.RefreshScheduledForm then U.RefreshScheduledForm()end end,function(v)local t=v~='NONE'and Z.PlannerTeams and Z.PlannerTeams.Get(v);return t and t.name or tr('No team')end)
    U.scheduledCalendarCheck=H.checkbox(form,tr('Also enter in the WoW guild calendar'),230,-437,404);U.scheduledCalendarCheck:SetChecked(true)
    U.scheduledSave=button(form,tr('Save event'),16,-464,294,U.SaveScheduledEditor,'primary')
    U.scheduledBack=button(form,tr('Back'),324,-464,140,function()U.BackActivityStep()end);U.scheduledEditorCancel=button(form,tr('Cancel'),478,-464,140,function()form:Hide()end);H.makeModal(form);form:Hide()
    U.scheduledSeries=H.panel(U.frame);local series=U.scheduledSeries;series:ClearAllPoints();series:SetPoint('CENTER',U.frame,'CENTER',0,0);series:SetSize(650,450)
    U.scheduledSeriesTitle=label(series,tr('Weekly instances: same organizer local time'),16,-16,618,'GameFontNormalLarge')
    U.scheduledSeriesRule=label(series,tr('Review the dates. Create events publishes these dates with empty participant lists.'),16,-56,618);U.scheduledSeriesRule:SetHeight(40)
    U.scheduledSeriesCount=edit(series,'Number of instances',16,-132,200,1);U.scheduledSeriesCount:SetScript('OnTextChanged',function()U.scheduledProposal=nil;if U.scheduledSeriesCreate then U.scheduledSeriesCreate:SetEnabled(false)end end)
    U.scheduledSeriesPreviewButton=button(series,tr('Preview dates'),240,-149,184,U.PreviewScheduledSeries)
    U.scheduledTemplateDelete=button(series,tr('Delete template'),434,-149,184,function()if S.DeleteTemplate(U.scheduledTemplateID)then U.scheduledProposal=nil;series:Hide();U.RefreshScheduledGroups()end end,'danger')
    U.scheduledSeriesPreview=Z.Kit.InfoBlock(list(series,16,-194,594,168))
    U.scheduledSeriesCreate=button(series,tr('Create events'),16,-400,294,function()
        local keys,why=S.GenerateAndPublish(U.scheduledTemplateID,U.scheduledProposal);if keys then U.scheduledOwner,U.scheduledID=Z.me.key,keys[1];series:Hide();U.RefreshScheduledGroups();if why then U.Message(tr(why))end else U.Message(tr(why))end
    end,'primary');U.scheduledSeriesCreate:SetEnabled(false)
    U.scheduledSeriesCancel=button(series,tr('Cancel'),324,-400,294,function()series:Hide()end);H.makeModal(series);series:Hide()
end

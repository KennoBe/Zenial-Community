-- Planner page, views "Raid night" and "Attendance": the raid night of an own event (who is there, who is missing, begin and end)
-- and the attendance of the last weeks. The raid night is read from Attendance.lua and stays on this character; the attendance also
-- shows what AttendanceShare.lua received (nights of other organizers: for officers, and the own rating of every member).
-- Besides the people, a night lists its loot (group "Loot") and exports it as text; a guild raid without an appointment (scope ADHOC)
-- is a night of its own with "No appointment". While the leader stands in a raid group the night also shows the readiness of the
-- group (RaidReady.lua: flask, food, durability, Drakefire Amulet for Onyxia) and one button "next step" that leads through
-- invite, ready check and a note to the raid chat. Nothing is sent without a click.
local Z,L,A,S,V,U=ZenialCommunity,ZenialCommunity.Logic,ZenialCommunity.Adapter,ZenialCommunity.ScheduledGroups,ZenialCommunity.Attendance,ZenialCommunity.UI
local K,T,ST=Z.Kit,Z.Theme,Z.ScheduleTime
local H
local ROLE_ORDER={TANK=1,HEALER=2,DAMAGER=3}
local ROLES={'TANK','HEALER','DAMAGER'}
local STATUS={PRESENT='Present',LATE='Late',LEFT='Left early',LATE_LEFT='Late, left early',ABSENT='Missing',EXCUSED='Excused',DECLINED='Declined'}
local function tr(v)return Z.T(v)end
local function role(value)return value and Z.Locale.Role(value)or nil end
local function coloredName(name,classFile)
    if U.ColoredName then return U.ColoredName(name,classFile)end
    return K.Paint('text',name)
end
-- Local time, short.
local function shortDate(at)
    local c=ST.Local(at)or ST.UTC(at);if not c then return tr('Unknown')end
    if Z.Locale.isGerman then return string.format('%02d.%02d.%04d %02d:%02d',c.day,c.month,c.year,c.hour,c.min)end
    return string.format('%04d-%02d-%02d %02d:%02d',c.year,c.month,c.day,c.hour,c.min)
end
local function span(seconds)
    seconds=math.max(0,seconds);local h,m=math.floor(seconds/3600),math.floor(seconds%3600/60)
    if h>0 then return Z.T('%d h %02d min',h,m)end
    return Z.T('%d min',math.max(1,m))
end
local function activityName(activity)return U.ActivityName and U.ActivityName(activity)or activity end

-- ---------------------------------------------------------------------------------------------
-- Raid night
-- ---------------------------------------------------------------------------------------------
-- The shown night: a saved one, or the plan of an own event that has not begun.
local function model()
    local id=U.raidNightID;if not id then return nil end
    local night=V.Get(id);local e=S.GetOwned(id)
    if night then return night,e,night.finish and'END'or'RUN'end
    if e and e.ownerKey==Z.me.key then return V.Preview(e),e,'PRE'end
end
local function optionLabel(id)
    local night=V.Get(id);local e=S.GetOwned(id)
    if night then return activityName(night.activity)..' · '..shortDate(night.startsAt)..(V.IsAdhoc(night)and' · '..tr('No appointment')or'')end
    if e then return activityName(e.activity)..' · '..shortDate(e.startsAt)end
    return tostring(id)
end
-- Running night, then the events of the next day, then the saved nights (newest first).
local function choices()
    local ids,seen={},{}
    local running=V.Running();if running then ids[1]=running.eventID;seen[running.eventID]=true end
    for _,e in ipairs(V.Upcoming(A.Now()))do if not seen[e.id]then ids[#ids+1]=e.id;seen[e.id]=true end end
    for _,n in ipairs(V.List())do if not seen[n.eventID]then ids[#ids+1]=n.eventID;seen[n.eventID]=true end end
    return ids
end
local function planned(p)return p.plan=='CONFIRMED'or p.plan=='RESERVED'end
local function sortPeople(list)
    table.sort(list,function(a,b)
        local ra,rb=ROLE_ORDER[a.p.role]or 9,ROLE_ORDER[b.p.role]or 9
        if ra~=rb then return ra<rb end
        local x,y=string.lower(a.p.name),string.lower(b.p.name)
        if x~=y then return x<y end
        return a.key<b.key
    end)
end
-- Only what the heading of the group does not say already: before the raid the state of the plan, then late, left early, excused.
local function statusText(night,p,mode)
    local code,late=V.Rate(night,p);local parts={}
    if mode=='PRE'then if planned(p)then parts[1]=S.StateLabel(p.plan)end
    elseif mode=='RUN'then if p.first and late then parts[1]=tr('Late')end
    elseif code and code~='PRESENT'and code~='ABSENT'and code~='DECLINED'then parts[1]=tr(STATUS[code])end
    if p.set then parts[#parts+1]=tr('corrected')end
    return parts
end
-- Name of an item in the colour of its quality (plain while the quality is unknown).
local function itemText(id,quality)
    local name=V.ItemName(id)or Z.T('Item %d',id)
    local c=quality and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[quality]
    if c and type(c.hex)=='string'then return c.hex..name..'|r',name end
    return name,name
end
-- The sixth group: the loot of the night (blue and epic), oldest first. The tooltip of a row is the one of the item.
local function lootRows(night)
    local list=V.LootList(night);if#list==0 then return{}end
    local head=tr('Loot')..' · '..#list
    local items={{text=head,flat=true,textInset=0,height=24,display=K.Paint('gold',head)}}
    for _,e in ipairs(list)do
        local shown,name=itemText(e.item,e.quality)
        local who,class=V.PersonName(night,e.who),nil
        for key,p in pairs(night.people)do if V.NameKey(key)==e.who then class=p.classFile end end
        local boss=V.LootBossName(night,e.boss)
        local qty=e.n>1 and' x'..e.n or''
        local tail=boss and' · '..boss or''
        items[#items+1]={text=name..qty..' · '..who..tail,height=26,itemID=e.item,
            display=shown..qty..K.Paint('dim',' · ')..coloredName(who,class)..(tail~=''and K.Paint('dim',tail)or'')}
    end
    return items
end
-- ---------------------------------------------------------------------------------------------
-- Readiness (only while the leader is in a raid group)
-- ---------------------------------------------------------------------------------------------
local ONYXIA="Onyxia's Lair"
local READY_CHECK_AGE=600
local INVITE_PAUSE=300
-- Exact: the catalogue activity of the night (an unplanned night takes it from the instance ID 249).
local function needsAmulet(night)return night.activity==ONYXIA end
local function readyShown(mode)
    local R=Z.RaidReady
    return(mode=='PRE'or mode=='RUN')and R~=nil and R.InRaid()==true
end
local function readyLine(summary,withAmulet)
    local parts={}
    if summary.checked>0 then
        parts[#parts+1]=tr('Flasks')..' '..summary.flask..'/'..summary.flaskChecked
        parts[#parts+1]=tr('Food')..' '..summary.food..'/'..summary.foodChecked
    else parts[#parts+1]=tr('Not checked yet')end
    if summary.unknown>0 then parts[#parts+1]=tr('Unknown')..' '..summary.unknown end
    return table.concat(parts,' · ')
end
-- Group "Readiness": heading with the count, then a row for everybody who lacks something.
local function readyRows(night,mode)
    if not readyShown(mode)then return{}end
    local R=Z.RaidReady;local withAmulet=needsAmulet(night)
    local s=R.Summary(withAmulet)
    local head=tr('Readiness')..' · '..(s.lackingCount>0 and s.lackingCount or s.checked>0 and tr('All ready')or tr('Not checked yet'))
    local items={{text=head,flat=true,textInset=0,height=24,display=K.Paint('gold',head)}}
    for _,row in ipairs(s.lacking)do
        local parts={}
        if row.noFlask then parts[#parts+1]=tr('No flask')end
        if row.noFood then parts[#parts+1]=tr('No food')end
        if row.lowDurability then parts[#parts+1]=Z.T('Durability %d%%',row.lowDurability)end
        if row.noAmulet then parts[#parts+1]=tr('No Drakefire Amulet')end
        local line=table.concat(parts,' · ')
        local text=row.name..' · '..line
        local shown=coloredName(row.name,row.classFile)..K.Paint('dim',' · '..line)
        if row.unknown then text=text..' · '..tr('Durability unknown');shown=shown..K.Paint('dim',' · '..tr('Durability unknown'))end
        items[#items+1]={text=text,height=26,display=shown}
    end
    return items
end
-- The people of the shown night in the five groups; each group is a heading and its rows.
local function buildRows(night,mode)
    local groups={MISSING={},HERE={},SUBS={},NOPLAN={},DECLINED={}}
    for key,p in pairs(night.people)do
        local group
        local code=p.set and V.Rate(night,p) -- a corrected person stands where the correction puts him
        if code then group=V.IsPresent(code)and'HERE'or code=='ABSENT'and'MISSING'or'DECLINED'
        elseif p.lead or p.first and(V.IsAdhoc(night)or planned(p)or p.plan=='DECLINED'or p.plan=='WITHDRAWN')then group='HERE'
        elseif planned(p)then group='MISSING'
        elseif p.plan=='WAITLIST'then group='SUBS'
        elseif p.plan==nil then group='NOPLAN'
        else group='DECLINED' end
        local list=groups[group];list[#list+1]={key=key,p=p}
    end
    local order={{'MISSING',mode=='PRE'and'Planned'or'Missing'},{'HERE','Here'},{'SUBS','Substitutes and waitlist'},{'NOPLAN','Without sign-up'},{'DECLINED','Declined'}}
    local items={}
    for _,spec in ipairs(order)do
        local list=groups[spec[1]]
        if#list>0 then
            sortPeople(list)
            local head=tr(spec[2])..' · '..#list
            items[#items+1]={text=head,flat=true,textInset=0,height=24,display=K.Paint('gold',head)}
            for _,row in ipairs(list)do
                local key,p=row.key,row.p
                local parts={}
                if p.role then parts[#parts+1]=role(p.role)end
                if p.guest then parts[#parts+1]=tr('Guest')end
                for _,part in ipairs(statusText(night,p,mode))do parts[#parts+1]=part end
                if not p.first and(spec[1]=='MISSING'or spec[1]=='SUBS')and mode~='END'and Z.db.contacts[key]then parts[#parts+1]=tr(Z.IsOnline(key)and'Online'or'Offline')end
                local line=table.concat(parts,' · ')
                local text=p.name..(line~=''and' · '..line or'')
                items[#items+1]={selected=key==U.raidNightPerson,text=text,height=26,
                    display=coloredName(p.name,p.classFile)..(line~=''and K.Paint('dim',' · '..line)or''),
                    click=function()U.raidNightPerson=key;U.RefreshRaidNight()end}
            end
        end
    end
    for _,item in ipairs(lootRows(night))do items[#items+1]=item end
    for _,item in ipairs(readyRows(night,mode))do items[#items+1]=item end
    return items
end
-- "Tank 1/2 · Healer 2/2 · Damage 3/5": there / planned for each role.
local function roleLine(night)
    local here,plan={TANK=0,HEALER=0,DAMAGER=0},{TANK=0,HEALER=0,DAMAGER=0}
    for _,p in pairs(night.people)do
        local r=p.role
        if r and plan[r]then
            if planned(p)or p.lead then plan[r]=plan[r]+1 end
            if p.first and not(p.plan=='DECLINED'or p.plan=='WITHDRAWN')then here[r]=here[r]+1 end
        end
    end
    local out={};for _,r in ipairs(ROLES)do out[#out+1]=role(r)..' '..here[r]..'/'..plan[r]end
    return tr('Here/planned')..': '..table.concat(out,' · ')
end
local function headerText(night,e,mode)
    local lines={}
    local now=A.Now();local state
    if mode=='PRE'then state=now<night.startsAt and Z.T('Starts in %s',span(night.startsAt-now))or tr('Not begun')
    elseif mode=='RUN'then state=Z.T('Running since %s',shortDate(night.begin))
    else state=Z.T('Ended after %s',span(night.finish-night.begin))end
    if V.IsAdhoc(night)then state=tr('No appointment')..' · '..state end
    lines[1]=K.Paint('text',state)
    lines[2]=K.Paint('textSoft',roleLine(night))
    if mode~='PRE'then lines[3]=K.Paint('textSoft',Z.T('Bosses defeated: %d',#night.kills))end
    if readyShown(mode)then lines[#lines+1]=K.Paint('textSoft',tr('Readiness')..': '..readyLine(Z.RaidReady.Summary(needsAmulet(night)),needsAmulet(night)))end
    return table.concat(lines,'\n')
end
local function bossTip(self)
    local night=model();if not night or#night.kills==0 or not GameTooltip then return end
    GameTooltip:SetOwner(self,'ANCHOR_BOTTOM')
    for _,kill in ipairs(night.kills)do GameTooltip:AddLine(V.BossName(kill),1,0.9,0.7)end
    GameTooltip:Show()
end
local function correctionOptions()return{'NONE','PRESENT','LATE','LEFT','ABSENT','EXCUSED'}end
local function correctionLabel(value)
    if value=='NONE'then return tr('Computed')end
    return tr(STATUS[value]or'Unknown')
end
-- Confirmed people of the plan who are not in the group yet (the leader himself does not count).
local function missingConfirmed(night)
    local here={};for key in pairs(A.GroupMembers())do here[V.NameKey(key)]=true end
    local n=0
    for key,p in pairs(night.people)do
        if planned(p)and not p.lead and key~=Z.me.key and not here[V.NameKey(key)]then n=n+1 end
    end
    return n
end
local function readyChecked()
    local R=Z.RaidReady;local at=R.ReadyAt();if not at then return false end
    local now=A.Now();return at>=(R.RaidSince()or 0)and now-at<=READY_CHECK_AGE
end
-- The next thing the leader can do: 'INVITE', 'CHECK', 'CHAT' (with the summary) or 'READY'; nil when there is nothing to offer.
function U.RaidNightStep(night,e,mode)
    if not night or mode~='PRE'and mode~='RUN'then return nil end
    if e and e.ownerKey~=Z.me.key then return nil end
    U.raidNightInvitedAt=U.raidNightInvitedAt or{}
    local invited=U.raidNightInvitedAt[night.eventID]
    if e and e.status=='OPEN'and missingConfirmed(night)>0 and not(invited and A.Clock()-invited<INVITE_PAUSE)then return'INVITE'end
    local R=Z.RaidReady
    if not R or not R.InRaid()then return nil end
    if R.CanReadyCheck()and not readyChecked()then return'CHECK'end
    local s=R.Summary(needsAmulet(night))
    if s.lackingCount>0 then return'CHAT',s end
    return'READY'
end
local STEP_LABEL={INVITE='Invite confirmed',CHECK='Ready check',CHAT='Missing items to raid chat',READY='All ready'}
local function nextStep()
    local night,e,mode=model();if not night then return end
    local step,s=U.RaidNightStep(night,e,mode)
    local R=Z.RaidReady
    if step=='INVITE'then
        U.raidNightInvitedAt[night.eventID]=A.Clock()
        if U.InviteRaidNight then U.InviteRaidNight(night.eventID)end
    elseif step=='CHECK'then
        if type(DoReadyCheck)=='function'and pcall(DoReadyCheck)then R.OnReadyCheck()else U.Message(tr('The ready check could not be started.'))end
    elseif step=='CHAT'then
        if R.SendChat(R.ChatLines(s))>0 then U.Message(tr('Sent to the raid chat.'))end
    end
    U.RefreshRaidNight()
end
function U.RefreshRaidNight()
    if not U.raidNightFrame then return end
    local usable=V.store~=nil
    local ids=usable and choices()or{}
    -- Without a choice of the player the running night, then the next event, then the newest night is shown.
    local valid=false;for _,id in ipairs(ids)do if id==U.raidNightID then valid=true end end
    if not valid then U.raidNightChosen=false end
    if not U.raidNightChosen then U.raidNightID=ids[1]end
    local sig=table.concat(ids,'|')..'#'..(U.raidNightID or'')
    if U.raidNightSig~=sig then U.raidNightSig=sig;U.raidNightSelector:SetOptions(ids,U.raidNightID)end
    if U.raidNightSelector:GetText()~=(U.raidNightID or'')then U.raidNightSelector:SetText(U.raidNightID or'')end
    local night,e,mode=model()
    if U.raidNightPerson and(not night or not night.people[U.raidNightPerson])then U.raidNightPerson=nil end
    local items={}
    if night then
        if readyShown(mode)then Z.RaidReady.Demand()end
        items=buildRows(night,mode)
        U.raidNightHeader:SetText(headerText(night,e,mode))
    else U.raidNightHeader:SetText('')end
    U.SetEmptyHint(U.raidNightList,usable and(night and'Nobody planned yet.'or'No event in the next 24 hours.')or'Attendance data is unavailable. Data was preserved.')
    H.rows(U.raidNightList,items,44)
    -- Before and during: invite and begin or end; afterwards: correct and delete.
    local open=mode=='PRE'or mode=='RUN'
    U.raidNightInvite:SetShown(open);U.raidNightToggle:SetShown(open)
    if open then
        U.raidNightToggle:SetText(tr(mode=='RUN'and'End raid'or'Begin raid'))
        U.raidNightToggle:SetEnabled(mode=='RUN'or V.CanBegin(night.eventID,true)==true)
        U.raidNightInvite:SetEnabled(e~=nil and e.status=='OPEN')
    end
    local step=night and U.RaidNightStep(night,e,mode)or nil
    U.raidNightStepButton:SetShown(step~=nil)
    if step then U.raidNightStepButton:SetText(tr(STEP_LABEL[step]));U.raidNightStepButton:SetEnabled(step~='READY')end
    U.raidNightExport:SetShown(night~=nil and mode~='PRE')
    H.showControl(U.raidNightCorrect,mode=='END')
    U.raidNightDelete:SetShown(mode=='END');U.raidNightNew:SetShown(night==nil)
    if mode=='END'then
        local p=U.raidNightPerson and night.people[U.raidNightPerson]
        U.raidNightCorrect:SetText(p and p.set or'NONE')
        U.raidNightCorrect.button:SetEnabled(p~=nil)
        U.raidNightDelete:SetEnabled(true)
    end
end
local function toggle()
    local night,e,mode=model();if not night then return end
    local id=night.eventID
    if mode=='RUN'then
        U.PlannerConfirm(tr('End the raid night now?'),'End raid',function()
            local ok,why=V.End(id);if not ok then U.Message(tr(why))end;U.RefreshRaidNight()
        end)
        return
    end
    local ok,why=V.Begin(id,'MANUAL')
    if not ok then U.Message(tr(why))else U.raidNightChosen=true;U.raidNightID=id end
    U.RefreshRaidNight()
end
function U.CreateRaidNight(page,helpers)
    H=helpers;local label,button,list,selector=H.label,H.button,H.list,H.selector
    local f=CreateFrame('Frame',nil,page);U.raidNightFrame=f;f:SetPoint('TOPLEFT',0,-(K.TabMetrics.rowHeight+K.TabMetrics.contentGap));f:SetSize(856,414)
    U.raidNightChosen=false
    U.raidNightSelector=selector(f,'Raid night',0,0,330,{},function(value)
        U.raidNightID=value~=''and value or nil;U.raidNightChosen=true;U.raidNightPerson=nil;U.RefreshRaidNight()
    end,optionLabel)
    U.raidNightHeader=label(f,'',350,0,482,'GameFontHighlightSmall');U.raidNightHeader:SetHeight(64)
    -- The bosses of the night show as a tooltip over the header.
    local tip=CreateFrame('Frame',nil,f);U.raidNightTip=tip
    tip:SetPoint('TOPLEFT',U.raidNightHeader,'TOPLEFT');tip:SetPoint('BOTTOMRIGHT',U.raidNightHeader,'BOTTOMRIGHT')
    if tip.EnableMouse then tip:EnableMouse(true)end
    tip:SetScript('OnEnter',bossTip);tip:SetScript('OnLeave',function()if GameTooltip then GameTooltip:Hide()end end)
    U.raidNightList=list(f,0,-72,832,252)
    U.raidNightCorrect=selector(f,'Correct status',0,-332,300,correctionOptions(),function(value)
        local night=model();local key=U.raidNightPerson;if not night or not key then return end
        V.SetStatus(night.eventID,key,value~='NONE'and value or nil);U.RefreshRaidNight()
    end,correctionLabel)
    U.raidNightInvite=button(f,tr('Invite all confirmed'),0,-349,270,function()
        local night=model();if night and U.InviteRaidNight then U.InviteRaidNight(night.eventID)end
    end,'primary')
    U.raidNightToggle=button(f,tr('Begin raid'),282,-349,270,toggle)
    U.raidNightDelete=button(f,tr('Delete raid night'),312,-349,270,function()
        local night=model();if not night or not night.finish then return end
        local id=night.eventID
        U.PlannerConfirm(tr('Delete this raid night?'),'Delete',function()
            V.Delete(id);U.raidNightPerson=nil;U.raidNightChosen=false;U.RefreshRaidNight()
        end)
    end,'danger')
    -- Copyable text of the loot and the attendance (the window of the diagnostic report).
    U.raidNightExport=button(f,tr('Export'),594,-349,150,function()
        local night=model();if not night or not U.ShowTextExport then return end
        U.ShowTextExport(tr('Raid night export'),V.ExportText(night,function(code)return tr(STATUS[code]or'Unknown')end))
    end)
    U.raidNightStepButton=button(f,tr('Ready check'),0,-383,270,nextStep)
    U.raidNightNew=button(f,tr('New event'),700,-349,132,function()
        U.scheduledScopeHint=nil;U.OpenActivityCreator();U.creatorWhen:SetText('PLANNED');U.ConfigureActivityCreator()
    end)
    f:Hide()
end
-- Every few seconds, only while the raid night is on screen.
function U.TickRaidNight(clock)
    if not U.raidNightFrame or not U.frame or not U.frame:IsShown()or U.page~=16 or U.plannerView~='raidnight'then return end
    if clock<(U.raidNightNext or 0)then return end
    U.raidNightNext=clock+5
    U.RefreshRaidNight()
end

-- ---------------------------------------------------------------------------------------------
-- Attendance
-- ---------------------------------------------------------------------------------------------
local function filterLabel(value)
    if value=='MINE'then return tr('My attendance')end
    if value=='ALL'then return tr('All')end
    if value=='GUILD'then return tr('Guild')end
    local team=Z.PlannerTeams and Z.PlannerTeams.Get(value)
    if team then return team.name end
    for _,t in ipairs(V.Teams())do if t.id==value then return t.name end end
    return tr('Team')
end
-- Until the player chooses: everybody when he has nights to show (own or received ones), otherwise his own attendance.
local function defaultFilter()return#V.Overview('ALL',V.OVERVIEW_WEEKS)>0 and'ALL'or'MINE'end
-- The nights organizers told the player about himself, and how often he was there.
local function refreshMine()
    local AS=Z.AttendanceShare
    local list=AS and AS.Mine and AS.Mine(A.Now()-V.OVERVIEW_WEEKS*7*86400)or{}
    local items,here={},0
    for _,r in ipairs(list)do
        if V.IsPresent(r.code)then here=here+1 end
        local text=shortDate(r.startsAt)..' · '..activityName(r.activity)..' · '..r.organizer..'\n'..tr(STATUS[r.code])
        items[#items+1]={text=text,height=44,display=K.Lines(text)}
    end
    U.SetEmptyHint(U.attendanceList,'No raid nights in the last weeks.')
    H.rows(U.attendanceList,items,44)
    U.attendanceCount:SetText(#list>0 and tr('Here')..': '..Z.T('%d of %d',here,#list)or'')
    U.attendanceTitle:Hide();U.attendanceNights:Hide()
end
function U.RefreshAttendance()
    if not U.attendanceFrame then return end
    local usable=V.store~=nil
    local options={'MINE','ALL','GUILD'}
    if usable then for _,t in ipairs(V.Teams())do options[#options+1]=t.id end end
    local sig=table.concat(options,'|')
    local current=U.attendanceFilter:GetText()
    if not U.attendanceChosen or current==''then current=defaultFilter()end
    local valid=false;for _,o in ipairs(options)do if o==current then valid=true end end
    if not valid then current='ALL' end
    if U.attendanceSig~=sig then U.attendanceSig=sig;U.attendanceFilter:SetOptions(options,current)end
    if U.attendanceFilter:GetText()~=current then U.attendanceFilter:SetText(current)end
    if current=='MINE'then refreshMine();return end
    U.attendanceTitle:Show();U.attendanceNights:Show()
    local rows=usable and V.Overview(current,V.OVERVIEW_WEEKS)or{}
    U.attendanceWho=U.attendanceWho and(function()for _,r in ipairs(rows)do if V.NameKey(r.key)==U.attendanceWho then return U.attendanceWho end end end)()or nil
    local items={}
    for _,r in ipairs(rows)do
        local who=V.NameKey(r.key)
        local percent=r.rate and r.rate..' %'or'–'
        local parts={Z.T('%d of %d',r.present,r.nights),percent}
        if r.late>0 then parts[#parts+1]=tr('Late')..': '..r.late end
        if r.absent>0 then parts[#parts+1]=tr('Missing')..': '..r.absent end
        if r.declined>0 then parts[#parts+1]=tr('Declined')..': '..r.declined end
        local line=table.concat(parts,' · ')
        items[#items+1]={selected=who==U.attendanceWho,text=r.name..'\n'..line,height=44,display=coloredName(r.name,r.classFile)..'\n'..K.Paint('dim',line),
            click=function()U.attendanceWho=who;U.RefreshAttendance()end}
    end
    U.SetEmptyHint(U.attendanceList,usable and'No raid nights in the last weeks.'or'Attendance data is unavailable. Data was preserved.')
    H.rows(U.attendanceList,items,44)
    U.attendanceCount:SetText(Z.T('Last %d weeks',V.OVERVIEW_WEEKS))
    local nights={}
    local title=tr('Choose a person.')
    if U.attendanceWho then
        for _,r in ipairs(rows)do if V.NameKey(r.key)==U.attendanceWho then title=Z.T('%s · last nights',r.name)end end
        for _,row in ipairs(V.PersonNights(U.attendanceWho,current,V.OVERVIEW_WEEKS,A.Now(),12))do
            local text=shortDate(row.night.startsAt)..' · '..activityName(row.night.activity)..(row.night.organizer and' · '..row.night.organizer or'')..'\n'..tr(STATUS[row.code])
            nights[#nights+1]={text=text,height=44,display=K.Lines(text)}
        end
    end
    U.attendanceTitle:SetText(title)
    U.SetEmptyHint(U.attendanceNights,U.attendanceWho and nil or'Choose a person.')
    H.rows(U.attendanceNights,nights,44)
end
function U.CreateAttendance(page,helpers)
    H=helpers;local label,list,selector=H.label,H.list,H.selector
    local f=CreateFrame('Frame',nil,page);U.attendanceFrame=f;f:SetPoint('TOPLEFT',0,-(K.TabMetrics.rowHeight+K.TabMetrics.contentGap));f:SetSize(856,414)
    U.attendanceFilter=selector(f,'Filter',0,0,300,{'MINE','ALL','GUILD'},function()U.attendanceChosen=true;U.attendanceWho=nil;U.RefreshAttendance()end,filterLabel)
    U.attendanceFilter:SetText('ALL')
    U.attendanceCount=label(f,'',320,-18,300,'GameFontNormal')
    U.attendanceList=list(f,0,-52,540,340)
    U.attendanceTitle=label(f,'',560,-52,272,'GameFontNormal');U.attendanceTitle:SetHeight(18)
    U.attendanceNights=list(f,560,-76,272,316)
    f:Hide()
end

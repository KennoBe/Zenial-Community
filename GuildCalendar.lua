-- WoW guild calendar inside the add-on (C_Calendar): details of a guild appointment with its participants, own answer,
-- create, edit and delete. No UI here (GuildCalendarUI.lua draws it). Rules, taken from Blizzard's own calendar frame:
--  * An appointment is opened with OpenEvent(offset, day, index) and answers asynchronously: its data is read only after
--    CALENDAR_OPEN_EVENT, the invite list again on CALENDAR_UPDATE_INVITE_LIST / CALENDAR_UPDATE_EVENT.
--  * OpenEvent and the Create* functions replace the event the player has open, so nothing is opened or created while
--    the Blizzard calendar window is shown. The entry to open is looked up again in the loaded list right before.
--  * A write ("answered", "created", ...) counts only after the game confirmed it: the own status read back from the
--    open event, or the calendar list (CALENDAR_UPDATE_EVENT_LIST) showing / no longer showing the entry. Errors
--    (CALENDAR_UPDATE_ERROR*) are taken only while an own action is pending.
local Z=ZenialCommunity
local L,A,T=Z.Logic,Z.Adapter,Z.ScheduleTime
local P=Z.GuildCalendarPublish
local GC={};Z.GuildCalendar=GC
local OPEN_TIMEOUT,ACTION_TIMEOUT,MAX_TITLE,MAX_DESC,MAX_INVITES,MAX_SHOWN_DESC=10,12,31,255,200,700
local TYPES={GUILD_EVENT=true,GUILD_ANNOUNCEMENT=true}
local REQUIRED={'GetMonthInfo','GetNumDayEvents','GetDayEvent','OpenEvent','CloseEvent','GetEventInfo','GetNumInvites','EventGetInvite'}
local WRITE={'AddEvent','UpdateEvent','EventSetTitle','EventSetDescription','EventSetDate','EventSetTime','EventSetType'}
local ERROR_EVENTS={'CALENDAR_UPDATE_ERROR','CALENDAR_UPDATE_ERROR_WITH_COUNT','CALENDAR_UPDATE_ERROR_WITH_PLAYER_NAME'}
local WATCHED={'CALENDAR_UPDATE_EVENT_LIST','CALENDAR_OPEN_EVENT','CALENDAR_UPDATE_EVENT','CALENDAR_UPDATE_INVITE_LIST','CALENDAR_ACTION_PENDING','CALENDAR_NEW_EVENT','CALENDAR_CLOSE_EVENT'}
-- Enum values of the client (API documentation); used only when Enum is missing.
local STATUS_VALUE={Invited=0,Available=1,Declined=2,Confirmed=3,Out=4,Standby=5,Signedup=6,NotSignedup=7,Tentative=8}
local TYPE_VALUE={RAID=0,DUNGEON=1,PVP=2,MEETING=3,OTHER=4}
local TYPE_ENUM={RAID='Raid',DUNGEON='Dungeon',PVP='PvP',MEETING='Meeting',OTHER='Other'}
GC.TYPE_ORDER={'RAID','DUNGEON','PVP','MEETING','OTHER'}
local GROUP_OF={Available='YES',Confirmed='YES',Signedup='YES',Standby='YES',Tentative='TENTATIVE',Declined='NO',Out='NO',Invited='INVITED',NotSignedup='INVITED'}
GC.GROUP_ORDER={'YES','TENTATIVE','INVITED','NO'}
local MSG={
    window='The calendar window is open. Close it first.',
    loading='The calendar is loading. Try again in a moment.',
    busy='The calendar is busy. Try again in a moment.',
    missing='The calendar is not available.',
    lost='The entry was not found in the calendar list. Check the calendar.',
    cant='The calendar did not accept this.',
    timeout='The calendar did not answer. Try again.',
    other='The calendar opened a different entry. Try again.',
    unconfirmed='Not confirmed. Check the calendar.',
    failed='The calendar reported an error.',
    noright='The calendar does not allow you to create guild appointments.',
    locked='This appointment is locked.',
    over='This appointment has passed.',
}
GC.MSG=MSG
GC.listLoaded=false;GC.revision=0
GC.view=nil;GC.pending=nil;GC.notice=nil;GC.finished=nil

-- Calendar access ----------------------------------------------------------------------------------------------------
local function has(name)return type(C_Calendar)=='table'and type(C_Calendar[name])=='function'end
local function read(name,...)if not has(name)then return nil end;return A.Call(C_Calendar[name],...)end
local function call(name,...)if not has(name)then return false end;return(pcall(C_Calendar[name],...))end
local function enum(group,name,fallback)
    local e=type(Enum)=='table'and Enum[group];local v=type(e)=='table'and e[name]
    return type(v)=='number'and v or fallback
end
local function status(name)return enum('CalendarStatus',name,STATUS_VALUE[name])end
local function statusName(value)for name in pairs(STATUS_VALUE)do if status(name)==value then return name end end end
local function clean(text)return P.Clean(text)end
-- Free text of the calendar for display: line breaks stay, control characters go, "|" cannot start a colour code.
local function body(text)
    if type(text)~='string'or not A.Safe(text)then return''end
    text=text:gsub('\r\n?','\n'):gsub('[%z\1-\9\11-\31\127]',' '):gsub('|','||'):gsub('[ \t]+',' '):gsub('\n%s*\n%s*\n+','\n\n'):gsub('^%s+',''):gsub('%s+$','')
    if#text>MAX_SHOWN_DESC then text=P.Cut(text,MAX_SHOWN_DESC)..'…'end
    return text
end
local function ownName()
    local name=A.Call(UnitName,'player')or Z.me and Z.me.target
    return type(name)=='string'and name:match('^[^-]+'):lower()or nil
end
local function civil(t)
    if not(A.PublicTable(t)and t.year and t.month and t.monthDay and t.hour and t.minute)then return nil end
    return{year=t.year,month=t.month,day=t.monthDay,hour=t.hour,min=t.minute}
end
local function ymd(c)return c.year*10000+c.month*100+c.day end
local function sameStart(t,c)return A.PublicTable(t)and t.year==c.year and t.month==c.month and t.monthDay==c.day and t.hour==c.hour and t.minute==c.min end
local function guildName()
    if type(IsInGuild)=='function'and not A.Call(IsInGuild)then return nil end
    local name=A.Call(GetGuildInfo,'player');return type(name)=='string'and name~=''and name or nil
end

-- Availability -------------------------------------------------------------------------------------------------------
function GC.Available()
    if not P or not T or not guildName()then return false end
    for _,name in ipairs(REQUIRED)do if not has(name)then return false end end
    return true
end
function GC.WindowOpen()
    return type(CalendarFrame)=='table'and CalendarFrame.IsShown~=nil and A.Call(CalendarFrame.IsShown,CalendarFrame)==true
end
function GC.Busy()return GC.pending~=nil or has('IsActionPending')and read('IsActionPending')==true end
local function changed()
    GC.revision=GC.revision+1
    if GC.onChange then GC.onChange()end
end
local function notice(text,kind)GC.notice=text and{text=text,kind=kind or'ok'}or nil end
function GC.ClearNotice()if GC.notice then GC.notice=nil end end

-- Times (the calendar works in realm time) ---------------------------------------------------------------------------
-- Server timestamp of a realm civil time; the exact inverse of GuildCalendarPublish.RealmCivil.
function GC.StartsAt(c)
    local y,m,d,h,mi=P.RealmNow();if not y or not c then return nil end
    local base=T.Epoch({year=y,month=m,day=d,hour=h,min=mi,sec=0});local now=A.Now();local at=T.Epoch({year=c.year,month=c.month,day=c.day,hour=c.hour,min=c.min,sec=0})
    if not base or now==0 or not at then return nil end
    return at-math.floor((base-now)/900+0.5)*900
end
function GC.Civil(startsAt)return P.RealmCivil(startsAt)end
local function today()
    local y,m,d=P.RealmNow();if y then return{year=y,month=m,day=d}end
end
local function dayLimits()
    local lo,hi=read('GetMinDate'),read('GetMaxCreateDate')
    local function pack(t)if A.PublicTable(t)and t.year and t.month and(t.monthDay or t.day)then return{year=t.year,month=t.month,day=t.monthDay or t.day}end end
    return pack(lo),pack(hi)
end

-- Finding an entry in the loaded list --------------------------------------------------------------------------------
-- Looks through the day of the reference only. With an eventID only that ID counts; otherwise title + start time.
local function locate(ref)
    local shown=read('GetMonthInfo',0)
    if not(A.PublicTable(shown)and shown.year and shown.month)then return nil,'unreadable'end
    local offset=ref.year*12+ref.month-(shown.year*12+shown.month)
    local count=tonumber(read('GetNumDayEvents',offset,ref.day))or 0
    for index=1,math.min(count,30)do
        local ev=read('GetDayEvent',offset,ref.day,index)
        if A.PublicTable(ev)and TYPES[ev.calendarType]and ev.sequenceType~='ONGOING'and ev.sequenceType~='END'then
            local hit
            if ref.eventID~=nil and ev.eventID~=nil then hit=ev.eventID==ref.eventID
            else hit=clean(ev.title)==ref.title and sameStart(ev.startTime,ref)end
            if hit then return{offset=offset,day=ref.day,index=index,ev=ev}end
        end
    end
end
local function mine(ev)
    if ev.modStatus=='CREATOR'then return true end
    if type(ev.invitedBy)=='string'and ev.invitedBy~=''then return ev.invitedBy:match('^[^-]+'):lower()==ownName()end
    return false
end
-- How many own entries of the day have this title and start (to see that one was added).
local function countOwn(exp)
    local shown=read('GetMonthInfo',0)
    if not(A.PublicTable(shown)and shown.year and shown.month)then return nil end
    local offset=exp.year*12+exp.month-(shown.year*12+shown.month)
    local count,total=tonumber(read('GetNumDayEvents',offset,exp.day))or 0,0
    for index=1,math.min(count,30)do
        local ev=read('GetDayEvent',offset,exp.day,index)
        if A.PublicTable(ev)and TYPES[ev.calendarType]and mine(ev)and clean(ev.title)==exp.title and sameStart(ev.startTime,exp)then total=total+1 end
    end
    return total
end

-- Reference of a calendar row (kept by GuildUI for every WoW appointment).
function GC.MakeRef(ev)
    local t=ev.startTime;local title=clean(ev.title)
    if not(A.PublicTable(t)and title~='')then return nil end
    return{eventID=ev.eventID,title=title,year=t.year,month=t.month,day=t.monthDay,hour=t.hour,min=t.minute,calendarType=ev.calendarType}
end

-- Reading the open event ---------------------------------------------------------------------------------------------
local function readInvites(model)
    local invites,counts={},{YES=0,TENTATIVE=0,NO=0,INVITED=0}
    local n=tonumber(read('GetNumInvites'))or 0
    for i=1,math.min(n,MAX_INVITES)do
        local inv=read('EventGetInvite',i)
        if A.PublicTable(inv)and type(inv.name)=='string'then
            local name=statusName(inv.inviteStatus);local group=name and GROUP_OF[name]or'INVITED'
            counts[group]=counts[group]+1
            invites[#invites+1]={name=clean(inv.name),level=tonumber(inv.level),classFile=type(inv.classFilename)=='string'and inv.classFilename~=''and inv.classFilename or nil,
                status=name,group=group,mine=inv.inviteIsMine==true,moderator=inv.modStatus=='CREATOR'or inv.modStatus=='MODERATOR'}
        end
    end
    local rank={};for i,g in ipairs(GC.GROUP_ORDER)do rank[g]=i end
    table.sort(invites,function(a,b)
        if a.group~=b.group then return rank[a.group]<rank[b.group]end
        return a.name:lower()<b.name:lower()
    end)
    model.invites,model.counts,model.inviteTotal=invites,counts,n
end
local function readModel()
    local info=read('GetEventInfo')
    if not(A.PublicTable(info)and type(info.title)=='string'and info.title~='')then return nil,'empty'end
    local c=civil(info.time);if not c then return nil,'empty'end
    local model={title=clean(info.title),description=body(info.description),rawDescription=clean(info.description),creator=clean(info.creator),
        eventType=info.eventType,calendarType=info.calendarType,community=clean(info.communityName),civil=c,startsAt=GC.StartsAt(c),
        inviteType=info.inviteType,inviteStatus=info.inviteStatus,hasPending=info.hasPendingInvite==true,locked=info.isLocked==true,
        canEdit=read('EventCanEdit')==true}
    model.announcement=info.calendarType=='GUILD_ANNOUNCEMENT'
    model.signup=info.calendarType=='GUILD_EVENT'and info.inviteType==enum('CalendarInviteType','Signup',1)
    local day=today();model.upcoming=day==nil or ymd(c)>=ymd(day)
    model.status=statusName(info.inviteStatus)
    if not model.announcement then readInvites(model)else model.invites,model.counts,model.inviteTotal={},{YES=0,TENTATIVE=0,NO=0,INVITED=0},0 end
    return model
end

-- Timer --------------------------------------------------------------------------------------------------------------
local timer
local function waiting()return GC.pending~=nil or GC.view~=nil and GC.view.status=='LOADING'end
local function arm()
    if not timer and CreateFrame then timer=CreateFrame('Frame')end
    if not timer then return end
    local acc=0
    timer:SetScript('OnUpdate',function(self,elapsed)
        acc=acc+(elapsed or 0);if acc<0.5 then return end;acc=0
        if not waiting()then self:SetScript('OnUpdate',nil);return end
        GC.Tick()
    end)
end

-- Opening ------------------------------------------------------------------------------------------------------------
local function discard()
    if GC.view then GC.view=nil;call('CloseEvent')end
end
-- ref: {eventID,title,year,month,day,hour,min}. Returns true when the request was sent (the data arrives later).
function GC.Open(ref)
    if not GC.Available()then return false,MSG.missing end
    if type(ref)~='table'or not ref.year then return false,MSG.lost end
    if GC.WindowOpen()then return false,MSG.window end
    if GC.pending then return false,MSG.busy end
    if not GC.listLoaded then call('OpenCalendar');return false,MSG.loading end
    local hit,unreadable=locate(ref)
    if unreadable then return false,MSG.loading end
    if not hit then return false,MSG.lost end
    discard();notice(nil)
    GC.view={ref=ref,status='LOADING',deadline=A.Clock()+OPEN_TIMEOUT}
    if not call('OpenEvent',hit.offset,hit.day,hit.index)then GC.view=nil;return false,MSG.cant end
    arm();changed();return true
end
-- Leaves the detail. Not while an own write is pending: its confirmation needs the open event.
function GC.Close(silent)
    if GC.pending then return false end
    if GC.view and not GC.WindowOpen()then discard()else GC.view=nil end
    if not silent then changed()end
    return true
end
local function failView(reason,key)
    if GC.view then GC.view.status='ERROR';GC.view.reason=reason;GC.view.key=key end
    changed()
end
local function refresh(first)
    local view=GC.view;if not view or view.status=='ERROR'then return end
    local model,why=readModel()
    if not model then
        if first then failView(MSG.cant,'EMPTY')else failView(MSG.lost,'GONE')end
        return
    end
    local ref=view.ref
    if first then
        if model.title~=ref.title or not sameStart({year=model.civil.year,month=model.civil.month,monthDay=model.civil.day,hour=model.civil.hour,minute=model.civil.min},ref)then
            failView(MSG.other,'OTHER');return
        end
    elseif view.model and(model.title~=view.model.title or model.civil.year~=view.model.civil.year or model.civil.month~=view.model.civil.month or model.civil.day~=view.model.civil.day or model.civil.hour~=view.model.civil.hour or model.civil.min~=view.model.civil.min)
        and not(GC.pending and GC.pending.mode=='UPDATE')then
        failView(MSG.other,'OTHER');return
    end
    view.model,view.status,view.reason=model,'READY',nil
end

-- Answers ------------------------------------------------------------------------------------------------------------
local RESPONSES={
    ACCEPT={fn=function(m)return m.signup and'EventSignUp'or'EventAvailable'end,label=function(m)return m.signup and'Sign up'or'Accept'end,expect=function(m)return m.signup and'Signedup'or'Available'end},
    TENTATIVE={fn=function()return'EventTentative'end,label=function()return'Tentative'end,expect=function()return'Tentative'end},
    DECLINE={fn=function()return'EventDecline'end,label=function()return'Decline'end,expect=function()return'Declined'end},
    LEAVE={fn=function()return'RemoveEvent'end,label=function()return'Sign off'end,expect=function()return'NotSignedup'end},
}
local RSVP_OK={Invited=true,Available=true,Declined=true,Signedup=true,NotSignedup=true,Tentative=true}
-- The buttons of the detail, in order: {key,label,enabled,reason}. Only what Blizzard's own detail offers.
function GC.Actions()
    local view=GC.view;local m=view and view.status=='READY'and view.model;if not m then return{}end
    if m.announcement or m.canEdit then return{}end
    local reason
    if m.locked then reason=MSG.locked elseif not m.upcoming then reason=MSG.over elseif GC.Busy()then reason=MSG.busy end
    local s=m.status;local out={}
    local function add(key,enabled)out[#out+1]={key=key,label=RESPONSES[key].label(m),enabled=reason==nil and enabled==true,reason=reason}end
    if m.signup then
        add('ACCEPT',s=='NotSignedup');add('TENTATIVE',s=='NotSignedup');add('LEAVE',s~=nil and s~='NotSignedup')
    else
        local can=s~=nil and RSVP_OK[s]==true
        add('ACCEPT',can and s~='Available');add('TENTATIVE',can and s~='Tentative');add('DECLINE',can and s~='Declined')
    end
    return out
end
function GC.Respond(key)
    local view=GC.view;local m=view and view.status=='READY'and view.model
    if not m or not RESPONSES[key]then return false,MSG.cant end
    if GC.WindowOpen()then return false,MSG.window end
    local action;for _,a in ipairs(GC.Actions())do if a.key==key then action=a end end
    if not action or not action.enabled then return false,action and action.reason or MSG.cant end
    local r=RESPONSES[key]
    if not call(r.fn(m))then return false,MSG.cant end
    notice(nil)
    GC.pending={mode='RESPOND',key=key,expected=status(r.expect(m)),deadline=A.Clock()+ACTION_TIMEOUT}
    arm();changed();return true
end

-- Writing ------------------------------------------------------------------------------------------------------------
function GC.TypeValue(key)return enum('CalendarEventType',TYPE_ENUM[key],TYPE_VALUE[key])end
function GC.TypeKey(value)for _,key in ipairs(GC.TYPE_ORDER)do if GC.TypeValue(key)==value then return key end end;return'OTHER'end
-- Why a new appointment cannot be created now (nil = allowed).
function GC.CanCreate()
    if not GC.Available()then return false,MSG.missing end
    for _,name in ipairs(WRITE)do if not has(name)then return false,MSG.missing end end
    if not has('CreateGuildSignUpEvent')or not has('CreateGuildAnnouncementEvent')then return false,MSG.missing end
    if GC.WindowOpen()then return false,MSG.window end
    if read('CanAddEvent')~=true then return false,MSG.noright end
    if GC.Busy()then return false,MSG.busy end
    return true
end
-- Checks a form and returns the realm civil expectation. form: {title,description,startsAt,typeKey,signup}.
function GC.Prepare(form)
    local title=clean(form.title)
    if title==''then return nil,'Enter a title.'end
    if#title>MAX_TITLE then return nil,'The title is too long.'end
    local description=clean(form.description)
    if#description>MAX_DESC then return nil,'The description is too long.'end
    local startsAt=form.startsAt;if type(startsAt)~='number'then return nil,'Date or time is invalid.'end
    if startsAt<=A.Now()then return nil,'The start must be in the future.'end
    local c=GC.Civil(startsAt);if not c then return nil,'The calendar time is unavailable.'end
    local lo,hi=dayLimits()
    if lo and ymd(c)<ymd(lo)then return nil,'The date is before the earliest date the calendar allows.'end
    if hi and ymd(c)>ymd(hi)then return nil,'The date is after the latest date the calendar allows.'end
    if not TYPE_ENUM[form.typeKey or'']then return nil,MSG.cant end
    return{title=title,description=description,year=c.year,month=c.month,day=c.day,hour=c.hour,min=c.min,eventType=GC.TypeValue(form.typeKey),signup=form.signup==true}
end
local function stage(exp)
    return call('EventSetTitle',exp.title)and call('EventSetDescription',exp.description)and call('EventSetDate',exp.month,exp.day,exp.year)
        and call('EventSetTime',exp.hour,exp.min)and call('EventSetType',exp.eventType)
end
function GC.Create(form)
    local ok,why=GC.CanCreate();if not ok then return false,why end
    if not GC.listLoaded then call('OpenCalendar');return false,MSG.loading end
    local exp,reason=GC.Prepare(form);if not exp then return false,reason end
    local before=countOwn(exp);if not before then return false,MSG.loading end
    discard()
    if not call(exp.signup and'CreateGuildSignUpEvent'or'CreateGuildAnnouncementEvent')then return false,MSG.cant end
    if not(stage(exp)and call('AddEvent'))then call('CloseEvent');return false,MSG.cant end
    notice(nil)
    GC.pending={mode='CREATE',expected=exp,before=before,deadline=A.Clock()+ACTION_TIMEOUT}
    arm();changed();return true
end
local function editable()
    local view=GC.view;local m=view and view.status=='READY'and view.model
    if not m or not m.canEdit or view.ref.eventID==nil then return nil end
    return view,m
end
function GC.CanEdit()return editable()~=nil and not GC.Busy()and not GC.WindowOpen()end
function GC.Update(form)
    local view,m=editable();if not view then return false,MSG.cant end
    if GC.WindowOpen()then return false,MSG.window end
    if GC.Busy()then return false,MSG.busy end
    local exp,reason=GC.Prepare(form);if not exp then return false,reason end
    if not(stage(exp)and call('UpdateEvent'))then return false,MSG.cant end
    notice(nil)
    GC.pending={mode='UPDATE',expected=exp,eventID=view.ref.eventID,deadline=A.Clock()+ACTION_TIMEOUT}
    arm();changed();return true
end
function GC.Delete()
    local view=editable();if not view then return false,MSG.cant end
    if GC.WindowOpen()then return false,MSG.window end
    if GC.Busy()then return false,MSG.busy end
    if not call('RemoveEvent')then return false,MSG.cant end
    notice(nil)
    GC.pending={mode='DELETE',eventID=view.ref.eventID,ref=view.ref,deadline=A.Clock()+ACTION_TIMEOUT}
    arm();changed();return true
end

-- Confirmation -------------------------------------------------------------------------------------------------------
local DONE={RESPOND='Answer saved.',CREATE='Appointment created.',UPDATE='Appointment changed.',DELETE='Appointment deleted.'}
local function done()
    local p=GC.pending;GC.pending=nil
    notice(DONE[p.mode],'ok')
    if p.mode~='RESPOND'then GC.finished=p.mode;GC.view=nil;call('CloseEvent')end
    changed()
end
local function fail(text)
    local p=GC.pending;GC.pending=nil
    notice(text,'error')
    if p and p.mode=='CREATE'then call('CloseEvent')end
    changed()
end
-- listEvent: the calendar list was just updated. The last read decides once the waiting time is over.
function GC.Check(listEvent)
    local p=GC.pending;if not p then return end
    local expired=A.Clock()>=p.deadline
    if p.mode=='RESPOND'then
        local m=GC.view and GC.view.model
        if m and m.inviteStatus==p.expected then done()elseif expired then fail(MSG.unconfirmed)end
        return
    end
    if not(listEvent or expired)then return end
    if not expired and has('IsActionPending')and read('IsActionPending')==true then return end
    local ok
    if p.mode=='CREATE'then
        local n=countOwn(p.expected);ok=n~=nil and n>p.before
    elseif p.mode=='UPDATE'then
        local hit=locate({eventID=p.eventID,year=p.expected.year,month=p.expected.month,day=p.expected.day})
        ok=hit~=nil and clean(hit.ev.title)==p.expected.title and sameStart(hit.ev.startTime,p.expected)
        if ok then
            local info=read('GetEventInfo')
            if A.PublicTable(info)and type(info.description)=='string'and clean(info.description)~=p.expected.description then ok=false end
        end
    else
        local unreadable;local hit;hit,unreadable=locate({eventID=p.eventID,year=p.ref.year,month=p.ref.month,day=p.ref.day})
        ok=hit==nil and not unreadable
    end
    if ok then done()elseif expired then fail(MSG.unconfirmed)end
end
function GC.Tick()
    local view=GC.view
    if view and view.status=='LOADING'and A.Clock()>=view.deadline then failView(MSG.timeout,'TIMEOUT')end
    GC.Check(false)
end

-- Events -------------------------------------------------------------------------------------------------------------
local function errorText(event,a,b)
    local text
    if type(a)=='string'and A.Safe(a)then
        local g=_G[a]
        if type(g)=='string'then
            if event=='CALENDAR_UPDATE_ERROR'then text=g else local ok,formatted=pcall(string.format,g,b);text=ok and formatted or nil end
        end
    end
    text=text and clean(text)or''
    return text~=''and text or MSG.failed
end
local function onEvent(event,a,b)
    if event=='CALENDAR_UPDATE_EVENT_LIST'then
        GC.listLoaded=true;GC.Check(true);changed()
    elseif event=='CALENDAR_OPEN_EVENT'then
        if GC.view and GC.view.status=='LOADING'then refresh(true);changed()end
    elseif event=='CALENDAR_UPDATE_EVENT'or event=='CALENDAR_UPDATE_INVITE_LIST'then
        if GC.view and GC.view.status=='READY'then refresh(false);GC.Check(false);changed()end
    elseif event=='CALENDAR_ACTION_PENDING'then changed()
    elseif event=='CALENDAR_NEW_EVENT'then
        -- The game accepted the new entry; it counts only once the list shows it (CALENDAR_UPDATE_EVENT_LIST follows).
    elseif event=='CALENDAR_CLOSE_EVENT'then
        -- Closed from outside (the Blizzard window): the detail is gone. Our own CloseEvent has dropped the view already.
        if GC.view and GC.view.status=='READY'and not GC.pending then failView(MSG.lost,'GONE')end
    else
        -- Only an error that follows an own pending action counts.
        if GC.pending then fail(errorText(event,a,b))end
    end
end
local events
if CreateFrame then
    events=CreateFrame('Frame');local any=false
    for _,name in ipairs(WATCHED)do if pcall(events.RegisterEvent,events,name)then any=true end end
    for _,name in ipairs(ERROR_EVENTS)do if pcall(events.RegisterEvent,events,name)then any=true end end
    if any then events:SetScript('OnEvent',function(_,event,a,b)onEvent(event,a,b)end)end
end

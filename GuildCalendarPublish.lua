-- Publishes an own ZENIAL scheduled event as a guild event in the WoW calendar (C_Calendar). Only on a click, never
-- automatically. The entry is found again through a language independent marker "[Z:<event id>]" at the end of its
-- description (fallback without readable description: title + start time + creator). "Entered" is shown only after the
-- calendar list has been read back and contains the entry with the expected title and start; the native reference
-- (eventID and date) is kept locally at the ZENIAL event and counts only for the guild it was made in.
local Z=ZenialCommunity
local L,A,T=Z.Logic,Z.Adapter,Z.ScheduleTime
local P={};Z.GuildCalendarPublish=P
local TIMEOUT,MAX_OPEN,MAX_TITLE,MAX_DESC=10,12,31,255
local TYPES={GUILD_EVENT=true,GUILD_ANNOUNCEMENT=true}
local CREATORS={'CreateGuildSignUpEvent','CreateGuildAnnouncementEvent','CreateGuildAnnouncement'}
local REQUIRED={'GetMonthInfo','GetNumDayEvents','GetDayEvent','OpenEvent','AddEvent','UpdateEvent','EventSetTitle','EventSetDescription','EventSetDate','EventSetTime'}
local ERROR_EVENTS={'CALENDAR_UPDATE_ERROR','CALENDAR_UPDATE_ERROR_WITH_COUNT','CALENDAR_UPDATE_ERROR_WITH_PLAYER_NAME'}
P.pending={};P.result={}
local busy=false

-- Calendar access ----------------------------------------------------------------------------------------------------
local function has(name)return type(C_Calendar)=='table'and type(C_Calendar[name])=='function'end
local function read(name,...)if not has(name)then return nil end;return A.Call(C_Calendar[name],...)end
local function call(name,...)if not has(name)then return false end;return(pcall(C_Calendar[name],...))end
local function guildName()
    if type(IsInGuild)=='function'and not A.Call(IsInGuild)then return nil end
    local name=A.Call(GetGuildInfo,'player')
    return type(name)=='string'and name~=''and L.Text(name,64,true)and name or nil
end
function P.Available()
    if not guildName()or not Z.ScheduledGroups or not T then return false end
    for _,name in ipairs(REQUIRED)do if not has(name)then return false end end
    for _,name in ipairs(CREATORS)do if has(name)then return true end end
    return false
end
function P.Rights()
    if has('CanAddEvent')and read('CanAddEvent')~=true then return false,'The calendar does not allow you to create this event.'end
    if has('IsActionPending')and read('IsActionPending')==true then return false,'The calendar is busy. Try again in a moment.'end
    return true
end
function P.OpenCalendar()
    if type(CalendarFrame)=='table'and CalendarFrame.IsShown and A.Call(CalendarFrame.IsShown,CalendarFrame)then return end
    if type(ToggleCalendar)=='function'then A.Call(ToggleCalendar);return end
    if type(Calendar_LoadUI)=='function'then A.Call(Calendar_LoadUI)end
    if type(Calendar_Toggle)=='function'then A.Call(Calendar_Toggle)end
end

-- Time (the calendar works in realm time) ----------------------------------------------------------------------------
local function realmNow()
    local dt=C_DateAndTime
    local c=type(dt)=='table'and A.Call(dt.GetCurrentCalendarTime)or nil
    if A.PublicTable(c)and c.year and c.month and c.monthDay and c.hour and c.minute then return c.year,c.month,c.monthDay,c.hour,c.minute end
    local a,b,d,e=read('GetDate')
    local year,month,day
    if A.PublicTable(a)then year,month,day=a.year,a.month,a.monthDay else month,day,year=b,d,e end
    local hour,minute=A.Call(GetGameTime)
    if year and month and day and hour and minute then return year,month,day,hour,minute end
end
-- Realm civil time of a server timestamp: the realm clock now plus the distance to the start.
function P.RealmCivil(startsAt)
    local y,m,d,h,mi=realmNow();if not y then return nil end
    local base=T.Epoch({year=y,month=m,day=d,hour=h,min=mi,sec=0});local now=A.Now();if not base or now==0 then return nil end
    local c=T.UTC(base+startsAt-math.floor(now/60)*60)
    return c and{year=c.year,month=c.month,day=c.day,hour=c.hour,min=c.min}or nil
end

-- Texts --------------------------------------------------------------------------------------------------------------
local function clean(text)
    text=tostring(text or''):gsub('[%z\1-\31\127|]',' '):gsub('%s+',' '):gsub('^%s+',''):gsub('%s+$','')
    return text
end
local function cut(text,max)
    if#text<=max then return text end
    local n=max;while n>0 do local b=text:byte(n+1);if b and b>=128 and b<192 then n=n-1 else break end end
    return text:sub(1,n)
end
local function marker(id)return'[Z:'..tostring(id)..']'end
function P.Marker(e)return marker(e.id)end
local function expectation(e)
    local civil=P.RealmCivil(e.startsAt);if not civil then return nil end
    local name=Z.UI and Z.UI.ActivityName and Z.UI.ActivityName(e.activity)or e.activity
    local title=cut(clean(name),MAX_TITLE);if title==''then title=cut(clean(e.activity),MAX_TITLE)end
    local mark=marker(e.id)
    local note=clean(e.note);if note==''then note='ZENIAL'end
    return{title=title,description=cut(note,MAX_DESC-#mark-1)..' '..mark,civil=civil,year=civil.year,month=civil.month,day=civil.day,hour=civil.hour,min=civil.min}
end
local function ownName()
    local name=A.Call(UnitName,'player')or Z.me and Z.me.target
    return type(name)=='string'and name:match('^[^-]+'):lower()or nil
end
local function mine(ev)
    if ev.modStatus=='CREATOR'then return true end
    if type(ev.invitedBy)=='string'and ev.invitedBy~=''then return ev.invitedBy:match('^[^-]+'):lower()==ownName()end
    return ev.modStatus==nil
end
local function startMatches(t,c)
    return A.PublicTable(t)and t.year==c.year and t.month==c.month and t.monthDay==c.day and t.hour==c.hour and t.minute==c.min
end

-- Finding the entry --------------------------------------------------------------------------------------------------
-- Looks through the months of the expected start and of the saved reference: first by the native eventID, then by
-- the marker in the description (events the player created are opened one by one, at most MAX_OPEN).
-- Returns the entry, or nil and a reason when the calendar cannot be read.
local function find(e,expected,ref)
    local shown=read('GetMonthInfo',0)
    if not(A.PublicTable(shown)and shown.year and shown.month)then return nil,'unreadable'end
    local months,seen={},{}
    local function add(y,m)local k=y*12+m-1;if not seen[k]then seen[k]=true;months[#months+1]=k end end
    add(expected.year,expected.month);if ref then add(ref.year,ref.month)end
    local mark,opened,hit=marker(e.id),0,nil
    for _,k in ipairs(months)do
        local my,mm=math.floor(k/12),k%12+1
        local offset=my*12+mm-(shown.year*12+shown.month)
        local info=read('GetMonthInfo',offset);local days=A.PublicTable(info)and tonumber(info.numDays)or 0
        for d=1,days do
            local count=tonumber(read('GetNumDayEvents',offset,d))or 0
            for index=1,math.min(count,30)do
                local ev=read('GetDayEvent',offset,d,index)
                if A.PublicTable(ev)and TYPES[ev.calendarType]and ev.sequenceType~='ONGOING'and ev.sequenceType~='END'then
                    local via
                    if ref and ref.eventID and ev.eventID==ref.eventID then via='id'
                    elseif mine(ev)and opened<MAX_OPEN then
                        opened=opened+1
                        local info2=call('OpenEvent',offset,d,index)and read('GetEventInfo')or nil
                        if A.PublicTable(info2)and type(info2.description)=='string'then
                            if info2.description:find(mark,1,true)then via='marker'end
                        elseif clean(ev.title)==expected.title and startMatches(ev.startTime,expected)then via='title'end
                    end
                    if via then hit={offset=offset,day=d,index=index,eventID=ev.eventID,title=clean(ev.title),startTime=ev.startTime,via=via};break end
                end
            end
            if hit then break end
        end
        if hit then break end
    end
    if opened>0 and not hit then call('CloseEvent')end
    return hit
end
local function matches(found,expected)return found~=nil and found.title==expected.title and startMatches(found.startTime,expected)end
P.Find=function(e)
    local expected=expectation(e);if not expected then return nil,'unreadable'end
    return find(e,expected,P.Ref(e))
end

-- Saved reference (only for the guild it was made in) ------------------------------------------------------------------
function P.Ref(e)
    local ref=e and e.guildCalendar
    if type(ref)=='table'and ref.guild==guildName()then return ref end
end
local function setRef(e,found,expected,guild)
    e.guildCalendar={guild=guild,eventID=found.eventID,year=expected.year,month=expected.month,day=expected.day,hour=expected.hour,min=expected.min,startsAt=e.startsAt}
end
local function changed()
    if Z.MarkDirty then Z.MarkDirty('scheduled')end
    if Z.UI and Z.UI.RefreshScheduledGroups then Z.UI.RefreshScheduledGroups()end
end

-- Pending actions ----------------------------------------------------------------------------------------------------
local timer
local function arm()
    if not timer and CreateFrame then timer=CreateFrame('Frame')end
    if not timer then return end
    local acc=0
    timer:SetScript('OnUpdate',function(self,elapsed)
        acc=acc+(elapsed or 0);if acc<0.5 then return end;acc=0
        if not next(P.pending)then self:SetScript('OnUpdate',nil);return end
        P.Check(false,true)
    end)
end
local function finish(id,state)
    P.pending[id]=nil;P.result[id]=state;changed()
end
-- Reads the calendar back. final: the waiting time is over, the last read decides.
function P.Check(listEvent,timeoutOnly)
    if busy then return end
    busy=true
    local ok,err=pcall(function()
        for id,p in pairs(P.pending)do
            local e=Z.ScheduledGroups.GetOwned(id)
            local expired=A.Clock()>=p.deadline
            if not e then P.pending[id]=nil
            elseif listEvent or expired then
                local waiting=has('IsActionPending')and read('IsActionPending')==true
                if not waiting or expired then
                    local found,unreadable=find(e,p.expected,e.guildCalendar and e.guildCalendar.guild==p.guild and e.guildCalendar or p.ref)
                    if unreadable then found=nil end
                    if p.mode=='REMOVE'then
                        if not found and not unreadable then e.guildCalendar=nil;P.pending[id]=nil;P.result[id]=nil;changed() elseif expired then finish(id,'UNCONFIRMED')end
                    elseif matches(found,p.expected)then
                        setRef(e,found,p.expected,p.guild);P.pending[id]=nil;P.result[id]=nil;changed()
                    elseif expired then finish(id,'UNCONFIRMED')end
                    if P.result[id]=='UNCONFIRMED'then P.OpenCalendar()end
                end
            end
        end
    end)
    busy=false
    if not ok then error(err,0)end
end
local function onError()
    for id in pairs(P.pending)do finish(id,'FAILED')end
    P.OpenCalendar()
end
local events
local function listen()
    if events or not CreateFrame then return end
    events=CreateFrame('Frame')
    local any=false
    local function register(name)if pcall(events.RegisterEvent,events,name)then any=true end end
    register('CALENDAR_UPDATE_EVENT_LIST');for _,name in ipairs(ERROR_EVENTS)do register(name)end
    if any then events:SetScript('OnEvent',function(_,event)
        if event=='CALENDAR_UPDATE_EVENT_LIST'then P.Check(true)else onError()end
    end)end
end
listen()

-- Actions ------------------------------------------------------------------------------------------------------------
function P.Mode(e)
    if not e or not Z.me or e.ownerKey~=Z.me.key then return nil end
    local ref=P.Ref(e)
    if e.status=='CANCELLED'then return ref and'REMOVE'or nil end
    if e.status=='OPEN'and e.startsAt>A.Now()then return ref and'UPDATE'or'ENTER'end
end
local LABEL={ENTER='Enter in guild calendar',UPDATE='Update in guild calendar',REMOVE='Remove from guild calendar'}
-- What the detail view shows: nil = no button; reason = why a click only opens the calendar.
function P.View(e)
    if not P.Available()then return nil end
    local mode=P.Mode(e);if not mode then return nil end
    local reason
    if P.pending[e.id]then reason='Guild calendar: waiting for confirmation…'
    elseif mode~='REMOVE'then local ok,why=P.Rights();if not ok then reason=why end end
    return{mode=mode,label=LABEL[mode],reason=reason}
end
local function begin(e,mode,expected,guild)
    P.result[e.id]=nil
    P.pending[e.id]={mode=mode,expected=expected,guild=guild,ref=e.guildCalendar,deadline=A.Clock()+TIMEOUT}
    arm();changed()
end
local function fail(reason)P.OpenCalendar();return false,reason end
function P.Publish(e)
    local expected=expectation(e);if not expected then return fail('The calendar time is unavailable.')end
    local guild=guildName();if not guild then return false end
    local ok,why=P.Rights();if not ok then return fail(why)end
    call('OpenCalendar')
    local found,unreadable=find(e,expected,P.Ref(e))
    if unreadable then return fail('The calendar is not loaded yet. Open it once and try again.')end
    if found then
        local can=has('ContextMenuEventCanEdit')and read('ContextMenuEventCanEdit',found.offset,found.day,found.index)
        if has('ContextMenuEventCanEdit')and can~=true then return fail('The calendar does not allow you to create this event.')end
        if not call('OpenEvent',found.offset,found.day,found.index)then return fail('The calendar does not allow you to create this event.')end
    else
        local created=false
        for _,name in ipairs(CREATORS)do if has(name)then created=call(name);break end end
        if not created then return fail('The calendar does not allow you to create this event.')end
    end
    if not(call('EventSetTitle',expected.title)and call('EventSetDescription',expected.description)
        and call('EventSetDate',expected.month,expected.day,expected.year)and call('EventSetTime',expected.hour,expected.min))then
        call('CloseEvent');return fail('The calendar does not allow you to create this event.')
    end
    if not call(found and'UpdateEvent'or'AddEvent')then call('CloseEvent');return fail('The calendar does not allow you to create this event.')end
    begin(e,found and'UPDATE'or'ENTER',expected,guild)
    return true,'Guild calendar: waiting for confirmation…'
end
function P.Remove(e)
    local ref=P.Ref(e);if not ref then return false end
    local expected=expectation(e)or{title='',year=ref.year,month=ref.month,day=ref.day,hour=ref.hour,min=ref.min}
    call('OpenCalendar')
    local found,unreadable=find(e,expected,ref)
    if unreadable then return fail('The calendar is not loaded yet. Open it once and try again.')end
    if not found then e.guildCalendar=nil;P.result[e.id]=nil;changed();return true,'Removed from the guild calendar.'end
    local done=false
    if has('ContextMenuSelectEvent')and has('ContextMenuEventRemove')then
        if has('ContextMenuEventCanRemove')and read('ContextMenuEventCanRemove',found.offset,found.day,found.index)~=true then return fail('The calendar does not allow you to remove this entry.')end
        done=call('ContextMenuSelectEvent',found.offset,found.day,found.index)and call('ContextMenuEventRemove')
    elseif has('RemoveEvent')then
        done=call('OpenEvent',found.offset,found.day,found.index)and call('RemoveEvent')
    else return fail('The calendar cannot remove the entry. Remove it in the calendar.')end
    if not done then return fail('The calendar does not allow you to remove this entry.')end
    begin(e,'REMOVE',expected,guildName())
    return true,'Guild calendar: waiting for confirmation…'
end
-- The click of the detail button. Without a right or API the native calendar opens with the reason.
function P.Click(e)
    if not P.Available()then return false end
    local mode=P.Mode(e);if not mode then return false end
    if P.pending[e.id]then return false,'Guild calendar: waiting for confirmation…'end
    if mode=='REMOVE'then return P.Remove(e)end
    return P.Publish(e)
end
function P.StatusText(e)
    if not e or e.ownerKey~=(Z.me and Z.me.key)or not P.Available()then return nil end
    if P.pending[e.id]then return'Guild calendar: waiting for confirmation…'end
    local result=P.result[e.id]
    if result=='FAILED'then return'Guild calendar: the calendar reported an error.'end
    if result=='UNCONFIRMED'then return'Guild calendar: not confirmed. Check the calendar.'end
    local ref=P.Ref(e)
    if ref then
        if ref.startsAt~=e.startsAt then return'Guild calendar: entry has an older time.'end
        return'Guild calendar: entered. Responses there are separate from ZENIAL applications.'
    end
end

-- Main-window page "Guild" (page 15): overview, member list and appointments of the own guild.
-- Reads caches only (Z.Social guild roster cache, Z.ActivityBoard, Z.GuildActivity); opening or drawing the page never
-- asks the game for a roster (guild news and calendar are asked for at most every few minutes). The member list is virtualised, so no frame is created per member.
local Z,U=ZenialCommunity,ZenialCommunity.UI
local T,K=Z.Theme,Z.Kit
if type(T)~='table'or type(K)~='table'then return U end
local H
local PAGE,TOP,SWITCH,GAP=15,38,130,12
local MEMBER_ROW,DATE_ROW,CARD_ROW=44,48,24
local VIEWS={'overview','members','appointments','activity','help','attune','vault'}
local VIEW_LABELS={overview='Overview',members='Members',appointments='Appointments',activity='Activity',help='Help',attune='Raid access',vault='Vault'}
-- Tabs: a segment is at most SWITCH wide; under MIN_SEGMENT the compact bar shows the first views and "More" with the rest.
local MIN_SEGMENT,FIRST_VIEWS,MORE_VIEWS=100,4,{'help','attune','vault'}
local METRIC_ROW,ACTIVITY_ROW=40,48
local MESSAGE_MIN,CARDS_MIN=58,100
local NEWS_HEAD,NEWS_ROW,NEWS_PAD,NEWS_ROWS,NEWS_SEND,NEWS_TITLE=32,22,4,4,80,150
local NEWS_MIN=NEWS_HEAD+NEWS_ROW+NEWS_PAD
local NEWS_MORE_W=84
-- With several messages the card keeps room for two rows: one message and the line with the number of the others.
local function newsMin(count)return NEWS_MIN+(count>1 and NEWS_ROW or 0)end
local function tr(s,...)return Z.T(s,...)end
local function place(f,x,y,w,h)
    f:ClearAllPoints();f:SetPoint('TOPLEFT',x,y);if w then f:SetWidth(w)end;if h then f:SetHeight(h)end
end
local function sizeList(f,x,y,w,h)
    local changed=f:GetWidth()~=w or f:GetHeight()~=h
    place(f,x,y,w,h);f.width=w-24;f.height=h;f.child:SetWidth(f.width);if changed and f.zenialRender then f.zenialRender()end
end
local function oneLine(fs)if fs.SetWordWrap then fs:SetWordWrap(false)end;return fs end

-- Data ---------------------------------------------------------------------------------------------------------------
-- WoW guild calendar (C_Calendar), read-only. Cached: the calendar is read after a request (at most every
-- CAL_REQUEST_GAP seconds) and on CALENDAR_UPDATE_EVENT_LIST, never while drawing. Months are addressed relative to the
-- month shown in the calendar window, which is never changed here.
local CAL_REQUEST_GAP,CAL_DAYS,CAL_MAX=300,30,60
local CAL_TYPES={GUILD_EVENT=true,GUILD_ANNOUNCEMENT=true}
local cal={rows={},rev=0,requestAt=nil}
local function calClean(text)
    if type(text)~='string'or text==''then return nil end
    text=text:gsub('[%z\1-\31\127]',' '):gsub('|','||'):gsub('^%s+',''):gsub('%s+$','')
    if text==''then return nil end
    return#text>100 and text:sub(1,100)or text
end
local function calCurrent()
    local A,dt=Z.Adapter,C_DateAndTime
    local c=type(dt)=='table'and A.Call(dt.GetCurrentCalendarTime)or nil
    if A.PublicTable(c)and c.year and c.month and c.monthDay and c.hour and c.minute then return c.year,c.month,c.monthDay,c.hour,c.minute end
    local a,b,d,e=A.Call(C_Calendar.GetDate)
    local year,month,day
    if A.PublicTable(a)then year,month,day=a.year,a.month,a.monthDay else month,day,year=b,d,e end
    local hour,minute=A.Call(GetGameTime)
    if year and month and day and hour and minute then return year,month,day,hour,minute end
end
local function calEpoch(year,month,day,hour,minute)
    return Z.ScheduleTime.Epoch({year=year,month=month,day=day,hour=hour,min=minute,sec=0})
end
local function readCalendar()
    local C,A=C_Calendar,Z.Adapter
    if type(C)~='table'or type(C.GetMonthInfo)~='function'or type(C.GetNumDayEvents)~='function'or type(C.GetDayEvent)~='function'then return nil end
    local year,month,day,hour,minute=calCurrent();if not year then return nil end
    local nowEpoch=calEpoch(year,month,day,hour,minute);if not nowEpoch then return nil end
    local shown=A.Call(C.GetMonthInfo,0);if not(A.PublicTable(shown)and shown.year and shown.month)then return nil end
    local now=A.Now();local rows,seen={},{}
    -- Own ZENIAL appointments published to the guild calendar are listed as ZENIAL appointments already.
    local own={};local guildName=Z.Social and Z.Social.GuildName()or''
    for _,e in pairs(Z.ScheduledGroups and Z.ScheduledGroups.store and Z.ScheduledGroups.store.owned or{})do
        local ref=type(e)=='table'and e.guildCalendar
        if type(ref)=='table'and ref.eventID~=nil and ref.guild==guildName then own[ref.eventID]=true end
    end
    for add=0,2 do
        local abs=year*12+(month-1)+add
        local my,mm=math.floor(abs/12),abs%12+1
        local offset=my*12+mm-(shown.year*12+shown.month)
        local info=A.Call(C.GetMonthInfo,offset);local days=A.PublicTable(info)and tonumber(info.numDays)or 0
        for d=1,days do
            local dayEpoch=calEpoch(my,mm,d,0,0)
            if dayEpoch and dayEpoch+86400>nowEpoch and dayEpoch<=nowEpoch+CAL_DAYS*86400 then
                local count=tonumber(A.Call(C.GetNumDayEvents,offset,d))or 0
                for index=1,math.min(count,30)do
                    local e=A.Call(C.GetDayEvent,offset,d,index)
                    if A.PublicTable(e)and CAL_TYPES[e.calendarType]and not(e.eventID~=nil and own[e.eventID])and e.sequenceType~='ONGOING'and e.sequenceType~='END'and A.PublicTable(e.startTime)then
                        local t=e.startTime
                        local at=calEpoch(t.year,t.month,t.monthDay,t.hour,t.minute)
                        local title=calClean(e.title)
                        if at and title and at>=nowEpoch and at<=nowEpoch+CAL_DAYS*86400 then
                            local id=tostring(e.eventID or title)..'|'..at
                            if not seen[id]and#rows<CAL_MAX then
                                seen[id]=true
                                rows[#rows+1]={kind='WOW',title=title,startsAt=now+(at-nowEpoch),calendar=true,own=false,ownerName='',creator=type(e.invitedBy)=='string'and e.invitedBy~=''and e.invitedBy or nil,ref=Z.GuildCalendar and Z.GuildCalendar.MakeRef(e)or nil}
                            end
                        end
                    end
                end
            end
        end
    end
    return rows
end
function U.ReadGuildCalendar()
    local ok,rows=pcall(readCalendar)
    if not ok or rows==nil then return false end
    cal.rows=rows;cal.rev=cal.rev+1;U.guildSig=nil;return true
end
-- Calendar data is asked for once per page open, with a gap; the answer arrives as CALENDAR_UPDATE_EVENT_LIST.
local function requestCalendar()
    local C=C_Calendar;if type(C)~='table'then return end
    local clock=Z.Adapter.Clock()
    if cal.requestAt and clock<cal.requestAt+CAL_REQUEST_GAP then return end
    cal.requestAt=clock
    if type(C.OpenCalendar)=='function'then Z.Adapter.Call(C.OpenCalendar);if Z.GuildCalendarPublish then Z.GuildCalendarPublish.Asked()end end
    U.ReadGuildCalendar()
end
function U.OnGuildCalendarEvent()
    if not U.ReadGuildCalendar()then return end
    if U.page==15 and U.guildPage and U.guildPage:IsShown()and U.RefreshGuildPage then U.RefreshGuildPage()end
    if U.page==16 and U.plannerView=='appointments'and U.scheduledFrame and U.scheduledFrame:IsShown()then U.RefreshScheduledGroups()end
end
function U.OpenGuildCalendar()
    local A=Z.Adapter
    if type(CalendarFrame)=='table'and CalendarFrame.IsShown and A.Call(CalendarFrame.IsShown,CalendarFrame)then return end
    if type(ToggleCalendar)=='function'then A.Call(ToggleCalendar);return end
    if type(Calendar_LoadUI)=='function'then A.Call(Calendar_LoadUI)end
    if type(Calendar_Toggle)=='function'then A.Call(Calendar_Toggle)end
end

-- Appointments with a guild reference: ZENIAL events whose organizer is a member of the own guild (own events
-- included while the player is in a guild) plus the guild events of the WoW calendar. Cached per view revision, guild
-- list revision, calendar read and minute.
local dateCache
local function appointments()
    local S,B=Z.Social,Z.ActivityBoard
    if not(S and Z.db and S.InGuild())then return{}end
    local now=Z.Adapter.Now()
    local key=table.concat({tostring(Z.viewRevision),S.GuildMembers().revision,math.floor(now/60),S.GuildName(),cal.rev},'|')
    if dateCache and dateCache.key==key then return dateCache.rows end
    local rows={}
    if B then
        for _,r in ipairs(B.List({when='ALL'}))do
            local e=r.data
            -- A guild event of another guild (the organizer changed guild) is not an appointment of this one.
            local foreign=type(e)=='table'and e.scope=='GUILD'and not(Z.GuildSchedule and Z.GuildSchedule.Matches(e.scopeGuild))
            if r.kind=='EVENT'and not foreign and not(type(e)=='table'and e.scope=='TEAM')and(r.own or S.InGuildList(r.owner))then rows[#rows+1]=r end
        end
    end
    local order={}
    for index,r in ipairs(rows)do order[r]=index end
    -- The same appointment as a ZENIAL guild event and as a WoW calendar entry (same start, creator = organizer) appears once.
    local zenial={}
    for _,r in ipairs(rows)do
        if type(r.data)=='table'and r.data.scope=='GUILD'then zenial[#zenial+1]={at=r.startsAt,id=S.KeyIdentity(r.own and Z.me.key or r.owner)}end
    end
    local function duplicate(r)
        if not r.creator then return false end
        local who=S.RosterIdentity(r.creator);if not who then return false end
        for _,z in ipairs(zenial)do if z.id==who and math.abs((z.at or 0)-r.startsAt)<60 then return true end end
        return false
    end
    for _,r in ipairs(cal.rows)do
        if r.startsAt>=now and not duplicate(r)then rows[#rows+1]=r;order[r]=#rows end
    end
    table.sort(rows,function(a,b)
        if(a.startsAt or 0)~=(b.startsAt or 0)then return(a.startsAt or 0)<(b.startsAt or 0)end
        return order[a]<order[b]
    end)
    dateCache={key=key,rows=rows};return rows
end
-- The planner lists the guild events of the WoW calendar too: the entries that are no ZENIAL event already.
function U.GuildCalendarRows()
    if not(Z.Social and Z.db and Z.Social.InGuild())then return{}end
    if U.page==16 then requestCalendar()end -- only while the planner is on screen
    local out={};for _,r in ipairs(appointments())do if r.calendar then out[#out+1]=r end end
    return out
end
-- Free places per role, "Tank 1 · Damage 2". nil when the event does not tell (never guessed).
local function missingRoles(r)
    local e=r.data;if type(e)~='table'or type(e.roleSlots)~='table'then return nil end
    local used=e.participants and Z.ScheduledGroups.Counts(e)or e.used
    if type(used)~='table'then return nil end
    local parts={}
    for _,role in ipairs({'TANK','HEALER','DAMAGER'})do
        local slots,taken=e.roleSlots[role],used[role]
        if type(slots)~='number'or type(taken)~='number'then return nil end
        if slots-taken>0 then parts[#parts+1]=Z.Locale.Role(role)..' '..(slots-taken)end
    end
    return table.concat(parts,' · ')
end
local function openAnswer(r)
    local app=r.application
    return type(app)=='table'and(app.pending~=nil or app.state=='REQUESTED'or app.state=='invited')
end
local function timeText(r)return Z.ScheduleTime.Format(r.startsAt)end
local function activityName(r)if r.calendar then return r.title end;return Z.Locale.Activity(r.title)end
local function sourceName(r)return r.calendar and tr('WoW calendar')or'ZENIAL'end

-- Members ------------------------------------------------------------------------------------------------------------
-- ZENIAL contacts by roster identity; rebuilt only when the member model or the roster list changed.
local zenialCache
local function zenialByIdentity(revision)
    local key=tostring(Z.memberRevision)..'|'..revision
    if zenialCache and zenialCache.key==key and zenialCache.db==Z.db then return zenialCache.map end
    local map,count={},0
    for contact in pairs(Z.db.contacts or{})do
        count=count+1;if count>(Z.Logic.MAX_CONTACTS or 5000)then break end
        if not Z.db.blocked[contact]then local id=Z.Social.KeyIdentity(contact);if id then map[id]=contact end end
    end
    local own=Z.Social.KeyIdentity(Z.me.key);if own then map[own]=Z.me.key end
    zenialCache={key=key,db=Z.db,map=map};return map
end
-- States of the members reported through GuildStatus (version of ZENIAL), read once per revision.
local statusCache
local function statusInfo()
    local GS=Z.GuildStatus;if not GS then return nil end
    local rev=GS.Revision()
    if statusCache and statusCache.rev==rev and statusCache.GS==GS then return statusCache end
    local info={rev=rev,GS=GS,byId={},newest=GS.NewestRelease()}
    for _,e in ipairs(GS.All())do info.byId[e.id]=e end
    statusCache=info;return info
end
-- nil: no status; 'plain': a status without a version; 'current' / 'old' with the version.
local function zenialState(id,status)
    local e=id and status and status.byId[id];if not e then return nil end
    local v=e.version;if not v then return'plain'end
    if status.newest and status.GS.CompareVersion(v,status.newest)==-1 then return'old',v end
    return'current',v
end
local function hasZenial(entry,zenial,status)
    return entry.id~=nil and(zenial[entry.id]~=nil or zenialState(entry.id,status)~=nil)
end
local function roleOf(contact)
    local roles
    if contact==Z.me.key then roles=Z.db.roles
    else local peer=Z.db.peers[contact];roles=peer and peer.data and peer.data.roles end
    local role=Z.Logic.Role(roles)
    return role and role~=''and U.Shared.roleName(role)or nil
end
-- Whether a name of the guild calendar is a ZENIAL contact (or the own character), and the role of its profile.
function U.GuildZenialRole(name)
    local S=Z.Social;if not(S and S.RosterIdentity and Z.db)then return false end
    local id=S.RosterIdentity(name);if not id then return false end
    local contact=zenialByIdentity(S.GuildMembers().revision)[id];if not contact then return false end
    return true,roleOf(contact)
end
-- Note shortened for the row (the tooltip has it in full). The text is already escaped, so a cut must not split "||".
local NOTE_ROW=24
local function shortNote(note)
    if#note<=NOTE_ROW then return note end
    local cut=NOTE_ROW
    while cut>0 and note:byte(cut+1)>=128 and note:byte(cut+1)<192 do cut=cut-1 end
    local text=note:sub(1,cut)
    local bars=#text:match('|*$');if bars%2==1 then text=text:sub(1,-2)end
    return text..'…'
end
local function isOwn(entry,contact)
    if contact and contact==Z.me.key then return true end
    local own=Z.Social.KeyIdentity(Z.me.key)
    return entry.id~=nil and entry.id==own
end
local function memberTooltip(entry,parts)
    local lines={entry.name,table.concat(parts,' · ')}
    if entry.zone then lines[#lines+1]=tr('Zone: %s',entry.zone)end
    if entry.note then lines[#lines+1]=tr('Note: %s',entry.note)end
    if entry.officerNote then lines[#lines+1]=tr('Officer note: %s',entry.officerNote)end
    return table.concat(lines,'\n'),lines
end
local onMemberClick
local ADDON_BADGE='|TInterface\\AddOns\\ZenialCommunity\\Media\\Icon.tga:14|t '
local function memberItem(entry,zenial,now,status)
    local contact=entry.id and zenial[entry.id]
    local state,version=zenialState(entry.id,status)
    local hex=entry.online and entry.classFile and T.ClassColorHex(entry.classFile)
    local display=hex and('|cff'..hex..entry.name..'|r')or K.Paint(entry.online and'text'or'dim',entry.name)
    local parts={}
    if entry.online then parts[1]=tr('Online')
    else parts[1]=tr('Offline');if entry.hours and entry.hours>=1 then parts[1]=parts[1]..' · '..U.Shared.age(now-entry.hours*3600)end end
    if entry.level then parts[#parts+1]=tr('Level %d',entry.level)end
    if entry.classFile then
        local class=Z.Locale.Class(nil,entry.classFile)
        if class and class~=''then parts[#parts+1]=class end
    end
    if not entry.level and not entry.classFile then parts[#parts+1]=tr('Details unknown')end
    if entry.rank then parts[#parts+1]=entry.rank end
    -- The tooltip keeps the full statement; the list shows the addon as the symbol before the name and only a warning when it is old.
    local tipParts={};for index,part in ipairs(parts)do tipParts[index]=part end
    local role=contact and roleOf(contact)
    if contact or state then
        local label='ZENIAL'..(version and' '..version or'')
        if state=='old'then label=label..' · '..tr('Addon outdated')end
        tipParts[#tipParts+1]=role and(label..' · '..role)or label
        display=ADDON_BADGE..display
        if role then parts[#parts+1]=role end
    else tipParts[#tipParts+1]=tr('No ZENIAL seen')end
    local tooltip,lines=memberTooltip(entry,tipParts)
    local row={}
    for index,part in ipairs(parts)do row[index]=part end
    if state=='old'then parts[#parts+1]=tr('Addon outdated');row[#row+1]=K.Paint('warning',tr('Addon outdated'))end
    if entry.zone then row[#row+1]=entry.zone end
    if entry.note then row[#row+1]='"'..shortNote(entry.note)..'"'end
    local info={entry=entry,contact=contact,own=isOwn(entry,contact),lines=lines}
    local plain={};for index,part in ipairs(parts)do plain[index]=part end
    if entry.zone then plain[#plain+1]=entry.zone end
    if entry.note then plain[#plain+1]='"'..shortNote(entry.note)..'"'end
    local GI=Z.GuildInvite
    local action=GI and GI.CanInvite(entry,contact)and{text=tr('Suggest addon'),width=120,click=function()
        if GI.Invite(entry)then U.guildSig=nil;U.RefreshGuildPage()else U.Message(tr('Whisper is unavailable.'))end
    end}or nil
    return{text=entry.name,display=display,subtitle=table.concat(plain,' · '),subtitleDisplay=table.concat(row,' · '),action=action,height=MEMBER_ROW,tooltip=tooltip,
        icon=entry.classFile and T.ClassIcon(entry.classFile)or T.IconSpec('characters'),iconColor=not entry.classFile and'muted'or nil,iconSize=26,
        accent=entry.online and{T.PaletteColor('success')}or nil,member=info,
        click=function(self,button)onMemberClick(self,button,info)end}
end

-- Filter ---------------------------------------------------------------------------------------------------------------
-- Only changes what the list shows; the roster itself and its cache stay as read.
local LEVEL_OPTIONS={'ALL_LEVELS','LEVEL_MAX','LEVEL_1_19','LEVEL_20_39','LEVEL_40_59'}
local LEVEL_RANGES={LEVEL_1_19={1,19},LEVEL_20_39={20,39},LEVEL_40_59={40,59}}
local filter={query='',class='ALL_CLASSES',level='ALL_LEVELS',online=false,zenial=false,noZenial=false,old=false}
U.guildFilter=filter
local function filterActive()
    return filter.query~=''or filter.class~='ALL_CLASSES'or filter.level~='ALL_LEVELS'or filter.online or filter.zenial or filter.noZenial or filter.old
end
local function maxLevel()
    local value=Z.Adapter.Call(GetMaxPlayerLevel)
    return type(value)=='number'and value>=1 and value<=100 and value or 60
end
local function levelMatches(level)
    if filter.level=='ALL_LEVELS'then return true end
    if not level then return false end
    if filter.level=='LEVEL_MAX'then return level>=maxLevel()end
    local range=LEVEL_RANGES[filter.level];return range==nil or level>=range[1]and level<=range[2]
end
local function memberMatches(entry,zenial,status)
    if filter.online and not entry.online then return false end
    if filter.class~='ALL_CLASSES'and entry.classFile~=filter.class then return false end
    if not levelMatches(entry.level)then return false end
    if filter.zenial and not hasZenial(entry,zenial,status)then return false end
    if filter.noZenial and hasZenial(entry,zenial,status)then return false end
    if filter.old and zenialState(entry.id,status)~='old'then return false end
    if filter.query~=''then
        local query=filter.query
        local hit=false
        for _,field in ipairs({entry.name,entry.zone,entry.note})do
            if field and field:lower():find(query,1,true)then hit=true;break end
        end
        if not hit then return false end
    end
    return true
end
function U.SetGuildFilter(key,value)
    if filter[key]==nil then return end
    if key=='query'then value=tostring(value or''):gsub('^%s+',''):gsub('%s+$',''):lower()
    elseif key=='online'or key=='zenial'or key=='noZenial'or key=='old'then value=value==true end
    if filter[key]==value then return end
    filter[key]=value;U.guildSig=nil
    -- "Without addon" excludes the two others (nothing could match).
    if value==true then
        local off={zenial={'noZenial'},old={'noZenial'},noZenial={'zenial','old'}}
        local boxes={zenial=U.guildZenialOnly,old=U.guildOldOnly,noZenial=U.guildNoZenial}
        for _,other in ipairs(off[key]or{})do
            if filter[other]then filter[other]=false;if boxes[other]then boxes[other]:SetChecked(false)end end
        end
    end
    if U.guildPage and U.guildPage:IsShown()then U.RefreshGuildPage()end
end

-- Actions on a member: left click opens the profile (ZENIAL) or shows all fields; right click the small menu.
local MENU_LABELS={WHISPER='Whisper',INVITE='Invite to group',PROFILE='Profile'}
local function menuChoice(value)
    local info=U.guildMenuInfo;if not info then return end
    local A=Z.Adapter;local entry=info.entry
    if value=='WHISPER'then
        if not A.Whisper(entry.name)then U.Message(tr('Whisper is unavailable.'))end
    elseif value=='INVITE'then
        if not entry.online or info.own then return end
        local ok,why=A.InviteName(entry.name)
        U.Message(ok and tr('Invitation sent.')or tr(why or'Inviting is unavailable.'))
    elseif value=='PROFILE'and info.contact then
        U.memberKey,U.memberFollowActive=info.contact,false;U.Navigate('members')
    end
end
function U.GuildMemberMenuOptions(info)
    local options={}
    if info.own then return options end
    options[#options+1]='WHISPER'
    if info.entry.online then options[#options+1]='INVITE'end
    if info.contact then options[#options+1]='PROFILE'end
    return options
end
onMemberClick=function(row,button,info)
    if button=='RightButton'then
        local options=U.GuildMemberMenuOptions(info)
        if#options==0 or not U.guildMenu then return end
        local menu=U.guildMenu;local popup=menu.popup
        local same=popup:IsShown()and U.guildMenuInfo==info
        if popup:IsShown()then popup:Hide();U.Shared.openPopup=nil end
        if same then return end
        U.guildMenuInfo=info
        menu:SetOptions(options,nil);menu:SetText('')
        popup:ClearAllPoints();popup:SetPoint('TOPLEFT',row,'BOTTOMLEFT',48,6)
        menu.button:GetScript('OnClick')(menu.button)
        return
    end
    if info.contact and not info.own then
        U.memberKey,U.memberFollowActive=info.contact,false;U.Navigate('members');return
    end
    if GameTooltip and GameTooltip.SetOwner then
        GameTooltip:SetOwner(row,'ANCHOR_RIGHT')
        for _,line in ipairs(info.lines)do GameTooltip:AddLine(line,1,.9,.7,true)end
        GameTooltip:Show()
    end
end
-- The list rows only take the left button by default; the guild list takes the right one for its menu as well.
local function takeRightClicks(list)
    local draw=list.zenialRender;if not draw then return end
    list.zenialRender=function(...)
        draw(...)
        for _,row in ipairs(list.rows)do row:RegisterForClicks('LeftButtonUp','RightButtonUp')end
    end
    list.zenialRender()
end

-- Overview -----------------------------------------------------------------------------------------------------------
local function newCardRow(parent)
    local b=CreateFrame('Button',nil,parent);b:SetHeight(CARD_ROW)
    b.hover=b:CreateTexture(nil,'BACKGROUND');b.hover:SetAllPoints();T.Tint(b.hover,'SetColorTexture','hover');b.hover:Hide()
    b.value=oneLine(K.Text(b,'','body','textSoft'));b.value:SetPoint('RIGHT',-8,0);b.value:SetWidth(150);b.value:SetJustifyH('RIGHT');b.value:SetHeight(14)
    b.name=oneLine(K.Text(b,'','body'));b.name:SetPoint('LEFT',8,0);b.name:SetPoint('RIGHT',b.value,'LEFT',-6,0);b.name:SetJustifyH('LEFT');b.name:SetHeight(14)
    b:SetScript('OnEnter',function(self)self.hover:Show()end);b:SetScript('OnLeave',function(self)self.hover:Hide()end)
    b:SetScript('OnClick',function(self)if self.zenialKey then U.OpenActivity(self.zenialKey)elseif self.calendarRow then U.OpenGuildCalendarEvent(self.calendarRow)end end)
    return b
end
local TILES={
    {key='online',label='Online',icon='members',go='members'},
    {key='dates',label='Appointments',icon='calendar',go='appointments'},
    {key='answers',label='Open answers',icon='bell',go='appointments'},
}
local ANSWER_ROWS=3
-- Officer messages (GuildStatus.lua) ---------------------------------------------------------------------------------
-- The state is read once per revision and minute. Officers see the field and the cross; without messages and without the
-- right the card stays away.
local newsCache
local function newsState()
    local GS=Z.GuildStatus
    if not(GS and Z.db and Z.Social)then return{list={},officer=false,shown=false}end
    local key=table.concat({GS.Revision(),math.floor(Z.Adapter.Now()/60),Z.Social.GuildMembers().revision},'|')
    if newsCache and newsCache.key==key and newsCache.GS==GS then return newsCache end
    local list=GS.News();local officer=GS.IsOfficer()==true
    newsCache={key=key,GS=GS,list=list,officer=officer,shown=officer or#list>0}
    return newsCache
end
local function shortDate(at)
    local ok,text=pcall(date,Z.Adapter.Call(GetLocale)=='deDE'and'%d.%m.'or'%m/%d',at)
    return ok and text or''
end
local function newsError(why)
    return tr(why=='forbidden'and'Only officers can write messages.'or why=='invalid'and'Enter up to 200 characters.'or'Messages are unavailable right now.')
end
local function sendNews()
    local GS=Z.GuildStatus;if not GS then return end
    local edit=U.guildNewsCard.edit
    local id,why=GS.PostNews(edit:GetText())
    if id then edit:SetText('');edit:ClearFocus();U.guildSig=nil;U.RefreshGuildPage()
    elseif U.Message then U.Message(newsError(why))end
end
local function deleteNews(id)
    local GS=Z.GuildStatus;if not(GS and id)then return end
    local ok,why=GS.DeleteNews(id)
    if not ok and U.Message then U.Message(newsError(why))end
    U.guildSig=nil;U.RefreshGuildPage()
end
local function buildNews(ov,H)
    local card=K.Card(ov,'surface');U.guildNewsCard=card
    card.header=K.SectionHeader(card,tr('Officer messages'));card.header:SetPoint('TOPLEFT',12,-10)
    card.edit=H.edit(card,'',0,0,200,200);card.edit.caption:Hide()
    card.edit:SetScript('OnEnterPressed',function()sendNews()end)
    card.send=H.button(card,'Send',0,0,NEWS_SEND,function()sendNews()end,'primary')
    card.empty=oneLine(K.Text(card,tr('No messages.'),'body','dim'));card.empty:SetHeight(14);card.empty:SetJustifyH('LEFT')
    card.rows={}
    for index=1,NEWS_ROWS do
        local row=CreateFrame('Button',nil,card);row:SetHeight(NEWS_ROW)
        row.text=oneLine(K.Text(row,'','body','textSoft'));row.text:SetPoint('LEFT',6,0);row.text:SetPoint('RIGHT',-6,0);row.text:SetHeight(14);row.text:SetJustifyH('LEFT')
        row.delete=K.IconButton(row,'close',18,function()deleteNews(row.newsId)end,tr('Delete message'))
        row.delete:SetPoint('RIGHT',-2,0)
        row.more=oneLine(K.Text(row,'','body','dim'));row.more:SetPoint('RIGHT',row,'RIGHT',-6,0);row.more:SetWidth(NEWS_MORE_W-8);row.more:SetHeight(14);row.more:SetJustifyH('RIGHT');row.more:Hide()
        row:SetScript('OnEnter',function(self)
            if self.full and GameTooltip and GameTooltip.SetOwner then GameTooltip:SetOwner(self,'ANCHOR_RIGHT');GameTooltip:AddLine(self.full,1,.9,.7,true);GameTooltip:Show()end
        end)
        row:SetScript('OnLeave',function()if GameTooltip and GameTooltip.Hide then GameTooltip:Hide()end end)
        card.rows[index]=row
    end
    if card.SetClipsChildren then card:SetClipsChildren(true)end
    return card
end
-- Places the card (next to or under the guild message, as the height allows), the field, the rows and their texts.
local function layoutNews(x,y,w,h)
    local card=U.guildNewsCard;local news=newsState()
    place(card,x,y,w,h);card.header:SetWidth(NEWS_TITLE)
    local total=#news.list
    local capacity=math.max(1,math.min(NEWS_ROWS,math.floor((h-NEWS_HEAD-NEWS_PAD)/NEWS_ROW)))
    -- Not all fit: the last row says how many are left, its tooltip lists them.
    local more=total>capacity and capacity>=2 and total-(capacity-1)or 0
    -- Room for one row only: the number of the others stands at the end of that row.
    local compact=total>1 and capacity==1
    local officer=news.officer
    card.edit:SetShown(officer);card.send:SetShown(officer)
    if officer then
        local fx=12+NEWS_TITLE+8
        place(card.edit,fx,-4,math.max(60,w-12-NEWS_SEND-8-fx))
        place(card.send,w-12-NEWS_SEND,-3,NEWS_SEND)
    end
    for index,row in ipairs(card.rows)do
        local n=index<=capacity and news.list[index]or nil
        local isMore=more>0 and index==capacity
        row:SetShown(n~=nil)
        row.newsId=nil;row.full=nil;row.delete:Hide();row.more:Hide()
        if n then
            place(row,8,-(NEWS_HEAD+(index-1)*NEWS_ROW),w-16,NEWS_ROW)
            row.text:ClearAllPoints();row.text:SetPoint('LEFT',6,0);row.text:SetPoint('RIGHT',(officer and not isMore and-26 or-6)-(compact and index==1 and NEWS_MORE_W or 0),0)
            row.more:SetShown(compact and index==1)
            row.more:ClearAllPoints();row.more:SetPoint('RIGHT',row,'RIGHT',officer and-26 or-6,0)
            if isMore then
                local hidden={}
                for i=index,total do local m=news.list[i];hidden[#hidden+1]=shortDate(m.at)..' · '..m.authorName..'\n'..m.text end
                row.text:SetText(K.Paint('dim',tr('+%d more',more)))
                row.full=table.concat(hidden,'\n\n')
            else
                row.newsId=n.id;row.delete:SetShown(officer)
                row.text:SetText(K.Paint('dim',shortDate(n.at))..'  '..K.Paint('text',n.authorName)..'  '..n.text)
                row.full=shortDate(n.at)..' · '..n.authorName..'\n'..n.text
                if compact and index==1 then
                    row.more:SetText(K.Paint('dim',tr('+%d more',total-1)))
                    for i=2,total do local m=news.list[i];row.full=row.full..'\n\n'..shortDate(m.at)..' · '..m.authorName..'\n'..m.text end
                end
            end
        end
    end
    card.empty:SetShown(#news.list==0);place(card.empty,14,-(NEWS_HEAD+4),w-28)
    return capacity
end
local function buildOverview(page)
    local ov=CreateFrame('Frame',nil,page);U.guildOverview=ov
    U.guildName=oneLine(K.Text(ov,'','title'));U.guildName:SetHeight(22)
    U.guildZenial=oneLine(K.Text(ov,'','heading'));U.guildZenial:SetHeight(16);U.guildZenial:SetJustifyH('LEFT')
    U.guildTiles={}
    for _,spec in ipairs(TILES)do
        local tile=K.StatTile(ov,{icon=spec.icon,label=tr(spec.label),value='0',height=64})
        tile:SetAction(function()U.SetGuildView(spec.go)end);U.guildTiles[spec.key]=tile
    end
    if U.BuildGuildProgress then U.BuildGuildProgress(ov,H)end
    U.guildMessageCard=K.Card(ov,'surface')
    U.guildMessageCard.header=K.SectionHeader(U.guildMessageCard,tr('Guild message'));U.guildMessageCard.header:SetPoint('TOPLEFT',12,-10)
    U.guildMessage=K.Text(U.guildMessageCard,'','body','textSoft');U.guildMessage:SetPoint('TOPLEFT',14,-34);U.guildMessage:SetJustifyH('LEFT');U.guildMessage:SetJustifyV('TOP')
    if U.guildMessage.SetWordWrap then U.guildMessage:SetWordWrap(true)end
    buildNews(ov,H)
    U.guildNextCard=K.Card(ov,'surface')
    U.guildNextCard.header=K.SectionHeader(U.guildNextCard,tr('Next appointment'));U.guildNextCard.header:SetPoint('TOPLEFT',12,-10)
    local nextRow=CreateFrame('Button',nil,U.guildNextCard);U.guildNext=nextRow
    nextRow.hover=nextRow:CreateTexture(nil,'BACKGROUND');nextRow.hover:SetAllPoints();T.Tint(nextRow.hover,'SetColorTexture','hover');nextRow.hover:Hide()
    nextRow.title=oneLine(K.Text(nextRow,'','heading'));nextRow.title:SetPoint('TOPLEFT',8,-4);nextRow.title:SetPoint('TOPRIGHT',-8,-4);nextRow.title:SetHeight(16);nextRow.title:SetJustifyH('LEFT')
    nextRow.line=oneLine(K.Text(nextRow,'','body','textSoft'));nextRow.line:SetPoint('TOPLEFT',8,-24);nextRow.line:SetPoint('TOPRIGHT',-8,-24);nextRow.line:SetHeight(14);nextRow.line:SetJustifyH('LEFT')
    nextRow.roles=oneLine(K.Text(nextRow,'','body','dim'));nextRow.roles:SetPoint('TOPLEFT',8,-42);nextRow.roles:SetPoint('TOPRIGHT',-8,-42);nextRow.roles:SetHeight(14);nextRow.roles:SetJustifyH('LEFT')
    nextRow:SetScript('OnEnter',function(self)self.hover:Show()end);nextRow:SetScript('OnLeave',function(self)self.hover:Hide()end)
    nextRow:SetScript('OnClick',function(self)if self.zenialKey then U.OpenActivity(self.zenialKey)elseif self.calendarRow then U.OpenGuildCalendarEvent(self.calendarRow)end end)
    U.guildNextEmpty=K.Text(U.guildNextCard,tr('No guild appointments.'),'body','dim');U.guildNextEmpty:SetPoint('TOPLEFT',14,-36)
    U.guildAnswerCard=K.Card(ov,'surface')
    U.guildAnswerCard.header=K.SectionHeader(U.guildAnswerCard,tr('Waiting for an answer'));U.guildAnswerCard.header:SetPoint('TOPLEFT',12,-10)
    U.guildAnswerRows={}
    for index=1,ANSWER_ROWS do
        local row=newCardRow(U.guildAnswerCard);row:SetPoint('TOPLEFT',6,-(34+(index-1)*CARD_ROW));row:SetPoint('TOPRIGHT',-6,-(34+(index-1)*CARD_ROW))
        U.guildAnswerRows[index]=row
    end
    U.guildAnswerEmpty=K.Text(U.guildAnswerCard,tr('Nothing is waiting for an answer.'),'body','dim');U.guildAnswerEmpty:SetPoint('TOPLEFT',14,-36)
    for _,card in ipairs({U.guildMessageCard,U.guildNextCard,U.guildAnswerCard})do if card.SetClipsChildren then card:SetClipsChildren(true)end end
    return ov
end
function U.LayoutGuildOverview()
    local ov=U.guildOverview;if not ov then return end
    local W,Hh=ov:GetWidth(),ov:GetHeight()
    place(U.guildName,0,0,W);place(U.guildZenial,0,-26,W)
    local tileWidth=math.floor((W-2*8)/3)
    for index,spec in ipairs(TILES)do place(U.guildTiles[spec.key],(index-1)*(tileWidth+8),-50,tileWidth,64)end
    local top=124
    -- Level card (its height follows the state), then the guild message and the two cards; the last two give way
    -- when the window is small, the page never needs more than MIN_OVERVIEW.
    local progressHeight=U.GuildProgressHeight and U.GuildProgressHeight()or 0
    if progressHeight>0 and U.guildProgressCard then
        place(U.guildProgressCard,0,-top,W,progressHeight);U.LayoutGuildProgress(W);top=top+progressHeight+GAP
    end
    local room=Hh-top-GAP
    local messageHeight=math.max(MESSAGE_MIN,math.min(110,math.floor(room*0.3)))
    -- Officer messages: under the guild message when the cards below keep their minimum, else next to it in the same row.
    local news=newsState();local want=news.shown and NEWS_HEAD+math.max(1,math.min(#news.list,NEWS_ROWS))*NEWS_ROW+NEWS_PAD or 0
    local stacked,newsHeight=false,0
    if want>0 then
        local spare=Hh-top-MESSAGE_MIN-2*GAP-CARDS_MIN
        if spare>=newsMin(#news.list)then
            stacked,newsHeight=true,math.min(want,spare)
            messageHeight=math.max(MESSAGE_MIN,math.min(messageHeight,Hh-top-2*GAP-newsHeight-CARDS_MIN))
        else messageHeight=math.max(messageHeight,NEWS_MIN)end
    end
    local messageWidth=W;local cardTop=top+messageHeight+GAP
    U.guildNewsCard:SetShown(want>0)
    if want>0 and not stacked then
        messageWidth=math.floor((W-GAP)*0.45)
        layoutNews(messageWidth+GAP,-top,W-messageWidth-GAP,messageHeight)
    elseif stacked then
        layoutNews(0,-cardTop,W,newsHeight);cardTop=cardTop+newsHeight+GAP
    end
    place(U.guildMessageCard,0,-top,messageWidth,messageHeight);U.guildMessageCard.header:SetWidth(messageWidth-24);U.guildMessage:SetWidth(messageWidth-28);U.guildMessage:SetHeight(messageHeight-40)
    local cardHeight=math.max(CARDS_MIN,Hh-cardTop)
    local cardWidth=math.floor((W-GAP)/2)
    place(U.guildNextCard,0,-cardTop,cardWidth,cardHeight);U.guildNextCard.header:SetWidth(cardWidth-24)
    place(U.guildNext,6,-34,cardWidth-12,64)
    place(U.guildAnswerCard,cardWidth+GAP,-cardTop,cardWidth,cardHeight);U.guildAnswerCard.header:SetWidth(cardWidth-24)
end
local function fillOverview(info,dates)
    U.guildName:SetText(info.guild)
    if U.FillGuildProgress then U.FillGuildProgress()end
    if info.loaded then
        local zenial,count=zenialByIdentity(info.revision),0
        for _,entry in ipairs(info.members)do if entry.id and zenial[entry.id]then count=count+1 end end
        U.guildZenial:SetText(info.complete and tr('ZENIAL in your guild: %d of %d',count,#info.members)or tr('ZENIAL in your guild: %d of %d (list incomplete)',count,#info.members))
    else U.guildZenial:SetText('')end
    local online=info.loaded and tostring(info.online)..(info.complete and' / '..info.total or'')or'–'
    U.guildTiles.online:SetValue(online);U.guildTiles.dates:SetValue(#dates)
    local answers={};for _,r in ipairs(dates)do if openAnswer(r)then answers[#answers+1]=r end end
    U.guildTiles.answers:SetValue(#answers)
    U.guildMessage:SetText(info.motd~=''and info.motd or tr('No guild message.'))
    local first=dates[1]
    U.guildNext:SetShown(first~=nil);U.guildNextEmpty:SetShown(first==nil)
    if first then
        U.guildNext.zenialKey=first.key;U.guildNext.calendarRow=first.calendar and first or nil
        U.guildNext.title:SetText(activityName(first))
        if first.calendar then
            U.guildNext.line:SetText(timeText(first)..' · '..sourceName(first));U.guildNext.roles:SetText('')
        else
            U.guildNext.line:SetText(timeText(first)..' · '..(first.own and tr('You')or first.ownerName))
            local roles=missingRoles(first)
            U.guildNext.roles:SetText(roles==nil and tr('Free roles unknown')or roles==''and tr('All roles taken')or tr('Missing: %s',roles))
        end
    end
    for index,row in ipairs(U.guildAnswerRows)do
        local r=answers[index];row:SetShown(r~=nil)
        if r then row.zenialKey=r.key;row.calendarRow=r.calendar and r or nil;row.name:SetText(activityName(r));row.value:SetText(timeText(r))end
    end
    U.guildAnswerEmpty:SetShown(#answers==0)
end

-- Members and appointments -------------------------------------------------------------------------------------------
local function fillMembers(info)
    local list=U.guildMemberList
    local items,zenial,now={},zenialByIdentity(info.revision),Z.Adapter.Now()
    local status=statusInfo()
    for _,entry in ipairs(info.members)do
        if memberMatches(entry,zenial,status)then items[#items+1]=memberItem(entry,zenial,now,status)end
    end
    local filtered=filterActive()
    U.SetEmptyHint(list,not info.loaded and'The guild list is loading.'or filtered and#items==0 and'No members match.'or nil,'members')
    if info.loaded then
        U.guildMemberCount:SetText(filtered and tr('%d of %d members',#items,#info.members)or tr('%d of %d online',info.online,info.total))
        U.guildMemberHint:SetText(info.complete and''or tr('Offline members are hidden in the game, so the list is incomplete.'))
    else U.guildMemberCount:SetText('');U.guildMemberHint:SetText('')end
    U.guildMemberIncomplete=info.loaded and not info.complete
    H.rows(list,items,MEMBER_ROW)
    takeRightClicks(list)
end
local function fillDates(dates)
    local items={}
    for index,r in ipairs(dates)do
        local parts,click={}
        if r.calendar then
            parts[1]=sourceName(r);click=function()U.OpenGuildCalendarEvent(r)end
        else
            local roles=missingRoles(r)
            parts[1]=r.own and tr('You')or r.ownerName
            if roles and roles~=''then parts[#parts+1]=tr('Missing: %s',roles)elseif roles==''then parts[#parts+1]=tr('All roles taken')end
            if openAnswer(r)then parts[#parts+1]=tr('Waiting for an answer')end
            parts[#parts+1]=sourceName(r)
            local owner,id=r.owner,r.id;click=function()if not U.OpenScheduledEvent(owner,id)then U.OpenActivity(r.key)end end
        end
        items[index]={text=activityName(r)..' · '..timeText(r),subtitle=table.concat(parts,' · '),height=DATE_ROW,
            icon=T.IconSpec('calendar'),iconColor='muted',iconSize=22,click=click}
    end
    U.SetEmptyHint(U.guildDateList,'No guild appointments.','calendar')
    H.rows(U.guildDateList,items,DATE_ROW)
    -- Header row: create button (its reason as tooltip) and the result of the last calendar write.
    if U.guildDateCreate:IsShown()then
        local G=Z.GuildCalendar;local ok,why=true,nil
        if Z.ScheduledGroups and not Z.ScheduledGroups.EnabledFor({scope='GUILD'})then ok,why=false,'Publishing scheduled groups is unavailable.'end
        U.guildDateCreate:SetEnabled(ok==true);U.guildDateCreate.zenialReason=not ok and why or nil
        local n=G and G.notice
        if n then U.guildDateNote:SetText(tr(n.text));T.Tint(U.guildDateNote,'SetTextColor',n.kind=='error'and'warning'or'success')else U.guildDateNote:SetText('')end
    end
end

-- Activity -----------------------------------------------------------------------------------------------------------
-- Native guild news ("WoW") and ZENIAL events of the own guild (GuildActivity.lua). Cache only; the news of the game are
-- requested at most every few minutes and arrive with GUILD_NEWS_UPDATE. At most LIST_MAX entries are drawn.
local METRICS={
    {key='U',label='Level-ups (reported)'},
    {key='D',label='Dungeons (shared runs)'},
    {key='B',label='Bosses (shared kills)'},
    {key='P',label='PvP (battlegrounds, sum of personal reports)'},
}
local function buildActivity(page)
    local f=CreateFrame('Frame',nil,page);U.guildActivity=f
    U.guildActivityNote=oneLine(K.Text(f,'','caption','dim'));U.guildActivityNote:SetHeight(14)
    -- Current: figures and the news of the game; Chronicle: the milestones of the guild. The choice lasts for the session.
    U.guildActivityMode=U.guildActivityMode or'current'
    U.guildActivitySwitch=K.Segmented(f,{{key='current',label=tr('Latest')},{key='chronicle',label=tr('Chronicle')}},function(key)
        U.guildActivityMode=key;U.guildSig=nil;U.RefreshGuildPage()
    end)
    U.guildActivitySwitch:SetSegmentWidth(SWITCH);U.guildActivitySwitch:Select(U.guildActivityMode)
    local card=K.Card(f,'surface');U.guildMetricCard=card
    card.header=K.SectionHeader(card,tr('Guild figures'));card.header:SetPoint('TOPLEFT',12,-10)
    card.rows={}
    for index=1,#METRICS+1 do
        local row=CreateFrame('Frame',nil,card);row:SetHeight(METRIC_ROW)
        row:SetPoint('TOPLEFT',12,-(34+(index-1)*METRIC_ROW));row:SetPoint('TOPRIGHT',-12,-(34+(index-1)*METRIC_ROW))
        row.name=oneLine(K.Text(row,'','body'));row.name:SetPoint('TOPLEFT',0,-2);row.name:SetPoint('TOPRIGHT',0,-2);row.name:SetHeight(14);row.name:SetJustifyH('LEFT')
        row.value=oneLine(K.Text(row,'','body','textSoft'));row.value:SetPoint('TOPLEFT',0,-20);row.value:SetPoint('TOPRIGHT',0,-20);row.value:SetHeight(14);row.value:SetJustifyH('LEFT')
        card.rows[index]=row
    end
    card.source=oneLine(K.Text(card,'','caption','dim'));card.source:SetJustifyH('LEFT');card.source:SetHeight(14)
    if card.SetClipsChildren then card:SetClipsChildren(true)end
    U.guildActivityList=H.list(f,0,-20,400,300)
    return f
end
local function periodText(cell)
    if not cell then return tr('no data')end
    return tr('%d (%d reporting)',cell.n,cell.reporters)
end
local function metricValue(row)return tr('7 days')..': '..periodText(row.week)..'  ·  '..tr('30 days')..': '..periodText(row.month)end
local function bossLabel(entry)
    local boss=entry.boss
    return Z.RealmTicker and Z.RealmTicker.BossName(boss.kind,entry.id)or boss.en
end
local function bossPlace(entry)
    local map=Z.RealmTickerBosses and Z.RealmTickerBosses.maps[entry.boss.map]
    if not map then return nil end
    return Z.Adapter.Call(GetLocale)=='deDE'and map.de or map.en
end
local function sinceText(at)
    local ok,text=pcall(date,'%Y-%m-%d',at);return ok and text or''
end
local function activityItem(e,now)
    local parts={e.source}
    if e.at and e.at>0 then parts[#parts+1]=e.dated==false and''or U.Shared.age(e.at)end
    local title,icon
    if e.kind=='B'then
        title=tr('%s defeated',bossLabel(e));icon='characters'
        local place=bossPlace(e);if place then parts[#parts+1]=place end
        if e.count>=2 then parts[#parts+1]=Z.T('%d participants: %s',e.count,table.concat(e.names,', '))
        elseif e.count==1 then parts[#parts+1]=Z.T('Participant: %s',e.names[1])end
        if(e.more or 0)>0 then parts[#parts+1]=Z.T(e.count>0 and'+%d more'or'%d participants',e.more)end
        if e.unknown then parts[#parts+1]=tr('More participants unknown')end
        if(e.reporters or 0)>=2 then parts[#parts+1]=Z.T('Reported by %d',e.reporters)end
    elseif e.kind=='S'then
        title=tr('First %s kill since recording began',bossLabel(e));icon='star'
    elseif e.kind=='U'then
        title=Z.T('%s reached level %d',e.name or tr('Unknown'),e.level);icon='characters'
    else
        title=e.who and e.what and(e.who..' · '..e.what)or e.what or e.who or'';icon='bell'
    end
    local clean={};for _,p in ipairs(parts)do if p and p~=''then clean[#clean+1]=p end end
    return{text=title,subtitle=table.concat(clean,' · '),height=ACTIVITY_ROW,icon=T.IconSpec(icon),iconColor='muted',iconSize=22}
end
-- Chronicle (GuildChronicle.lua): newest first, a heading per month.
local CHRONICLE_HEAD=24
local function chronicleItem(e,online)
    local parts={sinceText(e.at)}
    local title,icon,click
    if e.kind=='K'then
        title=Z.T('First recorded victory over %s',bossLabel(e));icon='star'
        local place=bossPlace(e);if place then parts[#parts+1]=place end
        local count=#e.names
        if count>=2 then parts[#parts+1]=Z.T('%d participants: %s',count,table.concat(e.names,', '))
        elseif count==1 then parts[#parts+1]=Z.T('Participant: %s',e.names[1])end
        if(e.more or 0)>0 then parts[#parts+1]=Z.T(count>0 and'+%d more'or'%d participants',e.more)end
    elseif e.kind=='M'then
        title=Z.T('%s reached the maximum level',e.name);icon='characters'
        if online then
            parts[#parts+1]=tr('Click to congratulate')
            click=function()
                if not Z.Adapter.Whisper(e.name,tr('Congratulations on the maximum level!'))then U.Message(tr('Whisper is unavailable.'))end
            end
        end
    elseif e.kind=='L'then
        title=Z.T('Guild level %d reached',e.level);icon='star'
    else
        title=Z.T('Weekly goal in gold: %s',tr(U.GuildGoalNames and U.GuildGoalNames[e.goal]or e.goal));icon='star'
    end
    local clean={};for _,p in ipairs(parts)do if p and p~=''then clean[#clean+1]=p end end
    return{text=title,subtitle=table.concat(clean,' · '),height=ACTIVITY_ROW,icon=T.IconSpec(icon),iconColor='muted',iconSize=22,click=click}
end
local function chronicleItems()
    local C=Z.GuildChronicle;local view=C and C.View()
    local items,month={},nil
    if not view then return items end
    -- Only a member who is online and not the own character can be congratulated.
    local online,me={},Z.Logic.Identity(Z.me and Z.me.target)
    for _,m in ipairs(Z.Social.GuildMembers().members)do if m.id and m.online and m.id~=me then online[m.id]=true end end
    for _,e in ipairs(view.entries)do
        local ok,label=pcall(date,'%Y-%m',e.at)
        label=ok and label or''
        if label~=month then
            month=label
            items[#items+1]={text=label,noWrap=true,height=CHRONICLE_HEAD,header=true,section=true,textInset=0,display=K.Paint('goldBright',label)}
        end
        items[#items+1]=chronicleItem(e,e.subject~=nil and online[e.subject]==true)
    end
    return items
end
local function fillActivity()
    local GA=Z.GuildActivity
    local card=U.guildMetricCard
    if not GA then
        U.guildActivityNote:SetText('');for _,row in ipairs(card.rows)do row:Hide()end
        U.SetEmptyHint(U.guildActivityList,'No activity yet.','bell');H.rows(U.guildActivityList,{},ACTIVITY_ROW);return
    end
    local chronicle=U.guildActivityMode=='chronicle'
    if not chronicle then GA.RequestNews()end
    local view=GA.View()
    U.guildActivityNote:SetText(view.since and Z.T('Recording since %s',sinceText(view.since))or'')
    for index,spec in ipairs(METRICS)do
        local row=card.rows[index];row:Show();row.name:SetText(tr(spec.label))
        local data;for _,m in ipairs(view.metrics)do if m.key==spec.key then data=m end end
        row.value:SetText(data and metricValue(data)or tr('no data'))
    end
    local last=card.rows[#METRICS+1];last:Show();last.name:SetText(tr('Max level in the guild list'))
    local lv=view.levels
    last.value:SetText(lv and Z.T('%d of %d members',lv.count,lv.known)..(lv.complete and''or' · '..tr('incomplete'))or tr('no data'))
    card.source:SetText(tr('Source: ZENIAL reports of guild members'))
    local items,now={},Z.Adapter.Now()
    if chronicle then items=chronicleItems()
    else
        for index,e in ipairs(view.entries)do items[index]=activityItem(e,now)end
        if view.hidden>0 then
            items[#items+1]={text=Z.T('%d more entries not shown',view.hidden),height=ACTIVITY_ROW,icon=T.IconSpec('bell'),iconColor='muted',iconSize=22}
        end
    end
    U.SetEmptyHint(U.guildActivityList,chronicle and'No entries yet.'or'No activity yet.','bell')
    H.rows(U.guildActivityList,items,ACTIVITY_ROW)
end
-- GuildStatus reports a change (at most once a second): the page of the overview and the member list follow.
function U.OnGuildStatusChanged()
    if U.page==15 and U.guildPage and U.guildPage:IsVisible()and(U.guildView=='overview'or U.guildView=='members'or U.guildView=='attune')and U.RefreshGuildPage then U.RefreshGuildPage()end
end
function U.OnGuildActivityChanged()
    if U.page==15 and U.guildPage and U.guildPage:IsShown()and U.guildView=='activity'and U.RefreshGuildPage then U.guildSig=nil;U.RefreshGuildPage()end
end

-- Page ---------------------------------------------------------------------------------------------------------------
-- Filter row above the member list: search, class, level and the two switches. Wide pages keep all in one row, narrower
-- ones put the switches on a second row. Returns the top of the list.
local FILTER_TOP,CLASS_W,LEVEL_W,CHECK_W,FIELD_GAP=20,120,130,112,8
local CHECK_BOX,CHECK_TEXT_GAP,CHECK_GAP,CHECK_ROW=24,3,16,24
local function placeSelector(s,x,y,w)
    s:SetWidth(w);place(s.caption,x,y,w);place(s.button,x,y-17,w)
end
-- Width of a label as the game draws it on one line.
local function labelWidth(fs)
    fs:SetWidth(400)
    return math.ceil(fs:GetStringWidth()or 0)+2
end
-- Box, then the text centred to the box height; the text is as wide as its words.
local function placeCheck(c,x,y)
    local w=labelWidth(c.text)
    place(c,x,y);place(c.text,x+CHECK_BOX+CHECK_TEXT_GAP,y,w,CHECK_BOX)
    if c.text.SetJustifyV then c.text:SetJustifyV('MIDDLE')end
    return CHECK_BOX+CHECK_TEXT_GAP+w
end
function U.LayoutGuildFilter(mw)
    local searchW=mw-CLASS_W-LEVEL_W-FIELD_GAP*2
    place(U.guildSearch.caption,0,-FILTER_TOP,searchW);place(U.guildSearch,0,-(FILTER_TOP+17),searchW)
    local x=searchW+FIELD_GAP
    placeSelector(U.guildClass,x,-FILTER_TOP,CLASS_W);x=x+CLASS_W+FIELD_GAP
    placeSelector(U.guildLevel,x,-FILTER_TOP,LEVEL_W)
    -- The switches stand in their own row, the first box on the left edge of the search field and the list; each takes
    -- the room of its own words. A row too long for the page breaks into a second one.
    local boxes={U.guildOnlineOnly,U.guildZenialOnly,U.guildNoZenial,U.guildOldOnly}
    local rowY=-(FILTER_TOP+17+CHECK_ROW+6)
    local cx,rows=0,1
    for _,box in ipairs(boxes)do
        local need=CHECK_BOX+CHECK_TEXT_GAP+labelWidth(box.text)
        if cx>0 and cx+need>mw then cx=0;rows=rows+1 end
        cx=cx+placeCheck(box,cx,rowY-(rows-1)*(CHECK_ROW+4))+CHECK_GAP
    end
    return FILTER_TOP+17+CHECK_ROW+6+rows*CHECK_ROW+(rows-1)*4+6
end
function U.LayoutGuild()
    local page=U.guildPage;if not page then return end
    local W,Hh=page:GetWidth(),page:GetHeight();if not(W and W>0 and Hh and Hh>0)then W,Hh=856,500 end
    U.LayoutGuildTabs(W)
    for _,frame in ipairs({U.guildOverview,U.guildMembers,U.guildDates,U.guildActivity,U.guildHelp,U.guildAttune,U.guildVault})do if frame then place(frame,0,-TOP,W,Hh-TOP)end end
    local own=U.guildEventHost~='planner' -- otherwise the views of an appointment stand in the planner
    if own then place(U.guildEvent,0,-TOP,W,Hh-TOP);place(U.guildEventForm,0,-TOP,W,Hh-TOP)end
    place(U.guildEmpty,math.floor((W-520)/2),-(TOP+120),520)
    U.LayoutGuildOverview()
    local mw,mh=W,Hh-TOP
    place(U.guildMemberCount,0,0,math.floor(mw/2));place(U.guildMemberHint,math.floor(mw/2),0,mw-math.floor(mw/2))
    local listTop=U.LayoutGuildFilter(mw)
    sizeList(U.guildMemberList,0,-listTop,mw,math.max(80,mh-listTop))
    -- Creating is the planner's form with "Guild" (also without the WoW calendar); the button is always there.
    local calendarOn=true
    U.guildDateCreate:SetShown(calendarOn)
    local header=calendarOn and 34 or 0
    place(U.guildDateCreate,mw-230,0,230);place(U.guildDateNote,0,-4,math.max(100,mw-242),26)
    sizeList(U.guildDateList,0,-header,mw,math.max(80,mh-header))
    if own then U.LayoutGuildEvent(mw,mh);U.LayoutGuildEventForm(mw,mh)end
    if U.guildActivity then
        place(U.guildActivitySwitch,0,0)
        place(U.guildActivityNote,SWITCH*2+GAP,-6,math.max(80,mw-SWITCH*2-GAP))
        local cw=math.floor(mw*0.44);local top=34;local body=math.max(80,mh-top)
        local card=U.guildMetricCard;place(card,0,-top,cw,body);card.header:SetWidth(cw-24)
        card.source:ClearAllPoints();card.source:SetPoint('BOTTOMLEFT',12,8);card.source:SetWidth(cw-24)
        sizeList(U.guildActivityList,cw+GAP,-top,mw-cw-GAP,body)
    end
    if U.guildHelp and U.LayoutGuildHelp then U.LayoutGuildHelp(mw,mh)end
    if U.guildAttune and U.LayoutGuildAttune then U.LayoutGuildAttune(mw,mh)end
    if U.guildVault and U.LayoutGuildVault then U.LayoutGuildVault(mw,mh)end
end
-- Tab bar ---------------------------------------------------------------------------------------------------------------
-- Open requests of the vault for officers (only with a certain right), else 0.
local function vaultCount()
    local GV=Z.GuildVault;if not GV then return 0 end
    local role,certain=GV.Role()
    if role~='officer'or not certain then return 0 end
    return GV.OpenCount()
end
local function markBadge(seg,index,n)
    local button=seg.segments[index];if not button then return end
    if n>0 and not button.zenialBadge then
        button.zenialBadge=K.Badge(button,'','gold');button.zenialBadge:SetPoint('RIGHT',button,'RIGHT',-6,0)
    end
    local badge=button.zenialBadge;if not badge then return end
    if n>0 then badge:SetLabel(n>99 and'99+'or tostring(n));badge:Show()else badge:Hide()end
end
-- Selection, the caption of "More" and the counter on the right segment.
function U.UpdateGuildTabs()
    if not U.guildTabs then return end
    local view=U.guildView
    U.guildTabs:Select(view)
    local first=false;for i=1,FIRST_VIEWS do first=first or VIEWS[i]==view end
    local compact=U.guildTabsCompact
    compact:Select(first and view or'more')
    compact.segments[FIRST_VIEWS+1]:SetText(first and tr('More')or tr(VIEW_LABELS[view]))
    local n=vaultCount()
    markBadge(U.guildTabs,#VIEWS,n);markBadge(compact,FIRST_VIEWS+1,n)
end
local function segmentWidth(count,W)return math.min(SWITCH,math.floor(W/count))end
-- The full bar while every segment keeps at least MIN_SEGMENT, else the compact bar.
function U.LayoutGuildTabs(W)
    local full=segmentWidth(#VIEWS,W)
    local compact=full<MIN_SEGMENT
    U.guildTabsCompactOn=compact
    local bar,other=U.guildTabs,U.guildTabsCompact
    if compact then bar,other=other,bar;bar:SetSegmentWidth(segmentWidth(FIRST_VIEWS+1,W))else bar:SetSegmentWidth(full)end
    place(bar,0,0);bar:SetShown(U.guildInGuild~=false);other:Hide()
    if not compact and U.guildMore and U.guildMore.popup:IsShown()then U.guildMore.popup:Hide();U.Shared.openPopup=nil end
    U.UpdateGuildTabs()
end
-- "More": the remaining views as the usual selection list under the segment.
function U.OpenGuildMore()
    local menu=U.guildMore;if not menu then return end
    local popup=menu.popup
    local same=popup:IsShown()
    if same then popup:Hide();U.Shared.openPopup=nil;return end
    menu:SetOptions(MORE_VIEWS,nil);menu:SetText('')
    popup:ClearAllPoints();popup:SetPoint('TOPLEFT',U.guildTabsCompact.segments[FIRST_VIEWS+1],'BOTTOMLEFT',0,-2)
    menu.button:GetScript('OnClick')(menu.button)
end
function U.SetGuildView(view)
    if not U.guildPage then return end
    local valid;for _,name in ipairs(VIEWS)do valid=valid or name==view end
    view=valid and view or'overview'
    if U.LeaveGuildEvent then U.LeaveGuildEvent()end
    U.guildView=view;U.UpdateGuildTabs()
    if Z.UIState then Z.UIState.Route('guild',view)end
    U.guildSig=nil;U.RefreshGuildPage()
end
-- Draws the page now from the caches (no check whether it is the visible one); never requests a roster.
function U.RefreshGuildPage()
    local page=U.guildPage;if not page then return end
    local S=Z.Social;local info=S.GuildMembers();local inGuild=S.InGuild()
    local signature=table.concat({tostring(inGuild),info.guild,U.guildView,info.revision,tostring(info.loaded),tostring(Z.viewRevision),tostring(Z.memberRevision),math.floor(Z.Adapter.Now()/60),Z.GuildActivity and Z.GuildActivity.Revision()or 0,Z.GuildCalendar and Z.GuildCalendar.revision or 0,tostring(U.guildEventMode),tostring(U.guildEventConfirm),Z.GuildProgress and Z.GuildProgress.rev or 0,tostring(U.guildProgressConfirm),Z.GuildHelp and Z.GuildHelp.rev or 0,tostring(U.guildHelpMode),Z.GuildStatus and Z.GuildStatus.Revision()or 0,Z.GuildInvite and Z.GuildInvite.rev or 0,Z.GuildAttune and Z.GuildAttune.rev or 0,Z.GuildVault and Z.GuildVault.Revision()or 0,tostring(U.vaultScreen),tostring(U.vaultRid),tostring(U.vaultTempMode)},'|')
    if signature==U.guildSig then return end
    U.guildSig=signature
    if U.guildMenu and U.guildView~='members'and U.guildMenu.popup:IsShown()then U.guildMenu.popup:Hide();U.Shared.openPopup=nil end
    U.guildInGuild=inGuild;U.guildEmpty:SetShown(not inGuild)
    if not inGuild then U.guildTabs:Hide();U.guildTabsCompact:Hide()end
    U.guildOverview:SetShown(inGuild and U.guildView=='overview')
    U.guildMembers:SetShown(inGuild and U.guildView=='members')
    local own=U.guildEventHost~='planner'
    if own and(U.guildView~='appointments'or not inGuild)then U.LeaveGuildEvent()end
    local mode=own and U.guildEventMode or nil
    U.guildDates:SetShown(inGuild and U.guildView=='appointments'and not mode)
    if own then
        U.guildEvent:SetShown(inGuild and U.guildView=='appointments'and mode=='detail')
        U.guildEventForm:SetShown(inGuild and U.guildView=='appointments'and mode=='form')
    end
    U.guildActivity:SetShown(inGuild and U.guildView=='activity')
    if U.guildHelp then U.guildHelp:SetShown(inGuild and U.guildView=='help')end
    if U.guildAttune then U.guildAttune:SetShown(inGuild and U.guildView=='attune')end
    if U.guildVault then U.guildVault:SetShown(inGuild and U.guildView=='vault')end
    if not inGuild then
        U.guildEmpty:SetState(tr('You are not in a guild.'),'','members');return
    end
    U.LayoutGuild()
    requestCalendar()
    local dates=appointments()
    if U.guildView=='overview'then fillOverview(info,dates)
    elseif U.guildView=='members'then fillMembers(info)
    elseif U.guildView=='activity'then fillActivity()
    elseif U.guildView=='help'then if U.FillGuildHelp then U.FillGuildHelp()end
    elseif U.guildView=='attune'then if U.FillGuildAttune then U.FillGuildAttune()end
    elseif U.guildView=='vault'then if U.FillGuildVault then U.FillGuildVault()end
    elseif mode then U.FillGuildEvent()
    else fillDates(dates)end
end
function U.OpenGuild(view)
    U.Create();if not U.frame:IsShown()then U.frame:Show()end
    return U.Navigate('guild',view or'overview')
end
function U.CreateGuildPage(helpers)
    H=helpers;local page=U.pages and U.pages[PAGE];if not page then return end
    U.guildPage=page;page.zenialOwnLayout=true
    local state=Z.uiCharacter;local saved=state and state.subviews and state.subviews.guild
    U.guildView='overview';for _,name in ipairs(VIEWS)do if name==saved then U.guildView=saved end end
    U.guildTabs=K.Segmented(page,{{key='overview',label=tr('Overview')},{key='members',label=tr('Members')},{key='appointments',label=tr('Appointments')},{key='activity',label=tr('Activity')},{key='help',label=tr('Help')},{key='attune',label=tr('Raid access')},{key='vault',label=tr('Vault')}},function(key)U.SetGuildView(key)end)
    U.guildTabs:SetSegmentWidth(SWITCH);U.guildTabs:Select(U.guildView)
    -- Compact bar for a narrow page: the first views and "More" (the rest as a selection list).
    U.guildTabsCompact=K.Segmented(page,{{key='overview',label=tr('Overview')},{key='members',label=tr('Members')},{key='appointments',label=tr('Appointments')},{key='activity',label=tr('Activity')},{key='more',label=tr('More')}},function(key)
        if key=='more'then U.OpenGuildMore();U.UpdateGuildTabs()else U.SetGuildView(key)end
    end)
    U.guildTabsCompact:SetSegmentWidth(SWITCH);U.guildTabsCompact:Hide();U.guildInGuild=true
    U.guildMore=H.selector(page,'',0,0,170,MORE_VIEWS,function(value)U.SetGuildView(value)end,function(value)return tr(VIEW_LABELS[value]or value)end)
    U.guildMore.caption:Hide();U.guildMore.button:Hide();U.guildMore:SetPopupWidth(170)
    buildOverview(page)
    U.guildMembers=CreateFrame('Frame',nil,page)
    U.guildMemberCount=K.Text(U.guildMembers,'','caption','dim');U.guildMemberCount:SetHeight(14);oneLine(U.guildMemberCount)
    U.guildMemberHint=K.Text(U.guildMembers,'','caption','warning');U.guildMemberHint:SetHeight(14);U.guildMemberHint:SetJustifyH('RIGHT');oneLine(U.guildMemberHint)
    local filterChanged=function(key)return function(value)U.SetGuildFilter(key,value)end end
    U.guildSearch=H.edit(U.guildMembers,'Search',0,-20,300,64)
    U.guildSearch:SetScript('OnTextChanged',function(self)U.SetGuildFilter('query',self:GetText())end)
    U.guildClass=H.selector(U.guildMembers,'Class',0,-20,CLASS_W,U.Shared.CLASSES,filterChanged('class'))
    U.guildClass:SetText('ALL_CLASSES')
    U.guildLevel=H.selector(U.guildMembers,'Level',0,-20,LEVEL_W,LEVEL_OPTIONS,filterChanged('level'),function(value)
        if value=='ALL_LEVELS'then return tr('All levels')end
        if value=='LEVEL_MAX'then return tr('Max level')end
        local range=LEVEL_RANGES[value];return range and tr('Level %d–%d',range[1],range[2])or value
    end)
    U.guildLevel:SetText('ALL_LEVELS')
    U.guildOnlineOnly=H.checkbox(U.guildMembers,tr('Only online'),0,-20,CHECK_W,function(self)U.SetGuildFilter('online',self:GetChecked()==true)end)
    U.guildZenialOnly=H.checkbox(U.guildMembers,tr('With addon'),0,-20,CHECK_W,function(self)U.SetGuildFilter('zenial',self:GetChecked()==true)end)
    U.guildNoZenial=H.checkbox(U.guildMembers,tr('Without addon'),0,-20,CHECK_W,function(self)U.SetGuildFilter('noZenial',self:GetChecked()==true)end)
    U.guildOldOnly=H.checkbox(U.guildMembers,tr('Addon outdated'),0,-20,CHECK_W,function(self)U.SetGuildFilter('old',self:GetChecked()==true)end)
    U.guildMemberList=H.list(U.guildMembers,0,-22,600,300)
    -- Menu of a member (right click): the addon's usual selector list, opened by the click and anchored to the row.
    U.guildMenu=H.selector(U.guildMembers,'',0,0,170,{},menuChoice,function(value)return tr(MENU_LABELS[value]or value)end)
    U.guildMenu.caption:Hide();U.guildMenu.button:Hide();U.guildMenu:SetPopupWidth(170)
    U.guildDates=CreateFrame('Frame',nil,page)
    U.guildDateList=H.list(U.guildDates,0,0,600,300)
    U.guildDateCreate=H.button(U.guildDates,'Create guild appointment',0,0,230,function()U.NewGuildEvent()end,'primary')
    if U.GuildEventReasonTooltip then U.GuildEventReasonTooltip(U.guildDateCreate)end
    U.guildDateNote=oneLine(K.Text(U.guildDates,'','body','textSoft'));U.guildDateNote:SetHeight(26);U.guildDateNote:SetJustifyH('LEFT')
    U.BuildGuildEventViews(page,helpers)
    buildActivity(page)
    if U.BuildGuildHelp then U.BuildGuildHelp(page,helpers)end
    if U.BuildGuildAttune then U.BuildGuildAttune(page,helpers)end
    if U.BuildGuildVault then U.BuildGuildVault(page,helpers)end
    U.guildEmpty=K.EmptyState(page,{icon='members',title='',hint='',width=520})
    U.LayoutGuild()
    U.guildOverview:Hide();U.guildMembers:Hide();U.guildDates:Hide();U.guildActivity:Hide();if U.guildHelp then U.guildHelp:Hide()end;if U.guildAttune then U.guildAttune:Hide()end;if U.guildVault then U.guildVault:Hide()end;U.guildEmpty:Hide()
    if type(C_Calendar)=='table'and CreateFrame then
        local f=CreateFrame('Frame');U.guildCalendarEvents=f
        if pcall(f.RegisterEvent,f,'CALENDAR_UPDATE_EVENT_LIST')then f:SetScript('OnEvent',function()U.OnGuildCalendarEvent()end)end
    end
end
return U

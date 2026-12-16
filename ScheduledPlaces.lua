-- Entries (places) of the organizer's events: players without an application. They stay on this client (nothing about them
-- is sent; the counts of an event only show fewer free places), never overbook a role and are used by teams, guests and
-- substitutes. The data and the limits live in ScheduledGroups.lua; this file holds what the organizer does with them.
local Z,L,A,S=ZenialCommunity,ZenialCommunity.Logic,ZenialCommunity.Adapter,ZenialCommunity.ScheduledGroups
if type(S)~='table'or type(S.internal)~='table'then return end
local I=S.internal
local ROLE_ORDER={'TANK','HEALER','DAMAGER'}
local function trim(v)return type(v)=='string'and(v:match('^%s*(.-)%s*$')or'')or v end
local function isSelf(name)
    local mine=Z.me and Z.me.target;local key=L.Identity(name)
    return key~=nil and mine~=nil and key==L.Identity(mine)or Z.ResolvePeerKey(name)==Z.me.key
end
S.IsSelf=isSelf
-- An event whose entries may be changed: an own one that is open and has not begun.
local function open(eventID)
    local e=S.GetOwned(eventID)
    if not e or not I.editable()or e.status~='OPEN'and e.status~='DRAFT'or A.Now()>=e.startsAt then return nil end
    e.places=e.places or{};return e
end
local function changed(e)
    local ok,why=I.bump(e,false);if not ok then return false,why end;return true
end
local function free(e,role)return e.roleSlots[role]-S.Counts(e)[role]end
-- Invitations of the event (e.invited, see ScheduledGroups.lua): a person is added with role and kind; one who was removed before is
-- invited again by an explicit entry. At the limit a 'removed' mark makes room; without one nobody is added (false).
local function addInvite(e,key,name,role,kind)
    e.invited=e.invited or{}
    local at,current=S.FindInvite(e,key)
    -- Entered again: role and kind are renewed and the invitation goes out again (nothing arrived for the new entry yet).
    if type(current)=='table'then current.name=name;current.role=role;current.kind=kind;current.seen=nil;current.gen=(current.gen or 0)+1;return true end
    local before=at~=nil and current=='removed';if before then e.invited[at]=nil end
    local n=0;for _ in pairs(e.invited)do n=n+1 end
    if n>=S.MAX_INVITED then
        local victim;for k,v in pairs(e.invited)do if v=='removed'and(not victim or k<victim)then victim=k end end
        if not victim then return false end;e.invited[victim]=nil
    end
    e.invited[key]={name=name,role=role,kind=kind,sent=before or nil};return true -- invited before: taking it back has to be told
end
-- The kind of an entry as a short word for the lists.
function S.PlaceTag(place)
    return place.from=='GUEST'and'Guest'or place.kind=='SUB'and'Substitute'or'Core'
end
-- Reserved places for the core players of a team (called while an event is made). Returns true; a notice when the team is gone
-- (the event gets no places); nil and a message when a role has too few places.
function S.SeedTeam(e,teamID)
    local P=Z.PlannerTeams;local team=P and P.Get(teamID)
    if not team then return true,nil,'The team no longer exists. The event has no reserved places.'end
    local need={TANK=0,HEALER=0,DAMAGER=0};if e.organizerRole~=''then need[e.organizerRole]=1 end
    local core={}
    for _,m in ipairs(team.members)do if m.kind=='CORE'and not isSelf(m.name)then core[#core+1]=m;need[m.role]=need[m.role]+1 end end
    for role,amount in pairs(need)do if amount>e.roleSlots[role]then return nil,'Not enough places for the team. Raise the places or choose another team.'end end
    local places,coreKeys={},{}
    -- Everybody of the team (core and substitutes) except the organizer is invited.
    e.invited={}
    for _,m in ipairs(team.members)do
        local key=Z.ResolvePeerKey(m.name)
        if key and key~=Z.me.key and not isSelf(m.name)then addInvite(e,key,m.name,m.role,m.kind)end
    end
    for _,m in ipairs(core)do
        local key=Z.ResolvePeerKey(m.name)
        if key and key~=Z.me.key and not places[key]then coreKeys[key]=true;places[key]={name=m.name,classFile=m.classFile,role=m.role,state='RESERVED',from='TEAM',kind='CORE'}end
    end
    e.places=places;e.teamID=teamID;e.teamCore=coreKeys;return true
end
-- Enters a player. input = {name, classFile, role}; opts = {from='GUEST'|'TEAM', kind=...}. The entry starts as reserved.
function S.AddPlace(eventID,input,opts)
    local e=open(eventID);if not e then return false,'Scheduled event changed or is no longer editable.'end
    opts=opts or{}
    if type(input)~='table'or not L.Text(trim(input.name),113)then return false,'Player data is invalid.'end
    local name=trim(input.name);local key=Z.ResolvePeerKey(name)
    if not key or not L.Identity(name)then return false,'Player data is invalid.'end
    if key==Z.me.key or isSelf(name)then return false,'This player is the organizer.'end
    local place=I.cleanPlace(key,{name=name,classFile=input.classFile,role=input.role,state='RESERVED',from=opts.from or'GUEST',kind=opts.kind},Z.me.key)
    if not place then return false,'Player data is invalid.'end
    if S.FindPlace(e,key)then return false,'This player is already entered.'end
    local p=e.participants[key];if p and I.activeApp(p)then return false,'This player has already applied.'end
    if S.PlaceCount(e)>=S.MAX_PLACES or S.ActiveCount(e)+S.PlaceCount(e)>=S.MAX_PARTICIPANTS then return false,'No more than 40 players.'end
    if free(e,place.role)<1 then return false,'This role has no free place.'end
    local ok,why=changed(e);if not ok then return false,why end
    e.places[key]=place;addInvite(e,key,place.name,place.role,place.from=='GUEST'and'GUEST'or place.kind or'CORE');return true,key
end
-- Reserved, confirmed, waiting list, declined. A reserved or confirmed entry takes a place of its role.
function S.PlaceDecide(eventID,key,state)
    local e=open(eventID);if not e then return false,'Scheduled event changed or is no longer editable.'end
    local _,place=S.FindPlace(e,key);if not place or not I.placeStates[state]then return false,'Player not known.'end
    if place.state==state then return false,'Participant already has this status.'end
    if I.placeCounts[state]and not I.placeCounts[place.state]and free(e,place.role)<1 then return false,'This role is already full. Use the waitlist.'end
    local ok,why=changed(e);if not ok then return false,why end
    place.state=state;return true
end
function S.CanPlaceDecide(eventID,key,state)
    local e=S.GetOwned and S.GetOwned(eventID)or S.store.owned[eventID];if not e or e.status~='OPEN'and e.status~='DRAFT'or A.Now()>=e.startsAt then return false end
    local _,place=S.FindPlace(e,key);if not place or place.state==state or not I.placeStates[state]then return false end
    if I.placeCounts[state]and not I.placeCounts[place.state]and free(e,place.role)<1 then return false end
    return true
end
-- The invitation of a player is taken back: if one was ever sent (or he took part) the mark 'removed' stays so that he is told once;
-- an invitation that never went out (a typo) is deleted without a trace.
local function takeBack(e,key)
    local at,invite=S.FindInvite(e,key)
    if type(invite)~='table'then return false end
    if invite.sent or e.participants[key]then e.invited[at]='removed'else e.invited[at]=nil end
    return true
end
function S.PlaceRemove(eventID,key)
    local e=open(eventID);if not e then return false,'Scheduled event changed or is no longer editable.'end
    local at,place=S.FindPlace(e,key)
    if not place then return S.TakeBackInvite(eventID,key)end
    local ok,why=changed(e);if not ok then return false,why end
    -- Taking the entry away takes the invitation back (the player is told that it is off).
    takeBack(e,key)
    e.places[at]=nil;return true
end
-- Takes back an invitation only: no place and no application is touched.
function S.TakeBackInvite(eventID,key)
    local e=open(eventID);if not e then return false,'Scheduled event changed or is no longer editable.'end
    if not takeBack(e,key)then return false,'Player not known.'end
    I.changed();return true
end
-- Gives back every place that was only reserved; returns how many.
function S.ReleaseReserved(eventID)
    local e=open(eventID);if not e then return nil,'Scheduled event changed or is no longer editable.'end
    local list={};for at,p in pairs(e.places)do if p.state=='RESERVED'then list[#list+1]=at end end
    if#list==0 then return 0 end
    local ok,why=changed(e);if not ok then return nil,why end
    for _,at in ipairs(list)do e.places[at]=nil;if e.teamCore then e.teamCore[at]=nil end end;return#list
end
function S.ReservedCount(e)
    local n=0;for _,p in pairs(e and e.places or{})do if p.state=='RESERVED'then n=n+1 end end;return n
end
-- Whether a core player of the team is missing: no entry, a declined one, or an application that was withdrawn or declined.
local function coreAbsent(e,m)
    local key=Z.ResolvePeerKey(m.name);if not key then return false end
    local p=e.participants[key];if p and I.activeApp(p)then return false end
    local _,place=S.FindPlace(e,key)
    if place then return place.state=='DECLINED'end
    return true
end
local function substituteFree(e,m)
    local key=Z.ResolvePeerKey(m.name);if not key or key==Z.me.key then return false end
    local p=e.participants[key];if p and I.activeApp(p)then return false end
    local _,place=S.FindPlace(e,key)
    return place==nil or place.state=='WAITLIST'
end
-- A substitute for a place that became free: the first one of the same role, for each such role. The organizer decides.
function S.Suggestions(e)
    local P=Z.PlannerTeams;local team=e and e.teamID and P and P.Get(e.teamID);local out={}
    if not team or e.status~='OPEN'or A.Now()>=e.startsAt or e.ownerKey~=Z.me.key then return out end
    local used=S.Counts(e)
    for _,role in ipairs(ROLE_ORDER)do
        if used[role]<e.roleSlots[role]then
            local absent=false;for _,m in ipairs(team.members)do if m.kind=='CORE'and m.role==role and not isSelf(m.name)and e.teamCore and e.teamCore[Z.ResolvePeerKey(m.name)or'']and coreAbsent(e,m)then absent=true;break end end
            if absent then for _,m in ipairs(team.members)do if m.kind=='SUB'and m.role==role and substituteFree(e,m)then out[#out+1]={role=role,member=m};break end end end
        end
    end
    return out
end
-- The people of an own event in the order of the lists: organizer, substitute suggestions, open applications, then everybody else by
-- role and name (applications and entries mixed), declined and withdrawn ones last. Items: {kind='ORG'|'SUG'|'PART'|'PLACE', key, name, role, ...}.
function S.OrderedPeople(e)
    local out={}
    if not e then return out end
    if e.organizerRole~=''then out[#out+1]={kind='ORG',name=Z.me.target or'',role=e.organizerRole}end
    for _,s in ipairs(S.Suggestions(e))do out[#out+1]={kind='SUG',name=s.member.name,role=s.role,member=s.member}end
    local rest={};local roleAt={TANK=1,HEALER=2,DAMAGER=3}
    local function add(item,group)item.group=group;item.sort=string.lower(item.name or'');item.roleAt=roleAt[item.role]or 4;rest[#rest+1]=item end
    for key,p in pairs(e.participants or{})do
        local c=Z.db.contacts[key];local name=c and c.target or p.target or key
        local ended=p.state=='DECLINED'or p.state=='WITHDRAWN'
        add({kind='PART',key=key,name=name,role=p.role,state=p.state,data=p},ended and 3 or p.state=='REQUESTED'and 1 or 2)
    end
    for key,pl in pairs(e.places or{})do add({kind='PLACE',key=key,name=pl.name,role=pl.role,state=pl.state,data=pl},pl.state=='DECLINED'and 3 or 2)end
    -- Invited, but with neither a place nor an application (a substitute, a guest not entered): a row at the end, unless the
    -- substitute suggestions above already show the person.
    local suggested={};for _,item in ipairs(out)do if item.kind=='SUG'and item.member then suggested[L.Identity(item.member.name)or'']=true end end
    for key,inv in pairs(e.invited or{})do
        if type(inv)=='table'and not e.participants[key]and not(e.places and e.places[key])and not suggested[L.Identity(inv.name)or'']then
            local classFile;for _,m in ipairs(Z.PlannerTeams and Z.PlannerTeams.Get(e.teamID or'')and Z.PlannerTeams.Get(e.teamID).members or{})do if L.Identity(m.name)==L.Identity(inv.name)then classFile=m.classFile end end
            add({kind='INV',key=key,name=inv.name,role=inv.role,state='INVITED',data=inv,classFile=classFile},4)
        end
    end
    table.sort(rest,function(a,b)
        if a.group~=b.group then return a.group<b.group end
        if a.roleAt~=b.roleAt then return a.roleAt<b.roleAt end
        if a.sort~=b.sort then return a.sort<b.sort end
        return tostring(a.key)<tostring(b.key)
    end)
    for _,item in ipairs(rest)do out[#out+1]=item end
    return out
end
-- Takes the suggested substitute in: reserved, with one click.
function S.UseSubstitute(eventID,name)
    local e=open(eventID);if not e then return false,'Scheduled event changed or is no longer editable.'end
    local found
    for _,s in ipairs(S.Suggestions(e))do if L.Identity(s.member.name)==L.Identity(name)then found=s;break end end
    if not found then return false,'This substitute is not available.'end
    local key=Z.ResolvePeerKey(found.member.name);local _,place=S.FindPlace(e,key)
    if place then return S.PlaceDecide(eventID,key,'RESERVED')end
    return S.AddPlace(eventID,{name=found.member.name,classFile=found.member.classFile,role=found.member.role},{from='TEAM',kind='SUB'})
end
-- The confirmed entries (for "Invite all confirmed"), sorted by key: list of {key=, place=}.
function S.ConfirmedPlaces(e)
    local keys={};for at,p in pairs(e and e.places or{})do if p.state=='CONFIRMED'then keys[#keys+1]=at end end;table.sort(keys)
    local out={};for _,at in ipairs(keys)do out[#out+1]={key=at,place=e.places[at]}end;return out
end

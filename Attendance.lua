-- Raid night and attendance of the planner (step 4a). The client of the organizer holds the start, every boss kill and the end of
-- an own event and rates who came. Kept on this character (Z.db.attendance), never exported. Nothing in here sends anything: the
-- finished nights of guild events (scope GUILD) are shared by AttendanceShare.lua (officers, and each member's own rating); nights
-- of the scopes ALL, TEAM and ADHOC (a guild raid without an appointment) never leave this character. Overview and PersonNights
-- also take in the nights officers received. Each night also keeps the blue and epic loot of the raid (never shared).
-- A night lives on its own: it copies the plan of the event while it runs and stays when the event is cleaned up.
local Z,L,A,S=ZenialCommunity,ZenialCommunity.Logic,ZenialCommunity.Adapter,ZenialCommunity.ScheduledGroups
local V={VERSION=1,WEEKS=26,MAX_NIGHTS=150,MAX_PEOPLE=80,MAX_KILLS=40,
    EARLY=1800,MANUAL_EARLY=7200,LATE=600,LEFT=900,AWAY=1200,GRACE=3*3600,DUPLICATE=120,GAP=180,
    IDLE=15,ACTIVE=60,ROSTER_GAP=5,OVERVIEW_WEEKS=8,MAX_LOOT=200,LOOT_BOSS=300,ADHOC_AWAY=900,ADHOC_MIN=5,revision=0};Z.Attendance=V
local DAY=86400
local TIME_MAX=4102444799
-- Every change of what a finished night says counts up; stamps tells which night it was (the sharing recomputes only that one).
V.stamps={}
function V.Touch(id)V.revision=V.revision+1;V.stamps[id]=V.revision end
local PLANS={CONFIRMED=true,RESERVED=true,WAITLIST=true,DECLINED=true,WITHDRAWN=true}
local SETS={PRESENT=true,LATE=true,LEFT=true,ABSENT=true,EXCUSED=true}
local ROLES={TANK=true,HEALER=true,DAMAGER=true}
local SCOPES={ALL=true,GUILD=true,TEAM=true,ADHOC=true}
local PARTICIPANT_PLAN={CONFIRMED='CONFIRMED',WAITLIST='WAITLIST',REQUESTED='WAITLIST',DECLINED='DECLINED',WITHDRAWN='WITHDRAWN'}
local function int(v,lo,hi)return L.Int(v,lo,hi)end
local function classOK(v)return v==nil or type(v)=='string'and#v<=16 and v:match('^%u[%u_]*$')~=nil end
local function count(t)local n=0;for _ in pairs(t or{})do n=n+1 end;return n end
local function sortedKeys(t)local out={};for key in pairs(t)do if type(key)=='string'then out[#out+1]=key end end;table.sort(out);return out end
local function inCombat()return A.Call(InCombatLockdown)==true end
-- The name part of a player key ("realm@faction@name"): two spellings of a scope are one person.
local function nameKey(key)return(key:match('^.*@(.*)$'))or key end
V.NameKey=nameKey
local function empty()return{version=V.VERSION,nights={}}end

-- ---------------------------------------------------------------------------------------------
-- Saved data: strict, entry by entry, never an error
-- ---------------------------------------------------------------------------------------------
local function cleanPerson(key,p)
    if not L.ValidIdentityKey(key)or type(p)~='table'or not L.Text(p.name,113)then return nil end
    if not classOK(p.classFile)or p.role~=nil and not ROLES[p.role]or p.plan~=nil and not PLANS[p.plan]or p.set~=nil and not SETS[p.set]then return nil end
    local out={name=p.name,classFile=p.classFile,role=p.role,plan=p.plan,set=p.set}
    if p.guest==true then out.guest=true elseif p.guest~=nil then return nil end
    if p.lead==true then out.lead=true elseif p.lead~=nil then return nil end
    if p.first~=nil then
        if not int(p.first,1,TIME_MAX)or not int(p.last,p.first,TIME_MAX)then return nil end
        out.first,out.last=p.first,p.last
    elseif p.last~=nil then return nil end
    local bosses=p.bosses or 0
    if not int(bosses,0,V.MAX_KILLS)then return nil end
    if bosses>0 then out.bosses=bosses end
    return out
end
-- What goes first when a night would hold more than 80 people: the leader, then everybody seen or planned.
local function keepOrder(key,p)
    local rank=p.lead and 0 or p.first and 1 or(p.plan=='CONFIRMED'or p.plan=='RESERVED')and 2 or p.plan=='WAITLIST'and 3 or 4
    return rank
end
local function cleanLoot(e)
    if type(e)~='table'or not int(e.item,1,10000000)or not L.Text(e.who,113)or not int(e.t,1,TIME_MAX)then return nil end
    if e.boss~=nil and not int(e.boss,1,1000000)then return nil end
    local qty=e.n==nil and 1 or e.n
    if not int(qty,1,1000)then return nil end
    return{item=e.item,who=e.who,t=e.t,boss=e.boss,n=qty}
end
local function cleanNight(id,n)
    if type(n)~='table'or n.eventID~=id or not L.Text(id,32)or not L.Text(n.activity,64)then return nil end
    if not int(n.startsAt,1,TIME_MAX)or not int(n.endsAt,n.startsAt,TIME_MAX)or not int(n.begin,1,TIME_MAX)then return nil end
    if n.scope~=nil and not SCOPES[n.scope]or n.scopeGuild~=nil and not L.Text(n.scopeGuild,64)then return nil end
    if n.teamID~=nil and not L.Text(n.teamID,32)or n.teamName~=nil and not L.Text(n.teamName,32)then return nil end
    if n.finish~=nil and not int(n.finish,n.begin,TIME_MAX)then return nil end
    if n.started~=nil and n.started~='AUTO'and n.started~='MANUAL'then return nil end
    local ended=n.ended;if ended~=nil and ended~='AUTO'and ended~='MANUAL'then return nil end
    if n.finish~=nil and ended==nil then ended='MANUAL'elseif n.finish==nil then ended=nil end
    for _,field in ipairs({'inst','seen','out'})do if n[field]~=nil and not int(n[field],1,TIME_MAX)then return nil end end
    local out={eventID=id,activity=n.activity,startsAt=n.startsAt,endsAt=n.endsAt,scope=n.scope,scopeGuild=n.scopeGuild,teamID=n.teamID,teamName=n.teamName,
        begin=n.begin,finish=n.finish,started=n.started,ended=ended,inst=n.inst,seen=n.seen,out=n.out,kills={},people={},loot={}}
    if type(n.kills)=='table'then
        local list={}
        for _,k in ipairs(n.kills)do
            if type(k)=='table'and int(k.id,1,1000000)and int(k.t,1,TIME_MAX)and(k.n==nil or L.Text(k.n,40))then list[#list+1]={id=k.id,t=k.t,n=k.n}end
        end
        table.sort(list,function(a,b)if a.t~=b.t then return a.t<b.t end;return a.id<b.id end)
        for i=1,math.min(#list,V.MAX_KILLS)do out.kills[i]=list[i]end
    end
    if type(n.loot)=='table'then
        local list={}
        for _,e in ipairs(n.loot)do local entry=cleanLoot(e);if entry then list[#list+1]=entry end end
        table.sort(list,function(a,b)
            if a.t~=b.t then return a.t<b.t end
            if a.item~=b.item then return a.item<b.item end
            return a.who<b.who
        end)
        for i=1,math.min(#list,V.MAX_LOOT)do out.loot[i]=list[i]end
    end
    if type(n.people)=='table'then
        local list={}
        for _,key in ipairs(sortedKeys(n.people))do
            local person=cleanPerson(key,n.people[key]);if person then list[#list+1]={key=key,p=person,rank=keepOrder(key,person)}end
        end
        table.sort(list,function(a,b)if a.rank~=b.rank then return a.rank<b.rank end;return a.key<b.key end)
        for i=1,math.min(#list,V.MAX_PEOPLE)do out.people[list[i].key]=list[i].p end
    end
    return out
end
-- Weeks and number: the oldest nights fall away; a running night never does.
local function prune(store,now)
    local list={}
    for id,n in pairs(store.nights)do list[#list+1]={id=id,n=n}end
    if now and now>0 then
        local cutoff=now-V.WEEKS*7*DAY
        for _,row in ipairs(list)do if row.n.finish and row.n.begin<cutoff then store.nights[row.id]=nil;V.Touch(row.id)end end
    end
    list={}
    for id,n in pairs(store.nights)do list[#list+1]={id=id,n=n}end
    if #list>V.MAX_NIGHTS then
        table.sort(list,function(a,b)
            local ra,rb=a.n.finish==nil,b.n.finish==nil
            if ra~=rb then return ra end
            if a.n.begin~=b.n.begin then return a.n.begin>b.n.begin end
            return a.id<b.id
        end)
        for i=V.MAX_NIGHTS+1,#list do store.nights[list[i].id]=nil end
        V.revision=V.revision+1
    end
end
-- A newer schema is left alone (nil); data that is no table at all is replaced.
function V.Normalize(raw,now)
    if raw==nil then return empty()end
    if type(raw)~='table'then return empty(),'invalid'end
    if raw.version~=V.VERSION then return nil,'unsupported'end
    local out=empty()
    if type(raw.nights)~='table'then return out,'invalid'end
    local bad=false
    for _,id in ipairs(sortedKeys(raw.nights))do
        local night=cleanNight(id,raw.nights[id]);if night then out.nights[id]=night else bad=true end
    end
    for key in pairs(raw.nights)do if type(key)~='string'then bad=true end end
    prune(out,now)
    return out,bad and'invalid'or nil
end
function V.Initialize()
    V.store,V.loadError=nil,nil
    if not Z.db then return end
    V.store,V.loadError=V.Normalize(Z.db.attendance,A.Now());if V.store then Z.db.attendance=V.store end
    V.running,V.pending,V.nextTick,V.nextRoster=nil,false,0,0
    V.revision=V.revision+1;V.stamps={}
end
local function usable()return V.store~=nil and A.Now()>0 end
local function changed()if Z.MarkDirty then Z.MarkDirty('scheduled')end end
function V.Get(eventID)return V.store and eventID and V.store.nights[eventID]or nil end
-- The running night (not finished). A saved count of more than one is an old error: the newest wins.
function V.Running()
    local store=V.store;if not store then return nil end
    local cached=V.running and store.nights[V.running]
    if cached and not cached.finish then return cached end
    local best
    for _,n in pairs(store.nights)do if not n.finish and(not best or n.begin>best.begin)then best=n end end
    V.running=best and best.eventID or nil
    return best
end
function V.List()
    local out={}
    for _,n in pairs(V.store and V.store.nights or{})do out[#out+1]=n end
    table.sort(out,function(a,b)if a.begin~=b.begin then return a.begin>b.begin end;return a.eventID>b.eventID end)
    return out
end

-- ---------------------------------------------------------------------------------------------
-- The plan of the event and the people of the group
-- ---------------------------------------------------------------------------------------------
local function nameFromKey(key)
    return(nameKey(key):gsub('(%a)([%w]*)',function(a,b)return a:upper()..b end))
end
local function peerClass(key)
    local peer=Z.db and Z.db.peers and Z.db.peers[key];local class=peer and type(peer.presence)=='table'and peer.presence.classFile
    return classOK(class)and class or nil
end
-- key -> {plan,role,name,classFile,guest} for everybody the event holds (the organizer is not among them).
local function planFor(e)
    local plans,me={},Z.me and Z.me.key
    for key,p in pairs(e.places or{})do
        if key~=me and type(p)=='table'and PLANS[p.state]then
            plans[key]={plan=p.state,role=ROLES[p.role]and p.role or nil,name=p.name,classFile=classOK(p.classFile)and p.classFile or nil,guest=p.from=='GUEST'or nil}
        end
    end
    for key,p in pairs(e.participants or{})do
        local plan=type(p)=='table'and PARTICIPANT_PLAN[p.state]
        -- Signed off by a change of the event, not by himself: he has not cancelled.
        if plan=='WITHDRAWN'and p.reason=='CHANGED'then plan='WAITLIST'end
        if plan and key~=me then
            local contact=Z.db and Z.db.contacts and Z.db.contacts[key]
            local name=contact and L.Text(contact.target,113)and contact.target or nameFromKey(key)
            local at=key;for other in pairs(plans)do if nameKey(other)==nameKey(key)then at=other end end
            local old=plans[at];plans[at]=nil
            plans[key]={plan=plan,role=ROLES[p.role]and p.role or nil,name=old and old.name or name,classFile=peerClass(key)or old and old.classFile,guest=old and old.guest}
        end
    end
    return plans
end
V.PlanFor=planFor
local function index(night)local ix={};for key in pairs(night.people)do ix[nameKey(key)]=key end;return ix end
-- Room for one more person: an unplanned or cancelled person nobody saw makes way.
local function makeRoom(night)
    if count(night.people)<V.MAX_PEOPLE then return true end
    local victim,rank
    for key,p in pairs(night.people)do
        local r=keepOrder(key,p)
        if r>=4 and(not victim or r>rank or r==rank and key>victim)then victim,rank=key,r end
    end
    if victim then night.people[victim]=nil;return true end
    return false
end
-- Takes the plan of the event over: late cancellations and confirmations count until the end.
function V.Sync(night,e)
    e=e or S and S.GetOwned(night.eventID);if not e then return false end
    local plans=planFor(e);local ix=index(night);local planned={}
    for _,key in ipairs(sortedKeys(plans))do
        local info=plans[key];local at=ix[nameKey(key)]or key;local p=night.people[at]
        if not p and makeRoom(night)then
            p={name=info.name,classFile=info.classFile,role=info.role};night.people[at]=p;ix[nameKey(at)]=at
        end
        if p then
            planned[at]=true
            p.plan,p.guest=info.plan,info.guest
            if info.role then p.role=info.role end
            if not p.classFile and info.classFile then p.classFile=info.classFile end
            if not p.first and L.Text(info.name,113)then p.name=info.name end
        end
    end
    for key,p in pairs(night.people)do
        if p.lead then
            local role=e.organizerRole;if ROLES[role]then p.role=role end
        elseif not planned[key]then
            p.plan,p.guest=nil,nil
            if not p.first then night.people[key]=nil end
        end
    end
    return true
end
-- Not stored: the planned people of an event that has not begun, in the shape of a night.
function V.Preview(e)
    local night={eventID=e.id,activity=e.activity,startsAt=e.startsAt,endsAt=e.endsAt,scope=e.scope,scopeGuild=e.scopeGuild,teamID=e.teamID,kills={},people={},preview=true}
    local team=e.teamID and Z.PlannerTeams and Z.PlannerTeams.Get(e.teamID);if team then night.teamName=team.name end
    V.Sync(night,e)
    return night
end
local function instanceKind()
    if type(GetInstanceInfo)~='function'then return nil end
    local _,kind=A.Call(GetInstanceInfo);return kind
end
local function inGroup()return(A.Call(GetNumGroupMembers)or 0)>=2 end
local function inRaidInstance()
    local kind=instanceKind()
    return(kind=='party'or kind=='raid')and inGroup()
end
V.InInstance=inRaidInstance
-- After the end or the deletion of a night no new night without appointment starts until the leader has left the instance or the
-- group (nothing to lock when he is out already).
local function lockAdhoc()V.adhocLock=(inGroup()and instanceKind()=='raid')or nil end
-- Everybody of the group (the player first), with the connection state.
local function readGroup()
    local out,units={},{}
    local total=A.Call(GetNumGroupMembers)or 0
    if total>=2 then
        if A.Call(IsInRaid)==true then for i=1,total do units[#units+1]='raid'..i end
        else units[1]='player';for i=1,total-1 do units[#units+1]='party'..i end end
    else units[1]='player' end
    for _,unit in ipairs(units)do
        local key,full,realm=A.UnitIdentity(unit)
        if key and L.Text(full,113)then
            local faction=A.Call(UnitFactionGroup,unit)or Z.me and Z.me.faction
            local scoped=L.ScopeKey(full,realm,faction)or key
            local _,class=A.Call(UnitClass,unit);local role=A.Call(UnitGroupRolesAssigned,unit)
            local me=unit=='player'or Z.me and scoped==Z.me.key or false
            out[#out+1]={key=me and Z.me and Z.me.key or scoped,name=full,classFile=classOK(class)and class or nil,role=ROLES[role]and role or nil,
                connected=me or A.Call(UnitIsConnected,unit)~=false,me=me}
        end
    end
    return out
end
V.ReadGroup=readGroup
local function touch(night,ix,member,now,kill,lead)
    local at=ix[nameKey(member.key)]or member.key;local p=night.people[at]
    if not p then
        if not makeRoom(night)then return end
        p={name=member.name,classFile=member.classFile,role=member.role,lead=lead or nil};night.people[at]=p;ix[nameKey(at)]=at
    end
    if not p.classFile and member.classFile then p.classFile=member.classFile end
    if not p.role and member.role then p.role=member.role end
    if not p.first then p.first=now end
    if now>(p.last or 0)then p.last=now end
    if p.last<p.first then p.last=p.first end
    if kill then p.bosses=math.min(V.MAX_KILLS,(p.bosses or 0)+1)end
end
-- Reads the group and marks everybody who is in it and connected. The player himself always counts.
local function readInto(night,now,kill)
    local e=S and S.GetOwned(night.eventID);if e and not night.finish then V.Sync(night,e)end
    local ix=index(night);local sawMe=false
    for _,member in ipairs(readGroup())do
        if member.connected then
            if member.me then sawMe=true end
            touch(night,ix,member,now,kill,member.me)
        end
    end
    if not sawMe and Z.me and Z.me.key and L.Text(Z.me.target,113)then
        local _,class=A.Call(UnitClass,'player')
        touch(night,ix,{key=Z.me.key,name=Z.me.target,classFile=classOK(class)and class or nil},now,kill,true)
    end
    local lead=night.people[Z.me and Z.me.key]or nil
    if lead then lead.lead=true;if e and ROLES[e.organizerRole]then lead.role=e.organizerRole end end
end

-- ---------------------------------------------------------------------------------------------
-- Begin and end
-- ---------------------------------------------------------------------------------------------
local finishNight
function V.IsAdhoc(night)return night~=nil and night.scope=='ADHOC'end
function V.CanBegin(eventID,manual)
    if not usable()then return false,'Attendance data is unavailable. Data was preserved.'end
    local e=eventID and S and S.GetOwned(eventID)
    if not e or e.ownerKey~=Z.me.key or e.status~='OPEN'then return false,'This activity is no longer available.'end
    -- A guild raid without an appointment gives way to the planned night.
    local running=V.Running()
    if running and not V.IsAdhoc(running)then return false,'A raid night is already running.'end
    local night=V.store.nights[eventID]
    if night and not(night.finish and night.ended=='AUTO')then return false,'This raid night is already over.'end
    local now=A.Now()
    if now<e.startsAt-(manual and V.MANUAL_EARLY or V.EARLY)then return false,'It is too early for this event.'end
    if now>e.endsAt then return false,'This appointment has passed.'end
    return true
end
function V.Begin(eventID,how)
    local ok,why=V.CanBegin(eventID,how=='MANUAL')
    if not ok then return false,why end
    local e,now=S.GetOwned(eventID),A.Now()
    local adhoc=V.Running();if adhoc and V.IsAdhoc(adhoc)then finishNight(adhoc,nil,'AUTO')end
    local night=V.store.nights[eventID]
    if night then night.finish,night.ended,night.out=nil,nil,nil;V.Touch(eventID)
    else
        local team=e.teamID and Z.PlannerTeams and Z.PlannerTeams.Get(e.teamID)
        local scope,guild;if e.scope=='GUILD'or e.scope=='TEAM'or e.scope=='ALL'then scope=e.scope;guild=e.scope=='GUILD'and L.Text(e.scopeGuild,64)and e.scopeGuild or nil end
        night={eventID=eventID,activity=e.activity,startsAt=e.startsAt,endsAt=e.endsAt,scope=scope,scopeGuild=guild,
            teamID=L.Text(e.teamID,32)and e.teamID or nil,teamName=team and L.Text(team.name,32)and team.name or nil,
            begin=now,started=how=='AUTO'and'AUTO'or'MANUAL',kills={},people={},loot={}}
        V.store.nights[eventID]=night
    end
    night.seen=now;if inRaidInstance()then night.inst=now end
    V.running=eventID
    readInto(night,now)
    prune(V.store,now)
    V.nextTick=A.Clock()+V.ACTIVE
    changed()
    return true,night
end
finishNight=function(night,finish,how)
    local now=A.Now()
    finish=math.max(night.begin,math.min(finish or now,math.max(now,night.begin)))
    night.finish,night.ended,night.out=finish,how,nil
    V.Touch(night.eventID)
    if V.running==night.eventID then V.running=nil end
    lockAdhoc()
    V.pending=false;V.nextTick=A.Clock()+V.IDLE
    prune(V.store,now)
    changed()
    return true
end
-- By hand: one last look at the group, then the end is now, or the moment the leader left the instance, if he is outside already.
function V.End(eventID)
    local night=V.Get(eventID)
    if not night or night.finish then return false,'This raid night is already over.'end
    local now=A.Now();if now<=0 then return false,'This raid night is already over.'end
    readInto(night,now)
    local outside=night.out and not inRaidInstance()and night.inst or nil
    return finishNight(night,outside or now,'MANUAL')
end
function V.Delete(eventID)
    local night=V.Get(eventID);if not night then return false end
    V.store.nights[eventID]=nil;if V.running==eventID then V.running=nil end
    lockAdhoc()
    V.Touch(eventID)
    changed();return true
end
-- A correction of the organizer goes before the computed rating; nil takes it back.
function V.SetStatus(eventID,key,value)
    local night=V.Get(eventID);local p=night and night.people[key]
    if not p or value~=nil and not SETS[value]then return false end
    p.set=value;V.Touch(eventID);changed();return true
end

-- ---------------------------------------------------------------------------------------------
-- Rating (computed, never stored)
-- ---------------------------------------------------------------------------------------------
-- Returns the rating (PRESENT, LATE, LEFT, LATE_LEFT, ABSENT, EXCUSED, DECLINED or nil for "not listed") and the two flags.
function V.Rate(night,p)
    local set=p.set
    if set=='PRESENT'then return'PRESENT',false,false end
    if set=='LATE'then return'LATE',true,false end
    if set=='LEFT'then return'LEFT',false,true end
    if set=='ABSENT'then return'ABSENT',false,false end
    if set=='EXCUSED'then return'EXCUSED',false,false end
    if not p.first then
        if p.plan=='CONFIRMED'or p.plan=='RESERVED'then return'ABSENT',false,false end
        if p.plan=='DECLINED'or p.plan=='WITHDRAWN'then return'DECLINED',false,false end
        return nil,false,false
    end
    local late=p.first>math.max(night.startsAt,night.begin or night.startsAt)+V.LATE
    local left=night.finish~=nil and p.last<night.finish-V.LEFT
    local code=late and left and'LATE_LEFT'or late and'LATE'or left and'LEFT'or'PRESENT'
    return code,late,left
end
local function isPresent(code)return code=='PRESENT'or code=='LATE'or code=='LEFT'or code=='LATE_LEFT'end
V.IsPresent=isPresent
local function matches(night,filter)
    if filter==nil or filter=='ALL'then return true end
    if filter=='GUILD'then return night.scope=='GUILD'end
    return night.teamID==filter
end
-- Counts only if somebody besides the organizer was seen.
local function counted(night)
    for _,p in pairs(night.people)do if not p.lead and p.first then return true end end
    return false
end
-- The nights the guild officers told us (AttendanceShare.lua), for the filters ALL and GUILD only.
local function receivedNights(filter,since)
    local AS=Z.AttendanceShare
    if filter~=nil and filter~='ALL'and filter~='GUILD'or not(AS and AS.Received)then return{}end
    return AS.Received(since)
end
local function officer()local AS=Z.AttendanceShare;return AS~=nil and AS.Right and AS.Right()==true end
-- Rating of a person of an own or of a received night.
local function rateOf(night,p)
    if night.received then
        local code=p.code
        return code,code=='LATE'or code=='LATE_LEFT',code=='LEFT'or code=='LATE_LEFT'
    end
    return V.Rate(night,p)
end
-- The nights of the window: own ones, then received ones whose event the own list does not hold. Nights of a guild event count
-- the leaders too when the viewer is an officer (the organizer of a received night is always a person of it).
local function windowNights(filter,since)
    local out,seen={},{}
    for _,id in ipairs(sortedKeys(V.store and V.store.nights or{}))do
        local night=V.store.nights[id]
        if night.finish and night.begin>=since and matches(night,filter)and counted(night)then out[#out+1]={night=night,leads=night.scope=='GUILD'and officer()};seen[id]=true end
    end
    for _,night in ipairs(receivedNights(filter,since))do
        local at=night.organizerID..'|'..night.eventID
        if not seen[night.eventID]and not seen[at]then seen[at]=true;out[#out+1]={night=night,leads=true}end
    end
    return out
end
-- The people of the last weeks: how often planned or there, there, late, missing, cancelled. Sorted by attendance, then name.
function V.Overview(filter,weeks,now)
    now=now or A.Now();weeks=weeks or V.OVERVIEW_WEEKS
    local since=now-weeks*7*DAY;local by,rows={},{}
    for _,entry in ipairs(windowNights(filter,since))do
        local night=entry.night
        for _,key in ipairs(sortedKeys(night.people))do
            local p=night.people[key]
            if entry.leads or not p.lead then
                local code,late=rateOf(night,p)
                if code then
                    local who=nameKey(key);local row=by[who]
                    if not row then row={key=key,name=p.name,classFile=p.classFile,nights=0,present=0,late=0,absent=0,declined=0};by[who]=row;rows[#rows+1]=row end
                    row.key=key;if not row.classFile then row.classFile=p.classFile end
                    row.nights=row.nights+1
                    if isPresent(code)then row.present=row.present+1;if late then row.late=row.late+1 end
                    elseif code=='ABSENT'then row.absent=row.absent+1
                    else row.declined=row.declined+1 end
                end
            end
        end
    end
    for _,row in ipairs(rows)do
        local base=row.present+row.absent
        row.rate=base>0 and math.floor(row.present*100/base+0.5)or nil
    end
    table.sort(rows,function(a,b)
        if(a.rate or-1)~=(b.rate or-1)then return(a.rate or-1)>(b.rate or-1)end
        local x,y=string.lower(a.name),string.lower(b.name)
        if x~=y then return x<y end
        return a.key<b.key
    end)
    return rows
end
-- The last nights of one person in the same window (newest first): night, rating, flags. A received night names its organizer.
function V.PersonNights(key,filter,weeks,now,limit)
    now=now or A.Now();weeks=weeks or V.OVERVIEW_WEEKS
    local since=now-weeks*7*DAY;local who=nameKey(key or'');local out={}
    local list=windowNights(filter,since)
    table.sort(list,function(a,b)
        if a.night.begin~=b.night.begin then return a.night.begin>b.night.begin end
        return a.night.eventID>b.night.eventID
    end)
    for _,entry in ipairs(list)do
        local night=entry.night
        for at,p in pairs(night.people)do
            if nameKey(at)==who and(entry.leads or not p.lead)then
                local code,late,left=rateOf(night,p);if code then out[#out+1]={night=night,code=code,late=late,left=left}end
            end
        end
    end
    while#out>(limit or 12)do out[#out]=nil end
    return out
end
-- The finished nights of guild events that may be shared: scope GUILD of the guild matched by the function, planned for the given
-- time or later, with somebody besides the organizer seen. Only the identifiers; ShareNight gives one night.
function V.ShareIDs(matchGuild,since)
    local out={};if not V.store or type(matchGuild)~='function'then return out end
    for id,night in pairs(V.store.nights)do
        if night.finish and night.scope=='GUILD'and night.scopeGuild and night.startsAt>=since and matchGuild(night.scopeGuild)and counted(night)then out[#out+1]=id end
    end
    return out
end
-- One of them: each person with the final rating (after a correction); people without a rating are left out. Nothing of arrival,
-- departure or the plan.
function V.ShareNight(id)
    local night=V.store and V.store.nights[id];if not night then return nil end
    local people={}
    for _,key in ipairs(sortedKeys(night.people))do
        local p=night.people[key];local code=V.Rate(night,p)
        if code then people[#people+1]={name=p.name,classFile=p.classFile,code=code,guest=p.guest==true,lead=p.lead==true}end
    end
    return{id=id,startsAt=night.startsAt,activity=night.activity,people=people}
end
-- Teams of the saved nights (id, name), for the filter.
function V.Teams()
    local seen,out={},{}
    for _,night in pairs(V.store and V.store.nights or{})do
        if night.teamID and not seen[night.teamID]then seen[night.teamID]=true;out[#out+1]={id=night.teamID,name=night.teamName or night.teamID}end
    end
    table.sort(out,function(a,b)local x,y=string.lower(a.name),string.lower(b.name);if x~=y then return x<y end;return a.id<b.id end)
    return out
end
-- Own open events that can be run tonight: the ones of the next 24 hours (or running) without a night, plus the running night.
function V.Upcoming(now)
    now=now or A.Now();local out={}
    for id,e in pairs(S and S.store and S.store.owned or{})do
        if e.status=='OPEN'and e.ownerKey==Z.me.key and e.endsAt>=now and e.startsAt<=now+DAY then
            local night=V.store and V.store.nights[id]
            if not night or not night.finish then out[#out+1]=e end
        end
    end
    table.sort(out,function(a,b)
        local ra,rb=V.Get(a.id)~=nil,V.Get(b.id)~=nil
        if ra~=rb then return ra end
        if a.startsAt~=b.startsAt then return a.startsAt<b.startsAt end
        return a.id<b.id
    end)
    return out
end
function V.BossName(kill)
    local data=Z.RealmTickerBosses;local boss=data and data.encounters and data.encounters[kill.id]
    if boss then return Z.Locale.isGerman and boss.de or boss.en end
    return kill.n or Z.T('Boss %d',kill.id)
end

-- ---------------------------------------------------------------------------------------------
-- Loot log (blue and epic loot of everybody, read with the format strings of the game) and its export
-- ---------------------------------------------------------------------------------------------
-- The longer ("multiple") strings first: the short one would swallow "x2" into the link.
local LOOT_FORMATS={
    {'LOOT_ITEM_SELF_MULTIPLE',self=true,link=1,qty=2},{'LOOT_ITEM_PUSHED_SELF_MULTIPLE',self=true,link=1,qty=2},
    {'LOOT_ITEM_MULTIPLE',who=1,link=2,qty=3},{'LOOT_ITEM_PUSHED_MULTIPLE',who=1,link=2,qty=3},
    {'LOOT_ITEM_SELF',self=true,link=1},{'LOOT_ITEM_PUSHED_SELF',self=true,link=1},
    {'LOOT_ITEM',who=1,link=2},{'LOOT_ITEM_PUSHED',who=1,link=2},
}
-- nil while the client does not know the item (yet).
local function itemQuality(id)
    local quality=A.Call(C_Item and C_Item.GetItemQualityByID,id)
    if not L.Int(quality,0,20)then local _,_,q=A.Call(C_Item and C_Item.GetItemInfo or GetItemInfo,id);quality=q end
    return L.Int(quality,0,20)and quality or nil
end
V.ItemQuality=itemQuality
-- Quality from the colour code at the start of an item link, compared with the quality colours of the game; nil if it matches none.
-- Used only while the client does not know the item (no parsing of text).
local function hex2(v)return string.format('%02x',math.floor(math.min(1,math.max(0,v))*255+0.5))end
local function qualityFromLink(link)
    local code=type(link)=='string'and link:match('^|c%x%x(%x%x%x%x%x%x)')
    if not code then return nil end
    code=code:lower()
    for q=0,8 do
        local r,g,b=A.Call(C_Item and C_Item.GetItemQualityColor,q)
        if not(type(r)=='number'and type(g)=='number'and type(b)=='number')then
            local e=type(ITEM_QUALITY_COLORS)=='table'and ITEM_QUALITY_COLORS[q]
            if type(e)=='table'then
                if type(e.hex)=='string'and e.hex:lower():match('^|cff(%x%x%x%x%x%x)$')==code then return q end
                r,g,b=e.r,e.g,e.b
            end
        end
        if type(r)=='number'and type(g)=='number'and type(b)=='number'and hex2(r)..hex2(g)..hex2(b)==code then return q end
    end
    return nil
end
function V.ItemName(id)
    local name=A.Call(C_Item and C_Item.GetItemNameByID,id)
    if not(A.Safe(name)and type(name)=='string'and name~='')then name=A.Call(C_Item and C_Item.GetItemInfo or GetItemInfo,id)end
    return A.Safe(name)and type(name)=='string'and name~=''and name or nil
end
-- CHAT_MSG_LOOT while a night runs. Known quality below blue is dropped; an unknown one is kept and filtered when shown.
function V.OnLoot(message)
    local night=V.Running();if not night or not A.Safe(message)or type(message)~='string'then return false end
    night.loot=night.loot or{}
    if#night.loot>=V.MAX_LOOT then return false end
    for _,spec in ipairs(LOOT_FORMATS)do
        local numeric,strings=A.MatchFormat(_G[spec[1]],message)
        if numeric then
            local link=strings[spec.link];local id=type(link)=='string'and tonumber(link:match('|Hitem:(%d+)'))
            if not int(id,1,10000000)then return false end
            local who
            if spec.self then who=Z.me and Z.me.key and nameKey(Z.me.key)else who=L.Identity(strings[spec.who])end
            if not L.Text(who,113)then return false end
            local quality=itemQuality(id)or qualityFromLink(link);if quality and quality<3 then return false end
            local qty=spec.qty and numeric[spec.qty]or 1
            if not int(qty,1,1000)then return false end
            local now=A.Now();if now<=0 then return false end
            local boss
            for i=#night.kills,1,-1 do
                local k=night.kills[i]
                if k.t<=now and now-k.t<=V.LOOT_BOSS then boss=k.id;break end
            end
            night.loot[#night.loot+1]={item=id,who=who,t=now,boss=boss,n=qty}
            changed();return true
        end
    end
    return false
end
-- The loot to show: oldest first, without the items now known to be below blue.
function V.LootList(night)
    local out={}
    for _,e in ipairs(night.loot or{})do
        local quality=itemQuality(e.item)
        if quality==nil or quality>=3 then out[#out+1]={item=e.item,who=e.who,t=e.t,boss=e.boss,n=e.n or 1,quality=quality}end
    end
    return out
end
function V.PersonName(night,who)
    for key,p in pairs(night.people)do if nameKey(key)==who then return p.name end end
    return nameFromKey(who)
end
function V.LootBossName(night,id)
    if not id then return nil end
    for _,k in ipairs(night.kills)do if k.id==id then return V.BossName(k)end end
    return V.BossName({id=id})
end
local function stamp(t)
    local ST=Z.ScheduleTime;local c=ST and(ST.Local(t)or ST.UTC(t))
    if not c then return tostring(t)end
    return string.format('%04d-%02d-%02d %02d:%02d',c.year,c.month,c.day,c.hour,c.min)
end
local function cell(v)return(tostring(v or''):gsub('[;%c]',' '))end
-- Text to copy: one line per loot piece, then the rating of everybody. rateLabel turns a rating code into text (default: the code).
function V.ExportText(night,rateLabel)
    local lines={Z.T('Date time;Boss;Player;Item ID;Name')}
    for _,e in ipairs(V.LootList(night))do
        local row=table.concat({stamp(e.t),cell(V.LootBossName(night,e.boss)),cell(V.PersonName(night,e.who)),e.item,cell(V.ItemName(e.item))},';')
        for _=1,math.min(e.n,40)do lines[#lines+1]=row end
    end
    lines[#lines+1]='';lines[#lines+1]=Z.T('Name;Rating')
    local list={}
    for _,p in pairs(night.people)do local code=V.Rate(night,p);if code then list[#list+1]={name=p.name,code=code}end end
    table.sort(list,function(a,b)local x,y=string.lower(a.name),string.lower(b.name);if x~=y then return x<y end;return a.name<b.name end)
    for _,r in ipairs(list)do lines[#lines+1]=cell(r.name)..';'..cell(rateLabel and rateLabel(r.code)or r.code)end
    return table.concat(lines,'\n')
end

-- ---------------------------------------------------------------------------------------------
-- Events and tick
-- ---------------------------------------------------------------------------------------------
-- Boss kills: ENCOUNTER_END (success only) and BOSS_KILL; the second report of one kill is the same kill.
function V.OnEncounter(event,...)
    local night=V.Running();if not night or event~='ENCOUNTER_END'and event~='BOSS_KILL'then return false end
    if type(issecretvalue)=='function'and not A.Safe(...)then return false end
    local id,name,_,_,success=...
    if event=='ENCOUNTER_END'and success~=1 then return false end
    if not int(id,1,1000000)then return false end
    local now=A.Now();if now<=0 then return false end
    for _,k in ipairs(night.kills)do if k.id==id and math.abs(now-k.t)<V.DUPLICATE then return false end end
    if#night.kills>=V.MAX_KILLS then return false end
    night.kills[#night.kills+1]={id=id,t=now,n=type(name)=='string'and L.Text(name,40)and name or nil}
    readInto(night,now,true)
    return true
end
-- GROUP_ROSTER_UPDATE: a look at the group, at most every few seconds and never in combat.
function V.OnRoster()
    if not V.store then return false end
    local night=V.Running();if not night then return false end
    local clock=A.Clock()
    if clock<(V.nextRoster or 0)or inCombat()then V.pending=true;return false end
    V.nextRoster=clock+V.ROSTER_GAP;V.pending=false
    local now=A.Now();if now<=0 then return false end
    readInto(night,now);return true
end
-- A running night: the end rules, then a look at the group. Observation gaps (reload, crash) are not time spent outside.
local function step(night,now)
    local lastSeen=night.seen
    local gapped=lastSeen~=nil and now-lastSeen>V.GAP
    local window=night.endsAt+V.GRACE
    if gapped and now>=window then return finishNight(night,night.inst or lastSeen or night.begin,'AUTO')end
    if inRaidInstance()then night.inst=now;night.out=nil
    elseif night.inst then
        if not night.out or gapped then night.out=now end
    end
    night.seen=now
    if now>=window then return finishNight(night,night.inst or lastSeen or night.begin,'AUTO')end
    if night.out and now-night.out>=V.AWAY then return finishNight(night,night.inst,'AUTO')end
    if inCombat()then V.pending=true else V.nextRoster=A.Clock()+V.ROSTER_GAP;readInto(night,now)end
end
-- From 30 minutes before the start: the leader is in a group in an instance with somebody planned. Most planned people in the
-- group wins, then the nearest start.
local function autoStart(now)
    local candidates={}
    for id,e in pairs(S and S.store and S.store.owned or{})do
        if e.status=='OPEN'and e.ownerKey==Z.me.key and now>=e.startsAt-V.EARLY and now<=e.endsAt then
            local night=V.store.nights[id]
            if not night or night.finish and night.ended=='AUTO'then candidates[#candidates+1]=e end
        end
    end
    if#candidates==0 or not inRaidInstance()then return false end
    table.sort(candidates,function(a,b)return a.id<b.id end)
    local here={};for _,member in ipairs(readGroup())do if not member.me and member.connected then here[nameKey(member.key)]=true end end
    local best,bestCount
    for _,e in ipairs(candidates)do
        local n=0
        for key,info in pairs(planFor(e))do
            if(info.plan=='CONFIRMED'or info.plan=='RESERVED'or info.plan=='WAITLIST')and here[nameKey(key)]then n=n+1 end
        end
        if n>=1 and(not best or n>bestCount or n==bestCount and math.abs(e.startsAt-now)<math.abs(best.startsAt-now))then best,bestCount=e,n end
    end
    if best then return(V.Begin(best.id,'AUTO'))end
    return false
end

-- A guild raid without an appointment: the leader of a raid group inside a raid instance, no night running, at least five people
-- and two thirds of the group in the complete guild list. Starts only; the rules of the group at the start are not checked again.
-- Only the cached guild list is read (nothing is asked of the game), and nothing is decided in combat.
local function guildIdentities()
    local S2=Z.Social;local info=S2 and S2.GuildMembers and S2.GuildMembers()
    if not(info and info.loaded and info.complete==true)then return nil end
    local ids,n={},0
    for _,m in ipairs(info.members or{})do if m.id then ids[m.id]=true;n=n+1 end end
    if n==0 then return nil end
    return ids,info.guild
end
local function adhocActivity()
    local name,_,_,_,_,_,_,id=A.Call(GetInstanceInfo)
    local M=Z.PublicLFGMap;local catalogue=M and M.ActivityForInstance and M.ActivityForInstance(id)
    if L.Text(catalogue,64)then return catalogue end
    if A.Safe(name)and L.Text(name,64)then return name end
    return'Raid'
end
function V.CheckAdhoc(now)
    if not V.store or V.Running()or inCombat()then return false end
    -- After an end or a deletion nothing starts again until the leader has left the instance or the group.
    if V.adhocLock then
        if instanceKind()~='raid'or not inGroup()then V.adhocLock=nil end
        return false
    end
    -- The cheap questions first: alone or in a small group the game is not asked anything else.
    local total=A.Call(GetNumGroupMembers)or 0
    if total<V.ADHOC_MIN or instanceKind()~='raid'then return false end
    if A.Call(UnitIsGroupLeader,'player')~=true then return false end
    local ids,guild=guildIdentities();if not ids then return false end
    local mine=0
    for _,member in ipairs(readGroup())do local id=L.Identity(member.name);if id and ids[id]then mine=mine+1 end end
    if mine*3<total*2 then return false end
    local id='ADHOC-'..now;local n=1
    while V.store.nights[id]do n=n+1;id='ADHOC-'..now..'-'..n end
    local night={eventID=id,activity=adhocActivity(),startsAt=now,endsAt=now,scope='ADHOC',scopeGuild=L.Text(guild,64)and guild or nil,
        begin=now,started='AUTO',seen=now,inst=now,kills={},people={},loot={}}
    V.store.nights[id]=night;V.running=id
    readInto(night,now)
    prune(V.store,now)
    V.nextTick=A.Clock()+V.ACTIVE
    changed()
    return true
end
-- The end of such a night: the group is gone, or the leader stayed outside of the instance for 15 minutes.
local function stepAdhoc(night,now)
    local lastSeen=night.seen
    local gapped=lastSeen~=nil and now-lastSeen>V.GAP
    if not inGroup()then return finishNight(night,gapped and lastSeen or now,'AUTO')end
    if inRaidInstance()then night.inst=now;night.out=nil
    elseif night.inst then
        if not night.out or gapped then night.out=now end
    end
    night.seen=now
    if night.out and now-night.out>=V.ADHOC_AWAY then return finishNight(night,night.inst,'AUTO')end
    if inCombat()then V.pending=true else V.nextRoster=A.Clock()+V.ROSTER_GAP;readInto(night,now)end
end
-- Called every quarter second; outside a running night it costs one clock comparison, and a check every 15 seconds.
function V.Tick()
    if not V.store then return end
    local clock=A.Clock()
    if V.pending and clock>=(V.nextRoster or 0)and not inCombat()then
        V.pending=false;V.nextRoster=clock+V.ROSTER_GAP
        local night=V.Running();local now=A.Now();if night and now>0 then readInto(night,now)end
    end
    if clock<(V.nextTick or 0)then return end
    local now=A.Now()
    if now<=0 then V.nextTick=clock+V.IDLE;return end
    local night=V.Running()
    if not night then V.nextTick=clock+V.IDLE;if not autoStart(now)then V.CheckAdhoc(now)end;return end
    V.nextTick=clock+V.ACTIVE
    if V.IsAdhoc(night)then
        -- A planned night that is due takes over.
        if autoStart(now)then return end
        stepAdhoc(night,now);return
    end
    step(night,now)
end

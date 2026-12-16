-- Scheduled groups are independent of the one-slot/24h live finder. Public
-- announcements are claims; attendance is authoritative only on private routes.
local Z,L,A,T=ZenialCommunity,ZenialCommunity.Logic,ZenialCommunity.Adapter,ZenialCommunity.ScheduleTime
local S={VERSION=1,MAX_EVENTS=100,MAX_PUBLIC=10,MAX_FOLLOWING=100,MAX_PARTICIPANTS=40,MAX_ENTRIES=120,MAX_TEMPLATES=20,MAX_REMOTE=2048,HORIZON=90*86400};Z.ScheduledGroups=S
-- Carrying on: while the organizer of an event is offline, its participants (confirmed, waitlisted or with an
-- open request) repeat the public announcement so the event stays visible. They repeat only what the organizer
-- announced publicly, only for events that start within CARRY_HORIZON, and under a session that ranks below
-- every real session of the organizer (same epoch, middle part 0): whatever the organizer sends later always
-- wins. Among carried records the later session of the organizer wins, then the newer state of the event, then
-- time. "State" is the content revision and whether the event is closed; the plain revision also counts every
-- participant's change and differs between participants without anyone being out of date. A participant who
-- knows a newer state corrects one who repeats an older one (a changed or cancelled event), and the one with
-- the older state stops until the organizer has verified it again. Not a setting; players who are hidden
-- (S.Enabled) take no part.
S.CARRY_HORIZON=14*86400;S.CARRY_INTERVAL=600
-- Tombstones: a cancelled or withdrawn event keeps being announced (and carried by participants who know it from the
-- organizer) until its end plus this grace period, so that nobody revives it as open. They use the ordinary record
-- format (status CANCELLED, or the blank DRAFT form of a withdrawn event): older versions accept them as a newer
-- state of the event and stop carrying it, and never list them.
S.TOMBSTONE_GRACE=24*3600;S.REJECTED_TTL=180*86400
local PRIVATE_ACTIVITY='Private event'
-- Scope of an event: nil = the public network as before; 'GUILD' = members of the own guild only (GuildSchedule.lua); 'TEAM' =
-- the invited players of a team only (invitations and direct answers, nothing else). A guild or team event is never public
-- (e.public stays false) and never reaches ScheduledMesh. S.Published says whether an event is announced anywhere: in the
-- public network (public), in the guild (guild event) or to its invited players (team event).
function S.Published(e)return type(e)=='table'and(e.public==true or e.scope=='GUILD'and e.status~='DRAFT'and not e.guildWithdrawn or e.scope=='TEAM'and e.status~='DRAFT'and not e.teamWithdrawn)or false end
local function cleanScope(e)
    if type(e)=='table'then
        if e.scope=='GUILD'and L.Text(e.scopeGuild,64)then return'GUILD',e.scopeGuild end
        if e.scope=='TEAM'then return'TEAM'end
    end
end
-- A scope that is none of the known ones (damaged data, a later version) is never read as "public": such data is rejected.
local function scopeOK(e)
    return e.scope==nil or e.scope=='ALL' or e.scope=='TEAM' or e.scope=='GUILD' and L.Text(e.scopeGuild,64) and true or false
end
local CARRIER={CONFIRMED=true,WAITLIST=true,REQUESTED=true}
local function carriedSession(session)return type(session)=='string'and session:match('^%d+%.0%.')~=nil end
-- Orders two states of one event: positive when a is newer than b.
local function newerState(a,b)
    if a.contentRevision~=b.contentRevision then return a.contentRevision>b.contentRevision end
    return a.status~='OPEN'and b.status=='OPEN'
end
local EVENTS={DRAFT=true,OPEN=true,CANCELLED=true,FINISHED=true}
local APPS={NONE=true,REQUESTED=true,CONFIRMED=true,WAITLIST=true,DECLINED=true,WITHDRAWN=true}
local REASONS={OK=true,STALE=true,FULL=true,CLOSED=true,MISSING=true,CHANGED=true,PRIVACY=true}
local STATE_EN={DRAFT='Draft',OPEN='Open',CANCELLED='Cancelled',FINISHED='Finished',NONE='No application',REQUESTED='Requested',CONFIRMED='Confirmed',WAITLIST='Waitlisted',DECLINED='Declined',WITHDRAWN='Withdrawn',RESERVED='Reserved'}
local STATE_DE={DRAFT='Entwurf',OPEN='Offen',CANCELLED='Abgesagt',FINISHED='Beendet',NONE='Keine Anmeldung',REQUESTED='Angefragt',CONFIRMED='Bestätigt',WAITLIST='Ersatzbank',DECLINED='Abgelehnt',WITHDRAWN='Zurückgezogen',RESERVED='Vorgemerkt'}
function S.StateLabel(state)return(Z.Locale.isGerman and STATE_DE[state]or STATE_EN[state])or Z.T('Unknown')end
function S.DeliveryLabel(value)
    local labels={saved='Saved state',unknown='Unknown',querying='Verification in progress',offline='No direct route',pending='Awaiting organizer response',queued='Queued operation',verified='Verified with organizer',blocked='Blocked',unconfirmed='No confirmed response',deposited='Left with a participant; the organizer has not seen it yet',OK='Verified with organizer',STALE='Event changed; request rejected',FULL='Application limit reached',CLOSED='Registration closed',MISSING='Event unavailable',CHANGED='Scheduled event changed; apply again',PRIVACY='Publication withdrawn'}
    return Z.T(labels[value]or'Unknown')
end
local MAX=2147483646
local function count(t)local n=0;for _ in pairs(t or{})do n=n+1 end;return n end
local function id(v)return L.Text(v,32)and v:match('^%d+%.%d+$')~=nil end
local function token(owner,eventID)return owner..':'..eventID end
S.Token=token
local function validRole(value)return value=='TANK'or value=='HEALER'or value=='DAMAGER'end
-- Invitations (e.invited, only on the organizer's client): identity -> {name, role, kind CORE|SUB|GUEST, seen = content revision the
-- player has asked about, or nil}, or the word 'removed'. A received invitation is kept in the following entry as {role, kind, at}.
S.MAX_INVITED=80
local INVITE_KINDS={CORE=true,SUB=true,GUEST=true}
local function cleanInviteEntry(key,v,owner)
    if not L.ValidIdentityKey(key)or key==owner then return nil end
    if v=='removed'then return v end
    if type(v)~='table'or not L.Text(v.name,113)then return nil end
    local _,full=L.Identity(v.name);if not full or not validRole(v.role)or not INVITE_KINDS[v.kind]then return nil end
    return{name=full,role=v.role,kind=v.kind,seen=L.Int(v.seen,1,MAX)and v.seen or nil,sent=v.sent==true or nil}
end
-- An invitation nobody answered yet (no application, nothing pending): at most MAX_UNANSWERED_PER per sender and MAX_UNANSWERED in total.
S.MAX_UNANSWERED_PER=10;S.MAX_UNANSWERED=40
local function unanswered(r)return r.invited~=nil and r.state=='NONE'and(r.seq or 0)==0 and not r.pending end
-- Only invitations to events still ahead count against the limits; one whose event is over or off makes room first.
local function openInvite(r)return unanswered(r)and r.snapshot.status=='OPEN'and r.snapshot.endsAt>A.Now()end
local function cleanInvited(v)
    if type(v)~='table'or not validRole(v.role)or not INVITE_KINDS[v.kind]or not L.Int(v.at,1,4102444799)then return nil end
    return{role=v.role,kind=v.kind,at=v.at}
end
-- Entries (places): players the organizer put on an event who have no application (no ZENIAL, or not applied yet). They stay
-- with the organizer: nothing about them is ever sent; others only see fewer free places in the counts. Key = identity.
local PLACE_STATES={RESERVED=true,CONFIRMED=true,WAITLIST=true,DECLINED=true}
local PLACE_COUNTS={RESERVED=true,CONFIRMED=true}
S.MAX_PLACES=40
local function classToken(v)return v==nil or type(v)=='string'and#v<=16 and v:match('^%u[%u_]*$')~=nil end
local function cleanPlace(key,p,owner)
    if not L.ValidIdentityKey(key)or key==owner or type(p)~='table'or not L.Text(p.name,113)then return nil end
    local _,full=L.Identity(p.name);if not full or not classToken(p.classFile)or not validRole(p.role)or not PLACE_STATES[p.state]then return nil end
    if p.from=='TEAM'then if p.kind~='CORE'and p.kind~='SUB'then return nil end
    elseif p.from~='GUEST'or p.kind~=nil then return nil end
    return{name=full,classFile=p.classFile,role=p.role,state=p.state,from=p.from,kind=p.kind}
end
local function roles(r)return type(r)=='table'and L.Int(r.TANK,0,40)and L.Int(r.HEALER,0,40)and L.Int(r.DAMAGER,0,40)and r.TANK+r.HEALER+r.DAMAGER>=1 and r.TANK+r.HEALER+r.DAMAGER<=40 end
local function usedCounts(used,slots)
    if used==nil then return true end
    return type(used)=='table'and L.Int(used.TANK,0,slots.TANK)and L.Int(used.HEALER,0,slots.HEALER)and L.Int(used.DAMAGER,0,slots.DAMAGER)
end
local function header(e)
    return type(e)=='table'and id(e.id)and L.ValidIdentityKey(e.ownerKey)and L.Int(e.revision,1,MAX)and L.Int(e.contentRevision,1,e.revision)and EVENTS[e.status]
        and L.Text(e.activity,64,e.status=='DRAFT')and L.Text(e.note or'',192,true)and L.Int(e.startsAt,1,4102444799)and L.Int(e.endsAt,e.startsAt+900,math.min(4102444799,e.startsAt+8*3600))and roles(e.roleSlots)and usedCounts(e.used,e.roleSlots)
end
local function snapshot(e)
    local out={id=e.id,ownerKey=e.ownerKey,revision=e.revision,contentRevision=e.contentRevision,status=e.status,activity=e.activity,startsAt=e.startsAt,endsAt=e.endsAt,note=e.note or'',roleSlots={TANK=e.roleSlots.TANK,HEALER=e.roleSlots.HEALER,DAMAGER=e.roleSlots.DAMAGER}}
    out.scope,out.scopeGuild=cleanScope(e)
    if e.used then out.used={TANK=e.used.TANK,HEALER=e.used.HEALER,DAMAGER=e.used.DAMAGER}end;return out
end
local function empty()return{version=S.VERSION,owned={},following={},templates={},reminded={},reminderSeq=0}end
local function validApp(p)
    return type(p)=='table'and APPS[p.state]and p.state~='NONE'and validRole(p.role)and L.Int(p.seq,1,MAX)and L.Int(p.revision,1,MAX)
        and id(p.lastNonce)and(p.lastAction=='APPLY'or p.lastAction=='WITHDRAW')and L.Int(p.lastContentRevision,1,MAX)
        and L.Int(p.ackEventRevision or 0,0,MAX)and L.Int(p.ackAppRevision or 0,0,MAX)
end
-- Loading drops only what is invalid, entry by entry; what was dropped stays in store.rejected (at most 20) instead of
-- being overwritten. Only data that is not a table at all is replaced; a newer schema is left untouched (nil).
local MAX_REJECTED=20
local function activeApp(p)return p.state=='REQUESTED'or p.state=='CONFIRMED'or p.state=='WAITLIST'end
local function validOwned(key,e,owner)
    return header(e)and key==e.id and e.ownerKey==owner and type(e.public)=='boolean'and not(e.public and e.status=='DRAFT')
        and(e.scope==nil or e.scope=='ALL'or e.scope=='GUILD'and L.Text(e.scopeGuild,64)and not e.public or e.scope=='TEAM'and id(e.teamID)and not e.public)
        and not(e.status=='OPEN'and not e.public and e.scope~='GUILD'and e.scope~='TEAM')and L.Text(e.activity,64)and L.Int(e.createdAt,1,4102444799)and L.Int(e.updatedAt,e.createdAt,4102444799)
        and(e.organizerRole==''or validRole(e.organizerRole))and(e.organizerRole==''or e.roleSlots[e.organizerRole]>=1)
        and L.Text(e.templateID or'',32,true)and(e.templateID==''or id(e.templateID))and type(e.participants)=='table'
end
local function validParticipant(e,peer,p,owner)
    return L.ValidIdentityKey(peer)and peer~=owner and validApp(p)and p.revision<=e.revision and p.lastContentRevision<=e.contentRevision
        and(p.ackEventRevision or 0)<=e.revision and(p.ackAppRevision or 0)<=p.revision and not((e.status=='DRAFT'or e.status=='CANCELLED')and activeApp(p))
end
local function cleanProofs(list)
    local out={};if type(list)=='table'then for i=1,6 do local v=list[i];if v~=nil and id(v)then out[#out+1]=v end end end;return#out>0 and out or nil
end
local function cleanParticipant(p)
    return{proofs=cleanProofs(p.proofs),state=p.state,role=p.role,seq=p.seq,revision=p.revision,lastNonce=p.lastNonce,lastAction=p.lastAction,lastContentRevision=p.lastContentRevision,ackEventRevision=p.ackEventRevision or 0,ackAppRevision=p.ackAppRevision or 0,reason=REASONS[p.reason]and p.reason or'OK',
        target=L.Text(p.target,49)and L.Identity(p.target)and p.target or nil,via=L.ValidIdentityKey(p.via)and p.via or nil,relayedAt=L.Int(p.relayedAt,1,4102444799)and p.relayedAt or nil}
end
local function validFollow(key,r,owner)
    return type(r)=='table'and header(r.snapshot)and scopeOK(r.snapshot)and L.ValidIdentityKey(r.ownerKey)and r.ownerKey~=owner and id(r.id)and key==token(r.ownerKey,r.id)
        and r.snapshot.ownerKey==r.ownerKey and r.snapshot.id==r.id and APPS[r.state]and(r.role==''or validRole(r.role))
        and L.Text(r.operationNonce or'',32,true)and(not r.operationNonce or r.operationNonce==''or id(r.operationNonce))and L.Int(r.seq,0,MAX)and L.Int(r.acceptedSeq or 0,0,r.seq)and L.Int(r.authorityRevision or 0,0,MAX)and L.Int(r.appRevision,0,MAX)and L.Int(r.updatedAt,1,4102444799)
        and(r.pending==nil or type(r.pending)=='table'and(r.pending.action=='APPLY'or r.pending.action=='WITHDRAW')and validRole(r.pending.role)and L.Int(r.pending.seq,1,MAX)and r.pending.seq==r.seq and L.Int(r.pending.contentRevision,1,MAX)and id(r.pending.nonce))
end
-- Local reference to the entry of this event in the WoW guild calendar (GuildCalendarPublish); never sent to others.
function S.CleanCalendarRef(r)
    if type(r)~='table'or not L.Text(r.guild,64)or not L.Int(r.year,1970,2099)or not L.Int(r.month,1,12)or not L.Int(r.day,1,31)
        or not L.Int(r.hour,0,23)or not L.Int(r.min,0,59)or not L.Int(r.startsAt,1,4102444799)then return nil end
    local id=type(r.eventID)=='number'and r.eventID>=0 and r.eventID<2^53 and r.eventID==math.floor(r.eventID)and r.eventID or nil
    return{guild=r.guild,eventID=id,year=r.year,month=r.month,day=r.day,hour=r.hour,min=r.min,startsAt=r.startsAt}
end
function S.Normalize(raw,owner)
    if raw==nil then return empty()end
    if type(raw)~='table'then return empty(),'invalid'end
    if raw.version~=S.VERSION then return nil,'unsupported'end
    local out=empty();local bad,kept=false,0;local now=A.Now()
    -- Dropped data keeps the time it was dropped; after S.REJECTED_TTL it is forgotten (no time: counted from now).
    local function reject(name,value)bad=true;if kept<MAX_REJECTED then out.rejected=out.rejected or{};out.rejectedAt=out.rejectedAt or{};out.rejected[name]=value;out.rejectedAt[name]=now;kept=kept+1 end end
    if type(raw.rejected)=='table'then for name,value in pairs(raw.rejected)do if kept<MAX_REJECTED and type(name)=='string'and#name<=120 then
        local at=type(raw.rejectedAt)=='table'and raw.rejectedAt[name];if not L.Int(at,1,4102444799)then at=now end
        if not(now>0 and now-at>S.REJECTED_TTL)then out.rejected=out.rejected or{};out.rejectedAt=out.rejectedAt or{};out.rejected[name]=value;out.rejectedAt[name]=at;kept=kept+1 end
    end end end
    if L.Int(raw.reminderSeq,0,MAX)then out.reminderSeq=raw.reminderSeq else bad=true end
    for _,section in ipairs({'owned','following','templates','reminded'})do if type(raw[section])~='table'then bad=true end end
    local n,published=0,0;for key,e in pairs(type(raw.owned)=='table'and raw.owned or{})do
        n=n+1
        if n>S.MAX_EVENTS or not validOwned(key,e,owner)then reject('owned:'..tostring(key),e)
        else
            local row=snapshot(e);row.public=e.public;row.createdAt=e.createdAt;row.updatedAt=e.updatedAt;row.organizerRole=e.organizerRole;row.templateID=e.templateID or'';row.guildCalendar=S.CleanCalendarRef(e.guildCalendar);row.withdrawn=e.withdrawn==true or nil;row.guildWithdrawn=e.guildWithdrawn==true or nil;row.participants={};row.teamID=id(e.teamID)and e.teamID or nil;row.places={};row.teamWithdrawn=e.teamWithdrawn==true or nil;row.invited={}
            local m=0;for peer,p in pairs(e.participants)do m=m+1
                if m>S.MAX_ENTRIES or not validParticipant(e,peer,p,owner)then reject('owned:'..key..':'..tostring(peer),p)else row.participants[peer]=cleanParticipant(p)end
            end
            -- Entries: each one on its own; one that doubles an application, exceeds the limits or overbooks a role is dropped.
            local keys={};for peer in pairs(type(e.places)=='table'and e.places or{})do keys[#keys+1]=peer end;table.sort(keys)
            local placed=0;for i,peer in ipairs(keys)do
                local clean=i<=S.MAX_PLACES and cleanPlace(peer,e.places[peer],owner)
                local taken=row.participants[peer]
                if clean and not(taken and activeApp(taken))and placed+S.ActiveCount(row)<S.MAX_PARTICIPANTS then row.places[peer]=clean;placed=placed+1
                else reject('owned:'..key..':E:'..tostring(peer),e.places[peer])end
            end
            -- Invitations: each one on its own; at most S.MAX_INVITED.
            local ikeys={};for k in pairs(type(e.invited)=='table'and e.invited or{})do ikeys[#ikeys+1]=k end;table.sort(ikeys,function(a,b)return tostring(a)<tostring(b)end)
            local invitedCount=0;for _,k in ipairs(ikeys)do
                local clean=type(k)=='string'and invitedCount<S.MAX_INVITED and cleanInviteEntry(k,e.invited[k],owner)
                if clean then row.invited[k]=clean;invitedCount=invitedCount+1 else reject('owned:'..key..':I:'..tostring(k),e.invited[k])end
            end
            -- Who was reserved as a core player when the event was made (local only, bounded).
            row.teamCore={};if row.teamID and type(e.teamCore)=='table'then local n=0;for k,v in pairs(e.teamCore)do if v==true and type(k)=='string'and L.ValidIdentityKey(k)and n<S.MAX_PLACES then row.teamCore[k]=true;n=n+1 end end end
            local counted=S.Counts(row)
            for i=#keys,1,-1 do local p=row.places[keys[i]]
                if p and PLACE_COUNTS[p.state]and counted[p.role]>row.roleSlots[p.role]then counted[p.role]=counted[p.role]-1;reject('owned:'..key..':E:'..tostring(keys[i]),p);row.places[keys[i]]=nil end
            end
            local over=false;for role,amount in pairs(S.Counts(row))do if amount>row.roleSlots[role]then over=true end end
            local live=S.Published(row)and e.status=='OPEN'
            if over or live and published>=S.MAX_PUBLIC then reject('owned:'..key,e)
            else if live then published=published+1 end;out.owned[key]=row end
        end
    end
    n=0;for key,r in pairs(type(raw.following)=='table'and raw.following or{})do
        n=n+1
        if n>S.MAX_FOLLOWING or not validFollow(key,r,owner)then reject('following:'..tostring(key),r)
        else
            local row={ownerKey=r.ownerKey,id=r.id,snapshot=snapshot(r.snapshot),state=r.state,role=r.role,seq=r.seq,operationNonce=r.operationNonce or'',acceptedSeq=r.acceptedSeq or 0,authorityRevision=r.authorityRevision or 0,appRevision=r.appRevision,updatedAt=r.updatedAt,delivery='saved',
                superseded=L.Int(r.superseded,1,MAX)and r.superseded or nil,
                box=Z.ScheduledRelay and Z.ScheduledRelay.CleanBox(r.box)or nil,relayed=Z.ScheduledRelay and Z.ScheduledRelay.CleanRelayed(r.relayed)or nil,
                invited=cleanInvited(r.invited),fromInvite=r.fromInvite==true or nil,ownAt=L.Int(r.ownAt,1,4102444799)and r.ownAt or nil,announced=r.announced==true,ownerSession=type(r.ownerSession)=='string'and L.Text(r.ownerSession,32)and r.ownerSession:match('^%d+%.%d+%.%d+$')and r.ownerSession or nil}
            if r.pending~=nil then local p=r.pending;row.pending={action=p.action,role=p.role,seq=p.seq,contentRevision=p.contentRevision,nonce=p.nonce,attempts=0,next=0,deposited=p.deposited==true or nil}end
            out.following[key]=row
        end
    end
    n=0;for key,p in pairs(type(raw.templates)=='table'and raw.templates or{})do
        n=n+1
        if n>S.MAX_TEMPLATES or type(p)~='table'or not id(key)or p.id~=key or not header(p.base)or not scopeOK(p.base)or p.base.scope=='TEAM'and not id(p.teamID)or p.base.ownerKey~=owner or not T.Valid(p.localCivil)or not L.Int(p.nextIndex,1,520)
            or(p.organizerRole~=''and not validRole(p.organizerRole))then reject('templates:'..tostring(key),p)
        else out.templates[key]={id=key,base=snapshot(p.base),localCivil={year=p.localCivil.year,month=p.localCivil.month,day=p.localCivil.day,hour=p.localCivil.hour,min=p.localCivil.min,sec=p.localCivil.sec or 0},nextIndex=p.nextIndex,organizerRole=p.organizerRole,teamID=id(p.teamID)and p.teamID or nil}end
    end
    n=0;for key,r in pairs(type(raw.reminded)=='table'and raw.reminded or{})do
        n=n+1
        if n>200 or not L.Text(key,300)or type(r)~='table'or not L.Int(r.contentRevision,1,MAX)or not L.Int(r.stage,0,3)then bad=true else out.reminded[key]={contentRevision=r.contentRevision,stage=r.stage}end
    end
    return out,bad and'invalid'or nil
end
-- Going back to an older version: it knows no team events and would read them, their templates and followed ones as public ones. At
-- logout they move into tables an older version drops when it cleans the data (teamTemplates, teamFollowing, teamOwned); the next start of
-- this version moves them back before anything reads the saved data (Z.RestoreTeamStash, Main.lua), within the same limits.
local function teamTemplate(row)return type(row)=='table'and type(row.base)=='table'and row.base.scope=='TEAM'end
local function teamFollow(row)return type(row)=='table'and type(row.snapshot)=='table'and row.snapshot.scope=='TEAM'end
local function teamEvent(row)return type(row)=='table'and row.scope=='TEAM'end
function S.StashTeam(groups)
    if type(groups)~='table'then return end
    for _,part in ipairs({{'templates','teamTemplates',teamTemplate},{'following','teamFollowing',teamFollow},{'owned','teamOwned',teamEvent}})do
        local live=groups[part[1]]
        if type(live)=='table'then
            for key,row in pairs(live)do if part[3](row)then
                groups[part[2]]=type(groups[part[2]])=='table'and groups[part[2]]or{};groups[part[2]][key]=row;live[key]=nil
            end end
        end
    end
end
function S.RestoreTeam(groups)
    if type(groups)~='table'then return end
    for _,part in ipairs({{'teamTemplates','templates',S.MAX_TEMPLATES,teamTemplate},{'teamFollowing','following',S.MAX_FOLLOWING,teamFollow},{'teamOwned','owned',S.MAX_EVENTS,teamEvent}})do
        local stash=groups[part[1]];groups[part[1]]=nil
        if type(stash)=='table'then
            local live=type(groups[part[2]])=='table'and groups[part[2]]or{};groups[part[2]]=live
            local n=0;for _ in pairs(live)do n=n+1 end
            local keys={};for key,row in pairs(stash)do if type(key)=='string'and part[4](row)then keys[#keys+1]=key end end;table.sort(keys)
            for _,key in ipairs(keys)do
                local have=live[key]
                if have==nil then if n<part[3]then live[key]=stash[key];n=n+1 end
                elseif not part[4](have)then live[key]=stash[key] end -- a team entry wins over one without a scope, never the other way round
            end
        end
    end
end
-- All characters of the account: the start brings the data of every one of them back, so the logout puts every one away.
function Z.StashTeamData(root)
    if S.store then S.StashTeam(S.store)end
    for _,profile in pairs(type(root)=='table'and type(root.characters)=='table'and root.characters or{})do if type(profile)=='table'then S.StashTeam(profile.scheduledGroups)end end
end
function Z.RestoreTeamStash(root)
    if type(root)~='table'then return end
    for _,profile in pairs(type(root.characters)=='table'and root.characters or{})do if type(profile)=='table'then S.RestoreTeam(profile.scheduledGroups)end end
end
function S.Initialize()
    S.RestoreTeam(Z.db.scheduledGroups)
    S.store,S.loadError=S.Normalize(Z.db.scheduledGroups,Z.me.key);if S.store then Z.db.scheduledGroups=S.store end
    -- Remove old unpublished drafts; retain withdrawn events with a participant history.
    for key,e in pairs(S.store and S.store.owned or{})do if e.status=='DRAFT'then
        if not next(e.participants)then S.store.owned[key]=nil else e.status='CANCELLED' end
    end end
    S.announceAt,S.pushAt,S.pushAttempts,S.queryAt,S.queryNonce,S.rates,S.hellos={},{},{},{},{},{},{}
    S.watchAt,S.leftSeen={},{}
    -- Invitations: the state of what was sent (per player and event), what came in (per sender), the connection attempts for guild events.
    S.inviteState,S.inviteIn,S.closeSent,S.reachPerson,S.reachNext={},{},{},{},0;S.noticeAt,S.inviteNote={},{}
    S.nextTick,S.nextPublish,S.nextPrune,S.nextReminders=0,0,0,0;S.syncedSessions={};S.decodePending={};S.querySentAt={}
end
local function changed()S.listCache=nil;if Z.MarkDirty then Z.MarkDirty('scheduled')end end
function S.Invalidate()S.listCache=nil end
function S.CacheRecord(record)
    record.scheduledWire=record.wire;record.scheduledDecoded=S.DecodeRecord(record.wire)or false
    record.scheduledOwner=L.ScopeKey(record.origin,Z.me.realm,Z.me.faction)
end
function S.DecodePending()
    local n,started=0,A.Clock()
    for key,record in pairs(S.decodePending or{})do
        S.decodePending[key]=nil
        if Z.ScheduledMesh.records[key]==record then S.CacheRecord(record);n=n+1 end
        if n>=50 or A.Clock()-started>=.004 then break end
    end
    if n>0 then S.Invalidate();if Z.MarkDirty then Z.MarkDirty('scheduled')end end
end
function S.Loading()return next(S.decodePending or{})~=nil end
function S.Enabled()return S.store and Z.db.consent and Z.db.autoDiscovery and Z.db.visible and Z.identityReady and not Z.offlineOnly end
local function editable()return S.store~=nil and A.Now()>0 end
-- A cancelled event (public, or withdrawn from publication) stays announced as a tombstone while it can still be carried
-- on or shown: from the carry horizon before its start until its end plus the grace period.
function S.TombstoneLive(e,now)
    return e.status=='CANCELLED'and e.startsAt<=now+S.CARRY_HORIZON and now<e.endsAt+S.TOMBSTONE_GRACE
end
local function bump(e,content)
    if e.revision>=MAX or content and e.contentRevision>=MAX then return false,'Scheduled revision limit reached.'end
    e.revision=e.revision+1;if content then e.contentRevision=e.contentRevision+1 end;e.updatedAt=A.Now();S.announceAt[e.id]=0;changed();return true
end
function S.Counts(e)
    local used={TANK=0,HEALER=0,DAMAGER=0}
    if e.organizerRole and used[e.organizerRole]then used[e.organizerRole]=1 end
    for _,p in pairs(e.participants or{})do if p.state=='CONFIRMED'then used[p.role]=used[p.role]+1 end end
    for _,p in pairs(e.places or{})do if PLACE_COUNTS[p.state]and used[p.role]then used[p.role]=used[p.role]+1 end end;return used
end
-- The entry of a person: by the key it was made under, otherwise by the name (a contact may have been added since).
function S.FindPlace(e,key)
    local places=e.places;if not places or not key then return nil end
    if places[key]then return key,places[key]end
    for at,p in pairs(places)do if Z.ResolvePeerKey(p.name)==key then return at,p end end
end
-- The invitation of a person: by the key it was made under, otherwise by the name (a contact may have been added since).
-- Returns the key and the entry (a table, or 'removed').
function S.FindInvite(e,key)
    local list=e and e.invited;if type(list)~='table'or not key then return nil end
    if list[key]~=nil then return key,list[key]end
    for at,v in pairs(list)do if type(v)=='table'and Z.ResolvePeerKey(v.name)==key then return at,v end end
end
-- Whether the player has an open invitation (a table, not the 'removed' mark).
function S.HasInvite(e,key)local _,v=S.FindInvite(e,key);return type(v)=='table'end
function S.PlaceCount(e,except)
    local n=0;local skip=except and S.FindPlace(e,except)
    for at in pairs(e.places or{})do if at~=skip then n=n+1 end end;return n
end
function S.GetOwned(eventID)return S.store and S.store.owned[eventID]end
function S.ActiveCount(e)local n=0;for _,p in pairs(e.participants or{})do if activeApp(p)then n=n+1 end end;return n end
local function dropOwned(eventID)
    local e=S.store.owned[eventID];if not e then return end
    for peer in pairs(e.participants)do local tok=token(peer,eventID);S.pushAt[tok]=nil;S.pushAttempts[tok]=nil end
    for peer in pairs(e.invited or{})do local tok=token(peer,eventID);S.pushAt[tok]=nil;S.pushAttempts[tok]=nil;S.inviteState[tok]=nil;S.closeSent[tok]=nil end
    S.announceAt[eventID]=nil;S.store.reminded[token(e.ownerKey,eventID)]=nil;S.store.owned[eventID]=nil
end
function S.Create(input)
    if not editable()then return nil,'Saved scheduled groups are unavailable. Data was preserved.'end
    if type(input)~='table'or not L.Text(input.activity,64)or not L.Text(input.note or'',192,true)or not roles(input.roleSlots)
        or not L.Int(input.startsAt,A.Now()+1,math.min(A.Now()+S.HORIZON,4102444799))or not L.Int(input.duration,15,480)
        or input.startsAt+input.duration*60>4102444799 or(input.organizerRole and input.organizerRole~=''and not validRole(input.organizerRole))then return nil,'Scheduled event fields are invalid.'end
    local ownRole=input.organizerRole or'';if ownRole~=''and input.roleSlots[ownRole]<1 then return nil,'Organizer role needs a slot.'end
    -- The scope is fixed here for good. A guild event needs the guild the player is in right now.
    local scope,scopeGuild
    if input.scope=='GUILD'then
        local GS=Z.GuildSchedule;scopeGuild=input.scopeGuild or GS and GS.GuildName()
        if not GS or not L.Text(scopeGuild,64)or not GS.Matches(scopeGuild)then return nil,'Scheduled event fields are invalid.'end
        scope='GUILD'
    elseif input.scope=='TEAM'then
        -- Only for the invited players of a team. Without the team no event is made: it must never turn into a public one.
        if not id(input.teamID)or not(Z.PlannerTeams and Z.PlannerTeams.Get(input.teamID))then return nil,'The team no longer exists. No event was made.'end
        scope='TEAM'
    elseif input.scope~=nil and input.scope~='ALL'then return nil,'Scheduled event fields are invalid.'end
    if input.teamID~=nil and not id(input.teamID)then return nil,'Scheduled event fields are invalid.'end
    if count(S.store.owned)>=S.MAX_EVENTS then return nil,'Scheduled storage is full (100 events). Wait for archive cleanup.'end
    local eventID=L.NextID(Z.db,A.Now());local now=A.Now();local e={id=eventID,ownerKey=Z.me.key,revision=1,contentRevision=1,status='DRAFT',activity=L.ActivityID(input.activity),startsAt=input.startsAt,endsAt=input.startsAt+input.duration*60,
        roleSlots={TANK=input.roleSlots.TANK,HEALER=input.roleSlots.HEALER,DAMAGER=input.roleSlots.DAMAGER},note=input.note or'',organizerRole=ownRole,createdAt=now,updatedAt=now,public=false,templateID='',participants={},places={},invited={},scope=scope,scopeGuild=scopeGuild}
    -- A fixed team: its core players get a reserved place. Too few places for a role: nothing is created. A team that is gone
    -- (a weekly series outlives it) gives an event without places and a notice.
    local notice
    if input.teamID then
        local ok,why,missing=S.SeedTeam(e,input.teamID)
        if not ok then return nil,why end
        if missing then notice=missing end
    end
    S.store.owned[eventID]=e;changed();return eventID,notice
end
-- Who is told about a change of the event itself: its participants, and, once the event is no longer open (cancelled, ended),
-- the invited players who asked about it (an edit reaches those through the invitation sent again).
local function pushTargets(e)
    local out={};for key in pairs(e.participants)do out[#out+1]=key end
    if e.status~='OPEN'then for key,v in pairs(e.invited or{})do if type(v)=='table'and v.seen and not e.participants[key]then out[#out+1]=key end end end
    return out
end
local function pushAll(e)
    for _,key in ipairs(pushTargets(e))do local tok=token(key,e.id);S.pushAt[tok]=0;S.pushAttempts[tok]=0 end
end
local function invalidateApps(e,reason)
    for _,p in pairs(e.participants)do if p.state=='REQUESTED'or p.state=='CONFIRMED'or p.state=='WAITLIST'then p.state='WITHDRAWN';p.revision=math.min(MAX,p.revision+1);p.reason=reason end end;pushAll(e)
end
-- byContent: the revision was read from contentRevision, so applications that arrived meanwhile do not block saving.
function S.Edit(eventID,input,expectedRevision,byContent)
    local e=S.GetOwned(eventID);if not e or not editable()or(byContent and e.contentRevision or e.revision)~=expectedRevision or(e.status~='DRAFT'and e.status~='OPEN')or A.Now()>=e.startsAt then return false,'Scheduled event changed or is no longer editable.'end
    -- Validate with the same creation rules before changing the existing record.
    if type(input)~='table'or not L.Text(input.activity,64)or not L.Text(input.note or'',192,true)or not roles(input.roleSlots)or not L.Int(input.startsAt,A.Now()+1,A.Now()+S.HORIZON)
        or not L.Int(input.duration,15,480)or input.startsAt+input.duration*60>4102444799 or(input.organizerRole~=''and not validRole(input.organizerRole))or input.organizerRole~=''and input.roleSlots[input.organizerRole]<1 then return false,'Scheduled event fields are invalid.'end
    -- Reserved and confirmed entries keep their places: a smaller number of places than they hold is refused.
    local held={TANK=0,HEALER=0,DAMAGER=0};if input.organizerRole~=''then held[input.organizerRole]=1 end
    for _,p in pairs(e.places or{})do if PLACE_COUNTS[p.state]then held[p.role]=held[p.role]+1 end end
    for role,amount in pairs(held)do if amount>input.roleSlots[role]then return false,'Fewer places than reserved players. Release reserved places first.'end end
    local ok,why=bump(e,true);if not ok then return false,why end
    e.activity=L.ActivityID(input.activity);e.startsAt=input.startsAt;e.endsAt=input.startsAt+input.duration*60;e.note=input.note or'';e.roleSlots={TANK=input.roleSlots.TANK,HEALER=input.roleSlots.HEALER,DAMAGER=input.roleSlots.DAMAGER};e.organizerRole=input.organizerRole
    -- An edited event leaves its weekly template: the template keeps the old time and would otherwise generate the next weeks from it.
    e.templateID=''
    -- Applications must be confirmed again; so are the confirmed entries (they keep their place as reserved ones).
    for _,p in pairs(e.places or{})do if p.state=='CONFIRMED'then p.state='RESERVED'end end
    invalidateApps(e,'CHANGED');return true
end
-- A guild or team event needs neither the public discovery switch nor the public network: the visible profile (and the guild).
function S.EnabledFor(e)
    if type(e)=='table'and(e.scope=='GUILD'or e.scope=='TEAM')then return S.store~=nil and Z.db.consent and Z.db.visible and Z.identityReady and not Z.offlineOnly and true or false end
    return S.Enabled()
end
-- Upcoming events announced anywhere (public network or guild): one limit for both kinds.
function S.PublishedCount()
    local n=0;for _,owned in pairs(S.store and S.store.owned or{})do if S.Published(owned)and owned.status=='OPEN'then n=n+1 end end;return n
end
function S.Publish(eventID)
    local e=S.GetOwned(eventID);if not e or not S.EnabledFor(e)or(e.status~='DRAFT'and e.status~='OPEN')or A.Now()>=e.startsAt or e.scope=='GUILD'and not(Z.GuildSchedule and Z.GuildSchedule.Matches(e.scopeGuild))then return false,'Publishing scheduled groups is unavailable.'end
    if not S.Published(e)and S.PublishedCount()>=S.MAX_PUBLIC then return false,'Publish no more than ten upcoming events.'end
    if e.status=='DRAFT'then local ok,why=bump(e,false);if not ok then return false,why end;e.status='OPEN';if e.scope==nil or e.scope=='ALL'then e.public=true end end
    S.announceAt[eventID]=0;changed();return true
end
function S.Cancel(eventID,expectedRevision)
    local e=S.GetOwned(eventID);if not e or not editable()or e.revision~=expectedRevision or(e.status~='DRAFT'and e.status~='OPEN')then return false,'Scheduled event changed or is closed.'end
    local ok,why=bump(e,true);if not ok then return false,why end;e.status='CANCELLED';e.places={};invalidateApps(e,'CLOSED');return true
end
function S.DeleteDraft(eventID)
    local e=S.GetOwned(eventID);if e and e.status=='DRAFT'and not next(e.participants)then dropOwned(eventID);changed();return true end;return false,'Only unused private drafts can be deleted.'
end
function S.SaveTemplate(eventID)
    local e=S.GetOwned(eventID);local civil=e and T.Local(e.startsAt)
    if not e or not editable()or not civil then return nil,'Local time conversion is unavailable.'end
    if e.templateID~=''and S.store.templates[e.templateID]then return e.templateID end
    if count(S.store.templates)>=S.MAX_TEMPLATES then return nil,'No more than twenty recurrence templates.'end
    local key=L.NextID(Z.db,A.Now());S.store.templates[key]={id=key,base=snapshot(e),localCivil=civil,organizerRole=e.organizerRole,nextIndex=1,teamID=e.teamID};e.templateID=key;changed();return key
end
function S.Preview(templateID,amount)
    local p=S.store and S.store.templates[templateID];if not p or not L.Int(amount,1,4)then return nil,'Choose one to four upcoming instances.'end
    if not T.SameLocal(p.base.startsAt,p.localCivil)then return nil,'Client timezone changed. Create a new recurrence template.'end
    local out={};local index=p.nextIndex
    while#out<amount and index<=520 do
        local at,why,skip=T.Weekly(p.base.startsAt,index)
        if at then
            if at>A.Now()+S.HORIZON then return nil,'Events must start within ninety days.'end
            if at>A.Now()then out[#out+1]={startsAt=at,index=index}end
        elseif not skip then return nil,why end -- a week whose clock time does not exist or occurs twice (daylight saving) is skipped
        index=index+1
    end
    if#out~=amount then return nil,'Choose one to four upcoming instances.'end;return out
end
function S.Generate(templateID,proposal)
    if not editable()or type(proposal)~='table'then return nil,'Recurrence preview changed. Review it again.'end
    local current,why=S.Preview(templateID,#proposal);if not current then return nil,why end
    for i,row in ipairs(current)do if type(proposal[i])~='table'or row.startsAt~=proposal[i].startsAt or row.index~=proposal[i].index then return nil,'Recurrence preview changed. Review it again.'end end
    if count(S.store.owned)+#current>S.MAX_EVENTS then return nil,'Scheduled storage is full (100 events). Wait for archive cleanup.'end
    local p=S.store.templates[templateID];local created,notice={}
    for _,row in ipairs(current)do
        local eventID,reason=S.Create({activity=p.base.activity,startsAt=row.startsAt,duration=(p.base.endsAt-p.base.startsAt)/60,roleSlots=p.base.roleSlots,note=p.base.note,organizerRole=p.organizerRole,scope=p.base.scope,scopeGuild=p.base.scopeGuild,teamID=p.teamID})
        if not eventID then for _,key in ipairs(created)do S.store.owned[key]=nil end;return nil,reason end
        notice=notice or reason
        S.store.owned[eventID].templateID=templateID;created[#created+1]=eventID
    end
    p.nextIndex=current[#current].index+1;changed();return created,notice
end
function S.GenerateAndPublish(templateID,proposal)
    local template=S.store and S.store.templates[templateID]
    if not S.EnabledFor(template and template.base or nil)then return nil,'Publishing scheduled groups is unavailable.'end
    if type(proposal)~='table'or S.PublishedCount()+#proposal>S.MAX_PUBLIC then return nil,'Publish no more than ten upcoming events.'end
    local previous=template and template.nextIndex
    local keys,why=S.Generate(templateID,proposal);if not keys then return nil,why end
    for _,key in ipairs(keys)do local ok,reason=S.Publish(key);if not ok then
        for _,created in ipairs(keys)do dropOwned(created)end
        template.nextIndex=previous;changed();return nil,reason
    end end
    return keys,why
end
local function headerFields(e,state)
    return{e.id,e.revision,e.contentRevision,state or e.status,e.activity,e.startsAt,e.endsAt,e.roleSlots.TANK,e.roleSlots.HEALER,e.roleSlots.DAMAGER,e.note or''}
end
local function decodeHeader(f,at,owner)
    local e={ownerKey=owner,id=f[at],revision=tonumber(f[at+1]),contentRevision=tonumber(f[at+2]),status=f[at+3],activity=f[at+4],startsAt=tonumber(f[at+5]),endsAt=tonumber(f[at+6]),roleSlots={TANK=tonumber(f[at+7]),HEALER=tonumber(f[at+8]),DAMAGER=tonumber(f[at+9])},note=f[at+10]}
    return header(e)and e or nil
end
local function recordWire(e,full)
    local h=headerFields(e);local used=S.Counts(e)
    if not full then h[4]='DRAFT';h[5]='';h[11]='';used={TANK=0,HEALER=0,DAMAGER=0}end
    local values={'1',Z.session,A.Now(),Z.me.faction};for _,v in ipairs(h)do values[#values+1]=v end
    for _,role in ipairs({'TANK','HEALER','DAMAGER'})do values[#values+1]=used[role]end;return Z.Network3.Pack(values)
end
-- The record for the public network. A guild or team event has none (nil): whatever calls this must not announce it.
function S.Record(e)
    if e.scope~=nil and e.scope~='ALL'then return nil end
    return recordWire(e,e.public)
end
-- The record of an announced guild event with its full content. Only GuildSchedule.lua uses it, for the guild channel.
function S.RecordGuild(e)
    if e.scope~='GUILD'or not S.Published(e)or e.status~='OPEN'then return nil end
    return recordWire(e,true)
end
function S.DecodeRecord(wire)
    if type(wire)~='string'or#wire>768 then return nil end
    local f=Z.Network3.Unpack(wire);if not f or#f~=18 or f[1]~='1'or not L.Text(f[2],32)or not f[2]:match('^%d+%.%d+%.%d+$')or f[4]~=Z.me.faction then return nil end
    local at=tonumber(f[3]);if not L.Int(at,1,4102444799)or at>A.Now()+120 or A.Now()-at>900 then return nil end
    local e=decodeHeader(f,5,Z.me.key);if not e or e.startsAt>A.Now()+S.HORIZON or e.endsAt<A.Now()-30*86400 then return nil end
    e.ownerKey=nil;e.session=f[2];e.at=at;e.used={TANK=tonumber(f[16]),HEALER=tonumber(f[17]),DAMAGER=tonumber(f[18])}
    for _,role in ipairs({'TANK','HEALER','DAMAGER'})do local n=e.used[role];if not L.Int(n,0,e.roleSlots[role])then return nil end end
    return e
end
local function currentRoute(key)
    local c=Z.db.contacts[key];local p=Z.db.peers[key];local r=c and Z.BattleNetTransport.Route(c.target)
    if not Z.db.consent or not Z.identityReady or Z.offlineOnly or not c or not p or Z.db.blocked[key]or key==Z.me.key or not r or r.session~=p.verifiedSession or not Z.IsOnline(key)then return nil end;return r,c
end
function S.Reach(owner,eventID)
    if owner==Z.me.key then return 'Organizer'end
    local r=currentRoute(owner)
    -- With the member search off nothing reaches the organizer of a guild event: say so where the reason of a grey button stands.
    local e=eventID and S.Get(owner,eventID)
    if not r and e and e.scope=='GUILD'and Z.db and not Z.db.autoDiscovery then return'Member search is paused. Sign-ups for guild events need it.'end
    return r and(r.scheduledGroups and'Directly reachable'or'Scheduled groups unsupported or not yet verified')or'Organizer offline or not directly reachable'
end
function S.ParticipantStatus(key)
    if currentRoute(key)then return 'Directly reachable'end
    return Z.IsOnline(key)and'Reported online; not directly reachable'or'Offline or unknown'
end
function S.List(includeClosed)
    local cacheKey=includeClosed and'all'or'active';local cache=S.listCache and S.listCache[cacheKey];if cache and A.Clock()<cache.untilAt then return cache.rows end
    -- Native records are decoded once at acceptance. Imported/replayed records
    -- without that cache are prepared in bounded batches, never all in one UI tick.
    local inspected=0
    for key,record in pairs(Z.ScheduledMesh and Z.ScheduledMesh.records or{})do
        inspected=inspected+1;if inspected>S.MAX_REMOTE then break end
        if record.scheduledWire~=record.wire then S.decodePending[key]=record end
    end
    S.DecodePending()
    local out,seen={},{}
    for _,e in pairs(S.store and S.store.owned or{})do if e.status~='DRAFT'and(includeClosed or e.status=='OPEN'and e.endsAt>A.Now())then out[#out+1]=e;seen[token(e.ownerKey,e.id)]=true end end
    if Z.db.consent and Z.db.autoDiscovery then
        inspected=0;for _,record in pairs(Z.ScheduledMesh and Z.ScheduledMesh.records or{})do
            inspected=inspected+1;if inspected>S.MAX_REMOTE then break end
            local e=record.scheduledWire==record.wire and record.scheduledDecoded;local owner=record.scheduledOwner
            -- What the organizer announces publicly, seen while the organizer is verified on a direct route: the
            -- only evidence a participant accepts for carrying the event on later.
            local known=e and owner and S.store and S.store.following[token(owner,e.id)]
            if known and known.verifiedSession and known.verifiedSession==record.session then local route=currentRoute(owner)
                if route and route.session==record.session then known.announced=e.status~='DRAFT';known.ownerSession=record.session end -- an unpublished event is announced as DRAFT
            end
            if e and A.Now()-e.at<=900 and owner and owner~=Z.me.key and not Z.db.blocked[owner]and e.status=='OPEN'and e.endsAt>A.Now()then
                e.carried=carriedSession(record.session)
                e.ownerKey=owner;e.ownerTarget=record.origin;e.announcement=true;local key=token(owner,e.id)
                local follow=S.store and S.store.following[key]
                if follow and follow.verifiedSession and follow.verifiedSession==record.session and currentRoute(owner)and follow.verifiedSession==currentRoute(owner).session then e= snapshot(follow.snapshot)end
                if not seen[key]and(includeClosed or e.status=='OPEN'and e.endsAt>A.Now())then out[#out+1]=e;seen[key]=true end
            end
        end
    end
    -- Guild events received over the guild channel (GuildSchedule.lua): kept per guild, shown while the organizer is on the guild list.
    -- The newer revision of the stored event and of the followed one wins (a cancellation stands: it is the newer one).
    local GS=Z.GuildSchedule
    for _,g in ipairs(GS and GS.List()or{})do
        local key=token(g.ownerKey,g.id)
        if not seen[key]and not Z.db.blocked[g.ownerKey]then
            local e=g;local follow=S.store and S.store.following[key]
            if follow and g.status~='CANCELLED'and follow.snapshot.revision>=g.revision then e=snapshot(follow.snapshot);e.ownerTarget=g.ownerTarget;e.announcement=true end
            seen[key]=true
            if includeClosed or e.status=='OPEN'and e.endsAt>A.Now()then out[#out+1]=e end
        end
    end
    for key,r in pairs(S.store and S.store.following or{})do
        -- A followed guild event belongs to the guild it was made for: nothing of it shows once the player is in another one.
        if not seen[key]and not Z.db.blocked[r.ownerKey]and(r.snapshot.scope~='GUILD'or GS and GS.Matches(r.snapshot.scopeGuild))and(includeClosed or r.snapshot.status=='OPEN'and r.snapshot.endsAt>A.Now())then out[#out+1]=snapshot(r.snapshot);seen[key]=true end
    end
    table.sort(out,function(a,b)if a.startsAt~=b.startsAt then return a.startsAt<b.startsAt end;if a.ownerKey~=b.ownerKey then return a.ownerKey<b.ownerKey end;return a.id<b.id end);S.listCache=S.listCache or{};S.listCache[cacheKey]={rows=out,untilAt=A.Clock()+5};return out
end
function S.Get(owner,eventID)
    if owner==Z.me.key then return S.GetOwned(eventID)end
    for _,e in ipairs(S.List(true))do if e.ownerKey==owner and e.id==eventID then return e end end
end
function S.Follow(owner,eventID)return S.store and S.store.following[token(owner,eventID)]end
local function dropFollow(key)S.store.following[key]=nil;S.store.reminded[key]=nil;S.queryAt[key]=nil;S.queryNonce[key]=nil;S.querySentAt[key]=nil end
function S.Forget(owner,eventID)
    local r=S.Follow(owner,eventID)
    if not r or r.pending or(r.snapshot.status=='OPEN'and r.snapshot.endsAt>A.Now()and(r.state=='REQUESTED'or r.state=='CONFIRMED'or r.state=='WAITLIST'))then return false,'Withdraw and verify an active application before forgetting it.'end
    dropFollow(token(owner,eventID));changed();return true
end
function S.DeleteTemplate(templateID)
    if S.store and S.store.templates[templateID]then S.store.templates[templateID]=nil;changed();return true end;return false
end
-- Room in the full list of followed events: the oldest entry that was only looked at or whose unanswered invitation is over;
-- with 'invites' also, as the second choice, the oldest open invitation. Never an application.
local function makeRoom(invites)
    if count(S.store.following)<S.MAX_FOLLOWING then return true end
    local oldest,at
    for k,f in pairs(S.store.following)do if f.state=='NONE'and not f.pending and(not f.invited or unanswered(f)and not openInvite(f))and(not at or f.updatedAt<at)then oldest,at=k,f.updatedAt end end
    if not oldest and invites then for k,f in pairs(S.store.following)do if unanswered(f)and(not at or f.updatedAt<at)then oldest,at=k,f.updatedAt end end end
    if not oldest then return false end
    dropFollow(oldest);return true
end
local function ensureFollow(e)
    if not S.store or e.ownerKey==Z.me.key then return nil end
    local key=token(e.ownerKey,e.id);local r=S.store.following[key]
    if not r then
        if not makeRoom(true)then return nil end
        r={ownerKey=e.ownerKey,id=e.id,snapshot=snapshot(e),state='NONE',role='',seq=0,operationNonce='',acceptedSeq=0,authorityRevision=0,appRevision=0,updatedAt=A.Now(),delivery='unknown'};S.store.following[key]=r end;return r
end
local function notify(e,code,peer,source,version)
    local c=source and Z.db.contacts[source]
    if Z.Notifications and Z.Notifications.store then Z.Notifications.Push('groups','scheduled','schedule:'..e.ownerKey..':'..e.id..':'..(source or code),version or e.revision,code,peer or e.ownerKey,e.id,e.activity,c and c.target or nil)end
end
function S.OnConnected(route)
    if not S.store or not Z.db.consent then return end
    if route.scheduledGroups then S.OnPeerOnline(route.name,route.session);return end
    local key=route.transport..':'..route.target..':'..route.session;if S.hellos[key]and A.Clock()-S.hellos[key]<60 then return end
    if count(S.hellos)>=512 then return end;S.hellos[key]=A.Clock()
    if route.transport=='BNET'then Z.ScheduledMesh.OnConnected(route)
    else Z.Network3.QueueDirect(route.name,'SH',Z.Network3.Pack({'1',Z.session,route.session,'H'}),20,'SCHEDULEHELLO:'..route.name)end
end
function S.OnPeerOnline(target,session,force)
    local key=Z.ResolvePeerKey(target);if not key or not S.store then return end
    if not force and S.syncedSessions[key]==session then return end
    if not S.syncedSessions[key]and count(S.syncedSessions)>=512 then for old in pairs(S.syncedSessions)do if not currentRoute(old)then S.syncedSessions[old]=nil;break end end;if count(S.syncedSessions)>=512 then return end end
    S.syncedSessions[key]=session
    for tok,r in pairs(S.store.following)do if r.ownerKey==key then r.verifiedSession=nil;S.queryAt[tok]=0;if r.pending then r.pending.next=0;r.pending.attempts=0 end end end
    for _,e in pairs(S.store.owned)do
        local _,invite=S.FindInvite(e,key)
        if e.participants[key]or e.status~='OPEN'and type(invite)=='table'and invite.seen then local tok=token(key,e.id);S.pushAt[tok]=0;S.pushAttempts[tok]=0 end
    end;changed()
end
-- A guild event whose organizer is not reachable directly: the existing connection attempt (LocalNetwork, source guild) is
-- started for the organizer, at most once a minute (GuildSchedule.Reach); the open operation goes on by itself afterwards.
local function reachOwner(r)
    if r.snapshot.scope=='GUILD'and Z.GuildSchedule then
        local c=Z.db.contacts[r.ownerKey];local e=S.Get(r.ownerKey,r.id)
        Z.GuildSchedule.Reach(r.ownerKey,c and c.target or e and e.ownerTarget,r.snapshot.scopeGuild)
    end
end
local function sendQuery(r)
    local route,contact=currentRoute(r.ownerKey);if not route or not route.scheduledGroups then r.delivery='offline';reachOwner(r);return false end
    local nonce=L.NextID(Z.db,A.Now());local wire=Z.Network3.Pack({'1',Z.session,route.session,r.id,r.snapshot.revision,nonce})
    if Z.Network3.QueueDirect(contact.target,'SQ',wire,85,'SCHEDULEQUERY:'..token(r.ownerKey,r.id))then S.queryNonce[token(r.ownerKey,r.id)]=nonce;S.querySentAt[token(r.ownerKey,r.id)]=A.Clock();S.queryAt[token(r.ownerKey,r.id)]=A.Clock()+60;r.delivery='querying';return true end;return false
end
local sendPending
function S.Query(owner,eventID)
    local e=S.Get(owner,eventID);local r=e and ensureFollow(e);if not r then return false,'Scheduled subscription storage is unavailable or full.'end
    if r.pending then if(r.pending.attempts or 0)>=3 then r.pending.attempts=0;r.pending.next=0;sendPending(r)end;return true end
    S.watchAt[token(owner,eventID)]=A.Clock()+900 -- looked at: the answer is kept fresh for a while (see Tick)
    if A.Clock()<(S.queryAt[token(owner,eventID)]or 0)then return true end;return sendQuery(r)
end
-- A guild event on screen: when a route exists, the application is not open and the organizer has not confirmed lately, ask
-- him (S.Query limits itself by queryAt). Without it the button would go grey five minutes after the last answer.
function S.KeepFresh(owner,eventID)
    local e=S.Get(owner,eventID);if not e or e.scope~='GUILD'or e.status~='OPEN'or owner==Z.me.key then return false end
    local r=S.Follow(owner,eventID);if r and r.pending then return false end
    if S.CanApply(owner,eventID)==true or not currentRoute(owner)then return false end
    return S.Query(owner,eventID)
end
function S.CanApply(owner,eventID)
    local r=S.Follow(owner,eventID);local route=currentRoute(owner)
    local inactive=r and(r.state=='NONE'or r.state=='WITHDRAWN'or r.state=='DECLINED')
    return inactive and route and route.scheduledGroups and r.verifiedSession==route.session and A.Clock()-(r.verifiedAt or-1000)<300 and r.snapshot.status=='OPEN'and r.snapshot.startsAt>A.Now()and not r.pending or false
end
sendPending=function(r)
    local route,contact=currentRoute(r.ownerKey);local p=r.pending;if not route or not route.scheduledGroups or not p then r.delivery='offline';if p then reachOwner(r)end;return false end
    local wire=Z.Network3.Pack({'1',Z.session,route.session,r.id,p.contentRevision,p.seq,p.action,p.role,p.nonce})
    local queued=Z.Network3.QueueDirect(contact.target,'SA',wire,95,'SCHEDULEOP:'..token(r.ownerKey,r.id))
    r.delivery=queued and'pending'or'queued';p.next=A.Clock()+20;p.attempts=(p.attempts or 0)+1;return queued~=nil
end
function S.Apply(owner,eventID,role)
    -- The organizer cannot be reached: the application is left with the event's confirmed participants (ScheduledRelay.lua).
    if Z.ScheduledRelay and Z.ScheduledRelay.CanApply(owner,eventID)then return Z.ScheduledRelay.Apply(owner,eventID,role)end
    if not S.CanApply(owner,eventID)or not validRole(role)then return false,'Verify the event with its organizer before applying.'end
    local r=S.Follow(owner,eventID);if r.snapshot.roleSlots[role]<1 then return false,'This role has no scheduled slot.'end;if r.seq>=MAX then return false,'Scheduled revision limit reached.'end
    r.seq=r.seq+1;r.pending={action='APPLY',role=role,seq=r.seq,contentRevision=r.snapshot.contentRevision,nonce=L.NextID(Z.db,A.Now()),attempts=0,next=0};r.updatedAt=A.Now();r.ownAt=A.Now();sendPending(r);changed();return true
end
function S.CanWithdraw(owner,eventID)
    local r=S.Follow(owner,eventID)
    if Z.ScheduledRelay and Z.ScheduledRelay.CanWithdraw(owner,eventID)then return true end
    return r~=nil and editable()and(r.state=='REQUESTED'or r.state=='CONFIRMED'or r.state=='WAITLIST')and not r.pending and r.seq<MAX and r.snapshot.status=='OPEN'and r.snapshot.endsAt>A.Now()
end
function S.Withdraw(owner,eventID)
    if Z.ScheduledRelay and Z.ScheduledRelay.CanWithdraw(owner,eventID)then return Z.ScheduledRelay.Withdraw(owner,eventID)end
    local r=S.Follow(owner,eventID);if not S.CanWithdraw(owner,eventID)then return false,'No active scheduled application to withdraw.'end
    r.seq=r.seq+1;r.pending={action='WITHDRAW',role=L.Role(r.role)or'DAMAGER',seq=r.seq,contentRevision=r.snapshot.contentRevision,nonce=L.NextID(Z.db,A.Now()),attempts=0,next=0};r.updatedAt=A.Now();r.ownAt=A.Now();sendPending(r);changed();return true
end
-- Turning down an invitation without an application: the existing sign-off (WITHDRAW) goes to the organizer, who frees the place.
function S.CanDeclineInvite(owner,eventID)
    local r=S.Follow(owner,eventID)
    if not r or not r.invited or r.seq>=MAX or S.Invitation(owner,eventID)==nil then return false end
    -- Without an application, or after an answer when the invitation is newer than the last own action.
    if r.state~='NONE'and not((r.state=='WITHDRAWN'or r.state=='DECLINED')and r.invited.at>(r.ownAt or 0))then return false end
    return S.CanApply(owner,eventID)==true
end
function S.DeclineInvite(owner,eventID)
    if not S.CanDeclineInvite(owner,eventID)then return false,'No open invitation to decline.'end
    local r=S.Follow(owner,eventID)
    r.seq=r.seq+1;r.pending={action='WITHDRAW',role=r.invited.role,seq=r.seq,contentRevision=r.snapshot.contentRevision,nonce=L.NextID(Z.db,A.Now()),attempts=0,next=0};r.updatedAt=A.Now();r.ownAt=A.Now();sendPending(r);changed();return true
end
-- What the buttons of an invitation use: the sign-off of an application, or turning down the invitation.
function S.CanDecline(owner,eventID)return S.CanWithdraw(owner,eventID)==true or S.CanDeclineInvite(owner,eventID)end
function S.Decline(owner,eventID)
    if S.CanWithdraw(owner,eventID)then return S.Withdraw(owner,eventID)end
    return S.DeclineInvite(owner,eventID)
end
-- Whether a peer may learn anything about an event of this client: a guild event only for members of the guild it was made
-- for (the guild list decides) and for those who took part already. Everybody else is treated like an unknown event id.
-- Where somebody stands with a guild event (the loaded guild list decides): OK = may ask and is answered in full; LEFT = a
-- former participant who is not on a complete list any more: only the blank form with CLOSED, and a withdrawal still counts;
-- UNKNOWN = the list is not loaded or incomplete and does not show the person: nothing is sent yet, asked again later;
-- NO = not a member (or not a participant): treated like an unknown event id.
-- A team event: invited or an active participant = OK; removed from the invitations (or a former participant) = LEFT: only the blank
-- form with CLOSED; anybody else = NO. An unknown scope is NO for everybody.
function S.Standing(e,key)
    if e.scope==nil or e.scope=='ALL'then return'OK'end
    if e.scope=='TEAM'then
        local part=e.participants and e.participants[key];local _,invite=S.FindInvite(e,key)
        if type(invite)=='table'or part and activeApp(part)then return'OK'end
        if invite=='removed'or part then return'LEFT'end
        return'NO'
    end
    if e.scope~='GUILD'then return'NO'end
    local GS=Z.GuildSchedule;local part=e.participants and e.participants[key]
    local state=GS and GS.MemberState(key)or'unknown'
    if state=='member'then if part or S.Published(e)and GS.Matches(e.scopeGuild)then return'OK'end;return'NO'end
    if state=='left'then return part and'LEFT'or'NO'end
    return'UNKNOWN'
end
function S.MayAsk(e,key)return S.Standing(e,key)=='OK'end
function S.CanDecide(eventID,peer,state,expectedAppRevision)
    local e=S.GetOwned(eventID);local p=e and e.participants[peer]
    if not p or Z.db.blocked[peer]or not editable()or not S.EnabledFor(e)or e.status~='OPEN'or A.Now()>=e.startsAt or p.revision~=expectedAppRevision or(p.state~='REQUESTED'and p.state~='WAITLIST'and p.state~='CONFIRMED')or(state~='CONFIRMED'and state~='WAITLIST'and state~='DECLINED')then return false,'Application changed or event is closed.'end
    if p.state==state then return false,'Participant already has this status.'end
    local used=S.Counts(e);if state=='CONFIRMED'and p.state~='CONFIRMED'and used[p.role]>=e.roleSlots[p.role]then return false,'This role is already full. Use the waitlist.'end
    if p.revision>=MAX then return false,'Scheduled revision limit reached.'end
    return true
end
function S.Decide(eventID,peer,state,expectedAppRevision)
    local allowed,reason=S.CanDecide(eventID,peer,state,expectedAppRevision);if not allowed then return false,reason end
    local e=S.GetOwned(eventID);local p=e.participants[peer]
    local ok,why=bump(e,false);if not ok then return false,why end;p.state=state;p.revision=p.revision+1;p.reason='OK';local tok=token(peer,eventID);S.pushAt[tok]=0;S.pushAttempts[tok]=0;return true
end
local function auth(sender,f)
    local key=Z.ResolvePeerKey(sender);local route=key and currentRoute(key)
    if Z.Network3.meshContext or not route or not f or f[1]~='1'or f[2]~=route.session or f[3]~=Z.session then return nil end;return key,route
end
local function rate(key)
    local r=S.rates[key];local clock=A.Clock()
    if not r then if count(S.rates)>=512 then return false end;r={at=clock,tokens=8};S.rates[key]=r end
    r.tokens=math.min(8,r.tokens+math.max(0,clock-r.at));r.at=clock;if r.tokens<1 then return false end;r.tokens=r.tokens-1;return true
end
local function statusWire(e,p,route,nonce,reason,blank)
    local h=headerFields(e);if blank or not S.Published(e)then h[5]=e.status=='DRAFT'and''or PRIVATE_ACTIVITY;h[6]=e.createdAt;h[7]=e.createdAt+900;h[8],h[9],h[10]=0,0,1;h[11]=''end
    local values={'1',Z.session,route.session};for _,v in ipairs(h)do values[#values+1]=v end
    local tail={p and p.state or'NONE',p and p.role or'',p and p.seq or 0,p and p.revision or 0,nonce or'',reason or p and p.reason or'OK'};for _,v in ipairs(tail)do values[#values+1]=v end
    local used=not blank and S.Published(e)and S.Counts(e)or{TANK=0,HEALER=0,DAMAGER=0};for _,role in ipairs({'TANK','HEALER','DAMAGER'})do values[#values+1]=used[role]end;values[#values+1]=p and p.lastNonce or''
    return Z.Network3.Pack(values)
end
local function sendStatus(e,key,nonce,reason)
    local standing=S.Standing(e,key)
    -- An organizer without a guild (list unclear) still closes a participant's page when the event is not open any more: only the
    -- blank form, never the content.
    if standing=='UNKNOWN'and e.status~='OPEN'and e.participants and e.participants[key]then standing='LEFT'end
    if standing~='OK'and standing~='LEFT'then return false end
    local route,contact=currentRoute(key);if not route then return false end
    local left=standing=='LEFT'
    local queued=Z.Network3.QueueDirect(contact.target,'SS',statusWire(e,e.participants[key],route,nonce,left and'CLOSED'or reason,left),95,'SCHEDULESTATUS:'..token(key,e.id))
    return queued~=nil
end
-- An invited player who asks about the event (SQ) or answers (SA) has it: the invitation counts as arrived for this content revision.
local function markSeen(e,key)
    local _,invite=S.FindInvite(e,key)
    if type(invite)=='table'and invite.seen~=e.contentRevision then invite.seen=e.contentRevision;changed()end
end
local function receiveAction(key,f)
    if#f~=9 or not id(f[4])or not L.Int(tonumber(f[5]),1,MAX)or not L.Int(tonumber(f[6]),1,MAX)or(f[7]~='APPLY'and f[7]~='WITHDRAW')or not validRole(f[8])or not id(f[9])then return false end
    local e=S.GetOwned(f[4]);if not e then return false end
    local standing=S.Standing(e,key);if standing~='OK'and standing~='LEFT'then return false end
    if standing=='OK'then markSeen(e,key)end
    -- A former member may sign off (the answer is the blank form), but not sign up.
    if standing=='LEFT'and f[7]=='APPLY'then sendStatus(e,key,f[9],'CLOSED');return true end
    local content,seq=tonumber(f[5]),tonumber(f[6]);local p=e.participants[key]
    if p and seq<=p.seq then
        if seq==p.seq and p.lastNonce==f[9]and p.lastAction==f[7]and p.lastContentRevision==content and p.role==f[8]then sendStatus(e,key,f[9]);return true end
        sendStatus(e,key,f[9],'STALE');return false
    end
    if content~=e.contentRevision then sendStatus(e,key,f[9],'STALE');return true end
    if e.status~='OPEN'or not S.Published(e)or not S.EnabledFor(e)or A.Now()>=e.endsAt or f[7]=='APPLY'and A.Now()>=e.startsAt
        or f[7]=='APPLY'and e.scope=='GUILD'and not Z.GuildSchedule.Matches(e.scopeGuild)then sendStatus(e,key,f[9],'CLOSED');return true end -- an organizer who left the guild takes no new applications
    -- 40 places for active applications; every entry, also a withdrawn or declined one, counts against a separate higher limit (the entries carry the protection against repeated requests).
    if not p and count(e.participants)>=S.MAX_ENTRIES or f[7]=='APPLY'and not(p and activeApp(p))and S.ActiveCount(e)+S.PlaceCount(e,key)>=S.MAX_PARTICIPANTS then sendStatus(e,key,f[9],'FULL');return true end
    -- A sign-off without an application of its own: only from a player who was invited or has an entry (turning down the invitation);
    -- anybody else gets STALE as before.
    local placeAt,place=S.FindPlace(e,key);local _,invite=S.FindInvite(e,key)
    if not p and f[7]=='WITHDRAW'and not(place or type(invite)=='table')then sendStatus(e,key,f[9],'STALE');return true end
    -- A role without a place cannot be applied for (the applicant's own client checks this too).
    if f[7]=='APPLY'and(e.roleSlots[f[8]]or 0)<1 then sendStatus(e,key,f[9],'FULL');return true end
    local ok=bump(e,false);if not ok then return false end
    p=p or{revision=0,ackEventRevision=0,ackAppRevision=0};e.participants[key]=p
    -- The nonces this member may still quote as proof of the last operation it saw accepted (ScheduledRelay.receiveStatement).
    if p.lastNonce and p.lastNonce~=f[9]then local list={p.lastNonce};for _,old in ipairs(p.proofs or{})do if#list<6 then list[#list+1]=old end end;p.proofs=list end
    p.state=f[7]=='APPLY'and'REQUESTED'or'WITHDRAWN';p.role=f[8];p.seq=seq;p.revision=math.min(MAX,p.revision+1);p.lastNonce=f[9];p.lastAction=f[7];p.lastContentRevision=content;p.reason='OK';p.via=nil;p.relayedAt=nil
    -- A player with an entry who applies: the entry is taken up in the application (one place only).
    if f[7]=='APPLY'then
        if place then
            e.places[placeAt]=nil
            local used=S.Counts(e)
            if PLACE_COUNTS[place.state]and used[p.role]<e.roleSlots[p.role]then p.state='CONFIRMED'end
        end
    elseif place then e.places[placeAt]=nil end -- turned down an invitation: the place is free again
    sendStatus(e,key,f[9]);local tok=token(key,e.id);S.pushAt[tok]=A.Clock()+20;S.pushAttempts[tok]=1;notify(e,'SCHEDULE_APPLICATION',Z.me.key,key);return true
end
local function receiveStatus(key,route,f)
    if#f~=24 then return false end
    local e=decodeHeader(f,4,key);local state,role,seq,revision=f[15],f[16],tonumber(f[17]),tonumber(f[18]);local nonce,reason=f[19],f[20]
    if not e or not APPS[state]or(role~=''and not validRole(role))or state~='NONE'and not validRole(role)or not L.Int(seq,0,MAX)or not L.Int(revision,0,MAX)or not L.Text(nonce,32,true)or nonce~=''and not id(nonce)or not REASONS[reason]then return false end
    e.used={TANK=tonumber(f[21]),HEALER=tonumber(f[22]),DAMAGER=tonumber(f[23])};if not usedCounts(e.used,e.roleSlots)then return false end
    local operationNonce=f[24];if not L.Text(operationNonce,32,true)or state~='NONE'and not id(operationNonce)then return false end
    local tok=token(key,e.id);local r=S.store.following[tok];if not r or e.revision<(r.authorityRevision or 0) or revision<r.appRevision then return false end
    local correlated=r.pending and nonce==r.pending.nonce or nonce~=''and nonce==S.queryNonce[tok]
    if nonce~=''and not correlated then return false end
    if r.pending and not correlated and seq<r.pending.seq then return false end
    -- Without an operation of its own open, the organizer's higher counter is taken over (the entry may have been removed and created again).
    if seq<(r.acceptedSeq or 0)or r.pending and seq>r.seq or state~='NONE'and seq==0 then return false end
    if reason=='OK'and r.pending and nonce==r.pending.nonce and seq~=r.pending.seq then return false end
    if r.pending and seq==r.pending.seq and operationNonce~=r.pending.nonce then return false end
    if seq==r.acceptedSeq and seq>0 and operationNonce~=r.operationNonce then return false end
    local previous=r.state;local previousStart=r.snapshot.startsAt;local changedContent=e.contentRevision~=r.snapshot.contentRevision;local scope,scopeGuild=r.snapshot.scope,r.snapshot.scopeGuild;r.snapshot=snapshot(e);r.snapshot.scope,r.snapshot.scopeGuild=scope,scopeGuild;r.state=state;r.role=role;r.appRevision=revision;r.updatedAt=A.Now();r.verifiedSession=route.session;r.verifiedAt=A.Clock();r.superseded=nil;r.relayed=nil;r.delivery=reason=='OK'and'verified'or reason
    if r.pending and(nonce==r.pending.nonce or seq==r.pending.seq and operationNonce==r.pending.nonce)then r.pending=nil end
    r.seq=math.max(r.seq,seq);r.acceptedSeq=seq;r.operationNonce=operationNonce;r.authorityRevision=e.revision;S.queryNonce[tok]=nil;S.querySentAt[tok]=nil;S.queryAt[tok]=A.Clock()+60
    local contact=Z.db.contacts[key];Z.Network3.QueueDirect(contact.target,'SK',Z.Network3.Pack({'1',Z.session,route.session,e.id,e.revision,revision}),85,'SCHEDULEACK:'..tok)
    -- CLOSED without a question behind it (removed from the invitations, or the event is off): the invitation is gone.
    local cleared=reason=='CLOSED'and nonce==''and r.invited~=nil
    if cleared then r.invited=nil;r.delivery='verified'end
    if previous~=state or changedContent and not cleared then
        local clock=A.Clock();local tok2=token(key,e.id)
        if r.invited and state=='NONE'and(r.seq or 0)==0 then
            -- An invitation without an application: only the cancellation matters ("apply again" means nothing here).
            -- and a new time, which is told as the invitation with the new date (at most once an hour, as every invitation).
            if e.status=='CANCELLED'then notify(e,'SCHEDULE_STATUS',key)
            elseif e.status=='OPEN'and e.startsAt~=previousStart and r.invited.kind~='SUB'and clock-(S.inviteNote[tok2]or-10000)>=3600 then
                S.inviteNote[tok2]=clock;notify(e,'SCHEDULE_INVITED',key,nil,A.Now())
            end
        else
            -- A change of content is told at most once a minute per event; a cancellation or a new state always.
            local important=e.status=='CANCELLED'or previous~=state
            if important or clock-(S.noticeAt[tok2]or-1000)>=60 then
                S.noticeAt[tok2]=clock
                notify(e,changedContent and'SCHEDULE_CHANGED'or'SCHEDULE_STATUS',key)
            end
        end
    end
    changed();return true
end
-- The invitation (SI) of an organizer: header as in SS, then visibility (A all, G guild, T team), role and kind. It carries no
-- names of other players and no team name. The sender is the organizer by construction (the event is stored under his key).
-- A known event only gets the invitation added (its visibility never changes); a new one is stored as a followed event.
S.INVITES_PER_HOUR=10
S.INVITE_PER_TICK=2;S.INVITE_BACKLOG=24;S.INVITE_TRIES=3;S.INVITE_RETRY=90;S.REACH_GAP=60;S.REACH_PERSON=600
local function receiveInvite(key,route,f)
    if#f~=17 then return false end
    local e=decodeHeader(f,4,key);local vis,role,kind=f[15],f[16],f[17];local now=A.Now()
    if not e or e.status~='OPEN'or e.endsAt<=now or e.startsAt>now+S.HORIZON or(vis~='A'and vis~='G'and vis~='T')or not validRole(role)or not INVITE_KINDS[kind]then return false end
    if key==Z.me.key or Z.db.blocked[key]then return false end
    local scope,scopeGuild
    if vis=='G'then
        -- Only from a member of the own guild (the loaded list decides).
        local GS=Z.GuildSchedule;scopeGuild=GS and GS.GuildName()
        if not GS or not L.Text(scopeGuild,64)or not GS.IsMember(key)then return false end
        scope='GUILD'
    elseif vis=='T'then scope='TEAM'end
    local tok=token(key,e.id);local r=S.store.following[tok];local clock=A.Clock()
    if not r then
        -- At most ten new invitations per sender and hour; a full list keeps every application and every invitation (only an
        -- event that was merely looked at makes room).
        local row=S.inviteIn[key]
        if not row then if count(S.inviteIn)>=512 then return false end;row={at=clock,n=0};S.inviteIn[key]=row end
        if clock-row.at>=3600 then row.at=clock;row.n=0 end
        if row.n>=S.INVITES_PER_HOUR then return false end
        -- Unanswered invitations kept: ten per sender, forty in all.
        local per,total=0,0;for _,other in pairs(S.store.following)do if openInvite(other)then total=total+1;if other.ownerKey==key then per=per+1 end end end
        if per>=S.MAX_UNANSWERED_PER or total>=S.MAX_UNANSWERED then return false end
        if not makeRoom(false)then return false end
        row.n=row.n+1
        local snap=snapshot(e);snap.scope,snap.scopeGuild=scope,scopeGuild
        r={ownerKey=key,id=e.id,snapshot=snap,state='NONE',role='',seq=0,operationNonce='',acceptedSeq=0,authorityRevision=0,appRevision=0,updatedAt=now,delivery='unknown',fromInvite=true}
        S.store.following[tok]=r
    end
    local first=r.invited==nil
    local newer=e.contentRevision>(r.snapshot.contentRevision or 0)
    -- A new invitation: the first one, or one after an answer with the content unchanged (entered again by the organizer).
    -- A change of content alone is no new invitation.
    local fresh=first or(r.ownAt or 0)>=r.invited.at and not newer and r.state~='NONE'
    r.invited={role=role,kind=kind,at=fresh and now or r.invited.at}
    -- CORE and GUEST are told once; a substitute only finds the event on the list. Never more than once an hour per event.
    if fresh and kind~='SUB'and clock-(S.inviteNote[tok]or-10000)>=3600 then S.inviteNote[tok]=clock;notify(r.snapshot,'SCHEDULE_INVITED',key,nil,now)end
    -- The one question that completes it: the organizer answers with the full status and notes that the invitation arrived.
    -- After a blank form (removed, invited again) it is asked at once.
    if not r.pending and(newer or fresh or r.snapshot.activity==PRIVATE_ACTIVITY or clock>=(S.queryAt[tok]or 0))then sendQuery(r)end
    changed();return true
end
function S.Receive(sender,kind,wire)
    if not S.store or type(wire)~='string'or#wire>1024 then return false end
    local f=Z.Network3.Unpack(wire);local key,route=auth(sender,f);if not key or not rate(key)then return false end
    if kind=='SH'then
        if#f~=4 or(f[4]~='H'and f[4]~='A')then return false end
        local first=not route.scheduledGroups;route.scheduledGroups=true
        if f[4]=='H'then Z.Network3.QueueDirect(sender,'SH',Z.Network3.Pack({'1',Z.session,route.session,'A'}),20,'SCHEDULEHELLOACK:'..key)end
        if first then S.OnPeerOnline(sender,route.session,true)end;return true
    elseif kind=='SA'then return receiveAction(key,f)
    elseif kind=='SQ'then
        if#f~=6 or not id(f[4])or not L.Int(tonumber(f[5]),1,MAX)or not id(f[6])then return false end
        local e=S.GetOwned(f[4]);if not e or not S.Published(e)and not e.participants[key]then return false end
        local standing=S.Standing(e,key);if standing~='OK'and standing~='LEFT'then return false end;if standing=='OK'then markSeen(e,key)end;sendStatus(e,key,f[6]);return true
    elseif kind=='SS'then return receiveStatus(key,route,f)
    elseif kind=='SI'then return receiveInvite(key,route,f)
    elseif kind=='SK'then
        if#f~=6 or not id(f[4])or not L.Int(tonumber(f[5]),1,MAX)or not L.Int(tonumber(f[6]),0,MAX)then return false end
        local e=S.GetOwned(f[4]);local p=e and e.participants[key]
        if e and not p then
            -- An invited player without an application of his own confirms the closing state (revision of the event, no application).
            local _,invite=S.FindInvite(e,key);if type(invite)~='table'or tonumber(f[5])~=e.revision or tonumber(f[6])~=0 then return false end
            S.pushAt[token(key,e.id)]=nil;return true
        end
        if not p or tonumber(f[5])~=e.revision or tonumber(f[6])~=p.revision then return false end;p.ackEventRevision=e.revision;p.ackAppRevision=p.revision;S.pushAt[token(key,e.id)]=nil;return true
    elseif kind=='SX'then return Z.ScheduledRelay~=nil and Z.ScheduledRelay.Receive(key,route,f)or false
    end;return false
end
function S.Block(key)
    if not S.store then return end
    for _,e in pairs(S.store.owned)do local p=e.participants[key];if p then p.state='WITHDRAWN';p.revision=math.min(MAX,p.revision+1);bump(e,false);S.pushAt[token(key,e.id)]=nil end end
    for tok,r in pairs(S.store.following)do if r.ownerKey==key then r.pending=nil;r.verifiedSession=nil;r.delivery='blocked';S.queryAt[tok]=nil end end;changed()
end
function S.PrivacyChanged()
    if not S.store then return end
    if not Z.db.consent or not Z.db.visible or not Z.db.autoDiscovery then
        local withdrawn,guildEvents={},{}
        -- A guild event needs only consent and the visible profile (the public discovery switch is none of its business).
        local hidden=not Z.db.consent or not Z.db.visible
        for _,e in pairs(S.store.owned)do if e.status=='OPEN'and((e.scope~='GUILD'and e.scope~='TEAM')or hidden)then
            local wasPublic=S.Published(e);e.status='CANCELLED';e.public=false;e.places={};bump(e,true);invalidateApps(e,'PRIVACY')
            -- A guild event takes its own field: an older version knows only "withdrawn" and would announce a blank public form of it.
            -- A team event was never announced anywhere: its invited players are told directly (invalidateApps), nothing else goes out.
            if wasPublic then if e.scope=='GUILD'then e.guildWithdrawn=true;guildEvents[#guildEvents+1]=e elseif e.scope=='TEAM'then e.teamWithdrawn=true else e.withdrawn=true;withdrawn[#withdrawn+1]=e end end
        end end
        -- Once, the guild is told that these events are off (only with consent; the public network never hears of them).
        if Z.GuildSchedule and#guildEvents>0 then Z.GuildSchedule.Withdrawn(guildEvents)end
        for _,r in pairs(S.store.following)do r.verifiedSession=nil end
        if Z.ScheduledMesh then
            Z.ScheduledMesh.PrivacyChanged()
            -- Once, after the own records were taken back: the blank withdrawn form (no activity, no note, no places taken)
            -- replaces the public announcement for everybody who still holds it. It goes on while the player is visible
            -- again (Tick); the participants are told directly (invalidateApps).
            for _,e in ipairs(withdrawn)do Z.ScheduledMesh.Publish('SE',S.Record(e))end
        end
    end;changed()
end
function S.Verified(owner,eventID)
    local r=S.Follow(owner,eventID);local route=currentRoute(owner)
    return r~=nil and route~=nil and r.verifiedSession==route.session and A.Clock()-(r.verifiedAt or-1000)<300 or false
end
function S.Participation(owner,eventID)
    if owner==Z.me.key then return Z.T('Organizer')end
    local r=S.Follow(owner,eventID);if not r then return Z.T('No application')end
    local state,_,carried=r.state,nil,false;if Z.ScheduledRelay then state,_,carried=Z.ScheduledRelay.Effective(r)end
    if carried then return S.StateLabel(state)..' · '..Z.T('Carried on; not yet confirmed by the organizer')end
    if r.pending then return Z.T(r.pending.action=='WITHDRAW'and'Withdrawal pending'or'Application pending')..(r.pending.deposited and' · '..S.DeliveryLabel('deposited')or'')end
    if r.invited and r.state=='NONE'and(r.seq or 0)==0 then return Z.T('Invited')end -- an open invitation: nothing to wait for
    local current=S.Verified(owner,eventID)
    return(S.StateLabel(r.state))..(current and''or' · '..Z.T('Saved state; verification pending'))
end
-- The open invitation of the player to an event (nil without one, or when the event is over or has become a blank form).
function S.Invitation(owner,eventID)
    local r=S.Follow(owner,eventID)
    if r and r.invited and r.snapshot.status=='OPEN'and r.snapshot.endsAt>A.Now()and r.snapshot.activity~=PRIVATE_ACTIVITY then return r.invited end
end
-- The text for a person on the organizer's list: arrived or not (a reserved entry), or declined (an application withdrawn after the invitation).
function S.InviteLabel(e,key,state)
    local _,invite=S.FindInvite(e,key)
    if type(invite)~='table'then return nil end
    if state=='RESERVED'then return Z.T(invite.seen and'Invitation arrived'or'Not reached yet')end
    if state=='WITHDRAWN'then return Z.T('Declined')end
end
local function reminders()
    -- The reminders lie at 10 and 30 minutes: looking every five seconds is enough.
    local clock=A.Clock();if clock<(S.nextReminders or 0)then return end;S.nextReminders=clock+5
    -- Only the own events and the followed ones can remind; without either the full list is not built every second.
    if not S.store or not next(S.store.owned)and not next(S.store.following)then return end
    local now=A.Now();local examined=0
    for _,e in ipairs(S.List(true))do
        local following=S.Follow(e.ownerKey,e.id);local eligible
        if Z.ScheduledRelay then local st,_,carried=Z.ScheduledRelay.Effective(following);eligible=e.ownerKey==Z.me.key or st=='CONFIRMED'and(carried or not following.pending) -- an open sign-off ends the reminders
        else eligible=e.ownerKey==Z.me.key or following and following.state=='CONFIRMED'and not following.pending end
        if eligible and e.status=='OPEN'then
            local tok=token(e.ownerKey,e.id);local mark=S.store.reminded[tok];if not mark or mark.contentRevision~=e.contentRevision then mark={contentRevision=e.contentRevision,stage=0};S.store.reminded[tok]=mark end
            local delta=e.startsAt-now;local stage=delta<=0 and 3 or delta<=600 and 2 or delta<=1800 and 1 or 0
            if stage>mark.stage then
                if now<e.endsAt and delta>=-600 then
                    -- More than four at once: the rest keeps its stage and follows on the next tick.
                    if examined<4 then mark.stage=stage;S.store.reminderSeq=math.min(MAX,S.store.reminderSeq+1)
                        if Z.Notifications and Z.Notifications.store then Z.Notifications.Push('groups','scheduled','schedule-reminder:'..tok,S.store.reminderSeq,'SCHEDULE_REMINDER_'..stage,e.ownerKey,e.id,e.activity,nil)end;examined=examined+1 end
                else mark.stage=stage end
            end
        end
    end
end
-- One pass over the followed events (see the rules above).
local function carry(now,clock)
    if clock<(S.nextCarry or 0)then return end;S.nextCarry=clock+15;S.carryAt=S.carryAt or{}
    local mesh=Z.ScheduledMesh;if not mesh or not mesh.Relay or not S.Enabled()then return end
    for tok,r in pairs(S.store.following)do local e=r.snapshot
        -- The organizer himself told this participant that the event is cancelled (verified snapshot): the tombstone is
        -- carried on instead of the open state. A withdrawn event (blank form) is not carried by participants.
        local tomb=e.status=='CANCELLED'and r.state~='NONE'and e.activity~=PRIVATE_ACTIVITY and now<e.endsAt+S.TOMBSTONE_GRACE
        if e.scope==nil and(r.ownAt or not r.fromInvite)and r.announced and r.ownerSession and not r.pending and not Z.db.blocked[r.ownerKey]and(e.endsAt>now or tomb)and e.startsAt<=now+S.CARRY_HORIZON
            and not Z.IsOnline(r.ownerKey)and clock>=(S.carryAt[tok]or 0)then
            local contact=Z.db.contacts[r.ownerKey];local epoch=tonumber(r.ownerSession:match('^(%d+)%.'))
            if contact and epoch then
                local record=mesh.records and mesh.records[L.Identity(contact.target)..'/SE/'..e.id]
                local seen=record and record.scheduledWire==record.wire and record.scheduledDecoded or nil
                local seenEpoch=seen and tonumber(record.session:match('^(%d+)%.'))or 0
                local carried=seen and carriedSession(record.session)
                if seen and(seenEpoch>epoch or seenEpoch==epoch and newerState(seen,e))then
                    -- Somebody knows a newer state of this event: stay quiet until the organizer verifies this one again.
                    if r.superseded~=seen.contentRevision then r.superseded=seen.contentRevision;changed()end;S.carryAt[tok]=clock+60
                elseif r.superseded then S.carryAt[tok]=clock+60
                else
                    local stale=carried and(seenEpoch<epoch or newerState(e,seen))
                    if seen and not stale and(not carried and now-record.at<=900 or carried and now-record.at<S.CARRY_INTERVAL)then
                        S.carryAt[tok]=clock+30 -- alive: the organizer's own record, or a carried one of this state
                    elseif stale or tomb or CARRIER[r.state]and e.status=='OPEN'then
                        -- Either a correction of an older carried state (also for a closed event and from a former
                        -- participant), or the regular repetition by a participant.
                        local session=epoch..'.0.0';local used=e.used or{TANK=0,HEALER=0,DAMAGER=0}
                        local values={'1',session,now,Z.me.faction};for _,v in ipairs(headerFields(e))do values[#values+1]=v end
                        for _,role in ipairs({'TANK','HEALER','DAMAGER'})do values[#values+1]=used[role]or 0 end
                        -- Rank inside the carried session: content revision, closed before open, then time (20 s steps).
                        local seq=math.min(e.contentRevision,1022)*2097152+(e.status~='OPEN'and 1048576 or 0)+math.floor(now/20)%1048576
                        local sent=mesh.Relay(contact.target,session,seq,now,'SE',Z.Network3.Pack(values))
                        S.carryAt[tok]=clock+(sent and S.CARRY_INTERVAL+math.random(0,60)or 120)
                    else S.carryAt[tok]=clock+60 end
                end
            end
        end
    end
end
-- A participant who left the guild cannot sign off any more (he gets only the blank form): the organizer's client does it, but
-- only when the organizer is in the guild of the event and the complete guild list did not show the person in two different
-- readings at least 60 seconds apart. Never with an incomplete or unloaded list.
local function dropLeft(e,clock)
    local GS=Z.GuildSchedule
    if e.scope~='GUILD'or e.status~='OPEN'or not GS or not GS.Matches(e.scopeGuild)then return end
    local complete,rev=GS.ListState()
    for key,p in pairs(e.participants)do
        local tok=token(key,e.id)
        if(p.state=='REQUESTED'or p.state=='WAITLIST'or p.state=='CONFIRMED')and complete and GS.MemberState(key)=='left'then
            local seen=S.leftSeen[tok]
            if not seen then S.leftSeen[tok]={at=clock,rev=rev}
            elseif rev~=seen.rev and clock-seen.at>=60 then
                S.leftSeen[tok]=nil
                if bump(e,false)then
                    p.state='WITHDRAWN';p.revision=math.min(MAX,p.revision+1);p.reason='OK';p.via=nil;p.relayedAt=nil
                    S.pushAt[tok]=0;S.pushAttempts[tok]=0;notify(e,'SCHEDULE_APPLICATION',Z.me.key,key);changed()
                end
            end
        elseif not complete then -- the list cannot tell: what was seen so far does not count
            S.leftSeen[tok]=nil
        elseif GS.MemberState(key)=='member'then S.leftSeen[tok]=nil end
    end
end
-- Invitations: every invited player of an open, published event who has not asked about its current content revision gets one
-- SI, only over a checked direct route that knows scheduled groups. Per player, content revision and session of the other side
-- at most INVITE_TRIES tries (a try counts once the message is in the queue), INVITE_RETRY seconds apart, and at most
-- INVITE_PER_TICK messages per second in total (no wave after the login). A guild event only goes to members the guild list is
-- sure about (S.Standing). Without a route the connection attempt of the guild (GuildSchedule.Reach, i.e. LocalNetwork) may be
-- started for a player who is known as a ZENIAL player and reported online: one per minute in total, one per player and ten
-- minutes. Nobody is ever whispered a name that is not a known contact.
local function inviteWire(e,route,inv)
    local values={'1',Z.session,route.session};for _,v in ipairs(headerFields(e))do values[#values+1]=v end
    values[#values+1]=e.scope=='TEAM'and'T'or e.scope=='GUILD'and'G'or'A';values[#values+1]=inv.role;values[#values+1]=inv.kind
    return Z.Network3.Pack(values)
end
local function queued(dedupe)for _,job in ipairs(Z.Network3.jobs or{})do if job.dedupe==dedupe then return true end end;return false end
local function invitations(now,clock)
    local sent=0
    -- Own backlog stays short: while many invitations wait in the queue (it drains slower than the pace) nothing new is queued.
    local waiting=0;for _,job in ipairs(Z.Network3.jobs or{})do if job.kind=='SI'then waiting=waiting+1 end end
    if waiting>=S.INVITE_BACKLOG then return end
    -- The transport has its own queue: with four frames or more waiting there nothing new is queued.
    -- Public traffic does not count: it gives way to private messages anyway and must not hold the invitations up.
    local frames=0;for _,job in ipairs(Z.BattleNetTransport and Z.BattleNetTransport.jobs or{})do if job.private then frames=frames+1 end end
    if frames>=4 then return end
    for _,e in pairs(S.store.owned)do
        if sent>=S.INVITE_PER_TICK then return end
        if e.status=='OPEN'and e.startsAt>now and S.Published(e)and S.EnabledFor(e)and next(e.invited or{})then
            for key,inv in pairs(e.invited)do
                if sent>=S.INVITE_PER_TICK then return end
                local place;if type(inv)=='table'then local _,found=S.FindPlace(e,key);place=found end
                -- Who has answered already is told about a change through the status; only entering him again invites him anew.
                if type(inv)=='table'and not(e.participants[key]and inv.seen)and(inv.seen or 0)<e.contentRevision and not(place and place.state=='DECLINED')and not Z.db.blocked[key]and S.Standing(e,key)=='OK'then
                    local route,contact=currentRoute(key);local tok=token(key,e.id)
                    if route and route.scheduledGroups then
                        local st=S.inviteState[tok]
                        if not st or st.rev~=e.contentRevision or st.session~=route.session or st.inv~=inv or st.gen~=inv.gen then st={rev=e.contentRevision,session=route.session,tries=0,next=0,at=clock,inv=inv,gen=inv.gen};S.inviteState[tok]=st end
                        if st.tries<S.INVITE_TRIES and clock>=st.next and not(st.tries>0 and queued('SCHEDULEINVITE:'..tok))and Z.Network3.QueueDirect(contact.target,'SI',inviteWire(e,route,inv),70,'SCHEDULEINVITE:'..tok)then
                            st.tries=st.tries+1;st.next=clock+S.INVITE_RETRY;st.at=clock;sent=sent+1;if not inv.sent then inv.sent=true;changed()end
                        end
                    elseif not route and e.scope=='GUILD'and Z.GuildSchedule and clock>=S.reachNext and clock>=(S.reachPerson[key]or 0)then
                        local c,peer=Z.db.contacts[key],Z.db.peers[key]
                        if c and peer and peer.cap30 and Z.IsOnline(key)then
                            if Z.GuildSchedule.Reach(key,c.target,e.scopeGuild)then S.reachNext=clock+S.REACH_GAP;S.reachPerson[key]=clock+S.REACH_PERSON
                            else S.reachPerson[key]=clock+S.REACH_GAP end
                        end
                    end
                end
            end
        end
    end
end
-- A player who was removed from the invitations is told once per session of his side: a team event answers with the blank form, a
-- public or guild event with the normal status and CLOSED (the event itself stays as it is). Also for events cancelled meanwhile.
local function closings(clock,sent)
    local now=A.Now()
    for _,e in pairs(S.store.owned)do
        if(e.status=='OPEN'or e.status=='CANCELLED')and e.endsAt>now and next(e.invited or{})then for key,inv in pairs(e.invited)do
            local part=e.participants[key]
            if inv=='removed'and not(part and activeApp(part))and sent<4 and not Z.db.blocked[key]then
                local route=currentRoute(key);local tok=token(key,e.id)
                if route and S.closeSent[tok]~=route.session and sendStatus(e,key,'','CLOSED')then S.closeSent[tok]=route.session;sent=sent+1 end
            end
        end end
    end
    return sent
end
function S.Tick()
    S.DecodePending()
    if not S.store or not Z.db or A.Now()<1 or A.Clock()<S.nextTick then return end;S.nextTick=A.Clock()+1
    local now,clock=A.Now(),A.Clock();local sent=0
    for _,e in pairs(S.store.owned)do
        if(e.status=='OPEN'or e.status=='DRAFT')and now>=e.endsAt then e.status='FINISHED';bump(e,false);pushAll(e)end
        if(e.scope==nil or e.scope=='ALL')and S.Enabled()and(e.public or e.withdrawn)and(e.status=='OPEN'or now-e.updatedAt<=1800 or S.TombstoneLive(e,now))and clock>=(S.announceAt[e.id]or 0)and clock>=S.nextPublish then
            if Z.ScheduledMesh.Publish('SE',S.Record(e))then S.announceAt[e.id]=clock+600;S.nextPublish=clock+1 end
        end
        dropLeft(e,clock)
        for _,peer in ipairs(pushTargets(e))do local tok=token(peer,e.id)
            if not Z.db.blocked[peer]and S.pushAt[tok]and clock>=S.pushAt[tok]and(S.pushAttempts[tok]or 0)<3 and sent<4 and currentRoute(peer)then
                if sendStatus(e,peer,'')then S.pushAt[tok]=clock+20;S.pushAttempts[tok]=(S.pushAttempts[tok]or 0)+1;sent=sent+1 end
            end
        end
    end
    sent=closings(clock,sent)
    invitations(now,clock)
    for tok,r in pairs(S.store.following)do
        if S.queryNonce[tok]and S.querySentAt[tok]and clock-S.querySentAt[tok]>=20 and r.delivery=='querying'then r.delivery='unconfirmed';changed()end
        if not Z.db.blocked[r.ownerKey]and r.snapshot.endsAt>now-86400 and sent<4 then
            if r.pending and clock>=(r.pending.next or 0)and(r.pending.attempts or 0)<3 then if sendPending(r)then sent=sent+1 end
            elseif r.pending and(r.pending.attempts or 0)>=3 and clock>=(r.pending.next or 0)then r.delivery='unconfirmed'
            elseif not r.pending and(r.state~='NONE'or r.snapshot.scope=='GUILD'and S.watchAt[tok]and clock<S.watchAt[tok]and r.snapshot.status=='OPEN'and r.snapshot.startsAt>now)and clock>=(S.queryAt[tok]or 0)then if sendQuery(r)then sent=sent+1 end end
        end
    end
    carry(now,clock)
    if Z.ScheduledRelay then Z.ScheduledRelay.Tick(now,clock)end
    reminders()
    if clock>=S.nextPrune then
        S.nextPrune=clock+60
        for key,e in pairs(S.store.owned)do if(e.status=='FINISHED'or e.status=='CANCELLED')and now-math.max(e.endsAt,e.updatedAt)>30*86400 then dropOwned(key);changed()end end
        for key,r in pairs(S.store.following)do if now-r.snapshot.endsAt>30*86400 then S.store.following[key]=nil;S.queryAt[key]=nil;S.queryNonce[key]=nil;S.querySentAt[key]=nil;changed()end end
        for key in pairs(S.store.reminded)do local keep=false;for _,e in pairs(S.store.owned)do if key==token(e.ownerKey,e.id)then keep=true;break end end;if not keep and not S.store.following[key]then S.store.reminded[key]=nil end end
        for key,at in pairs(S.hellos)do if clock-at>600 then S.hellos[key]=nil end end
        for tok,st in pairs(S.inviteState)do if clock-st.at>3600 then S.inviteState[tok]=nil end end
        for key,row in pairs(S.inviteIn)do if clock-row.at>=3600 then S.inviteIn[key]=nil end end
        for key,at in pairs(S.reachPerson)do if clock>=at then S.reachPerson[key]=nil end end
        for tok in pairs(S.closeSent)do local key,eventID=tok:match('^(.+):(%d+%.%d+)$');local e=eventID and S.store.owned[eventID];if not e or e.status=='FINISHED'or not(e.invited and e.invited[key]=='removed')then S.closeSent[tok]=nil end end
        for tok,at in pairs(S.noticeAt)do if clock-at>=60 then S.noticeAt[tok]=nil end end
        for tok,at in pairs(S.inviteNote)do if clock-at>=3600 then S.inviteNote[tok]=nil end end
        for key in pairs(S.syncedSessions)do if not currentRoute(key)then S.syncedSessions[key]=nil end end
        for key,r in pairs(S.rates)do if clock-r.at>300 then S.rates[key]=nil end end
    end
end
-- For ScheduledRelay.lua, which continues this module.
S.internal={MAX=MAX,id=id,validRole=validRole,bump=bump,activeApp=activeApp,count=count,editable=editable,placeStates=PLACE_STATES,placeCounts=PLACE_COUNTS,classToken=classToken,cleanPlace=cleanPlace,currentRoute=currentRoute,ensureFollow=ensureFollow,receiveAction=receiveAction,notify=notify,changed=changed,header=header,snapshot=snapshot}
-- Team data leaves the template and followed-event tables at logout (see S.StashTeam).
local logout=CreateFrame('Frame');logout:RegisterEvent('PLAYER_LOGOUT');logout:SetScript('OnEvent',function()Z.StashTeamData(ZenialCommunityDB)end)
return S

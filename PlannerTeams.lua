-- Fixed teams of the planner: players with class, role and "core" or "substitute". Kept only on this character, next to the
-- scheduled groups (Z.db.plannerTeams); nothing of it is ever sent. An event made for a team gets a reserved place for each
-- core player (ScheduledPlaces.lua).
local Z,L,A=ZenialCommunity,ZenialCommunity.Logic,ZenialCommunity.Adapter
local P={VERSION=1,MAX_TEAMS=10,MAX_MEMBERS=40,NAME_MAX=32};Z.PlannerTeams=P
local MAX_REJECTED=20
local ROLES={TANK=true,HEALER=true,DAMAGER=true}
local KINDS={CORE=true,SUB=true}
local function count(t)local n=0;for _ in pairs(t or{})do n=n+1 end;return n end
local function teamID(v)return L.Text(v,32)and v:match('^%d+%.%d+$')~=nil end
local function classOK(v)return v==nil or type(v)=='string'and#v<=16 and v:match('^%u[%u_]*$')~=nil end
local function trim(v)return type(v)=='string'and(v:match('^%s*(.-)%s*$')or'')or v end
local function empty()return{version=P.VERSION,teams={}}end
-- The identity of a player inside a team: the lower-case name (two spellings of one name are one person).
local function who(name)local key=L.Identity(name);return key end
P.Who=who
-- One member, or nil when the entry is damaged.
local function cleanMember(m)
    if type(m)~='table'or not L.Text(m.name,113)then return nil end
    local key,full=L.Identity(m.name);if not key or not full then return nil end
    if not classOK(m.classFile)or not ROLES[m.role]or not KINDS[m.kind]then return nil end
    return{name=full,classFile=m.classFile,role=m.role,kind=m.kind}
end
-- Loading keeps what is valid, entry by entry; what was dropped is kept (at most 20) and not overwritten. A newer schema is
-- left alone (nil); data that is no table at all is replaced.
function P.Normalize(raw)
    if raw==nil then return empty()end
    if type(raw)~='table'then return empty(),'invalid'end
    if raw.version~=P.VERSION then return nil,'unsupported'end
    local out=empty();local bad,kept=false,0
    local function reject(name,value)bad=true;if kept<MAX_REJECTED then out.rejected=out.rejected or{};out.rejected[name]=value;kept=kept+1 end end
    if type(raw.rejected)=='table'then for name,value in pairs(raw.rejected)do if kept<MAX_REJECTED and type(name)=='string'and#name<=120 then out.rejected=out.rejected or{};out.rejected[name]=value;kept=kept+1 end end end
    if type(raw.teams)~='table'then return out,'invalid'end
    local ids={};for key,team in pairs(raw.teams)do if type(key)=='string'then ids[#ids+1]=key else reject('team:'..tostring(key),team)end end;table.sort(ids)
    local taken,n=0,0
    for _,key in ipairs(ids)do
        local team=raw.teams[key]
        n=n+1
        if n>P.MAX_TEAMS*4 or not teamID(key)or type(team)~='table'or team.id~=key or not L.Text(team.name,P.NAME_MAX)or type(team.members)~='table'or taken>=P.MAX_TEAMS then
            reject('team:'..tostring(key),team)
        else
            local row={id=key,name=team.name,members={}};local seen={}
            local order={};for index in pairs(team.members)do if type(index)=='number'and index>=1 and index==math.floor(index)then order[#order+1]=index end end;table.sort(order)
            if count(team.members)~=#order then bad=true end
            for _,index in ipairs(order)do
                local member=cleanMember(team.members[index]);local who_=member and who(member.name)
                if member and not seen[who_]and#row.members<P.MAX_MEMBERS then row.members[#row.members+1]=member;seen[who_]=true
                else reject('team:'..key..':'..index,team.members[index])end
            end
            out.teams[key]=row;taken=taken+1
        end
    end
    return out,bad and'invalid'or nil
end
function P.Initialize()
    P.store,P.loadError=P.Normalize(Z.db.plannerTeams);if P.store then Z.db.plannerTeams=P.store end
end
local function changed()if Z.MarkDirty then Z.MarkDirty('scheduled')end end
local function usable()return P.store~=nil and A.Now()>0 end
local UNAVAILABLE='Saved teams are unavailable. Data was preserved.'
local function cleanName(name)
    name=trim(name);if not L.Text(name,P.NAME_MAX)then return nil end;return name
end
local function sameName(name,except)
    local low=string.lower(name)
    for id,team in pairs(P.store.teams)do if id~=except and string.lower(team.name)==low then return true end end
end
-- The teams sorted by name.
function P.List()
    local out={};for _,team in pairs(P.store and P.store.teams or{})do out[#out+1]=team end
    table.sort(out,function(a,b)local x,y=string.lower(a.name),string.lower(b.name);if x~=y then return x<y end;return a.id<b.id end);return out
end
function P.Get(id)return P.store and type(id)=='string'and P.store.teams[id]or nil end
function P.Create(name)
    if not usable()then return nil,UNAVAILABLE end
    name=cleanName(name);if not name then return nil,'Team name must be 1 to 32 characters.'end
    if count(P.store.teams)>=P.MAX_TEAMS then return nil,'No more than ten teams.'end
    if sameName(name)then return nil,'A team with this name already exists.'end
    local id=L.NextID(Z.db,A.Now());P.store.teams[id]={id=id,name=name,members={}};changed();return id
end
function P.Rename(id,name)
    local team=P.Get(id);if not usable()then return false,UNAVAILABLE end
    if not team then return false,'Team not found.'end
    name=cleanName(name);if not name then return false,'Team name must be 1 to 32 characters.'end
    if sameName(name,id)then return false,'A team with this name already exists.'end
    team.name=name;changed();return true
end
function P.Delete(id)
    if not usable()then return false,UNAVAILABLE end
    if not P.Get(id)then return false,'Team not found.'end
    P.store.teams[id]=nil;changed();return true
end
-- Position and member of a name in a team.
function P.Find(team,name)
    local key=who(name);if not key or not team then return nil end
    for index,m in ipairs(team.members)do if who(m.name)==key then return index,m end end
end
function P.Add(id,input)
    if not usable()then return false,UNAVAILABLE end
    local team=P.Get(id);if not team then return false,'Team not found.'end
    local member=type(input)=='table'and cleanMember({name=trim(input.name),classFile=input.classFile,role=input.role,kind=input.kind or'CORE'})
    if not member then return false,'Player data is invalid.'end
    if P.Find(team,member.name)then return false,'This player is already in the team.'end
    if#team.members>=P.MAX_MEMBERS then return false,'A team has at most 40 players.'end
    team.members[#team.members+1]=member;changed();return true
end
function P.Remove(id,name)
    if not usable()then return false,UNAVAILABLE end
    local team=P.Get(id);if not team then return false,'Team not found.'end
    local index=P.Find(team,name);if not index then return false,'Player not known.'end
    table.remove(team.members,index);changed();return true
end
-- Changes role, kind or class of a member (the name stays).
function P.Set(id,name,changes)
    if not usable()then return false,UNAVAILABLE end
    local team=P.Get(id);if not team then return false,'Team not found.'end
    local _,member=P.Find(team,name);if not member or type(changes)~='table'then return false,'Player not known.'end
    local role,kind,classFile=changes.role or member.role,changes.kind or member.kind,member.classFile
    if changes.classFile~=nil then classFile=changes.classFile~=false and changes.classFile or nil end
    if not ROLES[role]or not KINDS[kind]or not classOK(classFile)then return false,'Player data is invalid.'end
    member.role,member.kind,member.classFile=role,kind,classFile;changed();return true
end
-- The members of the current group (class, role); the player himself is part of it.
function P.GroupSnapshot()
    local out={};local g=A.GroupState();local total=g.total or 0;if total<1 then return out end
    local units={}
    if A.Call(IsInRaid)==true then for i=1,total do units[#units+1]='raid'..i end else units[1]='player';for i=1,total-1 do units[#units+1]='party'..i end end
    for _,unit in ipairs(units)do
        local key,name=A.UnitIdentity(unit)
        if key and name then
            local _,classFile=A.Call(UnitClass,unit);local role=L.Role(A.Call(UnitGroupRolesAssigned,unit))
            out[#out+1]={name=name,classFile=classOK(classFile)and classFile or nil,role=ROLES[role]and role or'DAMAGER'}
        end
    end
    return out
end
-- Adds people to a team as core players; returns how many were added and how many were left out. Stops at the limit.
function P.AddMany(id,list)
    if not usable()then return nil,UNAVAILABLE end
    local team=P.Get(id);if not team then return nil,'Team not found.'end
    local added,left=0,0
    for _,m in ipairs(list or{})do
        -- Somebody who is in the team already is neither added nor left out.
        if not P.Find(team,m.name)then
            local ok=P.Add(id,{name=m.name,classFile=m.classFile,role=m.role,kind='CORE'})
            if ok then added=added+1 else left=left+1 end
        end
    end
    return added,left
end
function P.FromGroup(id)
    return P.AddMany(id,P.GroupSnapshot())
end
-- The confirmed players of an own event (applications and confirmed entries), with role and, where known, class.
function P.EventSnapshot(eventID)
    local S=Z.ScheduledGroups;local e=S and S.GetOwned(eventID);local out={};if not e then return nil end
    local function classOf(key)local peer=Z.db.peers[key];local c=peer and peer.data and peer.data.classFile;return classOK(c)and c or nil end
    local keys={};for key,p in pairs(e.participants)do if p.state=='CONFIRMED'then keys[#keys+1]=key end end;table.sort(keys)
    for _,key in ipairs(keys)do local p=e.participants[key];local c=Z.db.contacts[key];local name=c and c.target or p.target
        if name then out[#out+1]={name=name,classFile=classOf(key),role=p.role}end end
    keys={};for key,p in pairs(e.places or{})do if p.state=='CONFIRMED'then keys[#keys+1]=key end end;table.sort(keys)
    for _,key in ipairs(keys)do local p=e.places[key];out[#out+1]={name=p.name,classFile=p.classFile,role=p.role}end
    return out
end
function P.FromEvent(id,eventID)
    local list=P.EventSnapshot(eventID);if not list then return nil,'This activity is no longer available.'end
    return P.AddMany(id,list)
end
return P

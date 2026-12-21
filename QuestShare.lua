-- Read-only interface for ZENIAL Quest: thin wrapper around QuestHelper and QuestGroups. No own logic, data or network
-- messages; every result is a copy, so the caller cannot change Community's state. Version 1 is the shape below.
local Z,L,A=ZenialCommunity,ZenialCommunity.Logic,ZenialCommunity.Adapter
local Q,G=Z.QuestHelper,Z.QuestGroups
local S={API_VERSION=1,INTERVAL=5};Z.QuestShare=S
local listeners,nextCheck,lastSignature={},0,nil
local function copyIDs(list)local out={};for i,id in ipairs(list or{})do out[i]=id end;return out end
-- true when the own scan is fresh and sharing is on; otherwise false and a short reason.
function S.Ready()
    if not Z.db or not Q.Sharing()then return false,"sharing-off"end
    if Q.scanState~="ready"or not Q.sampleAt or A.Now()-Q.sampleAt>Q.TTL then return false,"no-scan"end
    return true
end
local function mapOf(key)
    local peer=Z.db.peers[key];local at=peer and peer.location
    if at and L.Int(at.mapID,1,100000)and A.Now()-(at.at or 0)<=300 then return at.mapID end
    return 0
end
local function entries(wanted)
    local out={}
    if not S.Ready()then return out end
    Q.VisitMatches(function(m)
        local quests=copyIDs(m.quests);table.sort(quests)
        out[#out+1]={key=m.key,name=m.target,classFile=m.classFile,level=m.level,status=m.status,free=m.free==true,inGroup=m.inGroup==true,mapID=mapOf(m.key),quests=quests}
    end,wanted)
    table.sort(out,function(a,b)
        if a.free~=b.free then return a.free end
        if #a.quests~=#b.quests then return#a.quests>#b.quests end
        if a.name~=b.name then return a.name<b.name end
        return a.key<b.key
    end)
    return out
end
function S.Matches()return entries()end
-- Partners whose shared log holds one of these quests, whether or not the quest is in the own log. Same shape as Matches.
S.MAX_WANTED=60
function S.Holders(questIDs)
    if type(questIDs)~="table"then return{}end
    local wanted={}
    for i=1,math.min(#questIDs,S.MAX_WANTED)do local id=questIDs[i];if L.Int(id,1,10000000)then wanted[id]=true end end
    if not next(wanted)then return{}end
    return entries(wanted)
end
function S.Suggestions(maxMembers)
    local out={}
    if not S.Ready()then return out end
    if maxMembers~=nil and not L.Int(maxMembers,1,G.MAX_MEMBERS)then maxMembers=nil end
    for _,s in ipairs((G.BuildSuggestions({maxMembers=maxMembers})))do
        local names={};for i,n in ipairs(s.names)do names[i]=n end
        local keys={};for i,k in ipairs(s.memberKeys)do keys[i]=k end
        out[#out+1]={key=s.key,memberKeys=keys,names=names,coverageIDs=copyIDs(s.coverageIDs),intersectionIDs=copyIDs(s.intersectionIDs),
            coverageCount=s.coverageCount,intersectionCount=s.intersectionCount,availableCount=s.availableCount,groupedCount=s.groupedCount,unavailableCount=s.unavailableCount}
    end
    return out
end
local function validQuest(id)return L.Int(id,1,10000000)end
function S.CanInvite(key,questID)
    if type(key)~="string"or not validQuest(questID)or not S.Ready()then return false,"Quest data unavailable."end
    return Q.CanInvite(key,questID)
end
function S.Invite(key,questID)
    if type(key)~="string"or not validQuest(questID)or not S.Ready()then return false,"Quest data unavailable."end
    return Q.Invite(key,questID)
end
-- Opens ZENIAL Chat's conversation or Community's own whisper box for a partner with a fresh shared log; nothing is sent.
function S.Whisper(key)
    if type(key)~="string"or not S.Ready()or not Z.db.contacts[key]or not Q.Record(key)then return false end
    local contact=Z.db.contacts[key];return contact~=nil and A.Whisper(contact.target)==true
end
-- Opens the shared quests page, with the quest selected when it is in the own log.
function S.Open(questID)
    local U=Z.UI;if type(U)~="table"or type(U.Create)~="function"or type(U.Navigate)~="function"then return false end
    U.Create();if U.frame and not U.frame:IsShown()then U.frame:Show()end
    if validQuest(questID)and Q.ids and Q.ids[questID]then U.sharedQuestID=questID end
    if not U.Navigate("quests","shared")then return false end
    if type(U.Refresh)=="function"then U.Refresh()end
    return true
end
function S.RegisterListener(owner,fn)
    if owner==nil or type(fn)~="function"then return false end
    for _,l in ipairs(listeners)do if l.owner==owner then l.fn=fn;return true end end
    listeners[#listeners+1]={owner=owner,fn=fn};return true
end
function S.UnregisterListener(owner)
    for i,l in ipairs(listeners)do if l.owner==owner then table.remove(listeners,i);return true end end
    return false
end
-- Called from QuestHelper.Tick. Looks at most every 5 s and only with a listener; calls it when the own scan or a partner's
-- quests, status or place changed since the last look.
function S.Tick()
    if#listeners==0 then return end
    local clock=A.Clock();if clock<nextCheck then return end
    nextCheck=clock+S.INTERVAL
    local parts={tostring(S.Ready()),tostring(Q.sampleAt)}
    for _,m in ipairs(entries())do parts[#parts+1]=m.key..":"..m.status..":"..m.mapID..":"..table.concat(m.quests,",")end
    local signature=table.concat(parts,"\n")
    if signature==lastSignature then return end
    lastSignature=signature
    local list={};for i,l in ipairs(listeners)do list[i]=l.fn end
    for _,fn in ipairs(list)do pcall(fn,"QUESTS")end
end
return S

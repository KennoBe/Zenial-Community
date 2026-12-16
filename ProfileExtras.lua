-- Profile extras: talent build, raid lockouts and spoken languages.
-- Read locally, sent as a P1 record behind the S3 profile (Core.lua) and shown in the member detail.
-- Only IDs and numbers travel: names (talent trees, raids, languages) are resolved on the receiving client.
local Z,L,A=ZenialCommunity,ZenialCommunity.Logic,ZenialCommunity.Adapter
local X={};Z.ProfileExtras=X

X.RAID_REQUEST_EVERY=60
local EXPIRY_STEP=60

-- Talent trees per class in the order the client reports them; the names are English keys of the locale table.
X.TREES={
    WARRIOR={"Arms","Fury","Protection"},PALADIN={"Holy","Protection","Retribution"},HUNTER={"Beast Mastery","Marksmanship","Survival"},
    ROGUE={"Assassination","Combat","Subtlety"},PRIEST={"Discipline","Holy","Shadow"},SHAMAN={"Elemental","Enhancement","Restoration"},
    MAGE={"Arcane","Fire","Frost"},WARLOCK={"Affliction","Demonology","Destruction"},DRUID={"Balance","Feral Combat","Restoration"},
}
-- English keys of the language names (locale table).
X.LANGUAGE_NAMES={de="German",en="English",fr="French",es="Spanish",it="Italian",pt="Portuguese",ru="Russian",pl="Polish"}
local CLIENT_LANGUAGE={deDE="de",enUS="en",enGB="en",frFR="fr",esES="es",esMX="es",itIT="it",ptBR="pt",ptPT="pt",ruRU="ru",plPL="pl"}

local cache={build=nil,raids={},read=false,sig=nil}
local lastRaidRequest

local function db()return Z.db end

-- ===== Reading the client =====
function X.ClientLanguage()
    local locale=type(GetLocale)=="function"and GetLocale()or nil
    return CLIENT_LANGUAGE[locale]
end
-- The chosen languages; without a choice the language of the client.
function X.Languages()
    local d=db();local own=d and L.CleanLanguages(d.languages)
    if own then return own end
    local code=X.ClientLanguage()
    return code and{code}or{}
end
-- Points per tree {a,b,c}, or nil without a build (no points spent or not readable).
function X.ReadBuild()
    local T=Z.CompanionTelemetry;local points=T and T.TalentPoints and T.TalentPoints()
    if type(points)~="table"then return nil end
    local sum=0;for i=1,3 do if not L.Int(points[i],0,100)then return nil end;sum=sum+points[i]end
    if sum==0 then return nil end
    return{points[1],points[2],points[3]}
end
-- Locked raids: instance (map) ID, difficulty, bosses defeated/total and the absolute end of the lock.
-- The map ID is the one in the lockout link; an entry without it is left out.
function X.ReadRaids()
    local out={};local count=A.Call(GetNumSavedInstances)
    if type(count)~="number"or not A.Safe(count)then return out end
    local now=A.Now();if now==0 then return out end
    for i=1,math.min(count,40)do
        local ok,_,_,reset,difficulty,locked,extended,_,isRaid,_,_,total,killed=pcall(GetSavedInstanceInfo,i)
        if ok and A.Safe(reset,difficulty,locked,extended,isRaid,total,killed)and isRaid==true and(locked==true or extended==true)
            and type(reset)=="number"and reset>0 and reset<=60*86400 then
            local link=A.Call(GetSavedInstanceChatLink,i)
            local map,linkDifficulty=nil,nil
            if A.Safe(link)and type(link)=="string"then map,linkDifficulty=link:match("instancelock:[^:|]*:(%d+):(%d+)")end
            map=tonumber(map)
            difficulty=L.Int(difficulty,0,255)and difficulty or tonumber(linkDifficulty)or 0
            total=L.Int(total,0,40)and total or 0
            killed=L.Int(killed,0,total)and killed or 0
            local expires=math.floor((now+reset)/EXPIRY_STEP)*EXPIRY_STEP
            if L.Int(map,1,100000)and L.Int(difficulty,0,255)and L.Int(expires,1,4102444800)then
                out[#out+1]={map=map,difficulty=difficulty,killed=killed,total=total,expires=expires}
            end
        end
    end
    table.sort(out,function(a,b)if a.map~=b.map then return a.map<b.map end;return a.difficulty<b.difficulty end)
    while #out>L.MAX_EXTRA_RAIDS do table.remove(out)end
    return out
end
function X.Collect()
    cache.build=X.ReadBuild();cache.raids=X.ReadRaids();cache.read=true
end

-- ===== What is shared =====
-- The extras as the profile carries them: switched-off parts and expired locks are empty.
function X.Current()
    local d=db();local out={raids={},langs={}}
    if not d or not d.visible then return out end
    if not cache.read then X.Collect()end
    if d.shareBuild~=false then out.build=cache.build end
    if d.shareRaids~=false then
        local now=A.Now();for _,r in ipairs(cache.raids)do if r.expires>now then out.raids[#out.raids+1]=r end end
    end
    if d.shareLanguages~=false then out.langs=X.Languages()end
    return out
end
local function signature(c)
    local parts={c.build and table.concat(c.build,"/")or"-"}
    for _,r in ipairs(c.raids)do parts[#parts+1]=r.map..":"..r.difficulty..":"..r.killed..":"..r.total..":"..math.floor(r.expires/86400)end
    parts[#parts+1]=table.concat(c.langs,",")
    return table.concat(parts,"|")
end
-- The P1 message for the profile with this generation and revision; nil when there is nothing to send.
function X.Message(generation,rev)
    local c=X.Current()
    if not c.build and #c.raids==0 and #c.langs==0 then return nil end
    return{kind="P1",generation=generation or"",rev=rev,build=c.build,raids=c.raids,langs=c.langs}
end
-- Own guild level (GuildProgress.lua) as far as it is shared: visible profile, guild name shared, level known.
function X.OwnGuildLevel()
    local d=db();local P=Z.GuildProgress
    if not d or not d.visible or d.shareGuild==false or not P then return nil end
    local level=P.OwnLevel()
    return L.Int(level,1,L.MAX_GUILD_LEVEL)and level or nil
end
-- The P2 message for the profile with this generation and revision; nil without a level to share.
-- A new level never publishes by itself: the whole guild reaches it at the same moment.
function X.GuildLevelMessage(generation,rev)
    local level=X.OwnGuildLevel()
    if not level then return nil end
    return{kind="P2",generation=generation or"",rev=rev,guildLevel=level}
end
-- A changed result raises the profile revision once and publishes it. Nothing else touches the profile.
function X.Refresh(rescan)
    local d=db();if not d then return false end
    if rescan~=false then X.Collect()end
    local sig=signature(X.Current())
    if sig==cache.sig then return false end
    cache.sig=sig;L.Touch(d);Z.Publish();Z.MarkDirty("profile");return true
end
-- Settings of the profile editor.
function X.SetShare(name,value)
    local d=db();if not d or(name~="shareBuild"and name~="shareRaids"and name~="shareLanguages")or type(value)~="boolean"then return false end
    d.shareBuild=d.shareBuild~=false;d.shareRaids=d.shareRaids~=false;d.shareLanguages=d.shareLanguages~=false
    d[name]=value;X.Refresh(false);Z.MarkDirty("settings");return true
end
function X.SetLanguage(code,on)
    local d=db();if not d or not X.LANGUAGE_NAMES[code]then return false end
    local chosen={};for _,c in ipairs(X.Languages())do chosen[c]=true end
    chosen[code]=on==true or nil
    local list={};for _,c in ipairs(L.EXTRA_LANGUAGES)do if chosen[c]then list[#list+1]=c end end
    d.languages=list;X.Refresh(false);Z.MarkDirty("settings");return true
end

-- ===== Peers =====
-- The extras of a member while they belong to the profile that is shown; the own ones for the own key.
function X.ForMember(key)
    if Z.me and key==Z.me.key then return X.Current()end
    local peer=Z.db and Z.db.peers[key];local e=peer and peer.profileExtras;local s=peer and peer.data
    if e and s and e.generation==(s.generation or"")then return e end
end
-- Guild level of a member: the own one for the own key, otherwise the one that came with the shown profile.
function X.GuildLevelOf(key)
    if Z.me and key==Z.me.key then return X.OwnGuildLevel()end
    local peer=Z.db and Z.db.peers[key];local g=peer and peer.guildLevel;local s=peer and peer.data
    if g and s and s.guild~=""and s.guild~=nil and g.generation==(s.generation or"")and L.Int(g.level,1,L.MAX_GUILD_LEVEL)then return g.level end
end
-- English key of the tree name (locale table), or nil for an unknown class or index.
function X.TreeName(classFile,index)
    local trees=X.TREES[classFile];return trees and trees[index]or nil
end
-- Index of the tree with most points; nil on a tie at the top (no clear main tree).
function X.MainTree(build)
    local best,index,tie=-1,nil,false
    for i=1,3 do
        if build[i]>best then best,index,tie=build[i],i,false elseif build[i]==best then tie=true end
    end
    if best<=0 or tie then return nil end
    return index
end
function X.RaidName(map)
    local name=Z.DungeonData and Z.DungeonData.Name(map)
    if type(name)=="string"and name~=""then return name end
    return Z.T("Instance %d",map)
end
function X.Remaining(seconds)
    if seconds<=0 then return nil end
    local days=math.floor(seconds/86400);local hours=math.floor(seconds%86400/3600);local minutes=math.floor(seconds%3600/60)
    if days>0 then return Z.T("%dd %dh",days,hours)end
    if hours>0 then return Z.T("%dh %dm",hours,minutes)end
    return Z.T("%dm",math.max(1,minutes))
end

-- ===== Events =====
local scheduled={}
local function later(name,seconds,fn)
    if scheduled[name]then return end
    if not(C_Timer and type(C_Timer.After)=="function")then fn();return end
    scheduled[name]=true
    C_Timer.After(seconds,function()scheduled[name]=nil;fn()end)
end
function X.RequestRaids()
    local now=A.Clock()
    if lastRaidRequest and now-lastRaidRequest<X.RAID_REQUEST_EVERY then return false end
    lastRaidRequest=now;A.Call(RequestRaidInfo);return true
end
local function onEvent(_,event,...)
    if not Z.db then return end
    if event=="PLAYER_ENTERING_WORLD"then
        if not X.started then X.started=true;later("raids",15,X.RequestRaids);later("refresh",6,X.Refresh)end
    elseif event=="UPDATE_INSTANCE_INFO"or event=="CHARACTER_POINTS_CHANGED"or event=="PLAYER_TALENT_UPDATE"then
        later("refresh",4,X.Refresh)
    elseif event=="BOSS_KILL"or event=="ENCOUNTER_END"and select(5,...)==1 then
        later("raids",10,X.RequestRaids)
    end
end
if CreateFrame then
    local frame=CreateFrame("Frame");X.frame=frame
    for _,name in ipairs({"PLAYER_ENTERING_WORLD","UPDATE_INSTANCE_INFO","CHARACTER_POINTS_CHANGED","PLAYER_TALENT_UPDATE","BOSS_KILL","ENCOUNTER_END"})do pcall(frame.RegisterEvent,frame,name)end
    frame:SetScript("OnEvent",onEvent)
end
-- For tests: forget what was read and sent.
function X.Reset()cache={build=nil,raids={},read=false,sig=nil};lastRaidRequest=nil;scheduled={};X.started=nil end

local Z,L,A=ZenialCommunity,ZenialCommunity.Logic,ZenialCommunity.Adapter
local W={}
Z.WorldMerge=W

-- Forever reports an empty realm. The world of a character is then taken from the game mode record
-- (C_GameRules.GetCurrentGameModeRecordID, the same id the network compares as "gamemode:<id>").
-- Every login with a known realm teaches "game mode -> realm" account-wide (ZenialCommunityDB.worlds). A character
-- without any realm takes the one realm learned for its game mode; with two realms for one mode nothing is resolved
-- (conflict, visible in the diagnostics). Once a mode has exactly one realm, what the empty realm kept apart moves
-- to that realm once (Run), with a backup that expires after 30 days. Nothing is guessed without the game mode API.
W.BACKUP_DAYS=30
W.reported={}

function W.Mode()
    local rules=C_GameRules
    local id=type(rules)=="table"and A.Call(rules.GetCurrentGameModeRecordID)
    return L.Int(id,1,1000000)and id or nil
end

local function worlds(create)
    local root=ZenialCommunityDB;if type(root)~="table"then return nil end
    if type(root.worlds)~="table"then if not create then return nil end;root.worlds={}end
    return root.worlds
end
-- The one realm known for a game mode. A second value true means a conflict: several realms, none is used.
function W.Realm(mode)
    if not mode then return nil end
    local all=worlds(false);local set=all and all[tostring(mode)]
    if type(set)~="table"then return nil end
    local realm,count
    for name,known in pairs(set)do if known==true and L.Text(name,64)then realm=name;count=(count or 0)+1 end end
    if count==1 then return realm end
    return nil,count and count>1 or nil
end
function W.CurrentRealm()
    local mode=W.Mode();if not mode then return nil end
    local realm,conflict=W.Realm(mode)
    if conflict and not W.reported[mode]then
        W.reported[mode]=true
        if Z.Diagnostics and Z.Diagnostics.Record then Z.Diagnostics.Record("world:conflict",mode)end
    end
    return realm
end
function W.Learn(mode,realm)
    if not mode or not L.Text(realm,64)then return false end
    local all=worlds(true);if not all then return false end
    local key=tostring(mode)
    if type(all[key])~="table"then all[key]={}end
    if all[key][realm]==true then return false end
    all[key][realm]=true
    W.CurrentRealm()
    return true
end
function W.Conflicts()
    local out,all={},worlds(false)
    for mode in pairs(all or{})do local _,conflict=W.Realm(mode);if conflict then out[#out+1]=mode end end
    table.sort(out);return out
end

-- ===== Merge helpers =====
local function copy(value,seen)
    if type(value)~="table"then return value end
    seen=seen or{};if seen[value]then return seen[value]end
    local out={};seen[value]=out;for key,item in pairs(value)do out[key]=copy(item,seen)end
    return out
end
local function same(a,b,depth)
    if a==b then return true end
    if type(a)~="table"or type(b)~="table"or(depth or 0)>8 then return false end
    for k,v in pairs(a)do if not same(v,b[k],(depth or 0)+1)then return false end end
    for k in pairs(b)do if a[k]==nil then return false end end
    return true
end
local function isList(t)local n=0;for _ in pairs(t)do n=n+1 end;return n>0 and n==#t end
local MAX_NAMES={"at","seen","time","count","total","last","rev","seq","clock"}
local function takesMax(name)
    if type(name)~="string"then return false end
    name=string.lower(name)
    for _,part in ipairs(MAX_NAMES)do if name:find(part,1,true)then return true end end
    return false
end
-- Adds what src has and dest lacks. Existing values of dest win; lists are joined without duplicates; counters and
-- times take the larger value. dest tables are changed in place.
local function union(dest,src,name,depth)
    if dest==nil then return src end
    if src==nil or dest==src then return dest end
    if type(dest)~="table"or type(src)~="table"then
        if type(dest)=="number"and type(src)=="number"and takesMax(name)and src>dest then return src end
        return dest
    end
    depth=depth or 0;if depth>12 then return dest end
    if isList(dest)and isList(src)then
        for _,item in ipairs(src)do
            local found=false;for _,other in ipairs(dest)do if same(other,item)then found=true;break end end
            if not found then dest[#dest+1]=item end
        end
        return dest
    end
    for key,item in pairs(src)do dest[key]=union(dest[key],item,key,depth+1)end
    return dest
end
W.Union=union
local function norm(realm)return(string.lower((realm or""):gsub("%s+","")))end
local function scopeOf(realm,faction)return norm(realm).."@"..string.lower(faction)end

-- Rewrites every saved player key of a scope ("<realm>@<faction>@<name>") from the old scope to the new one.
local function mapper(oldScope,newScope,changes)
    return function(key)
        if type(key)~="string"then return key end
        if changes[key]then return changes[key]end
        local scope,name=key:match("^([^@:]*@[^@:]+)@(.+)$")
        if scope==oldScope then return newScope.."@"..name end
        return key
    end
end
-- Moves the entries of a table keyed by player key; an entry that already exists under the new key is joined.
local function keys(bucket,map,touch)
    if type(bucket)~="table"then return end
    local list={};for key in pairs(bucket)do if map(key)~=key then list[#list+1]=key end end
    if #list==0 then return end
    table.sort(list);touch()
    for _,key in ipairs(list)do local dest=map(key);local value=bucket[key];bucket[key]=nil;bucket[dest]=union(bucket[dest],value,key)end
end
local function nested(bucket,map,touch)if type(bucket)=="table"then for _,inner in pairs(bucket)do keys(inner,map,touch)end end end
-- Keys of the form "<player key>:<id>" (scheduled events, trade alerts): the player key is everything before the last colon.
local function tokens(bucket,map,touch)
    if type(bucket)~="table"then return end
    local list={}
    for token in pairs(bucket)do
        local who,rest;if type(token)=="string"then who,rest=token:match("^(.*):([^:]+)$")end
        if who and map(who)~=who then list[#list+1]={token,map(who)..":"..rest}end
    end
    if #list==0 then return end
    table.sort(list,function(a,b)return a[1]<b[1]end);touch()
    for _,move in ipairs(list)do local value=bucket[move[1]];bucket[move[1]]=nil;bucket[move[2]]=union(bucket[move[2]],value,move[1])end
end
local function remapProfile(profile,map,touch)
    for _,field in ipairs({"contacts","peers","blocked","groupFollowSeen","favorites","privateNotes","recipeCatalogs","privateCategories"})do keys(profile[field],map,touch)end
    for _,field in ipairs({"interests","sentApplications","questInterests","sentQuestApplications"})do nested(profile[field],map,touch)end
    if type(profile.applicationAlerts)=="table"then nested(profile.applicationAlerts.group,map,touch);nested(profile.applicationAlerts.quest,map,touch)end
    for _,field in ipairs({"craftOrders","craftOrderHistory"})do
        for _,row in pairs(type(profile[field])=="table"and profile[field]or{})do if type(row)=="table"and map(row.peer)~=row.peer then touch();row.peer=map(row.peer)end end
    end
    for _,plan in pairs(type(profile.materialPlans)=="table"and type(profile.materialPlans.plans)=="table"and profile.materialPlans.plans or{})do
        if type(plan)=="table"and type(plan.order)=="table"and map(plan.order.peer)~=plan.order.peer then touch();plan.order.peer=map(plan.order.peer)end
    end
    if type(profile.tradeStore)=="table"then for _,seen in pairs(type(profile.tradeStore.alertsSeen)=="table"and profile.tradeStore.alertsSeen or{})do tokens(seen,map,touch)end end
    if type(profile.attendance)=="table"then for _,night in pairs(type(profile.attendance.nights)=="table"and profile.attendance.nights or{})do if type(night)=="table"then keys(night.people,map,touch)end end end
    local groups=profile.scheduledGroups
    if type(groups)=="table"then
        for _,event in pairs(type(groups.owned)=="table"and groups.owned or{})do
            if type(event)=="table"then
                if map(event.ownerKey)~=event.ownerKey then touch();event.ownerKey=map(event.ownerKey)end
                keys(event.participants,map,touch)
                keys(event.places,map,touch)
                keys(event.invited,map,touch)
                for _,participant in pairs(type(event.participants)=="table"and event.participants or{})do if type(participant)=="table"and map(participant.via)~=participant.via then touch();participant.via=map(participant.via)end end
            end
        end
        for _,template in pairs(type(groups.templates)=="table"and groups.templates or{})do
            if type(template)=="table"and type(template.base)=="table"and map(template.base.ownerKey)~=template.base.ownerKey then touch();template.base.ownerKey=map(template.base.ownerKey)end
        end
        if type(groups.following)=="table"then
            local list={};for token,follow in pairs(groups.following)do if type(follow)=="table"and map(follow.ownerKey)~=follow.ownerKey then list[#list+1]=token end end;table.sort(list)
            for _,token in ipairs(list)do
                touch();local follow=groups.following[token];follow.ownerKey=map(follow.ownerKey)
                if type(follow.snapshot)=="table"then follow.snapshot.ownerKey=follow.ownerKey end
                local dest=follow.ownerKey..":"..tostring(follow.id);groups.following[token]=nil;groups.following[dest]=union(groups.following[dest],follow,token)
            end
            for _,follow in pairs(groups.following)do if type(follow)=="table"then keys(follow.box,map,touch)end end
        end
        tokens(groups.reminded,map,touch)
    end
end
local function remapStore(store,map,touch)
    if type(store)~="table"then return end
    keys(store.favorites,map,touch);keys(store.notes,map,touch)
    if type(store.categories)=="table"then keys(store.categories.contacts,map,touch)end
    if type(store.diary)=="table"then keys(store.diary.players,map,touch)end
end

local function inCombat()return A.Call(InCombatLockdown)==true end

-- Called once per login before the character record is bound (Main.lua prepareAccount). Returns the number of
-- merged characters. Idempotent: a second run finds nothing left under the empty realm.
function W.Run(root,account,me)
    if type(root)~="table"or type(account)~="table"or type(account.characters)~="table"or type(me)~="table"or Z.offlineOnly then return 0 end
    local mode=W.Mode();if not mode then return 0 end
    if L.Text(me.realm,64)then W.Learn(mode,me.realm)end
    local now=A.Now()
    -- The own record under the empty realm is this character: it carries the current game mode from now on.
    local lowerTarget=type(me.target)=="string"and string.lower(me.target)or nil
    for _,row in pairs(account.characters)do
        if type(row)=="table"and row.realm==""and lowerTarget and type(row.target)=="string"and string.lower(row.target)==lowerTarget and row.faction==me.faction then row.mode=mode end
    end
    -- Characters under the empty realm whose game mode has exactly one known realm.
    local jobs,remaining={},{}
    for key,row in pairs(account.characters)do
        if type(row)=="table"and row.realm==""and(row.faction=="Alliance"or row.faction=="Horde"or row.faction=="Neutral")then
            local realm=L.Int(row.mode,1,1000000)and W.Realm(row.mode)or nil
            local newKey=realm and L.ScopeKey(row.target,realm,row.faction)
            if newKey and L.ScopeKey(row.target,"",row.faction)==key then jobs[#jobs+1]={key=key,row=row,realm=realm,newKey=newKey}
            else remaining[#remaining+1]=row end
        end
    end
    if #jobs==0 then return 0 end
    if inCombat()then return 0 end
    table.sort(jobs,function(a,b)return a.key<b.key end)

    local backup=type(root.worldMergeBackup)=="table"and root.worldMergeBackup or{}
    root.worldMergeBackup=backup
    for _,name in ipairs({"accounts","characters","buckets","social","deck","history","mains"})do if type(backup[name])~="table"then backup[name]={}end end
    backup.backupAt=now;backup.expires=now+W.BACKUP_DAYS*86400
    local function save(kind,key,value)if key~=nil and value~=nil and backup[kind][key]==nil then backup[kind][key]=copy(value)end end

    local changes={}
    for _,job in ipairs(jobs)do changes[job.key]=job.newKey end
    local aliases=type(account.characterAliases)=="table"and account.characterAliases or{};account.characterAliases=aliases

    for _,job in ipairs(jobs)do
        local oldScope,newScope=scopeOf("",job.row.faction),scopeOf(job.realm,job.row.faction)
        local map=mapper(oldScope,newScope,changes)
        -- Character record: the saved player keys of its scope are rewritten, then it moves to the new key.
        local profiles=type(root.characters)=="table"and root.characters or nil
        local profile=profiles and profiles[job.key]
        if type(profile)=="table"then
            save("characters",job.key,profile);save("characters",job.newKey,profiles[job.newKey])
            remapProfile(profile,map,function()end)
            profiles[job.key]=nil;profiles[job.newKey]=union(profiles[job.newKey],profile,job.key)
        end
        -- Records kept per character beside the profile.
        local buckets={
            {"ui",type(root.ui)=="table"and root.ui.characters or nil},{"pvpHelp",root.pvpHelp},
            {"progress",type(root.progress)=="table"and root.progress.characters or nil},{"socialMigration",type(root.socialMigration)=="table"and root.socialMigration.characters or nil},
            {"companion",type(root.companion)=="table"and root.companion.characters or nil}}
        for _,entry in ipairs(buckets)do
            local bucket=entry[2]
            if type(bucket)=="table"and bucket[job.key]~=nil then
                save("buckets",entry[1].."/"..job.key,bucket[job.key]);save("buckets",entry[1].."/"..job.newKey,bucket[job.newKey])
                local value=bucket[job.key];bucket[job.key]=nil;bucket[job.newKey]=union(bucket[job.newKey],value,job.key)
            end
        end
        -- Account list: the row moves with the realm; later lookups by the old key follow the alias.
        save("accounts",job.key,job.row);save("accounts",job.newKey,account.characters[job.newKey])
        job.row.realm=job.realm
        account.characters[job.key]=nil
        local existing=account.characters[job.newKey]
        if type(existing)=="table"then
            existing.lastLogin=math.max(tonumber(existing.lastLogin)or 0,tonumber(job.row.lastLogin)or 0)
            existing.mode=existing.mode or job.row.mode
        else account.characters[job.newKey]=job.row end
        aliases[job.key]=job.newKey
        if account.mainKey==job.key then account.mainKey=job.newKey end
        if Z.Diagnostics and Z.Diagnostics.Record then Z.Diagnostics.Record("world:merge",job.key,job.newKey)end
    end
    -- History entries follow the character that owns them.
    local entries=type(root.history)=="table"and type(root.history.entries)=="table"and root.history.entries or{}
    for _,entry in ipairs(entries)do
        local newKey=type(entry)=="table"and changes[entry.ownKey]
        if newKey then
            local job;for _,candidate in ipairs(jobs)do if candidate.key==entry.ownKey then job=candidate;break end end
            local map=mapper(scopeOf("",job.row.faction),scopeOf(job.realm,job.row.faction),changes)
            for _,field in ipairs({"ownKey","peerKey","contentOwnerKey"})do
                if map(entry[field])~=entry[field]then save("history",entry.id or tostring(entry),entry);entry[field]=map(entry[field])end
            end
        end
    end
    -- Stores shared by every character of a scope move only when no character is left under the empty realm in that
    -- faction and all of them lead to the same realm. Until then the shared data stays where it is.
    local byFaction={}
    for _,job in ipairs(jobs)do
        local f=job.row.faction;local info=byFaction[f]
        if not info then info={realm=job.realm,oldKey=job.key};byFaction[f]=info
        elseif info.realm~=job.realm then info.conflict=true end
    end
    for _,row in ipairs(remaining)do if byFaction[row.faction]then byFaction[row.faction].open=true end end
    local factions={};for f in pairs(byFaction)do factions[#factions+1]=f end;table.sort(factions)
    for _,f in ipairs(factions)do
        local info=byFaction[f]
        if not info.conflict and not info.open then
            local oldScope,newScope=scopeOf("",f),scopeOf(info.realm,f)
            local map=mapper(oldScope,newScope,changes)
            -- The recipe cache is account-wide, so it follows the same rule as the other shared stores.
            if Z.RecipeCache then Z.RecipeCache.Rekey(map)end
            local social=type(root.social)=="table"and root.social or nil
            if social and type(social[oldScope])=="table"then
                save("social",oldScope,social[oldScope]);save("social",newScope,social[newScope])
                local store=social[oldScope];remapStore(store,map,function()end)
                social[oldScope]=nil;social[newScope]=union(social[newScope],store,oldScope)
            end
            local slots=type(root.deck)=="table"and type(root.deck.slots)=="table"and root.deck.slots or nil
            if slots and type(slots[oldScope])=="table"then
                save("deck",oldScope,slots[oldScope]);save("deck",newScope,slots[newScope])
                local moved=slots[oldScope];for index,key in pairs(moved)do moved[index]=map(key)end
                slots[oldScope]=nil;slots[newScope]=union(slots[newScope],moved,oldScope)
            end
            local mains=type(account.mains)=="table"and account.mains or nil
            if mains and mains[oldScope]~=nil then
                save("mains","all",mains)
                local main=changes[mains[oldScope]]or mains[oldScope]
                if mains[newScope]==nil then mains[newScope]=main end
                mains[oldScope]=nil
            end
        end
    end
    account.linkVersion=math.min((tonumber(account.linkVersion)or 1)+1,2147483646)
    return #jobs
end

-- The backup of a merge is dropped after 30 days.
function W.ExpireBackup(root)
    local backup=type(root)=="table"and root.worldMergeBackup
    if backup==nil then return false end
    if type(backup)=="table"and type(backup.expires)=="number"and backup.expires>A.Now()then return false end
    root.worldMergeBackup=nil;return true
end

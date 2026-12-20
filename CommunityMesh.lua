-- Public anti-entropy mesh. Only the explicit public protocol kinds are admitted.
-- Records are statements by peers, never an authenticated private sender.
local Z,L,A,D,B=ZenialCommunity,ZenialCommunity.Logic,ZenialCommunity.Adapter,ZenialCommunity.CommunityDirectory,ZenialCommunity.BattleNetTransport
local function createMesh(optional,scheduled)
local protocol=scheduled and "E"or optional and "Q"or"M"
local M={MAX_RECORDS=(optional or scheduled)and 2048 or 16000,MAX_STORE_BYTES=8388608,MAX_PENDING=256,MAX_PENDING_BYTES=65536,MAX_PARTS=8,CHUNK=1400,SCOPE_IDLE=90000}
if scheduled then Z.ScheduledMesh=M elseif optional then Z.QuestMesh=M else Z.CommunityMesh=M end
local function queueData(route,_,payload,private,dedupe,priority,...)
    return B.QueueData(route,protocol,payload,private,dedupe,optional and 5 or priority,...)
end
-- Whether the other side exchanges this kind of data at all is settled once per connection. The few bytes go before the
-- public records: behind them a busy lounge never answered, and the question was repeated without end.
local function queueGreeting(route,payload,dedupe)return B.QueueData(route,protocol,payload,false,dedupe,90)end
local PUBLIC=scheduled and{SE=true}or optional and{QH=true}or{P=true,B=true,RX=true,PC=true,PU=true,PX=true,MP=true,PD=true,GN=true,TE=true,TG=true}
local TRANSIENT={MP=true,PD=true,GN=true,TE=true,TG=true} -- optional short-lived kinds: never inventoried, never durable, own batch frames
local function enabled()return B.Enabled()and Z.db.autoDiscovery end
local function hash(value)
    local n=5381;for i=1,#value do n=(n*48271+value:byte(i))%2147483647 end
    local high,low=math.floor(n/65536),n%65536
    -- Nonlinear final mixing avoids identical rankings shifted around a ring.
    -- All products remain below 2^53 for deterministic Lua-number arithmetic.
    return string.format("%.0f",(low*low*48271+high*high*16807+low*high*31)%2147483647)
end
local function recordHash(value)
    -- Independent forward/reverse fingerprints avoid a single 31-bit inventory
    -- collision suppressing another origin's state. These are not signatures.
    return string.format("%010d%010d",tonumber(hash(value)),tonumber(hash(value:reverse())))
end
-- New names one neighbour may introduce within ten minutes. Contacts, names that already hold a record and members of
-- the own lounges do not count, so that only invented or unreadable names are slowed down.
M.NEW_ORIGINS,M.NEW_ORIGIN_WINDOW=300,600
-- An optional kind that waited this long goes before the more urgent ones (see optionalKind).
local OPTIONAL_WAIT=30
local function family(kind)return(kind=="PC"or kind=="PU"or kind=="PX")and"PV"or kind end
-- Living records one origin may hold per kind. The id of these kinds is free to choose, so without a limit one sender
-- could fill the store of every participant. Normal use stays far below: PD at most 8 death markers per origin;
-- RX one retraction per closed group, quest or offer within 24 h (receivers keep only the last 32 per player);
-- PV (PC, PU, PX share one call id) one call at a time, 12 calls within 20 minutes is not reached by a player.
local SOFT={B=true,RX=true,PC=true,PU=true,PX=true}
local ORIGIN_LIMIT={PD=8,RX=32,PV=12,TE=4,TG=8}
-- Limits over all origins per group, so that invented origins cannot push out presence and bundles (16000 records in
-- total): short-lived markers (MP, PD, GN) 2048, which is two per player for about 1000 players online and lives
-- 5 to 10 minutes; retractions (RX) 4096, a few per active player and day; PvP calls (PC, PU, PX) 1024, one call per
-- player at a time. Together 7168, so at least 8832 places stay for P and B.
-- Realm ticker events and congratulations (TE, TG) share their own group TK of 512, so they never push out positions
-- or death markers; P and B keep at least 8320 places.
local GROUP_LIMIT={T=2048,RX=4096,PV=1024,TK=512}
local KIND_GROUP={MP="T",PD="T",GN="T",RX="RX",PC="PV",PU="PV",PX="PV",TE="TK",TG="TK"}
local function token(row)
    local suffix=""
    if row.kind=="RX"then local f=Z.Network3.Unpack(row.wire);suffix=f and(f[1]..":"..f[2])or"?"
    elseif row.kind=="PC"or row.kind=="PU"or row.kind=="PX"then local f=Z.Network3.Unpack(row.wire);suffix=f and f[1]or"?"
    elseif row.kind=="PD"then local f=Z.Network3.Unpack(row.wire);suffix=f and f[3]or"?" -- one record per death, not per sender
    elseif row.kind=="TE"or row.kind=="TG"then suffix=Z.RealmTicker and Z.RealmTicker.Token(row.kind,row.wire)or"?" end
    if scheduled then local f=Z.Network3.Unpack(row.wire);suffix=f and f[5]or"?"end
    return L.Identity(row.origin).."/"..family(row.kind).."/"..suffix
end
-- A PD marker lives 600 s from the time of death (row.at), not from reception.
-- PvP calls (PC, PU, PX) are used for 10 minutes: they live 1200 s in the mesh, not a day.
local function lifetime(row)if scheduled then return 900 end;if optional then return 1200 end;if row.kind=="PD"then return 600 end;if row.kind=="PC"or row.kind=="PU"or row.kind=="PX"then return 1200 end;return(row.kind=="P"or TRANSIENT[row.kind])and 300 or 86400 end
local function validSession(session,now)
    if not L.Text(session,32)or not session:match("^%d+%.%d+%.%d+$")then return false end
    local epoch=tonumber(session:match("^(%d+)%."))
    return L.Int(epoch,1,4102444800)and epoch<=(now or A.Now())+Z.Network3.SESSION_FUTURE
end
local function newer(row,old)
    if not old then return true end
    if row.session==old.session then return row.seq>old.seq end
    local a,b=tonumber(row.session:match("^(%d+)%.")),tonumber(old.session:match("^(%d+)%."))
    if a and b and a~=b then return a>b end
    local x,y=tonumber(row.session:match("^%d+%.(%d+)%.")),tonumber(old.session:match("^%d+%.(%d+)%."))
    if x and y and x~=y then return x>y end
    return row.at>old.at
end
local function validate(row,now)
    now=now or A.Now()
    if type(row)~="table"or not PUBLIC[row.kind]or not L.Text(row.origin,49)or not L.Identity(row.origin)or not row.origin:find(" ",1,true)
        or not validSession(row.session,now)or not L.Int(row.seq,0,2147483646)
        or not L.Int(row.at,1,4102444800)or row.at>now+Z.Network3.SESSION_FUTURE or now-row.at>lifetime(row)
        or not L.Text(row.realm,64)or D.World(row.realm)~=D.OwnWorld()or not D.RegionMatches(row.region)or row.project~=D.Project()
        or type(row.wire)~="string"or#row.wire>L.MAX_BYTES then return false end
    if scheduled then local e=Z.ScheduledGroups and Z.ScheduledGroups.DecodeRecord(row.wire);return e and e.session==row.session and e.at==row.at or false end
    if optional then local q=Z.QuestHelper.DecodeRecord(row.wire);return q and q.session==row.session and q.at==row.at or false end
    local f=Z.Network3.Unpack(row.wire)
    if row.kind=="P"then
        if not f or#f~=17 or#row.wire>238 or f[1]~="P"or f[2]~="3"or f[3]~=row.session or f[5]~=Z.me.faction or D.World(f[4])~=D.World(row.realm)
            or not L.Text(f[6],16,true)or not L.Text(f[8],16,true)or not({AVAILABLE=true,AFK=true,BUSY=true,GROUP=true})[f[9]]
            or not L.Text(f[10],48,true)or f[10]~=""and not f[10]:match("^[%d,]+$")or(f[16]~="all"and f[16]~="zone")then return false end
        for _,i in ipairs({7,11,12,13,14,15,17})do
            local max=i==7 and 100 or i==15 and 1 or(i==14 or i==17)and 1000000 or 2147483646
            if not L.Int(tonumber(f[i]),0,max)then return false end
        end
        return true
    end
    if row.kind=="MP"then
        local position=Z.Network3.DecodeMapPosition(row.wire)
        return position and position.session==row.session and position.at==row.at or false
    end
    if row.kind=="PD"then
        local death=Z.Network3.DecodePvPDeath(row.wire)
        return death and death.session==row.session and death.at==row.at or false
    end
    if row.kind=="GN"then
        local guild=Z.Network3.DecodeGuild(row.wire)
        return guild and guild.session==row.session and guild.at==row.at or false
    end
    if row.kind=="TE"or row.kind=="TG"then
        local e=Z.RealmTicker and Z.RealmTicker.Decode(row.kind,row.wire);return e and e.session==row.session and e.at==row.at or false
    end
    if row.kind=="B"then
        local s=L.Decode(row.wire,A.Now());return s and s.kind=="S3"and s.generation==row.session and s.faction==Z.me.faction
            and s.community==""and s.class==""and s.classFile==""and s.level==0 and s.guild==""and s.guid==""and s.roles==""
            and s.note==""and s.professionNote==""and#s.professions==0 and#s.linkAlts==0
    end
    if row.kind=="RX"then return f and#f==3 and({G=true,Q=true,M=true})[f[1]]and L.Text(f[2],32)and L.Int(tonumber(f[3]),0,2147483646)end
    if row.kind=="PX"then return f and#f==2 and L.Text(f[1],32)and L.Int(tonumber(f[2]),0,2147483646)end
    return f and#f==10 and L.Text(f[1],32)and f[1]:match("^[%d%.]+$")and L.Int(tonumber(f[2]),1,2147483646)
        and L.Int(tonumber(f[3]),1,4102444800)and L.Int(tonumber(f[4]),1,4102444800)and tonumber(f[3])<=tonumber(f[4])
        and L.Int(tonumber(f[5]),0,1000000)and L.Text(f[6],64,true)and L.Text(f[7],64,true)
        and L.Int(tonumber(f[8]),0,1)and L.Int(tonumber(f[9]),0,10000)and L.Int(tonumber(f[10]),0,10000)
end
-- Presence/position rows live for minutes; they are relayed from memory
-- only and never written to the account-wide SavedVariables store.
local function durable(row)return row.kind~="P"and not TRANSIENT[row.kind]end
local function persist()
    if optional or scheduled or not M.scope or not M.region then return end -- No persistent public cache under an unknown region.
    D.config.stores[M.scope]=M.durable;D.config.storeUsed[M.scope]=A.Now()
end
function M.Initialize()
    if optional and Z.QuestHelper and Z.QuestHelper.quests then Z.QuestHelper.publishedSignature=nil;Z.QuestHelper.nextRefresh=0 end
    M.records,M.durable,M.index,M.keys,M.pending,M.assemblies,M.byOrigin,M.sync,M.ignored={},{},{},{},{},{},{},{},{};M.intake={}
    M.groupCount,M.refused,M.refusedCount,M.want,M.wantAt,M.nextWant={},{},0,{},{},0
    M.bytes,M.pendingBytes,M.assemblyBytes=0,0,0;M.pendingCount=0;M.nextBatch=A.Clock()+2;M.nextSync=A.Clock()+10;M.nextExpire=0;M.groupTurns={};M.cursors={};M.replay={};M.replies={};M.presenceGen=(M.presenceGen or 0)+1;if M.presenceDirty then M.presenceDirty={}end
    M.stats={published=0,received=0,forwarded=0,duplicates=0,rejected=0,dropped=0,reconciled=0,quota=0,short=0}
    M.region=D.Region()
    M.scope=tostring(M.region or 0)..":"..tostring(D.Project()or 0)..":"..tostring(D.OwnWorld())..":"..Z.me.faction
    local raw=not optional and not scheduled and M.region and D.config.stores[M.scope]or nil
    D.config.stores["0:"..tostring(D.Project()or 0)..":"..tostring(D.OwnWorld())..":"..Z.me.faction]=nil
    local now=A.Now();if A.PublicTable(raw)then for _,row in pairs(raw)do
        if M.bytes>=M.MAX_STORE_BYTES or#M.keys>=M.MAX_RECORDS then break end
        if A.PublicTable(row)and A.Safe(row.origin,row.session,row.seq,row.at,row.kind,row.wire,row.realm,row.region,row.project)and durable(row)and validate(row,now)then
            local id=token(row);if not M.records[id]and M.bytes+#row.wire<=M.MAX_STORE_BYTES then
                local g=KIND_GROUP[row.kind];if g then M.groupCount[g]=(M.groupCount[g]or 0)+1 end
                M.records[id]=row;M.durable[id]=row;M.bytes=M.bytes+#row.wire;M.keys[#M.keys+1]=id;local h=recordHash(id);M.index[h]=M.index[h]or{};M.index[h][id]=true
                local origin=L.Identity(row.origin);M.byOrigin[origin]=M.byOrigin[origin]or{};M.byOrigin[origin][id]=true
            end
        end
    end end
    -- Keep account-level storage bounded across many characters/worlds: a scope
    -- idle longer than the longest record lifetime holds only expired rows, and
    -- at most eight scopes survive, least recently used first out. Older saves
    -- without a use time start their idle clock now.
    local used=D.config.storeUsed or{};D.config.storeUsed=used;for scope in pairs(used)do if not D.config.stores[scope]then used[scope]=nil end end
    local scopes={};for scope in pairs(D.config.stores)do
        if not L.Int(used[scope],1,4102444800)then used[scope]=now end
        if scope~=M.scope and now-used[scope]>M.SCOPE_IDLE then D.config.stores[scope]=nil;used[scope]=nil else scopes[#scopes+1]=scope end
    end
    table.sort(scopes,function(a,b)if a==b then return false end;if a==M.scope or b==M.scope then return a==M.scope end;if used[a]~=used[b]then return used[a]>used[b]end;return a<b end)
    for i=#scopes,9,-1 do D.config.stores[scopes[i]]=nil;used[scopes[i]]=nil end
    persist()
end
function M.Candidates()
    if M.candidateSource==D.candidates and M.candidateAssignment==table.concat(D.config.assignment,",")and A.Clock()<(M.candidateUntil or 0)then return M.candidateList end
    local pool,chosen={},{}
    for id,c in pairs(D.candidates)do for group in pairs(c.groups)do pool[group]=pool[group]or{};pool[group][#pool[group]+1]=id end end
    for _,list in pairs(pool)do
        -- One hash per candidate instead of two per comparison.
        local score={};for _,id in ipairs(list)do score[id]=tonumber(hash(tostring(D.config.seed)..":"..id))end
        table.sort(list,function(a,b)return score[a]<score[b]end)
        local picked=0
        for _,id in ipairs(list)do local failed=B.failed["BNET:"..id]
            if not failed or A.Clock()>=failed then chosen[id]=true;picked=picked+1;if picked>=8 then break end end
        end
    end
    local result={};for id in pairs(chosen)do result[#result+1]=id end;table.sort(result)
    M.candidateSource=D.candidates;M.candidateAssignment=table.concat(D.config.assignment,",");M.candidateUntil=A.Clock()+5;M.candidateList=result;return result
end
local function pools()
    if M.poolSource==D.candidates and A.Clock()<(M.poolUntil or 0)then return M.poolList end
    local result={}
    for _,route in pairs(B.routes or{})do if route.transport=="BNET"and(not optional or route.questHelper)and(not scheduled or route.scheduledGroups)then
        local c=D.candidates[route.target];if c then for group in pairs(c.groups)do result[group]=result[group]or{};result[group][#result[group]+1]=route end end
    end end
    for _,list in pairs(result)do
        for _,route in ipairs(list)do route.meshScore=route.meshScore or tonumber(hash("pool:"..D.config.seed..":"..route.target))end
        table.sort(list,function(a,b)return a.meshScore<b.meshScore end)
        while#list>8 do table.remove(list)end
    end
    M.poolSource=D.candidates;M.poolUntil=A.Clock()+2;M.poolList=result;return result
end
-- Short records. Most presence reports repeat the previous one word for word, and a position needs little beside the
-- origin that its presence already names. A neighbour that announced it can read them (route.compact) gets such records
-- in one frame {"C", presences, positions}: a presence as "record:content:seq:at", a position as
-- "presence record:session:seq:at:map:x:y". Numbers are base 36, the first two fields fingerprints. The receiver builds
-- the complete record again and treats it like any other; what it cannot build it asks for with the usual request (Q).
local MAX_SHORT=160 -- records per frame, both lists together
local function base36(n)
    local out="";repeat local d=n%36;out=string.char(d<10 and 48+d or 87+d)..out;n=(n-d)/36 until n==0
    return out
end
local function shortHash(value)return base36(tonumber(hash(value)))end
local function shortID(id)local h=recordHash(id);return base36(tonumber(h:sub(1,10))).."."..base36(tonumber(h:sub(11)))end
local contentHashes=setmetatable({},{__mode="k"})
local function contentHash(row)local h=contentHashes[row];if not h then h=shortHash(row.wire);contentHashes[row]=h end;return h end
local function positionWire(session,at,mapID,x,y)return Z.Network3.Pack({session,at,mapID,x,y})end
-- The short form of a waiting record, or false when it has to be sent in full.
local function shortForm(id,p)
    if p.short==nil then
        local row=p.row;p.short=false
        if row.kind=="P"and p.renewal then
            p.short=shortID(id)..":"..contentHash(row)..":"..base36(row.seq)..":"..base36(row.at)
        elseif row.kind=="MP"then
            local presenceID=L.Identity(row.origin).."/P/";local presence=M.records[presenceID];local f=Z.Network3.DecodeMapPosition(row.wire)
            if presence and f and presence.session==row.session and presence.realm==row.realm and presence.region==row.region and presence.project==row.project
                and positionWire(f.session,f.at,f.mapID,f.x,f.y)==row.wire then
                p.short=table.concat({shortID(presenceID),shortHash(row.session),base36(row.seq),base36(f.at),base36(f.mapID),base36(f.x),base36(f.y)},":")
            end
        end
    end
    return p.short
end
local function enqueue(id,source,renewal)
    local row=M.records[id];if not row then return false end
    -- The guild name is never urgent: it ranks below the other optional kinds, so that it only travels when no
    -- position or death marker waits for the same neighbour (one optional kind per frame, see flush).
    local priority=optional and 5 or row.kind=="GN"and 3 or row.kind=="TG"and 4 or TRANSIENT[row.kind]and 5 or row.kind=="P"and 70 or row.kind=="B"and row.seq<=2 and 10 or 80
    local old=M.pending[id]
    if old then M.pendingBytes=M.pendingBytes-#old.row.wire;M.pending[id]=nil;M.pendingCount=M.pendingCount-1 end
    while M.pendingCount>=M.MAX_PENDING or M.pendingBytes+#row.wire>M.MAX_PENDING_BYTES do
        local discard,lowest
        for pendingID,p in pairs(M.pending)do
            if p.priority<=priority and(not lowest or p.priority<lowest.priority or p.priority==lowest.priority and p.row.at<lowest.row.at)then discard,lowest=pendingID,p end
        end
        if not discard then break end
        M.pending[discard]=nil;M.pendingCount=M.pendingCount-1;M.pendingBytes=M.pendingBytes-#lowest.row.wire;M.stats.dropped=M.stats.dropped+1
    end
    if M.pendingCount>=M.MAX_PENDING or M.pendingBytes+#row.wire>M.MAX_PENDING_BYTES then M.stats.dropped=M.stats.dropped+1;return false end
    -- The waiting time goes on when a newer version replaces one that nobody got yet.
    local waiting=old and next(old.sent)==nil and old.queuedAt or A.Clock()
    -- Nobody has the content yet when the version before was still waiting in full.
    if old and not old.renewal and next(old.sent)==nil then renewal=false end
    M.pending[id]={row=row,source=source,sent={},parts={},priority=priority,queuedAt=waiting,renewal=renewal==true};M.pendingCount=M.pendingCount+1;M.pendingBytes=M.pendingBytes+#row.wire;return true
end
local function removePending(id)
    local p=M.pending[id];if p then M.pendingBytes=M.pendingBytes-#p.row.wire;M.pendingCount=M.pendingCount-1;M.pending[id]=nil end
end
-- Removes one record from every structure that references it (except M.keys).
local function drop(id,row)
    M.records[id]=nil;M.durable[id]=nil;M.bytes=M.bytes-#row.wire;removePending(id)
    if row.kind=="P"and M.presenceDirty then M.presenceDirty[id]=true end
    local g=KIND_GROUP[row.kind];if g and M.groupCount[g]then M.groupCount[g]=math.max(0,M.groupCount[g]-1)end
    local h=recordHash(id);local set=M.index[h];if set then set[id]=nil;if not next(set)then M.index[h]=nil end end
    local origin=L.Identity(row.origin);set=M.byOrigin[origin];if set then set[id]=nil;if not next(set)then M.byOrigin[origin]=nil end end
end
-- The local network keeps a prepared list of the presences (LocalNetwork buildOffer). It sets M.presenceDirty to a table and
-- takes the ids of changed presences from it; after anything else than Accept or drop touched M.records (reset, a test
-- writing rows directly) it calls for a new list with M.InvalidatePresence.
function M.InvalidatePresence()M.presenceGen=(M.presenceGen or 0)+1 end
-- Single ordered pass with a write pointer; table.remove per hit is quadratic.
local function compact(remove)
    local keys,w=M.keys or{},0
    for i=1,#keys do local id=keys[i];local row=M.records[id]
        if row and not remove(id,row)then w=w+1;keys[w]=id elseif row then drop(id,row)end
    end
    for i=#keys,w+1,-1 do keys[i]=nil end
end
local function apply(row)
    if L.Identity(row.origin)==L.Identity(Z.me.target)then return true end
    if scheduled then if Z.ScheduledGroups then Z.ScheduledGroups.Invalidate()end;if Z.MarkDirty then Z.MarkDirty("scheduled")end;return true end
    if optional then if Z.MarkDirty then Z.MarkDirty("questHelper")end;return true end
    local N=Z.Network3;N.meshContext={at=row.at,origin=row.origin,session=row.session,seq=row.seq}
    local ok,changed=N.ProcessComplete(row.origin,"PUBLIC",row.kind,row.wire)
    N.meshContext=nil
    if ok and changed~=false and Z.MarkDirty then Z.MarkDirty(row.kind)end
    return ok
end
function M.Accept(row,source,own)
    if not enabled()or not validate(row)then M.stats.rejected=M.stats.rejected+1;return false end
    if scheduled then Z.ScheduledGroups.CacheRecord(row)end
    if not own and Z.Network3.PublicSessionAllowed and not Z.Network3.PublicSessionAllowed(row.origin,row.session)then M.stats.rejected=M.stats.rejected+1;return false end
    local key=L.ScopeKey(row.origin,Z.me.realm,Z.me.faction)
    if key==Z.me.key and not own then return false end
    if key and Z.db.blocked[key]then if L.Count(M.ignored)<M.MAX_RECORDS then M.ignored[recordHash(token(row))]=key end;return false end
    local intake
    if not own and source and not optional and not scheduled and not M.byOrigin[L.Identity(row.origin)]and not(key and Z.db.contacts[key])and not D.Knows(row.origin)then
        local clock=A.Clock();intake=M.intake[source]
        if not intake or clock-intake.at>=M.NEW_ORIGIN_WINDOW then intake={at=clock,count=0};M.intake[source]=intake end
        if intake.count>=M.NEW_ORIGINS then M.stats.quota=M.stats.quota+1;return false,"quota"end
    end
    local id=token(row);local old=M.records[id]
    -- A stored record that has outlived its lifetime no longer outranks a valid one: it only waits for the next
    -- prune. (Needed when confirmed participants carry on a scheduled event after its organizer's last own
    -- announcement has run out; their records rank below every real session of the organizer.)
    if not newer(row,old)and not(old and A.Now()-old.at>lifetime(old))then
        -- A neighbour that hands in the waiting version itself does not need it any more.
        local p=source and M.pending[id];if p and p.row.session==row.session and p.row.seq==row.seq then p.sent[source]=true end
        M.stats.duplicates=M.stats.duplicates+1;return true
    end
    local limit=not old and(not own or row.kind=="PD")and ORIGIN_LIMIT[family(row.kind)]
    if limit then
        local live,now,kind=0,A.Now(),family(row.kind)
        for other in pairs(M.byOrigin[L.Identity(row.origin)]or{})do local r=M.records[other];if r and family(r.kind)==kind and now-r.at<=lifetime(r)then live=live+1 end end
        if live>=limit then M.stats.rejected=M.stats.rejected+1;return false end
    end
    if not old and#M.keys>=M.MAX_RECORDS or M.bytes-(old and#old.wire or 0)+#row.wire>M.MAX_STORE_BYTES then M.stats.dropped=M.stats.dropped+1;return false end
    -- Only what the application accepted is stored and passed on. The short-lived kinds (one record per origin, at most
    -- 8 markers) are exempt: their application also refuses for purely local reasons, which must not stop the relay.
    local group=KIND_GROUP[row.kind]
    if group and not old and not own and(M.groupCount[group]or 0)>=GROUP_LIMIT[group]then M.stats.dropped=M.stats.dropped+1;return false end
    -- A refusal only because the origin has no known presence or is offline does not stop the relay: stored data
    -- (B, RX, PvP calls) reaches others through the mesh. A refusal because of the content does.
    if not own and not TRANSIENT[row.kind]and not apply(row)then
        local peer=key and Z.db.peers[key]
        if not(SOFT[row.kind]and(not peer or not peer.cap30 or not Z.Network3.IsOnline(key)))then M.stats.rejected=M.stats.rejected+1;return false end
    end
    if not old then
        if intake then intake.count=intake.count+1 end
        M.keys[#M.keys+1]=id;local h=recordHash(id);M.index[h]=M.index[h]or{};M.index[h][id]=true
        local origin=L.Identity(row.origin);M.byOrigin[origin]=M.byOrigin[origin]or{};M.byOrigin[origin][id]=true
        if group then M.groupCount[group]=(M.groupCount[group]or 0)+1 end
    end
    M.records[id]=row;M.bytes=M.bytes-(old and#old.wire or 0)+#row.wire;M.durable[id]=durable(row)and row or nil
    if row.kind=="P"and M.presenceDirty then M.presenceDirty[id]=true end
    if not own then if TRANSIENT[row.kind]then apply(row)end;M.stats.received=M.stats.received+1 end
    enqueue(id,source,old~=nil and old.session==row.session and old.wire==row.wire);persist();return true
end
-- Hands in a record on behalf of another origin, as if it had arrived from a neighbour: it is validated, ranked
-- and forwarded like any received record. Used for scheduled events carried on by their confirmed participants.
function M.Relay(origin,session,seq,at,kind,wire)
    if not enabled()or not PUBLIC[kind]then return false end
    return M.Accept({origin=origin,session=session,seq=seq,at=at,kind=kind,wire=wire,realm=D.WorldToken(),region=D.Region()or 0,project=D.Project()},nil,false)
end
function M.Publish(kind,wire)
    if not enabled()or not PUBLIC[kind]then return nil end
    D.config.serial=math.min(2147483646,D.config.serial+1)
    local row={origin=Z.me.target,session=Z.session,seq=D.config.serial,at=A.Now(),kind=kind,wire=wire,realm=D.WorldToken(),region=D.Region()or 0,project=D.Project()}
    if scheduled then local e=Z.ScheduledGroups.DecodeRecord(wire);if not e then return nil end;row.at=e.at end
    if optional then local q=Z.QuestHelper.DecodeRecord(wire);if not q then return nil end;row.at=q.at end
    if kind=="MP"then
        local position=Z.Network3.DecodeMapPosition(wire);if not position then return nil end
        row.at=position.at -- Keep the actual sample time, including at a second boundary.
    end
    if kind=="PD"then
        local death=Z.Network3.DecodePvPDeath(wire);if not death then return nil end
        row.at=death.at -- The marker expires 600 s after the death itself.
    end
    if kind=="GN"then
        local guild=Z.Network3.DecodeGuild(wire);if not guild then return nil end
        row.at=guild.at
    end
    if kind=="TE"or kind=="TG"then
        local e=Z.RealmTicker and Z.RealmTicker.Decode(kind,wire);if not e then return nil end
        row.at=e.at
    end
    if M.Accept(row,nil,true)then M.stats.published=M.stats.published+1;return"mesh."..row.seq end
end
-- (Re)starts the direct delivery of death markers and the newest positions for one neighbour; any earlier state of that route is replaced.
function M.ReplayTo(route)
    if M.replay and route and route.transport=="BNET"then M.replay[route.target]={due=A.Clock()+3,round=1}end
end
function M.OnConnected(route)
    if not enabled()then return end
    if scheduled then
        if route.transport=="BNET"then queueGreeting(route,"H1","scheduled-hello:"..route.target)end
        return
    end
    if optional then
        if route.transport=="BNET"then queueGreeting(route,"H1","quest-hello:"..route.target)end
        return
    end
    M.ReplayTo(route)
    local hasPresence,hasBundle=false,false
    for id,row in pairs(M.records)do if row.origin==Z.me.target and row.session==Z.session then
        if row.kind=="P"then hasPresence=true elseif row.kind=="B"then hasBundle=true end
    end end
    if not hasPresence then Z.Network3.nextPresence=0 end
    if not hasBundle then Z.Network3.pendingPublish=true;Z.Network3.publishDue=math.min(Z.Network3.publishDue or A.Clock(),A.Clock()+2)end
    M.cursors[route.target]=1;M.nextSync=math.min(M.nextSync or A.Clock(),A.Clock()+2)
    if route.transport=="BNET"and L.Count(M.sync)<4 then M.RequestSync(route,1)end
end
local function recordFrame(row,part)
    return Z.Network3.Pack({"U",row.origin,row.session,row.seq,row.at,row.kind,row.realm,row.region,row.project,part,math.ceil(#row.wire/M.CHUNK),row.wire:sub((part-1)*M.CHUNK+1,part*M.CHUNK)})
end
local function batch(frames)local out={};for _,frame in ipairs(frames)do out[#out+1]=#frame..":"..frame end;return table.concat(out)end
local function unbatch(payload)
    local frames,pos={},1
    while pos<=#payload do
        local first,last,length=payload:find("^(%d+):",pos)
        if not first then return nil end;length=tonumber(length)
        if not L.Int(length,1,3700)or last+length>#payload or#frames>=32 then return nil end
        frames[#frames+1]=payload:sub(last+1,last+length);pos=last+length+1
    end
    return frames
end
-- The same page is asked for again after 8, 16, 32 and 64 seconds, then no more: the regular inventory covers the rest.
local SYNC_TRIES=5
function M.RequestSync(route,cursor)
    local old=M.sync[route.target];local tries=old and old.cursor==cursor and not old.missing and old.tries+1 or 1
    if tries>SYNC_TRIES then M.sync[route.target]=nil;return false end
    if not queueData(route,protocol,batch({Z.Network3.Pack({"S",cursor})}),false,"pull:"..route.target,12)then return false end
    M.sync[route.target]={cursor=cursor,at=A.Clock(),tries=tries};return true
end
local function haveVersion(h,version)
    if M.ignored[h]then if Z.db.blocked[M.ignored[h]]then return true else M.ignored[h]=nil end end
    for id in pairs(M.index[h]or{})do local old=M.records[id];if old and not newer(version,old)then return true end end
    -- A version refused because of its content is not asked for again until it expires.
    local refused=M.refused[h]
    if refused then if A.Now()>=refused.untilAt then M.refused[h]=nil;M.refusedCount=M.refusedCount-1 elseif not newer(version,refused)then return true end end
    return false
end
-- One open answer per neighbour (M.replies): a new request replaces it. At most two batches of it wait in the transport
-- queue (keys reply:<target>:1 and :2); Tick adds the next one as soon as one has left. Records are read when their
-- batch is built, so one that expired meanwhile is skipped. A refused batch is tried again every 2 s, six times at most.
local REPLY_SLOTS,REPLY_TRIES,REPLY_AGE=2,6,120
local function replyBatch(a)
    local frames,size={},0
    while a.i<=#a.ids do
        local row=M.records[a.ids[a.i]]
        if a.part>1 and row~=a.row then row=nil end -- replaced between two batches: its other parts would not fit
        if not row or TRANSIENT[row.kind]or a.part>math.ceil(#row.wire/M.CHUNK)then a.i=a.i+1;a.part=1
        else
            a.row=row;local frame=recordFrame(row,a.part);local bytes=#frame+#tostring(#frame)+1
            if bytes<=3700 then
                if size+bytes>3700 then break end
                frames[#frames+1]=frame;size=size+bytes
            end
            a.part=a.part+1
        end
    end
    return frames
end
local function pumpReply(target)
    local a=M.replies[target];if not a then return end
    local route=B.routes["BNET:"..target];local clock=A.Clock()
    if a.i>#a.ids and not next(a.busy)then M.replies[target]=nil;return end
    -- The route table is renewed at every handshake; only another session of the neighbour ends the answer.
    if not route or route.session~=a.session or not enabled()or clock-a.at>REPLY_AGE then M.replies[target]=nil;return end
    a.route=route
    while a.i<=#a.ids and clock>=a.retryAt do
        local slot;for s=1,REPLY_SLOTS do if not a.busy[s]then slot=s;break end end
        if not slot then return end
        local i,part,row=a.i,a.part,a.row
        local frames=replyBatch(a);if#frames==0 then break end
        a.busy[slot]=true
        local function done(status)if status~="superseded"then a.busy[slot]=nil end end
        if not queueData(route,protocol,batch(frames),false,"reply:"..target..":"..slot,20,done)then
            -- Not taken: the same batch is built again later from the saved position.
            a.busy[slot]=nil;a.i,a.part,a.row=i,part,row;a.fails=a.fails+1;a.retryAt=clock+2
            if a.fails>=REPLY_TRIES then M.replies[target]=nil end
            return
        end
        a.fails=0
    end
end
local function replyRecords(route,requested)
    local list={};for _,id in ipairs(requested)do list[#list+1]=id end
    M.replies[route.target]={route=route,session=route.session,ids=list,i=1,part=1,busy={},fails=0,retryAt=0,at=A.Clock()}
    pumpReply(route.target)
end
local function copyRow(row,kind,seq,at,wire)
    return{origin=row.origin,session=row.session,seq=seq,at=at,kind=kind,wire=wire,realm=row.realm,region=row.region,project=row.project}
end
-- Presence may arrive after a bundle during recovery. Apply cached dependent public records without renewing their age.
local function applyDependents(row)
    for id in pairs(M.byOrigin[L.Identity(row.origin)]or{})do local r=M.records[id];if r and r.session==row.session and r.kind~="P"then apply(r)end end
end
local function presenceByHash(h)
    for id in pairs(M.index[h]or{})do local row=M.records[id];if row.kind=="P"then return row end end
end
-- Presences a neighbour named in short form while this client does not hold their content: M.want[neighbour][fingerprint].
-- They are asked for with Q, at most 16 per message, and again after 10 s until the content is there (three times). Every
-- neighbour has its own list, so that one that does not answer holds up nobody else. A position waits here for its presence.
local WANT_MAX,WANT_TRIES,WANT_RETRY=512,3,10
local function want(target,h,row,at,position)
    local now=A.Now()
    if at>now+Z.Network3.SESSION_FUTURE or now-at>300 or row and(row.at>=at or row.origin==Z.me.target)then return end
    if M.ignored[h]and Z.db.blocked[M.ignored[h]]then return end
    local refused=M.refused[h];if refused and now<refused.untilAt and(refused.quota or not position and at<=refused.at)then return end
    local list=M.want[target];if not list then list={};M.want[target]=list end
    local entry=list[h]
    if not entry then if L.Count(list)>=WANT_MAX then return end;entry={since=A.Clock(),tries=0};list[h]=entry end
    if position then if not entry.position or position.at>entry.position.at then entry.position=position end
    elseif not entry.at or at>entry.at then entry.at=at end
end
local function positionRow(row,p)return copyRow(row,"MP",p.seq,p.at,positionWire(row.session,p.at,p.mapID,p.x,p.y))end
local function pumpWanted(target)
    local list,route=M.want[target],B.routes["BNET:"..target];local clock=A.Clock()
    if not route or not list then M.want[target]=nil;return end
    local ask={}
    for h,entry in pairs(list)do
        local row=presenceByHash(h);local p=entry.position
        if p and row and shortHash(row.session)==p.session then entry.position=nil;M.Accept(positionRow(row,p),target,false)end
        if not entry.position and(not entry.at or row and row.at>=entry.at)or clock-entry.since>60
            or entry.tries>=WANT_TRIES and clock-entry.asked>=WANT_RETRY then list[h]=nil
        elseif#ask<16 and entry.tries<WANT_TRIES and(not entry.asked or clock-entry.asked>=WANT_RETRY)then ask[#ask+1]=h end
    end
    if not next(list)then M.want[target]=nil;return end
    if#ask==0 or clock-(M.wantAt[target]or-10)<2 then return end
    table.sort(ask)
    if queueData(route,protocol,batch({Z.Network3.Pack({"Q",unpack(ask)})}),false,"renew:"..target,15)then
        M.wantAt[target]=clock;for _,h in ipairs(ask)do local entry=list[h];entry.asked=clock;entry.tries=entry.tries+1 end
    end
end
-- Records in short form (see shortForm). Returns false when the frame is malformed.
local function receiveShort(route,presences,positions)
    local count=0
    local function number(v)return#v<=7 and tonumber(v,36)or nil end
    local function fingerprint(first,second)
        local a,b=number(first),number(second)
        return L.Int(a,0,2147483647)and L.Int(b,0,2147483647)and string.format("%010d%010d",a,b)or nil
    end
    for item in presences:gmatch("[^;]+")do
        count=count+1;if count>MAX_SHORT then return false end
        local first,second,content,seq,at=item:match("^(%w+)%.(%w+):(%w+):(%w+):(%w+)$")
        if not first then return false end
        local h=fingerprint(first,second);seq,at=number(seq),number(at)
        if not h or not L.Int(seq,0,2147483646)or not L.Int(at,1,4102444800)then return false end
        local row=presenceByHash(h)
        if row and contentHash(row)==content then
            if seq>row.seq and M.Accept(copyRow(row,"P",seq,at,row.wire),route.target,false)then applyDependents(row)
            elseif seq==row.seq then M.Accept(copyRow(row,"P",seq,at,row.wire),route.target,false)end
        else want(route.target,h,row,at)end
    end
    for item in positions:gmatch("[^;]+")do
        count=count+1;if count>MAX_SHORT then return false end
        local first,second,session,seq,at,mapID,x,y=item:match("^(%w+)%.(%w+):(%w+):(%w+):(%w+):(%w+):(%w+):(%w+)$")
        if not first then return false end
        local h=fingerprint(first,second)
        local p={session=session,seq=number(seq),at=number(at),mapID=number(mapID),x=number(x),y=number(y)}
        if not h or not L.Int(p.seq,0,2147483646)or not L.Int(p.at,1,4102444800)or not L.Int(p.mapID,0,1000000)or not L.Int(p.x,0,10000)or not L.Int(p.y,0,10000)then return false end
        local row=presenceByHash(h)
        if row and shortHash(row.session)==session then M.Accept(positionRow(row,p),route.target,false)else want(route.target,h,row,p.at,p)end
    end
    if M.want[route.target]then pumpWanted(route.target)end
    return true
end
function M.Receive(route,payload)
    if not enabled()or route.transport~="BNET"or type(payload)~="string"or#payload>3796 then return false end
    if scheduled and(payload=="H1"or payload=="A1")then
        local first=not route.scheduledGroups;route.scheduledGroups=true;M.poolUntil=0
        if payload=="H1"then queueGreeting(route,"A1","scheduled-ack:"..route.target)end
        if first then if L.Count(M.sync)<4 then M.RequestSync(route,1)end;if Z.ScheduledGroups then Z.ScheduledGroups.OnPeerOnline(route.name,route.session,true)end end
        return true
    end
    if scheduled and not route.scheduledGroups then return false end
    if optional and(payload=="H1"or payload=="A1")then
        local first=not route.questHelper;route.questHelper=true;M.poolUntil=0
        if payload=="H1"then queueGreeting(route,"A1","quest-ack:"..route.target)end
        if first and L.Count(M.sync)<4 then M.RequestSync(route,1)end
        return true
    end
    if optional and not route.questHelper then return false end
    local frames=unbatch(payload);if not frames then M.stats.rejected=M.stats.rejected+1;return false end
    -- Every message of this and of all earlier versions holds at most one request (Q) and one page request (S) (see
    -- queueData callers: pull, request and page are each sent as a batch of one frame); more are not answered.
    local requestFrames,pageFrames,shortFrames=0,0,0
    for _,wire in ipairs(frames)do
        local f=Z.Network3.Unpack(wire)
        if not f then return false end
        if f[1]=="U"and#f==12 and(f[6]=="LY"or f[6]=="L2")then
            M.stats.dropped=M.stats.dropped+1 -- layer records of older clients: ignored, neither stored nor relayed
        elseif f[1]=="U"and#f==12 then
            local row={origin=f[2],session=f[3],seq=tonumber(f[4]),at=tonumber(f[5]),kind=f[6],realm=f[7],region=tonumber(f[8]),project=tonumber(f[9])}
            local part,total=tonumber(f[10]),tonumber(f[11]);local chunk=f[12]
            if not PUBLIC[row.kind]or not L.Text(row.origin,49)or not L.Identity(row.origin)or not validSession(row.session)or not L.Int(row.seq,0,2147483646)
                or not L.Int(part,1,M.MAX_PARTS)or not L.Int(total,part,M.MAX_PARTS)or#chunk>M.CHUNK then return false end
            local assemblyKey=row.origin..":"..row.session..":"..row.seq..":"..row.kind
            local p=M.assemblies[assemblyKey]
            if not p then
                -- 256 places for the whole mesh, at most 48 of them per neighbour (a neighbour has about 24 records in
                -- flight per round); a half-sent record no longer blocks the others.
                local own=0;for _,other in pairs(M.assemblies)do if other.route==route.target then own=own+1 end end
                if L.Count(M.assemblies)>=256 or own>=48 then M.stats.dropped=M.stats.dropped+1;return false end
                p={row=row,total=total,chunks={},size=0,at=A.Clock(),header=table.concat(f,"\t",2,9),route=route.target};M.assemblies[assemblyKey]=p
            end
            if p.header~=table.concat(f,"\t",2,9)or p.total~=total or p.chunks[part]and p.chunks[part]~=chunk then return false end
            if not p.chunks[part]then
                if M.assemblyBytes+#chunk>262144 or p.size+#chunk>L.MAX_BYTES then
                    -- No empty entry stays behind, and an assembly that outgrew the size limit is void.
                    if p.size==0 or p.size+#chunk>L.MAX_BYTES then M.assemblies[assemblyKey]=nil;M.assemblyBytes=M.assemblyBytes-p.size end
                    return false
                end
                -- Every new part renews the 45 s window; parts of one record arrive over several rounds.
                p.chunks[part]=chunk;p.size=p.size+#chunk;M.assemblyBytes=M.assemblyBytes+#chunk;p.at=A.Clock()
            end
            local complete=true;for i=1,total do if not p.chunks[i]then complete=false;break end end
            if complete then
                M.assemblies[assemblyKey]=nil;M.assemblyBytes=M.assemblyBytes-p.size;row.wire=table.concat(p.chunks)
                local accepted,reason=M.Accept(row,route.target,false)
                -- A record refused here counts as dealt with for the running comparison, or it would be requested again forever.
                if not accepted then
                    local h=recordHash(token(row));for _,s in pairs(M.sync)do if s.missing then s.missing[h]=nil end end
                    for _,list in pairs(M.want)do local e=list[h] -- a newer version than the refused one stays wanted
                        if e and(reason=="quota"or(e.at or 0)<=row.at and(not e.position or e.position.at<=row.at))then list[h]=nil end
                    end
                    -- Remember the refused version (at most 1024, for the lifetime of the record).
                    local now=A.Now();local at=L.Int(row.at,1,now)and row.at or now
                    local untilAt=reason=="quota"and now+60 or at+lifetime(row) -- a name over the limit may try again soon
                    if not M.refused[h]and M.refusedCount>=1024 then for k,v in pairs(M.refused)do if now>=v.untilAt then M.refused[k]=nil;M.refusedCount=M.refusedCount-1 end end end
                    if M.refused[h]or M.refusedCount<1024 then
                        if not M.refused[h]then M.refusedCount=M.refusedCount+1 end
                        M.refused[h]={session=row.session,seq=row.seq,at=at,untilAt=untilAt,quota=reason=="quota"}
                    end
                end
                if accepted and row.kind=="P"then
                    applyDependents(row)
                end
            end
        elseif f[1]=="V"and#f==2 and not optional and not scheduled then route.compact=true
        elseif f[1]=="C"and#f==3 and not optional and not scheduled then
            route.compact=true;shortFrames=shortFrames+1
            if shortFrames>1 or not receiveShort(route,f[2],f[3])then M.stats.rejected=M.stats.rejected+1;return false end
        elseif f[1]=="S"and#f==2 then
            pageFrames=pageFrames+1
            if pageFrames==1 then
                local cursor=tonumber(f[2]);if not L.Int(cursor,1,M.MAX_RECORDS+1)then return false end
                local last=math.min(#M.keys,cursor+15);local values={"J",cursor,last<#M.keys and last+1 or 0}
                for i=cursor,last do local id=M.keys[i];local row=M.records[id];if not TRANSIENT[row.kind]then values[#values+1]=recordHash(id);values[#values+1]=row.session;values[#values+1]=row.seq;values[#values+1]=row.at end end
                queueData(route,protocol,batch({Z.Network3.Pack(values)}),false,"page:"..route.target,10)
            end
        elseif(f[1]=="I"and(#f-1)%4==0)or(f[1]=="J"and(#f-3)%4==0)then
            local start=2;local sync
            if f[1]=="J"then
                sync=M.sync[route.target];if not sync or sync.cursor~=tonumber(f[2])or not L.Int(tonumber(f[3]),0,M.MAX_RECORDS+1)then return false end
                sync.next=tonumber(f[3]);sync.missing={};sync.at=A.Clock();start=4
            end
            local request={"Q"}
            for i=start,#f,4 do
                local h,session,seq,at=f[i],f[i+1],tonumber(f[i+2]),tonumber(f[i+3]);if not h:match("^%d+$")or not validSession(session)or not L.Int(seq,0,2147483646)or not L.Int(at,1,4102444800)then return false end
                local version={session=session,seq=seq,at=at}
                if not haveVersion(h,version)then request[#request+1]=h;if sync then sync.missing[h]=version end end
            end
            if#request>1 then queueData(route,protocol,batch({Z.Network3.Pack(request)}),false,"request:"..route.target,15)end
        elseif f[1]=="Q"and#f<=17 then -- a request names at most 16 records
            requestFrames=requestFrames+1
            if requestFrames==1 then
                local requested={}
                for i=2,#f do if not f[i]:match("^%d+$")then return false end;for id in pairs(M.index[f[i]]or{})do
                    requested[#requested+1]=id
                    M.stats.reconciled=M.stats.reconciled+1
                end end
                replyRecords(route,requested)
            end
        else return false end
    end
    return true
end
-- The optional kind whose turn it is for this neighbour: the most urgent one, unless another kind waited too long.
local function optionalKind(ordered,route)
    local kind,oldest;local clock=A.Clock()
    for _,entry in ipairs(ordered)do local p=entry.p
        if TRANSIENT[p.row.kind]and p.source~=route.target and not p.sent[route.target]then
            kind=kind or p.row.kind
            if clock-p.queuedAt>=OPTIONAL_WAIT and(not oldest or p.queuedAt<oldest.queuedAt)then oldest=p end
        end
    end
    return oldest and oldest.row.kind or kind
end
-- One batch of waiting records for one neighbour. optionalBatch: "" for the established records, else one optional kind.
-- Space left beside the established records is filled with positions, which every version with this mesh can read.
local function sendBatch(route,ordered,optionalBatch)
    local frames,selected,size={},{},0;local priority=10
    local short,shortCount=protocol=="M"and route.compact and{P={},MP={}},0;if short then size=16 end -- room for the head of the short frame
    for _,entry in ipairs(ordered)do local id,p=entry.id,entry.p
        local kind=TRANSIENT[p.row.kind]and p.row.kind or""
        local wanted=(kind==optionalBatch or kind=="MP"and optionalBatch==""and(shortCount>0 or#frames>0))and p.source~=route.target and not p.sent[route.target]
        local form=wanted and short and shortForm(id,p)
        if form then
            if shortCount<MAX_SHORT and size+#form+1<=3700 then
                local list=short[p.row.kind];list[#list+1]=form;shortCount=shortCount+1;size=size+#form+1
                selected[#selected+1]={id=id,p=p,short=true};priority=math.max(priority,p.priority)
            end
        elseif wanted and#frames<24 then
            local part=(p.parts[route.target]or 0)+1;p.frames=p.frames or{};local frame=p.frames[part]or recordFrame(p.row,part);p.frames[part]=frame;local bytes=#frame+#tostring(#frame)+1
            if size+bytes<=3700 then frames[#frames+1]=frame;selected[#selected+1]={id=id,p=p,part=part};size=size+bytes;priority=math.max(priority,p.priority)end
        end
        if#frames>=24 and(not short or shortCount>=MAX_SHORT)then break end
    end
    -- Last, so that a presence sent in full in the same batch is there before the position that refers to it.
    if shortCount>0 then frames[#frames+1]=Z.Network3.Pack({"C",table.concat(short.P,";"),table.concat(short.MP,";")})end
    local function result(status)
        if status=="superseded"then return end
        for _,entry in ipairs(selected)do local row=entry.p.row
            if row.origin==Z.me.target and Z.PvPHelp then Z.PvPHelp.BroadcastResult(row.kind,row.wire,status=="ok"and"sent"or"error")end
        end
    end
    -- A frame of guild names also waits behind the other mesh frames in the transport queue (2 messages per
    -- second). 5 is the lowest mesh priority; the local network stays below it (test_community_hybrid_h_load).
    if optionalBatch=="GN"then priority=5 end
    if#frames==0 then return end
    -- The announcement that this version reads short records costs no message of its own. It is the last frame of a batch:
    -- older versions stop there, after they have read everything before it.
    local announced=route.announced or 0
    if protocol=="M"and(not route.compact or announced<3)then frames[#frames+1]=Z.Network3.Pack({"V",1})end
    if not queueData(route,protocol,batch(frames),false,nil,priority,result)then return end
    if protocol=="M"then route.announced=announced+1 end
    M.stats.forwarded=M.stats.forwarded+#selected;M.stats.short=M.stats.short+shortCount
    for _,entry in ipairs(selected)do local p=entry.p;if not entry.short then p.parts[route.target]=entry.part end;if entry.short or entry.part>=math.ceil(#p.row.wire/M.CHUNK)then p.sent[route.target]=true end end
end
local function flush(group,list)
    if#list==0 then return end
    M.groupTurns[group]=(M.groupTurns[group]or 0)+1;local route=list[(M.groupTurns[group]-1)%#list+1]
    local ordered={};for id,p in pairs(M.pending)do ordered[#ordered+1]={id=id,p=p}end
    table.sort(ordered,function(a,b)return a.p.priority>b.p.priority or a.p.priority==b.p.priority and a.p.row.at<b.p.row.at end)
    sendBatch(route,ordered,"")
    -- Older clients reject unknown records and stop reading their frame. Optional kinds therefore travel in frames of
    -- their own (positions also in free space above), outside the inventory sync too. They get one batch in every turn:
    -- behind the presence of a lounge with a hundred members online they were never sent (measured 2026-12-20).
    local kind=not optional and not scheduled and optionalKind(ordered,route)
    if kind then sendBatch(route,ordered,kind)end
end
function M.Tick()
    local region=D.Region()
    if M.region~=region then
        if M.region and region then B.Reset("region_metadata_changed")end
        M.Initialize()
        Z.Network3.nextPresence=0;Z.Network3.pendingPublish=true;Z.Network3.publishDue=A.Clock()+2;Z.Network3.nextGuild=0
    end
    if not M.records or not enabled()then return end
    local clock=A.Clock()
    for id,s in pairs(M.sync)do
        local route=B.routes["BNET:"..id]
        if not route then M.sync[id]=nil
        else
            local complete=s.missing~=nil
            for h,version in pairs(s.missing or{})do if not haveVersion(h,version)then complete=false;break end end
            if complete then
                if s.next==0 then M.sync[id]=nil else M.RequestSync(route,s.next)end
            elseif clock-s.at>=8*2^((s.tries or 1)-1)then M.RequestSync(route,s.cursor)end
        end
    end
    for target in pairs(M.replies)do pumpReply(target)end
    if clock>=M.nextWant then M.nextWant=clock+1;for target in pairs(M.want)do pumpWanted(target)end end
    if clock>=M.nextExpire then
        M.nextExpire=clock+10
        for id,p in pairs(M.assemblies)do if clock-p.at>45 then M.assemblies[id]=nil;M.assemblyBytes=M.assemblyBytes-p.size end end
        for target,at in pairs(M.wantAt)do if clock-at>=10 then M.wantAt[target]=nil end end
        for id,row in pairs(M.intake)do if clock-row.at>=M.NEW_ORIGIN_WINDOW then M.intake[id]=nil end end
        local now=A.Now();compact(function(_,row)return now-row.at>lifetime(row)end)
    end
    -- Late join: PD markers are never inventoried (older clients cannot read them). Each (re)connected neighbour instead gets the
    -- still living markers directly, in frames that contain only PD, twice (a few seconds after the connect and again later, in case
    -- the first batch arrived before the neighbour was ready). The pending queue is never touched; duplicates are rejected by seq.
    if not optional and not scheduled then
        for target,r in pairs(M.replay)do if clock>=r.due then
            local route=B.routes["BNET:"..target]
            if not route then M.replay[target]=nil
            else
                local live={};local now=A.Now()
                for _,row in pairs(M.records)do if row.kind=="PD"and now-row.at<=lifetime(row)then live[#live+1]=row end end
                table.sort(live,function(x,y)if x.at~=y.at then return x.at>y.at end;return x.seq>y.seq end)
                local frames,size,n={},0,0
                local function send()
                    if#frames==0 then return end
                    n=n+1;queueData(route,protocol,batch(frames),false,"pd-replay:"..target..":"..n,15);frames,size={},0
                end
                for i=1,math.min(#live,16)do
                    local frame=recordFrame(live[i],1);local bytes=#frame+#tostring(#frame)+1
                    if#live[i].wire<=M.CHUNK and bytes<=3700 then
                        if size+bytes>3700 or#frames>=24 then send()end
                        frames[#frames+1]=frame;size=size+bytes
                    end
                end
                send()
                if r.round==1 then
                    -- One batch with the newest positions: short-lived kinds are not part of the inventory, and the next
                    -- position of a member comes only after one to two minutes.
                    local newest={};for _,row in pairs(M.records)do if row.kind=="MP"and now-row.at<=lifetime(row)then newest[#newest+1]=row end end
                    table.sort(newest,function(x,y)if x.at~=y.at then return x.at>y.at end;return x.origin<y.origin end)
                    for i=1,math.min(#newest,24)do
                        local frame=recordFrame(newest[i],1);local bytes=#frame+#tostring(#frame)+1
                        if size+bytes>3700 then break end
                        frames[#frames+1]=frame;size=size+bytes
                    end
                    if#frames>0 then queueData(route,protocol,batch(frames),false,"mp-replay:"..target,15)end
                end
                if r.round>=2 then M.replay[target]=nil else r.round=r.round+1;r.due=clock+12 end
            end
        end end
    end
    local groups=pools()
    if clock>=M.nextBatch then
        M.nextBatch=clock+2
        for group,list in pairs(groups)do flush(group,list)end
        -- A record stays queued until enough neighbours of every group have it. Scheduled groups go to every
        -- neighbour (up to eight) instead of four: a new event then reaches the whole mesh by passing on alone,
        -- not minutes later through the inventory round (owner, 2026-11-18: planned for 1000 members).
        for id,p in pairs(M.pending)do
            local complete=true;local any=false
            for _,list in pairs(groups)do
                local n,required=0,math.min(scheduled and 8 or p.row.kind=="P"and 3 or 4,#list);for _,route in ipairs(list)do if route.target==p.source or p.sent[route.target]then n=n+1 end end
                if n<required then complete=false end;any=true
            end
            if complete and any then removePending(id)end
        end
    end
    if clock>=M.nextSync then
        M.nextSync=clock+((optional or scheduled)and 30 or 5)
        for _,list in pairs(groups)do if#list>0 then
            local route=list[(math.floor(clock/((optional or scheduled)and 30 or 5)))%#list+1];local cursor=M.cursors[route.target]or 1;local values={"I"};local count=0
            while count<16 and#M.keys>0 do
                if cursor>#M.keys then cursor=1;break end
                local id=M.keys[cursor];local r=M.records[id];if not TRANSIENT[r.kind]then values[#values+1]=recordHash(id);values[#values+1]=r.session;values[#values+1]=r.seq;values[#values+1]=r.at end;count=count+1;cursor=cursor+1
            end
            -- An entire page may contain only transient positions. Advance over
            -- it even though no inventory frame is needed, or later public data
            -- would never be advertised to this neighbour.
            if#values==1 or queueData(route,protocol,batch({Z.Network3.Pack(values)}),false,"inventory:"..route.target,10)then M.cursors[route.target]=cursor end
        end end
    end
end
function M.CancelPeer(target)
    local identity=L.Identity(target)
    compact(function(id,row)if L.Identity(row.origin)~=identity then return false end;M.ignored[recordHash(id)]=L.ScopeKey(target,Z.me.realm,Z.me.faction);return true end)
    for id,p in pairs(M.assemblies or{})do if L.Identity(p.row.origin)==identity then M.assemblies[id]=nil;M.assemblyBytes=M.assemblyBytes-p.size end end
    for id,a in pairs(M.replies or{})do if L.Identity(a.route.name)==identity then M.replies[id]=nil end end
end
function M.ConfirmSession(target,session)
    local origin=L.Identity(target);if not origin then return end
    local conflicting=false
    for id in pairs(M.byOrigin[origin]or{})do if M.records[id].session~=session then conflicting=true;break end end
    if conflicting then compact(function(_,row)return L.Identity(row.origin)==origin and row.session~=session end)end
    if M.byOrigin[origin]and not next(M.byOrigin[origin])then M.byOrigin[origin]=nil end
    for id,p in pairs(M.assemblies or{})do if L.Identity(p.row.origin)==origin and p.row.session~=session then M.assemblies[id]=nil;M.assemblyBytes=M.assemblyBytes-p.size end end
end
function M.PrivacyChanged()
    if M.replies then M.replies={}end
    if M.records then local me=L.Identity(Z.me.target);compact(function(_,row)return L.Identity(row.origin)==me end)end
    -- compact also removed the pending relays of those own records; relays of other origins stay queued.
end
function M.Status()return{records=#(M.keys or{}),bytes=M.bytes or 0,pending=M.pendingCount or 0,pendingBytes=M.pendingBytes or 0,assemblies=L.Count(M.assemblies),assemblyBytes=M.assemblyBytes or 0}end
return M
end
createMesh(false)
createMesh(true)
createMesh(false,true)
return Z.CommunityMesh

-- Optional outbound-only transport. Pixel display is not proof of reception.
local Z,A,L=ZenialCommunity,ZenialCommunity.Adapter,ZenialCommunity.Logic
local P,T=Z.CompanionProtocol,Z.CompanionTelemetry
local C={};Z.Companion=C
C.TOPICS={'position','map','inventory','quests','character','community','materials','activities','private','groups','requests','notifications','chat','player','itemdetails','mapcatalog','questareas','progress','bindings','pvp','deckslots','questpath'}
-- Seconds between two collections of a topic. Map, position, inventory and messages stay fast;
-- quests within ten seconds; data that rarely changes is collected less often, because each
-- collection builds and compares the whole topic.
-- Identity and policy every 20 s: the companion drops every topic of a session until it has seen its identity,
-- so a companion started after the login waits at most this long (longer only when that line is lost).
local intervals={identity=20,position=1,inventory=5,quests=10,character=10,community=30,materials=15,activities=30,private=60,heartbeat=5,policy=20}
for _,topic in ipairs({'groups','requests','notifications','chat','player'})do intervals[topic]=5 end
intervals.map=5
intervals.itemdetails=1
intervals.mapcatalog=.5;intervals.questareas=5
intervals.progress=5;intervals.questpath=2
intervals.bindings=10;intervals.pvp=2;intervals.deckslots=10
local heavyTopics={community=true,materials=true,activities=true,private=true}
-- Step 2 (COMPANION-STRIP-STEP2-DESIGN.md). With a Companion that names "digest" in its link file (v2) one line every
-- ten seconds names the messages that still hold, an unchanged topic is sent again after 120 s instead of 20 s, and the
-- community travels in parts and changes. Without it (v1) the export works as before.
local DIGEST_EVERY,REPLAY_V1,REPLAY_V2,REPLAY_CHAT_V2,COMMUNITY_FULL_AFTER,COMMUNITY_MAX_MEMBERS=10,20,120,50,600,400
local NOT_HELD={position=true,heartbeat=true,events=true,digest=true,chat=true,inventory=true,identity=true,policy=true}
-- Fields that change with every collection without a real change. The signature leaves them out; the message keeps them.
local VOLATILE={inventory={'observedAt'},questareas={'calls','maxStepMs','phase'}}
local VOLATILE_V2={quests={'objectivesObservedAt'}}
local incomingEvents={'CHAT_MSG_PARTY','CHAT_MSG_PARTY_LEADER','CHAT_MSG_RAID','CHAT_MSG_RAID_LEADER','CHAT_MSG_RAID_WARNING','CHAT_MSG_INSTANCE_CHAT','CHAT_MSG_INSTANCE_CHAT_LEADER','CHAT_MSG_GUILD','CHAT_MSG_OFFICER','CHAT_MSG_WHISPER','CHAT_MSG_BN_WHISPER','CHAT_MSG_WHISPER_INFORM','CHAT_MSG_BN_WHISPER_INFORM'}
local incomingSet={};for _,event in ipairs(incomingEvents)do incomingSet[event]=true end
local defaultCategories={position=true,inventory=true,quests=true,character=true,community=true,activities=true}
local function changed()if C.RefreshUI then C.RefreshUI()end end
-- The chat-log transport is gone: the pixel strip is the only way out.
function C.Status()
    return{state=C.state or'disabled',reason=C.reason or'',sent=C.stats and C.stats.sent or 0,automatic=C.stats and C.stats.automatic or 0,queued=C.pendingCount or 0,
        session=C.session or'',lastSend=C.lastSend or 0,transport='pixel',pixelPackets=C.Pixel and C.Pixel.packets or 0}
end
function C.ForgetPresence()C.communityNow=nil;C.presenceSet=nil;C.presenceAt=nil;C.presenceWanted=nil end
function C.Stop(reason)
    if C.QuestAreas then C.QuestAreas.Reset()end
    if Z.Events then Z.Events.Reset()end
    if C.Pixel and not C.debugPixel then C.Pixel.Stop()end
    C.inventoryDirty=true;C.inventoryCollectedAt=nil;C.running=false;C.state=reason and'blocked'or'disabled';C.reason=reason or'';C.jobs={};C.latest={};C.inventoryParts=nil;C.chatChain=nil;C.due={};C.signatures={};C.finished={};C.pendingCount=0
    C.communityParts=nil;C.ForgetPresence();C.v2=nil;C.digestDue=nil;C.digestPending=nil;C.questsCheckedAt=nil;C.portrait=nil
    if C.SetActive then C.SetActive(C.debugPixel==true)end
    C.chatRows={};C.chatCounter=0;C.chatDropped=0;C.positionRenewAt=0;C.positionSent=nil
    if Z.CompanionProgress then Z.CompanionProgress.Refresh()end
    changed()
end
function C.Initialize()
    local root=ZenialCommunityDB
    if not root or not Z.me or Z.offlineOnly then return end
    root.companion=type(root.companion)=='table'and root.companion or{version=1,characters={}}
    if root.companion.version~=1 or type(root.companion.characters)~='table'then C.Stop('Unsupported companion settings; preserved.');return end
    local key=Z.storageKey or Z.me.key;local s=root.companion.characters[key]
    if type(root.companion.shared)=='table'then s=root.companion.shared
    elseif type(s)~='table'then
        for _,previous in pairs(root.companion.characters)do if type(previous)=='table'and previous.enabled==true then s=previous;break end end
    end
    if type(s)~='table'then s={enabled=false,categories={},sessionSequence=0};root.companion.characters[key]=s end
    -- Export options belong to the account. Character data and old settings
    -- remain separate/preserved; later logins use this one authoritative table.
    root.companion.shared=s
    s.categories=type(s.categories)=='table'and s.categories or{}
    s.categories.professions=nil;s.categories.trade=nil;s.categories.recap=nil -- no longer exported
    for _,topic in ipairs(C.TOPICS)do if type(s.categories[topic])~='boolean'then s.categories[topic]=defaultCategories[topic]==true end end
    if s.enabled==true then for _,topic in ipairs(C.TOPICS)do s.categories[topic]=true end end
    s.questAreasEnabled=s.questAreasEnabled==true;s.categories.questareas=s.questAreasEnabled
    -- Events are a separate opt-in like the quest contours: enabling the export never switches them on.
    s.eventsEnabled=s.eventsEnabled==true;s.categories.events=s.eventsEnabled
    s.eventTypes=type(s.eventTypes)=='table'and s.eventTypes or{}
    s.categories.map=s.categories.position -- Map texture references share the position opt-in.
    s.categories.mapcatalog=s.categories.position
    s.categories.questpath=s.categories.quests -- The path of ZENIAL Quest shares the quest opt-in.
    s.categories.portrait=s.categories.character -- The model picture of the recap shares the character opt-in.
    s.categories.itemdetails=s.categories.inventory or s.categories.character
    s.transport='pixel' -- an old profile with the chat-log transport never starts it again
    C.settings=s;C.source=P.Source(Z.me.key);C.stats={sent=0,automatic=0};C.Stop()
    if s.enabled==true then C.BeginSession()end
    if Z.Deck then Z.Deck.Request()end
end
function C.BeginSession()
    if not C.settings or not Z.identityReady or A.Now()<1 then return false end
    C.settings.sessionSequence=(tonumber(C.settings.sessionSequence)or 0)%1000000000+1
    C.session=string.format('%.0f.%d.%.0f',A.Now(),C.settings.sessionSequence,math.floor(A.Clock()*1000))
    C.inventoryDirty=true;C.inventoryCollectedAt=nil
    C.sequence=0;C.jobs={};C.latest={};C.inventoryParts=nil;C.finished={};C.signatures={};C.due={};C.positionRenewAt=0;C.positionSent=nil;C.stats={sent=0,automatic=0}
    C.itemDetailSent={}
    if Z.Events then Z.Events.Reset()end
    C.questScanDue=0;if C.QuestAreas then C.QuestAreas.Reset()end
    C.mapCatalogIDs=nil;C.mapCatalogCursor=nil;C.mapCatalogDue=nil;C.mapCatalogEssential=nil;C.mapCatalogEssentialMap=nil;C.mapCatalogEssentialDue=0
    C.mapCatalogSkip=nil;C.mapCatalogFullAt=A.Clock()+600
    -- The Companion link file counts for the first session after loading only (CompanionLinkReader.lua).
    if Z.CompanionLink then Z.CompanionLink.Begin(C.source)end
    -- The caps of the link file read at loading count for every session of this load (CompanionLinkReader.lua).
    C.v2=Z.CompanionLink~=nil and Z.CompanionLink.Caps().digest==true
    C.communityParts=nil;C.ForgetPresence();C.questsCheckedAt=nil;C.digestCursor=1;C.digestPending=nil
    C.chatRows={};C.chatCounter=0;C.chatDropped=0;C.portrait=nil
    C.questPoints={}
    if C.Pixel and not C.debugPixel then C.Pixel.Stop();C.Pixel.packets=0 end
    C.cursor=1;C.state='unverified';C.reason='';C.running=true;C.nextSend=0;C.startedAt=A.Clock();C.blockedCall=nil
    C.digestDue=C.startedAt+DIGEST_EVERY
    -- The topics fall due one after another, not all in the same tick (they repeat at their own pace from there).
    local slot=0
    for _,topic in ipairs(C.TOPICS)do if topic~='position'then C.due[topic]=C.startedAt+(slot%25)*.2;slot=slot+1 end end
    C.SetActive(true)
    if Z.CompanionProgress then Z.CompanionProgress.Refresh()end
    changed();return true
end
function C.Enable(enabled)
    if not C.settings then return false end;C.settings.enabled=enabled==true
    local ok=true
    if enabled then ok=C.BeginSession()else C.Stop()end
    if Z.Deck then Z.Deck.Request()end
    return ok
end
function C.SetExportEnabled(enabled)
    if not C.settings then return false end
    if enabled then
        for _,topic in ipairs(C.TOPICS)do C.settings.categories[topic]=true end
        C.settings.categories.questareas=C.settings.questAreasEnabled==true
        C.settings.categories.events=C.settings.eventsEnabled==true
        C.settings.categories.portrait=C.settings.categories.character
        C.settings.transport='pixel'
    end
    return C.Enable(enabled)
end
function C.SetCategory(topic,enabled)
    if not C.settings or C.settings.categories[topic]==nil then return false end
    if topic=='questareas'then C.settings.questAreasEnabled=enabled==true;if C.QuestAreas then C.QuestAreas.Reset()end end
    if topic=='events'then C.settings.eventsEnabled=enabled==true;if Z.Events then Z.Events.Clear()end end
    C.settings.categories[topic]=enabled==true;C.jobs[topic]=nil;C.latest[topic]=nil;C.signatures[topic]=nil;C.due[topic]=0;C.due.policy=0
    if Z.CompanionLink then Z.CompanionLink.Forget()end
    if topic=='inventory'then C.inventoryParts=nil;C.finished.inventory=nil;C.inventoryDirty=true end
    if topic=='community'then C.communityParts=nil;C.ForgetPresence();C.finished.community=nil end
    if topic=='position'then
        for _,related in ipairs({'map','mapcatalog'})do C.settings.categories[related]=enabled==true;C.jobs[related]=nil;C.latest[related]=nil;C.signatures[related]=nil;C.due[related]=0 end
        C.mapCatalogIDs=nil
    end
    if topic=='quests'then C.settings.categories.questpath=enabled==true;C.jobs.questpath=nil;C.latest.questpath=nil;C.signatures.questpath=nil;C.due.questpath=0 end
    if topic=='character'then C.settings.categories.portrait=enabled==true;C.portrait=nil end
    if topic=='inventory'or topic=='character'then
        C.settings.categories.itemdetails=C.settings.categories.inventory or C.settings.categories.character
        C.jobs.itemdetails=nil;C.latest.itemdetails=nil;C.signatures.itemdetails=nil;C.due.itemdetails=0;C.itemDetailSent={}
    end
    C.jobs.policy=nil;C.latest.policy=nil;C.finished.policy=nil
    if topic=='chat'then C.chatRows={};C.chatCounter=0;C.chatDropped=0;C.finished.chat=nil;C.ConfigureChat()end
    changed();return true
end
-- Event types are chosen account-wide with the other export options (C.settings.eventTypes): a missing entry means on, only deselected types are stored (false).
function C.EventTypeEnabled(eventType)
    local chosen=C.settings and C.settings.eventTypes
    return type(chosen)~='table'or chosen[eventType]~=false
end
function C.SetEventType(eventType,enabled)
    local catalog=Z.EventCatalog
    if not C.settings or not catalog or type(eventType)~='string'or not catalog.types[eventType]then return false end
    C.settings.eventTypes=type(C.settings.eventTypes)=='table'and C.settings.eventTypes or{}
    if enabled==true then C.settings.eventTypes[eventType]=nil else C.settings.eventTypes[eventType]=false;if Z.Events then Z.Events.Purge(eventType)end end
    changed();return true
end
-- Event lane: before everything else except identity and policy, one line per packet, two while a
-- high event waits. Every repeat sends the same line, so the receiver sees one inner sequence.
-- Returns the number of lines used, or nil when sending stopped the export.
function C.SendEvents(slots)
    local events=Z.Events
    if not events or not C.finished.identity or not C.finished.policy then return 0 end
    local used=0
    for _,ev in ipairs(events.Pick())do
        if used>=slots then break end
        if not ev.line then
            local ok,body=pcall(function()return events.Body(ev,P.Json)end)
            local lines=ok and P.Frames(C.source,C.session,C.sequence+1,'events',ev.observedAt,body)
            if lines and#lines==1 then C.sequence=C.sequence+1;ev.line=lines[1]else events.Drop(ev)end
        end
        if ev.line then
            if not C.SendLine(ev.line,'timer')then return nil end
            used=used+1;events.Sent(ev)
        end
    end
    return used
end
-- The model picture of the recap (RecapPortrait.lua, topic portrait): one line per phase {id, phase, x, y, w, h}, the
-- rectangle in physical window pixels. It needs the identity and the consent of the session first (the Companion takes
-- nothing before) and is shown in PORTRAIT_REPEAT passes in a row with one sequence, so a lost packet does not lose it.
local PORTRAIT_REPEAT=3
function C.SendPortrait(data)
    if not C.running or not C.settings or C.settings.categories.portrait~=true or type(data)~='table'then C.portrait=nil;return false end
    C.portrait={data=data,shown=0};return true
end
function C.PortraitSentAt()return C.portrait and C.portrait.sentAt or nil end
-- Lines used in this pass (0 or 1), nil when sending stopped the export.
function C.SendPortraitLine(clock)
    local portrait=C.portrait
    if not C.finished.identity or not C.finished.policy or portrait.shown>=PORTRAIT_REPEAT then return 0 end
    if not portrait.line then
        local ok,body=pcall(P.Json,{origin='timer',uptime=A.Clock(),data=portrait.data})
        local lines=ok and P.Frames(C.source,C.session,C.sequence+1,'portrait',A.Now(),body)
        if not lines or#lines~=1 then C.portrait=nil;return 0 end
        C.sequence=C.sequence+1;portrait.line=lines[1]
    end
    if not C.SendLine(portrait.line,'timer')then return nil end
    portrait.shown=portrait.shown+1;portrait.sentAt=portrait.sentAt or clock
    return 1
end
-- Seconds between full inventories. The pixel stream is one-way and slow, so between two full
-- comparisons only changes are sent; the full one repairs a lost change or a late receiver.
local function inventoryFullAfter()return 180 end
-- v2 community signature: every member row without its read times (lastSeen in 300-s steps, coordinates to two
-- decimals), encoded once per row; the rows' texts serve the change comparison as well. Same work as one encode.
local function round2(v)if type(v)=='number'then return math.floor(v*100+.5)/100 end;return v end
local function communitySignature(data)
    local members,order={},{}
    for i,row in ipairs(data.members)do
        local copy={};for k,v in pairs(row)do copy[k]=v end
        copy.profileObservedAt=nil;copy.questObservedAt=nil
        if type(row.lastSeen)=='number'then copy.lastSeen=math.floor(row.lastSeen/300)*300 end
        if type(row.position)=='table'then local p={};for k,v in pairs(row.position)do p[k]=v end;p.at=nil;p.x=round2(p.x);p.y=round2(p.y);copy.position=p end
        if type(row.location)=='table'then local l={};for k,v in pairs(row.location)do l[k]=v end;l.at=nil;copy.location=l end
        local json=P.Json(copy);order[i]=json;members[row.key]=json
    end
    local rest={};for k,v in pairs(data)do if k~='members'then rest[k]=v end end
    if type(data.offers)=='table'then
        local offers=P.Array();for i,o in ipairs(data.offers)do local c={};for k,v in pairs(o)do c[k]=v end;c.observedAt=nil;offers[i]=c end;rest.offers=offers
    end
    return P.Json(rest)..'|'..table.concat(order,','),members
end
local function onlineFirst(members)
    local out={}
    for _,row in ipairs(members)do if row.online then out[#out+1]=row end end
    for _,row in ipairs(members)do if not row.online then out[#out+1]=row end end
    return out
end
-- v2 community, part 0: who is online, without waiting for the full list, which takes many minutes. It goes out with the
-- first collection, when somebody comes or goes, and otherwise about every minute.
local PRESENCE_EVERY=55
local function notePresence(data,members)
    local online={};for _,row in ipairs(data.members)do if row.online then online[#online+1]=row.key end end
    local set=table.concat(online,'\n')
    if set~=C.presenceSet or A.Clock()-(C.presenceAt or-math.huge)>=PRESENCE_EVERY then C.presenceWanted=true end
    C.communityNow={data=data,members=members,online=online,set=set}
end
function C.Queue(topic,data,force)
    -- Read times change with every collection, so with them every unchanged topic would look new (VOLATILE above).
    local fields=VOLATILE[topic]or C.v2 and VOLATILE_V2[topic];local saved
    if fields then saved={};for i,key in ipairs(fields)do saved[i]=data[key];data[key]=nil end end
    local stable=C.v2 and topic=='community'and type(data.members)=='table'
    -- The Companion takes at most 400 members in parts and changes: who is online first, then the others in key order, marked as cut.
    if stable and#data.members>COMMUNITY_MAX_MEMBERS then
        local first=onlineFirst(data.members);local kept=P.Array();for i=1,COMMUNITY_MAX_MEMBERS do kept[i]=first[i]end
        table.sort(kept,function(a,b)return a.key<b.key end);data.members=kept;data.truncated=true
    end
    local ok,signature,members
    if stable then ok,signature,members=pcall(communitySignature,data)
    elseif topic=='character'then ok,signature=pcall(T.CharacterSignature,data)
    else ok,signature=pcall(P.Json,data)end
    if fields then for i,key in ipairs(fields)do data[key]=saved[i]end end
    if not ok then
        -- A single restricted/oversized category must not stop position updates.
        -- Export an explicit unavailable state instead of a partial fake baseline.
        data={available=false,reason='restricted-or-excessive-export'}
        if topic=='inventory'then data.items=P.Array();data.replace=true end
        signature=P.Json(data);C.reason='Export unavailable: '..topic;changed();fields=nil;stable=false;members=nil
    end
    if topic=='community'then if stable and#data.members>0 then notePresence(data,members)else C.ForgetPresence()end end
    -- `exact`: the signature is the encoding of exactly this data (not with left-out fields, nor for policy and chat, whose data is changed or shared), so the envelope can reuse it.
    if force or C.signatures[topic]~=signature then C.latest[topic]={data=data,signature=signature,observedAt=A.Now(),members=members,exact=not fields and not stable and topic~='character'and topic~='policy'and topic~='chat'or nil};C.signatures[topic]=signature end
    return true
end
-- Pixel inventory: the stream is one-way and one lost line voids a whole message, so a full
-- inventory travels as small parts the receiver can collect across passes. The snapshot name is
-- derived from the content: a receiver that already holds it only has to confirm it.
-- Small parts (about six lines) survive a lost packet more often; the Companion takes at most 64 parts, so a
-- large inventory gets larger parts instead of more.
local INVENTORY_PART_BYTES,INVENTORY_MAX_PARTS=600,64
-- Inventory rows never change after the read, so a row is encoded once for sizes and comparisons.
local rowJsonCache=setmetatable({},{__mode='k'})
local function rowJson(row)
    local json=rowJsonCache[row];if not json then json=P.Json(row);rowJsonCache[row]=json end
    return json
end
local function inventoryParts(data,snapshot)
    local parts,current,size
    local limit=INVENTORY_PART_BYTES
    local function open()current={items=P.Array(),slots=P.Array()};parts[#parts+1]=current;size=0 end
    local function add(list,row)
        local bytes=#rowJson(row);if size>0 and size+bytes>limit then open()end
        current[list][#current[list]+1]=row;size=size+bytes
    end
    repeat
        parts={};open()
        for _,row in ipairs(data.items or{})do add('items',row)end
        for _,row in ipairs(data.slots or{})do add('slots',row)end
        limit=limit+300
    until#parts<=INVENTORY_MAX_PARTS
    for index,part in ipairs(parts)do
        part.replace=false;part.snapshot=snapshot;part.part=index;part.parts=#parts
        part.available=data.available;part.observedAt=data.observedAt;part.scope=data.scope
    end
    parts[1].bags=data.bags
    return parts
end
local function inventoryChanges(data,prior,snapshot)
    local out={replace=false,baseSnapshot=prior.snapshot,snapshot=snapshot,available=data.available,observedAt=data.observedAt,scope=data.scope,bags=data.bags,
        items=P.Array(),removed=P.Array(),slots=P.Array(),slotsRemoved=P.Array()}
    local function compare(rows,oldRows,key,changed,removed)
        local old,seen={},{}
        for _,row in ipairs(oldRows or{})do old[key(row)]=rowJson(row)end
        for _,row in ipairs(rows or{})do local id=key(row);seen[id]=true;if old[id]~=rowJson(row)then changed[#changed+1]=row end end
        for id in pairs(old)do if not seen[id]then removed[#removed+1]=id end end
    end
    compare(data.items,prior.data.items,function(row)return row.itemID end,out.items,out.removed)
    compare(data.slots,prior.data.slots,function(row)return row.bag..':'..row.slot end,out.slots,out.slotsRemoved)
    return out
end
-- One message of a topic sent in parts or changes (inventory; community with v2).
local function partMessage(topic,data,row,fields,repeated)
    C.sequence=C.sequence+1
    -- A message that cannot be encoded or is too large drops this topic only; the export goes on.
    local ok,body=pcall(P.Json,{origin='timer',uptime=A.Clock(),data=data})
    if not ok then C.sequence=C.sequence-1;C.reason='Payload could not be encoded: '..topic;return nil end
    local lines,reason=P.Frames(C.source,C.session,C.sequence,topic,fields.at or row.observedAt,body)
    if not lines then C.sequence=C.sequence-1;C.reason='Payload dropped: '..topic..' ('..tostring(reason)..')';return nil end
    -- A lost change blocks all later ones until the next full message, so it is shown twice.
    if repeated and#lines>1 then for i=1,#lines do lines[#lines+1]=lines[i]end end
    local job={lines=lines,next=1,at=A.Clock(),data=row.data,sequence=C.sequence,fullAt=fields.fullAt,snapshot=fields.snapshot,partial=fields.partial,signature=row.signature,members=row.members}
    C.jobs[topic]=job;return job
end
local function inventoryMessage(data,row,fields,repeated)return partMessage('inventory',data,row,fields,repeated)end
-- First inventory of the session: when the link file names the inventory the Companion holds and the own bags give
-- the same place code, one line {confirm,snapshot,slots} replaces the parts. It is shown three times with one sequence.
-- Changes then build on the held inventory; the full inventory still follows after 180 s. Anything else: the parts.
local function inventoryConfirm(row)
    local link=Z.CompanionLink;if not link then return nil end
    local inv,slots=link.TakeInventory()
    if not inv or link.Slots(row.data)~=slots then return nil end
    C.sequence=C.sequence+1
    local ok,body=pcall(P.Json,{origin='timer',data={confirm=true,snapshot=inv,slots=slots}})
    local lines=ok and P.Frames(C.source,C.session,C.sequence,'inventory',row.observedAt,body)
    if not lines or#lines~=1 then C.sequence=C.sequence-1;return nil end
    local job={lines={lines[1],lines[1],lines[1]},next=1,at=A.Clock(),data=row.data,sequence=C.sequence,fullAt=A.Clock(),snapshot=inv}
    C.jobs.inventory=job;return job
end
local function inventoryJob()
    local cycle=C.inventoryParts
    if not cycle then
        local row=C.latest.inventory;if not row then return nil end;C.latest.inventory=nil
        if row.data.available==false then row.data.replace=true;return inventoryMessage(row.data,row,{fullAt=A.Clock()})end
        local snapshot=P.Source(row.signature);local prior=C.finished.inventory
        if prior and(not prior.snapshot or A.Clock()-prior.fullAt>=inventoryFullAfter())then prior=nil end
        if prior then
            if prior.snapshot==snapshot then return nil end
            return inventoryMessage(inventoryChanges(row.data,prior,snapshot),row,{fullAt=prior.fullAt,snapshot=snapshot},true)
        end
        local confirmed=inventoryConfirm(row);if confirmed then return confirmed end
        cycle={parts=inventoryParts(row.data,snapshot),index=1,row=row,snapshot=snapshot,fullAt=A.Clock()};C.inventoryParts=cycle
    end
    -- One pass; every part shows its lines twice in the same message, like a change, instead of a second pass.
    local part=cycle.parts[cycle.index];local last=cycle.index==#cycle.parts
    if last then C.inventoryParts=nil else cycle.index=cycle.index+1 end
    -- The age of the full inventory counts from the end of the cycle, so a slow cycle does not make it look old at once.
    return inventoryMessage(part,cycle.row,{fullAt=last and A.Clock()or cycle.fullAt,snapshot=cycle.snapshot,partial=not last},true)
end
-- v2 community like the inventory: a full community in parts of about 600 B of member rows (at most 64, else larger
-- parts), online members first, all other fields in part 1 only; in between only the changed and removed members on top of the held one.
-- The snapshot name comes from the stable signature. The Companion takes at most 400 members in parts.
-- A long member list takes minutes beside the other topics. Every full one goes round twice under the same snapshot name:
-- the Companion keeps the parts it has, so the second round fills what a covered window or a lost line left out. Each part
-- carries the time it is sent; with the time of the collection the Companion would refuse everything after ten minutes.
local COMMUNITY_PART_BYTES,COMMUNITY_MAX_PARTS,COMMUNITY_ROUNDS=600,64,2
local function communityParts(data,snapshot)
    local sizes,rowBytes,members={},T.rowBytes,onlineFirst(data.members)
    for i,row in ipairs(members)do sizes[i]=rowBytes[row]or#P.Json(row)end
    local parts,current,size
    local limit=COMMUNITY_PART_BYTES
    repeat
        parts={};current={members=P.Array()};parts[1]=current;size=0
        for i,row in ipairs(members)do
            if size>0 and size+sizes[i]>limit then current={members=P.Array()};parts[#parts+1]=current;size=0 end
            current.members[#current.members+1]=row;size=size+sizes[i]
        end
        limit=limit+300
    until#parts<=COMMUNITY_MAX_PARTS
    for index,part in ipairs(parts)do part.part=index;part.parts=#parts;part.snapshot=snapshot end
    for k,v in pairs(data)do if k~='members'then parts[1][k]=v end end
    return parts
end
local function communityChanges(row,prior,snapshot)
    local out={baseSnapshot=prior.snapshot,snapshot=snapshot,members=P.Array(),removed=P.Array()}
    for k,v in pairs(row.data)do if k~='members'then out[k]=v end end
    local old=prior.members or{}
    for _,member in ipairs(row.data.members)do if old[member.key]~=row.members[member.key]then out.members[#out.members+1]=member end end
    for key in pairs(old)do if not row.members[key]then out.removed[#out.removed+1]=key end end
    table.sort(out.removed)
    return out
end
-- Whether the queued community goes in parts or changes: v2 with members (a community without members or an
-- unavailable one goes as one message as before; C.Queue keeps at most 400 members).
local function communityInParts(row)
    local data=row and row.data
    return row~=nil and row.members~=nil and data.available~=false and#data.members>0
end
-- Part 0: {part=0,online={keys},members={rows}}. While a full list is under way no change can be sent; the online members
-- that changed since it was collected then travel here, as many as fit, each state once. The next change names them again
-- (communityJob), because the Companion holds them on top of the full list.
local PRESENCE_ROW_BYTES=1200
local function presenceJob()
    local now,cycle=C.communityNow,C.communityParts
    C.presenceWanted=nil;C.presenceSet=now.set;C.presenceAt=A.Clock()
    local data={part=0,online=P.Array(now.online),members=P.Array()}
    if cycle then
        local size=0
        for _,row in ipairs(now.data.members)do
            local key=row.key;local json=now.members[key]
            if row.online and json~=(cycle.live[key]or cycle.row.members[key])and size+#json<=PRESENCE_ROW_BYTES then
                data.members[#data.members+1]=row;size=size+#json;cycle.live[key]=json
            end
        end
    end
    -- Shown twice like every part, except a very long one: it comes again within a minute anyway.
    local job=partMessage('community',data,{data=data},{at=A.Now(),partial=true},#now.online<=100)
    if job then job.presence=true end
    return job
end
local function communityJob()
    local cycle=C.communityParts
    if not cycle then
        local row=C.latest.community;C.latest.community=nil
        local snapshot=P.Source(row.signature);local prior=C.finished.community
        if prior and(not prior.snapshot or A.Clock()-prior.fullAt>=COMMUNITY_FULL_AFTER)then prior=nil end
        if prior then
            if prior.snapshot==snapshot and not prior.dirty then return nil end
            return partMessage('community',communityChanges(row,prior,snapshot),row,{fullAt=prior.fullAt,snapshot=snapshot},true)
        end
        cycle={parts=communityParts(row.data,snapshot),index=1,round=1,row=row,snapshot=snapshot,fullAt=A.Clock(),live={}};C.communityParts=cycle
    end
    local part=cycle.parts[cycle.index];local ending=cycle.index==#cycle.parts;local last=ending and cycle.round==COMMUNITY_ROUNDS
    if last then C.communityParts=nil elseif ending then cycle.index,cycle.round=1,cycle.round+1 else cycle.index=cycle.index+1 end
    local job=partMessage('community',part,cycle.row,{at=A.Now(),fullAt=last and A.Clock()or cycle.fullAt,snapshot=cycle.snapshot,partial=not last},true)
    if job and last and next(cycle.live)then
        local members={};for key,json in pairs(cycle.row.members)do members[key]=json end
        for key in pairs(cycle.live)do members[key]=''end
        job.members=members;job.dirty=true
    end
    return job
end
-- The envelope of an ordinary topic is the signature (the encoding of its data) between fixed keys, which the
-- encoder writes in sorted order: data, origin, uptime. The shortcut gives the same text without encoding the data twice.
local function timerBody(row,data)
    local uptime=A.Clock();local signature=row.exact and row.signature
    if signature then
        local ok,time=pcall(P.Json,uptime)
        if ok then
            local body='{"data":'..signature..',"origin":"timer","uptime":'..time..'}'
            if#body<=P.MAX_BODY then return true,body end
        end
    end
    return pcall(P.Json,{origin='timer',uptime=uptime,data=data})
end
function C.Job(topic)
    if C.jobs[topic]then return C.jobs[topic]end
    if topic=='inventory'then return inventoryJob()end
    if topic=='community'and C.presenceWanted and C.communityNow then return presenceJob()end
    if topic=='community'and(C.communityParts or communityInParts(C.latest.community))then return communityJob()end
    local row=C.latest[topic];if not row then return nil end;C.latest[topic]=nil
    C.sequence=C.sequence+1
    local data=row.data
    if topic=='chat'and data.available~=false then
        local prior=C.finished.chat;local previous=prior and prior.data
        -- The fifteen-second check starts a new replay only; a chain that still has entries waiting goes on where it stopped.
        local replay=prior and not C.chatChain and A.Clock()-(prior.fullAt or 0)>=15
        local after=not replay and previous and previous.lastCounter or 0
        local entries=P.Array();local more=false;local last=after;local missed=previous and previous.missed or 0
        for _,entry in ipairs(data.entries or{})do if entry.counter>after then
            if#entries<4 then
                if#entries==0 and entry.counter>after+1 and not replay then missed=missed+entry.counter-after-1 end
                entries[#entries+1]=entry;last=entry.counter
            else more=true end
        end end
        if more then C.latest.chat={data=row.data,signature=row.signature,observedAt=row.observedAt}end
        C.chatChain=more
        data={replace=previous==nil or replay==true,entries=entries,lastCounter=last,missed=missed,dropped=row.data.dropped,guild=row.data.guild,scope='incoming-selected-chat-events',historyBeforeEnable=false}
        row.fullAt=data.replace and A.Clock()or prior.fullAt
        -- Envelope time certifies this export, not the age of its oldest chat
        -- message. Per-entry timestamps preserve history without making a fresh
        -- replay fail the receiver's ten-minute transport expiry.
        row.data=data
    end
    -- A message that cannot be encoded or is too large drops this topic only; the export goes on.
    local ok,body=timerBody(row,data)
    if not ok then C.sequence=C.sequence-1;C.reason='Payload could not be encoded: '..topic;return nil end
    local lines,reason=P.Frames(C.source,C.session,C.sequence,topic,row.observedAt,body)
    if not lines then C.sequence=C.sequence-1;C.reason='Payload dropped: '..topic..' ('..tostring(reason)..')';return nil end
    -- A large message loses a line more often: more than six lines are shown twice in the same pass, with one sequence.
    if#lines>6 then for i=1,#lines do lines[#lines+1]=lines[i]end end
    local job={lines=lines,next=1,at=A.Clock(),data=row.data,sequence=C.sequence,fullAt=row.fullAt,signature=row.signature};C.jobs[topic]=job;return job
end
-- v2: every ten seconds one line data={held="topic:sequence,..."}, a second one (own sequence) when the first could not
-- take every entry. It names every topic whose last complete, not partial message still equals the current state (same
-- stable signature), so the Companion keeps it current without the whole message again. quests only when the
-- objectives were read within the last ten seconds. When not all fit in two lines, the next time starts with the first
-- one left out.
local DIGEST_LINES=2
-- One line from held[from] on: the line, the last entry it took and its held text.
local function digestLine(held,from)
    C.sequence=C.sequence+1
    -- The room of one line as P.Frames splits it; held is plain ASCII, so the body grows by exactly its length.
    local at=A.Now()
    local prefix=#table.concat({'ZC5','1',C.source,C.session,tostring(C.sequence),'digest',tostring(at)},'~')
    local room=math.floor((P.MAX_LINE-prefix-#'~1024/1024~0000~')/4)*3-#P.Json({origin='timer',data={held=''}})
    local last,size=from-1,-1
    for i=from,#held do size=size+#held[i]+1;if size>room then break end;last=i end
    local lines,text
    while true do
        text=table.concat(held,',',from,last)
        lines=P.Frames(C.source,C.session,C.sequence,'digest',at,P.Json({origin='timer',data={held=text}}))
        if not lines or#lines==1 or last<from then break end
        last=last-1
    end
    if not lines or#lines~=1 then C.sequence=C.sequence-1;return nil end
    return lines[1],last,text
end
function C.DigestLines()
    local held={}
    local questsFresh=C.questsCheckedAt~=nil and A.Clock()-C.questsCheckedAt<=DIGEST_EVERY
    local count=#C.TOPICS
    for i=0,count-1 do
        local topic=C.TOPICS[((C.digestCursor or 1)+i-1)%count+1];local done=C.finished[topic]
        if not NOT_HELD[topic]and C.settings.categories[topic]and done and done.signature~=nil and done.signature==C.signatures[topic]and(topic~='quests'or questsFresh)then
            held[#held+1]=topic..':'..done.sequence
        end
    end
    local out,from={},1
    for _=1,DIGEST_LINES do
        local line,last,text=digestLine(held,from)
        if not line then break end
        out[#out+1]={line=line,held=text};from=last+1
        if from>#held then break end
    end
    C.digestCursor=1
    if from<=#held then
        local first=held[from]:match('^(%a+):')
        for index,topic in ipairs(C.TOPICS)do if topic==first then C.digestCursor=index end end
    end
    return out
end
local function choose()
    -- Identity must complete before any data. Thereafter reserve every other
    -- send for position; the remaining topics rotate so bulk exports cannot starve them.
    if not C.finished.identity then return'identity'end
    if not C.finished.policy then return'policy'end
    if C.jobs.position or C.latest.position then
        if not C.positionTurn then C.positionTurn=true;return'position'end
    end
    C.positionTurn=false
    -- Who is online gets every other of the remaining lines until it is out.
    C.presenceTurn=not C.presenceTurn
    if C.presenceTurn and(C.presenceWanted or C.jobs.community and C.jobs.community.presence)then return'community'end
    -- Reserve one in four non-position lines for initial descriptions/essential
    -- atlas records. Movement keeps its half; normal topics retain a fair share.
    C.bootstrapTurn=(C.bootstrapTurn or 0)+1
    if C.bootstrapTurn%4==0 then
        local first=C.bootstrapNext=='itemdetails'and'itemdetails'or'mapcatalog'
        for _,topic in ipairs({first,first=='itemdetails'and'mapcatalog'or'itemdetails'})do
            local job=C.jobs[topic]or C.latest[topic]
            if job and job.data and job.data.bootstrap then C.bootstrapNext=topic=='mapcatalog'and'itemdetails'or'mapcatalog';return topic end
        end
    end
    -- The rotation alone leaves the largest topic about one line per second.
    if C.bootstrapTurn%4==2 and(C.jobs.inventory or C.latest.inventory or C.inventoryParts)then return'inventory'end
    local order={'identity','policy','heartbeat'};for _,topic in ipairs(C.TOPICS)do if topic~='position'then order[#order+1]=topic end end
    for _=1,#order do local topic=order[C.cursor];C.cursor=C.cursor%#order+1
        if C.jobs[topic]or C.latest[topic]or topic=='inventory'and C.inventoryParts or topic=='community'and(C.communityParts or C.presenceWanted)then return topic end
    end
    return'position'
end
function C.OnBlocked(event,addon)
    if C.QuestAreas and C.QuestAreas.inCall and A.Safe(addon)and addon=='ZenialCommunity'then C.QuestAreas.Fail('native-call-blocked')end
end
function C.SendLine(line,origin)
    if not C.Pixel or not C.Pixel.Publish(line)then C.Stop('Pixel packet unavailable.');return false end
    C.stats.sent=C.stats.sent+1;if origin=='timer'then C.stats.automatic=C.stats.automatic+1 end
    C.lastSend=A.Now();return true
end
-- Position goes to the Companion only when something visible changed, not every second. The group
-- entries carry a read time that changes constantly, so the plain signature would always differ.
-- Map coordinates are 0..1 fractions of the map: .0005 is about 1 to 2 yards on a zone map, below one
-- step of a running character (about 1.75 yards per .25 s), so running arrives with every read
-- while standing sends nothing. Facing: .06 rad is about 3.5 degrees.
local MOVE_STEP,FACING_STEP,POSITION_RENEW=.0005,.06,4
-- A renewal every 4 s keeps the Companion map under its 10 s "last known location" limit even when one packet is lost.
local function positionSnapshot(data)
    local group={};for _,m in ipairs(data.group or{})do group[m.key or m.target or'']={x=m.x,y=m.y}end
    local i=data.instance
    return{available=data.available,mapID=data.mapID,area=data.area,subzone=data.subzone,instanceID=i and i.id,x=data.x,y=data.y,facing=data.facing,facingAvailable=data.facingAvailable,group=group}
end
local function moved(a,b)return a==nil~=(b==nil)or a~=nil and math.abs(a-b)>=MOVE_STEP end
local function positionChanged(data)
    local last=C.positionSent;local now=positionSnapshot(data)
    if not last then return true,now end
    for _,key in ipairs({'available','mapID','area','subzone','instanceID','facingAvailable'})do if now[key]~=last[key]then return true,now end end
    if moved(now.x,last.x)or moved(now.y,last.y)then return true,now end
    if now.facing~=nil and last.facing~=nil then
        local d=math.abs(now.facing-last.facing);if d>math.pi then d=2*math.pi-d end
        if d>=FACING_STEP then return true,now end
    end
    for key,m in pairs(now.group)do local o=last.group[key];if not o or moved(m.x,o.x)or moved(m.y,o.y)then return true,now end end
    for key in pairs(last.group)do if not now.group[key]then return true,now end end
    return false,now
end
function C.Tick()
    if C.debugPixel then C.DebugTick();return end
    if not C.running or not C.settings or not C.settings.enabled then return end
    local clock=A.Clock()
    if C.QuestAreas then C.QuestAreas.Tick()end
    -- Refresh the existing safe quest-log transaction only while exporting.
    -- Defer for combat/open game panels; never mutate those panels for the export.
    if C.settings.categories.quests and clock>=(C.questScanDue or 0)then
        C.questScanDue=clock+30
        -- Named like the game's own event, so the quest-count check applies and an unchanged log is not opened and closed again.
        if Z.QuestHelper.CanScan()then Z.QuestHelper.OnEvent('QUEST_LOG_UPDATE')end
    end
    C.state='unverified';C.reason='Pixel transport requires verification in the companion.'
    -- v2: the quest objectives are read in the same tick as the digest, so it can name quests as current.
    if C.v2 and clock>=(C.digestDue or 0)and C.questsPulledFor~=C.digestDue and C.settings.categories.quests then
        C.questsPulledFor=C.digestDue;if(C.due.quests or 0)>clock then C.due.quests=clock end
    end
    -- Big topics are stretched while fighting, so they do not add to the combat frame time.
    local fighting=A.Call(InCombatLockdown)==true
    for topic,interval in pairs(intervals)do
        if topic=='position'then interval=.25 elseif topic=='heartbeat'then interval=2 end
        if fighting and heavyTopics[topic]then interval=interval*3 end
        if clock>=(C.due[topic]or 0)and(topic=='identity'or topic=='policy'or topic=='heartbeat'or C.settings.categories[topic])then
            C.due[topic]=clock+interval
            if topic=='policy'then C.Queue(topic,{categories=C.settings.categories},true)
            elseif topic=='heartbeat'then C.Queue(topic,{transport='pixel',automatic=C.stats.automatic,probeStartedAt=C.startedAt},true)
            elseif T[topic]then
                -- The bags are read again when an event reported a change, after a minute, and when the full inventory is due.
                local skip=false
                if topic=='inventory'then
                    local finished=C.finished.inventory
                    local repair=not C.inventoryParts and finished and clock-finished.fullAt>=inventoryFullAfter()
                    skip=not(C.inventoryDirty or repair or clock-(C.inventoryCollectedAt or-math.huge)>=60)
                end
                local ok,data
                if not skip then ok,data=pcall(T[topic])end
                if topic=='inventory'and not skip then C.inventoryCollectedAt=clock;C.inventoryDirty=not ok or type(data)~='table'or data.available~=true end
                if skip then
                elseif ok and type(data)=='table'then
                    if topic=='position'then
                        local changed,snapshot=positionChanged(data)
                        if changed or clock>=(C.positionRenewAt or 0)then
                            C.Queue(topic,data,true);C.positionSent=snapshot;C.positionRenewAt=clock+POSITION_RENEW
                        end
                    else
                    local prior=C.finished[topic]
                    -- An unchanged topic is sent again as a new message after 20 s, with v2 after 120 s (chat, which the digest does not
                    -- keep current and the Companion greys after 60 s: 50 s); the v2 community in parts after 10 min.
                    local replay
                    if topic=='community'and C.v2 and prior and prior.snapshot then replay=not C.communityParts and clock-prior.fullAt>=COMMUNITY_FULL_AFTER
                    else replay=topic~='inventory'and prior and clock-(prior.sentAt or 0)>=(C.v2 and(topic=='chat'and REPLAY_CHAT_V2 or REPLAY_V2)or REPLAY_V1)end
                    C.Queue(topic,data,topic=='identity'or replay or topic=='inventory'and not C.inventoryParts and C.finished.inventory and clock-C.finished.inventory.fullAt>=inventoryFullAfter())
                    if topic=='quests'then C.questsCheckedAt=data.objectivesAvailable==true and clock or nil end
                    end
                elseif not ok then C.reason='Data unavailable: '..topic end
            end
        end
    end
    if clock<C.nextSend then return end;C.nextSend=clock+.15
    C.Pixel.BeginBatch()
    local slots=3
    -- The model picture of the recap (RecapPortrait.lua) goes before every other topic while its field is shown.
    if C.portrait then
        local sent=C.SendPortraitLine(clock);if sent==nil then return end;slots=slots-sent
    end
    local used=C.SendEvents(slots);if not used then return end;slots=slots-used
    if C.v2 and slots>0 and clock>=(C.digestDue or 0)and C.finished.identity and C.finished.policy then
        -- Counted from the due time, so a line that waited for the send pace or a repeated policy does not shift the next ones.
        C.digestDue=C.digestDue+DIGEST_EVERY;if C.digestDue<=clock then C.digestDue=clock+DIGEST_EVERY end
        C.digestPending=C.DigestLines()
    end
    -- The digest lines of this due time go first; a second one waits for the next pass when no slot is left.
    while C.digestPending and C.digestPending[1]and slots>0 do
        if not C.SendLine(table.remove(C.digestPending,1).line,'timer')then return end;slots=slots-1
    end
    for _=1,slots do
        local topic=choose();local job=C.Job(topic);if not job then break end
        local line=job.lines[job.next]
        if not C.SendLine(line,'timer')then return end
        job.next=job.next+1
        if job.next>#job.lines then
            if not job.partial then C.finished[topic]={data=job.data,sequence=job.sequence,fullAt=job.fullAt,sentAt=clock,snapshot=job.snapshot,signature=job.signature,members=job.members,dirty=job.dirty}end;C.jobs[topic]=nil
            if topic=='identity'then
                -- A receiver may start at any time. Every repeated identity is
                -- immediately followed by a fresh consent policy, without a reply.
                C.finished.policy=nil;C.jobs.policy=nil;C.latest.policy=nil;C.due.policy=0
            end
        end
    end
    C.Pixel.Commit()
    C.pendingCount=L.Count(C.jobs)+L.Count(C.latest)
    -- The settings text and the checkbox only follow state and reason; the counters matter to the open Companion window.
    local shown=C.ui and C.ui:IsShown()or C.eventUI and C.eventUI:IsShown()
    local signature=tostring(C.state)..'|'..tostring(C.reason)
    if shown or signature~=C.uiSignature then C.uiSignature=signature;changed()end
end
local function debugSnapshot()
    local me=Z.me or{};local directory=Z.CommunityDirectory or{};local status=C.Status()
    local candidates=P.Array();local ids={}
    for id in pairs(directory.candidates or{})do if type(id)=="number"and id==id then ids[#ids+1]=id end end
    table.sort(ids);for i=1,math.min(#ids,20)do
        local row=directory.candidates[ids[i]];local g=row and row.info
        if A.PublicTable(g)and A.Safe(g.gameAccountID,g.characterName,g.playerGuid,g.realmName,g.wowProjectID,g.regionID)then
            candidates[#candidates+1]={gameAccountID=type(g.gameAccountID)=="number"and g.gameAccountID or nil,
                name=type(g.characterName)=="string"and g.characterName:sub(1,128)or nil,guid=type(g.playerGuid)=="string"and g.playerGuid:sub(1,80)or nil,
                realm=type(g.realmName)=="string"and g.realmName:sub(1,64)or nil,project=type(g.wowProjectID)=="number"and g.wowProjectID or nil,
                region=type(g.regionID)=="number"and g.regionID or nil}
        end
    end
    local events=P.Array();local diagnostics=Z.Diagnostics
    for i=math.max(1,#(diagnostics and diagnostics.events or{})-29),#(diagnostics and diagnostics.events or{})do
        local raw=diagnostics.events[i]
        if A.Safe(raw)and type(raw)=="string"then events[#events+1]=raw:sub(1,240)end
    end
    local network=Z.Network3 and Z.Network3.Status()or{};local directoryStatus=directory.Status and directory.Status()or{}
    local bnet=Z.BattleNetTransport or{};local bnetStatus=bnet.Status and bnet.Status()or{}
    return{version=1,addonVersion=Z.ADDON_VERSION,identity={key=me.key,name=me.target or me.name,guid=me.guid,world=me.world or me.realm,class=me.classFile or me.class,faction=me.faction},
        directory={status=directoryStatus,reasons=directory.scanReasons or{},candidates=candidates},
        transport={state=status.state,reason=status.reason,transport=status.transport,sent=status.sent,automatic=status.automatic,queued=status.queued,
            pixelPackets=status.pixelPackets,network={queue=network.queue,bytes=network.bytes,assemblies=network.assemblies,inbound=network.inbound,
                throttle=network.throttle,throttled=network.throttled,sent=network.sent,received=network.received},
            battleNet={status=bnetStatus,stats=bnet.stats or{}}},events=events}
end
function C.DebugTick()
    if not C.debugPixel or not C.Pixel then return end
    local clock=A.Clock()
    if not C.debugLines and clock>=(C.debugRefreshAt or 0)then
        C.debugRefreshAt=clock+1;C.debugSequence=(C.debugSequence or 0)+1
        local ok,body=pcall(function()return P.Json({origin="timer",data=debugSnapshot()})end)
        if ok then
            local lines=P.Frames(C.source or P.Source(Z.me and Z.me.key or"debug"),C.debugSession,C.debugSequence,"debug",A.Now(),body)
            if lines then C.debugLines=lines;C.debugNext=1 end
        end
    end
    if clock<(C.debugSendAt or 0)then return end
    C.debugSendAt=clock+.18;C.Pixel.BeginBatch()
    for _=1,3 do
        local line=C.debugLines and C.debugLines[C.debugNext];if not line then break end
        C.Pixel.Publish(line);C.debugNext=C.debugNext+1
        if C.debugNext>#C.debugLines then C.debugLines=nil;C.debugNext=1;break end
    end
    C.Pixel.Commit(true)
end
function C.SetDebugPixel(enabled)
    enabled=enabled==true
    if enabled==C.debugPixel then return true end
    if enabled then
        if not C.settings or not Z.me then return false end
        C.debugPixel=true;C.debugSession=string.format("%.0f.%d.%.0f",A.Now(),math.floor(A.Clock()*1000)%1000000000,math.floor(A.Clock()*1000))
        C.debugSequence=0;C.debugLines=nil;C.debugNext=1;C.debugRefreshAt=0;C.debugSendAt=0
        C.Pixel.Stop();if C.Vitals then C.Vitals.Hide()end;C.SetActive(true);return true
    end
    C.debugPixel=false;C.debugLines=nil;C.Pixel.Stop();if C.Vitals then C.Vitals.due=0 end;C.SetActive(C.running);return true
end
-- An event brings a topic forward by a quarter second at most. A burst of events therefore collects the topic once,
-- and a topic that is due earlier keeps its time.
local function pullDue(topic)
    local at=A.Clock()+.25;local due=C.due[topic]
    if due and due>at then C.due[topic]=at end
end
function C.OnEvent(event,...)
    if C.debugPixel then
        if event=='ADDON_ACTION_BLOCKED'or event=='ADDON_ACTION_FORBIDDEN'then
            local addon,fn=...;if A.Safe(addon,fn)and Z.Diagnostics then Z.Diagnostics.Record('debug:'..event,addon,fn)end
        end
        return
    end
    if incomingSet[event]then C.CaptureChat(event,...)end
    if event=='ADDON_ACTION_BLOCKED'or event=='ADDON_ACTION_FORBIDDEN'then C.OnBlocked(event,...)
    elseif event=='BAG_UPDATE_DELAYED'then C.inventoryDirty=true;pullDue('inventory');pullDue('materials')
    elseif event=='ITEM_LOCK_CHANGED'then C.inventoryDirty=true
    elseif event=='PLAYER_EQUIPMENT_CHANGED'then C.due.character=0
    elseif event=='GET_ITEM_INFO_RECEIVED'then
        -- Only descriptions that were still incomplete are read again; finished ones keep their schedule.
        C.inventoryDirty=true;pullDue('inventory');pullDue('character');pullDue('itemdetails')
        for key,sent in pairs(C.itemDetailSent or{})do if not sent.complete then C.itemDetailSent[key]=nil end end
    elseif event:match('^QUEST_')then
        -- A burst of quest events must not keep pushing the topic back: an earlier due time stays.
        local soon=A.Clock()+1;C.due.quests=math.min(C.due.quests or soon,soon)
        C.due.questpath=math.min(C.due.questpath or soon,soon)
    end
end
-- Game links inside a message: enough to colour the name and open its wiki page, nothing else.
local LINK_KINDS={item=true,spell=true,quest=true}
local function chatLinks(message)
    local links;local from=1
    while true do
        local first,last,kind,id,name=message:find('|H(%a+):(%d+)[^|]*|h(.-)|h',from)
        if not first then return links end
        from=last+1
        if LINK_KINDS[kind]and#name<=128 and not name:find('|',1,true)then
            local before=message:sub(math.max(1,first-12),first-1)
            links=links or P.Array()
            if#links<5 then links[#links+1]={kind=kind,id=tonumber(id),name=name,color=before:match('|c%x%x(%x%x%x%x%x%x)$'),quality=tonumber(before:match('|cnIQ(%d):$'))}end
        end
    end
end
-- One guild, one key: the club id when the game gives a safe one, else realm:name. The proven link between both
-- is kept account-wide so a session without club id yields the same key.
function C.Guild()
    local name,_,_,guildRealm=A.Call(GetGuildInfo,'player')
    if not A.Safe(name)or not L.Text(name,64)then return nil end
    local realm=A.Safe(guildRealm)and L.Text(guildRealm,64)and guildRealm or Z.me and L.Text(Z.me.realm,64)and Z.me.realm or'?'
    local fallback=realm..':'..name
    local club=A.Call(C_Club and C_Club.GetGuildClubId)
    local settings=C.settings;local known=settings and type(settings.guildScopes)=='table'and settings.guildScopes
    local key
    if A.Safe(club)and(type(club)=='number'and club>0 or type(club)=='string'and club~='')then
        key='club:'..tostring(club)
        if settings then if not known then known={};settings.guildScopes=known end;known[fallback]=key end
    else key=known and type(known[fallback])=='string'and known[fallback]or fallback end
    return key,name
end
local function battleTag(id)
    if not A.Safe(id)or type(id)~='number'or id<=0 then return nil end
    local info=A.Call(C_BattleNet and C_BattleNet.GetAccountInfoByID,id)
    if not A.PublicTable(info)then return nil end
    local tag=info.battleTag
    if A.Safe(tag)and type(tag)=='string'and tag~=''and#tag<=64 and not tag:find('|',1,true)then return tag end
end
function C.CaptureChat(event,message,sender,language,...)
    if not C.running or not C.settings.categories.chat or not incomingSet[event]or not A.Safe(message,sender,language)or type(message)~='string'or message==''or#message>4096 then return end
    -- Ignore only protocol traffic; own ordinary chat is part of the history.
    if message:find('ZC5~',1,true)then return end
    local bn=event=='CHAT_MSG_BN_WHISPER'or event=='CHAT_MSG_BN_WHISPER_INFORM'
    local partner;if bn then partner=battleTag((select(10,...)));if not partner then return end end
    local outgoing=event=='CHAT_MSG_WHISPER_INFORM'or event=='CHAT_MSG_BN_WHISPER_INFORM'or not bn and type(sender)=='string'and L.Identity(sender)==L.Identity(Z.me.target)
    local links=chatLinks(message)
    local text=message:gsub('|c%x%x%x%x%x%x%x%x',''):gsub('|cn[^:|]*:',''):gsub('|r',''):gsub('|H.-|h(.-)|h','%1'):gsub('|T.-|t','')
    local clipped=#text>768;if clipped then text=text:sub(1,768):gsub('[\194-\244][\128-\191]*$','')end
    C.chatCounter=(C.chatCounter or 0)+1
    local recipient,from
    if bn then
        if outgoing then recipient=partner;from=Z.me.target else from=partner end
    else
        recipient=event=='CHAT_MSG_WHISPER_INFORM'and type(sender)=='string'and#sender<=128 and sender or nil
        from=outgoing and Z.me.target or type(sender)=='string'and#sender<=128 and sender or''
    end
    local channel=event:sub(10):gsub('_INFORM$','')
    local guild,guildName;if channel=='GUILD'or channel=='OFFICER'then guild,guildName=C.Guild()end
    C.chatRows[#C.chatRows+1]={id=C.session..':'..C.chatCounter,counter=C.chatCounter,at=A.Now(),channel=channel,direction=outgoing and'outgoing'or'incoming',recipient=recipient,sender=from,guild=guild,guildName=guildName,text=text,truncated=clipped,links=links}
    while#C.chatRows>30 do table.remove(C.chatRows,1);C.chatDropped=(C.chatDropped or 0)+1 end
    pullDue('chat')
end
local frame=CreateFrame('Frame');C.frame=frame
function C.ConfigureChat()
    for _,event in ipairs(incomingEvents)do
        if C.running and C.settings.categories.chat then pcall(frame.RegisterEvent,frame,event)
        else pcall(frame.UnregisterEvent,frame,event)end
    end
end
function C.SetActive(active)
    frame:UnregisterAllEvents();frame:SetScript('OnEvent',nil);frame:SetScript('OnUpdate',nil)
    if not active then return end
    if C.debugPixel then
        for _,event in ipairs({'ADDON_ACTION_BLOCKED','ADDON_ACTION_FORBIDDEN'})do pcall(frame.RegisterEvent,frame,event)end
        frame:SetScript('OnEvent',function(_,event,...)C.OnEvent(event,...)end)
        local elapsed=0;frame:SetScript('OnUpdate',function(_,dt)elapsed=elapsed+dt;if elapsed>=.05 then elapsed=0;C.DebugTick()end end)
        return
    end
    for _,event in ipairs({'ADDON_ACTION_BLOCKED','ADDON_ACTION_FORBIDDEN','BAG_UPDATE_DELAYED','PLAYER_EQUIPMENT_CHANGED','GET_ITEM_INFO_RECEIVED','ITEM_LOCK_CHANGED','QUEST_LOG_UPDATE','QUEST_ACCEPTED','QUEST_REMOVED','QUEST_TURNED_IN'})do pcall(frame.RegisterEvent,frame,event)end
    C.ConfigureChat()
    frame:SetScript('OnEvent',function(_,event,...)if C.running then C.OnEvent(event,...)end end)
    local elapsed=0;frame:SetScript('OnUpdate',function(_,dt)elapsed=elapsed+dt;if elapsed>=.05 then elapsed=0;C.Tick()end end)
end

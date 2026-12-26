-- Guild vault network (issue #78): hidden addon messages between the members and the officers of the own guild. Plan:
-- _dev/addons/ZenialCommunity/GUILD-VAULT-PLAN.md, section 7. Needs a confirmed guild, no offline mode and the loaded guild list; it needs
-- neither the profile (Z.db.visible) nor the lounge nor the ZENIAL network. The model (GuildVault.lua) decides every right and state,
-- this file only moves texts: it never sends request data on GUILD, never uses guild chat, the mesh, Battle.net or the companion.
-- Prefix ZENIALGV1, messages (version 1), at most 240 bytes, text escaped like in GuildVault.lua:
--   1H|                                  GUILD:   "an officer takes vault requests here" (after the login, as the answer to 1Q)
--   1Q|                                  GUILD:   a member with open requests asks for officers (at most every 5 min)
--   1N|rid|sum|part/parts|static         WHISPER:  member -> officer, a new request (sender must be the requester)
--   1A|rid|term.rev                      WHISPER:  accepted, the sender is the coordinator
--   1R|rid|code                          WHISPER:  not accepted (the member may choose another officer)
--   1B|rid|sum|part/parts|static         OFFICER, WHISPER (to the requester): the fixed part
--   1S|rid|sum|part/parts|dynamic        OFFICER, WHISPER (to the requester): the state (sum = checksum of the whole dynamic text)
--   1C|rid|term.rev|op|part/parts|args   OFFICER (officer -> coordinator), WHISPER (requester -> coordinator, only z): a command
--   1E|rid|term.rev|op|code              WHISPER:  coordinator -> actor, command refused
--   1L|                                  OFFICER:  after the login: "send me your lists"
--   1I|sum|part/parts|rid:term.rev[!];.. OFFICER:  the own list with marks (! = finished)
--   1F|rid|what                          OFFICER, WHISPER (member -> officer): asks for state (s) and/or fixed part (b)
--   1M|part/parts|rid:term.rev[!];..     WHISPER:  member -> officer, the own list
--   1U|rid                               WHISPER:  officer -> member, "this request is not known here"
--   1O|rid|term.rev / 1Y|rid|term.rev    WHISPER:  offer of the coordination / agreement
-- Stock of the guild bank, GUILD, only between guild members, never any request data (GuildVaultBankShare.lua registers the handlers, which
-- take the officer right from the guild list; sent only by sure officers, lowest priority 5):
--   1J|count|tab:stamp:sum;..            GUILD:    overview of the tabs an officer holds (stamp = time of the reading in base 36, sum = checksum)
--   1K|tab|stamp|sum|part/parts|data     GUILD:    the contents of one tab (name, icon, reader, item:quantity;..)
--   1G|tab,tab,..                        GUILD:    any member asks for tabs he lacks or holds older; 1G| (empty) asks the officers for their overview
-- A message that is not allowed in its channel, from a sender who is not on the guild list or lacks the right, is dropped without an answer.
-- Delivery, commands and the own list are produced again from the stored data; nothing is lost with a queue that is dropped.
local Z,L,A=ZenialCommunity,ZenialCommunity.Logic,ZenialCommunity.Adapter
local GV=Z.GuildVault
local N={PREFIX="ZENIALGV1",VERSION=1,MESSAGE_BYTES=240,SEND_GAP=1.5,HOURLY_MAX=300,BANK_RESERVE=100,QUEUE_MAX=200,PRIO_MAX=5,SEND_TRIES=5,RETRY_GAP=30,ITEM_TTL=300,
    HELLO_MIN=20,HELLO_MAX=40,HELLO_TTL=600,HELLO_REPLY_MIN=1,HELLO_REPLY_MAX=10,HELLO_GAP=60,ASK_GAP=300,REFUSE_KEEP=600,
    DELIVER_GAP=60,CMD_GAP=30,CMD_GAP_MAX=600,OP_TTL=120,OFFER_TTL=120,
    SYNC_MIN=20,SYNC_MAX=60,LIST_REPLY_MIN=3,LIST_REPLY_MAX=30,OFFER_MIN=2,OFFER_MAX=15,ANSWER_MIN=1,ANSWER_MAX=8,INDEX_MIN=900,INDEX_MAX=1500,
    INDEX_ENTRIES=180,OFFERS_MAX=40,WANTS_MAX=300,WANT_ACTIVE=3,WANT_GAP=25,WANT_TRIES=3,SCAN_GAP=30,
    MEMBER_MIN=25,MEMBER_MAX=60,MEMBER_GAP=600,MEMBER_HOURLY=6,MEMBER_REPLY_MAX=20,TELL_NEAR_MIN=2,TELL_NEAR_MAX=8,TELL_FAR_MIN=30,TELL_FAR_MAX=90,
    PARTS_MAX=40,ASSEMBLY_MAX=24,ASSEMBLY_TTL=300,SENDER_WINDOW=600,SENDER_MAX=600,SENDERS_KEEP=1000,JOBS_MAX=400,CACHE_MAX=60,CACHE_TTL=600,
    ASSEMBLY_PER_SENDER=3,ACCEPT_HOURLY=10,REPLY_HOURLY=30,REPLY_QUEUE=4,ASK_HOURLY=20}
GV.Net=N
N.stats={sent=0,received=0,rejected=0}
function N.Random(min,max)return min+(max-min)*math.random()end
function N.Reset()
    N.queue,N.senders,N.assembly,N.heard,N.hello,N.jobs,N.wants,N.cache,N.cmd,N.dirty,N.watch,N.offers,N.told,N.errors,N.refused,N.deliv,N.served,N.replied,N.accepted,N.asked=
        {},{},{},{},{},{},{},{},{},{},{},{},{},{},{},{},{},{},{},{}
    N.sentTimes={}
    N.nextSend,N.nextWork,N.nextScan,N.nextIndex,N.nextPurge,N.helloReplyAt,N.askAt=0,0,0,nil,0,0,0
    N.joined,N.officerAt,N.memberAt,N.rosterRev,N.prevOnline,N.guildKey=nil,nil,nil,nil,nil,nil
    N.scanned=false;N.jobCount=0
    if N.Share and N.Share.Reset then N.Share.Reset()end
end
N.Reset()

local function sortedKeys(t)local out={};for k in pairs(t or{})do out[#out+1]=k end;table.sort(out);return out end
local function count(t)local n=0;for _ in pairs(t or{})do n=n+1 end;return n end
local function whole(v,min,max)
    if type(v)~="string"or#v>10 or not v:match("^%d+$")then return nil end
    v=tonumber(v);return L.Int(v,min,max)and v or nil
end
local function esc(s)return(s:gsub("[%%|;,:=%c]",function(c)return string.format("%%%02X",c:byte())end))end
local function unesc(s)
    if type(s)~="string"or s:gsub("%%%x%x",""):find("%",1,true)then return nil end
    return(s:gsub("%%(%x%x)",function(h)return string.char(tonumber(h,16))end))
end
local function ridOK(id)return type(id)=="string"and#id<=40 and id:match("^%x%x%x%x%x%x%x%x%-%d+%-%d+$")~=nil end
local function sumOK(s)return type(s)=="string"and s:match("^%x%x%x%x%x%x%x%x$")~=nil end
local function order(t)return t.term*10000000+t.rev end
local function identity(name)local id=L.Identity(name);return id end
local function inCombat()return A.Call(InCombatLockdown)==true end
local CLOSED={done=true,rejected=true,cancelled=true}
local CODES={stale=true,state=true,right=true,own=true,qty=true,text=true,check=true,limit=true,member=true,version=true,busy=true}

-- true / false / nil (unknown) for the officer right of a player.
local function officerState(id)
    local GS=Z.GuildStatus
    if GS and GS.OfficerState then return(GS.OfficerState(id))end
end
-- Messages with request data to an officer: only while he is a sure officer at the moment of sending.
local NEEDS_OFFICER={N=true,M=true,C=true,F=true,O=true,Y=true}
-- The loaded guild list: identities, display names, online state.
local mapRev,mapState
local function members()
    local S=Z.Social;local info=S and S.GuildMembers and S.GuildMembers()
    if not(info and info.loaded)then return nil end
    if mapRev~=info.revision or not mapState then
        local ids,online,names={},{},{}
        for _,m in ipairs(info.members)do if m.id then ids[m.id]=true;online[m.id]=m.online==true;names[m.id]=m.name end end
        mapState={ids=ids,online=online,names=names,rev=info.revision};mapRev=info.revision
    end
    return mapState
end
local function blocked(name)
    local key=Z.ResolvePeerKey and Z.ResolvePeerKey(name)
    return key~=nil and Z.db and Z.db.blocked and Z.db.blocked[key]~=nil
end
-- true only for a sure officer (unknown is no right).
local function officerOf(id)
    local GS=Z.GuildStatus
    return GS~=nil and GS.OfficerState~=nil and GS.OfficerState(id)==true
end
-- What the own client may do right now.
local function context()
    local c={clock=A.Clock()}
    c.me,c.name=GV.OwnID();c.key=GV.GuildKey();c.m=members()
    if c.me and c.key and c.m and Z.db and not Z.offlineOnly then
        c.ready=true
        local role,certain=GV.Role();c.officer=role=="officer"and certain==true
    end
    return c
end
local function pick(list)
    if#list==0 then return nil end
    return list[math.max(1,math.min(#list,math.floor(N.Random(1,#list+1))))]
end
-- Officers who sent 1H lately and are online now (not the own character), sorted.
local function officers(c,skip)
    local out={}
    for id,at in pairs(N.hello)do
        if c.clock-at<=N.HELLO_TTL and id~=c.me and c.m.online[id]and c.m.names[id]and not(skip and skip[id])and officerOf(id)and not blocked(c.m.names[id])then out[#out+1]=id end
    end
    table.sort(out);return out
end

-- Jobs: something to do later, once per key, dropped by cancel -----------------------------------------------------------------------
local function later(key,delay,fn)
    if N.jobs[key]or N.jobCount>=N.JOBS_MAX then return false end
    local clock=A.Clock();N.jobs[key]={at=clock+delay,t0=clock,fn=fn};N.jobCount=N.jobCount+1;return true
end
local function heardSince(key,t0)return(N.heard[key]or-1)>=t0 end
local function runJobs(clock)
    local due
    for key,j in pairs(N.jobs)do if clock>=j.at then due=due or{};due[#due+1]=key end end
    if not due then return end
    table.sort(due)
    for _,key in ipairs(due)do
        local j=N.jobs[key]
        if j then N.jobs[key]=nil;N.jobCount=N.jobCount-1;A.Guard("GuildVaultNet: job",j.fn,j.t0)end
    end
end

-- Sending ---------------------------------------------------------------------------------------------------------------------------
local function removeSet(set)local q=N.queue;for i=#q,1,-1 do if q[i].set==set then table.remove(q,i)end end end
-- A set (all parts of a message) replaces an older one of the same name and is queued as a whole or not at all. prio: 1 commands and
-- receipts, 2 states between officers, 3 answers and states for members and offers, 4 lists and hints, 5 stock of the guild bank. A full queue gives way to a more important set.
local function enqueue(set,texts,channel,target,prio,mark,ignoreBlock)
    if not texts or#texts==0 then return false end
    removeSet(set)
    local q=N.queue
    while#q+#texts>N.QUEUE_MAX do
        local drop
        for i=#q,1,-1 do if q[i].prio>prio then drop=q[i].set;break end end
        if not drop then return false end
        removeSet(drop)
    end
    local clock=A.Clock()
    for i,text in ipairs(texts)do
        q[#q+1]={set=set,text=text,channel=channel,target=target,prio=prio,due=clock,exp=clock+N.ITEM_TTL,mark=mark,last=i==#texts,tries=0,ignoreBlock=ignoreBlock}
    end
    return true
end
-- A text in parts behind a head: head, part/parts, piece. nil: too long.
local function inParts(head,body)
    local budget=N.MESSAGE_BYTES-#(head..N.PARTS_MAX.."/"..N.PARTS_MAX.."|")
    local parts=math.max(1,math.ceil(#body/budget))
    if parts>N.PARTS_MAX then return nil end
    local out={}
    for i=1,parts do out[i]=head..i.."/"..parts.."|"..body:sub((i-1)*budget+1,i*budget)end
    return out
end
local function transportReady()
    local fn=C_ChatInfo and C_ChatInfo.SendAddonMessage
    return type(fn)=="function"and A.Call(C_ChatInfo.InChatMessagingLockdown)==false
end
function N.Register()
    if N.registered then return true end
    local fn=C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix
    if type(fn)~="function"then return false end
    local r=A.Call(fn,N.PREFIX);local e=Enum and Enum.RegisterAddonMessagePrefixResult
    N.registered=r==true or r~=nil and(r==(e and e.Success or 0)or e~=nil and r==e.DuplicatePrefix)or false
    return N.registered
end
-- true: sent. Otherwise false, and whether the target is offline (then only this message is dropped).
local function send(item,clock)
    N.nextSend=clock+N.SEND_GAP
    local guard=item.target and Z.WhisperGuard or nil
    if guard and not guard.Begin(item.target,"guildvault")then return false end
    local called,r
    if item.target then called,r=pcall(C_ChatInfo.SendAddonMessage,N.PREFIX,item.text,item.channel,item.target)
    else called,r=pcall(C_ChatInfo.SendAddonMessage,N.PREFIX,item.text,item.channel)end
    local e=Enum and Enum.SendAddonMessageResult
    if called and A.Safe(r)and(r==nil or r==true or r==(e and e.Success or 0))then
        N.sentTimes[#N.sentTimes+1]=clock;N.stats.sent=N.stats.sent+1;return true
    end
    if item.target and called and A.Safe(r)and e and e.TargetOffline~=nil and r==e.TargetOffline then return false,true end
    if guard then guard.Undo(item.target)end
    N.nextSend=clock+N.RETRY_GAP
    return false
end
-- send / hold / drop for one queued item at this moment.
local function allowed(c,item)
    if item.channel=="GUILD"then
        -- stock of the bank is sent by sure officers only
        local kind=item.text:sub(2,2)
        if(kind=="J"or kind=="K")and c.ready and not c.officer then return"drop"end
        return c.ready and"send"or"hold"
    end
    if item.channel=="OFFICER"then return c.officer and"send"or"hold"end
    local id=identity(item.target)
    if not id or not c.m.ids[id]or not c.m.online[id]or not item.ignoreBlock and blocked(item.target)then return"drop"end
    if NEEDS_OFFICER[item.text:sub(2,2)]then
        local st=officerState(id)
        if st==false then return"drop"end
        if st~=true then return"hold"end
    end
    local guard=Z.WhisperGuard
    if not guard or not guard.CanSend(item.target)then return"hold"end
    return"send"
end
-- After the last part of a set has gone out.
local function finished(item)
    local m=item.mark;if not m or not item.last then return end
    if m.deliver then
        local R=GV.Get(m.deliver)
        if R and R.delivery=="pending"then R.tries=(R.tries or 0)+1;R.lastTry=A.Now();GV.Touch(R.id,"delivery")end
    elseif m.told then N.told[m.told]={sum=m.sum,at=A.Clock()}end
end

-- Texts of a record --------------------------------------------------------------------------------------------------------------------
local function stateTexts(R)
    if not R.hasStatic then return nil end
    local dyn=GV.Encode.Dynamic(R);if not dyn then return nil end
    local sum=GV.Sum(dyn)
    return inParts("1S|"..R.id.."|"..sum.."|",dyn),sum
end
local function staticTexts(R)
    local text=R.hasStatic and GV.Encode.Static(R);if not text then return nil end
    return inParts("1B|"..R.id.."|"..GV.Sum(text).."|",text)
end
local function toOfficers(c,R,withStatic)
    if not c.officer or not R.hasStatic then return end
    if withStatic then enqueue("BO:"..R.id,staticTexts(R),"OFFICER",nil,2)end
    local texts,sum=stateTexts(R)
    if texts and enqueue("SO:"..R.id,texts,"OFFICER",nil,2)then N.heard["S:"..R.id..":"..sum]=c.clock end
end
local function toMember(c,R,withStatic)
    local name=c.m.names[R.req]
    if R.req==c.me or not name or not c.m.online[R.req]or not R.hasStatic then return end
    if withStatic then enqueue("BW:"..R.id,staticTexts(R),"WHISPER",name,3)end
    local texts,sum=stateTexts(R)
    if texts then enqueue("SW:"..R.id,texts,"WHISPER",name,3,{told=R.id.."|"..R.req,sum=sum})end
end
-- The coordinator tells everybody who has to know the new state.
local function announce(c,R)
    N.dirty[R.id]=nil
    if not R.hasStatic or R.term==0 then return end
    toOfficers(c,R,false);toMember(c,R,false)
end

-- Receiving -------------------------------------------------------------------------------------------------------------------------
local function senderAllowed(id,clock)
    local s=N.senders;local row=s[id]
    if not row or clock-row.at>N.SENDER_WINDOW then
        if not row and count(s)>=N.SENDERS_KEEP then return false end
        row={at=clock,n=0};s[id]=row
    end
    if row.n>=N.SENDER_MAX then return false end
    row.n=row.n+1;return true
end
-- Collects the parts of one set. The whole text, or nil (second value true: kept, waiting for more).
local function assemble(key,owner,part,parts,piece,clock)
    if parts==1 then return piece end
    local asm=N.assembly[key]
    if not asm then
        -- at most a few open sets per sender; a sender only pushes out his own
        local total,perOwner,oldest=0,{},{}
        for k,o in pairs(N.assembly)do
            total=total+1;perOwner[o.owner]=(perOwner[o.owner]or 0)+1
            if not oldest[o.owner]or o.at<N.assembly[oldest[o.owner]].at then oldest[o.owner]=k end
        end
        if(perOwner[owner]or 0)>=N.ASSEMBLY_PER_SENDER then N.assembly[oldest[owner]]=nil;total=total-1;perOwner[owner]=perOwner[owner]-1 end
        if total>=N.ASSEMBLY_MAX then
            -- full: the sender who holds most gives one way
            local top;for o,n in pairs(perOwner)do if not top or n>perOwner[top]or n==perOwner[top]and o>top then top=o end end
            if top and oldest[top]then N.assembly[oldest[top]]=nil end
        end
        asm={n=parts,got={},have=0,at=clock,owner=owner};N.assembly[key]=asm
    end
    if asm.n~=parts then N.assembly[key]=nil;return nil end
    if not asm.got[part]then asm.got[part]=piece;asm.have=asm.have+1 end
    asm.at=clock
    if asm.have<asm.n then return nil,true end
    N.assembly[key]=nil
    return table.concat(asm.got,"",1,asm.n)
end
-- The parts behind "part/parts|": returns text (complete), or nil and whether the message was fine.
local function gather(c,id,tag,rid,sum,rest)
    local p,n,piece=rest:match("^(%d+)/(%d+)|(.*)$")
    p,n=whole(p,1,N.PARTS_MAX),whole(n,1,N.PARTS_MAX)
    if not p or not n or p>n then return nil,false end
    local text,waiting=assemble(tag.."|"..id.."|"..rid.."|"..sum,id,p,n,piece,c.clock)
    if text then return text,true end
    return nil,waiting==true
end
local function ownRid(c,rid)return rid:sub(1,8)==GV.Sum(c.me)end
local function whisperTo(c,id)return c.m.names[id]end
-- Answers to a member: one small set per sender (a flood of requests fills at most a few places and an hourly share), the receipt
-- for an accepted request is the last to give way; the member repeats his message when one is lost.
local function replyMember(c,id,text)
    local name=whisperTo(c,id);if not name then return false end
    local row=N.replied[id];if not row or c.clock-row.at>=3600 then row={at=c.clock,n=0};N.replied[id]=row end
    if row.n>=N.REPLY_HOURLY then return false end
    local set,q,mine="RP:"..id,N.queue,{}
    for i,it in ipairs(q)do if it.set==set then if it.text==text then return true end;mine[#mine+1]=i end end
    if#mine>=N.REPLY_QUEUE then
        local drop
        for _,i in ipairs(mine)do if q[i].text:sub(2,2)~="A"then drop=i;break end end
        if not drop and text:sub(2,2)=="A"then drop=mine[1]end
        if not drop then return false end
        table.remove(q,drop)
    end
    if#q>=N.QUEUE_MAX then return false end
    local clock=A.Clock()
    q[#q+1]={set=set,text=text,channel="WHISPER",target=name,prio=3,due=clock,exp=clock+N.ITEM_TTL,tries=0,last=true,ignoreBlock=true}
    row.n=row.n+1
    return true
end
local function reply(c,id,set,text,prio)
    if officerState(id)~=true then return replyMember(c,id,text)end
    return enqueue(set,{text},"WHISPER",whisperTo(c,id),prio or 1,nil,true)
end
local function stamp(R)return R.term.."."..R.rev end
local function parseStamp(s)
    local t,r=s:match("^(%d+)%.(%d+)$");t,r=whole(t,0,100000),whole(r,0,1000000)
    if t and r then return t,r end
end

-- Arguments of a command on the wire.
local function encArgs(op,a)
    a=a or{}
    if op=="s"then return esc(tostring(a.sid or""))..";"..tostring(a.qty or 0)..";"..esc(a.note or"")
    elseif op=="x"then return esc(a.text or"")
    elseif op=="k"then return(a.on==false and"0"or"1")..";"..esc(a.text or"")end
    return""
end
local function decArgs(op,text)
    if op=="s"then
        local f={};for item in(text..";"):gmatch("([^;]*);")do f[#f+1]=item end
        if#f~=3 then return nil end
        local sid,note,qty=unesc(f[1]),unesc(f[3]),whole(f[2],1,GV.QTY_MAX)
        if not sid or not note or not qty then return nil end
        return{sid=sid,qty=qty,note=note~=""and note or nil}
    elseif op=="x"then local t=unesc(text);return t and{text=t}or nil
    elseif op=="k"then
        local on,t=text:match("^([01]);(.*)$");t=t and unesc(t)
        if not on or not t then return nil end
        return{on=on=="0"and false or nil,text=t~=""and t or nil}
    elseif text==""then return{}end
    return nil
end

local want,offer
local HANDLERS={}
-- Hints on the guild channel: no data at all.
HANDLERS.H=function(c,id,_,channel,body)
    if channel~="GUILD"or body~=""or not officerOf(id)then return false end
    N.hello[id]=c.clock;return true
end
HANDLERS.Q=function(c,id,_,channel,body)
    if channel~="GUILD"or body~=""then return false end
    if c.officer and c.clock>=N.helloReplyAt then
        N.helloReplyAt=c.clock+N.HELLO_GAP
        later("H",N.Random(N.HELLO_REPLY_MIN,N.HELLO_REPLY_MAX),function()enqueue("H",{"1H|"},"GUILD",nil,4)end)
    end
    return true
end
-- A new request at an officer.
HANDLERS.N=function(c,id,name,channel,body)
    if channel~="WHISPER"or not c.officer then return false end
    local rid,sum,rest=body:match("^([%x%-%d]+)|(%x+)|(.*)$")
    if not ridOK(rid)or not sumOK(sum)then return false end
    if rid:sub(1,8)~=GV.Sum(id)then return false end
    local text,fine=gather(c,id,"N",rid,sum,rest);if not text then return fine end
    if GV.Sum(text)~=sum then return false end
    local static=GV.Decode.Static(rid,text);if not static or static.req~=id then return false end
    if blocked(name)then reply(c,id,"R:"..rid,"1R|"..rid.."|busy");return true end
    -- a member gets only a few new requests per hour accepted at one officer
    local fresh=GV.Get(rid)==nil
    local row=N.accepted[id];if not row or c.clock-row.at>=3600 then row={at=c.clock,n=0};N.accepted[id]=row end
    if fresh and row.n>=N.ACCEPT_HOURLY then reply(c,id,"R:"..rid,"1R|"..rid.."|limit");return true end
    local ok,code=GV.Accept(static,id,name,A.Now())
    if not ok then reply(c,id,"R:"..rid,"1R|"..rid.."|"..(CODES[code]and code or"state"));return true end
    if fresh then row.n=row.n+1 end
    local R=GV.Get(rid);if not R then return false end
    reply(c,id,"A:"..rid,"1A|"..rid.."|"..stamp(R))
    if code=="same"then toMember(c,R,false)else toOfficers(c,R,true)end
    return true
end
HANDLERS.A=function(c,id,_,channel,body)
    if channel~="WHISPER"or not officerOf(id)then return false end
    local rid,stampText=body:match("^([%x%-%d]+)|(.*)$");if not ridOK(rid)or not parseStamp(stampText or"")then return false end
    local R=GV.Get(rid);if not R or R.req~=c.me or not R.hasStatic then return false end
    if R.delivery=="pending"then R.delivery="delivered";R.target=c.m.names[id]or R.target;GV.Touch(rid,"delivery")end
    return true
end
HANDLERS.R=function(c,id,_,channel,body)
    if channel~="WHISPER"or not officerOf(id)then return false end
    local rid,code=body:match("^([%x%-%d]+)|(%l+)$");if not ridOK(rid)or not CODES[code]then return false end
    local R=GV.Get(rid);if not R or R.req~=c.me or R.delivery~="pending"or not R.target or identity(R.target)~=id then return false end
    -- "state" means somebody else holds it already: wait for the state, never choose a second officer
    if code~="state"then
        local row=N.refused[rid]or{};N.refused[rid]=row;row[id]=c.clock
        R.target=nil;GV.Touch(rid,"delivery")
    end
    return true
end
-- Fixed part: kept until the state arrives, so that no request without a coordinator shows up.
HANDLERS.B=function(c,id,_,channel,body)
    local rid,sum,rest=body:match("^([%x%-%d]+)|(%x+)|(.*)$")
    if not ridOK(rid)or not sumOK(sum)or not officerOf(id)then return false end
    if channel=="OFFICER"then if not c.officer then return false end
    elseif channel~="WHISPER"or not ownRid(c,rid)then return false end
    local text,fine=gather(c,id,"B",rid,sum,rest);if not text then return fine end
    if GV.Sum(text)~=sum then return false end
    local static=GV.Decode.Static(rid,text);if not static then return false end
    if channel=="WHISPER"and static.req~=c.me then return false end
    N.heard["B:"..rid]=c.clock
    local R=GV.Get(rid)
    if R then
        if not R.hasStatic then GV.Merge(rid,nil,static,A.Now())end
    elseif count(N.cache)<N.CACHE_MAX then N.cache[rid]={static=static,at=c.clock}end
    return true
end
HANDLERS.S=function(c,id,_,channel,body)
    local rid,sum,rest=body:match("^([%x%-%d]+)|(%x+)|(.*)$")
    if not ridOK(rid)or not sumOK(sum)or not officerOf(id)then return false end
    local own=ownRid(c,rid)
    if channel=="OFFICER"then if not c.officer then return false end
    elseif channel~="WHISPER"or not own then return false end
    local text,fine=gather(c,id,"S",rid,sum,rest);if not text then return fine end
    if GV.Sum(text)~=sum then return false end
    local dyn=GV.Decode.Dynamic(text);if not dyn then return false end
    N.heard["S:"..rid..":"..sum]=c.clock
    local R=GV.Get(rid)
    local static
    if not R or not R.hasStatic then local k=N.cache[rid];if k and dyn.ss==GV.Sum(GV.Encode.Static(k.static)or"")then static=k.static end end
    local result=GV.Merge(rid,dyn,static,A.Now())
    R=GV.Get(rid)
    if not R then return result~="rejected"end
    if R.hasStatic then N.cache[rid]=nil end
    N.watch[rid]=true
    if own and R.req==c.me and R.delivery=="pending"and R.term>0 and(result=="new"or result=="newer"or result=="same")and R.coord then
        R.delivery="delivered";R.target=R.coordName or R.target;GV.Touch(rid,"delivery")
    end
    -- The sender is behind and the coordinator is the one who has to tell him.
    -- (a coordinator that lost his state is offered the better one)
    if result=="older"and channel=="OFFICER"then
        if R.coord==c.me then N.dirty[rid]=true elseif R.coord==id then offer(rid,true)end
    end
    return result~="rejected"
end
-- A command at the coordinator.
HANDLERS.C=function(c,id,name,channel,body)
    local rid,st,op,rest=body:match("^([%x%-%d]+)|(%d+%.%d+)|(%l)|(.*)$")
    if not ridOK(rid)or not c.officer or not op or not("carsxzk"):find(op,1,true)then return false end
    local term,rev=parseStamp(st);if not term then return false end
    local R=GV.Get(rid);if not R or not R.hasStatic or R.coord~=c.me or R.term==0 then return false end
    if op=="z"then if channel~="WHISPER"or id~=R.req then return false end
    elseif channel~="OFFICER"or not officerOf(id)then return false end
    local text,fine=gather(c,id,"C",rid,st..op,rest);if not text then return fine end
    local args=decArgs(op,text);if not args then return false end
    if op~="z"then args.expect={term=term,rev=rev}end
    local ok,code=GV.Apply(rid,op,id,name,args,A.Now())
    R=GV.Get(rid)
    -- A repeated command whose effect is there already is no refusal
    if not ok and code=="state"and R and(op=="c"and R.handler==id and not CLOSED[R.state]or op=="a"and R.handler==id and(R.state=="approved"or R.state=="partial"or R.state=="done")
        or op=="x"and R.state=="rejected"and R.handler==id or op=="z"and(R.state=="cancelled"or R.cancelAsked))then ok=true end
    if not ok then
        reply(c,id,"E:"..rid.."|"..id,"1E|"..rid.."|"..st.."|"..op.."|"..(CODES[code]and code or"state"))
    end
    if R then
        announce(c,R)
        if not ok and channel=="WHISPER"then toMember(c,R,false)end
    end
    return true
end
HANDLERS.E=function(c,id,_,channel,body)
    if channel~="WHISPER"or not officerOf(id)then return false end
    local rid,st,op,code=body:match("^([%x%-%d]+)|(%d+%.%d+)|(%l)|(%l+)$")
    if not ridOK(rid)or not parseStamp(st)or not CODES[code]then return false end
    local R=GV.Get(rid);if not R or R.coord~=id then return false end -- only the coordinator refuses
    local p=R.pendingOp
    N.errors[rid]={op=op,code=code,at=A.Now()}
    if not p or p.op~=op then GV.Touch(rid,"state");return true end
    if op~="s"then R.pendingOp=nil;N.cmd[rid]=nil
    else
        -- A shipment is never dropped: the next try comes later and with the state that came along
        local cm=N.cmd[rid];if cm then cm.gap=math.min(N.CMD_GAP_MAX,cm.gap*2);cm.due=c.clock+cm.gap end
        if code~="stale"then R.conflict=true end
    end
    GV.Touch(rid,"state")
    return true
end

-- Lists between the officers ------------------------------------------------------------------------------------------------------------
local function localMap()
    local out={}
    for _,e in ipairs(GV.Index())do out[e.id]=e end
    return out
end
local function indexBody()
    local list=GV.Index()
    table.sort(list,function(a,b)if a.closed~=b.closed then return not a.closed end;return a.id<b.id end)
    local out={}
    for i=1,math.min(#list,N.INDEX_ENTRIES)do
        local e=list[i];out[i]=e.id..":"..e.term.."."..e.rev..(e.closed and"!"or"")
    end
    return table.concat(out,";")
end
local function parseList(body)
    local out,n={},0
    if body==""then return out end
    for item in(body..";"):gmatch("([^;]*);")do
        local rid,t,r,closed=item:match("^(%x%x%x%x%x%x%x%x%-%d+%-%d+):(%d+)%.(%d+)(!?)$")
        t,r=whole(t,0,100000),whole(r,0,1000000)
        if not rid or#rid>40 or not t or not r or out[rid]or n>=N.INDEX_ENTRIES then return nil end
        out[rid]={term=t,rev=r,closed=closed=="!"};n=n+1
    end
    return out
end
local function sendIndex()
    local body=indexBody();local sum=GV.Sum(body)
    if enqueue("I",inParts("1I|"..sum.."|",body),"OFFICER",nil,4)then N.heard["I:"..sum]=A.Clock()end
end
want=function(rid,was,wanted,target)
    local w=N.wants[rid]
    if w then
        if was:find("b",1,true)then w.b=true end
        if was:find("s",1,true)then w.s=true;w.order=math.max(w.order,wanted)end
        return
    end
    if count(N.wants)>=N.WANTS_MAX then return end
    N.wants[rid]={b=was:find("b",1,true)~=nil,s=was:find("s",1,true)~=nil,order=wanted,due=A.Clock()+N.Random(0.5,5),tries=0,target=target}
end
-- Answer for the others after a random wait, unless somebody else was quicker.
offer=function(rid,withStatic)
    later("O:"..rid,N.Random(N.OFFER_MIN,N.OFFER_MAX),function(t0)
        local c=context();local R=GV.Get(rid)
        if not c.officer or not R or not R.hasStatic or R.term==0 then return end
        local texts,sum=stateTexts(R)
        if not texts or heardSince("S:"..rid..":"..sum,t0)then return end
        if withStatic and not heardSince("B:"..rid,t0)then enqueue("BO:"..rid,staticTexts(R),"OFFICER",nil,3)end
        enqueue("SO:"..rid,texts,"OFFICER",nil,3);N.heard["S:"..rid..":"..sum]=c.clock
    end)
end
local function considerList(remote)
    local mine=localMap();local offers=0
    for rid,e in pairs(remote)do
        local l=mine[rid];local eo=order(e)
        if not l then
            if not e.closed then want(rid,"sb",eo)end
        else
            local lo=order(l)
            if e.closed and not l.closed then
                want(rid,l.hasStatic and"s"or"sb",eo)
                -- nobody answers (all marks): the own copy becomes a mark, too
                local w=N.wants[rid];if w and eo>=lo then w.close={term=e.term,rev=e.rev}end
            elseif l.closed and not e.closed then if l.hasStatic and offers<N.OFFERS_MAX then offers=offers+1;offer(rid,false)end
            elseif l.closed then -- both finished: nothing to do
            elseif eo>lo then want(rid,l.hasStatic and"s"or"sb",eo)
            elseif lo>eo then if l.hasStatic and offers<N.OFFERS_MAX then offers=offers+1;offer(rid,false)end
            elseif not l.hasStatic then want(rid,"b",eo)end
        end
    end
    for rid,l in pairs(mine)do
        if not remote[rid]and l.hasStatic and offers<N.OFFERS_MAX then offers=offers+1;offer(rid,true)end
    end
end
HANDLERS.L=function(c,id,_,channel,body)
    if channel~="OFFICER"or body~=""or not c.officer or not officerOf(id)then return false end
    later("IL",N.Random(N.LIST_REPLY_MIN,N.LIST_REPLY_MAX),function(t0)
        local sum=GV.Sum(indexBody())
        if not heardSince("I:"..sum,t0)then sendIndex()end
    end)
    return true
end
HANDLERS.I=function(c,id,_,channel,body)
    if channel~="OFFICER"or not c.officer or not officerOf(id)then return false end
    local sum,rest=body:match("^(%x+)|(.*)$");if not sumOK(sum)then return false end
    local text,fine=gather(c,id,"I","-",sum,rest);if not text then return fine end
    if GV.Sum(text)~=sum then return false end
    local list=parseList(text);if not list then return false end
    N.heard["I:"..sum]=c.clock
    considerList(list)
    return true
end
HANDLERS.F=function(c,id,_,channel,body)
    local rid,what=body:match("^([%x%-%d]+)|(s?b?)$")
    if not ridOK(rid)or what==""or not c.officer then return false end
    if channel=="OFFICER"then if not officerOf(id)then return false end
    elseif channel~="WHISPER"or GV.Sum(id)~=rid:sub(1,8)then return false end
    local R=GV.Get(rid);if not R or not R.hasStatic or R.term==0 then return true end
    if channel=="WHISPER"then
        if R.req~=id then return false end
        local row=N.asked[id];if not row or c.clock-row.at>=3600 then row={at=c.clock,n=0};N.asked[id]=row end
        if row.n>=N.ASK_HOURLY then return true end
        row.n=row.n+1
        later("A:"..rid.."|"..id,N.Random(1,3),function()
            local c2=context();local R2=GV.Get(rid)
            if c2.officer and R2 then toMember(c2,R2,what:find("b",1,true)~=nil)end
        end)
        return true
    end
    later("A:"..rid.."|"..what,N.Random(N.ANSWER_MIN,N.ANSWER_MAX),function(t0)
        local c2=context();local R2=GV.Get(rid)
        if not c2.officer or not R2 or not R2.hasStatic or R2.term==0 then return end
        if what:find("b",1,true)and not heardSince("B:"..rid,t0)then enqueue("BO:"..rid,staticTexts(R2),"OFFICER",nil,3)end
        if what:find("s",1,true)then
            local texts,sum=stateTexts(R2)
            if texts and not heardSince("S:"..rid..":"..sum,t0)then enqueue("SO:"..rid,texts,"OFFICER",nil,3);N.heard["S:"..rid..":"..sum]=c2.clock end
        end
    end)
    return true
end

-- The member's list: the officer answers with newer states and says what he does not know.
local function ownList()
    local me=GV.OwnID();local mine=me and GV.Sum(me)
    local out,n={},0
    for _,e in ipairs(GV.Index())do
        if e.id:sub(1,8)==mine and(e.hasStatic or e.closed)then
            local R=GV.Get(e.id)
            if not(R and R.delivery=="pending")and n<N.INDEX_ENTRIES then n=n+1;out[n]=e.id..":"..e.term.."."..e.rev..(e.closed and"!"or"")end
        end
    end
    return table.concat(out,";")
end
HANDLERS.M=function(c,id,name,channel,body)
    if channel~="WHISPER"or not c.officer then return false end
    local p,n,rest=body:match("^(%d+)/(%d+)|(.*)$")
    p,n=whole(p,1,N.PARTS_MAX),whole(n,1,N.PARTS_MAX)
    if not p or not n or p>n then return false end
    local text,waiting=assemble("M|"..id,id,p,n,rest,c.clock)
    if not text then return waiting==true end
    local list=parseList(text);if not list then return false end
    local mineHash=GV.Sum(id)
    for rid in pairs(list)do if rid:sub(1,8)~=mineHash then return false end end
    local row=N.served[id];if not row or c.clock-row.at>=3600 then row={at=c.clock,n=0};N.served[id]=row end
    if row.n>=N.MEMBER_HOURLY then return true end
    row.n=row.n+1
    local known=localMap();local answers=0
    local function mine(R)return R.hasStatic and R.req==id and R.term>0 end
    local recs={};for _,R in ipairs(GV.List("inbox"))do if mine(R)then recs[#recs+1]=R end end
    for _,R in ipairs(GV.List("closed"))do if mine(R)then recs[#recs+1]=R end end
    for _,R in ipairs(recs)do
        local l=list[R.id]
        if answers<N.MEMBER_REPLY_MAX and(not l or order(R)>order(l)or CLOSED[R.state]and not l.closed)then
            answers=answers+1
            local R2=R
            later("T:"..R.id.."|"..id,N.Random(0.5,4),function()
                local c2=context();local R3=GV.Get(R2.id)
                if c2.officer and R3 and c2.m.online[id]then toMember(c2,R3,not l)end
            end)
        end
    end
    for rid,e in pairs(list)do
        if not known[rid]and not e.closed then reply(c,id,"U:"..rid,"1U|"..rid,2)end
    end
    return true
end
HANDLERS.U=function(c,id,_,channel,body)
    if channel~="WHISPER"or not officerOf(id)or not ridOK(body)then return false end
    local R=GV.Get(body)
    -- The officer who holds the request does not know it: it goes to him again (never to another one)
    if R and R.req==c.me and R.delivery=="delivered"and(R.term<=1 or R.coord==id)and R.target and identity(R.target)==id and not CLOSED[R.state]then
        R.delivery="pending";R.tries=0;R.lastTry=nil;N.deliv[body]=nil;GV.Touch(body,"delivery");N.watch[body]=true
    end
    return true
end
-- Handover of the coordination: offer, agreement, then the model decides.
HANDLERS.O=function(c,id,_,channel,body)
    if channel~="WHISPER"or not c.officer or not officerOf(id)then return false end
    local rid,st=body:match("^([%x%-%d]+)|(.*)$");if not ridOK(rid)then return false end
    local term,rev=parseStamp(st or"");if not term then return false end
    local R=GV.Get(rid)
    if not R or not R.hasStatic or R.coord~=id or CLOSED[R.state]or R.term~=term or R.rev~=rev or R.req==c.me then return true end
    reply(c,id,"Y:"..rid,"1Y|"..rid.."|"..stamp(R));return true
end
HANDLERS.Y=function(c,id,_,channel,body)
    if channel~="WHISPER"or not c.officer or not officerOf(id)then return false end
    local rid,st=body:match("^([%x%-%d]+)|(.*)$");if not ridOK(rid)then return false end
    local term,rev=parseStamp(st or"");if not term then return false end
    local o=N.offers[rid];local R=GV.Get(rid)
    if not o or o.id~=id or c.clock-o.at>N.OFFER_TTL or not R or R.coord~=c.me or R.term~=o.term or R.rev~=o.rev or term~=o.term or rev~=o.rev then return false end
    N.offers[rid]=nil
    local ok=GV.Apply(rid,"g",c.me,c.name,{id=id,name=c.m.names[id]},A.Now())
    if ok then local R2=GV.Get(rid);if R2 then announce(c,R2)end end
    return ok
end

-- For GuildVaultBankShare.lua: the handler table and the helpers it needs.
N.Handlers=HANDLERS
N.Internal={Later=later,HeardSince=heardSince,Enqueue=enqueue,Remove=removeSet,InParts=inParts,Gather=gather,Context=context,OfficerOf=officerOf,
    Esc=esc,Unesc=unesc,Whole=whole}

function N.OnAddon(prefix,text,channel,sender)
    if not A.Safe(prefix)or prefix~=N.PREFIX or not A.Safe(text,channel,sender)or type(text)~="string"or type(channel)~="string"or type(sender)~="string"or#text>N.MESSAGE_BYTES then return false end
    if not Z.db or Z.offlineOnly then return false end
    local c=context();if not c.ready then return false end
    local id,name=L.Identity(sender);if not id or not name or id==c.me then return false end
    local kind,body=text:match("^1(%u)|(.*)$")
    if not kind then if not text:match("^%d%u|")then N.stats.rejected=N.stats.rejected+1 end;return false end
    local handler=HANDLERS[kind];if not handler then return false end
    -- Only members of the own guild are heard; a blocked player is heard only when he asks (he is told "busy" then).
    if not c.m.ids[id]or not senderAllowed(id,c.clock)or kind~="N"and blocked(sender)then N.stats.rejected=N.stats.rejected+1;return false end
    local ok=handler(c,id,c.m.names[id]or name,channel,body)
    if ok then N.stats.received=N.stats.received+1 else N.stats.rejected=N.stats.rejected+1 end
    return ok==true
end

-- Work from the stored data ---------------------------------------------------------------------------------------------------------------
-- A request of this character that no officer holds yet: choose the officer once, then repeat to him only.
local function workDelivery(c,R)
    local m=c.m;local tid=R.target and identity(R.target)
    if tid then
        -- the chosen officer must be a sure officer; when he surely is none any more another one may be chosen (nil: wait)
        local st=officerState(tid)
        if st==false then
            removeSet("N:"..R.id)
            local row=N.refused[R.id]or{};N.refused[R.id]=row;row[tid]=c.clock
            R.target=nil;N.deliv[R.id]=nil;GV.Touch(R.id,"delivery");tid=nil
        elseif st~=true then return end
    end
    if not R.target then
        local skip={}
        for id,at in pairs(N.refused[R.id]or{})do if c.clock-at<N.REFUSE_KEEP then skip[id]=true end end
        local chosen=pick(officers(c,skip))
        if not chosen then
            if c.clock>=N.askAt then N.askAt=c.clock+N.ASK_GAP;enqueue("Q",{"1Q|"},"GUILD",nil,4)end
            return
        end
        R.target=m.names[chosen];tid=chosen
    end
    if not tid or not m.online[tid]or(N.deliv[R.id]or 0)>c.clock then return end
    local now=A.Now()
    if(R.tries or 0)>0 and R.lastTry and now-R.lastTry<N.DELIVER_GAP then return end
    local text=GV.Encode.Static(R);if not text then return end
    local sum=GV.Sum(text)
    if enqueue("N:"..R.id,inParts("1N|"..R.id.."|"..sum.."|",text),"WHISPER",m.names[tid],1,{deliver=R.id})then N.deliv[R.id]=c.clock+N.DELIVER_GAP end
end
-- An own click that waits for the coordinator: the command is repeated, a shipment never expires.
local function workOp(c,R)
    local p=R.pendingOp;local now=A.Now()
    if p.op~="s"and now-p.at>N.OP_TTL then
        R.pendingOp=nil;N.cmd[R.id]=nil;N.errors[R.id]={op=p.op,code="timeout",at=now};GV.Touch(R.id,"state");return
    end
    -- A confirmed shipment the closed request does not hold: never dropped, shown as a diverging state
    if p.op=="s"and CLOSED[R.state]then if not R.conflict then R.conflict=true;GV.Touch(R.id,"state")end;return end
    local cm=N.cmd[R.id]
    if not cm or cm.p~=p then cm={p=p,due=0,gap=N.CMD_GAP};N.cmd[R.id]=cm end
    if c.clock<cm.due then return end
    local coord=R.coord or(R.term==0 and R.target and identity(R.target))or nil
    if not coord then return end
    if coord==c.me then
        -- became the coordinator in the meantime: the model decides
        local args={};for k,v in pairs(p.args or{})do args[k]=v end
        args.expect=p.op~="s"and p.base or nil
        local ok,code=GV.Apply(R.id,p.op,c.me,c.name,args,now)
        if not ok then
            N.errors[R.id]={op=p.op,code=code,at=now}
            if p.op=="s"then R.conflict=true;cm.gap=math.min(N.CMD_GAP_MAX,cm.gap*2);cm.due=c.clock+cm.gap else R.pendingOp=nil end
            GV.Touch(R.id,"state")
        end
        return
    end
    local name=c.m.names[coord]
    if not name or not c.m.online[coord]then return end
    local st=(p.op=="s"or p.op=="z")and{term=R.term,rev=R.rev}or p.base
    local head="1C|"..R.id.."|"..st.term.."."..st.rev.."|"..p.op.."|"
    local texts=inParts(head,encArgs(p.op,p.args))
    if texts and enqueue("C:"..R.id,texts,p.op=="z"and"WHISPER"or"OFFICER",p.op=="z"and name or nil,1)then cm.due=c.clock+cm.gap end
end
local function workWatch(c)
    for _,rid in ipairs(sortedKeys(N.watch))do
        local R=GV.Get(rid)
        if not R or not R.hasStatic then N.watch[rid]=nil
        else
            local keep=false
            if R.pendingOp then keep=true;workOp(c,R)end
            if R.delivery=="pending"and R.req==c.me then keep=true;workDelivery(c,R)end
            if not keep then N.watch[rid]=nil;N.cmd[rid]=nil end
        end
    end
end
-- Questions for missing states and fixed parts: at most a few at once.
local function workWants(c)
    local keys=sortedKeys(N.wants)
    local active=0
    for _,rid in ipairs(keys)do
        local w=N.wants[rid];local R=GV.Get(rid)
        local have=R and(not w.b or R.hasStatic)and(not w.s or order(R)>=w.order or CLOSED[R.state])
        local spent=w.tries>=N.WANT_TRIES and c.clock>=w.due
        if have or spent then
            if spent and not have and w.close then GV.Close(rid,w.close.term,w.close.rev,A.Now())end
            N.wants[rid]=nil
        elseif w.tries>0 and c.clock<w.due then active=active+1
        elseif c.clock>=w.due and active<N.WANT_ACTIVE then
            local what=(w.s and"s"or"")..(w.b and"b"or"")
            local text="1F|"..rid.."|"..what
            local sent
            if c.officer then sent=enqueue("F:"..rid,{text},"OFFICER",nil,2)
            else
                local o=pick(officers(c));sent=o and enqueue("F:"..rid,{text},"WHISPER",c.m.names[o],2)
            end
            if sent then w.tries=w.tries+1;w.due=c.clock+N.WANT_GAP;active=active+1 end
        end
    end
end
-- The own list to an officer (members only), or a question for officers when none is known.
local function workMember(c)
    if c.officer then return end
    if not N.memberAt then N.memberAt=c.clock+N.Random(N.MEMBER_MIN,N.MEMBER_MAX)end
    if c.clock<N.memberAt then return end
    local mineList=GV.List("mine");if#mineList==0 then return end
    local list=officers(c);local prefer={}
    for _,R in ipairs(mineList)do
        if R.coord and not CLOSED[R.state]then for _,id in ipairs(list)do if id==R.coord then prefer[#prefer+1]=id end end end
    end
    local chosen=pick(#prefer>0 and prefer or list)
    if not chosen then
        if c.clock>=N.askAt then N.askAt=c.clock+N.ASK_GAP;enqueue("Q",{"1Q|"},"GUILD",nil,4)end
        return
    end
    local texts=inParts("1M|",ownList())
    if texts and enqueue("M",texts,"WHISPER",c.m.names[chosen],4)then N.memberAt=c.clock+N.MEMBER_GAP end
end
-- Own records without a fixed part: ask for it.
local function scanPlaceholders(c)
    for _,e in ipairs(GV.Index())do
        if not e.hasStatic and not e.closed then want(e.id,"sb",e.term*10000000+e.rev)end
    end
end
-- A requester who comes online: whoever holds a state he was not told yet tells him.
local function transitions(c)
    local m=c.m;local prev=N.prevOnline
    N.rosterRev=m.rev;N.prevOnline=m.online
    if not prev or not c.officer then return end
    local came
    for id,on in pairs(m.online)do if on and prev[id]==false and id~=c.me then came=came or{};came[id]=true end end
    if not came then return end
    local recs={};for _,R in ipairs(GV.List("inbox"))do recs[#recs+1]=R end;for _,R in ipairs(GV.List("closed"))do recs[#recs+1]=R end
    for _,R in ipairs(recs)do
        if came[R.req]and R.term>0 then
            local mineCoord=R.coord==c.me
            if mineCoord or not(R.coord and m.online[R.coord])then
                local rid,req=R.id,R.req
                later("T:"..rid.."|"..req,mineCoord and N.Random(N.TELL_NEAR_MIN,N.TELL_NEAR_MAX)or N.Random(N.TELL_FAR_MIN,N.TELL_FAR_MAX),function()
                    local c2=context();local R2=GV.Get(rid)
                    if not c2.officer or not R2 or not R2.hasStatic or R2.term==0 or not c2.m.online[req]then return end
                    local texts,sum=stateTexts(R2)
                    local t=N.told[rid.."|"..req]
                    if texts and not(t and t.sum==sum)then toMember(c2,R2,false)end
                end)
            end
        end
    end
end
local function purge(c)
    local clock=c.clock
    for id,row in pairs(N.senders)do if clock-row.at>N.SENDER_WINDOW then N.senders[id]=nil end end
    for key,asm in pairs(N.assembly)do if clock-asm.at>N.ASSEMBLY_TTL then N.assembly[key]=nil end end
    for key,at in pairs(N.heard)do if clock-at>3600 then N.heard[key]=nil end end
    for rid,k in pairs(N.cache)do if clock-k.at>N.CACHE_TTL then N.cache[rid]=nil end end
    for rid,o in pairs(N.offers)do if clock-o.at>N.OFFER_TTL then N.offers[rid]=nil end end
    for _,t in ipairs({N.served,N.replied,N.accepted,N.asked})do for id,row in pairs(t)do if clock-row.at>=3600 then t[id]=nil end end end
    for rid,row in pairs(N.refused)do
        for id,at in pairs(row)do if clock-at>=N.REFUSE_KEEP then row[id]=nil end end
        if next(row)==nil then N.refused[rid]=nil end
    end
    for key,at in pairs(N.told)do if type(at)=="table"and clock-at.at>86400 then N.told[key]=nil end end
    local now=A.Now()
    for rid,e in pairs(N.errors)do if now-e.at>600 then N.errors[rid]=nil end end
end
local function scan()
    for _,e in ipairs(GV.Index())do N.watch[e.id]=true end
end

function N.Tick()
    if not Z.db or Z.offlineOnly or inCombat()then return false end
    local c=context();if not c.ready then return false end
    local clock=c.clock
    if N.guildKey~=c.key then local first=N.guildKey==nil;if not first then N.Reset()end;N.guildKey=c.key end
    if not N.Register()then return false end
    if not N.joined then N.joined=clock end
    if not N.scanned then N.scanned=true;scan()end
    -- an officer announces himself and asks the others for their lists once after the login
    if c.officer and not N.officerAt then
        N.officerAt=clock
        later("H",N.Random(N.HELLO_MIN,N.HELLO_MAX),function()enqueue("H",{"1H|"},"GUILD",nil,4)end)
        later("sync",N.Random(N.SYNC_MIN,N.SYNC_MAX),function()
            enqueue("L",{"1L|"},"OFFICER",nil,4);sendIndex();N.nextIndex=A.Clock()+N.Random(N.INDEX_MIN,N.INDEX_MAX)
        end)
    end
    if not c.officer then N.officerAt=nil end
    runJobs(clock)
    if N.Share then A.Guard("GuildVaultNet: bank share",N.Share.Tick,c)end
    if N.rosterRev~=c.m.rev then transitions(c)end
    for _,rid in ipairs(sortedKeys(N.dirty))do
        local R=GV.Get(rid)
        if R and c.officer and R.coord==c.me then announce(c,R)else N.dirty[rid]=nil end
    end
    if clock>=N.nextWork then
        N.nextWork=clock+2
        workWatch(c);workWants(c);workMember(c)
        if c.officer and N.nextIndex and clock>=N.nextIndex then N.nextIndex=clock+N.Random(N.INDEX_MIN,N.INDEX_MAX);sendIndex()end
        if clock>=N.nextScan then N.nextScan=clock+N.SCAN_GAP;scanPlaceholders(c)end
        if clock>=N.nextPurge then N.nextPurge=clock+60;purge(c)end
    end
    if clock<N.nextSend or not transportReady()then return false end
    local sent,w=N.sentTimes,0
    for i=1,#sent do if clock-sent[i]<3600 then w=w+1;sent[w]=sent[i]end end
    for i=#sent,w+1,-1 do sent[i]=nil end
    if w>=N.HOURLY_MAX then return false end
    local q=N.queue
    for prio=1,N.PRIO_MAX do
        -- the stock of the guild bank leaves the last BANK_RESERVE messages of the hour to the requests
        if prio==N.PRIO_MAX and w>=N.HOURLY_MAX-N.BANK_RESERVE then break end
        local index=1
        while q[index]do
            local item=q[index]
            if item.prio~=prio or item.due>clock then index=index+1
            elseif clock>item.exp then removeSet(item.set);index=1
            else
                local verdict=allowed(c,item)
                if verdict=="drop"then removeSet(item.set);index=1
                elseif verdict=="hold"then index=index+1
                else
                    local ok,offline=send(item,clock)
                    if ok then table.remove(q,index);finished(item);return true end
                    if offline then removeSet(item.set);return false end
                    item.tries=item.tries+1
                    if item.tries>=N.SEND_TRIES then removeSet(item.set)else item.due=clock+N.RETRY_GAP end
                    return false
                end
            end
        end
    end
    return false
end

-- For the interface ---------------------------------------------------------------------------------------------------------------------
-- Number of online officers who announced themselves lately (the own character not counted).
function N.OfficerOnline()
    local c=context();if not c.ready then return 0 end
    local n=0
    for id,at in pairs(N.hello)do if c.clock-at<=N.HELLO_TTL and c.m.online[id]and officerOf(id)then n=n+1 end end
    return n
end
-- Whether a player is online by the guild list (false: offline or unknown).
function N.Reachable(id)
    local m=members();return m~=nil and type(id)=="string"and m.online[id]==true
end
-- The last refusal of an own command: {op=, code=, at=} or nil (kept for 10 minutes).
function N.LastError(rid)return N.errors[rid]end
-- The coordinator offers the coordination of a request to an online officer; only his agreement (1Y) hands it over.
function N.Handover(rid,id)
    local c=context();local R=GV.Get(rid)
    if not c.officer or not R or not R.hasStatic or R.coord~=c.me or R.term==0 or CLOSED[R.state]then return false,"right"end
    if type(id)~="string"or id==c.me or not officerOf(id)then return false,"right"end
    if not c.m.online[id]or not c.m.names[id]then return false,"state"end
    N.offers[rid]={id=id,term=R.term,rev=R.rev,at=c.clock}
    enqueue("O:"..rid,{"1O|"..rid.."|"..stamp(R)},"WHISPER",c.m.names[id],1)
    return true
end
function N.Initialize()
    if N.listener then GV.RemoveOnChange(N.listener)end
    N.Reset()
    N.listener=GV.OnChange(function(rid,kind)
        if not rid then return end
        if kind=="removed"then N.watch[rid],N.dirty[rid],N.cmd[rid]=nil,nil,nil;return end
        N.watch[rid]=true
        if kind=="created"or kind=="state"then N.dirty[rid]=true end
    end)
end

if type(CreateFrame)=="function"then
    local frame=CreateFrame("Frame");N.frame=frame
    pcall(frame.RegisterEvent,frame,"CHAT_MSG_ADDON")
    frame:SetScript("OnEvent",function(_,_,...)
        if not Z.db then return end
        local prefix=...
        if A.Safe(prefix)and prefix==N.PREFIX then A.Guard("GuildVaultNet: OnAddon",N.OnAddon,...)end
    end)
    local acc=0
    frame:SetScript("OnUpdate",function(_,dt)
        if type(dt)~="number"or not Z.db then return end
        acc=acc+dt
        if acc>=1 then acc=0;A.Guard("GuildVaultNet: Tick",N.Tick)end
    end)
end
return N

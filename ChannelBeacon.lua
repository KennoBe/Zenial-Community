-- Hidden channel (HIDDEN-CHANNEL-DESIGN.md): a temporary chat channel to find ZENIAL players outside the lounge.
-- Slot rule: the channel never sits on a slot of a game channel. Free slots below CB.MinSlot() are filled with
-- short-lived filler channels first, so the channel gets the first slot above; then the fillers are left again.
-- Only CB.NAME and the own fillers are ever joined or left. No timer of its own: CB.Tick runs in the 1 s step.
local Z,L,A=ZenialCommunity,ZenialCommunity.Logic,ZenialCommunity.Adapter
local CB={NAME="ZenialLink",PREFIX="ZENIALCH1",PROTO=1,JOIN_DELAY=45,MIN_SLOT_FLOOR=5,MAX_CHANNELS=10,STEP_TIMEOUT=10,
    RETRY_GAP=120,MAX_ATTEMPTS=3,RECHECK=30,SEND_GAP=5,QUEUE_MAX=8,FAIL_LIMIT=3,FAIL_PAUSE=300,HELLO_FIRST=10,
    HELLO_INTERVAL=600,HELLO_JITTER=60,ANSWER_MIN=1,ANSWER_MAX=20,ANSWER_ENOUGH=4,WANT_PEERS=4,IN_PER_SENDER=6,
    IN_TOTAL=60,IN_WINDOW=60,SENDERS_MAX=256,HEARD_WINDOW=600,ANSWER_DIV=2,ANSWER_CAP=600,RATE_MINUTES=10}
Z.ChannelBeacon=CB

function CB.Initialize()
    CB.state="wait";CB.attempts=0;CB.fillers={};CB.queue={};CB.senders={};CB.enteredAt=A.Clock();CB.nextCheck=0
    CB.nextTry=nil;CB.stepAt=nil;CB.slot=nil;CB.joinedAt=nil
    CB.senderCount=0;CB.inTimes={};CB.stats={dropped=0,sent=0,failed=0,received=0}
    CB.hellos={};CB.helloAt=nil;CB.answerAt=nil;CB.answersHeard=0;CB.nextSend=0;CB.failCount=0;CB.pauseUntil=0;CB.lastRx=nil;CB.lastTx=nil
end
CB.Initialize()
function CB.OnEnteringWorld()CB.enteredAt=A.Clock()end
function CB.State()return CB.state end
-- Detection is always on, except without a readable own character.
function CB.Wanted()return Z.db~=nil and not Z.offlineOnly end
-- Fixed at 5. EnumerateServerChannels lists every possible game channel in Forever (13 seen in the game), not the
-- joined ones. After the 45 s delay the game channels hold their slots already; the fillers only close gaps below 5.
function CB.MinSlot()return CB.MIN_SLOT_FLOOR end
local function slotOf(name)
    local id=A.Call(GetChannelName,name)
    return L.Int(id,1,100)and id or nil
end
function CB.Slot()return slotOf(CB.NAME)end
-- Occupied slots from GetChannelList (id, name, disabled per channel), packed into one table for A.Call.
local function channelList()return{GetChannelList()}end
local function occupiedSlots()
    local list=A.Call(channelList);local used,count={},0
    if type(list)~="table"then return nil end
    for i=1,#list,3 do local id=list[i];if A.Safe(id)and L.Int(id,1,100)and not used[id]then used[id]=true;count=count+1 end end
    return used,count
end
local function fillerName()
    local letters={};for i=1,10 do letters[i]=string.char(96+math.random(1,26))end
    return"zf"..table.concat(letters)
end
local function leaveFillers()
    for i=#CB.fillers,1,-1 do A.Call(LeaveChannelByName,CB.fillers[i]);CB.fillers[i]=nil end
end
function CB.Leave()
    A.Call(LeaveChannelByName,CB.NAME);leaveFillers();CB.slot=nil
end
local function attemptFailed(leave)
    if leave~=false then CB.Leave()else leaveFillers();CB.slot=nil end
    CB.attempts=CB.attempts+1;CB.stepAt=nil
    if CB.attempts>=CB.MAX_ATTEMPTS then CB.state="failed"else CB.state="wait";CB.nextTry=A.Clock()+CB.RETRY_GAP end
end
local function hideEverywhere()
    local windows=NUM_CHAT_WINDOWS;windows=A.Safe(windows)and L.Int(windows,1,20)and windows or 10
    for i=1,windows do local frame=_G["ChatFrame"..i];if frame then A.Call(ChatFrame_RemoveChannel,frame,CB.NAME)end end
end
local function startJoin(clock)
    A.Call(JoinTemporaryChannel,CB.NAME);CB.state="join";CB.stepAt=clock
end
-- Waiting: late, in the open world, out of combat and only with room for every step.
local function tryStart(clock)
    if not CB.Wanted()or clock-(CB.enteredAt or 0)<CB.JOIN_DELAY or clock<(CB.nextTry or 0)then return end
    if not A.OpenWorld()or A.Call(InCombatLockdown)==true then return end
    local used,count=occupiedSlots();if not used then return end
    local free={};for slot=1,CB.MinSlot()-1 do if not used[slot]then free[#free+1]=slot end end
    if count+#free+1>CB.MAX_CHANNELS then CB.nextTry=clock+CB.RECHECK;return end
    if#free==0 then return startJoin(clock)end
    for i=1,#free do local name=fillerName();CB.fillers[i]=name;A.Call(JoinTemporaryChannel,name)end
    CB.state="fill";CB.stepAt=clock
end
-- ===== Greeting and sending =====
local function mesh()local LN=Z.LocalNetwork;return LN and LN.MeshActive and LN.MeshActive()or false end
-- Wanted connections: outside the mesh and with fewer than WANT_PEERS direct connections.
function CB.NeedPeers()
    local LN=Z.LocalNetwork
    if not LN or mesh()or type(LN.DirectCount)~="function"then return false end
    return LN.DirectCount()<CB.WANT_PEERS
end
-- H: protocol, flags (1 in the mesh, 2 looking for connections).
local function helloWire()return Z.Network3.Pack({"H",CB.PROTO,(mesh()and 1 or 0)+(CB.NeedPeers()and 2 or 0)})end
function CB.Send(text)
    if CB.state~="joined"or type(text)~="string"or#text==0 or#text>240 then return false end
    local q=CB.queue;q[#q+1]=text
    while#q>CB.QUEUE_MAX do table.remove(q,1)end
    return true
end
local function sendOK(result)
    local e=Enum and Enum.SendAddonMessageResult
    return result==true or e~=nil and result==e.Success
end
-- One message per SEND_GAP over the remembered slot; idle (nothing waiting, no greeting due) without any API call.
local function sendStep(clock)
    if CB.answerAt and clock>=CB.answerAt then
        -- Answer to a newcomer only while fewer than ANSWER_ENOUGH others have answered; the greeting cycle restarts.
        if CB.answersHeard<CB.ANSWER_ENOUGH then CB.helloAt=clock end
        CB.answerAt=nil
    end
    local helloDue=CB.helloAt~=nil and clock>=CB.helloAt
    if#CB.queue==0 and not helloDue then return end
    if clock<CB.pauseUntil or clock<CB.nextSend or not CB.slot then return end
    if A.Call(C_ChatInfo and C_ChatInfo.InChatMessagingLockdown)==true then return end
    local text=helloDue and helloWire()or CB.queue[1]
    CB.nextSend=clock+CB.SEND_GAP
    if sendOK(A.Call(C_ChatInfo and C_ChatInfo.SendAddonMessage,CB.PREFIX,text,"CHANNEL",CB.slot))then
        CB.failCount=0;CB.lastTx=A.Now();CB.stats.sent=CB.stats.sent+1
        if helloDue then CB.helloAt=clock+CB.HELLO_INTERVAL+math.random(0,CB.HELLO_JITTER)else table.remove(CB.queue,1)end
        return
    end
    CB.failCount=CB.failCount+1;CB.stats.failed=CB.stats.failed+1
    if CB.failCount>=CB.FAIL_LIMIT then
        CB.failCount=0;CB.pauseUntil=clock+CB.FAIL_PAUSE
        for i=#CB.queue,1,-1 do CB.queue[i]=nil end
    end
end

-- ===== Receiving =====
-- Sliding window: the times of the last messages, older than IN_WINDOW seconds dropped.
local function recent(list,clock)
    local w=0
    for i=1,#list do if clock-list[i]<CB.IN_WINDOW then w=w+1;list[w]=list[i]end end
    for i=#list,w+1,-1 do list[i]=nil end
    return w
end
-- The sender's record; a new sender pushes out the one heard longest ago when the list is full.
local function senderRow(id,clock)
    local row=CB.senders[id]
    if row then return row end
    if CB.senderCount>=CB.SENDERS_MAX then
        local oldest;for k,r in pairs(CB.senders)do if not oldest or r.last<CB.senders[oldest].last then oldest=k end end
        CB.senders[oldest]=nil;CB.senderCount=CB.senderCount-1
    end
    row={times={},last=clock};CB.senders[id]=row;CB.senderCount=CB.senderCount+1
    return row
end
-- Estimate of the players in the channel without walking any list: every player greets about every
-- HELLO_INTERVAL+HELLO_JITTER/2 seconds, so the greetings heard per second times that interval is the head count.
-- Per-minute counters in a ring of 11, counted before the receive limits (those drop part of the traffic in a big channel).
-- Never below the senders known; unreliable in the first minute (then only the senders count).
local function noteHello(clock)
    local m=math.floor(clock/60);local e=CB.hellos[m%11+1]
    if not e or e.m~=m then e={m=m,c=0};CB.hellos[m%11+1]=e end
    e.c=e.c+1
end
function CB.Players()
    local clock=A.Clock();local m=math.floor(clock/60);local total=0
    for _,e in pairs(CB.hellos)do if e.m>=m-CB.RATE_MINUTES then total=total+e.c end end
    local secs=math.min(CB.RATE_MINUTES*60+clock%60,clock-(CB.joinedAt or clock))
    local rate=secs>=60 and total/secs*(CB.HELLO_INTERVAL+CB.HELLO_JITTER/2)or 0
    return math.max(CB.senderCount,math.floor(rate))
end
-- Upper end of the answer delay: ANSWER_MAX seconds, in a big channel half the players (at most ANSWER_CAP),
-- so that about the same few answer in the first seconds whatever the head count.
function CB.AnswerMax()return math.min(CB.ANSWER_CAP,math.max(CB.ANSWER_MAX,math.floor(CB.Players()/CB.ANSWER_DIV)))end
local function onHello(sender,f)
    if#f~=3 or f[2]~=tostring(CB.PROTO)or not f[3]:match("^[0-3]$")then return false end
    local flags=tonumber(f[3])
    if CB.NeedPeers()and Z.LocalNetwork and Z.LocalNetwork.Candidate then Z.LocalNetwork.Candidate(sender,flags%2==1 and"channel_mesh"or"channel")end
    if flags>=2 then
        if not CB.answerAt then CB.answerAt=A.Clock()+math.random(CB.ANSWER_MIN,CB.AnswerMax());CB.answersHeard=0 end
    elseif CB.answerAt then CB.answersHeard=CB.answersHeard+1 end
    return true
end
-- Realm ticker records (TE event, TG congratulation): the same wire as in the mesh. The server-reported sender is the
-- origin; RealmTicker.Receive decides like for the mesh, and a record that came both ways shows once.
function CB.Publish(kind,wire)
    if(kind~="TE"and kind~="TG")or type(wire)~="string"then return false end
    return CB.Send(Z.Network3.Pack({kind,wire}))
end
local function onTicker(sender,kind,wire)
    local K=Z.RealmTicker;local e=K and K.Decode(kind,wire)
    if not e then return false end
    return K.Receive(sender,kind,wire,{origin=sender,session=e.session,at=e.at,channel=true})and true or false
end
-- CHAT_MSG_ADDON with the channel prefix. Foreign or invalid lines are dropped before anything is parsed; then the
-- limits per sender and in total. The sender is the name the server reports, never a name inside the message.
function CB.OnAddon(prefix,text,distribution,sender,_,_,localID,name)
    if not A.Safe(prefix,text,distribution,sender,localID,name)then return false end
    if prefix~=CB.PREFIX or distribution~="CHANNEL"or CB.state~="joined"then return false end
    if not(type(name)=="string"and name:lower()==CB.NAME:lower())and localID~=CB.slot then return false end
    if type(text)~="string"or#text>240 then return false end
    local id,target=L.Identity(sender)
    if not id or not target:find(" ",1,true)or id==L.Identity(Z.me and Z.me.target)then return false end
    local key=Z.me and L.ScopeKey(target,Z.me.realm,Z.me.faction)
    if key and Z.db and Z.db.blocked[key]then return false end
    local clock=A.Clock()
    if text:find("^H\t")then noteHello(clock)end
    if recent(CB.inTimes,clock)>=CB.IN_TOTAL then CB.stats.dropped=CB.stats.dropped+1;return false end
    local row=senderRow(id,clock);row.last=clock
    if recent(row.times,clock)>=CB.IN_PER_SENDER then CB.stats.dropped=CB.stats.dropped+1;return false end
    row.times[#row.times+1]=clock;CB.inTimes[#CB.inTimes+1]=clock
    CB.lastRx=A.Now();CB.stats.received=CB.stats.received+1
    local f=Z.Network3.Unpack(text);if not f then return false end
    if f[1]=="H"then return onHello(target,f)end
    if(f[1]=="TE"or f[1]=="TG")and#f==2 then return onTicker(target,f[1],f[2])end
    return false
end
-- For the connection overview: state, slot, players heard within HEARD_WINDOW seconds, last receive and send.
function CB.Status()
    local clock,heard=A.Clock(),0
    for _,row in pairs(CB.senders)do if clock-row.last<=CB.HEARD_WINDOW then heard=heard+1 end end
    return{state=CB.state,slot=CB.slot,heard=heard,rx=CB.lastRx,tx=CB.lastTx}
end

function CB.Tick()
    if CB.state=="failed"then return end
    local clock=A.Clock()
    if CB.state=="joined"or CB.state=="off"then
        if CB.state=="joined"then sendStep(clock)end
        if clock<CB.nextCheck then return end
        CB.nextCheck=clock+CB.RECHECK
        if CB.state=="off"then if CB.Wanted()then CB.state="wait"end;return end
        if not CB.Wanted()then CB.Leave();CB.state="off";return end
        CB.slot=CB.Slot();if not CB.slot then attemptFailed(false)end
        return
    end
    if CB.state=="wait"then return tryStart(clock)end
    if CB.state=="fill"then
        local ready=true;for _,name in ipairs(CB.fillers)do if not slotOf(name)then ready=false;break end end
        if ready then return startJoin(clock)end
        if clock-CB.stepAt>=CB.STEP_TIMEOUT then attemptFailed()end
        return
    end
    if CB.state=="join"then
        local slot=CB.Slot()
        if slot then
            leaveFillers()
            if slot<CB.MinSlot()then return attemptFailed()end
            hideEverywhere();CB.state="joined";CB.joinedAt=clock;CB.slot=slot;CB.nextCheck=clock+CB.RECHECK
            if not CB.prefixRegistered then CB.prefixRegistered=true;A.Call(C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix,CB.PREFIX)end
            CB.helloAt=clock+CB.HELLO_FIRST
        elseif clock-CB.stepAt>=CB.STEP_TIMEOUT then attemptFailed()end
    end
end

-- Hidden channel (HIDDEN-CHANNEL-DESIGN.md): a temporary chat channel to find ZENIAL players outside the lounge.
-- Slot rule: the channel never sits on a slot of a game channel. Free slots below CB.MinSlot() are filled with
-- short-lived filler channels first, so the channel gets the first slot above; then the fillers are left again.
-- Only CB.NAME and the own fillers are ever joined or left. No timer of its own: CB.Tick runs in the 1 s step.
local Z,L,A=ZenialCommunity,ZenialCommunity.Logic,ZenialCommunity.Adapter
local CB={NAME="ZenialLink",PREFIX="ZENIALCH1",PROTO=1,JOIN_DELAY=45,MIN_SLOT_FLOOR=5,MAX_CHANNELS=10,STEP_TIMEOUT=10,
    RETRY_GAP=120,MAX_ATTEMPTS=3,RECHECK=30,SEND_GAP=5,QUEUE_MAX=8,FAIL_LIMIT=3,FAIL_PAUSE=300,HELLO_FIRST=10,
    HELLO_INTERVAL=600,HELLO_JITTER=60,ANSWER_MIN=1,ANSWER_MAX=20,ANSWER_ENOUGH=4,WANT_PEERS=4,IN_PER_SENDER=6,
    IN_TOTAL=60,IN_WINDOW=60,SENDERS_MAX=256,HEARD_WINDOW=600}
Z.ChannelBeacon=CB

function CB.Initialize()
    CB.state="wait";CB.attempts=0;CB.fillers={};CB.queue={};CB.senders={};CB.enteredAt=A.Clock();CB.nextCheck=0
    CB.nextTry=nil;CB.stepAt=nil;CB.slot=nil;CB.joinedAt=nil
end
CB.Initialize()
function CB.OnEnteringWorld()CB.enteredAt=A.Clock()end
function CB.State()return CB.state end
-- Follows the existing switch "detect ZENIAL players automatically"; no switch of its own.
function CB.Wanted()
    local XF=Z.CrossFaction
    return Z.db and Z.db.consent and XF and XF.Settings().discovery==true or false
end
-- The count of game channels is read as the number of returned values (A.Call passes on only five).
local function serverChannelCount()return select("#",EnumerateServerChannels())end
function CB.MinSlot()
    local count=A.Call(serverChannelCount)
    return math.max(CB.MIN_SLOT_FLOOR,(L.Int(count,0,100)and count or 0)+1)
end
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
function CB.Tick()
    if CB.state=="failed"then return end
    local clock=A.Clock()
    if CB.state=="joined"or CB.state=="off"then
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
        elseif clock-CB.stepAt>=CB.STEP_TIMEOUT then attemptFailed()end
    end
end

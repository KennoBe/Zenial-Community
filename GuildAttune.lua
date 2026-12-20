-- Raid access of the guild: the quest chains that open Onyxia (own faction), the attunements of Molten Core, Blackwing Lair and
-- Naxxramas, and the reputation of The Watchers (Deepgrove Tomb) and the Guardians of Hyjal (Mount Hyjal Summit). The own state
-- is read from the game by quest and faction ID only and goes out as part "A" of the member status (GuildStatus.lua); the page
-- Guild > Raid access counts the guild. Nothing is sent from here. The IDs are game data (the Onyxia chain of the Horde as
-- listed by the reference addon, the Alliance chain from Classic data to be checked in the game, the faction IDs wago.tools).
--   Part "A" = tokens separated by blanks: "O<hex>" bit mask of the chain steps (bit 1 = first step), "M1" "B1" "N1" access to
--   Molten Core, Blackwing Lair, Naxxramas, "W<standing>.<percent>" and "H<standing>.<percent>" reputation. A raid or faction
--   that could not be read completely is left out; what is done stays done (saved per character).
local Z,L,A=ZenialCommunity,ZenialCommunity.Logic,ZenialCommunity.Adapter
local R={PART="A",READ_GAP=10,LOAD_WAIT=10,QUEST_DELAY=2,MAX_AGE=14*86400,MIN_LEVEL=55,MASK_MAX=65535,TEXT_MAX=120,CHAR_MAX=20,DONE_MAX=80,PCT_STEP=5}
Z.GuildAttune=R
R.rev=0
R.tokens={}
R.lastRead=-1e9
R.lastSet=nil

-- Chains ------------------------------------------------------------------------------------------------------------------------
-- step: q = quests (one of them done = step done), name = short text when the game gives no title, find = activity of the group
-- finder (the step needs a group), elite = {zone} opens a quest request, par = steps of the same name can be done in any order.
local function step(q,name,extra)
    local s={quests=type(q)=="table"and q or{q},name=name}
    for k,v in pairs(extra or{})do s[k]=v end
    return s
end
local LBRS,UBRS,BRD="Lower Blackrock Spire","Upper Blackrock Spire","Blackrock Depths"
local HORDE={
    step(4903,"Warlord's Command",{find=LBRS}),
    step(4941,"Eitrigg's Wisdom"),
    step(4974,"For The Horde!",{find=UBRS}),
    step(6566,"What the Wind Carries"),
    step(6567,"The Champion of the Horde"),
    step(6568,"The Testament of Rexxar"),
    step(6569,"Oculus Illusions",{find=UBRS}),
    step(6570,"Emberstrife"),
    step(6584,"The Test of Skulls, Chronalis",{par="skull",elite={zone="Tanaris"}}),
    step(6582,"The Test of Skulls, Scryer",{par="skull",elite={zone="Winterspring"}}),
    step(6583,"The Test of Skulls, Somnus",{par="skull",elite={zone="Swamp of Sorrows"}}),
    step(6585,"The Test of Skulls, Axtroz",{elite={zone="Wetlands"}}),
    step(6601,"Ascension"),
    step(6602,"Blood of the Black Dragon Champion",{find=UBRS}),
}
local ALLIANCE={
    step(4182),step(4183),step(4184),step(4185),step(4186),step(4223),step(4224),step(4241),step(4242),step(4264),step(4282),
    step(4322,nil,{find=BRD}),step(6402),step(6403),step(6501),step(6502,nil,{find=UBRS}),
}
-- Raids with a quest part. kind "chain": the steps depend on the faction; "access": one step, done when one of its quests is.
R.RAIDS={
    {key="O",activity="Onyxia's Lair",steps={Horde=HORDE,Alliance=ALLIANCE}},
    {key="M",activity="Molten Core",steps={step(7848,"Attunement to the Core")}},
    {key="B",activity="Blackwing Lair",steps={step(7761,"Blackhand's Command")}},
    {key="N",activity="Naxxramas",steps={step({9121,9122,9123},"Naxxramas access")}},
}
-- Reputation by faction ID only (wago.tools Faction): the name comes from the game, never parsed.
R.REPS={
    {key="W",id=2819,activity="Deepgrove Tomb",name="The Watchers"},
    {key="H",id=2765,activity="Mount Hyjal Summit",name="Guardians of Hyjal"},
}
R.REP_BY_KEY={};for _,rep in ipairs(R.REPS)do R.REP_BY_KEY[rep.key]=rep end
local RAID_BY_KEY={};for _,raid in ipairs(R.RAIDS)do RAID_BY_KEY[raid.key]=raid end

local function ownFaction()
    local f=A.Call(UnitFactionGroup,"player")
    if f~="Horde"and f~="Alliance"then f=Z.me and Z.me.faction end
    if f=="Horde"or f=="Alliance"then return f end
    return nil
end
-- The steps of a raid for the faction ("Horde"/"Alliance"); nil if there is none (an unknown faction has no chain).
function R.Steps(raid,faction)
    local s=raid.steps
    if s.Horde or s.Alliance then return faction and s[faction]or nil end
    return s
end
-- Groups the steps into positions: a position is a single step or a run of steps with the same "par" (any order).
function R.Positions(steps)
    local out={}
    for i,s in ipairs(steps)do
        local last=out[#out]
        if s.par and last and steps[last[1]].par==s.par then last[#last+1]=i else out[#out+1]={i}end
    end
    return out
end
local function bit(mask,i)return math.floor(mask/2^(i-1))%2==1 end
-- Where a member stands in a chain with this mask: {finished=true} or {open={step index,...}}. A later step done also counts
-- the earlier ones as done, a group of steps in any order is open step by step.
function R.Place(steps,mask)
    local positions=R.Positions(steps)
    local lastDone
    for p,pos in ipairs(positions)do
        for _,i in ipairs(pos)do if bit(mask,i)then lastDone=p end end
    end
    if not lastDone then return{open=positions[1]and{unpack(positions[1])}or{}}end
    local pos=positions[lastDone];local open={}
    for _,i in ipairs(pos)do if not bit(mask,i)then open[#open+1]=i end end
    if#open>0 then return{open=open}end
    local nextPos=positions[lastDone+1]
    if not nextPos then return{finished=true}end
    return{open={unpack(nextPos)}}
end

-- Reading ------------------------------------------------------------------------------------------------------------------------
local function inCombat()return A.Call(InCombatLockdown)==true end
-- Battlegrounds and arenas, and the first seconds after a loading screen: the game does not tell the truth there.
function R.Blocked()
    if inCombat()then return true end
    local clock=A.Clock()
    if R.enteredAt and clock-R.enteredAt<R.LOAD_WAIT then return true end
    if type(IsInInstance)=="function"then
        local ok,inside,kind=pcall(IsInInstance)
        if ok and A.Safe(inside,kind)and(kind=="pvp"or kind=="arena")then return true end
    end
    if type(IsActiveBattlefieldArena)=="function"then
        local ok,arena=pcall(IsActiveBattlefieldArena)
        if ok and A.Safe(arena)and arena==true then return true end
    end
    return false
end
-- true / false / nil (not readable: error, no function, secret or foreign value).
local function questDone(id)
    local fn=C_QuestLog and type(C_QuestLog.IsQuestFlaggedCompleted)=="function"and C_QuestLog.IsQuestFlaggedCompleted or IsQuestFlaggedCompleted
    if type(fn)~="function"then return nil end
    local ok,v=pcall(fn,id)
    if not ok or not A.Safe(v)or type(v)~="boolean"then return nil end
    return v
end

local function cleanDone(raw)
    local out,n={},0
    if type(raw)=="table"then
        for id,on in pairs(raw)do
            if L.Int(id,1,10000000)and on==true and n<R.DONE_MAX then out[id]=true;n=n+1 end
        end
    end
    return out
end
-- Own record (done quests of this character), cleaned when the saved data is first used.
local function store()
    if Z.offlineOnly then return nil end
    local root=ZenialCommunityDB;if type(root)~="table"or type(Z.storageKey)~="string"then return nil end
    local s=root.guildAttune
    if R.cleaned~=s or type(s)~="table"then
        local fresh={version=1,chars={}}
        if type(s)=="table"and s.version==1 and type(s.chars)=="table"then
            local n=0
            for key,c in pairs(s.chars)do
                if n<R.CHAR_MAX and type(key)=="string"and#key<=160 and type(c)=="table"then fresh.chars[key]={done=cleanDone(c.done)};n=n+1 end
            end
        end
        root.guildAttune=fresh;R.cleaned=fresh;s=fresh
    end
    local c=s.chars[Z.storageKey]
    if not c then
        c={done={}};s.chars[Z.storageKey]=c
        local n=0;for _ in pairs(s.chars)do n=n+1 end
        if n>R.CHAR_MAX then for k in pairs(s.chars)do if k~=Z.storageKey then s.chars[k]=nil;break end end end
    end
    return c
end
-- {[token]=text} of everything readable now; a raid or faction that cannot be read completely is not in it. Nil while blocked.
function R.Read()
    if R.Blocked()then return nil end
    local faction=ownFaction();local c=store()
    local done=c and c.done or{}
    local out={}
    for _,raid in ipairs(R.RAIDS)do
        local steps=R.Steps(raid,faction)
        if steps then
            local mask,complete=0,true
            for i,s in ipairs(steps)do
                local isDone,unknown=false,false
                for _,id in ipairs(s.quests)do
                    if done[id]then isDone=true
                    else
                        local v=questDone(id)
                        if v==true then isDone=true;done[id]=true
                        elseif v==nil then unknown=true end
                    end
                end
                if isDone then mask=mask+2^(i-1)elseif unknown then complete=false end
            end
            if complete then out[raid.key]=(raid.key=="O")and string.format("%x",mask)or(mask>0 and"1"or"0")end
        end
    end
    for _,rep in ipairs(R.REPS)do
        local value=R.ReadRep(rep.id)
        if value then out[rep.key]=value end
    end
    return out
end
-- "<standing>.<percent>" of a faction, nil if unknown to the character or not readable.
function R.ReadRep(id)
    local standing,low,high,value
    if type(GetFactionInfoByID)=="function"then
        local ok,name,_,s,lo,hi,v=pcall(GetFactionInfoByID,id)
        if ok and A.Safe(name,s,lo,hi,v)and name~=nil then standing,low,high,value=s,lo,hi,v end
    elseif C_Reputation and type(C_Reputation.GetFactionDataByID)=="function"then
        local ok,d=pcall(C_Reputation.GetFactionDataByID,id)
        if ok and type(d)=="table"and A.Safe(d.reaction,d.currentReactionThreshold,d.nextReactionThreshold,d.currentStanding)then
            standing,low,high,value=d.reaction,d.currentReactionThreshold,d.nextReactionThreshold,d.currentStanding
        end
    end
    if type(standing)~="number"or type(low)~="number"or type(high)~="number"or type(value)~="number"then return nil end
    if standing~=standing or standing<1 or standing>20 or standing~=math.floor(standing)then return nil end
    local pct=0
    if high>low then pct=math.max(0,math.min(100,math.floor(100*(value-low)/(high-low))))end
    pct=math.floor(pct/R.PCT_STEP)*R.PCT_STEP
    return standing.."."..pct
end
local ORDER={"O","M","B","N","W","H"}
function R.Encode(tokens)
    local out={}
    for _,key in ipairs(ORDER)do if tokens[key]then out[#out+1]=key..tokens[key]end end
    return table.concat(out," ")
end
-- {[token]=value} from the text of a part: mask (number) for the chain, 0/1 for the accesses, {standing,percent} for the
-- reputation. Unknown tokens and bad values are dropped.
function R.Parse(text)
    local out={}
    if type(text)~="string"or#text>R.TEXT_MAX then return out end
    for tok in text:gmatch("%S+")do
        local key,v=tok:match("^(%u)([%da-f%.]+)$")
        if key and out[key]==nil then
            if key=="O"then
                local m=#v<=4 and v:match("^%x+$")and tonumber(v,16);if m and m<=R.MASK_MAX then out.O=m end
            elseif key=="M"or key=="B"or key=="N"then
                if v=="0"or v=="1"then out[key]=tonumber(v)end
            elseif R.REP_BY_KEY[key]then
                local s,p=v:match("^(%d+)%.(%d+)$");s,p=tonumber(s),tonumber(p)
                if s and p and s>=1 and s<=20 and p<=100 then out[key]={s,p}end
            end
        end
    end
    return out
end
-- Reads and sets part "A" if something changed. Never while blocked. A raid that is not readable now keeps the last good value.
function R.Refresh()
    if R.Blocked()then return false end
    local GS=Z.GuildStatus;if not GS or not GS.SetOwnPart then return false end
    R.lastRead=A.Clock()
    local tokens=R.Read();if not tokens then return false end
    for key,value in pairs(tokens)do R.tokens[key]=value end
    local text=R.Encode(R.tokens)
    if R.set and text==R.lastSet then return false end
    if GS.SetOwnPart(R.PART,text~=""and text or nil)then R.lastSet=text;R.set=true;R.rev=R.rev+1;return true end
    return false
end
-- Asks for a read: at most every READ_GAP seconds unless forced, an earlier request stays.
function R.Schedule(delay,force)
    local clock=A.Clock()
    local at=force and clock+(delay or 0)or math.max(clock+(delay or 0),R.lastRead+R.READ_GAP)
    if not R.due or at<R.due then R.due=at end
end
function R.Tick()
    if not R.due or A.Clock()<R.due or R.Blocked()then return end
    R.due=nil
    R.Refresh()
end
function R.OnEvent(event)
    if not Z.db then return end
    if event=="PLAYER_ENTERING_WORLD"then
        R.enteredAt=A.Clock();R.set=nil;R.Schedule(R.LOAD_WAIT+1,true)
    elseif event=="QUEST_TURNED_IN"then R.Schedule(R.QUEST_DELAY,false)
    else R.Schedule(0,false)end
end

-- Display ------------------------------------------------------------------------------------------------------------------------
local function guildMembers()
    local S=Z.Social;local info=S and S.GuildMembers and S.GuildMembers()
    local map,list={},{}
    if info and info.loaded then for _,m in ipairs(info.members)do if m.id then map[m.id]=m;list[#list+1]=m end end end
    return map,list
end
local function byOnline(a,b)
    if a.online~=b.online then return a.online end
    return a.name<b.name
end
-- The guild as the page shows it:
--  raids  = {{raid,steps={{index,step,count,names}},finished={names},reported=n}}  (raids with a quest part, own faction)
--  reps   = {{rep,levels={{standing,count,names}},reported=n}}
--  silent = {{id,name,online,level}}  members from level MIN_LEVEL without a report
--  reported = number of members with a report; has = whether there is anything to show
-- A name entry is {id,name,online,own}. Reports older than 14 days do not count.
function R.View()
    local GS=Z.GuildStatus
    local view={raids={},reps={},silent={},reported=0,has=false}
    if not GS or not GS.All then return view end
    local map,members=guildMembers()
    local now=A.Now();local faction=ownFaction()
    local rows={}
    for _,e in ipairs(GS.All())do
        local text=type(e.at)=="number"and now-e.at<=R.MAX_AGE and e.parts and e.parts[R.PART]
        if text then
            local m=map[e.id]
            rows[#rows+1]={entry={id=e.id,name=m and m.name or e.name,online=e.own==true or(m~=nil and m.online==true),own=e.own==true},tokens=R.Parse(text)}
        end
    end
    table.sort(rows,function(a,b)return byOnline(a.entry,b.entry)end)
    view.reported=#rows;view.has=#rows>0
    local reported={}
    for _,row in ipairs(rows)do reported[row.entry.id]=true end
    for _,raid in ipairs(R.RAIDS)do
        local steps=R.Steps(raid,faction)
        if steps then
            local item={raid=raid,steps={},finished={},reported=0}
            for i,s in ipairs(steps)do item.steps[i]={index=i,step=s,count=0,names={}}end
            for _,row in ipairs(rows)do
                local mask=row.tokens[raid.key]
                if mask~=nil then
                    item.reported=item.reported+1
                    if raid.key~="O"then mask=mask==1 and 1 or 0 end
                    local place=R.Place(steps,mask)
                    if place.finished then item.finished[#item.finished+1]=row.entry
                    else
                        for _,i in ipairs(place.open)do
                            local st=item.steps[i];st.count=st.count+1;st.names[#st.names+1]=row.entry
                        end
                    end
                end
            end
            if item.reported>0 then view.raids[#view.raids+1]=item end
        end
    end
    for _,rep in ipairs(R.REPS)do
        local item={rep=rep,levels={},reported=0}
        local by={}
        for _,row in ipairs(rows)do
            local v=row.tokens[rep.key]
            if v then
                item.reported=item.reported+1
                local lv=by[v[1]]
                if not lv then lv={standing=v[1],count=0,names={}};by[v[1]]=lv;item.levels[#item.levels+1]=lv end
                lv.count=lv.count+1;lv.names[#lv.names+1]=row.entry
            end
        end
        table.sort(item.levels,function(a,b)return a.standing>b.standing end)
        if item.reported>0 then view.reps[#view.reps+1]=item end
    end
    for _,m in ipairs(members)do
        if not m.foreign and type(m.level)=="number"and m.level>=R.MIN_LEVEL and not reported[m.id]then
            view.silent[#view.silent+1]={id=m.id,name=m.name,online=m.online==true,level=m.level}
        end
    end
    table.sort(view.silent,byOnline)
    return view
end
-- Short text of a step: the title the game knows, else the own short text.
function R.StepName(raid,index,step)
    local title
    if C_QuestLog and type(C_QuestLog.GetTitleForQuestID)=="function"then
        local ok,t=pcall(C_QuestLog.GetTitleForQuestID,step.quests[1])
        if ok and A.Safe(t)and type(t)=="string"and t~=""and#t<=96 then title=t end
    end
    if title then return title end
    if step.name then return Z.T(step.name)end
    return Z.T("Step %d",index)
end
-- Standing label of the game ("Friendly", ...); the text of the game, never parsed.
function R.StandingLabel(standing)
    local label=_G and _G["FACTION_STANDING_LABEL"..tostring(standing)]
    if type(label)=="string"and label~=""then return label end
    return Z.T("Standing %d",standing)
end
function R.RepName(rep)
    if type(GetFactionInfoByID)=="function"then
        local ok,name=pcall(GetFactionInfoByID,rep.id)
        if ok and A.Safe(name)and type(name)=="string"and name~=""and#name<=64 then return name end
    end
    return Z.T(rep.name)
end
-- The editor data for a request for the quest of a step (no id: a new request).
function R.QuestRequest(step)
    local q=step.elite;if not q then return nil end
    local id=step.quests[1]
    return{questID=id,title=R.StepName(nil,1,step),zone=q.zone or"",min=60,max=60,note=""}
end

-- Where a step is picked up (table GuildAttuneStarts.lua). {text,title,map,x,y} or nil without an entry. The area name comes from
-- the game (map ID), the name of the quest giver is a fact of the table in both languages, chosen by the game language.
local COMMA={deDE=true,frFR=true,esES=true,esMX=true,itIT=true,ptBR=true,ruRU=true}
local function coord(v)
    local text=string.format("%.1f",v)
    local I=Z.Locale
    if I and COMMA[I.locale]then text=text:gsub("%.",",")end
    return text
end
local function percent(v)return type(v)=="number"and v==v and v>=0 and v<=100 end
local function areaName(map)
    if type(map)~="number"or not C_Map or type(C_Map.GetMapInfo)~="function"then return nil end
    local ok,info=pcall(C_Map.GetMapInfo,map)
    if ok and type(info)=="table"and A.Safe(info.name)and type(info.name)=="string"and info.name~=""and#info.name<=64 then return info.name end
    return nil
end
function R.Start(step)
    local starts=Z.GuildAttuneStarts
    local e=starts and step and step.quests and starts[step.quests[1]]
    if type(e)~="table"then return nil end
    local I=Z.Locale;local german=I and I.isGerman
    local who
    if type(e.item)=="table"then
        local name=german and e.item.de or e.item.en
        if type(name)=="string"then who=Z.T("Item: %s",name)end
    else who=german and e.de or e.en end
    if type(who)~="string"or who==""then return nil end
    local out={title=who}
    local area=areaName(e.map)
    local where=area
    if area then
        out.map=e.map
        if percent(e.x)and percent(e.y)then out.x,out.y=e.x,e.y;where=area.." "..coord(e.x).." / "..coord(e.y)end
    elseif type(e.inst)=="string"and I and I.Activity then where=I.Activity(e.inst)end
    out.text=where and where~=""and who.." · "..where or who
    return out
end
-- The map button is offered when the game has a world map to open (or can set a waypoint).
function R.CanMark(start)
    if type(start)~="table"or not start.map then return false end
    return type(OpenWorldMap)=="function"or(start.x~=nil and C_Map and type(C_Map.SetUserWaypoint)=="function"and type(UiMapPoint)=="table")
end
-- Marks the quest giver on the map (own waypoint, followed on screen when the game can do it; TomTom when loaded) and opens the
-- world map on the area. Every call is guarded; without the functions nothing happens. Returns true if a waypoint was set.
function R.Mark(start)
    if not R.CanMark(start)then return false end
    local marked=false
    if start.x~=nil and C_Map and type(C_Map.SetUserWaypoint)=="function"and type(UiMapPoint)=="table"and type(UiMapPoint.CreateFromCoordinates)=="function"then
        local ok,point=pcall(UiMapPoint.CreateFromCoordinates,start.map,start.x/100,start.y/100)
        local can=true
        if type(C_Map.CanSetUserWaypointOnMap)=="function"then
            local okCan,v=pcall(C_Map.CanSetUserWaypointOnMap,start.map);can=not okCan or v~=false
        end
        if ok and point and can and pcall(C_Map.SetUserWaypoint,point)then
            marked=true
            if C_SuperTrack and type(C_SuperTrack.SetSuperTrackedUserWaypoint)=="function"then pcall(C_SuperTrack.SetSuperTrackedUserWaypoint,true)end
        end
    end
    if start.x~=nil and type(TomTom)=="table"and type(TomTom.AddWaypoint)=="function"then
        pcall(TomTom.AddWaypoint,TomTom,start.map,start.x/100,start.y/100,{title=start.title})
    end
    if type(OpenWorldMap)=="function"then pcall(OpenWorldMap,start.map)
    elseif marked and type(OpenMapToUserWaypoint)=="function"then pcall(OpenMapToUserWaypoint)end
    return marked
end

if type(CreateFrame)=="function"then
    local frame=CreateFrame("Frame");R.frame=frame
    for _,event in ipairs({"PLAYER_ENTERING_WORLD","QUEST_TURNED_IN","UPDATE_FACTION"})do pcall(frame.RegisterEvent,frame,event)end
    frame:SetScript("OnEvent",function(_,event)A.Guard("GuildAttune: OnEvent",R.OnEvent,event)end)
    local acc=0
    frame:SetScript("OnUpdate",function(_,dt)
        if type(dt)~="number"or not Z.db then return end
        acc=acc+dt
        if acc>=1 then acc=0;A.Guard("GuildAttune: Tick",R.Tick)end
    end)
end
return R

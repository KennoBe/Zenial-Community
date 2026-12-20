-- Guild welcome: a card for members who joined the own guild. After every change of the complete guild list it compares
-- the members with the ones known per guild (ZenialCommunityDB.guildWelcome). The first run only remembers, an
-- incomplete list changes nothing, members who left are forgotten, own characters are remembered but never shown. A member is known by
-- the GUID of the roster (without one by the identity); a member that only gained its GUID or got a new name is not new.
-- The cards wait for the end of combat and for the first seconds after the login. The click on a card sends the greeting
-- to the guild chat (A.SendGuild); when the game refuses, the guild chat opens with it (ZENIAL Chat or the own box) and
-- the player sends it with Enter. The send comes before the card hides: a hidden clicked frame makes the game block it
-- (2026-12-20). Blizzard's chat line is never filled in by addon code (see A.Whisper).
local Z,L,A=ZenialCommunity,ZenialCommunity.Logic,ZenialCommunity.Adapter
local W={GUILD_MAX=3,MEMBER_MAX=1000,CARD_MAX=3,LOGIN_WAIT=30,SHOW_SECONDS=20,PENDING_MAX=50,PROFESSIONS=2}
Z.GuildWelcome=W
W.loadedAt=A.Clock()
W.pending,W.cards={},{}

-- Store --------------------------------------------------------------------------------------------------------------
local function cleanGuild(raw,now)
    local g={name=raw.name,seen=L.Int(raw.seen,1,4102444800)and raw.seen or now,ready=raw.ready==true,m={},n=0}
    if type(raw.m)=="table"then for key,id in pairs(raw.m)do
        if g.n<W.MEMBER_MAX and type(key)=="string"and L.Text(key,64)and L.Text(id,64)then g.m[key]=id;g.n=g.n+1 end
    end end
    return g
end
local function store()
    if Z.offlineOnly then return nil end
    local root=ZenialCommunityDB;if type(root)~="table"then return nil end
    local s=root.guildWelcome
    if W.cleaned~=s or type(s)~="table"then
        local now,fresh=A.Now(),{version=1,guilds={}}
        if type(s)=="table"and s.version==1 and type(s.guilds)=="table"then
            local count=0
            for key,raw in pairs(s.guilds)do
                if count<W.GUILD_MAX and type(key)=="string"and#key<=160 and type(raw)=="table"and L.Text(raw.name,64)then fresh.guilds[key]=cleanGuild(raw,now);count=count+1 end
            end
        end
        root.guildWelcome=fresh;W.cleaned=fresh;s=fresh
    end
    return s
end
local function guild(name)
    local G=Z.GuildActivity;local key=G and G.GuildKey(name);local s=key and store();if not s then return nil end
    local g=s.guilds[key]
    if not g then
        g={name=name,seen=A.Now(),ready=false,m={},n=0};s.guilds[key]=g
        local count=0;for _ in pairs(s.guilds)do count=count+1 end
        while count>W.GUILD_MAX do
            local drop;for k,other in pairs(s.guilds)do if k~=key and(not drop or other.seen<s.guilds[drop].seen)then drop=k end end
            if not drop then break end
            s.guilds[drop]=nil;count=count-1
        end
    end
    g.seen=A.Now()
    return g,key
end

-- Comparison ---------------------------------------------------------------------------------------------------------
-- Compares the complete guild list with the known members; the new ones wait in W.pending. Returns whether it ran.
function W.Update()
    local S=Z.Social;if not(S and Z.db and Z.GuildActivity)then return false end
    local info=S.GuildMembers()
    if not(info.loaded and info.complete)or type(info.guild)~="string"or not L.Text(info.guild,64)then return false end
    if W.seenRev==info.revision and W.seenGuild==info.guild then return false end
    local g,key=guild(info.guild);if not g then return false end
    W.seenRev,W.seenGuild=info.revision,info.guild
    if W.key~=key then W.key,W.pending=key,{}end
    -- Own characters (the current one and every one of the account Community knows) are remembered like any member but
    -- never get a card: else the character just logged out of came up as new on the next one (his report, 2026-12-20).
    local me=L.Identity(Z.me and Z.me.target);local myGuid=A.Call(UnitGUID,"player")
    local own={};if me then own[me]=true end
    for _,c in pairs(Z.account and type(Z.account.characters)=="table"and Z.account.characters or{})do
        local id=type(c)=="table"and L.Identity(c.target);if id then own[id]=true end
    end
    local present,order={},{}
    for _,m in ipairs(info.members)do
        local id=m.id or(L.Identity(m.name))
        local ident=m.guid or id
        if ident and id and not present[ident]then
            present[ident]=id;order[#order+1]={key=ident,id=id,member=m,own=own[id]==true or(m.guid~=nil and m.guid==myGuid)}
        end
    end
    local byId={};for k,id in pairs(g.m)do byId[id]=k end
    local fresh,count={},0
    local queue={}
    for _,row in ipairs(order)do
        local was=g.m[row.key]
        if not was then
            local old=byId[row.id]
            -- Only the kind of the identification changed (identity to GUID or back): the same member.
            if old and old~=row.key and not present[old]then was=true elseif not row.own then queue[#queue+1]=row end
        end
        if count<W.MEMBER_MAX then fresh[row.key]=row.id;count=count+1 end
    end
    local first=g.ready
    g.m,g.n,g.ready=fresh,count,true
    if first then
        table.sort(queue,function(a,b)return a.id<b.id end)
        for _,row in ipairs(queue)do
            if#W.pending<W.PENDING_MAX then
                local m=row.member
                W.pending[#W.pending+1]={key=row.key,id=row.id,name=m.name,classFile=m.classFile,level=m.level}
            end
        end
    end
    return true
end

-- Cards --------------------------------------------------------------------------------------------------------------
local function professions(id)
    local S,G,db=Z.Social,Z.GuildActivity,Z.db
    if not(S and G and db and G.VisibleSet()[id])then return nil end
    for contact in pairs(db.contacts or{})do
        if not(db.blocked and db.blocked[contact])and S.KeyIdentity(contact)==id then
            local peer=db.peers and db.peers[contact];local data=type(peer)=="table"and peer.data
            local list={}
            if type(data)=="table"and type(data.professions)=="table"then
                for _,p in ipairs(data.professions)do
                    if type(p)=="table"and L.Text(p.name,64)and#list<W.PROFESSIONS then list[#list+1]=Z.T(L.ProfessionName(p.name))end
                end
            end
            return#list>0 and table.concat(list,", ")or nil
        end
    end
end
-- Sends the greeting to the guild chat, or opens it there when the game refuses; only called by a click.
local function greet()return A.SendGuild(Z.T("Welcome to the guild!"))end
local function card(index)
    local U=Z.UI;local f=W.cards[index]
    if f then return f end
    if not(U and U.NewNotice)then return nil end
    f=U.NewNotice("ZenialCommunityGuildWelcomeNotice"..index,96);W.cards[index]=f;f.skipHistory=true
    f.heading:SetText(Z.T("New in the guild"))
    f:RegisterForClicks("LeftButtonUp","RightButtonUp")
    -- Left click greets in the guild chat (or opens the member list for the summary); right click and the close button
    -- only dismiss. The greeting goes out before the card hides, else the game blocks it.
    f:SetScript("OnClick",function(self,button)
        local who,many=self.welcomeName,self.welcomeMany
        if button~="RightButton"and who and not many and not greet()and U.Message then U.Message(Z.T("Guild chat is unavailable."))end
        self:Hide()
        if button~="RightButton"and many then U.OpenGuild("members")end
    end)
    return f
end
local function classLine(entry)
    local parts={}
    if entry.classFile then
        local class=Z.Locale and Z.Locale.Class(nil,entry.classFile)
        if class and class~=""then parts[#parts+1]=class end
    end
    if L.Int(entry.level,1,120)then parts[#parts+1]=Z.T("Level: %d",entry.level)end
    return table.concat(parts," · ")
end
local function showOne(index,entry)
    local f=card(index);if not f then return end
    local T=Z.Theme
    local hex=T and T.ClassColorHex and entry.classFile and T.ClassColorHex(entry.classFile)
    local lines={hex and"|cff"..hex..entry.name.."|r"or entry.name}
    local line=classLine(entry);if line~=""then lines[#lines+1]=line end
    local work=professions(entry.id);if work then lines[#lines+1]=Z.T("Professions: %s",work)end
    lines[#lines+1]=Z.T("Click to welcome in guild chat")
    f.welcomeName,f.welcomeMany=entry.name,nil
    f.text:SetText(table.concat(lines,"\n"))
    f.hideAt=A.Clock()+W.SHOW_SECONDS
    f:Show()
end
local function showMany(count)
    local f=card(W.CARD_MAX+1);if not f then return end
    f.welcomeName,f.welcomeMany=nil,true
    f.text:SetText(Z.T("%d new members",count)..Z.T("\nClick to open"))
    f.hideAt=A.Clock()+W.SHOW_SECONDS
    f:Show()
end
local function inCombat()return A.Call(InCombatLockdown)==true end
-- Shows what waits, unless the player is fighting or just logged in. Switched off in the settings: nothing is shown.
function W.Show()
    if#W.pending==0 then return false end
    if Z.ui and Z.ui.guildWelcome==false then W.pending={};return false end
    if inCombat()or A.Clock()-W.loadedAt<W.LOGIN_WAIT then return false end
    local list=W.pending;W.pending={}
    if#list<=W.CARD_MAX then for index,entry in ipairs(list)do showOne(index,entry)end
    else showMany(#list)end
    return true
end
-- Once per second: new members, then the cards and the end of their time.
function W.Tick()
    if not Z.db then return false end
    W.Update();W.Show()
    local clock=A.Clock()
    for _,f in pairs(W.cards)do
        if f.hideAt and clock>=f.hideAt and not f.hovered then f.hideAt=nil;f:Hide()end
    end
    return true
end

if type(CreateFrame)=="function"then
    local frame=CreateFrame("Frame");W.frame=frame
    local acc=0
    frame:SetScript("OnUpdate",function(_,dt)
        if type(dt)~="number"or not Z.db then return end
        acc=acc+dt
        if acc>=1 then acc=0;A.Guard("GuildWelcome: Tick",W.Tick)end
    end)
end
return W

-- Invitation to ZENIAL: a member who is online, shows no ZENIAL contact and sent no status (GuildStatus) gets a whisper
-- with the player's text (WhisperTexts kind 'guild', the marked one, edited on the page Texts) and the link of the
-- addon. The click sends it; when the game refuses, the whisper opens with it. Per member at most once in 12 hours (kept per guild in
-- ZenialCommunityDB.guildInvite, older entries are dropped on load); the button appears 5 minutes after the own login.
local Z,L,A=ZenialCommunity,ZenialCommunity.Logic,ZenialCommunity.Adapter
local GI={COOLDOWN=12*3600,WARMUP=300,GUILD_MAX=3,MEMBER_MAX=1000,SLACK=3600,
    LINK="https://www.curseforge.com/wow/addons/zenial-community"}
Z.GuildInvite=GI
GI.rev=0

local function cleanGuild(raw,now)
    local g={name=raw.name,seen=L.Int(raw.seen,1,4102444799)and raw.seen or now,sent={}}
    if type(raw.sent)=="table"then
        local n=0
        for id,at in pairs(raw.sent)do
            if type(id)=="string"and L.Text(id,113)and L.Int(at,1,4102444799)and now-at<GI.COOLDOWN and at<=now+GI.SLACK and n<GI.MEMBER_MAX then g.sent[id]=at;n=n+1 end
        end
    end
    return g
end
local function store()
    if Z.offlineOnly then return nil end
    local root=ZenialCommunityDB;if type(root)~="table"then return nil end
    local s=root.guildInvite
    if GI.cleaned~=s or type(s)~="table"then
        local now,fresh=A.Now(),{version=1,guilds={}}
        if type(s)=="table"and s.version==1 and type(s.guilds)=="table"then
            local n=0
            for key,raw in pairs(s.guilds)do
                if n<GI.GUILD_MAX and type(key)=="string"and#key<=160 and type(raw)=="table"and L.Text(raw.name,64)then fresh.guilds[key]=cleanGuild(raw,now);n=n+1 end
            end
        end
        root.guildInvite=fresh;GI.cleaned=fresh;s=fresh
    end
    return s
end
GI.Store=store
-- The record of the own guild (from the cached guild name, no game call); nil outside a guild.
local function record(create)
    local S,G=Z.Social,Z.GuildActivity
    local name=S and S.GuildName and S.GuildName()
    local key=G and G.GuildKey and L.Text(name,64)and G.GuildKey(name)
    local s=key and store();if not s then return nil end
    local g=s.guilds[key]
    if not g and create then
        g={name=name,seen=A.Now(),sent={}};s.guilds[key]=g
        local count=0;for _ in pairs(s.guilds)do count=count+1 end
        while count>GI.GUILD_MAX do
            local drop;for k,other in pairs(s.guilds)do if k~=key and(not drop or other.seen<s.guilds[drop].seen)then drop=k end end
            if not drop then break end
            s.guilds[drop]=nil;count=count-1
        end
    end
    return g
end
-- When the member was invited (time of the click) while the pause still holds; nil otherwise.
function GI.Sent(id)
    local g=type(id)=="string"and record(false);local at=g and g.sent[id]
    if not at then return nil end
    if A.Now()-at>=GI.COOLDOWN then g.sent[id]=nil;return nil end
    return at
end
-- Seconds since the own login (the state module starts with it).
function GI.Uptime()
    local GS=Z.GuildStatus
    return A.Clock()-(GS and GS.startAt or 0)
end
-- The button is offered for a roster entry that is online, not the own character, has no ZENIAL contact (contact = the
-- contact key or nil), has sent no status, is not paused and only once the own login is 5 minutes old.
function GI.CanInvite(entry,contact)
    if type(entry)~="table"or not entry.online or not entry.id or contact then return false end
    local S=Z.Social;if S and S.KeyIdentity and Z.me and entry.id==S.KeyIdentity(Z.me.key)then return false end
    local GS=Z.GuildStatus;if not GS or GS.Get(entry.id)~=nil then return false end
    if GI.Uptime()<GI.WARMUP then return false end
    return GI.Sent(entry.id)==nil
end
-- The text of the whisper to name: the marked guild text with its placeholders filled, the link appended.
local function short(target)return type(target)=="string"and target:match("^[^-]+")or nil end
function GI.Text(name)
    local W=Z.WhisperTexts
    local entry=W and W.Last("guild")
    if not entry then return "ZENIAL Community: "..GI.LINK end
    local me=Z.me and short(Z.me.target)
    return W.Compose("guild",W.Expand(entry.text,entry.language,{me=me,name=short(name)}))
end
-- Whispers the member the text from the click; when the game refuses, the whisper opens with the text. The pause
-- starts once it was sent or opened.
function GI.Invite(entry)
    if type(entry)~="table"or type(entry.name)~="string"or not entry.id then return false end
    local g=record(true);if not g then return false end
    if not A.SendWhisper(entry.name,GI.Text(entry.name))then return false end
    g.sent[entry.id]=A.Now();GI.rev=GI.rev+1
    return true
end
return GI

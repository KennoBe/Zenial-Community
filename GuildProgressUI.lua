-- Guild level and weekly goals (GuildProgress.lua) on the guild overview, the card for a new level and the redraw hooks.
-- Reads Z.GuildProgress.View() only; nothing is counted or sent here.
local Z,U,A=ZenialCommunity,ZenialCommunity.UI,ZenialCommunity.Adapter
local T,K=Z.Theme,Z.Kit
if type(T)~='table'or type(K)~='table'then return U end
local function tr(s,...)return Z.T(s,...)end
local function oneLine(fs)if fs.SetWordWrap then fs:SetWordWrap(false)end;return fs end
local function place(f,x,y,w,h)
    f:ClearAllPoints();f:SetPoint('TOPLEFT',x,y);if w then f:SetWidth(w)end;if h then f:SetHeight(h)end
end

-- Layout numbers (card height with and without the extra line for the hidden-profile note and the new start).
local PAD,ROW,GOALS=12,24,3
local HEAD_Y,BAR_Y,WEEK_Y,ROWS_Y,EXTRA_Y=10,34,52,74,150
local BASE_HEIGHT,EXTRA_HEIGHT=ROWS_Y+GOALS*ROW+8,EXTRA_Y+26+8
local NAME_W,COUNT_W,DOT,DOT_GAP,BAR_GAP=170,64,10,4,10
local GOAL_NAMES={T='Shared bosses',B='Dungeon bosses',R='Raid bosses',U='Level-ups',P='Battlegrounds',H='Help'}
local SEPARATORS={de='.',en=','}
U.GuildGoalNames=GOAL_NAMES

local function isGerman()return type(GetLocale)=='function'and GetLocale()=='deDE'end
-- 1240 -> "1.240" (German) or "1,240".
local function number(n)
    local text=tostring(math.floor(tonumber(n)or 0));local mark=isGerman()and SEPARATORS.de or SEPARATORS.en
    local out=text:reverse():gsub('(%d%d%d)','%1'..mark):reverse()
    return(out:gsub('^'..mark:gsub('%p','%%%0'),''))
end
U.GuildProgressNumber=number
-- "3 days", "5 h" until the end of the week; nil when unknown.
local function remaining(ends)
    if type(ends)~='number'then return nil end
    local seconds=ends-A.Now()
    if seconds<=0 then return nil end
    local days=math.floor(seconds/86400)
    if days>=2 then return tr('%d days left',days)end
    if days==1 then return tr('1 day left')end
    return tr('%d h left',math.max(1,math.ceil(seconds/3600)))
end
U.GuildProgressRemaining=remaining

-- Card ---------------------------------------------------------------------------------------------------------------
local card
local function dotRow(parent)
    local dots={}
    for index=1,3 do dots[index]=K.Dot(parent,'dim',DOT)end
    return dots
end
function U.BuildGuildProgress(ov,H)
    card=K.Card(ov,'surface');U.guildProgressCard=card
    card.title=oneLine(K.Text(card,'','heading'));card.title:SetHeight(18);card.title:SetJustifyH('LEFT')
    card.xp=oneLine(K.Text(card,'','body','textSoft'));card.xp:SetHeight(14);card.xp:SetJustifyH('RIGHT')
    card.bar=K.ProgressBar(card,{width=100,height=6})
    card.week=K.SectionHeader(card,tr('This week'))
    card.rows={}
    for index=1,GOALS do
        local row={}
        row.name=oneLine(K.Text(card,'','body'));row.name:SetHeight(14);row.name:SetJustifyH('LEFT')
        row.bar=K.ProgressBar(card,{width=100,height=6})
        row.count=oneLine(K.Text(card,'','body','textSoft'));row.count:SetHeight(14);row.count:SetJustifyH('RIGHT')
        row.dots=dotRow(card)
        card.rows[index]=row
    end
    card.note=oneLine(K.Text(card,tr('Your profile is hidden, your XP do not count.'),'body','warning'));card.note:SetHeight(14);card.note:SetJustifyH('LEFT')
    card.restart=T.Button(card,tr('Start over'),110,22,function()U.guildProgressConfirm=true;U.guildSig=nil;U.RefreshGuildPage()end,'ghost')
    card.ask=oneLine(K.Text(card,tr('Set all guild XP to 0? This adds a line to the guild information.'),'body'));card.ask:SetHeight(14);card.ask:SetJustifyH('RIGHT')
    card.yes=T.Button(card,tr('Start over'),110,22,function()
        U.guildProgressConfirm=false
        local ok,why;if Z.GuildProgress then ok,why=Z.GuildProgress.NewStart()end
        if U.Message then U.Message(tr(ok and'The guild begins at 0 in a moment.'or why=='full'and'The guild information has no room left for one more line.'or'The guild information could not be changed.'))end
        U.guildSig=nil;U.RefreshGuildPage()
    end,'danger')
    card.no=T.Button(card,tr('Cancel'),90,22,function()U.guildProgressConfirm=false;U.guildSig=nil;U.RefreshGuildPage()end,'secondary')
    card:EnableMouse(true)
    card:SetScript('OnEnter',function(self)
        local view=Z.GuildProgress and Z.GuildProgress.View()
        if not(view and GameTooltip and GameTooltip.SetOwner)then return end
        GameTooltip:SetOwner(self,'ANCHOR_TOP')
        GameTooltip:AddLine(tr('Everyone who takes part counts: five guild members at one boss count five times.'),1,.9,.7,true)
        GameTooltip:AddLine(tr('Playing together with guild members gives double XP.'),1,.9,.7,true)
        GameTooltip:AddLine(tr('Counted from %d members with ZENIAL.',view.week.people),1,.9,.7,true)
        GameTooltip:AddLine(tr('The level comes from ZENIAL, not from the game.'),1,.9,.7,true)
        GameTooltip:Show()
    end)
    card:SetScript('OnLeave',function()if GameTooltip and GameTooltip.Hide then GameTooltip:Hide()end end)
    if card.SetClipsChildren then card:SetClipsChildren(true)end
    return card
end
-- What the last line of the card shows: the note for a hidden profile and the new start for the guild master.
local function extras(view)
    local P=Z.GuildProgress
    return view and view.sharing==false,P~=nil and P.CanReset()==true
end
-- Height of the card for the current state; 0 without a guild.
function U.GuildProgressHeight()
    local P=Z.GuildProgress;local view=P and P.View()
    if not view then return 0 end
    local note,reset=extras(view)
    return(note or reset)and EXTRA_HEIGHT or BASE_HEIGHT
end
function U.LayoutGuildProgress(w)
    if not card then return end
    local inner=w-2*PAD
    place(card.title,PAD,-HEAD_Y,math.floor(inner/2));place(card.xp,PAD+math.floor(inner/2),-HEAD_Y-2,inner-math.floor(inner/2))
    place(card.bar,PAD,-BAR_Y,inner);card.bar:SetBarWidth(inner)
    place(card.week,PAD,-WEEK_Y,inner)
    local dotsW=3*DOT+2*DOT_GAP
    local barX=PAD+NAME_W+BAR_GAP
    local barW=math.max(40,inner-NAME_W-COUNT_W-dotsW-3*BAR_GAP)
    for index,row in ipairs(card.rows)do
        local y=-(ROWS_Y+(index-1)*ROW)
        place(row.name,PAD,y-2,NAME_W);place(row.bar,barX,y-5,barW);row.bar:SetBarWidth(barW)
        place(row.count,barX+barW+BAR_GAP,y-2,COUNT_W)
        for dot=1,3 do place(row.dots[dot],w-PAD-dotsW+(dot-1)*(DOT+DOT_GAP),y-4)end
    end
    place(card.note,PAD,-(EXTRA_Y+4),math.max(100,inner-230))
    place(card.restart,w-PAD-110,-EXTRA_Y);place(card.yes,w-PAD-110,-EXTRA_Y);place(card.no,w-PAD-110-8-90,-EXTRA_Y)
    place(card.ask,PAD,-(EXTRA_Y+4),math.max(100,inner-224))
end
function U.FillGuildProgress()
    if not card then return end
    local P=Z.GuildProgress;local view=P and P.View()
    card:SetShown(view~=nil)
    if not view then return end
    card.title:SetText(tr('Guild level %d',view.level))
    if view.need then
        card.xp:SetText(tr('%s / %s XP',number(view.xp),number(view.need)));card.bar:SetValue(view.xp,view.need)
    else
        card.xp:SetText(tr('Highest level'));card.bar:SetValue(1,1)
    end
    card.week:SetCount(remaining(view.week.ends))
    for index,row in ipairs(card.rows)do
        local goal=view.week.goals[index];local shown=goal~=nil
        row.name:SetShown(shown);row.bar:SetShown(shown);row.count:SetShown(shown)
        for _,dot in ipairs(row.dots)do dot:SetShown(shown)end
        if goal then
            row.name:SetText(tr(GOAL_NAMES[goal.kind]or goal.kind))
            if goal.tier>=3 then
                row.bar:SetTone('success');row.bar:SetValue(1,1);row.count:SetText(number(goal.count))
            else
                row.bar:SetTone('gold');row.bar:SetValue(goal.count,goal.tiers[goal.tier+1])
                row.count:SetText(number(goal.count)..' / '..number(goal.tiers[goal.tier+1]))
            end
            for dot=1,3 do
                local reached=goal.tier>=dot;row.dots[dot].zenialFilled=reached
                T.SetIcon(row.dots[dot],'dot',reached and'gold'or'dim')
                row.dots[dot]:SetAlpha(reached and 1 or .45)
            end
        end
    end
    local note,reset=extras(view)
    local confirming=reset and U.guildProgressConfirm==true
    if not reset then U.guildProgressConfirm=false end
    card.note:SetShown(note and not confirming)
    card.restart:SetShown(reset and not confirming)
    card.ask:SetShown(confirming);card.yes:SetShown(confirming);card.no:SetShown(confirming)
end
-- True while the page with the overview is the visible one.
local function overviewShown()
    return U.page==15 and U.guildView=='overview'and U.guildOverview~=nil and U.guildOverview:IsVisible()==true
end

-- Redraw ---------------------------------------------------------------------------------------------------------------
-- The logic reports every change, also in combat and with the window closed: nothing happens unless the overview is
-- visible, and then at most once per second.
local REDRAW_GAP=1
local lastDraw,drawPending
local function draw()
    drawPending=false;lastDraw=A.Clock()
    if overviewShown()and U.RefreshGuildPage then U.RefreshGuildPage()end
end
function U.OnGuildProgressChanged()
    if not overviewShown()then return end
    local now=A.Clock()
    if not lastDraw or now-lastDraw>=REDRAW_GAP then draw();return end
    if drawPending then return end
    drawPending=true
    if C_Timer and type(C_Timer.After)=='function'then C_Timer.After(REDRAW_GAP-(now-lastDraw),draw)else drawPending=false end
end
-- For tests: forget the throttle.
function U.ResetGuildProgressUI()lastDraw,drawPending=nil,false;U.guildProgressConfirm=false;U.guildLevelPending=nil end

-- Card for a new guild level ------------------------------------------------------------------------------------------
local function showLevel(level)
    local f=U.guildLevelToast
    if not f then
        f=U.NewNotice('ZenialCommunityGuildLevelNotice',96);U.guildLevelToast=f;f.skipHistory=true
        f.heading:SetText(tr('Guild level'))
        f:SetScript('OnClick',function(self)self:Hide();U.OpenGuild('overview')end)
    end
    f.text:SetText(tr('%s is now level %d',Z.Social and Z.Social.GuildName()or'',level))
    f.hideAt=A.Clock()+10
    f:Show()
end
local function inCombat()return A.Call(InCombatLockdown)==true end
function U.OnGuildLevelUp(level)
    if type(level)~='number'then return end
    -- In combat only the latest level is kept and shown afterwards.
    if inCombat()then U.guildLevelPending=level;return end
    U.guildLevelPending=nil;showLevel(level)
end
function U.ShowPendingGuildLevel()
    local level=U.guildLevelPending
    if level and not inCombat()then U.guildLevelPending=nil;showLevel(level)end
end
if type(CreateFrame)=='function'then
    local f=CreateFrame('Frame');U.guildLevelEvents=f
    if pcall(f.RegisterEvent,f,'PLAYER_REGEN_ENABLED')then f:SetScript('OnEvent',function()U.ShowPendingGuildLevel()end)end
end
return U

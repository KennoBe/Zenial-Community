-- Start page (formerly "Today"): what is going on in the ZENIAL community right now. Who is online, how many
-- groups are open, how many players look for one, what is planned, what waits for the player, and the
-- instances that are asked for at the moment. Group search itself lives under Activities (UXFinder.lua).
--
-- The page is one frame over page 9 (the former private wishes and their feed are gone for good). Every figure counts members of the ZENIAL community the client can reach,
-- never the whole realm.
local Z = ZenialCommunity
local U, L, A, T, K = Z.UI, Z.Logic, Z.Adapter, Z.Theme, Z.Kit
local C = Z.GroupFinderCatalog
if type(U) ~= 'table' or type(T) ~= 'table' or type(K) ~= 'table' or type(C) ~= 'table' or type(U.Finder) ~= 'table' then
    return
end
local F = U.Finder
local S = {}
U.Start = S

local GAP = 12
local function tr(value)
    return Z.T(value)
end
local function call(object, method, ...)
    local fn = object and object[method]
    if type(fn) ~= 'function' then
        return false
    end
    return pcall(fn, object, ...)
end

-- Figures of the page. Online members are known contacts that are not blocked and reachable right now, and the player
-- (onlineOthers leaves the player out: the member list the figure leads to shows the others).
function S.Figures()
    local snap = C.Snapshot()
    local out = { online = 0, members = 0, groups = 0, seekers = #snap.seekers, planned = #snap.planned, help = #snap.other, requests = 0, waiting = 0, partners = 0, snapshot = snap }
    local inspected = 0
    for key in pairs(Z.db.contacts or {}) do
        inspected = inspected + 1
        if inspected > (L.MAX_CONTACTS or 5000) then
            break
        end
        if key ~= Z.me.key and not Z.db.blocked[key] then
            out.members = out.members + 1
            if Z.IsOnline(key) then
                out.online = out.online + 1
            end
        end
    end
    out.onlineOthers = out.online
    out.online, out.members = out.online + 1, out.members + 1
    for _, r in ipairs(snap.groups) do
        if C.Wanted(r.data) > 0 then
            out.groups = out.groups + 1
        end
    end
    -- Requests that wait for the player (own group, own events) and requests the player waits on.
    local own = snap.own.group
    if own then
        out.requests = out.requests + (L.ApplicationCounts(Z.db, 'group', own.id))
    end
    for _, rows in ipairs({ snap.groups, snap.planned }) do
        for _, r in ipairs(rows) do
            if r.own and r.kind == 'EVENT' then
                for _, p in pairs(r.data and r.data.participants or {}) do
                    if p.state == 'REQUESTED' then
                        out.requests = out.requests + 1
                    end
                end
            elseif not r.own then
                local state = type(r.application) == 'table' and r.application.state
                if state == 'applied' or state == 'invited' or state == 'REQUESTED' then
                    out.waiting = out.waiting + 1
                end
            end
        end
    end
    local Q, G = Z.QuestHelper, Z.QuestGroups
    if Q and G and Q.Sharing and Q.Sharing() and G.CurrentCandidates then
        local candidates = G.CurrentCandidates()
        out.partners = #candidates
        out.partner = candidates[1]
    end
    return out
end

-- Catalogue activities with open groups or players looking, busiest first.
local function busiest(snap, limit)
    local list = {}
    for id, stats in pairs(snap.by) do
        local e = C.Get(id)
        if e and (stats.groups > 0 or stats.seekers > 0 or stats.planned > 0) then
            list[#list + 1] = { entry = e, stats = stats, weight = stats.groups * 3 + stats.seekers * 2 + stats.planned }
        end
    end
    table.sort(list, function(a, b)
        if a.weight ~= b.weight then
            return a.weight > b.weight
        end
        return a.entry.id < b.entry.id
    end)
    for index = #list, limit + 1, -1 do
        list[index] = nil
    end
    return list
end

-- Open requests of an own entry: the own group (applications) or an own planned group (participants asking).
local function openRequests(r)
    if r.kind == 'EVENT' then
        local n = 0
        for _, p in pairs(r.data and r.data.participants or {}) do
            if p.state == 'REQUESTED' then
                n = n + 1
            end
        end
        return n
    end
    return (L.ApplicationCounts(Z.db, 'group', r.id))
end

-- The own entry that has requests to work through. With several, the one that starts first (an own live group
-- started already, so it comes before a planned one); equal starts fall back to the key.
function S.RequestTarget(snap)
    if not snap or not snap.own then
        return nil
    end
    local best
    local function consider(r)
        if r and r.own and openRequests(r) > 0 then
            if not best or r.startsAt < best.startsAt or (r.startsAt == best.startsAt and r.key < best.key) then
                best = r
            end
        end
    end
    consider(snap.own.group)
    for _, r in ipairs(snap.planned or {}) do
        if r.kind == 'EVENT' then
            consider(r)
        end
    end
    return best
end

-- The next planned group that is the player's own or that the player has signed up for.
function S.NextAppointment(snap)
    local best
    for _, r in ipairs(snap and snap.planned or {}) do
        local state = type(r.application) == 'table' and r.application.state
        if r.kind == 'EVENT' and (r.own or state == 'CONFIRMED' or state == 'WAITLIST' or state == 'REQUESTED') then
            if not best or r.startsAt < best.startsAt or (r.startsAt == best.startsAt and r.key < best.key) then
                best = r
            end
        end
    end
    return best
end

-- What the status card shows, most pressing first: waiting requests, next appointment, own group or search.
function S.Priority(snap)
    local row = S.RequestTarget(snap)
    if row then
        return { kind = 'requests', over = 'Requests waiting for you', line = Z.Locale.Activity(row.title) .. ' · ' .. openRequests(row), open = function()
            U.OpenActivity(row.key)
        end }
    end
    row = S.NextAppointment(snap)
    if row then
        return { kind = 'appointment', over = 'Next appointment', line = Z.Locale.Activity(row.title) .. ' · ' .. Z.ScheduleTime.Format(row.startsAt), open = function()
            U.OpenActivity(row.key)
        end }
    end
    local group, search = snap and snap.own.group, snap and snap.own.search
    if group or search then
        local names = {}
        if group then
            names[1] = Z.Locale.Activity(group.title)
        else
            for index, id in ipairs(C.SearchActivities(search.data)) do
                names[index] = Z.Locale.Activity(id)
            end
        end
        return { kind = group and 'group' or 'search', over = group and 'My Group' or 'My search', line = table.concat(names, ' · '), open = function()
            if search and not group and C.Get(search.title) then
                U.OpenFinderActivity(search.title)
            else
                U.Navigate('activities', 'now')
            end
        end }
    end
    return nil
end

local TILES = {
    { key = 'online', short = 'Online / known', icon = 'members', label = 'Online / known', go = function()
        -- The figure counts online members, so the list it leads to shows exactly those. The saved status filter
        -- stays as it is and comes back when the page is left.
        local status, page = U.memberStatus, U.pages[1]
        if status and page and status:GetText() ~= 'ONLINE' and S.figures and S.figures.onlineOthers > 0 then
            U.memberStatusVisit = true
            status:SetText('ONLINE')
            if not S.memberVisitHooked then
                S.memberVisitHooked = true
                page:HookScript('OnHide', function()
                    if U.memberStatusVisit then
                        U.memberStatusVisit = nil
                        U.memberStatus:SetText('ALL')
                    end
                end)
            end
        end
        U.Navigate('members')
        if U.Shared.refreshMembers and U.pages[1] and U.pages[1]:IsShown() then
            U.Shared.refreshMembers()
        end
    end },
    { key = 'groups', short = 'Groups', icon = 'activities', label = 'Open groups', go = function()
        U.Navigate('activities', 'now')
    end },
    { key = 'seekers', short = 'Players looking', icon = 'search', label = 'Players looking for a group', go = function()
        U.Navigate('activities', 'now')
    end },
    { key = 'planned', short = 'Planned', icon = 'calendar', label = 'Planned groups', go = function()
        U.Navigate('planner', 'appointments')
    end },
}
local SMALL = {
    { key = 'requests', short = 'Requests', icon = 'invite', label = 'Requests waiting for you', go = function()
        local row = S.RequestTarget(S.figures and S.figures.snapshot)
        if row then
            U.OpenActivity(row.key)
        else
            U.Navigate('activities', 'now')
        end
    end },
    { key = 'waiting', short = 'Own requests', icon = 'clock', label = 'Your open requests', go = function()
        U.Navigate('groups', 'outgoing')
    end },
    { key = 'help', short = 'Help Requests', icon = 'quests', label = 'Quest and PvP help', go = function()
        U.Navigate('activities', 'now')
    end },
    { key = 'partners', short = 'Quest partners', icon = 'quests', label = 'Players with quests in common', go = function()
        U.Navigate('quests', 'shared')
    end },
}
local LINKS = {
    { 'Create group', 170, 'primary', function()
        U.Navigate('activities', 'now')
        U.OpenFinderCreate(nil)
    end },
    { 'Dungeons', 120, 'secondary', function()
        U.Navigate('activities', 'dungeons')
    end },
    { 'Raids', 110, 'secondary', function()
        U.Navigate('activities', 'raids')
    end },
    { 'PvP', 100, 'secondary', function()
        U.Navigate('activities', 'pvp')
    end },
    { 'Questing and levelling', 120, 'secondary', function()
        U.Navigate('activities', 'quests')
    end },
}

local function size()
    local page = U.pages[9]
    local width, height = page:GetWidth(), page:GetHeight()
    return math.max(640, type(width) == 'number' and width > 0 and width or 856), math.max(360, type(height) == 'number' and height > 0 and height or 500)
end

-- One access of the status line: the caption and the figure side by side in a small clickable plate. The long name of
-- the category stands in its tooltip.
function S.Pill(parent, spec)
    local pill = K.StatTile(parent, { label = tr(spec.short), value = 0, onClick = spec.go })
    pill.spec = spec
    if pill.icon then
        pill.icon:Hide()
    end
    T.Font(pill.label, 'caption', 'textSoft')
    pill.label:ClearAllPoints()
    pill.label:SetPoint('LEFT', 10, 0)
    pill.label:SetHeight(14)
    T.Font(pill.value, 'body', 'text')
    pill.value:ClearAllPoints()
    pill.value:SetPoint('LEFT', pill.label, 'RIGHT', 6, 0)
    pill.value:SetHeight(14)
    pill:HookScript('OnEnter', function(self)
        if GameTooltip and GameTooltip.SetOwner then
            GameTooltip:SetOwner(self, 'ANCHOR_BOTTOM')
            GameTooltip:SetText(tr(spec.label))
            GameTooltip:Show()
        end
    end)
    pill:HookScript('OnLeave', function()
        if GameTooltip and GameTooltip.Hide then
            GameTooltip:Hide()
        end
    end)
    return pill
end

-- Row below the status card for the one quest partner there is: by name, with a whisper. Every other category already
-- has its figure in the line above, so it gets no second row.
local function factRows(figures)
    local partner = figures.partner
    if figures.partners ~= 1 or not partner then
        return {}
    end
    return { { text = Z.T('%s · quests in common: %d', (tostring(partner.target or ''):match('^([^%-]+)')) or '', #(partner.quests or {})),
        click = function()
            U.Navigate('quests', 'shared')
        end, action = tr('Whisper'), whisper = partner.target } }
end

local function factRow(index)
    local row = S.facts[index]
    if row then
        return row
    end
    row = {}
    row.main = T.Button(S.frame, '', 100, 28, function()
        if row.click then
            row.click()
        end
    end, 'ghost')
    row.action = T.Button(S.frame, '', 110, 24, function()
        if row.whisper then
            A.Whisper(row.whisper)
        end
    end, 'secondary')
    S.facts[index] = row
    return row
end

function U.CreateStart()
    if S.frame then
        return S.frame
    end
    local page = U.pages[9]
    local frame = CreateFrame('Frame', nil, page)
    S.frame = frame
    frame:SetAllPoints(page)
    frame:SetFrameLevel((page:GetFrameLevel() or 1) + 8)
    frame:EnableMouse(true)
    frame.fill = frame:CreateTexture(nil, 'BACKGROUND')
    frame.fill:SetPoint('TOPLEFT', -8, 6)
    frame.fill:SetPoint('BOTTOMRIGHT', 8, -6)
    T.Tint(frame.fill, 'SetColorTexture', 'bg')
    S.tiles, S.small, S.pills = {}, {}, {}
    for index, spec in ipairs(TILES) do
        S.tiles[index] = S.Pill(frame, spec)
        S.pills[#S.pills + 1] = S.tiles[index]
    end
    for index, spec in ipairs(SMALL) do
        S.small[index] = S.Pill(frame, spec)
        S.pills[#S.pills + 1] = S.small[index]
    end
    S.facts = {}
    S.scope = K.Text(frame, tr('Figures from the ZENIAL community · known = contacts without blocked players'), 'caption', 'muted')
    call(S.scope, 'SetWordWrap', false)
    S.status = K.Card(frame, 'raised')
    K.Accent(S.status, 'gold')
    S.status.over = K.Text(S.status, '', 'overline', 'goldDim')
    S.status.over:SetPoint('TOPLEFT', 14, -7)
    S.status.over:SetWidth(300)
    S.status.over:SetHeight(12)
    S.status.line = K.Text(S.status, '', 'heading', 'text')
    S.status.line:SetPoint('TOPLEFT', 14, -23)
    S.status.line:SetHeight(15)
    call(S.status.line, 'SetWordWrap', false)
    S.status.open = T.Button(S.status, tr('Show'), 130, 24, function()
        local item = S.status.item
        if item and item.open then
            item.open()
        else
            U.OpenFinderCreate(nil)
        end
    end, 'secondary')
    S.status.open:SetPoint('RIGHT', -10, 0)
    S.header = K.SectionHeader(frame, tr('In demand right now'))
    S.instances = {}
    S.empty = K.Text(frame, '', 'body', 'dim')
    call(S.empty, 'SetWordWrap', true)
    S.links = {}
    for index, spec in ipairs(LINKS) do
        S.links[index] = T.Button(frame, tr(spec[1]), spec[2], 26, spec[4], spec[3])
        S.links[index].zenialWidth = spec[2]
    end
    return frame
end

-- layoutOnly: only the placement changed (window size, page switch); the figures of the last five seconds stay.
function U.RefreshStart(layoutOnly)
    if not U.pages or not U.pages[9] then
        return
    end
    local frame = U.CreateStart()
    if not U.pages[9]:IsShown() then
        return
    end
    local width, height = size()
    local clock = Z.Adapter.Clock()
    local figures = layoutOnly and S.figures and S.figuresAt and clock >= S.figuresAt and clock - S.figuresAt < 5 and S.figures or nil
    if not figures then
        figures = S.Figures()
        S.figures, S.figuresAt = figures, clock
    end
    local snap = figures.snapshot
    local tileWidth = math.floor((width - 3 * GAP) / 4)
    -- One compact line with every access: zero figures stay in it, dimmed. It wraps only when the window is narrow.
    for _, pill in ipairs(S.pills) do
        local spec = pill.spec
        local value = figures[spec.key]
        pill:SetValue(spec.key == 'online' and value .. ' / ' .. figures.members or value, value == 0 and 'muted' or (spec.key == 'groups' and 'success' or spec.key == 'seekers' and 'accentBlue' or spec.key == 'requests' and 'goldBright' or 'text'))
        T.Tint(pill.label, 'SetTextColor', value == 0 and 'muted' or 'textSoft')
    end
    local pillX, pillY, pillHeight = 0, 0, 28
    for _, pill in ipairs(S.pills) do
        local labelWidth, valueWidth = pill.label:GetStringWidth(), pill.value:GetStringWidth()
        local pillWidth = math.max(56, math.ceil((tonumber(labelWidth) or 0) + (tonumber(valueWidth) or 0)) + 26)
        if pillX > 0 and pillX + pillWidth > width then
            pillX, pillY = 0, pillY + pillHeight + 6
        end
        pill:ClearAllPoints()
        pill:SetPoint('TOPLEFT', pillX, -pillY)
        pill:SetSize(pillWidth, pillHeight)
        pillX = pillX + pillWidth + 6
    end
    S.scope:ClearAllPoints()
    S.scope:SetPoint('TOPLEFT', 2, -(pillY + pillHeight + 6))
    S.scope:SetWidth(width - 4)
    S.scope:SetHeight(13)
    local y = pillY + pillHeight + 28
    -- Status card, one line: what matters most for the player. With nothing to show the card stays away.
    local item = S.Priority(snap)
    local busy = busiest(snap, 4)
    S.status:SetShown(item ~= nil)
    if item then
        S.status.item = item
        S.status.over:SetText(K.Upper(tr(item.over)))
        S.status.line:SetText(item.line)
        S.status.open:SetText(tr('Show'))
        S.status.line:SetWidth(math.max(80, width - 170))
        S.status:ClearAllPoints()
        S.status:SetPoint('TOPLEFT', 0, -y)
        S.status:SetSize(width, 46)
        y = y + 58
    end
    local footer = 34
    -- What exists besides: as many rows as the height leaves after the instance tiles' least size.
    local rows = factRows(figures)
    local room = math.max(0, math.floor((height - y - footer - 8 - 26 - 60) / 32))
    for index = 1, math.max(#rows, #S.facts) do
        local spec, row = rows[index], nil
        if spec and index <= room then
            row = factRow(index)
            row.click, row.whisper = spec.click, spec.whisper
            row.main:SetText(spec.text)
            row.main:ClearAllPoints()
            row.main:SetPoint('TOPLEFT', 0, -y)
            row.main:SetSize(width, 28)
            T.AlignButtonText(row.main, 12, spec.action and 130 or 8)
            row.main:Show()
            row.action:SetShown(spec.action ~= nil)
            if spec.action then
                row.action:SetText(spec.action)
                row.action:ClearAllPoints()
                row.action:SetPoint('TOPRIGHT', S.frame, 'TOPLEFT', width - 6, -(y + 2))
            end
            y = y + 32
        elseif S.facts[index] then
            S.facts[index].main:Hide()
            S.facts[index].action:Hide()
        end
    end
    -- The header of the instances only stands over instances.
    S.header:SetShown(#busy > 0)
    S.header:ClearAllPoints()
    S.header:SetPoint('TOPLEFT', 0, -y)
    S.header:SetWidth(width)
    y = y + (#busy > 0 and 26 or 0)
    local tileHeight = math.min(math.floor(tileWidth * 9 / 16), math.max(60, height - y - footer - 8))
    for index = 1, 4 do
        local item = busy[index]
        local tile = S.instances[index]
        if item and not tile then
            tile = F.CreateTile(frame)
            S.instances[index] = tile
        end
        if tile then
            tile:SetShown(item ~= nil)
            if item then
                tile:ClearAllPoints()
                tile:SetPoint('TOPLEFT', (index - 1) * (tileWidth + GAP), -y)
                F.UpdateTile(tile, item.entry, item.stats, tileWidth, tileHeight)
            end
        end
    end
    S.header:SetCount(#busy > 0 and tostring(#busy) or '')
    S.empty:SetShown(#busy == 0)
    if #busy == 0 then
        S.empty:ClearAllPoints()
        S.empty:SetPoint('TOPLEFT', 2, -y)
        S.empty:SetWidth(width - 4)
        S.empty:SetHeight(40)
        S.empty:SetText(tr('Nothing is open in the ZENIAL community right now. Create a group, or pick an instance under Dungeons and look for one.'))
    end
    -- The ways to every category stand at the bottom; without anything open they follow the sentence, so the one
    -- action ("Create group") sits right beside it.
    local x, linkY = 0, #busy == 0 and (y + 44) or (height - 28)
    for _, button in ipairs(S.links) do
        button:ClearAllPoints()
        button:SetPoint('TOPLEFT', x, -linkY)
        x = x + button.zenialWidth + 6
    end
end
function U.LayoutStart()
    if S.frame and U.pages[9]:IsShown() then
        U.RefreshStart(true)
    end
end

-- The page's refresh (U.Refresh, page 9): the start page is all that page 9 shows.
function U.RefreshCommunityHome()
    U.RefreshStart()
end

return S

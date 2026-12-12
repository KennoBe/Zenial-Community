-- Craft browser (tab "Professions" of page 2): level 1 profession tiles and recipe search, level 2 one
-- profession (recipes or members), level 3 one recipe. Level 3 is a container that a later task fills (B.l3,
-- B.recipeView). Presentation only: every figure comes from Z.CraftDirectory.
-- Its controls are created with T.* / K.* directly: the S.* helpers register controls for the proportional
-- page layout, which would move them. Long lists are virtual: S.rows (UX.lua) on a scroll area made here, because
-- only S.list registers with the page layout.
local Z = ZenialCommunity
local U, T, K = Z.UI, Z.Theme, Z.Kit
if type(U) ~= 'table' or type(T) ~= 'table' or type(K) ~= 'table' then
    return
end
local S = U.Shared

local B = { state = { level = 1, tab = 'recipes', mode = 'all', query = '', query2 = '' }, tiles = {}, columns = 1 }
U.CraftBrowse = B

local GAP, GUTTER = 12, 18 -- gap between tiles; room of the scroll bar inside a scroll area
local TILE_MIN, TILE_HEIGHT, ICON = 280, 112, 64
local ROW_HEIGHT, MIN_QUERY, DIM = 44, 2, 0.45
local SEARCH_TOP, SEARCH_DELAY = 34, 0.25
local BACK_TOP, HEAD_TOP, HEAD_HEIGHT, SWITCH_HEIGHT, CRAFTER_BAR = 0, 32, 64, 26, 24

local function tr(value, ...)
    return Z.T(value, ...)
end
local function dir()
    return Z.CraftDirectory
end
-- Characters come as Name-Realm; the page shows the name only.
local function shortName(text)
    return type(text) == 'string' and text:match('^([^%-]+)') or tostring(text or '')
end
local function visible(frame)
    if frame.IsVisible then
        return frame:IsVisible()
    end
    return frame:IsShown()
end
local function oneLine(fs, width, height)
    fs:SetWidth(width)
    fs:SetHeight(height or 14)
    if fs.SetWordWrap then
        fs:SetWordWrap(false)
    end
    return fs
end
local function edge(frame, hover)
    T.TintEdges(frame.edges, hover and 'gold' or 'edgeDeep')
end

-- ---------------------------------------------------------------------------------------------
-- Building blocks
-- ---------------------------------------------------------------------------------------------
local function createScroll(parent)
    local scroll = CreateFrame('ScrollFrame', nil, parent, 'UIPanelScrollFrameTemplate')
    local child = CreateFrame('Frame', nil, scroll)
    child:SetSize(100, 1)
    scroll:SetScrollChild(child)
    scroll.child = child
    T.StyleScroll(scroll)
    T.AttachScrollWheel(scroll, 64)
    -- No sunken well: tiles and rows carry their own surface.
    if scroll.zenialTrack then
        scroll.zenialTrack:Hide()
    end
    function scroll:Fit(width, height, contentHeight)
        self:SetSize(width, height)
        self.child:SetWidth(math.max(1, width - GUTTER))
        self.child:SetHeight(math.max(1, contentHeight))
        if contentHeight <= height and (self.zenialOffset or 0) ~= 0 then
            self.zenialOffset = 0
            self:SetVerticalScroll(0)
        end
        T.UpdateScroll(self)
    end
    return scroll
end

-- A clickable surface: card background, gold edge while the mouse is over it.
local function createSurface(parent, kind, onClick)
    local button = CreateFrame('Button', nil, parent)
    button.card = K.Card(button, kind)
    button.card:SetAllPoints(button)
    if button.card.EnableMouse then
        button.card:EnableMouse(false)
    end
    -- The card is a child frame and is drawn over the button's own icon and texts. They live on a frame above it.
    button.content = CreateFrame('Frame', nil, button)
    button.content:SetAllPoints(button)
    button.content:SetFrameLevel(button.card:GetFrameLevel() + 1)
    button.edges = T.Edges(button.content, 'OVERLAY')
    edge(button, false)
    button:SetScript('OnEnter', function(self)
        edge(self, true)
    end)
    button:SetScript('OnLeave', function(self)
        edge(self, false)
    end)
    button:SetScript('OnClick', onClick)
    return button
end

local function createTile(parent)
    local tile = createSurface(parent, 'surface', function(self)
        if self.professionID then
            B.Open(self.professionID)
        end
    end)
    tile.icon = tile.content:CreateTexture(nil, 'ARTWORK')
    tile.icon:SetSize(ICON, ICON)
    tile.icon:SetPoint('TOPLEFT', 14, -14)
    tile.name = K.Text(tile.content, '', 'heading', 'text')
    tile.lines = {}
    for i = 1, 3 do
        tile.lines[i] = K.Text(tile.content, '', 'caption', i == 3 and 'goldText' or 'textSoft')
    end
    return tile
end

local function updateTile(tile, p, width)
    tile.professionID = p.id
    tile:SetSize(width, TILE_HEIGHT)
    if p.icon then
        tile.icon:SetTexture(p.icon)
    end
    local x = 14 + ICON + 12
    local textWidth = math.max(40, width - x - 10)
    tile.name:ClearAllPoints()
    tile.name:SetPoint('TOPLEFT', x, -14)
    tile.name:SetText(p.name or '')
    oneLine(tile.name, textWidth, 18)
    local texts = { tr('%d members · %d online', p.members, p.online) }
    if not p.gathering and p.recipes > 0 then
        texts[#texts + 1] = tr('%d recipes', p.recipes)
    end
    if #p.own > 0 then
        local names = {}
        for i, o in ipairs(p.own) do
            names[i] = shortName(o.name) .. ' ' .. tostring(o.rank)
        end
        texts[#texts + 1] = tr('You: %s', table.concat(names, ', '))
    end
    for i, fs in ipairs(tile.lines) do
        local text = texts[i]
        fs:SetShown(text ~= nil)
        if text then
            fs:ClearAllPoints()
            fs:SetPoint('TOPLEFT', x, -(38 + (i - 1) * 18))
            fs:SetText(text)
            oneLine(fs, textWidth, 14)
        end
    end
    tile:SetAlpha((p.members == 0 and #p.own == 0) and DIM or 1)
end

-- Virtual list: one S.rows view per scroll area. The items are rebuilt only when `key` changes.
local function createList(parent)
    local view = createScroll(parent)
    view.rows, view.width, view.height = {}, 100, 100
    return view
end

local function showList(view, width, height, key, build)
    local rebuild = view.browseKey ~= key
    if rebuild then
        view.browseItems, view.browseKey = build(), key
    end
    local items = view.browseItems
    view:Fit(width, height, #items * ROW_HEIGHT)
    view.width, view.height = math.max(1, width - GUTTER), height
    if rebuild or not view.zenialRender then
        S.rows(view, items, ROW_HEIGHT)
    else
        view.zenialRender()
    end
    return items
end

local function professionMap()
    local map = {}
    for _, p in ipairs(dir().Professions()) do
        map[p.id] = p
    end
    return map
end

local function recipeItem(entry, professions, withProfession, guildOnly)
    local p = professions[entry.professionID]
    -- Same words as the status line of the recipe ("Known by %d · %d reachable · %d offline").
    -- The guild filter counts only crafters of the own guild.
    local crafters, reachable = entry.crafters, entry.online
    if guildOnly then
        crafters, reachable = entry.guild or 0, entry.guildOnline or 0
    end
    local who = crafters == 1 and tr('1 crafter') or tr('%d crafters', crafters)
    local info = who .. ' · ' .. (reachable > 0 and tr('%d reachable', reachable) or tr('offline'))
    if withProfession then
        info = (p and p.name or '') .. ' · ' .. info
    end
    if #entry.own > 0 and not guildOnly then
        local names = {}
        for i, name in ipairs(entry.own) do
            names[i] = shortName(name)
        end
        info = info .. ' · ' .. table.concat(names, ', ')
    end
    return {
        text = entry.name or '',
        subtitle = info,
        icon = S.itemIcon(entry.itemID) or (p and p.icon and { file = p.icon }) or nil,
        entry = entry,
        click = function()
            B.ShowRecipe(entry.professionID, entry.id)
        end,
    }
end

-- Short character name in its class colour (members of level 2, crafters of level 3).
local function coloredName(name, classFile)
    local hex = classFile and T.ClassColorHex and T.ClassColorHex(classFile)
    name = shortName(name)
    return hex and ('|cff' .. hex .. name .. '|r') or name
end

local function memberItem(m)
    local text = coloredName(m.name, m.classFile)
    -- A rank of 0 is not a real value (profession only known from presence data).
    if (tonumber(m.rank) or 0) > 0 and (tonumber(m.max) or 0) > 0 then
        text = text .. '  ' .. m.rank .. '/' .. m.max
    end
    local parts = {}
    if m.online then
        parts[1] = tr('Online')
    elseif m.lastSeen then
        parts[1] = tr('Offline · last seen %s', S.age(m.lastSeen))
    else
        parts[1] = tr('Offline')
    end
    if m.note and m.note ~= '' then
        parts[#parts + 1] = m.note
    end
    parts[#parts + 1] = m.hasList and tr('%d recipes', m.recipes) or tr('no recipe list')
    return {
        text = text,
        subtitle = table.concat(parts, ' · '),
        member = m,
        click = function()
            B.SetCrafter(m.key)
        end,
    }
end

-- ---------------------------------------------------------------------------------------------
-- Construction
-- ---------------------------------------------------------------------------------------------
local function createEdit(parent, hintText)
    local edit = CreateFrame('EditBox', nil, parent, 'InputBoxTemplate')
    edit:SetAutoFocus(false)
    edit:SetSize(420, 24)
    edit:SetMaxLetters(64)
    edit:SetFontObject('GameFontHighlightSmall')
    edit:SetScript('OnEscapePressed', function(self)
        self:ClearFocus()
    end)
    edit:SetScript('OnEnterPressed', function(self)
        self:ClearFocus()
    end)
    T.StyleEditBox(edit)
    edit.hint = K.Text(edit, hintText, 'caption', 'muted')
    edit.hint:SetPoint('LEFT', 8, 0)
    return edit
end

-- The client font has no arrow glyph (it showed an empty box): the caption carries no arrow, a mirrored chevron
-- of the icon atlas stands left of it.
local function createBack(parent, onClick)
    local button = T.Button(parent, '', 200, 24, onClick, 'secondary')
    button:SetScript('OnClick', onClick)
    button:SetPoint('TOPLEFT', 0, 0)
    local icon = K.Icon(button, 'chevronRight', 12, 'textSoft')
    icon:SetPoint('LEFT', 10, 0)
    local cell = T.iconCells.chevronRight
    local column, row = cell % 8, math.floor(cell / 8)
    icon:SetTexCoord((column + 1) / 8, column / 8, row / 4, (row + 1) / 4)
    button.zenialBackIcon = icon
    T.AlignButtonText(button, 26, 8)
    return button
end

function B.Create(parent)
    B.frame = parent
    parent.zenialOwnLayout = true
    -- Level 1: search field, tiles or hits, empty state.
    B.l1 = CreateFrame('Frame', nil, parent)
    B.l1:SetAllPoints(parent)
    B.search = createEdit(B.l1, tr('Search all recipes'))
    B.search:SetPoint('TOPLEFT', 0, 0)
    B.search:SetScript('OnTextChanged', function(self)
        self.hint:SetShown((self:GetText() or '') == '')
        S.Debounce('craftBrowseSearch', function()
            B.SetQuery(self:GetText())
        end, SEARCH_DELAY)
    end)
    B.grid = createScroll(B.l1)
    B.grid:SetPoint('TOPLEFT', 0, -SEARCH_TOP)
    B.hits = createList(B.l1)
    B.hits:SetPoint('TOPLEFT', 0, -SEARCH_TOP)
    B.hits:Hide()
    B.empty = K.EmptyState(B.l1, { width = 320, icon = 'search', title = '', hint = '' })
    B.empty:Hide()
    -- Level 2: way back, head card, switch, then the recipe pane or the member pane.
    B.l2 = CreateFrame('Frame', nil, parent)
    B.l2:SetAllPoints(parent)
    B.back2 = createBack(B.l2, function()
        B.Back()
    end)
    B.head = K.Card(B.l2, 'surface')
    B.head:SetPoint('TOPLEFT', 0, -HEAD_TOP)
    B.head.icon = B.head:CreateTexture(nil, 'ARTWORK')
    B.head.icon:SetSize(40, 40)
    B.head.icon:SetPoint('TOPLEFT', 12, -12)
    B.head.name = K.Text(B.head, '', 'heading', 'text')
    B.head.name:SetPoint('TOPLEFT', 64, -12)
    B.head.info = K.Text(B.head, '', 'caption', 'textSoft')
    B.head.info:SetPoint('TOPLEFT', 64, -36)
    B.switch = K.Segmented(B.l2, {
        { key = 'recipes', label = tr('Recipes') },
        { key = 'members', label = tr('Members') },
    }, function(key)
        B.SetTab(key)
    end)
    B.recipePane = CreateFrame('Frame', nil, B.l2)
    B.search2 = createEdit(B.recipePane, tr('Search recipes'))
    B.search2:SetPoint('TOPLEFT', 0, 0)
    B.search2:SetScript('OnTextChanged', function(self)
        self.hint:SetShown((self:GetText() or '') == '')
        S.Debounce('craftBrowseSearch2', function()
            B.SetQuery2(self:GetText())
        end, SEARCH_DELAY)
    end)
    B.filter = K.Segmented(B.recipePane, {
        { key = 'all', label = tr('All') },
        { key = 'online', label = tr('Reachable') },
        { key = 'mine', label = tr('I can craft') },
        { key = 'guild', label = tr('Guild') },
    }, function(key)
        B.SetMode(key)
    end)
    B.filter:SetSegmentWidth(110)
    -- Without a guild the segment cannot be chosen; the reason shows on hover.
    local guildSegment = B.filter.segments[4]
    if guildSegment and guildSegment.HookScript then
        guildSegment:HookScript('OnEnter', function(self)
            if not dir().HasGuild() and GameTooltip and GameTooltip.SetOwner then
                GameTooltip:SetOwner(self, 'ANCHOR_BOTTOM')
                GameTooltip:SetText(tr('You are not in a guild.'))
                GameTooltip:Show()
            end
        end)
        guildSegment:HookScript('OnLeave', function()
            if GameTooltip and GameTooltip.Hide then
                GameTooltip:Hide()
            end
        end)
    end
    B.crafterBar = CreateFrame('Frame', nil, B.recipePane)
    B.crafterBar:SetHeight(CRAFTER_BAR)
    B.crafterBar.text = K.Text(B.crafterBar, '', 'caption', 'goldText')
    B.crafterBar.text:SetPoint('LEFT', 0, 0)
    B.crafterClose = K.IconButton(B.crafterBar, 'close', CRAFTER_BAR, function()
        B.SetCrafter(nil)
    end, tr('Close'))
    B.crafterBar:Hide()
    B.recipeList = createList(B.recipePane)
    B.memberPane = CreateFrame('Frame', nil, B.l2)
    B.memberList = createList(B.memberPane)
    B.memberList:SetPoint('TOPLEFT', 0, 0)
    B.empty2 = K.EmptyState(B.l2, { width = 320, icon = 'search', title = '', hint = '' })
    B.empty2:Hide()
    B.l2:Hide()
    B.l3 = CreateFrame('Frame', nil, parent)
    B.l3:SetAllPoints(parent)
    B.back3 = createBack(B.l3, function()
        B.Back()
    end)
    B.l3:Hide()
    -- Level 3 is built by UXCraftRecipe.lua.
    if U.CraftRecipe then
        B.recipeView = U.CraftRecipe.Create(B.l3, B)
    end
    return B
end

-- Building blocks that level 3 (UXCraftRecipe.lua) uses as well.
B.createList, B.createEdit, B.shortName, B.coloredName, B.GUTTER = createList, createEdit, shortName, coloredName, GUTTER

-- ---------------------------------------------------------------------------------------------
-- Rendering
-- ---------------------------------------------------------------------------------------------
local function professionName(id)
    for _, p in ipairs(dir().Professions()) do
        if p.id == id then
            return p.name
        end
    end
    return ''
end

local function searching()
    local query = B.state.query or ''
    return #query >= MIN_QUERY
end

local function renderLevel1(width, height)
    local D = dir()
    local inner = math.max(1, width - GUTTER)
    B.search:SetWidth(math.min(420, width))
    B.grid:ClearAllPoints()
    B.grid:SetPoint('TOPLEFT', 0, -SEARCH_TOP)
    local gridHeight = math.max(60, height - SEARCH_TOP)
    local count, contentHeight = 0, 0
    local isSearch = searching()
    B.hits:SetShown(isSearch)
    B.grid:SetShown(not isSearch)
    if isSearch then
        local professions = professionMap()
        local items = showList(B.hits, width, gridHeight, D.Revision() .. '|' .. B.state.query, function()
            local out = {}
            for index, entry in ipairs(D.Search(B.state.query)) do
                out[index] = recipeItem(entry, professions, true)
            end
            return out
        end)
        count = #items
        for _, tile in ipairs(B.tiles) do
            tile:Hide()
        end
        B.columns = 1
    else
        if B.hits.browseKey ~= nil then
            B.hits.browseKey, B.hits.browseItems = nil, nil
            S.rows(B.hits, {}, ROW_HEIGHT)
        end
        local professions = D.Professions()
        local columns = math.max(1, math.floor((inner + GAP) / (TILE_MIN + GAP)))
        local tileWidth = math.floor((inner - (columns - 1) * GAP) / columns)
        B.columns = columns
        for index, p in ipairs(professions) do
            local tile = B.tiles[index]
            if not tile then
                tile = createTile(B.grid.child)
                B.tiles[index] = tile
            end
            local column, line = (index - 1) % columns, math.floor((index - 1) / columns)
            tile:ClearAllPoints()
            tile:SetPoint('TOPLEFT', column * (tileWidth + GAP), -line * (TILE_HEIGHT + GAP))
            updateTile(tile, p, tileWidth)
            tile:Show()
        end
        for index = #professions + 1, #B.tiles do
            B.tiles[index]:Hide()
        end
        contentHeight = math.ceil(#professions / columns) * (TILE_HEIGHT + GAP)
        count = #professions
    end
    if not isSearch then
        B.grid:Fit(width, gridHeight, contentHeight)
    end
    local none = isSearch and count == 0
    B.empty:SetShown(none)
    if none then
        B.empty:ClearAllPoints()
        B.empty:SetPoint('TOP', B.l1, 'TOP', 0, -(SEARCH_TOP + 40))
        B.empty:SetState(tr('No recipe found'), tr('Try another name.'), 'search')
    end
end

local function memberName(professionID, key)
    for _, m in ipairs(dir().Members(professionID)) do
        if m.key == key then
            return m.name
        end
    end
    return key
end

local function renderLevel2(width, height)
    local D, state = dir(), B.state
    local id = state.professionID
    local p = professionMap()[id]
    local gathering = D.GATHERING[id] == true
    B.back2:SetText(tr('Professions'))
    B.head:SetSize(width, HEAD_HEIGHT)
    B.head.name:SetText(p and p.name or '')
    if p and p.icon then
        B.head.icon:SetTexture(p.icon)
    end
    if p and not gathering then
        B.head.info:SetText(tr('%d recipes · lists from %d of %d members', p.recipes, p.withLists, p.members))
    elseif p then
        B.head.info:SetText(tr('%d members · %d online', p.members, p.online))
    end
    local top = HEAD_TOP + HEAD_HEIGHT + 8
    B.switch:SetShown(not gathering)
    if not gathering then
        B.switch:ClearAllPoints()
        B.switch:SetPoint('TOPLEFT', 0, -top)
        B.switch:Select(state.tab)
        top = top + SWITCH_HEIGHT + 8
    end
    local tab = gathering and 'members' or state.tab
    local paneHeight = math.max(60, height - top)
    local revision = D.Revision()
    local shownEmpty = false
    B.recipePane:SetShown(tab == 'recipes')
    B.memberPane:SetShown(tab == 'members')
    for _, pane in ipairs({ B.recipePane, B.memberPane }) do
        pane:ClearAllPoints()
        pane:SetPoint('TOPLEFT', 0, -top)
        pane:SetSize(width, paneHeight)
    end
    local emptyTitle, emptyHint
    if tab == 'recipes' then
        if B.search2:GetText() ~= (state.query2 or '') then
            B.search2:SetText(state.query2 or '')
        end
        -- The guild filter follows the current guild cache; outside a guild it falls back to "all".
        local hasGuild = D.HasGuild()
        if state.mode == 'guild' and not hasGuild then
            state.mode = 'all'
        end
        local guildSegment = B.filter.segments[4]
        if guildSegment and guildSegment.SetEnabled then
            guildSegment:SetEnabled(hasGuild)
        end
        local searchWidth = math.max(120, math.min(300, width - 452))
        B.search2:SetWidth(searchWidth)
        B.filter:ClearAllPoints()
        B.filter:SetPoint('TOPLEFT', searchWidth + 12, 0)
        B.filter:Select(state.mode)
        local listTop = SEARCH_TOP
        B.crafterBar:SetShown(state.crafter ~= nil)
        if state.crafter then
            B.crafterBar:ClearAllPoints()
            B.crafterBar:SetPoint('TOPLEFT', 0, -SEARCH_TOP)
            B.crafterBar:SetWidth(width)
            B.crafterBar.text:SetText(tr('Only from %s', shortName(memberName(id, state.crafter))))
            B.crafterClose:ClearAllPoints()
            B.crafterClose:SetPoint('LEFT', B.crafterBar.text, 'RIGHT', 6, 0)
            listTop = SEARCH_TOP + CRAFTER_BAR + 6
        end
        B.recipeList:ClearAllPoints()
        B.recipeList:SetPoint('TOPLEFT', 0, -listTop)
        local professions = professionMap()
        local key = table.concat({ revision, id, state.mode, state.query2 or '', state.crafter or '' }, '|')
        local items = showList(B.recipeList, width, math.max(60, paneHeight - listTop), key, function()
            local out = {}
            local rows = D.Recipes(id, { query = state.query2, mode = state.mode, crafter = state.crafter })
            for index, entry in ipairs(rows) do
                out[index] = recipeItem(entry, professions, false, state.mode == 'guild')
            end
            return out
        end)
        if #items == 0 then
            shownEmpty = true
            if p and p.recipes == 0 then
                emptyTitle, emptyHint = tr('No recipes known'), tr('Lists arrive when members are online.')
            else
                emptyTitle, emptyHint = tr('No recipe found'), tr(state.mode == 'online' and 'No crafter is reachable for these recipes.'
                    or state.mode == 'guild' and 'No guild member knows these recipes.' or 'Try another name.')
            end
        end
    else
        local key = table.concat({ revision, id, math.floor(Z.Adapter.Now() / 60) }, '|')
        local items = showList(B.memberList, width, paneHeight, key, function()
            local out = {}
            for index, m in ipairs(D.Members(id)) do
                out[index] = memberItem(m)
            end
            return out
        end)
        if #items == 0 then
            shownEmpty = true
            emptyTitle, emptyHint = tr('No members known'), ''
        end
    end
    B.empty2:SetShown(shownEmpty)
    if shownEmpty then
        B.empty2:ClearAllPoints()
        B.empty2:SetPoint('TOP', B.l2, 'TOP', 0, -(top + (tab == 'recipes' and SEARCH_TOP or 0) + 40))
        B.empty2:SetState(emptyTitle, emptyHint, 'search')
    end
end

function B.Refresh()
    if not B.frame or not visible(B.frame) then
        return
    end
    local width, height = B.frame:GetWidth(), B.frame:GetHeight()
    width = type(width) == 'number' and width > 0 and width or 856
    height = type(height) == 'number' and height > 0 and height or 500
    local level = B.state.level
    B.l1:SetShown(level == 1)
    B.l2:SetShown(level == 2)
    B.l3:SetShown(level == 3)
    if level == 1 then
        renderLevel1(width, height)
    elseif level == 2 then
        renderLevel2(width, height)
    else
        B.back3:SetText(professionName(B.state.professionID))
        if B.recipeView and B.recipeView.Refresh then
            B.recipeView:Refresh(width, height)
        end
    end
end

-- ---------------------------------------------------------------------------------------------
-- Navigation
-- ---------------------------------------------------------------------------------------------
local function known(professionID)
    for _, id in ipairs(dir().ORDER) do
        if id == professionID then
            return true
        end
    end
    return false
end

function B.SetQuery(text)
    text = type(text) == 'string' and text or ''
    if text == B.state.query then
        return
    end
    B.state.query = text
    B.Refresh()
end

function B.SetQuery2(text)
    text = type(text) == 'string' and text or ''
    if text == B.state.query2 then
        return
    end
    B.state.query2 = text
    B.Refresh()
end

function B.SetTab(tab)
    B.state.tab = tab == 'members' and 'members' or 'recipes'
    B.Refresh()
end

function B.SetMode(mode)
    B.state.mode = (mode == 'online' or mode == 'mine' or mode == 'guild') and mode or 'all'
    B.Refresh()
end

-- A member key limits the recipes to that member and switches to them; nil lifts the limit.
function B.SetCrafter(key)
    B.state.crafter = key
    if key then
        B.state.tab = 'recipes'
    end
    B.Refresh()
end

function B.Open(professionID, recipeID)
    if not known(professionID) then
        return false
    end
    local state = B.state
    if recipeID ~= nil then
        return B.ShowRecipe(professionID, recipeID)
    end
    if B.recipeView then
        B.recipeView:Hide()
    end
    local reset = state.level == 1 or state.professionID ~= professionID
    state.level, state.professionID, state.recipeID = 2, professionID, nil
    if reset then
        state.tab = dir().GATHERING[professionID] and 'members' or 'recipes'
        state.mode, state.crafter, state.query2 = 'all', nil, ''
    end
    if Z.RecipeSync and Z.RecipeSync.RequestLegacy then
        Z.RecipeSync.RequestLegacy(professionID)
    end
    B.Refresh()
    return true
end

function B.ShowRecipe(professionID, recipeID)
    if not known(professionID) or type(recipeID) ~= 'number' then
        return false
    end
    local state = B.state
    if state.professionID ~= professionID then
        state.tab = dir().GATHERING[professionID] and 'members' or 'recipes'
        state.mode, state.crafter, state.query2 = 'all', nil, ''
    end
    state.level, state.professionID, state.recipeID = 3, professionID, recipeID
    if B.recipeView then
        B.recipeView:Show(professionID, recipeID)
    end
    B.Refresh()
    return true
end

function B.Back()
    local state = B.state
    if state.level == 3 then
        state.level, state.recipeID = 2, nil
        if B.recipeView then
            B.recipeView:Hide()
        end
    elseif state.level == 2 then
        state.level, state.professionID, state.recipeID = 1, nil, nil
    else
        return false
    end
    B.Refresh()
    return true
end

-- Level 1 again (route craft, craft/search).
function B.Reset()
    B.state.level, B.state.professionID, B.state.recipeID = 1, nil, nil
    if B.recipeView then
        B.recipeView:Hide()
    end
    B.Refresh()
end

-- The route that leads back to the current level: section, subview.
function B.Route()
    local state = B.state
    if state.level == 3 and state.professionID and state.recipeID then
        return 'craft', 'p/' .. state.professionID .. '/' .. state.recipeID
    elseif state.level == 2 and state.professionID then
        return 'craft', 'p/' .. state.professionID
    end
    return 'craft', 'search'
end

-- Redraw hook for the shared refresh code (UXViews, UXLayout); the browser only draws while its frame is shown.
function S.refreshCraftBrowse()
    return B.Refresh()
end

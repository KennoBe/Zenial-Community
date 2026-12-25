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

local B = { state = { level = 1, tab = 'recipes', mode = 'all', query = '', query2 = '', sort = 'skill' }, tiles = {}, columns = 1,
    collapsed = {}, collapseRev = 0 }
U.CraftBrowse = B

local GAP, GUTTER = 12, 18 -- gap between tiles; room of the scroll bar inside a scroll area
local TILE_MIN, TILE_HEIGHT, ICON = 280, 112, 64
-- Compact tiles (smaller icon, lower): three columns where the normal tiles would give only two.
local COMPACT_MIN, COMPACT_HEIGHT, COMPACT_ICON = 240, 92, 44
local ROW_HEIGHT, MIN_QUERY, DIM = 44, 2, 0.45
local SEARCH_TOP, SEARCH_DELAY = 34, 0.25
-- Grouped recipe lists: header rows, the group column on the left, the caption row (a click sorts) and the columns of a row.
local HEADER_HEIGHT, SIDE_W, SIDE_ROW, CAPTIONS = 28, 190, 27, 24
local LEVEL_W, SKILL_W, DOT, MAT, MAT_PITCH, MAT_MAX = 60, 100, 8, 22, 28, 8
local NAME_INSET = 46 -- names of recipe rows start behind the icon
local NAME_MIN = 200 -- least width of the names
local DIFFICULTY = { orange = { 1, 0.5, 0.25 }, yellow = { 1, 1, 0 }, green = { 0.25, 0.75, 0.25 }, grey = { 0.5, 0.5, 0.5 } }
-- Colours of the skill figures: from where a recipe is orange, yellow, green and grey.
local SKILL_COLORS = { 'ff8040', 'ffff00', '40bf40', '999999' }
local G = Z.CraftGrouping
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
-- Width of a caption as it would be drawn whole; the plain width of a cut text is the cut one.
local function wholeWidth(region)
    if not region then
        return nil
    end
    return region.GetUnboundedStringWidth and region:GetUnboundedStringWidth() or region.GetStringWidth and region:GetStringWidth() or nil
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
    tile:HookScript('OnEnter', function(self)
        -- The characters that did not fit the line stand in the tooltip.
        if self.ownTip and GameTooltip and GameTooltip.SetOwner then
            GameTooltip:SetOwner(self, 'ANCHOR_RIGHT')
            GameTooltip:SetText(tr('My characters'))
            for _, line in ipairs(self.ownTip) do
                GameTooltip:AddLine(line, 0.8, 0.8, 0.8)
            end
            GameTooltip:Show()
        end
    end)
    tile:HookScript('OnLeave', function(self)
        if self.ownTip and GameTooltip and GameTooltip.Hide then
            GameTooltip:Hide()
        end
    end)
    tile.name = K.Text(tile.content, '', 'heading', 'text')
    tile.lines = {}
    for i = 1, 3 do
        tile.lines[i] = K.Text(tile.content, '', 'caption', i == 3 and 'goldText' or 'textSoft')
    end
    return tile
end

-- The line "You: ..." names the own characters with their skill as far as it fits (best skill first); the rest is "+n"
-- and stands in the tooltip.
local function ownLine(tile, own, textWidth, fs)
    local list = {}
    for i, o in ipairs(own) do
        list[i] = o
    end
    table.sort(list, function(a, b)
        local ra, rb = tonumber(a.rank) or 0, tonumber(b.rank) or 0
        if ra ~= rb then
            return ra > rb
        end
        return shortName(a.name) < shortName(b.name)
    end)
    local names = {}
    for i, o in ipairs(list) do
        names[i] = shortName(o.name) .. ' ' .. tostring(o.rank)
    end
    local function text(count)
        return tr('You: %s', table.concat(names, ', ', 1, count)) .. (count < #names and ' +' .. (#names - count) or '')
    end
    local shown = 1
    for count = 2, #names do
        fs:SetText(text(count))
        local wide = wholeWidth(fs)
        if not wide or wide > textWidth then
            break
        end
        shown = count
    end
    tile.ownTip = shown < #names and names or nil
    local out = text(shown)
    -- A single long name with its count loses the "You:" before it is cut.
    fs:SetText(out)
    local wide = wholeWidth(fs)
    if wide and wide > textWidth then
        out = table.concat(names, ', ', 1, shown) .. (shown < #names and ' +' .. (#names - shown) or '')
    end
    return out
end

local function updateTile(tile, p, width, compact)
    tile.professionID = p.id
    tile:SetSize(width, compact and COMPACT_HEIGHT or TILE_HEIGHT)
    local iconSize = compact and COMPACT_ICON or ICON
    tile.icon:SetSize(iconSize, iconSize)
    tile.icon:ClearAllPoints()
    tile.icon:SetPoint('TOPLEFT', compact and 12 or 14, compact and -12 or -14)
    if p.icon then
        tile.icon:SetTexture(p.icon)
    end
    local x = (compact and 12 or 14) + iconSize + (compact and 10 or 12)
    local textWidth = math.max(40, width - x - 10)
    local top, pitch = compact and 10 or 14, compact and 16 or 18
    tile.name:ClearAllPoints()
    tile.name:SetPoint('TOPLEFT', x, -top)
    tile.name:SetText(p.name or '')
    oneLine(tile.name, textWidth, 18)
    local texts = { tr('%d members · %d online', p.members, p.online) }
    if not p.gathering and p.recipes > 0 then
        texts[#texts + 1] = tr('%d recipes known', p.recipes)
    end
    tile.ownTip = nil
    if #p.own > 0 then
        local fs = tile.lines[3]
        fs:SetWidth(2000) -- measured whole, not cut
        texts[#texts + 1] = ownLine(tile, p.own, textWidth, fs)
    end
    for i, fs in ipairs(tile.lines) do
        local text = texts[i]
        fs:SetShown(text ~= nil)
        if text then
            fs:ClearAllPoints()
            fs:SetPoint('TOPLEFT', x, -(top + 24 + (i - 1) * pitch))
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
    local contentHeight = 0
    for _, item in ipairs(items) do
        contentHeight = contentHeight + (item.height or ROW_HEIGHT)
    end
    view:Fit(width, height, contentHeight)
    view.width, view.height = math.max(1, width - GUTTER), height
    if rebuild or not view.zenialRender then
        S.rows(view, items, ROW_HEIGHT)
    else
        view.zenialRender()
    end
    B.Decorate(view)
    return items
end

local function professionMap()
    local map = {}
    for _, p in ipairs(dir().Professions()) do
        map[p.id] = p
    end
    return map
end

-- Highest own skill in a profession (0 = unknown), for the difficulty dot.
local function ownRank(p)
    local best = 0
    for _, o in ipairs(p and p.own or {}) do
        best = math.max(best, tonumber(o.rank) or 0)
    end
    return best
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
    if entry.nobody then
        info = tr('No crafter known')
    end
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
    local data = G.Info(entry.professionID, entry.id)
    if data then
        info = info .. ' · ' .. (data.recipeItem > 0 and tr('Recipe') or tr('Trainer'))
    end
    return {
        text = entry.name or '',
        subtitle = info,
        icon = S.itemIcon(entry.itemID) or (p and p.icon and { file = p.icon }) or nil,
        entry = entry,
        craft = { itemID = entry.itemID or 0, spellID = entry.id, info = data, rank = ownRank(p),
            materials = entry.materials },
        click = function()
            B.ShowRecipe(entry.professionID, entry.id)
        end,
    }
end

-- Filter "Nobody in guild": the crafting spells of the profession that no guild member knows, under a line that says how many
-- members the list rests on. Without any member with shared recipes there is no list (the page shows a hint instead).
local function missingItems(professionID, query)
    local missing = dir().Missing(professionID)
    local out = {}
    if missing.members == 0 then
        return out
    end
    local q = string.lower(query or '')
    local rows = {}
    for _, row in ipairs(missing.rows) do
        if q == '' or string.lower(row.name):find(q, 1, true) then
            rows[#rows + 1] = row
        end
    end
    if #rows == 0 then
        return out
    end
    out[1] = {
        header = true,
        text = missing.members == 1 and tr('From the recipes of 1 member') or tr('From the recipes of %d members', missing.members),
        height = HEADER_HEIGHT,
    }
    local p = professionMap()[professionID]
    for _, row in ipairs(rows) do
        out[#out + 1] = {
            text = row.name,
            icon = p and p.icon and { file = p.icon } or nil,
        }
    end
    return out
end

-- Collapsed groups are remembered per profession (scope) for the session.
local function isCollapsed(scope, key)
    local set = B.collapsed[scope]
    return set ~= nil and set[key] == true
end
local function toggleGroup(scope, key)
    local set = B.collapsed[scope]
    if not set then
        set = {}
        B.collapsed[scope] = set
    end
    set[key] = (not set[key]) or nil
    B.collapseRev = B.collapseRev + 1
    B.Refresh()
end
local function headerItem(scope, key, text, count, indent)
    local closed = isCollapsed(scope, key)
    return {
        header = true,
        text = text,
        display = (closed and '+ ' or '- ') .. text .. ' (' .. count .. ')',
        height = HEADER_HEIGHT,
        indent = indent,
        groupKey = key,
        click = function()
            toggleGroup(scope, key)
        end,
    }
end

-- Recipes of one profession as header rows and recipe rows. A list that has only the group "other" gets no header.
-- `selected` (key of the group column) limits the list to that group.
local function addGroups(out, rows, scope, keyPrefix, professions, withProfession, guildOnly, indent, selected)
    local groups = G.Build(rows, B.state.sort)
    local plain = #groups == 1 and groups[1].key == 'other'
    for _, g in ipairs(groups) do
        local key = keyPrefix .. g.key
        if not selected or G.InGroup(g.key, selected) then
            if not plain then
                out[#out + 1] = headerItem(scope, key, g.label, #g.rows, indent)
            end
            if plain or not isCollapsed(scope, key) then
                for _, entry in ipairs(g.rows) do
                    out[#out + 1] = recipeItem(entry, professions, withProfession, guildOnly)
                end
            end
        end
    end
end

-- Rows of the group column: "all", then the nodes; the slots of a type show while the type or one of them is selected.
local function sideItems(nodes, total, selected, choose)
    local out = {}
    local function add(key, text, count, indent)
        out[#out + 1] = {
            text = text .. ' (' .. count .. ')',
            height = SIDE_ROW,
            indent = indent,
            noWrap = true,
            selected = key == selected,
            sideKey = key,
            click = function()
                choose(key)
            end,
        }
    end
    add(nil, tr('All'), total, 0)
    for _, node in ipairs(nodes) do
        add(node.key, node.label, node.count, 0)
        if node.children and selected and G.InGroup(selected, node.key) then
            for _, child in ipairs(node.children) do
                add(child.key, child.label, child.count, 14)
            end
        end
    end
    return out
end
-- The selected group as long as the list has it; otherwise the whole list shows (a search never hides its hits).
local function presentGroup(nodes, selected)
    for _, node in ipairs(selected and nodes or {}) do
        if node.key == selected then
            return selected
        end
        for _, child in ipairs(node.children or {}) do
            if child.key == selected then
                return selected
            end
        end
    end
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

-- Segments as wide as their own captions (the shared control gives all the same width, which cut "Nobody in guild").
-- Returns the width of the whole control.
local SEGMENT_PAD, SEGMENT_MIN = 24, 56
local function fitSegments(seg)
    local x = 0
    for index, button in ipairs(seg.segments) do
        local wide = wholeWidth(button.GetFontString and button:GetFontString())
        local width = math.max(SEGMENT_MIN, wide and math.ceil(wide) + SEGMENT_PAD or seg.zenialSegmentWidth)
        button:ClearAllPoints()
        button:SetPoint('TOPLEFT', seg, 'TOPLEFT', x, 0)
        button:SetSize(width, button:GetHeight())
        x = x + width
    end
    seg:SetSize(x, seg:GetHeight())
    return x
end

-- The chosen main tab carries a gold line under its caption besides the lighter fill.
local function markSelected(seg)
    local select = seg.Select
    local function paintMarks(self)
        for _, button in ipairs(self.segments) do
            if not button.zenialMark then
                button.zenialMark = button:CreateTexture(nil, 'OVERLAY')
                button.zenialMark:SetPoint('BOTTOMLEFT', 1, 1)
                button.zenialMark:SetPoint('BOTTOMRIGHT', -1, 1)
                button.zenialMark:SetHeight(2)
                T.Tint(button.zenialMark, 'SetColorTexture', 'gold')
            end
            button.zenialMark:SetShown(self.selected == button.zenialKey)
        end
    end
    function seg:Select(key)
        select(self, key)
        paintMarks(self)
    end
    paintMarks(seg)
end

-- Caption row over a recipe list. Name, skill and level sort the list; the active one is gold.
local CAPTION_KEYS = { 'name', 'materials', 'skill', 'level' }
local function createCaptions(parent)
    local bar = CreateFrame('Frame', nil, parent)
    bar:SetHeight(CAPTIONS)
    bar.cells = {}
    local texts = { name = tr('Name'), materials = tr('Materials'), skill = tr('Skill'), level = tr('Req. level') }
    for _, key in ipairs(CAPTION_KEYS) do
        local cell = CreateFrame('Button', nil, bar)
        cell:SetHeight(CAPTIONS)
        cell.text = K.Text(cell, texts[key], 'caption', 'textSoft')
        cell.text:SetAllPoints(cell)
        cell.text:SetJustifyH((key == 'skill' or key == 'level') and 'RIGHT' or 'LEFT')
        if key == 'name' or key == 'skill' or key == 'level' then
            cell:SetScript('OnClick', function()
                B.SetSort(key)
            end)
        end
        if key == 'skill' then
            cell:SetScript('OnEnter', function(self)
                if GameTooltip and GameTooltip.SetOwner then
                    GameTooltip:SetOwner(self, 'ANCHOR_TOP')
                    GameTooltip:SetText(tr('Skill at which the recipe is orange, yellow, green and grey.'))
                    GameTooltip:Show()
                end
            end)
            cell:SetScript('OnLeave', function()
                if GameTooltip and GameTooltip.Hide then
                    GameTooltip:Hide()
                end
            end)
        end
        bar.cells[key] = cell
    end
    return bar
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
    B.hits:Hide()
    B.hitsSide = createList(B.l1)
    B.hitsSide:SetPoint('TOPLEFT', 0, -SEARCH_TOP)
    B.hitsSide:Hide()
    B.hitsCaptions = createCaptions(B.l1)
    B.hitsCaptions:Hide()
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
            self.shownQuery = self:GetText() or ''
            B.SetQuery2(self.shownQuery)
        end, SEARCH_DELAY)
    end)
    B.filter = K.Segmented(B.recipePane, {
        { key = 'all', label = tr('All') },
        { key = 'online', label = tr('Reachable') },
        { key = 'mine', label = tr('I can craft') },
        { key = 'guild', label = tr('Guild') },
        { key = 'missing', label = tr('Nobody in guild') },
    }, function(key)
        B.SetMode(key)
    end)
    B.filter:SetSegmentWidth(110)
    markSelected(B.switch)
    -- Without a guild the segment cannot be chosen; the reason shows on hover.
    for _, guildSegment in ipairs({ B.filter.segments[4], B.filter.segments[5] }) do
        if guildSegment.HookScript then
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
    B.side = createList(B.recipePane)
    B.captions = createCaptions(B.recipePane)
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
    B.events = CreateFrame('Frame')
    B.events:RegisterEvent('GET_ITEM_INFO_RECEIVED')
    B.events:RegisterEvent('MODIFIER_STATE_CHANGED')
    B.events:SetScript('OnEvent', function(_, event, ...)
        if event == 'GET_ITEM_INFO_RECEIVED' then
            if G.OnItemInfo((...)) then
                B.ItemDataArrived()
            end
        elseif B.tipRow and B.tipRow:IsShown() then
            B.ShowTip(B.tipRow)
        end
    end)
    return B
end

-- Building blocks that level 3 (UXCraftRecipe.lua) uses as well.
B.createList, B.createEdit, B.shortName, B.coloredName, B.GUTTER = createList, createEdit, shortName, coloredName, GUTTER

-- ---------------------------------------------------------------------------------------------
-- Recipe rows: columns, quality colour and the tooltip of the hovered row
-- ---------------------------------------------------------------------------------------------
local function tipKey(craft)
    return craft.itemID > 0 and ('i' .. craft.itemID) or ('s' .. craft.spellID)
end

function B.HideTip(row)
    if B.tipRow == row then
        B.tipRow = nil
        if GameTooltip and GameTooltip.Hide then
            GameTooltip:Hide()
        end
    end
    row.zenialTipKey = nil
end

-- Item tooltip of the crafted item, spell tooltip for recipes without an item. Shift adds the comparison as usual.
function B.ShowTip(row)
    local craft = row.zenialItem and row.zenialItem.craft
    if not craft or not GameTooltip or not GameTooltip.SetOwner then
        return
    end
    GameTooltip:SetOwner(row, 'ANCHOR_RIGHT')
    local ok = false
    if craft.itemID > 0 then
        ok = GameTooltip.SetItemByID and pcall(GameTooltip.SetItemByID, GameTooltip, craft.itemID) or false
        if not ok and GameTooltip.SetHyperlink then
            ok = pcall(GameTooltip.SetHyperlink, GameTooltip, 'item:' .. craft.itemID)
        end
    else
        ok = GameTooltip.SetSpellByID and pcall(GameTooltip.SetSpellByID, GameTooltip, craft.spellID) or false
        if not ok and GameTooltip.SetHyperlink then
            ok = pcall(GameTooltip.SetHyperlink, GameTooltip, 'spell:' .. craft.spellID)
        end
    end
    if not ok then
        GameTooltip:Hide()
        return
    end
    B.tipRow, row.zenialTipKey = row, tipKey(craft)
    GameTooltip:Show()
    if craft.itemID > 0 and IsShiftKeyDown and IsShiftKeyDown() and GameTooltip_ShowCompareItem then
        pcall(GameTooltip_ShowCompareItem, GameTooltip)
    end
end

-- Places of the columns in a list `width` wide, from the right edge: level, skill with the difficulty dot,
-- materials (as many icons as fit). The rest belongs to the name.
local function columnsFor(width)
    local c = {}
    c.level = 8
    c.skill = c.level + LEVEL_W + 10
    c.dot = c.skill + SKILL_W + 6
    local used = c.dot + DOT + 12
    c.slots = math.max(0, math.min(MAT_MAX, math.floor((width - 46 - used - NAME_MIN) / MAT_PITCH)))
    c.materials = used
    c.right = used + c.slots * MAT_PITCH + 8
    return c
end

-- `nameInset`: where the names of the rows begin (icon and indent), so the caption stands over them.
local function placeCaptions(bar, width, nameInset)
    local c, cells = columnsFor(width), bar.cells
    local function put(cell, right, cellWidth)
        cell:ClearAllPoints()
        cell:SetPoint('TOPRIGHT', bar, 'TOPLEFT', width - right, 0)
        cell:SetWidth(cellWidth)
    end
    bar:SetWidth(width)
    put(cells.level, c.level, LEVEL_W)
    put(cells.skill, c.skill, SKILL_W)
    cells.materials:SetShown(c.slots > 1)
    put(cells.materials, c.materials, math.max(1, c.slots * MAT_PITCH))
    put(cells.name, c.right, math.max(40, width - 46 - c.right))
    -- The right edge of the name caption stays; its text starts where the row names start.
    cells.name.text:ClearAllPoints()
    cells.name.text:SetPoint('TOPLEFT', cells.name, 'TOPLEFT', nameInset or 0, 0)
    cells.name.text:SetPoint('BOTTOMRIGHT', cells.name, 'BOTTOMRIGHT', 0, 0)
    for key, cell in pairs(cells) do
        T.Tint(cell.text, 'SetTextColor', key == B.state.sort and 'goldText' or 'textSoft')
    end
end

local ingredients = {}
local function ingredientsOf(text)
    if not text or text == '' then
        return {}
    end
    if not ingredients[text] then
        ingredients[text] = Z.MaterialPlanner.ParseIngredients(text) or {}
    end
    return ingredients[text]
end

local function extras(row)
    local x = row.zenialCraft
    if x then
        return x
    end
    x = { materials = {} }
    local function cell(width, justify)
        local fs = row:CreateFontString(nil, 'OVERLAY', 'GameFontHighlightSmall')
        fs:SetSize(width, 14)
        fs:SetJustifyH(justify)
        fs:SetWordWrap(false)
        return fs
    end
    x.level, x.skill = cell(LEVEL_W, 'RIGHT'), cell(SKILL_W, 'RIGHT')
    x.dot = row:CreateTexture(nil, 'OVERLAY')
    x.dot:SetSize(DOT, DOT)
    x.more = cell(MAT_PITCH, 'LEFT')
    row.zenialCraft = x
    if row.HookScript then
        row:HookScript('OnEnter', function(self)
            B.ShowTip(self)
        end)
        row:HookScript('OnLeave', function(self)
            if B.tipRow == self then
                B.tipRow, self.zenialTipKey = nil, nil
            end
        end)
    end
    return x
end

-- Icon of one ingredient: its item tooltip on hover, a click opens the recipe like the row.
local function materialIcon(row, index)
    local x = row.zenialCraft
    local button = x.materials[index]
    if button then
        return button
    end
    button = CreateFrame('Button', nil, row)
    button:SetSize(MAT, MAT)
    button.icon = button:CreateTexture(nil, 'ARTWORK')
    button.icon:SetAllPoints(button)
    button.count = button:CreateFontString(nil, 'OVERLAY', 'NumberFontNormalSmall')
    button.count:SetSize(MAT_PITCH, 12)
    button.count:SetJustifyH('RIGHT')
    button.count:SetPoint('BOTTOMRIGHT', 3, -2)
    button:SetScript('OnEnter', function(self)
        if GameTooltip and GameTooltip.SetOwner and GameTooltip.SetHyperlink then
            GameTooltip:SetOwner(self, 'ANCHOR_RIGHT')
            if pcall(GameTooltip.SetHyperlink, GameTooltip, 'item:' .. self.itemID) then
                GameTooltip:Show()
                B.tipMaterial = self
            end
        end
    end)
    button:SetScript('OnLeave', function(self)
        B.HideMaterialTip(self)
    end)
    button:SetScript('OnClick', function()
        local click = row.zenialItem and row.zenialItem.click
        if click then
            click()
        end
    end)
    x.materials[index] = button
    return button
end
function B.HideMaterialTip(button)
    if B.tipMaterial == button then
        B.tipMaterial = nil
        if GameTooltip and GameTooltip.Hide then
            GameTooltip:Hide()
        end
    end
end

local function paintMaterials(row, x, craft, columns)
    local list = craft and ingredientsOf(craft.materials) or {}
    local slots = columns and columns.slots or 0
    -- Without room for all of them the last place says how many are missing.
    local count = #list <= slots and #list or math.max(0, slots - 1)
    for index = 1, count do
        local button, need = materialIcon(row, index), list[index]
        if button.itemID ~= need.itemID then
            B.HideMaterialTip(button)
        end
        button.itemID = need.itemID
        local icon = S.itemIcon(need.itemID)
        button.icon:SetTexture(icon and icon.file or 'Interface\\Icons\\INV_Misc_QuestionMark')
        button.count:SetText(need.perCraft > 1 and tostring(need.perCraft) or '')
        button:ClearAllPoints()
        button:SetPoint('LEFT', row, 'RIGHT', -(columns.materials + (slots - index + 1) * MAT_PITCH), 0)
        button:Show()
    end
    for index = count + 1, #x.materials do
        B.HideMaterialTip(x.materials[index])
        x.materials[index]:Hide()
    end
    x.more:SetShown(slots > 0 and #list > count)
    if slots > 0 and #list > count then
        x.more:SetText('+' .. (#list - count))
        x.more:ClearAllPoints()
        x.more:SetPoint('LEFT', row, 'RIGHT', -(columns.materials + MAT_PITCH), 0)
    end
end

local function skillText(info)
    if not info or info.grey <= 0 then
        return ''
    end
    local figures = { info.recipeRank, info.yellow, math.floor((info.yellow + info.grey) / 2), info.grey }
    local out = {}
    for index, value in ipairs(figures) do
        -- Without a recipe item the game data hold no skill for learning it.
        if value > 0 then
            out[#out + 1] = '|cff' .. SKILL_COLORS[index] .. value .. '|r'
        end
    end
    return table.concat(out, ' ')
end

local function paintRow(row, view)
    local item = row.zenialItem
    local craft = item and item.craft
    if not craft and not row.zenialCraft then
        return
    end
    local x = extras(row)
    local columns = craft and columnsFor(view.width) or nil
    x.level:SetShown(columns ~= nil)
    x.skill:SetShown(columns ~= nil)
    x.dot:Hide()
    paintMaterials(row, x, craft, columns)
    if not columns then
        return
    end
    local function put(region, right)
        region:ClearAllPoints()
        region:SetPoint('RIGHT', row, 'RIGHT', -right, 0)
    end
    put(x.level, columns.level)
    put(x.skill, columns.skill)
    put(x.dot, columns.dot)
    local left = (item.icon ~= nil and 46 or 8) + (item.indent or 0)
    local nameWidth = math.max(40, view.width - left - columns.right)
    row.text:SetWidth(nameWidth)
    row.text:SetWordWrap(false)
    if row.subtitle then
        row.subtitle:SetWidth(nameWidth)
    end
    local data = G.ItemData(craft.itemID)
    local color = data and G.QualityColor(data.quality)
    if color then
        row.text:SetText(color .. (item.text or '') .. '|r')
    end
    x.level:SetText(data and data.minLevel > 0 and tostring(data.minLevel) or '')
    local info = craft.info
    x.skill:SetText(skillText(info))
    local c = DIFFICULTY[G.Difficulty(info, craft.rank) or '']
    if c then
        x.dot:SetColorTexture(c[1], c[2], c[3], 1)
        x.dot:Show()
    end
end

-- Runs after every draw of a virtual list (also after scrolling): columns, colours and the tooltip of the row that was
-- re-assigned under the mouse (it follows the new recipe or closes).
function B.Decorate(view)
    if not view.zenialRender then
        return
    end
    if view.craftWrapped ~= view.zenialRender then
        local base = view.zenialRender
        local function wrapped()
            base()
            B.Decorate(view)
        end
        view.zenialRender, view.craftWrapped = wrapped, wrapped
    end
    for _, row in ipairs(view.rows) do
        local shown = row:IsShown()
        if shown then
            paintRow(row, view)
        end
        if B.tipRow == row then
            local craft = shown and row.zenialItem and row.zenialItem.craft
            if not craft or (row.IsMouseOver and not row:IsMouseOver()) then
                B.HideTip(row)
            elseif row.zenialTipKey ~= tipKey(craft) then
                B.ShowTip(row)
            end
        end
    end
end

-- Item data arrived: redraw once in a while (colours, levels; the level sort rebuilds through its key).
function B.ItemDataArrived()
    if B.itemRedraw then
        return
    end
    B.itemRedraw = true
    local function run()
        B.itemRedraw = false
        B.Refresh()
    end
    if C_Timer and C_Timer.After then
        C_Timer.After(0.4, run)
    else
        run()
    end
end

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

-- Part of the list key that changes the grouping: sort order, folded groups and (level sort) arrived item data.
local function groupStamp()
    return B.state.sort .. '|' .. B.collapseRev .. (B.state.sort == 'level' and '|' .. G.itemRev or '')
end

-- Group column left, captions and list right of it. Returns the place and the width of the list.
local function placeSide(side, captions, nodes, total, selected, stamp, width, top, height, choose, nameInset)
    local x = SIDE_W + GAP
    side:ClearAllPoints()
    side:SetPoint('TOPLEFT', 0, -top)
    side:Show()
    showList(side, SIDE_W, height, stamp .. '|' .. (selected or ''), function()
        return sideItems(nodes, total, selected, choose)
    end)
    captions:ClearAllPoints()
    captions:SetPoint('TOPLEFT', x, -top)
    captions:Show()
    placeCaptions(captions, math.max(1, width - x - GUTTER), nameInset)
    return x, width - x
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
    B.hitsSide:SetShown(isSearch)
    B.hitsCaptions:SetShown(isSearch)
    if isSearch then
        local professions = professionMap()
        -- Search hits: first by profession, in it by kind. The column on the left holds the professions.
        local byProfession, nodes, total = {}, {}, 0
        for _, entry in ipairs(D.Search(B.state.query, { catalog = true })) do
            local list = byProfession[entry.professionID]
            if not list then
                list = {}
                byProfession[entry.professionID] = list
                local p = professions[entry.professionID]
                nodes[#nodes + 1] = { key = 'P' .. entry.professionID, id = entry.professionID, label = p and p.name or '', count = 0 }
            end
            list[#list + 1] = entry
            total = total + 1
        end
        for _, node in ipairs(nodes) do
            node.count = #byProfession[node.id]
        end
        local selected = presentGroup(nodes, B.state.hitGroup)
        local stamp = D.Revision() .. '|' .. B.state.query
        local x, listWidth = placeSide(B.hitsSide, B.hitsCaptions, nodes, total, selected, stamp, width, SEARCH_TOP, gridHeight, B.SetHitGroup, NAME_INSET + 12)
        B.hits:ClearAllPoints()
        B.hits:SetPoint('TOPLEFT', x, -(SEARCH_TOP + CAPTIONS))
        local key = stamp .. '|' .. groupStamp() .. '|' .. (selected or '')
        local items = showList(B.hits, listWidth, math.max(60, gridHeight - CAPTIONS), key, function()
            local out = {}
            for _, node in ipairs(nodes) do
                if not selected or node.key == selected then
                    local list = byProfession[node.id]
                    out[#out + 1] = headerItem('search', node.key, node.label, #list, 0)
                    if not isCollapsed('search', node.key) then
                        addGroups(out, list, 'search', node.key .. ':', professions, true, false, 12)
                    end
                end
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
        local compact = columns == 2 and inner >= 3 * COMPACT_MIN + 2 * GAP
        columns = compact and 3 or columns
        local tileHeight = compact and COMPACT_HEIGHT or TILE_HEIGHT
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
            tile:SetPoint('TOPLEFT', column * (tileWidth + GAP), -line * (tileHeight + GAP))
            updateTile(tile, p, tileWidth, compact)
            tile:Show()
        end
        for index = #professions + 1, #B.tiles do
            B.tiles[index]:Hide()
        end
        contentHeight = math.ceil(#professions / columns) * (tileHeight + GAP)
        count = #professions
    end
    if not isSearch then
        B.grid:Fit(width, gridHeight, contentHeight)
    end
    local none = isSearch and count == 0
    B.empty:SetShown(none)
    if none then
        B.hitsSide:Hide()
        B.hitsCaptions:Hide()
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
        B.head.info:SetWidth(math.max(120, width - 80))
        B.head.info:SetText(tr('%d in the catalog · %d known in the community · lists from %d of %d members', D.CatalogCount(id), p.recipes, p.withLists, p.members))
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
        -- Only a query that did not come from the box is written into it: a redraw while the player types must not
        -- put the last searched text back.
        if B.search2.shownQuery ~= (state.query2 or '') then
            B.search2.shownQuery = state.query2 or ''
            B.search2:SetText(state.query2 or '')
        end
        -- The guild filter follows the current guild cache; outside a guild it falls back to "all".
        local hasGuild = D.HasGuild()
        if (state.mode == 'guild' or state.mode == 'missing') and not hasGuild then
            state.mode = 'all'
        end
        for _, guildSegment in ipairs({ B.filter.segments[4], B.filter.segments[5] }) do
            if guildSegment.SetEnabled then
                guildSegment:SetEnabled(hasGuild)
            end
        end
        local filterWidth = fitSegments(B.filter)
        local searchWidth = math.max(120, math.min(300, width - filterWidth - 12))
        B.search2:SetWidth(searchWidth)
        B.filter:ClearAllPoints()
        B.filter:SetPoint('TOPLEFT', searchWidth + 12, 0)
        B.filter:Select(state.mode)
        local listTop = SEARCH_TOP
        B.crafterBar:SetShown(state.crafter ~= nil)
        if state.crafter then
            B.crafterBar:ClearAllPoints()
            B.crafterBar:SetPoint('TOPLEFT', 0, -listTop)
            B.crafterBar:SetWidth(width)
            listTop = listTop + CRAFTER_BAR + 4
            B.crafterBar.text:SetText(tr('Only from %s', shortName(memberName(id, state.crafter))))
            B.crafterClose:ClearAllPoints()
            B.crafterClose:SetPoint('LEFT', B.crafterBar.text, 'RIGHT', 6, 0)
        end
        local professions = professionMap()
        local stamp = table.concat({ revision, id, state.mode, state.query2 or '', state.crafter or '' }, '|')
        local listX, listWidth, listHeight, selected, rows = 0, width, math.max(60, paneHeight - listTop), nil, nil
        if state.mode ~= 'missing' then
            rows = D.Recipes(id, { query = state.query2, mode = state.mode, crafter = state.crafter, catalog = true })
        end
        if rows and #rows > 0 then
            local nodes = G.Tree(G.Build(rows, state.sort))
            selected = presentGroup(nodes, state.group)
            listX, listWidth = placeSide(B.side, B.captions, nodes, #rows, selected, stamp, width, listTop, listHeight, B.SetGroup, NAME_INSET)
            listTop, listHeight = listTop + CAPTIONS, math.max(60, listHeight - CAPTIONS)
        else
            B.side:Hide()
            B.captions:Hide()
        end
        B.recipeList:ClearAllPoints()
        B.recipeList:SetPoint('TOPLEFT', listX, -listTop)
        local items = showList(B.recipeList, listWidth, listHeight, stamp .. '|' .. groupStamp() .. '|' .. (selected or ''), function()
            local out = {}
            if not rows then
                return missingItems(id, state.query2)
            end
            addGroups(out, rows, tostring(id), '', professions, false, state.mode == 'guild', 0, selected)
            return out
        end)
        if #items == 0 then
            shownEmpty = true
            if state.mode == 'missing' then
                local missing = D.Missing(id)
                if missing.members == 0 then
                    emptyTitle, emptyHint = tr('No recipes known'), tr('Lists arrive when members are online.')
                else
                    emptyTitle, emptyHint = tr('No recipe found'), tr((state.query2 or '') ~= '' and 'Try another name.' or 'Every recipe is known in the guild.')
                end
            elseif p and p.recipes == 0 then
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

-- Another selection starts at the top of its list.
local function toTop(view)
    view.zenialOffset = 0
    view:SetVerticalScroll(0)
end

-- Selection in the group column (nil = all recipes): recipes of a profession, search hits.
function B.SetGroup(key)
    B.state.group = key
    toTop(B.recipeList)
    B.Refresh()
end
function B.SetHitGroup(key)
    B.state.hitGroup = key
    toTop(B.hits)
    B.Refresh()
end

function B.SetQuery(text)
    text = type(text) == 'string' and text or ''
    if text == B.state.query then
        return
    end
    B.state.query = text
    toTop(B.hits)
    B.Refresh()
end

function B.SetQuery2(text)
    text = type(text) == 'string' and text or ''
    if text == B.state.query2 then
        return
    end
    B.state.query2 = text
    toTop(B.recipeList)
    B.Refresh()
end

function B.SetTab(tab)
    B.state.tab = tab == 'members' and 'members' or 'recipes'
    B.Refresh()
end

function B.SetSort(sort)
    B.state.sort = (sort == 'level' or sort == 'name') and sort or 'skill'
    B.Refresh()
end

function B.SetMode(mode)
    B.state.mode = (mode == 'online' or mode == 'mine' or mode == 'guild' or mode == 'missing') and mode or 'all'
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
        state.mode, state.crafter, state.query2, state.group = 'all', nil, '', nil
        B.search2.shownQuery = nil -- also drops text that was typed but not searched yet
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
        state.mode, state.crafter, state.query2, state.group = 'all', nil, '', nil
        B.search2.shownQuery = nil -- also drops text that was typed but not searched yet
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

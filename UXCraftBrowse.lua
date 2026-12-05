-- Craft browser (tab "Professions" of page 2): level 1 profession tiles and recipe search, level 2 one
-- profession, level 3 one recipe. Level 2 and 3 are containers that later tasks fill (B.l2, B.l3,
-- B.recipeView). Presentation only: every figure comes from Z.CraftDirectory.
-- Its controls are created with T.* / K.* directly: the S.* helpers register controls for the proportional
-- page layout, which would move them.
local Z = ZenialCommunity
local U, T, K = Z.UI, Z.Theme, Z.Kit
if type(U) ~= 'table' or type(T) ~= 'table' or type(K) ~= 'table' then
    return
end
local S = U.Shared

local B = { state = { level = 1, tab = 'recipes', mode = 'all', query = '' }, tiles = {}, rows = {}, columns = 1 }
U.CraftBrowse = B

local GAP, GUTTER = 12, 18 -- gap between tiles; room of the scroll bar inside a scroll area
local TILE_MIN, TILE_HEIGHT, ICON = 280, 112, 64
local ROW_HEIGHT, MIN_QUERY, DIM = 44, 2, 0.45
local SEARCH_TOP, SEARCH_DELAY = 34, 0.25

local function tr(value, ...)
    return Z.T(value, ...)
end
local function dir()
    return Z.CraftDirectory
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
    button.edges = T.Edges(button, 'OVERLAY')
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
    tile.icon = tile:CreateTexture(nil, 'ARTWORK')
    tile.icon:SetSize(ICON, ICON)
    tile.icon:SetPoint('TOPLEFT', 14, -14)
    tile.name = K.Text(tile, '', 'heading', 'text')
    tile.lines = {}
    for i = 1, 3 do
        tile.lines[i] = K.Text(tile, '', 'caption', i == 3 and 'goldText' or 'textSoft')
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
            names[i] = o.name .. ' ' .. tostring(o.rank)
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

local function createRow(parent)
    local row = createSurface(parent, 'inset', function(self)
        if self.entry then
            B.ShowRecipe(self.entry.professionID, self.entry.id)
        end
    end)
    row.name = K.Text(row, '', 'body', 'text')
    row.name:SetPoint('TOPLEFT', 12, -7)
    row.info = K.Text(row, '', 'caption', 'textSoft')
    row.info:SetPoint('TOPLEFT', 12, -24)
    return row
end

local function updateRow(row, entry, width)
    row.entry = entry
    row:SetSize(width, ROW_HEIGHT)
    row.name:SetText(entry.name or '')
    oneLine(row.name, width - 24, 16)
    local p
    for _, candidate in ipairs(dir().Professions()) do
        if candidate.id == entry.professionID then
            p = candidate
            break
        end
    end
    row.info:SetText((p and p.name or '') .. ' · ' .. tr('%d crafters · %d online', entry.crafters, entry.online))
    oneLine(row.info, width - 24, 14)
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

local function createBack(parent, onClick)
    local button = T.Button(parent, '', 200, 24, onClick, 'secondary')
    button:SetScript('OnClick', onClick)
    button:SetPoint('TOPLEFT', 0, 0)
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
    B.empty = K.EmptyState(B.l1, { width = 320, icon = 'search', title = '', hint = '' })
    B.empty:Hide()
    -- Level 2 and 3: containers with the way back, filled by later tasks.
    B.l2 = CreateFrame('Frame', nil, parent)
    B.l2:SetAllPoints(parent)
    B.back2 = createBack(B.l2, function()
        B.Back()
    end)
    B.l2:Hide()
    B.l3 = CreateFrame('Frame', nil, parent)
    B.l3:SetAllPoints(parent)
    B.back3 = createBack(B.l3, function()
        B.Back()
    end)
    B.l3:Hide()
    return B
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

local function renderLevel1(width, height)
    local D = dir()
    local inner = math.max(1, width - GUTTER)
    B.search:SetWidth(math.min(420, width))
    B.grid:ClearAllPoints()
    B.grid:SetPoint('TOPLEFT', 0, -SEARCH_TOP)
    local gridHeight = math.max(60, height - SEARCH_TOP)
    local count, contentHeight = 0, 0
    if searching() then
        local hits = D.Search(B.state.query)
        for index, entry in ipairs(hits) do
            local row = B.rows[index]
            if not row then
                row = createRow(B.grid.child)
                B.rows[index] = row
            end
            row:ClearAllPoints()
            row:SetPoint('TOPLEFT', 0, -(index - 1) * (ROW_HEIGHT + 6))
            updateRow(row, entry, inner)
            row:Show()
        end
        count = #hits
        contentHeight = count * (ROW_HEIGHT + 6)
        for index = count + 1, #B.rows do
            B.rows[index]:Hide()
        end
        for _, tile in ipairs(B.tiles) do
            tile:Hide()
        end
        B.columns = 1
    else
        for _, row in ipairs(B.rows) do
            row:Hide()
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
    B.grid:Fit(width, gridHeight, contentHeight)
    local none = searching() and count == 0
    B.empty:SetShown(none)
    if none then
        B.empty:ClearAllPoints()
        B.empty:SetPoint('TOP', B.l1, 'TOP', 0, -(SEARCH_TOP + 40))
        B.empty:SetState(tr('No recipe found'), tr('Try another name.'), 'search')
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
        B.back2:SetText('← ' .. tr('Professions'))
    else
        B.back3:SetText('← ' .. professionName(B.state.professionID))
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
        state.mode, state.crafter = 'all', nil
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
        state.mode, state.crafter = 'all', nil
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

-- ---------------------------------------------------------------------------------------------
-- The old search view is hidden for good (removed in a later task); what it does must not run.
-- ---------------------------------------------------------------------------------------------
local function searchView()
    return U.craftView == nil or U.craftView == 'search'
end
local refreshOld = S.refreshProfessions
S.refreshProfessions = function(...)
    if searchView() then
        return B.Refresh()
    end
    return refreshOld(...)
end
for _, name in ipairs({ 'StartRecipeSearch', 'RecipeSearchChanged' }) do
    local old = U[name]
    if type(old) == 'function' then
        U[name] = function(...)
            if searchView() then
                return
            end
            return old(...)
        end
    end
end

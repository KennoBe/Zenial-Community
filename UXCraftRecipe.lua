-- Craft browser level 3 (container B.l3 of UXCraftBrowse.lua): one recipe. Head with icon and name, materials
-- with the shopping list, the own characters that know the recipe, and the crafters from Z.CraftDirectory.
-- Presentation only. Like the browser it builds its controls with T.* / K.* directly (the S.* helpers would
-- register them for the proportional page layout). The crafter list is virtual: only visible rows have frames.
local Z = ZenialCommunity
local U, T, K = Z.UI, Z.Theme, Z.Kit
if type(U) ~= 'table' or type(T) ~= 'table' or type(K) ~= 'table' then
    return
end
local S, L, A = U.Shared, Z.Logic, Z.Adapter

local V = { crafterRows = {}, columns = 2 }
U.CraftRecipe = V

local WIDE, GAP = 960, 12 -- width from which materials and crafters stand side by side; gap between them
local HEAD_TOP, HEAD_HEIGHT = 32, 92 -- head card: name, status, learn line, hint
local MATERIAL_ROW, CRAFTER_ROW = 48, 54
local CONTROLS_TOP, LIST_TOP, FOOT = 24, 76, 20 -- inside the material pane: controls row, list, one-line foot
local STACK_MIN, STACK_MAX, CRAFTER_MIN = 220, 300, 132 -- stacked panes: least material height, most when rows are few, least crafter height
local BUTTON_FAVORITE, BUTTON_WHISPER, BUTTON_REQUEST, BUTTON_HEIGHT, BUTTON_GAP = 84, 84, 156, 26, 6

-- Side by side, material rows have columns (needed, available, missing) from this pane width on; their rows are lower, a caption row stands above.
local COLUMNS_MIN, COLUMN_W, COLUMN_PITCH, COLUMN_ROW, CAPTION = 360, 58, 62, 38, 18

local B -- the browser (UXCraftBrowse.lua)

local function tr(value, ...)
    return Z.T(value, ...)
end
local function dir()
    return Z.CraftDirectory
end
local function oneLine(fs, width, height)
    fs:SetWidth(math.max(1, width))
    fs:SetHeight(height or 14)
    if fs.SetWordWrap then
        fs:SetWordWrap(false)
    end
    return fs
end
local function stamp(time)
    return date('%d.%m.%Y %H:%M', time)
end

-- ---------------------------------------------------------------------------------------------
-- Data of the shown recipe
-- ---------------------------------------------------------------------------------------------
local function directoryRow(professionID, recipeID)
    for _, row in ipairs(dir().Recipes(professionID, { catalog = true })) do
        if row.id == recipeID then
            return row
        end
    end
end

-- {id,itemID,name,itemName,profession,materials}: what the request form and the material planner take.
local function recipeOf(professionID, recipeID, row)
    local D = dir()
    local itemID = row and row.itemID or 0
    local name = D.RecipeName(recipeID, itemID, nil)
    local itemName = ''
    if itemID > 0 then
        local item = Z.Items and Z.Items.Get(itemID)
        itemName = type(item) == 'table' and type(item.name) == 'string' and item.name or ''
    end
    return {
        id = recipeID,
        itemID = itemID,
        name = row and row.name or name,
        itemName = itemName,
        profession = L.PROFESSION_NAMES[professionID] or '',
        materials = row and row.materials or '',
    }, row == nil or row.resolved == true
end

local function spellIcon(id)
    local fn = C_Spell and C_Spell.GetSpellTexture or GetSpellTexture
    local icon = A.Call(fn, id)
    if type(icon) == 'number' or type(icon) == 'string' and icon ~= '' then
        return icon
    end
end

local function plannerCopy(recipe)
    local copy = {}
    for k, v in pairs(recipe) do
        copy[k] = v
    end
    return copy
end

-- The shopping list of this recipe and count: the saved one when it still fits, else a new one.
local function savePlan()
    local st = V.state
    local recipe, crafts = st.recipe, tonumber(V.craftsEdit:GetText())
    if not L.ValidRecipe(recipe) then
        return nil, 'Recipe data is unavailable.'
    end
    if not L.Int(crafts, 1, 100000) then
        return nil, 'Craft count must be 1 to 100000.'
    end
    local P = Z.MaterialPlanner
    local existing = P.Get(st.planID)
    if existing and not existing.order and P.Active(existing) and S.sameCraftRecipe(existing.recipe, recipe) and existing.crafts == crafts then
        return existing.id
    end
    local id, err = P.BuildShoppingList(plannerCopy(recipe), crafts)
    if id then
        st.planID = id
    end
    return id, err
end

-- Offers for exactly one missing ingredient: saves the list, selects the ingredient and starts the offer search of
-- the shopping lists (U.RefreshMaterialPlans -> MaterialPlanner.FindOffers). The way back is the existing context.
local function openOffers(itemID)
    local id, err = savePlan()
    if not id then
        U.Message(tr(err or 'Recipe data is unavailable.'))
        return
    end
    U.materialPlanID, U.materialItemID, U.materialFindID = id, itemID, itemID
    U.SetCraftView('materials')
end
V.OpenOffers = openOffers

-- Rows that open offers are list cells; the others stay flat facts.
local function weighMaterials(items)
    for _, item in ipairs(items) do
        if item.click then
            item.display = K.Lines(item.text)
        else
            S.factRows({ item })
        end
    end
    return items
end

-- Own characters with their state: online now, or the last login that is known.
local function ownText(o)
    local name = B.shortName(o.name)
    if o.online then
        return tr('%s (online)', name)
    elseif o.lastSeen then
        return tr('%s (last login %s)', name, S.age(o.lastSeen))
    end
    return tr('%s (offline)', name)
end

-- Figures of a material row in their own columns, from the right edge of the row: missing, available, needed.
local COLUMN_KEYS = { 'missing', 'available', 'needed' }
local function decorateMaterials(view)
    for _, row in ipairs(view.rows) do
        local item = row.zenialItem
        local figures = item and item.columns
        local cells = row.zenialColumns
        if figures and row:IsShown() then
            if not cells then
                cells = {}
                for _, key in ipairs(COLUMN_KEYS) do
                    local fs = row:CreateFontString(nil, 'OVERLAY', 'GameFontHighlightSmall')
                    fs:SetSize(COLUMN_W, 14)
                    fs:SetJustifyH('RIGHT')
                    fs:SetWordWrap(false)
                    cells[key] = fs
                end
                row.zenialColumns = cells
            end
            for index, key in ipairs(COLUMN_KEYS) do
                local fs = cells[key]
                fs:ClearAllPoints()
                fs:SetPoint('RIGHT', row, 'RIGHT', -(8 + (index - 1) * COLUMN_PITCH), -1)
                fs:SetText(figures[key])
                fs:Show()
            end
            T.Tint(cells.missing, 'SetTextColor', figures.short and 'dangerText' or 'text')
            T.Tint(cells.available, 'SetTextColor', 'text')
            T.Tint(cells.needed, 'SetTextColor', 'text')
            row.text:SetWidth(math.max(40, view.width - 46 - 8 - #COLUMN_KEYS * COLUMN_PITCH))
        elseif cells then
            for _, fs in pairs(cells) do
                fs:Hide()
            end
        end
    end
end

-- Runs after every draw of the material list (also after scrolling).
local function decorate(view)
    if not view.zenialRender then
        return
    end
    if view.columnsWrapped ~= view.zenialRender then
        local base = view.zenialRender
        local function wrapped()
            base()
            decorateMaterials(view)
        end
        view.zenialRender, view.columnsWrapped = wrapped, wrapped
    end
    decorateMaterials(view)
end

-- ---------------------------------------------------------------------------------------------
-- Construction
-- ---------------------------------------------------------------------------------------------
local function button(parent, text, width, onClick, variant)
    return T.Button(parent, text, width, BUTTON_HEIGHT, onClick, variant or 'secondary')
end

local function showSlotTooltip(slot)
    local st = V.state
    if not st or not GameTooltip or not GameTooltip.SetOwner then
        return
    end
    GameTooltip:SetOwner(slot, 'ANCHOR_RIGHT')
    if st.recipe.itemID > 0 and GameTooltip.SetItemByID then
        pcall(GameTooltip.SetItemByID, GameTooltip, st.recipe.itemID)
    elseif GameTooltip.SetSpellByID then
        pcall(GameTooltip.SetSpellByID, GameTooltip, st.recipeID)
    elseif GameTooltip.SetText then
        GameTooltip:SetText(st.recipe.name)
    end
    if GameTooltip.Show then
        GameTooltip:Show()
    end
end

-- Tooltip of the recipe item that teaches the recipe.
local function showLearnTooltip(frame)
    local item = frame.recipeItem
    if not item or item <= 0 or not GameTooltip or not GameTooltip.SetOwner or not GameTooltip.SetItemByID then
        return
    end
    GameTooltip:SetOwner(frame, 'ANCHOR_RIGHT')
    pcall(GameTooltip.SetItemByID, GameTooltip, item)
    GameTooltip:Show()
end

-- Tooltip of a crafter: how old the list is and through whom it was reported.
local function showCrafterTooltip(row)
    local c = row.crafter
    if not c or not c.scanAt or not GameTooltip or not GameTooltip.SetOwner then
        return
    end
    GameTooltip:SetOwner(row, 'ANCHOR_RIGHT')
    GameTooltip:SetText(B.shortName(c.name))
    GameTooltip:AddLine(tr('List as of %s', stamp(c.scanAt)), 0.8, 0.8, 0.8, true)
    if c.via then
        local contact = Z.db.contacts[c.via]
        GameTooltip:AddLine(tr('Reported via %s', B.shortName(contact and contact.target or c.via)), 0.8, 0.8, 0.8, true)
    end
    GameTooltip:Show()
end

local function request(c)
    local st = V.state
    if not st or not c.canRequest or not c.requestPeer then
        return
    end
    U.OpenCraftOrderForm({
        recipe = st.recipe,
        peer = c.requestPeer,
        crafter = c.requestPeer ~= c.key and c.key or nil,
        crafts = tonumber(V.craftsEdit:GetText()),
        planID = st.planID,
    })
end

local function createCrafterRow(parent)
    local row = K.Card(parent, 'surface')
    row:EnableMouse(true)
    row:SetScript('OnEnter', showCrafterTooltip)
    row:SetScript('OnLeave', function()
        if GameTooltip and GameTooltip.Hide then
            GameTooltip:Hide()
        end
    end)
    row.dot = K.Dot(row, 'online', 8)
    row.dot:SetPoint('TOPLEFT', 12, -14)
    row.name = K.Text(row, '', 'heading', 'text')
    row.status = K.Text(row, '', 'caption', 'textSoft')
    row.favorite = button(row, tr('Favorite'), BUTTON_FAVORITE, function()
        local c = row.crafter
        local value, err = Z.Social.ToggleFavorite(c.key)
        if value == nil then
            U.Message(tr(err))
        end
        V:RenderCrafters()
    end)
    row.whisper = button(row, tr('Whisper'), BUTTON_WHISPER, function()
        A.Whisper(row.crafter.whisperTarget)
    end)
    row.request = button(row, tr('Request crafting'), BUTTON_REQUEST, function()
        request(row.crafter)
    end, 'primary')
    return row
end

local function fillCrafterRow(row, c, width)
    row.crafter = c
    row:SetSize(width, CRAFTER_ROW - 4)
    T.SetIcon(row.dot, 'dot', c.online and 'online' or 'dim')
    row.name:SetText(B.coloredName(c.name, c.classFile))
    row.name:ClearAllPoints()
    row.name:SetPoint('TOPLEFT', 28, -8)
    row.status:ClearAllPoints()
    row.status:SetPoint('TOPLEFT', 28, -28)
    if c.online then
        row.status:SetText(tr('Online'))
    elseif c.playerOnlineKey then
        row.status:SetText(tr('is online as %s', B.shortName(c.whisperTarget)))
    elseif c.lastSeen then
        row.status:SetText(tr('Offline · last seen %s', S.age(c.lastSeen)))
    else
        row.status:SetText(tr('Offline'))
    end
    if c.guild then
        row.status:SetText(row.status:GetText() .. ' · ' .. tr('Guild'))
    end
    local member = Z.db.contacts[c.key] ~= nil
    row.favorite:SetShown(member)
    row.whisper:SetShown(c.whisperTarget ~= nil)
    row.request:SetShown(c.requestPeer ~= nil)
    row.request:SetEnabled(c.canRequest == true)
    if member then
        T.SetSelected(row.favorite, Z.Social.IsFavorite(c.key) == true)
    end
    local x = width - 8
    for _, entry in ipairs({ { row.request, BUTTON_REQUEST }, { row.whisper, BUTTON_WHISPER }, { row.favorite, BUTTON_FAVORITE } }) do
        if entry[1]:IsShown() then
            x = x - entry[2]
            entry[1]:ClearAllPoints()
            entry[1]:SetPoint('TOPLEFT', x, -12)
            x = x - BUTTON_GAP
        end
    end
    local text = math.max(40, x - 28)
    oneLine(row.name, text, 16)
    oneLine(row.status, text, 14)
end

function V.Create(parent, browser)
    B = browser
    V.parent = parent
    V.head = K.Card(parent, 'surface')
    V.head:SetPoint('TOPLEFT', 0, -HEAD_TOP)
    V.slot = K.ItemSlot(V.head, 40)
    V.slot:SetPoint('TOPLEFT', 12, -12)
    V.slot:SetScript('OnEnter', showSlotTooltip)
    V.name = K.Text(V.head, '', 'heading', 'text')
    V.name:SetPoint('TOPLEFT', 64, -13)
    V.status = K.Text(V.head, '', 'caption', 'textSoft')
    V.status:SetPoint('TOPLEFT', 64, -36)
    V.learn = K.Text(V.head, '', 'caption', 'text')
    V.learn:SetPoint('TOPLEFT', 64, -56)
    V.learnHint = K.Text(V.head, '', 'caption', 'muted')
    V.learnHint:SetPoint('TOPLEFT', 64, -73)
    -- Hover area of the learn line: the tooltip of the recipe item.
    V.learnHit = CreateFrame('Frame', nil, V.head)
    V.learnHit:SetPoint('TOPLEFT', V.learn, 'TOPLEFT', 0, 0)
    V.learnHit:SetSize(10, 16)
    V.learnHit:EnableMouse(true)
    V.learnHit:SetScript('OnEnter', showLearnTooltip)
    V.learnHit:SetScript('OnLeave', function()
        if GameTooltip and GameTooltip.Hide then
            GameTooltip:Hide()
        end
    end)
    -- Left: materials and the own characters.
    V.materialPane = CreateFrame('Frame', nil, parent)
    V.materialHeader = K.SectionHeader(V.materialPane, tr('Materials'))
    V.materialHeader:SetPoint('TOPLEFT', 0, 0)
    V.craftsCaption = K.Text(V.materialPane, tr('Crafts to plan'), 'caption', 'textSoft')
    V.craftsCaption:SetPoint('TOPLEFT', 0, -CONTROLS_TOP)
    V.craftsEdit = B.createEdit(V.materialPane, '')
    V.craftsEdit:SetSize(90, 24)
    V.craftsEdit:SetMaxLetters(6)
    V.craftsEdit:SetPoint('TOPLEFT', 0, -(CONTROLS_TOP + 16))
    V.craftsEdit:SetText('1')
    V.craftsEdit:SetScript('OnTextChanged', function()
        if not V.quiet and V.state then
            V:RefreshMaterials()
        end
    end)
    V.save = button(V.materialPane, tr('Save list'), 130, function()
        local id, err = savePlan()
        U.Message(id and tr('Private shopping list saved.') or tr(err or 'Recipe data is unavailable.'))
        V:RefreshMaterials()
    end)
    V.offers = button(V.materialPane, tr('Offers'), 120, function()
        local id, err = savePlan()
        if not id then
            U.Message(tr(err or 'Recipe data is unavailable.'))
            return
        end
        U.materialPlanID, U.materialFindID = id, nil
        U.materialItemID = V.state.missingItem
        U.SetCraftView('materials')
    end)
    V.materialList = B.createList(V.materialPane)
    V.columnCaptions = {}
    for key, text in pairs({ needed = tr('Required'), available = tr('Available'), missing = tr('Missing') }) do
        local fs = K.Text(V.materialPane, text, 'caption', 'textSoft')
        fs:SetJustifyH('RIGHT')
        fs:SetSize(COLUMN_W, CAPTION)
        fs:Hide()
        V.columnCaptions[key] = fs
    end
    V.bagState = K.Text(V.materialPane, '', 'caption', 'muted')
    V.own = K.Text(V.materialPane, '', 'caption', 'goldText')
    -- Right: the crafters.
    V.crafterPane = CreateFrame('Frame', nil, parent)
    V.crafterHeader = K.SectionHeader(V.crafterPane, tr('Crafters'))
    V.crafterHeader:SetPoint('TOPLEFT', 0, 0)
    V.crafterList = B.createList(V.crafterPane)
    V.crafterEmpty = K.Text(V.crafterPane, tr('No crafters known'), 'caption', 'muted')
    V.crafterEmpty:Hide()
    V.crafterItems = {}
    -- The list follows the scroll offset and the mouse wheel.
    V.crafterList:SetScript('OnVerticalScroll', function(list, offset)
        list.zenialOffset = offset
        list:SetVerticalScroll(offset)
        V:RenderCrafters()
    end)
    if V.crafterList.HookScript then
        V.crafterList:HookScript('OnMouseWheel', function(list)
            list.zenialOffset = list.GetVerticalScroll and list:GetVerticalScroll() or 0
            V:RenderCrafters()
        end)
    end
    return V
end

-- ---------------------------------------------------------------------------------------------
-- Rendering
-- ---------------------------------------------------------------------------------------------
function V:RefreshMaterials()
    local st = self.state
    if not st then
        return
    end
    local P = Z.MaterialPlanner
    local recipe, crafts = st.recipe, tonumber(self.craftsEdit:GetText())
    local validCount = L.Int(crafts, 1, 100000)
    local saved = P.Get(st.planID)
    local result, reason
    if st.nobody or not L.ValidRecipe(recipe) then
        reason = 'Recipe data is unavailable.'
    elseif not validCount then
        reason = 'Craft count must be 1 to 100000.'
    elseif saved and not saved.order and P.Active(saved) and S.sameCraftRecipe(saved.recipe, recipe) and saved.crafts == crafts then
        result = P.Progress(saved.id)
    else
        result, reason = P.Calculate(recipe, crafts, P.ReadInventory())
    end
    local items = {}
    st.missingItem = nil
    for _, row in ipairs(result and result.rows or {}) do
        local summary, details = S.materialRow(row, false)
        local item = { icon = S.itemIcon(row.itemID) or S.NAV_ICONS.crafting, text = summary, tooltip = details }
        if self.materialColumns then
            -- The name stands alone, the figures stand in the columns (an unknown figure is a question mark, never zero).
            item.text = summary:match('^[^\n]*')
            item.columns = {
                needed = tostring(row.needed),
                available = row.allocated ~= nil and tostring(row.allocated) or '?',
                missing = row.missing ~= nil and tostring(row.missing) or '?',
                short = (row.missing or 0) > 0,
            }
        end
        if (row.missing or 0) > 0 then
            -- A missing ingredient opens its own offers; the row is a cell then, not a flat fact.
            local itemID = row.itemID
            if self.materialColumns then
                item.tooltip = details .. '\n' .. tr('Find offers')
            else
                item.text = summary .. ' · ' .. tr('Find offers')
            end
            item.click = function()
                openOffers(itemID)
            end
        end
        items[#items + 1] = item
        if not st.missingItem and (row.missing or 0) > 0 then
            st.missingItem = row.itemID
        end
    end
    if #items == 0 then
        items[1] = { text = tr(reason or result and result.reason or 'Recipe data is unavailable.') }
    end
    -- A recipe with more rows than the pane shows asks for a taller pane (stacked layout) before the rows are set.
    if self.materialRowCount ~= #items then
        self.materialRowCount = #items
        if self.layoutWidth and self.columns == 1 then
            self:Layout(self.layoutWidth, self.layoutHeight)
        end
    end
    local list = self.materialList
    local width, height = list.paneWidth or 100, list.paneHeight or 100
    local rowHeight = self.materialColumns and COLUMN_ROW or MATERIAL_ROW
    list:Fit(width, height, #items * rowHeight)
    list.width, list.height = math.max(1, width - B.GUTTER), height
    S.rows(list, weighMaterials(items), rowHeight)
    decorate(list)
    local inventory = P.ReadInventory()
    self.bagState:SetText(
        not inventory.known and tr('Bag contents could not be read. Unknown is not zero.')
            or type(inventory.at) == 'number' and tr('Bags read at %s.', stamp(inventory.at))
            or tr('Bags read just now.')
    )
    local usable = not st.nobody and L.ValidRecipe(recipe) and validCount and true or false
    self.save:SetEnabled(usable)
    self.offers:SetEnabled(usable)
end

function V:RenderCrafters()
    local list, items = self.crafterList, self.crafterItems
    local rowWidth = math.max(1, (list.paneWidth or 100) - B.GUTTER)
    local height = list.paneHeight or 100
    local offset = list.zenialOffset
    if offset == nil and list.GetVerticalScroll then
        offset = list:GetVerticalScroll()
    end
    offset = math.max(0, math.min(tonumber(offset) or 0, math.max(0, #items * CRAFTER_ROW - height)))
    list.zenialOffset = offset
    local visible = math.min(#items, math.ceil(height / CRAFTER_ROW) + 3)
    local first = math.max(1, math.min(math.floor(offset / CRAFTER_ROW) + 1, #items - visible + 1))
    for slot = 1, visible do
        local index = first + slot - 1
        local row = self.crafterRows[slot]
        if not row then
            row = createCrafterRow(list.child)
            self.crafterRows[slot] = row
        end
        fillCrafterRow(row, items[index], rowWidth)
        row:ClearAllPoints()
        row:SetPoint('TOPLEFT', 0, -(index - 1) * CRAFTER_ROW)
        row:Show()
    end
    for slot = visible + 1, #self.crafterRows do
        self.crafterRows[slot]:Hide()
    end
    T.UpdateScroll(list)
end

-- "Learn: Trainer" or "Learn: [recipe item] from skill N" from the catalogue data; the item data comes from the client
-- (requested once, the page redraws when it arrives).
function V:RefreshLearn(professionID, recipeID)
    local info = Z.CraftGrouping and Z.CraftGrouping.Info(professionID, recipeID)
    self.learn:SetShown(info ~= nil)
    self.learnHint:SetShown(info ~= nil)
    self.learnHit:SetShown(info ~= nil)
    if not info then
        return
    end
    local item = info.recipeItem or 0
    local text
    if item > 0 then
        local data = Z.CraftGrouping.ItemData(item)
        local name = data and (data.link or data.name) or tr('Recipe')
        text = (info.recipeRank or 0) > 0 and tr('Learn: %s from skill %d', name, info.recipeRank) or tr('Learn: %s', name)
    else
        text = tr('Learn: Trainer')
    end
    self.learn:SetText(text)
    self.learnHint:SetText(tr('Locations in ZENIAL Companion under Recipes'))
    self.learnHit.recipeItem = item
    self.learnHit:SetWidth(math.max(10, math.min(self.learn:GetStringWidth() or 10, (self.head:GetWidth() or 300) - 76)))
    oneLine(self.learn, (self.head:GetWidth() or 300) - 76, 14)
    oneLine(self.learnHint, (self.head:GetWidth() or 300) - 76, 14)
end

function V:RefreshCrafters(professionID, recipeID)
    local items, own = {}, {}
    local known, reachable = 0, 0
    for _, c in ipairs(dir().Crafters(professionID, recipeID)) do
        known = known + 1
        if c.own then
            own[#own + 1] = c
            if c.online then
                reachable = reachable + 1
            end
        else
            items[#items + 1] = c
            if c.whisperTarget then
                reachable = reachable + 1
            end
        end
    end
    table.sort(own, function(a, b)
        return string.lower(a.name) < string.lower(b.name)
    end)
    -- Recipe knowledge, reachability and stock are three states: this line names the first two, the material rows the third.
    self.status:SetText(known == 0 and tr('No crafter known') or tr('Known by %d · %d reachable · %d offline', known, reachable, known - reachable))
    self.crafterItems = items
    self.crafterHeader:SetCount(#items)
    self.crafterEmpty:SetShown(#items == 0)
    local list = self.crafterList
    list:Fit(list.paneWidth or 100, list.paneHeight or 100, #items * CRAFTER_ROW)
    self:RenderCrafters()
    self.own:SetShown(#own > 0)
    if #own > 0 then
        local texts = {}
        for i, o in ipairs(own) do
            texts[i] = ownText(o)
        end
        self.own:SetText(tr('My characters: %s', table.concat(texts, ', ')))
    end
end

-- Places the panes: side by side from WIDE on, else the materials above the crafters.
function V:Layout(width, height)
    self.layoutWidth, self.layoutHeight = width, height
    local top = HEAD_TOP + HEAD_HEIGHT + 8
    local available = math.max(120, height - top)
    local materialWidth, materialHeight, crafterX, crafterY, crafterWidth, crafterHeight
    if width >= WIDE then
        self.columns = 2
        materialWidth = math.floor((width - GAP) * 0.42)
        materialHeight = available
        crafterX, crafterY = materialWidth + GAP, top
        crafterWidth, crafterHeight = width - crafterX, available
        self.materialColumns = materialWidth >= COLUMNS_MIN
    else
        self.columns = 1
        materialWidth = width
        -- Stacked panes keep the material rows with their text; the columns belong to the side-by-side layout.
        self.materialColumns = false
        -- The materials get the height of their rows (the crafters keep room for two rows); with few rows the old half.
        local wanted = LIST_TOP + (self.materialRowCount or 0) * MATERIAL_ROW + 2 * FOOT
        materialHeight = math.max(STACK_MIN, math.min(math.max(STACK_MAX, wanted), math.floor(available * 0.5)), math.min(wanted, available - GAP - CRAFTER_MIN))
        crafterX, crafterY = 0, top + materialHeight + GAP
        crafterWidth, crafterHeight = width, math.max(80, height - crafterY)
    end
    self.head:SetSize(width, HEAD_HEIGHT)
    oneLine(self.name, width - 64 - 12, 18)
    oneLine(self.status, width - 64 - 12, 14)
    self.materialPane:ClearAllPoints()
    self.materialPane:SetPoint('TOPLEFT', 0, -top)
    self.materialPane:SetSize(materialWidth, materialHeight)
    self.materialHeader:SetWidth(materialWidth)
    local buttonWidth = math.max(80, math.min(130, math.floor((materialWidth - 108) / 2)))
    self.save:SetWidth(buttonWidth)
    self.save:ClearAllPoints()
    self.save:SetPoint('TOPLEFT', 100, -(CONTROLS_TOP + 14))
    self.offers:SetWidth(buttonWidth)
    self.offers:ClearAllPoints()
    self.offers:SetPoint('TOPLEFT', 100 + buttonWidth + BUTTON_GAP, -(CONTROLS_TOP + 14))
    local list = self.materialList
    local listTop = LIST_TOP + (self.materialColumns and CAPTION or 0)
    list.paneWidth, list.paneHeight = materialWidth, math.max(40, materialHeight - listTop - 2 * FOOT)
    list:ClearAllPoints()
    list:SetPoint('TOPLEFT', 0, -listTop)
    -- Column captions stand over the figures, at the right edge of the rows.
    for index, key in ipairs({ 'missing', 'available', 'needed' }) do
        local caption = self.columnCaptions[key]
        caption:SetShown(self.materialColumns == true)
        caption:ClearAllPoints()
        caption:SetPoint('TOPRIGHT', self.materialPane, 'TOPLEFT', materialWidth - B.GUTTER - 8 - (index - 1) * COLUMN_PITCH, -LIST_TOP)
    end
    self.bagState:ClearAllPoints()
    self.bagState:SetPoint('TOPLEFT', 0, -(listTop + list.paneHeight + 4))
    oneLine(self.bagState, materialWidth, 14)
    self.own:ClearAllPoints()
    self.own:SetPoint('TOPLEFT', 0, -(listTop + list.paneHeight + 4 + FOOT))
    oneLine(self.own, materialWidth, 14)
    self.crafterPane:ClearAllPoints()
    self.crafterPane:SetPoint('TOPLEFT', crafterX, -crafterY)
    self.crafterPane:SetSize(crafterWidth, crafterHeight)
    self.crafterHeader:SetWidth(crafterWidth)
    local crafters = self.crafterList
    crafters.paneWidth, crafters.paneHeight = crafterWidth, math.max(40, crafterHeight - FOOT - 4)
    crafters:ClearAllPoints()
    crafters:SetPoint('TOPLEFT', 0, -(FOOT + 4))
    self.crafterEmpty:ClearAllPoints()
    self.crafterEmpty:SetPoint('TOPLEFT', 4, -(FOOT + 14))
end

function V:Refresh(width, height)
    local st = self.state
    if not st then
        return
    end
    local row = directoryRow(st.professionID, st.recipeID)
    local recipe, resolved = recipeOf(st.professionID, st.recipeID, row)
    st.recipe, st.resolved = recipe, resolved
    st.nobody = row ~= nil and row.nobody == true
    self:Layout(width, height)
    self.name:SetText(recipe.name)
    local profession = dir().Professions()
    local icon = S.itemIcon(recipe.itemID)
    icon = icon and icon.file or spellIcon(st.recipeID)
    if not icon then
        for _, p in ipairs(profession) do
            if p.id == st.professionID then
                icon = p.icon
            end
        end
    end
    self.slot:SetItem({ itemID = recipe.itemID > 0 and recipe.itemID or nil, icon = icon })
    self:RefreshMaterials()
    self:RefreshCrafters(st.professionID, st.recipeID)
    self:RefreshLearn(st.professionID, st.recipeID)
end

function V:Show(professionID, recipeID)
    self.state = { professionID = professionID, recipeID = recipeID }
    self.quiet = true
    self.craftsEdit:SetText('1')
    self.quiet = false
    self.materialList.zenialOffset = nil
    self.crafterList.zenialOffset = nil
    if self.crafterList.SetVerticalScroll then
        self.crafterList:SetVerticalScroll(0)
    end
end

function V:Hide()
    self.state = nil
    if GameTooltip and GameTooltip.Hide then
        GameTooltip:Hide()
    end
end

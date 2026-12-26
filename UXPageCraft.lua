local Z = ZenialCommunity
local U = Z.UI
local L = Z.Logic
local T = Z.Theme
local S = U.Shared
local tr = S.tr
local label, button, edit, checkbox = S.label, S.button, S.edit, S.checkbox
local list, panel, craftStatusText, setCraftFeedback = S.list, S.panel, S.craftStatusText, S.setCraftFeedback
local refreshCraftOrders = S.refreshCraftOrders

-- Lists that only show facts (nothing clickable) are text blocks without a sunken well (D-23).
local function infoList(view)
    return Z.Kit and Z.Kit.InfoBlock(view) or view
end

function S.createCraftPage(f)
    local p = U.pages[2]
    local K = Z.Kit
    local metrics = K.TabMetrics
    -- Sub menu of the page; the craft requests carry a second row under it (shopping lists included).
    U.craftTabs = K.Tabs(p, {
        { key = 'search', label = tr('Professions') },
        { key = 'orders', label = tr('Craft requests') },
        { key = 'mine', label = tr('Meine Berufe') },
    }, function(key)
        U.SetCraftView(key)
    end)
    U.craftTabs:SetPoint('TOPLEFT', 0, 0)
    U.craftSearchTab, U.craftOrdersTab, U.craftMineTab = U.craftTabs.buttons.search, U.craftTabs.buttons.orders, U.craftTabs.buttons.mine
    U.craftOrderTabs = K.Tabs(p, {
        { key = 'all', label = tr('All requests') },
        { key = 'incoming', label = tr('Incoming requests') },
        { key = 'outgoing', label = tr('Outgoing requests') },
        { key = 'lists', label = tr('Shopping lists') },
    }, function(key)
        U.SetCraftOrderFilter(key)
    end)
    U.craftOrderTabs:SetPoint('TOPLEFT', 0, -(metrics.rowHeight + metrics.contentGap))
    U.craftOrderTabs.zenialOwnLayout = true -- the page action in this row is placed by U.LayoutCraftTabs
    U.craftOrderTabs:Select(nil)
    U.craftOrderTabs:Hide()
    U.craftFilterAll, U.craftFilterIncoming = U.craftOrderTabs.buttons.all, U.craftOrderTabs.buttons.incoming
    U.craftFilterOutgoing, U.craftFilterLists = U.craftOrderTabs.buttons.outgoing, U.craftOrderTabs.buttons.lists
    -- Action at the right end of the second row.
    U.craftAllLists = button(U.craftOrderTabs, tr('All shopping lists'), 0, 0, 200, function()
        U.SetCraftView('materials')
    end)
    U.craftAllLists.zenialOwnLayout = true
    U.craftAllLists:ClearAllPoints()
    U.craftAllLists:SetPoint('TOPRIGHT', U.craftOrderTabs, 'TOPRIGHT', 0, -metrics.actionY)
    U.craftOrderFilter = 'all'
    U.craftBrowseFrame = CreateFrame('Frame', nil, p)
    U.craftBrowseFrame:SetPoint('TOPLEFT', 0, -40)
    U.craftBrowseFrame:SetSize(856, 500)
    if U.CraftBrowse then U.CraftBrowse.Create(U.craftBrowseFrame) end
    -- The request form covers the area of the professions browser; it is opened with U.OpenCraftOrderForm.
    U.craftOrderForm = panel(U.craftBrowseFrame)
    U.craftOrderForm.zenialOwnLayout = true
    U.craftOrderForm:ClearAllPoints()
    U.craftOrderForm:SetPoint('TOPLEFT', U.craftBrowseFrame, 'TOPLEFT', 0, 0)
    U.craftOrderForm:SetPoint('BOTTOMRIGHT', U.craftBrowseFrame, 'BOTTOMRIGHT', 0, 0)
    U.craftOrderForm:SetFrameLevel(U.craftBrowseFrame:GetFrameLevel() + 20)
    U.craftOrderTitle = label(U.craftOrderForm, tr('|cffffd36bHERSTELLUNG ANFRAGEN|r'), 16, 0, 824, 'GameFontNormalLarge')
    U.craftOrderContextText = label(U.craftOrderForm, '', 16, -28, 824, 'GameFontHighlightSmall')
    U.craftOrderContextText:SetHeight(24)
    U.craftOrderQuantity = edit(U.craftOrderForm, tr('Gewünschte Stückzahl'), 16, -56, 190, 6)
    U.craftOrderTip = edit(U.craftOrderForm, tr('Trinkgeld in Gold'), 220, -56, 190, 10)
    U.craftOrderMaterials = checkbox(U.craftOrderForm, tr('Materialien werden gestellt'), 432, -78, 300)
    U.craftOrderMaterials.text:SetHeight(32)
    U.craftMaterialCount = edit(U.craftOrderForm, tr('Crafts for material planning'), 16, -116, 190, 6)
    U.craftMaterialCount:SetText('1')
    U.craftMaterialCount:SetScript('OnTextChanged', U.RefreshCraftIngredients)
    U.craftYieldNote = label(
        U.craftOrderForm,
        tr('Set craft count explicitly; recipe yield is unknown.') .. '\n' .. tr('Ingredient list completeness is unverified.'),
        220,
        -126,
        560,
        'GameFontHighlightSmall'
    )
    U.craftYieldNote:SetHeight(40)
    U.craftIngredientTitle = label(U.craftOrderForm, tr('Ingredients per craft'), 16, -164, 824, 'GameFontNormal')
    U.craftIngredientList = infoList(list(U.craftOrderForm, 16, -184, 792, 58))
    U.craftShoppingSave = button(U.craftOrderForm, tr('Save shopping list'), 16, -250, 220, function()
        local id, err = U.SaveCraftShopping()
        U.Message(id and tr('Private shopping list saved.') or err)
        U.RefreshCraftIngredients()
    end)
    U.craftShoppingOpen = button(U.craftOrderForm, tr('Open shopping lists'), 250, -250, 220, function()
        local id, err = U.SaveCraftShopping()
        if id then
            U.materialPlanID = id
            U.materialItemID = nil
            U.craftOrderForm:Hide()
            U.SetCraftView('materials')
        else
            U.Message(err)
        end
    end)
    U.craftOrderNote = edit(U.craftOrderForm, tr('Notiz (optional)'), 490, -250, 330, 192, true)
    U.craftOrderNote:SetHeight(50)
    U.craftOrderSend = button(U.craftOrderForm, tr('Anfrage senden'), 16, -326, 220, function()
        local quantity = tonumber(U.craftOrderQuantity:GetText())
        local gold = (U.craftOrderTip:GetText() or ''):gsub(',', '.')
        local tip = tonumber(gold)
        if not L.Int(quantity, 1, 100000) or not tip or tip ~= tip or tip < 0 or tip > 214748.3646 then
            U.Message(tr('Stückzahl oder Trinkgeld ist ungültig.'))
            return
        end
        local id, err = Z.CraftOrders.Create(
            U.craftOrderContext and U.craftOrderContext.peer,
            U.craftOrderContext and U.craftOrderContext.recipe,
            quantity,
            U.craftOrderMaterials:GetChecked(),
            math.floor(tip * 10000 + 0.5),
            U.craftOrderNote:GetText(),
            U.craftOrderContext and U.craftOrderContext.crafter
        )
        if id then
            local planID, planError = U.SaveCraftShopping()
            if planID then
                local ok, reason = Z.MaterialPlanner.AttachToOrder(planID, Z.CraftOrders.orders[id])
                if not ok then
                    planError = reason
                end
            end
            U.craftOrderForm:Hide()
            U.craftOrderID = id
            U.SetCraftView('orders')
            if planError then
                U.Message(tr('Order sent; shopping list could not be saved: ') .. tr(planError))
            end
        else
            U.Message(err)
        end
    end, 'primary')
    U.craftOrderCancel = button(U.craftOrderForm, tr('Abbrechen'), 250, -326, 220, function()
        U.craftOrderForm:Hide()
    end)
    -- Dialog head around the title; the request context moves into the band, right of the title. The form's
    -- other controls start below the 44 px band already.
    K.DialogHeader(U.craftOrderForm, U.craftOrderTitle, function()
        U.craftOrderForm:Hide()
    end)
    function U.LayoutCraftOrderForm()
        U.craftOrderForm:ClearAllPoints()
        U.craftOrderForm:SetPoint('TOPLEFT', U.craftBrowseFrame, 'TOPLEFT', 0, 0)
        U.craftOrderForm:SetPoint('BOTTOMRIGHT', U.craftBrowseFrame, 'BOTTOMRIGHT', 0, 0)
        -- The shared form layout places the title again on its own baseline; the head positions it last.
        local header = U.craftOrderForm.zenialDialogHeader
        if header then
            header:SetSubtitle('')
            local context = U.craftOrderContextText
            context:ClearAllPoints()
            local formWidth = U.craftOrderForm:GetWidth()
            formWidth = type(formWidth) == 'number' and formWidth > 0 and formWidth or 856
            local x = math.max(260, formWidth - 44 - 480)
            context:SetPoint('TOPLEFT', x, -15)
            U.craftOrderTitle:SetWidth(x - 16 - 8)
            context:SetWidth(formWidth - 44 - x)
            context:SetHeight(16)
            context:SetJustifyH('RIGHT')
            if context.SetWordWrap then
                context:SetWordWrap(false)
            end
        end
    end
    U.LayoutCraftOrderForm()
    U.craftOrderForm:Hide()
    -- A request for a crafter on another character of the player is only sent once account requests are supported.
    function U.RefreshCraftOrderSend()
        local context = U.craftOrderContext
        local blocked = context and context.crafter and context.crafter ~= context.peer
            and not (Z.CraftOrders and Z.CraftOrders.SupportsAccount == true)
        U.craftOrderSend:SetEnabled(not blocked)
    end
    U.craftOrderForm:HookScript('OnShow', U.RefreshCraftOrderSend)
    -- Opens the form for {recipe, peer, crafter, crafts, planID}: the recipe {id,itemID,name,itemName,profession,
    -- materials}, the contact that receives the request, the crafter's character when it differs from the contact,
    -- and optionally the craft count and the shopping list the caller already holds.
    function U.OpenCraftOrderForm(spec)
        if type(spec) ~= 'table' or not L.ValidRecipe(spec.recipe) or type(spec.peer) ~= 'string' or spec.peer == '' then
            return false
        end
        U.Navigation.DiscardContext()
        local recipe = {}
        for k, v in pairs(spec.recipe) do
            recipe[k] = v
        end
        local crafts = tonumber(spec.crafts)
        local saved = Z.MaterialPlanner.Get(spec.planID)
        U.craftOrderContext = { peer = spec.peer, recipe = recipe, crafter = spec.crafter }
        if saved and not saved.order and Z.MaterialPlanner.Active(saved) and saved.recipe.id == recipe.id
            and saved.recipe.itemID == recipe.itemID and saved.crafts == crafts then
            U.craftOrderContext.planID = saved.id
        end
        local c = Z.db.contacts[spec.peer]
        U.craftOrderContextText:SetText(Z.T('Request from %s: %s', c and c.target or spec.peer, recipe.name))
        U.craftMaterialCount:SetText(L.Int(crafts, 1, 100000) and tostring(crafts) or '1')
        U.LayoutCraftOrderForm()
        U.craftOrderForm:Show()
        U.RefreshCraftOrderSend()
        U.craftOrderQuantity:SetText('1')
        U.craftOrderTip:SetText('0')
        U.craftOrderNote:SetText('')
        U.craftOrderMaterials:SetChecked(false)
        U.RefreshCraftIngredients()
        U.Navigation.Pristine('craftOrderForm')
        return true
    end
    for _, field in ipairs({ U.craftOrderQuantity, U.craftMaterialCount, U.craftOrderTip, U.craftOrderNote }) do
        field:SetScript('OnEscapePressed', function(self)
            self:ClearFocus()
            U.craftOrderForm:Hide()
        end)
    end
    U.craftMineFrame = CreateFrame('Frame', nil, p)
    U.craftMineFrame:SetPoint('TOPLEFT', 0, -40)
    U.craftMineFrame:SetSize(856, 414)
    label(U.craftMineFrame, '|cffffd36bMEINE BERUFE|r', 12, -8, 350, 'GameFontNormalLarge')
    U.craftScanStatus = label(U.craftMineFrame, craftStatusText(), 12, -38, 800, 'GameFontHighlight')
    U.craftScanStatus:SetHeight(58)
    U.craftNotice = CreateFrame('Frame', nil, U.craftMineFrame, BackdropTemplateMixin and 'BackdropTemplate' or nil)
    U.craftNotice:SetPoint('TOPLEFT', 0, -102)
    U.craftNotice:SetSize(820, 124)
    if T then
        T.Panel(U.craftNotice, 'inset')
    end
    -- The translated warning carries its own colour code; the words stay, the colour comes from the palette.
    local warning = tr('|cffff5555WICHTIG: DAS PASSENDE BERUFSFENSTER MUSS GEÖFFNET SEIN|r')
    if Z.Kit then
        warning = Z.Kit.Paint('dangerText', (warning:gsub('|c%x%x%x%x%x%x%x%x', ''):gsub('|r', '')))
    end
    label(U.craftNotice, warning, 14, -12, 790, 'GameFontNormalLarge')
    local scanHelp = label(
        U.craftNotice,
        tr(
            'Öffne dein eigenes WoW-Berufsfenster und lasse die Rezeptliste sichtbar. ZenialCommunity scannt dann automatisch. Ist die vollständige ungefilterte Liste nicht sicher verfügbar, werden erkannte Rezepte nur ergänzt und nichts aus dem letzten vollständigen Stand gelöscht.'
        ),
        14,
        -42,
        790,
        'GameFontHighlight'
    )
    scanHelp:SetHeight(70)
    button(U.craftMineFrame, tr('Berufe scannen'), 0, -242, 180, function()
        local data, msg = Z.ProfessionScan.RefreshProfessions(true)
        U.Message(msg)
        U.SetCraftView('mine')
        setCraftFeedback(msg, data == true)
    end, 'primary')
    button(U.craftMineFrame, tr('Jetzt erneut prüfen'), 192, -242, 220, function()
        local ok, msg = Z.ProfessionScan.Request()
        U.Message(msg)
        U.SetCraftView('mine')
        setCraftFeedback(msg, ok)
    end)
    U.craftScanFeedback = label(
        U.craftMineFrame,
        tr('Der automatische Scan wartet auf ein eigenes geöffnetes Berufsfenster.'),
        0,
        -286,
        820,
        'GameFontHighlight'
    )
    U.craftScanFeedback:SetHeight(72)
    U.craftMineFrame:Hide()
    U.craftOrdersFrame = CreateFrame('Frame', nil, p)
    U.craftOrdersFrame:SetPoint('TOPLEFT', 0, -(2 * (metrics.rowHeight + metrics.contentGap)))
    U.craftOrdersFrame:SetSize(856, 376)
    U.craftOrderCount = label(U.craftOrdersFrame, tr('0 Aufträge'), 0, 0, 220, 'GameFontNormal')
    U.craftShowCompleted = checkbox(U.craftOrdersFrame, 'Show completed', 235, 2, 235, refreshCraftOrders)
    U.craftShowCompleted:SetChecked(false)
    U.craftOrderList = list(U.craftOrdersFrame, 0, -28, 470, 365)
    U.craftOrderDetail = label(U.craftOrdersFrame, tr('Wähle einen Herstellungsauftrag aus.'), 495, -28, 345, 'GameFontHighlight')
    U.craftOrderDetail:SetHeight(220)
    U.craftOrderButtons = {
        button(U.craftOrdersFrame, '', 495, -270, 165, function() end, 'primary'),
        button(U.craftOrdersFrame, '', 670, -270, 150, function() end, 'danger'),
    }
    for _, b in ipairs(U.craftOrderButtons) do
        b:Hide()
    end
    U.craftOrderPlan = button(U.craftOrdersFrame, tr('Material planning'), 495, -315, 325, function()
        local order = Z.CraftOrders.orders[U.craftOrderID] or Z.db.craftOrderHistory[U.craftOrderID]
        U.OpenOrderMaterials(order)
    end)
    U.craftOrderPlan:SetEnabled(false)
    -- Only offered by refreshCraftOrders for an own order the crafter can no longer close (CraftOrders.CanAbandon).
    U.craftOrderAbandon = button(U.craftOrdersFrame, tr('Give up order'), 495, -347, 325, function() end, 'danger')
    U.craftOrderAbandon:Hide()
    U.craftOrdersFrame:Hide()
    U.craftView = 'search'
    U.materialOrderForm = panel(U.frame)
    U.materialOrderForm:ClearAllPoints()
    U.materialOrderForm:SetPoint('CENTER', U.frame, 'CENTER', 0, 0)
    U.materialOrderForm:SetSize(520, 270)
    U.materialOrderTitle = label(U.materialOrderForm, tr('Material planning'), 16, -16, 480, 'GameFontNormalLarge')
    if Z.Kit then
        Z.Kit.DialogHeader(U.materialOrderForm, U.materialOrderTitle, function()
            U.materialOrderForm:Hide()
        end)
    end
    U.materialOrderText = label(U.materialOrderForm, '', 16, -48, 480, 'GameFontHighlightSmall')
    U.materialOrderText:SetHeight(80)
    U.materialOrderCount = edit(U.materialOrderForm, tr('Crafts for material planning'), 16, -140, 240, 6)
    U.materialOrderSave = button(U.materialOrderForm, tr('Save shopping list'), 16, -220, 240, function()
        local ref = U.materialOrderRef
        local order = ref and Z.CraftOrders.Get(ref.id, ref.peer, ref.direction)
        if not order or order.createdAt ~= ref.createdAt then
            U.Message(tr('Order is unavailable.'))
            return
        end
        local existing = Z.MaterialPlanner.ForOrder(order)
        local id, err = existing and existing.id
        if not id then
            id, err = Z.MaterialPlanner.BuildShoppingList(Z.MaterialPlanner.RecipeForOrder(order), tonumber(U.materialOrderCount:GetText()))
        end
        if id then
            local ok, reason = Z.MaterialPlanner.AttachToOrder(id, order)
            if ok then
                U.materialPlanID = id
                U.materialItemID = nil
                U.materialOrderForm:Hide()
                U.SetCraftView('materials')
            else
                U.Message(reason)
            end
        else
            U.Message(err)
        end
    end)
    U.materialOrderCancel = button(U.materialOrderForm, tr('Cancel'), 270, -220, 220, function()
        U.materialOrderForm:Hide()
    end)
    U.materialOrderForm:Hide()
    U.materialPlanFrame = CreateFrame('Frame', nil, p)
    U.materialPlanFrame:SetPoint('TOPLEFT', 0, -(2 * (metrics.rowHeight + metrics.contentGap)))
    U.materialPlanFrame:SetSize(856, 376)
    U.materialPlanFrame.zenialOwnLayout = true -- placed by U.LayoutMaterialPlans, not by the generic page layout
    U.materialStoreState = label(U.materialPlanFrame, '', 0, -4, 240, 'GameFontHighlightSmall')
    U.materialStoreState:SetHeight(64)
    U.materialPlanList = list(U.materialPlanFrame, 0, -74, 216, 242)
    U.materialDetail = infoList(list(U.materialPlanFrame, 270, -4, 546, 88))
    U.materialIngredients = list(U.materialPlanFrame, 270, -102, 546, 126)
    U.materialRecheck = button(U.materialPlanFrame, tr('Recheck'), 0, -330, 112, function()
        U.RefreshMaterialPlans(true)
    end)
    U.materialDelete = button(U.materialPlanFrame, tr('Delete list'), 124, -330, 112, function()
        if Z.MaterialPlanner.Delete(U.materialPlanID) then
            U.materialPlanID = nil
            U.materialItemID = nil
            U.RefreshMaterialPlans()
        end
    end, 'danger')
    U.materialContinue = button(U.materialPlanFrame, tr('Continue craft request'), 0, -368, 236, function()
        local plan = Z.MaterialPlanner.Get(U.materialPlanID)
        if plan and not plan.order and U.craftOrderContext and U.craftOrderContext.planID == plan.id then
            U.SetCraftView('search')
            U.craftOrderForm:Show()
            U.RefreshCraftIngredients()
            U.Navigation.Pristine('craftOrderForm', { '1', '1', '0', '', false })
        elseif plan and not plan.order then
            local token, planID = U.Navigation.ActiveContext('craft')
            if token and planID == plan.id then
                U.Navigation.Return(token)
            end
        end
    end)
    U.materialMark = button(U.materialPlanFrame, tr('Mark acquired'), 270, -239, 220, function()
        local plan = Z.MaterialPlanner.Get(U.materialPlanID)
        local result = plan and Z.MaterialPlanner.Progress(plan.id)
        local ingredient
        for _, row in ipairs(result and result.rows or {}) do
            if row.itemID == U.materialItemID then
                ingredient = row
            end
        end
        if ingredient then
            local ok, err = Z.MaterialPlanner.UpdateProgress(plan.id, ingredient.itemID, ingredient.manual > 0 and 0 or ingredient.needed)
            if not ok then
                U.Message(err)
            end
        end
        U.RefreshMaterialPlans()
    end)
    U.materialFind = button(U.materialPlanFrame, tr('Find offers'), 502, -239, 230, function()
        U.materialFindID = U.materialItemID
        U.RefreshMaterialPlans(true)
    end)
    U.materialOfferState = label(U.materialPlanFrame, '', 270, -264, 570, 'GameFontHighlightSmall')
    U.materialOfferState:SetHeight(30)
    U.materialOffers = list(U.materialPlanFrame, 270, -296, 546, 64)
    U.materialPlanFrame:Hide()

    -- Shopping lists fill the page: plans and their buttons on the left, the head, the ingredients and the offers
    -- stacked on the right, the way back at the bottom right. Nothing is stretched past the buttons.
    local GAP, ROW = 8, 26
    local function put(view, x, y, w, h, isList)
        view:ClearAllPoints()
        view:SetPoint('TOPLEFT', x, -y)
        view:SetWidth(w)
        view:SetHeight(h)
        if isList then
            view.width, view.height = w - 24, h
            view.child:SetWidth(w - 24)
            if view.zenialRender then
                view.zenialRender()
            end
        end
    end
    -- Fits both tab rows to the page; the page action of the second row ends at its right edge.
    function U.LayoutCraftTabs()
        local width = U.pages[2]:GetWidth()
        width = type(width) == 'number' and width > 0 and width or 856
        U.craftTabs:Fit(width)
        U.craftOrderTabs:Fit(width, U.craftAllLists:GetWidth() + 12)
    end
    function U.LayoutMaterialPlans()
        U.LayoutCraftTabs() -- runs with every layout of the craft page, like this function
        local frame = U.materialPlanFrame
        if not frame then
            return
        end
        local page = U.pages[2]
        local pageWidth, pageHeight = page:GetWidth(), page:GetHeight()
        pageWidth = type(pageWidth) == 'number' and pageWidth > 0 and pageWidth or 856
        pageHeight = type(pageHeight) == 'number' and pageHeight > 0 and pageHeight or 456
        local W, H = pageWidth, math.max(300, pageHeight - 2 * (metrics.rowHeight + metrics.contentGap) - 4)
        frame:SetSize(W, H)
        -- Left column: the plans, below them two button rows.
        local LW = math.max(230, math.min(340, math.floor(W * 0.3)))
        local half = math.floor((LW - GAP) / 2)
        put(U.materialStoreState, 0, 0, LW, 30)
        local listTop = 34
        local listBottom = H - 2 * ROW - 2 * GAP
        put(U.materialPlanList, 0, listTop, LW, math.max(60, listBottom - listTop), true)
        put(U.materialRecheck, 0, H - 2 * ROW - GAP, half, ROW)
        put(U.materialDelete, half + GAP, H - 2 * ROW - GAP, LW - half - GAP, ROW)
        put(U.materialContinue, 0, H - ROW, LW, ROW)
        -- Right column.
        local x, RW = LW + 16, W - LW - 16
        local content = 0
        for _, item in ipairs(U.materialDetail.zenialItems or {}) do
            content = content + (item.height or U.materialDetail.zenialRowHeight or 36)
        end
        local head = math.max(40, content)
        put(U.materialDetail, x, 0, RW, head, true)
        local hint = U.materialOfferState:GetStringHeight()
        hint = math.min(32, math.max(14, type(hint) == 'number' and hint or 14))
        local free = H - (head + GAP + GAP + ROW + 6 + hint + 4 + GAP + ROW)
        local ingredients = math.max(62, math.floor(free * 0.55))
        local offers = free - ingredients
        if offers < 48 then
            offers = 48
            ingredients = math.max(62, free - offers)
        end
        local y = head + GAP
        put(U.materialIngredients, x, y, RW, ingredients, true)
        y = y + ingredients + GAP
        local buttonWidth = math.min(220, math.floor((RW - GAP) / 2))
        put(U.materialMark, x, y, buttonWidth, ROW)
        put(U.materialFind, x + buttonWidth + GAP, y, buttonWidth, ROW)
        y = y + ROW + 6
        put(U.materialOfferState, x, y, RW, hint)
        y = y + hint + 4
        put(U.materialOffers, x, y, RW, offers, true)
        if U.materialBackOrders then
            put(U.materialBackOrders, W - 220, H - ROW, 220, ROW)
        end
    end
    U.LayoutMaterialPlans()
end

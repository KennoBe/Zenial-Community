local Z = ZenialCommunity
local U = Z.UI
local L = Z.Logic
local A = Z.Adapter
local S = U.Shared
local T = Z.Theme
local tr = S.tr
local ORDER_TERMINAL, MAIN_TAB_NAMES, roleName, activityName = S.ORDER_TERMINAL, S.MAIN_TAB_NAMES, S.roleName, S.activityName

local function ownID(kind)
    local e = kind == 'group' and Z.db.lfg[1] or kind == 'quest' and Z.db.quest
    if e and (not e.expires or e.expires > A.Now()) then
        return e.id
    end
end
local function counts(kind)
    return L.ApplicationCounts(Z.db, kind, ownID(kind))
end
local function badge(control, count, minimap)
    if not control then
        return
    end
    if not control.noticeIcon then
        local f = CreateFrame('Frame', nil, control, BackdropTemplateMixin and 'BackdropTemplate' or nil)
        control.noticeIcon = f
        f:SetFrameLevel(control:GetFrameLevel() + 2)
        f:EnableMouse(false)
        -- Flat counter pill in the danger tone (palette keys only).
        if T and T.Panel then
            T.Panel(f, 'surface')
            T.Tint(f, 'SetBackdropColor', 'danger')
            T.Tint(f, 'SetBackdropBorderColor', 'dangerText', 0.55)
        elseif f.SetBackdrop then
            f:SetBackdrop({ bgFile = 'Interface\\Tooltips\\UI-Tooltip-Background', edgeFile = 'Interface\\Tooltips\\UI-Tooltip-Border', tile = true, tileSize = 16, edgeSize = 8, insets = { left = 3, right = 3, top = 3, bottom = 3 } })
            f:SetBackdropColor(0.45, 0.045, 0.025, 1)
            f:SetBackdropBorderColor(1, 0.76, 0.28, 1)
        end
        f.text = f:CreateFontString(nil, 'OVERLAY', 'GameFontNormalSmall')
        f.text:SetPoint('CENTER')
        f.text:SetJustifyH('CENTER')
        f.text:SetJustifyV('MIDDLE')
        if T and T.Tint then
            T.Tint(f.text, 'SetTextColor', 'white')
        else
            f.text:SetTextColor(1, 0.96, 0.82, 1)
        end
        if minimap then
            U.minimapBadge = f.text
        end
    end
    local f = control.noticeIcon
    control.unreadCount = count
    -- Restyle only when something the layout depends on has changed: the count, the control's size, variant,
    -- caption insets, font state and the placement of the caption (which a skin pass may have reset).
    local sidebar = control:GetParent() == U.sidebar
    local font = control.GetFontString and control:GetFontString()
    local width = count > 99 and 28 or 20
    local state = control.zenialBadgeState
    if not state then
        state = {}
        control.zenialBadgeState = state
    end
    local controlWidth = control.GetWidth and control:GetWidth()
    local captionRight = count > 0 and -width - 14 or -(control.zenialTextRight or 8)
    local placed = not sidebar or not font or (font.GetPoint and font.GetNumPoints and font:GetNumPoints() == 2 and select(4, font:GetPoint(2)) == captionRight)
    if placed and state.count == count and state.minimap == minimap and state.sidebar == sidebar and state.width == controlWidth
        and state.variant == control.zenialVariant and state.inset == control.zenialTextInset and state.right == control.zenialTextRight
        and state.fontSize == control.zenialFontSize and state.fontSignature == control.zenialFontSignature and state.font == font then
        return
    end
    state.count, state.minimap, state.sidebar, state.width = count, minimap, sidebar, controlWidth
    state.variant, state.inset, state.right = control.zenialVariant, control.zenialTextInset, control.zenialTextRight
    state.fontSize, state.font = control.zenialFontSize, font
    f:SetSize(width, 18)
    f.text:SetSize(width - 4, 14)
    f.text:SetText(count > 0 and (count > 99 and '99+' or tostring(count)) or '')
    f:ClearAllPoints()
    -- Sidebar entries and buttons carry the counter inside, on the right; the minimap icon and the
    -- centred sub-view tabs carry it on their top right corner so it never covers the caption.
    local corner = minimap or control.zenialVariant == 'tab'
    f:SetPoint(corner and 'TOPRIGHT' or 'RIGHT', control, corner and 'TOPRIGHT' or 'RIGHT', corner and 4 or -8, corner and 4 or 0)
    f:SetShown(count > 0)
    -- Keep the main-navigation caption beside its icon and inside the badge.
    if font and sidebar then
        font:ClearAllPoints()
        font:SetPoint('LEFT', control, 'LEFT', control.zenialTextInset or 34, 0)
        font:SetPoint('RIGHT', control, 'RIGHT', count > 0 and -width - 14 or -(control.zenialTextRight or 8), 0)
        font:SetJustifyH('LEFT')
        font:SetWordWrap(false)
        local size = control:GetWidth() < 140 and 10 or 12
        if T and T.StyleButtonText then
            T.StyleButtonText(control, size)
        else
            local file = font:GetFont()
            if file then
                font:SetFont(file, size)
            end
        end
    end
    state.fontSize, state.fontSignature = control.zenialFontSize, control.zenialFontSignature
end
function U.UpdateBadges()
    local N = Z.Notifications
    local function updates(area, view)
        return N and N.Count(area, view) or 0
    end
    local _, gu = counts('group')
    local _, qu = counts('quest')
    local pu = Z.PvPHelp and Z.PvPHelp.UnreadCount() or 0
    -- Updates about scheduled groups belong to the planner page, not to the groups.
    local planned = updates('groups', 'scheduled')
    local totals = {
        0,
        updates('craft'),
        gu + pu + updates('groups') - planned,
        qu + updates('quests'),
        updates('trade'),
        0,
        0,
        0,
        0,
        gu + pu + updates('groups') - planned + qu + updates('quests'),
        0,
        pu + updates('groups', 'pvp'),
        0,
        0,
        0,
        planned,
    }
    totals[15] = updates('guild')
    U.unreadTotal = totals[2] + totals[3] + totals[4] + totals[5] + totals[16]
    for i, tab in ipairs(U.tabs or {}) do
        local n = totals[i] or 0
        if not tab.GetText or tab:GetText() ~= MAIN_TAB_NAMES[i] then
            tab:SetText(MAIN_TAB_NAMES[i])
        end
        badge(tab, n)
    end
    badge(U.craftOrdersTab, updates('craft'))
    badge(U.tradeRulesTab, updates('trade'))
    badge(U.groupMineTab, gu + updates('groups', 'mine'))
    badge(U.groupOutgoingTab, updates('groups', 'outgoing'))
    for _, row in ipairs(U.Finder and U.Finder.rows or {}) do
        badge(row.tabs.requests, updates('groups', 'outgoing'))
        badge(row.tabs.events, updates('groups', 'scheduled'))
    end
    badge(U.groupBrowseTab, updates('groups', 'browse'))
    badge(U.questMineTab, qu + updates('quests', 'mine'))
    badge(U.questOutgoingTab, updates('quests', 'outgoing'))
    local pvp = pu + updates('groups', 'pvp')
    if U.pvpTab then
        local pvpText = tr('PvP Help') .. (pvp > 0 and (' (' .. pvp .. ')') or '')
        if not U.pvpTab.GetText or U.pvpTab:GetText() ~= pvpText then
            U.pvpTab:SetText(pvpText)
        end
        badge(U.pvpTab, pvp)
    end
    badge(U.pvpHeaderButton, pu) -- unread active help calls, independent of the receive setting
    badge(U.minimapButton, U.unreadTotal, true)
    if U.RefreshNotificationInbox then
        U.RefreshNotificationInbox()
    end
end
local lastNoticeSound = 0
local function playNoticeSound(now)
    if lastNoticeSound == 0 or now - lastNoticeSound >= 10 then
        A.PlayApplicationSound()
        lastNoticeSound = now
    end
end
local function ensureToast()
    if U.toast then
        return U.toast
    end
    local f = U.NewNotice('ZenialCommunityNotice', 96)
    U.toast = f
    f.skipHistory = true
    f:SetScript('OnClick', function()
        local kind, key, id = f.openKind, f.openKey, f.openID
        f:Hide()
        U.OpenApplications(kind, key, id)
    end)
    return f
end
function U.NotifyApplication(kind, key, id)
    local own = kind == 'group' and Z.db.lfg[1] or Z.db.quest
    if own and own.id == id then
        Z.Notifications.Push(
            kind == 'group' and 'groups' or 'quests',
            'mine',
            'application:' .. kind .. ':' .. id .. ':' .. key,
            A.Now(),
            'application_received',
            key,
            id,
            kind == 'group' and own.activity or own.title,
            nil,
            true
        )
    end
    local f = ensureToast()
    if kind == 'group' then
        f.pendingGroup = (f.pendingGroup or 0) + 1
    else
        f.pendingQuest = (f.pendingQuest or 0) + 1
    end
    f.openKind, f.openKey, f.openID = kind, key, id
    f.batchAt = A.Clock() + 2
    U.UpdateBadges()
end
function U.OpenApplications(kind, key, id)
    U.Create()
    U.frame:Show()
    local N = U.Navigation
    local activity = (kind == 'quest' and 'QUEST' or 'LIVE') .. ':' .. Z.me.key .. ':' .. id
    if Z.db.blocked[key] then
        return N.Fail('target-unavailable')
    end
    if Z.ActivityBoard.Get(activity) then
        if not U.OpenActivity(activity) then
            return false
        end
        U.SelectActivityParticipant(key)
        return true
    end
    local own
    if kind == 'quest' then
        own = Z.db.quest
    else
        own = Z.db.lfg[1]
    end
    if not own or own.id ~= id then
        return N.Fail('target-unavailable')
    end
    if N.UnsavedInput() then
        return N.Fail('unsaved-input')
    end
    if kind == 'quest' then
        U.questApplicantKey = key
        return U.Navigate('quests', 'mine')
    end
    U.groupApplicantKey = key
    return U.Navigate('groups', 'mine')
end
local function ensureFollowToast()
    if U.followToast then
        return U.followToast
    end
    local f = U.NewNotice('ZenialCommunityFollowNotice', 96)
    U.followToast = f
    f.skipHistory = true
    f.heading:SetText(tr('New group for a followed activity'))
    f:SetScript('OnClick', function(self)
        local key, id = self.openKey, self.openID
        self:Hide()
        if key and id then
            U.Create()
            U.frame:Show()
            if Z.db.blocked[key] or not Z.FindForeignGroup(key, id) then
                U.Navigation.Fail('target-unavailable')
            elseif U.OpenFinderActivity and U.OpenFinderActivity(self.openActivity) then
                -- Catalogue activity: its group overview in the finder shows the new group.
                Z.Notifications.ReadVisible('groups', 'browse', 'follow:' .. key .. ':' .. id)
            elseif U.Navigate('groups', 'browse') then
                U.SelectGroup(key, id)
            end
        end
    end)
    return f
end
function U.NotifyGroupFollow(key, id, activity)
    Z.Notifications.Push('groups', 'browse', 'follow:' .. key .. ':' .. id, A.Now(), 'GROUP_FOLLOW', key, id, activity, nil, true)
    -- Switched off in the finder: the entry stays in the bell, the pop-up notice and its sound are skipped.
    if Z.ui and Z.ui.finderNotices == false then
        return
    end
    local f = ensureFollowToast()
    f.pending = (f.pending or 0) + 1
    if f.pending == 1 then
        f.openKey, f.openID, f.openActivity = key, id, activity
    end
    f.batchAt = A.Clock() + 2
end
local function noticeFrame(name, y, h)
    return U.NewNotice(name, h)
end
-- PvP help card: stays while a call is active. It shows the newest call this helper was notified about; ended calls
-- make room for the next one. Closing it leaves the calls in the list, only a new call brings the card back.
local pvpCalls = {}
local function pvpCall()
    local P = Z.PvPHelp
    if not (P and P.store and P.store.receive) then
        pvpCalls = {}
        return nil
    end
    for i = #pvpCalls, 1, -1 do
        if not P.IsActive(P.GetReceived(pvpCalls[i].key, pvpCalls[i].id)) then
            table.remove(pvpCalls, i)
        end
    end
    local last = pvpCalls[#pvpCalls]
    return last and P.GetReceived(last.key, last.id), last
end
local function pvpNoticeText(key, r)
    local c = Z.db.contacts[key]
    local lines = { (c and c.target or tr('Unbekannt')) .. tr(' needs PvP help') }
    lines[2] = r and Z.PvPHelp.FormatLocation(r) or tr('Ort unbekannt')
    if r and (r.note or '') ~= '' then
        lines[#lines + 1] = tr('Attackers') .. ': ' .. r.note
    end
    if r and r.killLog then
        -- The card is small: only the killer of the latest death (the full log is in the detail view).
        local killer = r.killLog[1] and r.killLog[1].killer
        lines[#lines + 1] = Z.T('Killer: %s', killer and Z.PvPHelp.FormatPerson(killer) or Z.T('Unknown'))
    elseif r and r.enemy then
        lines[#lines + 1] = tr('Targeted enemy') .. ': ' .. r.enemy.name .. (r.enemy.level > 0 and ' · ' .. Z.T('Level %d', r.enemy.level) or '')
    end
    if r and r.response == 'coming' then
        lines[#lines + 1] = tr('Your commitment was sent.')
    end
    if #pvpCalls > 1 then
        lines[#lines + 1] = Z.T('%d more help requests', #pvpCalls - 1)
    end
    return table.concat(lines, '\n')
end
-- Fills the card with the current call; hides it when none is left.
local function fillPvpToast(f)
    local r, call = pvpCall()
    if not r then
        f:Hide()
        return false
    end
    if f.openKey ~= call.key or f.openID ~= call.id then
        f.openKey, f.openID, f.result = call.key, call.id, nil
    end
    local text = pvpNoticeText(call.key, r) .. (f.result and '\n' .. f.result or '')
    f.come:SetText(tr(r.response == 'coming' and 'Withdraw commitment' or "I'm coming"))
    f.waypoint:SetEnabled(r.hasPos == true)
    if f.text:GetText() ~= text then
        f.text:SetText(text)
        U.LayoutNotices()
    end
    return true
end
local function ensurePvpToast()
    if U.pvpToast then
        return U.pvpToast
    end
    local f = U.NewNotice('ZenialCommunityPvPNotice', 146)
    U.pvpToast = f
    f.noticePinned, f.noticeFooter = true, 34
    f.heading:SetText(tr('PvP help needed'))
    f:RegisterForClicks('LeftButtonUp', 'RightButtonUp')
    -- Left click opens the call; right click and the close button only dismiss.
    f:SetScript('OnClick', function(self, mouseButton)
        local key, id = self.openKey, self.openID
        self:Hide()
        if mouseButton ~= 'RightButton' and key and id then
            U.OpenPvPHelp('calls', key, id)
        end
    end)
    -- Both buttons act on the call the card shows and leave the card open.
    f.come = T.Button(f, '', 148, 24, function()
        local r = Z.PvPHelp.GetReceived(f.openKey, f.openID)
        if r then
            local ok, err = Z.PvPHelp.Respond(r.key, r.id, r.response == 'coming' and 'withdrawn' or 'coming')
            f.result = not ok and tr(err) or nil
            if ok then
                Z.PvPHelp.MarkRead(r.key, r.id)
            end
        end
        fillPvpToast(f)
    end, 'primary')
    f.come:SetPoint('BOTTOMLEFT', 16, 12)
    f.waypoint = T.Button(f, tr('Wegpunkt setzen'), 148, 24, function()
        local r = Z.PvPHelp.GetReceived(f.openKey, f.openID)
        if r then
            local ok, err = A.SetWaypoint(r.mapID, r.x, r.y)
            f.result = ok and tr('Wegpunkt gesetzt.') or tr(err)
        end
        fillPvpToast(f)
    end, 'secondary')
    f.waypoint:SetPoint('BOTTOMRIGHT', -16, 12)
    return f
end
-- The details arrive separately: a visible card about this call picks them up.
function U.RefreshPvPNotice(key, id)
    local f = U.pvpToast
    if f and f:IsShown() and f.openKey == key and f.openID == id then
        fillPvpToast(f)
    end
end
local function ensureDeathToast()
    if U.deathToast then
        return U.deathToast
    end
    local f = noticeFrame('ZenialCommunityGankedNotice', -208, 50)
    U.deathToast = f
    f.text:SetText(tr('Werde gegankt. HILFE!\nKlicken zum Prüfen'))
    f:SetScript('OnClick', function(self)
        self:Hide()
        U.OpenPvPHelp('mine', nil, nil, true)
    end)
    return f
end
function U.NotifyPvPHelp(key, id)
    local f = ensurePvpToast()
    pvpCalls[#pvpCalls + 1] = { key = key, id = id }
    f.batchAt = A.Clock() + 2
    U.UpdateBadges()
end
function U.NotifyPvPHelpEligible()
    local f = ensureDeathToast()
    f:Show()
    f.hideAt = A.Clock() + 8
end
-- Realm ticker (RealmTicker.lua): a find of another player and the congratulations for an own one.
-- Neither card goes into the bell; only the congratulations play the notice sound.
local function tickerWhat(kind, value, link)
    if kind == 'M' then
        return Z.T('Level %d reached', value)
    end
    if type(link) ~= 'string' and L.Int(value, 1, 10000000) then
        -- Own find reported before the item was cached: look the link up now.
        local _, cached = A.Call(C_Item and C_Item.GetItemInfo or GetItemInfo, value)
        link = cached
    end
    return type(link) == 'string' and link or ''
end
local function tickerZone(mapID)
    if not L.Int(mapID, 1, 1000000) then
        return ''
    end
    local info = A.Call(C_Map and C_Map.GetMapInfo, mapID)
    return A.PublicTable(info) and L.Text(info.name, 64) and info.name or ''
end
local function ensureTickerToast()
    if U.tickerToast then
        return U.tickerToast
    end
    local f = U.NewNotice('ZenialCommunityTickerNotice', 96)
    U.tickerToast = f
    f.skipHistory = true
    f.heading:SetText(tr('Realm ticker'))
    f:RegisterForClicks('LeftButtonUp', 'RightButtonUp')
    -- Left click congratulates; right click and the close button only dismiss.
    f:SetScript('OnClick', function(self, mouseButton)
        if mouseButton ~= 'RightButton' and self.entryKey and Z.RealmTicker then
            Z.RealmTicker.Congratulate(self.entryKey)
        end
        self:Hide()
    end)
    return f
end
function U.ShowTicker(entry)
    if type(entry) ~= 'table' then
        return
    end
    local f = ensureTickerToast()
    local name = entry.origin or ''
    local hex = T and T.ClassColorHex and type(entry.classFile) == 'string' and entry.classFile ~= '' and T.ClassColorHex(entry.classFile)
    local lines = { hex and '|cff' .. hex .. name .. '|r' or name }
    if entry.type == 'R' or entry.type == 'W' then
        -- Boss kill: the reporter and the first other ZENIAL player of the group, the rest counted; then the raid
        -- or zone and the group size.
        local members = type(entry.members) == 'table' and entry.members or {}
        local boss = entry.bossName or ''
        if members[1] then
            lines[1] = lines[1] .. ', ' .. members[1]
        end
        lines[2] = #members == 0 and Z.T('defeats %s', boss) or #members == 1 and Z.T('defeat %s', boss) or Z.T('and %d more defeat %s', #members - 1, boss)
        local place = entry.placeName or ''
        if L.Int(entry.size, 2, 40) then
            place = (place ~= '' and place .. ' · ' or '') .. Z.T('%d players', entry.size)
        end
        if place ~= '' then
            lines[#lines + 1] = place
        end
    else
        local what, zone = tickerWhat(entry.type, entry.value, entry.link), tickerZone(entry.mapID)
        if what ~= '' then
            lines[#lines + 1] = what
        end
        if zone ~= '' then
            lines[#lines + 1] = zone
        end
    end
    lines[#lines + 1] = tr('Click to congratulate')
    f.text:SetText(table.concat(lines, '\n'))
    f.entryKey = entry.key
    f.hideAt = A.Clock() + 20
    f:Show()
end
function U.ShowTickerGrats(own)
    if type(own) ~= 'table' or not L.Int(own.count, 1, 1000) then
        return
    end
    local f = U.tickerGratsToast
    if not f then
        f = U.NewNotice('ZenialCommunityTickerGratsNotice', 96)
        U.tickerGratsToast = f
        f.skipHistory = true
        f.heading:SetText(tr('Congratulations'))
        f:SetScript('OnClick', function(self)
            self:Hide()
        end)
    end
    local names = type(own.names) == 'table' and own.names or {}
    local lines = { own.count == 1 and Z.T('%s congratulates you', names[1] or '') or Z.T('%d players congratulate you', own.count) }
    local what
    if own.type == 'R' or own.type == 'W' then
        -- Boss kill: the congratulations go to everyone named when it was shared or named other players.
        if own.shared or (type(own.members) == 'table' and own.members[1]) then
            lines[1] = own.count == 1 and Z.T('%s congratulates you all', names[1] or '') or Z.T('%d players congratulate you all', own.count)
        end
        what = Z.RealmTicker and Z.RealmTicker.BossName(own.type, own.value) or ''
    else
        what = tickerWhat(own.type, own.value, own.link)
    end
    if what ~= '' then
        lines[#lines + 1] = what
    end
    if own.count >= 2 and names[1] then
        local who = names[2] and names[1] .. ', ' .. names[2] or names[1]
        lines[#lines + 1] = own.count > 2 and who .. ' ' .. Z.T('and %d more', own.count - 2) or who
    end
    f.text:SetText(table.concat(lines, '\n'))
    local now = A.Clock()
    f.hideAt = now + 10
    f:Show()
    playNoticeSound(now)
end
-- A wished item was received (WishTracker.lua).
function U.ShowWish(text)
    local f = U.wishToast
    if not f then
        f = U.NewNotice('ZenialCommunityWishNotice', 96)
        U.wishToast = f
        f.heading:SetText(tr('Wish list'))
        f:SetScript('OnClick', function(self)
            self:Hide()
        end)
    end
    f:Hide()
    f.text:SetText(text)
    f.hideAt = A.Clock() + 8
    f:Show()
    local sound = SOUNDKIT and (SOUNDKIT.IG_QUEST_LIST_COMPLETE or SOUNDKIT.LFG_REWARDS)
    if sound and C_Sound and type(C_Sound.PlaySound) == 'function' then
        pcall(C_Sound.PlaySound, sound)
    else
        A.PlayApplicationSound()
    end
end
-- True when the entry's target still exists; read-only, so a failed link changes nothing.
local function updateTarget(entry)
    local peer, id = entry.peer, entry.id
    if entry.code == 'application_received' then
        return true
    elseif entry.area == 'groups' and entry.view == 'scheduled' then
        -- The store is authoritative (archived events stay); the board cache may lag behind a deletion.
        return Z.ScheduledGroups.Get(peer, id) ~= nil
    elseif entry.area == 'guild' then
        local R = Z.GuildVault and Z.GuildVault.Get(id)
        return R ~= nil and R.hasStatic == true
    elseif entry.area == 'craft' then
        return Z.CraftOrders.orders[id] ~= nil or Z.db.craftOrderHistory[id] ~= nil
    elseif entry.area == 'trade' then
        return Z.TradeManager.store ~= nil and Z.TradeManager.store.rules[entry.source] ~= nil
    elseif entry.view == 'outgoing' and (entry.area == 'groups' or entry.area == 'quests') then
        return Z.ActivityBoard.Get((entry.area == 'groups' and 'LIVE' or 'QUEST') .. ':' .. peer .. ':' .. id) ~= nil
    elseif entry.view == 'mine' and (entry.area == 'groups' or entry.area == 'quests') then
        local own
        if entry.area == 'groups' then
            own = Z.db.lfg[1]
        else
            own = Z.db.quest
        end
        return own ~= nil and own.id == id
    elseif entry.view == 'pvp' then
        local own = Z.PvPHelp.Own()
        return own ~= nil and own.id == id
    elseif entry.area == 'groups' and entry.view == 'browse' and entry.code == 'GROUP_FOLLOW' then
        return Z.FindForeignGroup(peer, id) ~= nil
    end
    return true
end
function U.OpenUpdate(entry)
    U.Create()
    U.frame:Show()
    local N = U.Navigation
    if Z.db.blocked[entry.peer] or not updateTarget(entry) then
        return N.Fail('target-unavailable')
    end
    if entry.code == 'application_received' then
        local ok, reason = U.OpenApplications(entry.area == 'groups' and 'group' or 'quest', entry.peer, entry.id)
        if ok then
            Z.Notifications.Read(entry.token)
            U.UpdateBadges()
        end
        return ok, reason
    end
    if N.UnsavedInput() then
        return N.Fail('unsaved-input')
    end
    if entry.area == 'groups' and entry.view == 'scheduled' then
        local key = 'EVENT:' .. entry.peer .. ':' .. entry.id
        if Z.ActivityBoard.Get(key) then
            local ok, reason = U.OpenActivity(key)
            if ok then Z.Notifications.Read(entry.token); U.UpdateBadges() end
            if ok and entry.source ~= '' then
                U.SelectActivityParticipant(Z.ResolvePeerKey(entry.source))
            end
            return ok, reason
        end
    end
    local previous = { craftOrderID=U.craftOrderID, craftShowCompleted=U.craftShowCompleted and U.craftShowCompleted:GetChecked(), scheduledOwner=U.scheduledOwner, scheduledID=U.scheduledID, scheduledArchive=U.scheduledArchive and U.scheduledArchive:GetChecked(), tradeRuleID=U.tradeRuleID, groupOutgoingToken=U.groupOutgoingToken, questOutgoingToken=U.questOutgoingToken, groupApplicantKey=U.groupApplicantKey, questApplicantKey=U.questApplicantKey }
    if entry.area == 'craft' then
        U.craftOrderID = entry.id
        local order = Z.CraftOrders.orders[entry.id] or Z.db.craftOrderHistory[entry.id]
        if order and ORDER_TERMINAL[order.state] and U.craftShowCompleted then
            U.craftShowCompleted:SetChecked(true)
        end
    elseif entry.area == 'groups' and entry.view == 'scheduled' then
        U.scheduledOwner, U.scheduledID = entry.peer, entry.id
        if U.scheduledArchive then
            U.scheduledArchive:SetChecked(true)
        end
    elseif entry.area == 'trade' then
        U.tradeRuleID = entry.source
    elseif entry.view == 'outgoing' then
        if entry.area == 'groups' then
            U.groupOutgoingToken = entry.peer .. '\0' .. entry.id
        else
            U.questOutgoingToken = entry.peer .. '\0' .. entry.id
        end
    elseif entry.view == 'mine' then
        if entry.area == 'groups' then
            U.groupApplicantKey = entry.peer
        else
            U.questApplicantKey = entry.peer
        end
    end
    local ok, reason = U.Navigate(entry.area, entry.view, entry.area == 'guild' and entry.id or nil)
    if not ok then
        U.craftOrderID=previous.craftOrderID; if U.craftShowCompleted then U.craftShowCompleted:SetChecked(previous.craftShowCompleted == true) end
        U.scheduledOwner=previous.scheduledOwner; U.scheduledID=previous.scheduledID; if U.scheduledArchive then U.scheduledArchive:SetChecked(previous.scheduledArchive == true) end
        U.tradeRuleID=previous.tradeRuleID; U.groupOutgoingToken=previous.groupOutgoingToken; U.questOutgoingToken=previous.questOutgoingToken
        U.groupApplicantKey=previous.groupApplicantKey; U.questApplicantKey=previous.questApplicantKey
    else
        Z.Notifications.Read(entry.token); U.UpdateBadges()
    end
    if ok and entry.view == 'pvp' then
        U.SetPvpView('mine')
        local own = Z.PvPHelp.Own()
        if U.pvpUnified and own and own.id == entry.id and own.responses[entry.peer] then
            U.pvpHelperKey = entry.peer
            U.pvpHelpers:Show()
            U.RefreshPvPHelp()
        end
    end
    return ok, reason
end
function U.NotifyAddonVersion(version)
    if not U.addonVersionToast then
        local f = noticeFrame('ZenialCommunityVersionNotice', -336, 88)
        U.addonVersionToast = f
        f.text:SetHeight(64)
        f:SetScript('OnClick', function(self)
            self:Hide()
        end)
    end
    local f = U.addonVersionToast
    f.text:SetText(
        Z.T('ZenialCommunity %s or newer reported by two players. Update for new features and bug fixes. Click to dismiss.', version)
    )
    f:Show()
    f.hideAt = A.Clock() + 20
    return true
end
function U.NotifyUpdate(entry)
    if not U.updateToast then
        local f = noticeFrame('ZenialCommunityUpdateNotice', -270, 62)
        U.updateToast = f
        f.skipHistory = true
        f:SetScript('OnClick', function(self)
            self:Hide()
            if self.entry then
                U.OpenUpdate(self.entry)
            end
        end)
    end
    local f = U.updateToast
    f.heading:SetText(Z.Notifications.Title(entry))
    f.entry = entry
    f.pending = (f.pending or 0) + 1
    f.batchAt = A.Clock() + 2
end
function U.TickNotices(now)
    if now >= (U.nextBadgeRefresh or 0) then
        U.nextBadgeRefresh = now + 5
        U.UpdateBadges()
    end
    local f = U.toast
    if f then
        if f.batchAt and now >= f.batchAt then
            local n = (f.pendingGroup or 0) + (f.pendingQuest or 0)
            f.pendingGroup, f.pendingQuest, f.batchAt = 0, 0, nil
            local kind = f.openKind
            local e = kind == 'quest' and Z.db.quest or Z.db.lfg[1]
            local bucket = kind == 'quest' and Z.db.questInterests or Z.db.interests
            local p = bucket[f.openID] and bucket[f.openID][f.openKey]
            local c = Z.db.contacts[f.openKey]
            local who = c and c.target or tr('Unknown')
            local activity = e and e.id == f.openID and (kind == 'quest' and e.title or activityName(e.activity)) or tr('Activity')
            f.heading:SetText(tr(kind == 'quest' and 'New help offer' or 'New application'))
            local text = Z.T('%s applied for %s.', who, activity) .. (p and p.role and '\n' .. roleName(p.role) or '')
            if n > 1 then
                text = text .. '\n' .. Z.T('%d more updates', n - 1)
            end
            f.text:SetText(text .. tr('\nClick to open'))
            f:Show()
            f.hideAt = now + 16
            playNoticeSound(now)
        end
        if f.hideAt and now >= f.hideAt and not f.hovered then
            f.hideAt = nil
            f:Hide()
        end
    end
    f = U.followToast
    if f then
        if f.batchAt and now >= f.batchAt then
            local n = f.pending or 0
            f.pending, f.batchAt = 0, nil
            local c = Z.db.contacts[f.openKey]
            if n == 1 then
                f.text:SetText(
                    tr('Neue Gruppe: ')
                        .. (f.openActivity or '')
                        .. '\n'
                        .. (c and c.target or tr('Unbekannt'))
                        .. tr(' · Klicken zum Öffnen')
                )
            else
                f.text:SetText(n .. tr(' neue Gruppen für gefolgte Aktivitäten\nKlicken zum Öffnen'))
            end
            f:Show()
            f.hideAt = now + 8
            playNoticeSound(now)
        end
        if f.hideAt and now >= f.hideAt and not f.hovered then
            f.hideAt = nil
            f:Hide()
        end
    end
    f = U.pvpToast
    if f then
        if f.batchAt and now >= f.batchAt then
            f.batchAt, f.refreshAt = nil, now + 1
            if fillPvpToast(f) then
                f:Show()
                playNoticeSound(now)
            end
        elseif f:IsShown() and now >= (f.refreshAt or 0) then
            -- New location, ended call, caller offline or receiving switched off.
            f.refreshAt = now + 1
            fillPvpToast(f)
        end
    end
    f = U.updateToast
    if f then
        if f.batchAt and now >= f.batchAt then
            local n = f.pending or 0
            f.pending, f.batchAt = 0, nil
            f.text:SetText(
                Z.Notifications.Describe(f.entry) .. (n > 1 and '\n' .. Z.T('%d more updates', n - 1) or '') .. tr('\nClick to open')
            )
            f:Show()
            f.hideAt = now + 16
            playNoticeSound(now)
        end
        if f.hideAt and now >= f.hideAt and not f.hovered then
            f.hideAt = nil
            f:Hide()
        end
    end
    f = U.deathToast
    if f and f.hideAt and now >= f.hideAt and not f.hovered then
        f.hideAt = nil
        f:Hide()
    end
    f = U.addonVersionToast
    if f and f.hideAt and now >= f.hideAt and not f.hovered then
        f.hideAt = nil
        f:Hide()
    end
    f = U.tickerToast
    if f and f.hideAt and now >= f.hideAt and not f.hovered then
        f.hideAt = nil
        f:Hide()
    end
    f = U.wishToast
    if f and f.hideAt and now >= f.hideAt and not f.hovered then
        f.hideAt = nil
        f:Hide()
    end
    f = U.tickerGratsToast
    if f and f.hideAt and now >= f.hideAt and not f.hovered then
        f.hideAt = nil
        f:Hide()
    end
    U.LayoutNotices()
end


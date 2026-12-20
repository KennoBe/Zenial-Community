-- ZENIAL's own whisper box. Every whisper button of Community opens it (Adapter A.Whisper); the player sends with
-- Enter or the button. Blizzard's chat line is never written from here. The same box writes to the guild chat
-- (Adapter A.GuildChat). Buttons with a prepared text send it straight from the click (B.SendNow via A.SendWhisper,
-- A.SendGuild) and open the box only when the game refuses. The game accepts a send only inside the player's click:
-- from a timer it is blocked, and so it is when the click handler hid the clicked frame before the send (probe
-- ZenialChatSendProbe, 2026-12-20). Send first, hide afterwards.
--
-- Why not the chat line: chat type, recipient and sticky type of the chat line are frame attributes
-- (ChatFrameEditBox.lua). A value an addon writes there stays tainted, Blizzard copies it into the sticky type and
-- the last told target after the next send, and from then on every whisper the player sends from the chat line
-- runs tainted. In battlegrounds the game blocks those whispers ("AddOn ZenialCommunity attempted to call a
-- protected function", 2026-12-03, Warsong Gulch), until the next /reload.
--
-- Sending from addon code is refused in some instances as well. The box then keeps the text and names the /w
-- command, so the player can copy the text into the chat line by hand.
local Z = ZenialCommunity
local A, L = Z.Adapter, Z.Logic
local B = { WIDTH = 440, HEIGHT = 170, MAX = 255 }
Z.WhisperBox = B

local function tr(s, ...) return Z.T(s, ...) end

-- Whether the game refuses chat messages from addons right now: its own lockdown flag, or a battleground or arena,
-- where the game blocked addon whispers in the report of 2026-12-03.
function B.Locked()
    local api = C_ChatInfo
    if type(api) == 'table' and type(api.InChatMessagingLockdown) == 'function' and A.Call(api.InChatMessagingLockdown) == true then return true end
    if type(InChatMessagingLockdown) == 'function' and A.Call(InChatMessagingLockdown) == true then return true end
    local inside, kind = A.Call(IsInInstance)
    return inside == true and (kind == 'pvp' or kind == 'arena')
end

local function status(text, colorKey)
    local f = B.frame
    if not f then return end
    f.status:SetText(text or '')
    if text and Z.Theme and Z.Theme.Font then Z.Theme.Font(f.status, 'caption', colorKey or 'dim') end
end
local function lockedHint()
    if B.kind == 'GUILD' then status(tr('The game blocks addon messages here, type /g in the chat.'), 'warning');return end
    status(tr('The game blocks addon whispers here, type /w %s in the chat.', B.target or ''), 'warning')
end

local function build()
    if B.frame then return B.frame end
    local T, K = Z.Theme, Z.Kit
    if not (T and K and type(CreateFrame) == 'function' and UIParent) then return nil end
    local f = CreateFrame('Frame', nil, UIParent, BackdropTemplateMixin and 'BackdropTemplate' or nil)
    f:SetSize(B.WIDTH, B.HEIGHT)
    f:SetFrameStrata('FULLSCREEN_DIALOG')
    f:SetToplevel(true)
    f:SetClampedToScreen(true)
    f:EnableMouse(true)
    -- Upper middle of the screen: clear of the top-left pixel strip and above the Community window.
    f:SetPoint('TOP', UIParent, 'TOP', 0, -140)
    T.Shell(f)
    f.title = T.Text(f, '', 'GameFontNormalLarge')
    K.DialogHeader(f, f.title, function() B.Close() end)
    local e = CreateFrame('EditBox', nil, f, 'InputBoxTemplate')
    e:SetAutoFocus(false)
    e:SetSize(B.WIDTH - 24, 30)
    e:SetPoint('TOPLEFT', f, 'TOPLEFT', 12, -58)
    e:SetMaxLetters(B.MAX)
    e:SetFontObject('GameFontHighlight')
    T.StyleEditBox(e)
    T.FieldBackground(e)
    e:SetScript('OnEnterPressed', function() B.Send() end)
    e:SetScript('OnEscapePressed', function() B.Close() end)
    f.edit = e
    f.status = T.Text(f, '', 'GameFontHighlightSmall')
    T.Font(f.status, 'caption', 'dim')
    f.status:SetPoint('TOPLEFT', f, 'TOPLEFT', 12, -96)
    f.status:SetWidth(B.WIDTH - 24)
    f.status:SetJustifyH('LEFT')
    f.send = T.Button(f, tr('Send'), 110, 26, function() B.Send() end, 'primary')
    f.send:SetPoint('BOTTOMRIGHT', f, 'BOTTOMRIGHT', -12, 12)
    f:Hide()
    B.frame = f
    return f
end

-- Shows the box with title and text. Nothing is sent.
local function show(kind, target, title, text)
    if text ~= nil and not (A.Safe(text) and L.Text(text, B.MAX)) then text = nil end
    local f = build()
    if not f then return false end
    B.kind, B.target = kind, target
    f.title:SetText(title)
    f.edit:SetText(text or '')
    status('')
    if B.Locked() then lockedHint() end
    f:Show()
    -- Taking the keyboard from another field (Blizzard's chat line while the player types there) would run that
    -- field's focus-lost code from here, tainted: the chat line would reset its chat type from addon code. Then the
    -- player clicks into the box instead.
    local current = type(GetCurrentKeyBoardFocus) == 'function' and GetCurrentKeyBoardFocus() or nil
    if current == nil or current == f.edit then f.edit:SetFocus() end
    return true
end
-- Opens the box for target with text in it. Nothing is sent. Returns true when the box is shown.
function B.Open(target, text)
    if not A.Safe(target) or not L.Identity(target) then return false end
    return show('WHISPER', target, tr('Whisper · %s', target), text)
end
-- Opens the box for the own guild chat with text in it. Nothing is sent. Returns true when the box is shown.
function B.OpenGuild(text)
    if not A.Call(IsInGuild) then return false end
    return show('GUILD', nil, tr('Guild chat'), text)
end

function B.Close()
    local f = B.frame
    if not f then return end
    f.edit:ClearFocus()
    f.edit:SetText('')
    f:Hide()
    B.target, B.kind = nil, nil
end

-- One send to the guild chat (guild) or as a whisper to target. 'sent', or 'locked' (lockdown, or the game blocked the
-- call), 'failed' (no send function or an error).
local function deliver(guild, target, text)
    if B.Locked() then return 'locked' end
    local api = C_ChatInfo
    local send = type(api) == 'table' and api.SendChatMessage or SendChatMessage
    if type(send) ~= 'function' then return 'failed' end
    B.blocked = false
    B.sending = true
    local ok
    if guild then ok = pcall(send, text, 'GUILD') else ok = pcall(send, text, 'WHISPER', nil, target) end
    B.sending = false
    if B.blocked then return 'locked' end
    return ok and 'sent' or 'failed'
end

-- Sends the text of the box as a whisper or to the guild chat. Only from the player's Enter or click. The box closes
-- after sending; a refused send keeps the box and the text.
function B.Send()
    local f, target, guild = B.frame, B.target, B.kind == 'GUILD'
    if not f or not f:IsShown() or not (target or guild) then return false end
    local text = f.edit:GetText()
    if not A.Safe(text) or type(text) ~= 'string' then return false end
    text = text:match('^%s*(.-)%s*$') or ''
    if text == '' then f.edit:SetFocus(); return false end
    local result = deliver(guild, target, text)
    if result == 'locked' then lockedHint(); return false end
    if result ~= 'sent' then status(tr(guild and 'The message could not be sent.' or 'The whisper could not be sent.'), 'dangerText'); return false end
    B.Close()
    return true
end

-- Sends a prepared text straight away, from the player's click (kind 'WHISPER' with target, or 'GUILD'). Nothing is
-- shown. True when the game took the message; false when it is locked, blocked or failed: then the caller opens the box.
function B.SendNow(kind, target, text)
    if not A.Safe(text) or type(text) ~= 'string' then return false end
    text = text:match('^%s*(.-)%s*$') or ''
    if text == '' or not L.Text(text, B.MAX) then return false end
    local guild = kind == 'GUILD'
    if guild then
        if not A.Call(IsInGuild) then return false end
    elseif not (A.Safe(target) and L.Identity(target)) then
        return false
    end
    return deliver(guild, target, text) == 'sent'
end

-- ADDON_ACTION_BLOCKED / ADDON_ACTION_FORBIDDEN (Main.lua): only relevant while the box itself sends.
function B.OnBlocked()
    if B.sending then B.blocked = true end
end

-- Shift-click on an item, spell or quest puts its link into the box while the box has the keyboard, as it did in
-- the chat line. A post-hook only: Blizzard's own handling of the click stays as it is.
local function insertLink(link)
    local f = B.frame
    if not f or not f:IsShown() or not f.edit:HasFocus() then return end
    if A.Safe(link) and type(link) == 'string' and link ~= '' and type(f.edit.Insert) == 'function' then f.edit:Insert(link) end
end
if type(hooksecurefunc) == 'function' then
    if type(ChatFrameUtil) == 'table' and type(ChatFrameUtil.InsertLink) == 'function' then
        pcall(hooksecurefunc, ChatFrameUtil, 'InsertLink', insertLink)
    elseif type(ChatEdit_InsertLink) == 'function' then
        pcall(hooksecurefunc, 'ChatEdit_InsertLink', insertLink)
    end
end

return B

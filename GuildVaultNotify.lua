-- Guild vault (issue #78): bell messages and the reports in the officer chat. Plan: _dev/addons/ZenialCommunity/GUILD-VAULT-PLAN.md section 9.
-- Local only, per character: nothing here enters an addon message. The reason of a request leaves the client only in the officer chat
-- and only when the player allows it. The chat is written only from a click (the game blocks it elsewhere), never to another channel.
local Z,L,A=ZenialCommunity,ZenialCommunity.Logic,ZenialCommunity.Adapter
local GV=Z.GuildVault
local NT={FRESH=600};GV.Notify=NT
local CHAT={MAX=255};GV.Chat=CHAT

local function mine(by,me)return type(by)=="string"and L.Identity(by)==me end
local function shown(name)local id,base=L.Identity(name);return base or name or id or""end
local function itemApi()return type(C_Item)=="table"and C_Item.GetItemInfo or GetItemInfo end
-- Name and link of the item in the language of this client (the stored name is only the fallback).
local function itemInfo(R)
    local api=itemApi();if type(api)~="function"then return nil,nil end
    local name,link
    if type(R.var)=="string"and R.var~=""then name,link=A.Call(api,"item:"..R.var)end
    if not name then name,link=A.Call(api,R.item)end
    if type(name)~="string"or name==""or not L.Text(name,96,true)then name=nil end
    if type(link)~="string"or#link>200 or not link:find("|Hitem:",1,true)then link=nil end
    return name,link
end
local function itemName(R)
    local name=itemInfo(R)
    if name then return name end
    if type(R.name)=="string"and R.name~=""then return R.name end
    return"#"..tostring(R.item)
end

local function cut(text,max)
    if#text<=max then return text end
    local n=math.max(0,max-3)
    while n>0 do local b=text:byte(n+1);if b and b>=0x80 and b<0xC0 then n=n-1 else break end end
    return text:sub(1,n).."…"
end

-- Bell ------------------------------------------------------------------------------------------------------------------------------
-- One entry per request (token vault:<rid>); a newer state replaces the older one, the same state is never reported twice.
function NT.Evaluate(rid)
    local N=Z.Notifications;if not N or not N.store then return false end
    local R=GV.Get(rid);if not R or not R.hasStatic or R.term<1 then return false end
    local me=GV.OwnID();if not me then return false end
    local code,subject,peer,quiet=nil,"",nil,A.Now()-R.upd>NT.FRESH
    if R.req==me then
        -- Own request: what the officers did. A conflict or a check mark is not reported.
        if R.conflict or R.check then return false end
        peer=R.handler or R.coord;if not peer then return false end
        if R.state=="claimed"then code,subject="VAULT_CLAIMED",R.handlerName or""
        elseif R.state=="approved"then code="VAULT_APPROVED"
        elseif(R.state=="partial"or R.state=="done")and R.sent>0 then code,subject="VAULT_SHIPPED",R.sent.."/"..R.qty
        elseif R.state=="rejected"then code="VAULT_REJECTED"end
    else
        local role,certain=GV.Role()
        if role~="officer"or not certain then return false end
        if R.state=="open"then
            -- Own release or any other action of this officer is no news.
            local last=R.hist[#R.hist];if last and mine(last.by,me)then return false end
            code,peer,subject="VAULT_NEW",R.req,string.format("%d × %s",R.qty,itemName(R))
            if R.rev>1 then quiet=true end
        elseif R.cancelAsked and(R.state=="claimed"or R.state=="approved"or R.state=="partial")and(R.handler or R.coord)==me then
            -- The requester asks to cancel: the handler hears it (the coordinator, when nobody handles the request). The reason is not part of it.
            code,peer="VAULT_CANCEL",R.req
            local who=shown(R.reqName)
            local room=96-#Z.T("%s wants to cancel the request · %s",who,"")
            subject=Z.T("%s wants to cancel the request · %s",who,cut(string.format("%d × %s",R.qty,itemName(R)),math.max(8,room)))
        end
    end
    if not code then return false end
    return N.Push("guild","vault","vault:"..rid,R.term*100000+R.rev,code,peer,rid,subject:sub(1,96),"",quiet)
end
function NT.Initialize()
    if NT.listener then GV.RemoveOnChange(NT.listener)end
    NT.listener=GV.OnChange(function(rid,kind)
        if rid and(kind=="created"or kind=="state"or kind=="sync")then A.Guard("GuildVaultNotify: Evaluate",NT.Evaluate,rid)end
    end)
end

-- Officer chat -------------------------------------------------------------------------------------------------------------------
local function sendFn()
    local api=C_ChatInfo
    local fn=type(api)=="table"and api.SendChatMessage or SendChatMessage
    return type(fn)=="function"and fn or nil
end
local function locked()
    local api=C_ChatInfo
    if type(api)=="table"and type(api.InChatMessagingLockdown)=="function"and A.Call(api.InChatMessagingLockdown)==true then return true end
    return type(InChatMessagingLockdown)=="function"and A.Call(InChatMessagingLockdown)==true
end
local function allowed()
    if Z.ui and Z.ui.vaultChat==false then return false,"off"end
    local role,certain=GV.Role()
    if role~="officer"or not certain then return false,"right"end
    return true
end
-- Whether a line may be sent now (call only from a click); second value: 'off', 'right', 'locked' or 'api'.
function CHAT.CanSend()
    local ok,why=allowed();if not ok then return false,why end
    if locked()then return false,"locked"end
    if not sendFn()then return false,"api"end
    return true
end
local RANK={a=1,s=2,x=3}
-- Events of this officer that the coordinator has confirmed (they stand in the saved state; a pending operation does not count).
local function events(R,me)
    local out={}
    local done=R.state=="approved"or R.state=="partial"or R.state=="done"or R.state=="rejected"
    local approved,rejected
    for _,h in ipairs(R.hist)do
        if h.op=="a"then approved=h elseif h.op=="x"then rejected=h end
    end
    if done and approved and mine(approved.by,me)then out[#out+1]={key="a",at=approved.at,rank=RANK.a,n=0}end
    for i,s in ipairs(R.ships)do
        if mine(s.by,me)and type(s.sid)=="string"then out[#out+1]={key="s:"..s.sid,at=s.at,rank=RANK.s,n=i}end
    end
    if R.state=="rejected"and rejected and R.hist[#R.hist]==rejected and mine(rejected.by,me)then out[#out+1]={key="x",at=rejected.at,rank=RANK.x,n=0}end
    table.sort(out,function(p,q)if p.at~=q.at then return p.at<q.at end;if p.rank~=q.rank then return p.rank<q.rank end;return p.n<q.n end)
    return out
end
local function reasonOf(R,key)
    if not(Z.ui and Z.ui.vaultChatReason==true)then return nil end
    local text=key=="a"and R.reason or key=="x"and R.fb or nil
    if type(text)~="string"then return nil end
    text=text:gsub("|","/"):gsub("%s+"," "):match("^%s*(.-)%s*$")
    return text~=""and text or nil
end
-- The line for one event; the key is 'a', 's:<sid>' or 'x'. Nil when it is no event of the request or does not fit.
function CHAT.Text(R,key)
    if type(R)~="table"or type(key)~="string"then return nil end
    local ship,actor
    if key=="a"or key=="x"then
        for _,h in ipairs(R.hist)do if h.op==key then actor=h.by end end
    else
        local sid=key:match("^s:(.+)$");if not sid then return nil end
        for _,s in ipairs(R.ships)do if s.sid==sid then ship=s end end
        if not ship then return nil end
        actor=ship.by
    end
    actor=shown(actor or R.handlerName);local to=shown(R.reqName)
    local no=R.no or 0
    local name,link=itemInfo(R)
    name=(name or(type(R.name)=="string"and R.name~=""and R.name)or"#"..tostring(R.item)):gsub("|","/")
    local function build(item)
        if key=="a"then return Z.T("[Vault #%d] %s approved %d × %s for %s.",no,actor,R.qty,item,to)end
        if key=="x"then return Z.T("[Vault #%d] %s rejected %d × %s for %s.",no,actor,R.qty,item,to)end
        local cum=0
        for _,s in ipairs(R.ships)do cum=cum+s.qty;if s==ship then break end end
        if ship.qty>=R.qty then return Z.T("[Vault #%d] %s shipped %d × %s to %s. Done.",no,actor,ship.qty,item,to)end
        if cum>=R.qty then return Z.T("[Vault #%d] %s shipped %d of %d × %s to %s. Done.",no,actor,ship.qty,R.qty,item,to)end
        return Z.T("[Vault #%d] %s shipped %d of %d × %s to %s. %d left.",no,actor,ship.qty,R.qty,item,to,R.qty-cum)
    end
    local base=build(link or"["..name.."]")
    if#base>CHAT.MAX and link then base=build("["..name.."]")end
    if#base>CHAT.MAX then return nil end
    local reason=reasonOf(R,key)
    if reason then
        -- The reason gives way first; the item stays whole.
        local room=CHAT.MAX-#base-#Z.T(" Reason: %s.","")
        if room>=8 then base=base..Z.T(" Reason: %s.",cut(reason,room))end
    end
    return base
end
-- Unreported events of this officer for the request, in the order they happened; each is {key=,text=}.
function CHAT.Pending(rid)
    local out={}
    if not allowed()then return out end
    local R=GV.Get(rid);local me=GV.OwnID()
    if not R or not me or not R.hasStatic or R.req==me or R.handler~=me then return out end
    for _,e in ipairs(events(R,me))do
        if not GV.Reported(rid..":"..e.key)then
            local text=CHAT.Text(R,e.key)
            if text then out[#out+1]={key=e.key,text=text}end
        end
    end
    return out
end
-- Sends the unreported lines to the officer chat and notes them. Only from a click. Returns the number of lines sent; a failed send
-- stops there and leaves that line (and the request) as it was.
function CHAT.Flush(rid)
    if not CHAT.CanSend()then return 0 end
    local send=sendFn();local n=0
    for _,item in ipairs(CHAT.Pending(rid))do
        if not pcall(send,item.text,"OFFICER")then break end
        GV.MarkReported(rid..":"..item.key);n=n+1
    end
    return n
end
return NT

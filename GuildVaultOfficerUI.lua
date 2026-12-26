-- Guild vault, officer views of the view "Vault" (GuildVaultUI.lua; plan: _dev/addons/ZenialCommunity/GUILD-VAULT-PLAN.md section 8):
-- the inbox with detail, actions and dialogs, and the vault log. Reads Z.GuildVault and asks GV.Can for every action; the addon takes nothing
-- out of the vault and ships nothing, an officer confirms by hand. The officer chat comes from GV.Chat (GuildVaultNotify.lua) and is only
-- used when it exists. GuildVaultUI.lua calls U.BuildGuildVaultOfficer / U.LayoutGuildVaultOfficer / U.FillGuildVaultOfficer / U.SelectGuildVaultOfficer.
local Z,L,A,U=ZenialCommunity,ZenialCommunity.Logic,ZenialCommunity.Adapter,ZenialCommunity.UI
local T,K=Z.Theme,Z.Kit
local GV=Z.GuildVault
if type(T)~='table'or type(K)~='table'or type(GV)~='table'or type(U.VaultDetail)~='function'then return U end
local S=U.Shared
local H,O
local function tr(s,...)return Z.T(s,...)end
local function place(f,x,y,w,h)
    f:ClearAllPoints();f:SetPoint('TOPLEFT',x,y);if w then f:SetWidth(w)end;if h then f:SetHeight(h)end
end
local function sizeList(f,x,y,w,h)
    local changed=f:GetWidth()~=w or f:GetHeight()~=h
    place(f,x,y,w,h);f.width=w-24;f.height=h;f.child:SetWidth(f.width);if changed and f.zenialRender then f.zenialRender()end
end
local SC=U.VaultScaffold
local ROW,BACK_H=SC.ROW,SC.BACK
local WIDE=760 -- from this width on the list stands left (60 %) and the detail right
local DAY=86400
local FILTERS={{'open','open','Open'},{'mine','own','Mine'},{'claimed','claimed','In progress'},{'approved','approved','Approved'}}
local EMPTY={open='No open requests.',mine='No requests taken over by you.',claimed='No requests in progress.',approved='No approved requests.'}
local PERIODS={pd7={7*DAY,'Last 7 days'},pd30={30*DAY,'Last 30 days'},pdall={false,'All'}}
local PERIOD_ORDER={'pd7','pd30','pdall'}
local EVENT_ORDER={'ev_all','ev_n','ev_c','ev_a','ev_s','ev_x','ev_r','ev_z','ev_k','ev_g','ev_t'}
local HOP={n='Requested',c='Taken over',a='Approved',r='Released',s='Shipped',x='Rejected',z='Withdrawn',k='Note changed',g='Handed over',t='Taken over by the guild leadership'}

-- Texts ----------------------------------------------------------------------------------------------------------------------------
local function chars(s)return select(2,s:gsub('[^\128-\191]',''))end
local function plain(s)return(tostring(s or''):gsub('|c%x%x%x%x%x%x%x%x',''):gsub('|r',''))end
-- Name for display: no realm, the form the guild list uses.
local function shown(name)
    if type(name)~='string'or name==''then return''end
    local _,display=L.Identity(name);return display or name
end
local function stamp(at)
    local ok,day=pcall(date,'%Y%j',at);local ok2,today=pcall(date,'%Y%j',A.Now())
    local fmt=ok and ok2 and day==today and'%H:%M'or A.Call(GetLocale)=='deDE'and'%d.%m. %H:%M'or'%m/%d %H:%M'
    local done,text=pcall(date,fmt,at);return done and text or''
end
local function wrapHeight(text,width)
    local cap=math.max(10,math.floor((width-32)/7));local lines=0
    for line in(plain(text)..'\n'):gmatch('(.-)\n')do lines=lines+math.max(1,math.ceil(chars(line)/cap))end
    return math.max(24,lines*14+10)
end
local function fact(label,value,width)
    local text=label..': '..value
    return{text=text,display=K.Paint('dim',label..': ')..K.Paint('text',value),flat=true,textInset=0,height=wrapHeight(text,width)}
end
local function head(text)
    return{text=text,noWrap=true,height=24,header=true,section=true,textInset=0,display=K.Paint('goldBright',text)}
end
local function oneLine(fs)if fs.SetWordWrap then fs:SetWordWrap(false)end;return fs end
local function itemPlain(R)return plain(U.VaultItemText(R))end
local function icon(R)return S.itemIcon(R.item)or T.IconSpec('bell')end
local function refresh()U.guildSig=nil;if U.RefreshGuildPage then U.RefreshGuildPage()end end

-- Saved state per character (Z.uiCharacter.vaultOfficer): filters, selection and scroll position ----------------------------------------
local function store()
    local c=Z.uiCharacter
    if type(c)=='table'then
        if type(c.vaultOfficer)~='table'then c.vaultOfficer={}end
        return c.vaultOfficer
    end
    U.vaultOfficerSession=U.vaultOfficerSession or{};return U.vaultOfficerSession
end
local function filterKey()
    local key=store().inboxFilter
    for _,f in ipairs(FILTERS)do if f[1]==key then return key end end
    return'open'
end
local function filterSpec()for _,f in ipairs(FILTERS)do if f[1]==filterKey()then return f end end end
local function periodKey()local key=store().logPeriod;return PERIODS[key]and key or'pd30'end
local function eventKey()
    local key=store().logEvent
    for _,k in ipairs(EVENT_ORDER)do if k==key then return key end end
    return'ev_all'
end
local function selKey(mode)return mode=='log'and'logSel'or'inboxSel'end
local function scrollKey(mode)return mode=='log'and'logScroll'or'inboxScroll'end
-- The selected request of a mode, or nil when it is gone.
local function selected(mode)
    local rid=store()[selKey(mode)]
    if type(rid)~='string'then return nil end
    local R=GV.Get(rid)
    if R and R.hasStatic then return R end
    return nil
end

-- Actions ------------------------------------------------------------------------------------------------------------------------
local function errorText(code)return U.VaultCommonError(code)or tr('This is not possible right now.')end
local function flushChat(rid)
    local chat=GV.Chat
    if type(chat)=='table'and type(chat.Flush)=='function'then A.Guard('GuildVault: officer chat',chat.Flush,rid)end
end
-- A click on an action; the request stays selected. Approval, shipment and rejection that are confirmed at once go to the officer chat
-- within this click (the client allows chat only then); a pending action is reported later with the button in the detail.
local function act(rid,op,args)
    local ok,code=GV.Act(rid,op,args)
    if not ok then U.Message(errorText(code))
    elseif code~='pending'and(op=='a'or op=='s'or op=='x')then flushChat(rid)end
    refresh();return ok,code
end
local function pendingChat(rid)
    local chat=GV.Chat
    if type(chat)~='table'or type(chat.Pending)~='function'then return false end
    local ok,list=pcall(chat.Pending,rid)
    return ok and type(list)=='table'and#list>0
end
-- Online officers (not the own character) who can take over a request.
local function officersOnline()
    local out={};local me=GV.OwnID();local GS=Z.GuildStatus
    local info=Z.Social and Z.Social.GuildMembers and Z.Social.GuildMembers()
    if not(GS and GS.OfficerState)then return out end
    for _,m in ipairs(info and info.members or{})do
        if m.id and m.id~=me and m.online and GS.OfficerState(m.id)==true then out[#out+1]={id=m.id,name=shown(m.name)}end
    end
    table.sort(out,function(a,b)return a.name<b.name end)
    return out
end
local function whisperTarget(R)
    local info=Z.Social and Z.Social.GuildMembers and Z.Social.GuildMembers()
    for _,m in ipairs(info and info.members or{})do if m.id==R.req then return m.name end end
    return R.reqName
end
local function closed(R)return R.state=='done'or R.state=='rejected'or R.state=='cancelled'end
-- What the officer may do with a request, asked from GV.Can only, and why not where something is missing.
-- Returns {main=key|nil, buttons={key,...}, reasons={{text,colorKey},...}}.
local function actionsFor(R)
    local out={buttons={},reasons={}}
    local rid=R.id;local me=GV.OwnID()
    local function reason(text,colorKey)out.reasons[#out.reasons+1]={text,colorKey or'textSoft'}end
    local function can(op,args)return(GV.Can(rid,op,args))==true end
    if R.req==me then reason(tr('Own request'));return out end
    local net=GV.Net
    if closed(R)then
        if pendingChat(rid)then out.buttons[#out.buttons+1]='chat'end
        return out
    end
    if R.state=='open'and can('c')then out.main='take'
    elseif R.state=='claimed'and can('a')then out.main='approve'
    elseif(R.state=='approved'or R.state=='partial')and can('s')then out.main='ship'end
    if out.main then out.buttons[#out.buttons+1]=out.main end
    if can('r')then out.buttons[#out.buttons+1]='release'end
    if can('x')then out.buttons[#out.buttons+1]='reject'end
    if R.check then
        if can('k',{on=false})then out.buttons[#out.buttons+1]='clearnote'end
    elseif(R.state=='approved'or R.state=='partial')and can('k',{})then out.buttons[#out.buttons+1]='note'end
    if R.coord and R.coord~=me and can('t')then out.buttons[#out.buttons+1]='coord'end
    -- The coordinator hands the responsibility to another officer who is online, for an open request as well as for one in work.
    if R.coord==me and can('g')and#officersOnline()>0 then out.buttons[#out.buttons+1]='handover'end
    if pendingChat(rid)then out.buttons[#out.buttons+1]='chat'end
    -- Reasons.
    local stale
    if R.pendingOp then
        reason(tr(R.pendingOp.op=='c'and'Takeover pending'or'Waiting for confirmation'),'accentBlue')
    else
        local err=net and net.LastError and net.LastError(rid)
        if err and err.at>=(R.upd or 0)then
            if err.code=='stale'then
                if err.op=='c'and R.handlerName and R.handlerName~=''then stale=true;reason(tr('Already taken over by %s',shown(R.handlerName)),'warning')
                else reason(tr('The request has changed.'),'warning')end
            elseif err.code=='timeout'then reason(tr('No answer from the coordinator'),'warning')end
        end
    end
    if R.handler and R.handler~=me and not stale and(R.state=='claimed'or R.state=='approved'or R.state=='partial')then
        reason(tr('%s is handling this',shown(R.handlerName or'')))
    end
    if R.check then reason(type(R.check)=='string'and tr('Shipment unclear: %s',R.check)or tr('Shipment unclear'),'warning')end
    if R.conflict then reason(tr('Conflicting state'),'warning')end
    if R.coord and R.coord~=me and(R.term or 0)>0 and net and net.Reachable and not net.Reachable(R.coord)and(#out.buttons>0 or R.pendingOp)then
        reason(tr('Coordinator %s is not online',shown(R.coordName or'')),'warning')
    end
    return out
end

-- What the log offers for a request: only the report in the officer chat, as long as lines wait for it.
local function logActions(R)
    local out={buttons={},reasons={}}
    if R and pendingChat(R.id)then out.buttons[1]='chat'end
    return out
end

-- Dialogs ------------------------------------------------------------------------------------------------------------------------
local function dialog(title,width,height)
    local d=H.panel(U.frame);d:ClearAllPoints();d:SetPoint('CENTER',U.frame,'CENTER',0,0);d:SetSize(width,height)
    d.titleLabel=H.label(d,title,16,-18,width-70,'GameFontNormalLarge')
    d.closeFn=function()d.rid=nil;d:Hide()end
    return d
end
local function finish(d)
    K.DialogHeader(d,d.titleLabel,d.closeFn);H.makeModal(d);d:SetFrameLevel(U.frame:GetFrameLevel()+80);d:Hide()
end
local function textBlock(parent,x,y,w,h,role,colorKey)
    local fs=K.Text(parent,'',role,colorKey);place(fs,x,y,w,h);fs:SetJustifyH('LEFT');fs:SetJustifyV('TOP')
    if fs.SetWordWrap then fs:SetWordWrap(true)end
    return fs
end
local function note(d,text)d.note:SetText(text and K.Paint('warning',text)or'')end
-- Free text of up to GV.FB_MAX characters: returns the cleaned text, nil for "empty", or false when it cannot be used.
local function cleanFeedback(raw)
    raw=raw or''
    if not raw:find('%S')then return nil end
    return GV.CleanText(raw,GV.FB_MAX)or false
end

-- Shipment: the quantity (rest as default, never more), an optional message, one click makes at most one confirmation.
local function buildShip()
    local d=dialog('Confirm shipment',480,396);U.vaultShip=d
    d.item=textBlock(d,16,-62,448,34,'heading','text')
    d.recipientCaption=oneLine(K.Text(d,tr('Recipient'),'caption','dim'));place(d.recipientCaption,16,-102,448,14)
    d.recipient=oneLine(K.Text(d,'','title'));place(d.recipient,16,-118,448,24)
    d.qty=H.edit(d,'Quantity',16,-152,110,5)
    d.rest=oneLine(K.Text(d,'','body'));place(d.rest,16,-171,448,16)
    d.msg=H.edit(d,'Message (optional)',16,-200,448,GV.FB_MAX)
    if d.msg.SetMaxBytes then d.msg:SetMaxBytes(0)end
    d.note=textBlock(d,16,-252,448,32,'body','warning')
    d.hint=textBlock(d,16,-288,448,30,'caption','dim');d.hint:SetText(tr('Confirm only after sending the items.'))
    d.confirm=H.button(d,'I have sent the items',16,-336,280,function()
        local rid=d.rid;local R=rid and GV.Get(rid)
        if not R then d.closeFn();return end
        local rest=R.qty-(R.sent or 0)
        local qty=rest
        if R.partial then
            local text=(d.qty:GetText()or''):match('^%s*(%d+)%s*$')
            qty=text and#text<=6 and tonumber(text)or 0
            if qty<1 or qty>rest then note(d,tr('Enter a quantity from 1 to %d.',rest));return end
        end
        local message=cleanFeedback(d.msg:GetText())
        if message==false then note(d,tr('Enter a text of up to %d characters.',GV.FB_MAX));return end
        -- From here one click is used up: a second click on the button finds no request.
        d.rid=nil
        local ok,code=act(rid,'s',{qty=qty,note=message})
        if not ok and(code=='qty'or code=='text')then d.rid=rid;note(d,errorText(code));return end
        d:Hide()
    end,'primary')
    d.cancel=H.button(d,'Cancel',308,-336,156,d.closeFn)
    finish(d)
end
local function openShip(R)
    if not U.vaultShip then buildShip()end
    local d=U.vaultShip;d.rid=R.id
    local rest=R.qty-(R.sent or 0)
    d.item:SetText(U.VaultItemText(R));d.recipient:SetText(shown(R.reqName))
    d.msg:SetText('');note(d,nil)
    d.qty:SetShown(R.partial==true);d.qty.caption:SetShown(R.partial==true)
    d.qty:SetText(tostring(rest))
    d.rest:SetText(K.Paint(R.partial and'dim'or'text',tr('Remaining: %d',rest)))
    d.rest:SetWidth(R.partial and 320 or 448);d.rest:ClearAllPoints();d.rest:SetPoint('TOPLEFT',R.partial and 140 or 16,R.partial and-174 or-160)
    d:Show()
end

-- Rejection: the text is required and goes to the requester.
local function buildReject()
    local d=dialog('Reject',460,330);U.vaultReject=d
    d.item=textBlock(d,16,-62,428,34,'heading','text')
    d.text=H.edit(d,'Feedback',16,-102,428,GV.FB_MAX,true)
    if d.text.SetMaxBytes then d.text:SetMaxBytes(0)end
    d.counter=oneLine(K.Text(d,'','caption','dim'));place(d.counter,344,-102,100,14);d.counter:SetJustifyH('RIGHT')
    d.text:SetScript('OnTextChanged',function()
        local n=chars(d.text:GetText()or'')
        d.counter:SetText(K.Paint(n>GV.FB_MAX and'warning'or'dim',tr('%d / %d',n,GV.FB_MAX)));if n>0 then note(d,nil)end
    end)
    d.hint=textBlock(d,16,-186,428,16,'caption','dim');d.hint:SetText(tr('The requester sees this text.'))
    d.note=textBlock(d,16,-210,428,32,'body','warning')
    d.confirm=H.button(d,'Reject',16,-262,200,function()
        local rid=d.rid;if not(rid and GV.Get(rid))then d.closeFn();return end
        local text=cleanFeedback(d.text:GetText())
        if not text then note(d,tr('Enter a text of up to %d characters.',GV.FB_MAX));return end
        d.rid=nil
        local ok,code=act(rid,'x',{text=text})
        if not ok and code=='text'then d.rid=rid;note(d,errorText(code));return end
        d:Hide()
    end,'danger')
    d.cancel=H.button(d,'Cancel',228,-262,160,d.closeFn)
    finish(d)
end
local function openReject(R)
    if not U.vaultReject then buildReject()end
    local d=U.vaultReject;d.rid=R.id
    d.item:SetText(U.VaultItemText(R));d.text:SetText('');note(d,nil);d:Show()
end

-- Shipment note: an optional text of up to GV.CHECK_MAX characters says what is unclear.
local function buildNote()
    local d=dialog('Shipment note',460,260);U.vaultCheckNote=d
    d.item=textBlock(d,16,-62,428,34,'heading','text')
    d.text=H.edit(d,'Note (optional)',16,-102,428,GV.CHECK_MAX)
    if d.text.SetMaxBytes then d.text:SetMaxBytes(0)end
    d.text:SetScript('OnTextChanged',function()note(d,nil)end)
    d.note=textBlock(d,16,-148,428,32,'body','warning')
    d.confirm=H.button(d,'Set note',16,-194,200,function()
        local rid=d.rid;if not(rid and GV.Get(rid))then d.closeFn();return end
        local raw=d.text:GetText()or''
        local text
        if raw:find('%S')then
            text=GV.CleanText(raw,GV.CHECK_MAX)
            if not text then note(d,tr('Enter a text of up to %d characters.',GV.CHECK_MAX));return end
        end
        d.rid=nil
        local ok,code=act(rid,'k',{on=true,text=text})
        if not ok and code=='text'then d.rid=rid;note(d,errorText(code));return end
        d:Hide()
    end,'primary')
    d.cancel=H.button(d,'Cancel',228,-194,160,d.closeFn)
    finish(d)
end
local function openNote(R)
    if not U.vaultCheckNote then buildNote()end
    local d=U.vaultCheckNote;d.rid=R.id
    d.item:SetText(U.VaultItemText(R));d.text:SetText('');note(d,nil);d:Show()
end

-- Handing over the responsibility: choose an online officer; he has to agree before anything changes.
local function buildHandover()
    local d=dialog('Hand over responsibility',420,230);U.vaultHandover=d
    d.names={}
    d.who=H.selector(d,'Officer',16,-70,388,{},function(value)d.id=value;if value~=''then note(d,nil)end end,function(value)return d.names[value]or''end)
    d.note=textBlock(d,16,-130,388,32,'body','warning')
    d.confirm=H.button(d,'Hand over responsibility',16,-176,240,function()
        local rid=d.rid;local R=rid and GV.Get(rid)
        if not R then d.closeFn();return end
        if not(d.id and d.names[d.id])then note(d,tr('No officer is online.'));return end
        local id,name=d.id,d.names[d.id]
        d.rid=nil
        local ok=GV.Net and GV.Net.Handover and GV.Net.Handover(rid,id)
        d:Hide()
        U.Message(ok and tr('Offer sent to %s.',name)or tr('This is not possible right now.'))
        refresh()
    end,'primary')
    d.cancel=H.button(d,'Cancel',268,-176,136,d.closeFn)
    finish(d)
end
local function openHandover(R)
    if not U.vaultHandover then buildHandover()end
    local d=U.vaultHandover;d.rid=R.id;d.names={}
    local ids={}
    for _,o in ipairs(officersOnline())do ids[#ids+1]=o.id;d.names[o.id]=o.name end
    d.id=ids[1]
    d.who:SetOptions(ids,ids[1]or'');note(d,#ids==0 and tr('No officer is online.')or nil)
    d:Show()
end
local function askCoordination(R)
    local text=(R.state=='approved'or R.state=='partial')and'Take over the coordination? The shipment is then marked as unclear until you have checked it.'or'Take over the coordination of this request?'
    local rid=R.id
    if U.PlannerConfirm then U.PlannerConfirm(tr(text),'Take over coordination',function()act(rid,'t')end)else act(rid,'t')end
end

-- Detail -------------------------------------------------------------------------------------------------------------------------
local function extraRows(R,width)
    local rows={}
    if#R.ships>0 then
        local open=R.qty-(R.sent or 0)>0 and R.state~='rejected'and R.state~='cancelled'
        rows[#rows+1]=head(tr((#R.ships>1 or open)and'Shipments'or'Shipment'))
        for _,ship in ipairs(R.ships)do
            local text=stamp(ship.at)..'  '..ship.qty..' × · '..shown(ship.by)
            rows[#rows+1]={text=text,display=K.Paint('dim',stamp(ship.at)..'  ')..K.Paint('text',ship.qty..' × · '..shown(ship.by)),flat=true,textInset=0,height=wrapHeight(text,width)}
        end
    end
    local rest=R.qty-(R.sent or 0)
    if(#R.ships>0 or R.state=='partial')and rest>0 and R.state~='rejected'and R.state~='cancelled'then rows[#rows+1]=fact(tr('Remaining'),tostring(rest),width)end
    return rows
end

-- Rows -----------------------------------------------------------------------------------------------------------------------------
local function matches(query,...)
    for _,value in ipairs({...})do
        if type(value)=='string'and plain(value):lower():find(query,1,true)then return true end
    end
    return false
end
local function pickSelection(mode,rid)store()[selKey(mode)]=rid;refresh()end
local function inboxItem(R,sel)
    local status,colorKey=U.VaultStatusText(R)
    local parts={shown(R.reqName),tr('%d / %d',R.sent or 0,R.qty)}
    local display={shown(R.reqName),tr('%d / %d',R.sent or 0,R.qty)}
    local sub=table.concat(parts,' · ')..' · '..status..' · '..U.VaultAgo(R.upd or R.at)
    local subDisplay=K.Paint('dim',table.concat(display,' · ')..' · ')..K.Paint(colorKey,status)..K.Paint('dim',' · '..U.VaultAgo(R.upd or R.at))
    local rid=R.id
    return{text=itemPlain(R),display=U.VaultItemText(R),subtitle=sub,subtitleDisplay=subDisplay,height=ROW,icon=icon(R),iconSize=28,noWrap=true,
        selected=R.id==sel,itemID=R.item,click=function()pickSelection('inbox',rid)end}
end
local function logItem(e,sel)
    local R=GV.Get(e.rid)
    local label=tr(HOP[e.op]or e.op)
    if e.op=='s'and e.n and e.n<e.qty then label=label..' '..e.n..' ×'end
    local itemText=U.VaultItemText({item=e.item,qty=e.qty,name=e.name})
    local no=e.no and e.no>0 and'#'..e.no or'#?'
    local who=shown(e.by or'')
    local sub=stamp(e.at)..' · '..no..' · '..shown(e.reqName)..' · '..label..(who~=''and' · '..who or'')
    local rid=e.rid
    return{text=plain(itemText),display=itemText,subtitle=sub,subtitleDisplay=K.Paint('dim',sub),height=ROW,icon=R and icon(R)or S.itemIcon(e.item)or T.IconSpec('bell'),
        iconSize=28,noWrap=true,selected=e.rid==sel,itemID=e.item,click=function()pickSelection('log',rid)end}
end
-- Chooses the filter in which a request is found (for a selection by a route or a message).
local function filterFor(R)
    local me=GV.OwnID()
    if R.state=='open'then return'open'end
    if R.state=='claimed'or R.state=='approved'or R.state=='partial'then
        if R.handler==me then return'mine'end
        return R.state=='claimed'and'claimed'or'approved'
    end
    return nil
end
function U.SelectGuildVaultOfficer(rid)
    local R=GV.Get(rid);if not(R and R.hasStatic)then return end
    local st=store();st.inboxSel=rid
    local want=filterFor(R)
    if want then
        local spec;for _,f in ipairs(FILTERS)do if f[1]==filterKey()then spec=f end end
        local found=false
        for _,r in ipairs(spec and GV.List(spec[2])or{})do if r.id==rid then found=true end end
        if not found then st.inboxFilter=want end
    end
    if O then O.setting=true;O.inboxQuery='';O.inboxSearch:SetText('');O.setting=false end
end

-- Page -----------------------------------------------------------------------------------------------------------------------------
local BUTTONS={
    take={'Take over'},approve={'Approve'},ship={'Confirm shipment'},release={'Release'},reject={'Reject',style='danger'},note={'Shipment note'},
    clearnote={'Clear note'},coord={'Take over coordination'},handover={'Hand over responsibility'},chat={'Report in officer chat'},
}
for _,key in ipairs({'take','approve','ship'})do BUTTONS[key].style='primary'end
local function current()return O.mode=='log'and selected('log')or selected('inbox')end

local function layout()
    if not O then return end
    local w,h=O.w or O.frame:GetWidth(),O.h or O.frame:GetHeight()
    local mode=O.mode or'inbox'
    local R=current()
    local narrow=w<WIDE
    local detailOnly=narrow and R~=nil
    local listW=narrow and w or math.floor(w*.6)-6
    local detailX=narrow and 0 or listW+12
    local detailW=narrow and w or w-detailX
    -- Filter row: the search with its caption first, the filters of the view beside it, fields 24 high.
    local headShown=not detailOnly
    local inbox,log=mode=='inbox',mode=='log'
    local sw=U.VaultSearchWidth(listW)
    local fx=sw+10
    for _,e in ipairs({O.inboxSearch,O.logSearch})do
        local on=headShown and(e==O.inboxSearch and inbox or e==O.logSearch and log)
        e:SetShown(on);e.caption:SetShown(on)
        place(e.caption,0,0,sw);place(e,0,-SC.CAPTION,sw,SC.FIELD)
    end
    local chipW=math.max(60,math.min(96,math.floor((listW-fx-18)/4)))
    for i,chip in ipairs(O.chips)do
        chip:SetShown(headShown and inbox);chip:SetSize(chipW,22);place(chip,fx+(i-1)*(chipW+6),-(SC.CAPTION+1))
    end
    local pw=math.min(170,math.floor(listW*.28));local ew=math.min(210,math.floor(listW*.26))
    O.period:SetShown(headShown and log);O.event:SetShown(headShown and log)
    place(O.period.caption,fx,0,pw);place(O.period.button,fx,-SC.CAPTION,pw,SC.FIELD);O.period:SetWidth(pw)
    place(O.event.caption,fx+pw+8,0,ew);place(O.event.button,fx+pw+8,-SC.CAPTION,ew,SC.FIELD);O.event:SetWidth(ew)
    O.info:SetShown(headShown);place(O.info,0,SC.INFO,listW,14)
    -- List.
    O.list:SetShown(not detailOnly)
    sizeList(O.list,0,SC.LIST,listW,math.max(60,h+SC.LIST))
    -- Detail area: right of the list, or alone below the "Back" button.
    local top=detailOnly and BACK_H or 0
    O.back:SetShown(detailOnly);place(O.back,0,0,110)
    local showDetail=R~=nil
    O.hint:SetShown(not showDetail and not narrow)
    place(O.hint,detailX+8,-8,detailW-16,40)
    O.detail:SetShown(showDetail)
    O.bar:SetShown(false)
    if showDetail then
        local barH=O.bar:Arrange(detailW,O.act)
        local dh=math.max(80,h-top-(barH>0 and barH+6 or 0))
        O.detail:Place(detailX,-top,detailW,dh)
        if barH>0 then place(O.bar,detailX,-(top+dh+6),detailW,barH);O.bar:SetShown(true)end
        local opts={rows=extraRows(R,O.detail.list.width or 400)}
        if O.mode=='inbox'and R.req~=GV.OwnID()then
            opts.recipientAction={text=tr('Whisper'),width=80,click=function()A.Whisper(whisperTarget(R))end}
        end
        O.detail:Set(R,opts)
    end
end
function U.LayoutGuildVaultOfficer(mw,mh)
    if not O then return end
    O.w,O.h=mw,mh
    layout()
end

local function restoreScroll(mode)
    if O.scrollFor~=mode then
        O.scrollFor=mode
        local at=tonumber(store()[scrollKey(mode)])or 0
        O.restoring=true
        O.list.zenialOffset=at;O.list:SetVerticalScroll(at)
        O.restoring=false
    end
end

local function countText(n,one,many)return K.Paint('dim',tr(n==1 and one or many,n))end
local function fillInbox()
    local spec=filterSpec()
    local sel=store().inboxSel
    for i,chip in ipairs(O.chips)do chip:SetChecked(FILTERS[i][1]==spec[1])end
    local query=(O.inboxQuery or''):lower():match('^%s*(.-)%s*$')
    local items,total={},0
    for _,R in ipairs(GV.List(spec[2]))do
        total=total+1
        if query==''or matches(query,shown(R.reqName),itemPlain(R),R.name)then items[#items+1]=inboxItem(R,sel)end
    end
    U.SetEmptyHint(O.list,total>0 and'Nothing found.'or EMPTY[spec[1]],'bell')
    S.rows(O.list,items,ROW)
    O.info:SetText(countText(#items,'%d request','%d requests'))
end
local function fillLog()
    local st=store()
    O.period:SetText(periodKey());O.event:SetText(eventKey())
    local filter={}
    local span=PERIODS[periodKey()][1]
    if span then filter.since=A.Now()-span end
    local ev=eventKey();if ev~='ev_all'then filter.op=ev:sub(4)end
    local query=(O.logQuery or''):lower():match('^%s*(.-)%s*$')
    local items,total={},0
    for _,e in ipairs(GV.Events(filter))do
        total=total+1
        if query==''or matches(query,shown(e.reqName),itemPlain({item=e.item,qty=e.qty,name=e.name}),e.name,shown(e.by or''))then items[#items+1]=logItem(e,st.logSel)end
    end
    U.SetEmptyHint(O.list,total>0 and'Nothing found.'or'No entries.','bell')
    S.rows(O.list,items,ROW)
    O.info:SetText(countText(#items,'%d entry','%d entries'))
end

function U.FillGuildVaultOfficer(mode)
    if not O then return end
    O.mode=mode=='log'and'log'or'inbox'
    local st=store()
    if st[selKey(O.mode)]and not selected(O.mode)then st[selKey(O.mode)]=nil end
    if O.mode=='inbox'then fillInbox()else fillLog()end
    if not O.hooked and O.list.HookScript then
        O.hooked=true
        O.list:HookScript('OnVerticalScroll',function(_,offset)if not O.restoring then store()[scrollKey(O.mode)]=offset end end)
    end
    restoreScroll(O.mode)
    local R=current()
    O.act=R and(O.mode=='inbox'and actionsFor(R)or logActions(R))or nil
    O.hint:SetText(K.Paint('dim',tr(O.mode=='log'and'Select an entry.'or'Select a request.')))
    layout()
end

function U.BuildGuildVaultOfficer(frame,helpers)
    H=helpers
    O={frame=frame,mode='inbox',chips={},inboxQuery='',logQuery=''}
    U.vaultOfficer=O
    local function search(parent,key)
        local e=H.edit(parent,'Search',0,0,200,60)
        e:SetScript('OnTextChanged',function(self)
            if O.setting then return end
            O[key]=self:GetText()or''
            S.Debounce('guildVaultOfficer'..key,refresh,.25)
        end)
        return e
    end
    -- Inbox header: the search, then the filters.
    local chipMaker=T.Chip or function(parent,text,w,h,onClick)
        local b=H.button(parent,text,0,0,w,onClick);b.SetChecked=function()end;return b
    end
    for i,f in ipairs(FILTERS)do
        local key=f[1]
        O.chips[i]=chipMaker(frame,tr(f[3]),90,22,function()
            local st=store();st.inboxFilter=key;st.inboxScroll=0;O.scrollFor=nil;refresh()
        end)
    end
    O.inboxSearch=search(frame,'inboxQuery')
    -- Log header: the search, then period and event.
    O.period=H.selector(frame,'Period',0,0,160,PERIOD_ORDER,function(value)local st=store();st.logPeriod=value;st.logScroll=0;O.scrollFor=nil;refresh()end,function(v)return tr(PERIODS[v][2])end)
    O.event=H.selector(frame,'Event',0,0,200,EVENT_ORDER,function(value)local st=store();st.logEvent=value;st.logScroll=0;O.scrollFor=nil;refresh()end,
        function(v)return v=='ev_all'and tr('All')or tr(HOP[v:sub(4)])end)
    O.logSearch=search(frame,'logQuery')
    O.info=oneLine(K.Text(frame,'','caption','dim'));O.info:SetHeight(14);O.info:SetJustifyH('LEFT')
    -- List and detail.
    O.list=H.list(frame,0,SC.LIST,400,300)
    O.detail=U.VaultDetail(frame)
    O.back=H.button(frame,'Back',0,0,110,function()store()[selKey(O.mode)]=nil;refresh()end)
    O.hint=K.Text(frame,'','body','dim');O.hint:SetJustifyH('LEFT');O.hint:SetJustifyV('TOP');if O.hint.SetWordWrap then O.hint:SetWordWrap(true)end
    -- The actions stand in a bar of their own below the detail (the same bar the own requests use).
    local function record()local R=current();return R end
    local handlers={
        take=function(R)act(R.id,'c')end,approve=function(R)act(R.id,'a')end,ship=function(R)openShip(R)end,release=function(R)act(R.id,'r')end,
        reject=function(R)openReject(R)end,note=function(R)openNote(R)end,clearnote=function(R)act(R.id,'k',{on=false})end,
        coord=function(R)askCoordination(R)end,handover=function(R)openHandover(R)end,
        chat=function(R)flushChat(R.id);refresh()end,
    }
    O.bar=U.VaultBar(frame,H,BUTTONS,function(key)local R=record();local fn=handlers[key];if R and fn then fn(R)end end)
    O.buttons,O.barText=O.bar.buttons,O.bar.text
    frame:Hide()
    return frame
end
return U

-- Guild vault, view "Vault" of the guild page (GuildUI.lua; plan: _dev/addons/ZenialCommunity/GUILD-VAULT-PLAN.md section 8).
-- Own requests, the form for a new request and the detail of a request. Reads Z.GuildVault only; nothing is sent from here.
-- The officer views (inbox, vault log) come from GuildVaultOfficerUI.lua through U.BuildGuildVaultOfficer / U.LayoutGuildVaultOfficer /
-- U.FillGuildVaultOfficer and are used only when they exist. The detail (U.VaultDetail) and the texts (U.VaultItemText, U.VaultStatusText,
-- U.VaultAgo) are shared with them.
local Z,L,A,U=ZenialCommunity,ZenialCommunity.Logic,ZenialCommunity.Adapter,ZenialCommunity.UI
local T,K=Z.Theme,Z.Kit
local GV=Z.GuildVault
if type(T)~='table'or type(K)~='table'or type(GV)~='table'then return U end
local H
local function tr(s,...)return Z.T(s,...)end
local function place(f,x,y,w,h)
    f:ClearAllPoints();f:SetPoint('TOPLEFT',x,y);if w then f:SetWidth(w)end;if h then f:SetHeight(h)end
end
local function oneLine(fs)if fs.SetWordWrap then fs:SetWordWrap(false)end;return fs end
local function sizeList(f,x,y,w,h)
    local changed=f:GetWidth()~=w or f:GetHeight()~=h
    place(f,x,y,w,h);f.width=w-24;f.height=h;f.child:SetWidth(f.width);if changed and f.zenialRender then f.zenialRender()end
end
local CONTENT=38 -- top of the content below the header row
local ROW,FORM_W=48,620
local ACTION_H,ACTION_W=36,170
local MODES={'mine','inbox','log'}
local MODE_LABELS={mine='My vault requests',inbox='Inbox',log='Vault log'}

-- Texts ----------------------------------------------------------------------------------------------------------------------------
-- Name for display: no realm, the form the guild list uses.
local function shown(name)
    if type(name)~='string'or name==''then return''end
    local _,display=L.Identity(name);return display or name
end
local function displayName(id)
    if type(id)~='string'then return''end
    local S=Z.Social;local info=S and S.GuildMembers and S.GuildMembers()
    for _,m in ipairs(info and info.members or{})do if m.id==id then return shown(m.name)end end
    local _,display=L.Identity(id)
    return((display or id):gsub('(%a)(%S*)',function(a,b)return a:upper()..b end))
end
local function chars(s)return select(2,s:gsub('[^\128-\191]',''))end
local function plain(s)return(tostring(s or''):gsub('|c%x%x%x%x%x%x%x%x',''):gsub('|r',''))end
local function qualityHex(quality)
    if type(quality)~='number'then return nil end
    local r,g,b=A.Call(C_Item and C_Item.GetItemQualityColor,quality)
    if not(type(r)=='number'and type(g)=='number'and type(b)=='number')then
        local e=type(ITEM_QUALITY_COLORS)=='table'and ITEM_QUALITY_COLORS[quality]
        if type(e)=='table'then r,g,b=e.r,e.g,e.b end
    end
    if type(r)~='number'or type(g)~='number'or type(b)~='number'then return nil end
    local function hex(v)return string.format('%02x',math.floor(math.min(1,math.max(0,v))*255+.5))end
    return hex(r)..hex(g)..hex(b)
end
local function colored(name,quality)
    local hex=qualityHex(quality)
    return hex and('|cff'..hex..name..'|r')or name
end
-- Item data of the game for a request, a short while cached.
local itemCache,itemAt,itemCount={},{},0
local function itemInfo(id)
    local now=A.Clock();local hit=itemCache[id]
    if hit~=nil and now-itemAt[id]<10 then return hit or nil end
    if itemCount>400 then itemCache,itemAt,itemCount={},{},0 end
    local p=GV.ParseItem(tostring(id))
    if hit==nil then itemCount=itemCount+1 end
    itemCache[id]=p or false;itemAt[id]=now
    return p
end
-- The name of the game; an item that is not known yet comes back with its number as the name, which is no name.
local function realName(name)
    if type(name)~='string'or name==''or name:match('^%s*%d+%s*$')then return nil end
    return name
end
local function itemName(R,p)
    return realName(p and p.name)or realName(R.name)or tr('Item %d',R.item)
end
-- "12 × Name", the name in the colour of its quality.
function U.VaultItemText(R)
    if type(R)~='table'then return''end
    local p=itemInfo(R.item)
    return R.qty..' × '..colored(itemName(R,p),p and p.quality)
end
-- "12 × Name" without colour codes.
local function itemPlain(R)return plain(U.VaultItemText(R))end
function U.VaultAgo(at)return U.Shared.age(at)end

local STATUS={
    open={'Open','textSoft'},claimed={'In progress','accentBlue'},approved={'Approved','success'},partial={'Partly shipped','goldBright'},
    done={'Shipped','success'},rejected={'Rejected','dangerText'},cancelled={'Cancelled','dim'},conflict={'Conflicting state','warning'},
    check={'Shipment unclear','warning'},unsent={'Not delivered yet','warning'},waiting={'Waiting for %s','warning'},
    shipPending={'Shipped · waiting for sync','accentBlue'},actPending={'Waiting for confirmation','accentBlue'},cancelAsked={'Cancellation requested','warning'},
}
-- Short status as text and the colour key that goes with it (the colour is only an addition), then the status code of GV.Status.
function U.VaultStatusText(R)
    local code,extra=GV.Status(R);local spec=STATUS[code]
    if not spec then return'','dim',code end
    local text
    if code=='waiting'then text=tr(spec[1],displayName(extra))
    else
        text=tr(spec[1])
        if(code=='claimed'or code=='approved'or code=='partial')and type(extra)=='string'and extra~=''then text=text..' · '..shown(extra)
        elseif code=='check'and type(extra)=='string'and extra~=''then text=text..' · '..extra end
    end
    return text,spec[2],code
end
local function neverSent(R)
    return R.delivery=='pending'and(R.tries or 0)==0 and not R.lastTry and R.term==0 and not R.pendingOp
end
local ERRORS={
    item='Enter an item link or an item ID.',qty='Enter a quantity from 1 to %d.',text='Enter a reason of up to %d characters.',
    dup='You already have an open request for this item.',limit='You can have at most %d open requests.',member='You are not on the guild list.',
    busy='Please wait for the last change.',
}
local function errorText(code)
    local text=ERRORS[code]
    if not text then return tr('This is not possible right now.')end
    if code=='qty'then return tr(text,GV.QTY_MAX)end
    if code=='text'then return tr(text,GV.REASON_MAX)end
    if code=='limit'then return tr(text,GV.OPEN_MAX)end
    return tr(text)
end
local function stamp(at)
    local ok,day=pcall(date,'%Y%j',at);local ok2,today=pcall(date,'%Y%j',A.Now())
    local fmt=ok and ok2 and day==today and'%H:%M'or A.Call(GetLocale)=='deDE'and'%d.%m. %H:%M'or'%m/%d %H:%M'
    local done,text=pcall(date,fmt,at);return done and text or''
end
local HOP={n='Requested',c='Taken over',a='Approved',r='Released',s='Shipped',x='Rejected',z='Withdrawn',k='Note changed',g='Handed over',t='Taken over by the guild leadership'}

-- Detail ---------------------------------------------------------------------------------------------------------------------------
local function wrapHeight(text,width)
    local cap=math.max(10,math.floor((width-32)/7));local lines=0
    for line in(plain(text)..'\n'):gmatch('(.-)\n')do lines=lines+math.max(1,math.ceil(chars(line)/cap))end
    return math.max(24,lines*14+10)
end
local function fact(label,value,width)
    local text=label..': '..value
    return{text=text,display=K.Paint('dim',label..': ')..K.Paint('text',value),flat=true,textInset=0,height=wrapHeight(text,width)}
end
local function line(text,width,colorKey)
    return{text=text,display=K.Paint(colorKey or'textSoft',text),flat=true,textInset=0,height=wrapHeight(text,width)}
end
local function head(text)
    return{text=text,noWrap=true,height=24,header=true,section=true,textInset=0,display=K.Paint('goldBright',text)}
end
local Detail={}
Detail.__index=Detail
-- opts: recipientAction = {text,width,click} on the recipient row; rows = further items appended after the history (officer views).
function Detail:Set(R,opts)
    opts=opts or{};self.record,self.opts=R,opts
    local width=self.list.width or 400
    local items={}
    if type(R)=='table'then
        local status,colorKey=U.VaultStatusText(R)
        local sub={status,tr('shipped %d / %d',R.sent or 0,R.qty)}
        local subDisplay={K.Paint(colorKey,status),K.Paint('dim',tr('shipped %d / %d',R.sent or 0,R.qty))}
        if R.no and R.no>0 then sub[#sub+1]='#'..R.no;subDisplay[#subDisplay+1]=K.Paint('dim','#'..R.no)end
        items[1]={text=itemPlain(R),display=U.VaultItemText(R),subtitle=table.concat(sub,' · '),subtitleDisplay=table.concat(subDisplay,K.Paint('dim',' · ')),
            icon=U.Shared.itemIcon(R.item)or T.IconSpec('bell'),iconSize=32,height=48,section=true,itemID=R.item}
        local recipient=fact(tr('Recipient'),shown(R.reqName),width)
        if opts.recipientAction then recipient.action=opts.recipientAction end
        items[#items+1]=recipient
        if R.partial then items[#items+1]=line(tr('Partial quantity accepted'),width,'dim')end
        if R.handlerName and R.handlerName~=''then items[#items+1]=fact(tr('Handled by'),shown(R.handlerName),width)end
        items[#items+1]=fact(tr('Reason'),R.reason,width)
        if R.fb and R.fb~=''then items[#items+1]=fact(tr('Feedback'),R.fb,width)end
        local code,extra=GV.Status(R)
        if code=='unsent'then items[#items+1]=line(tr('Not delivered yet. We will try again as soon as an officer is reachable.'),width,'warning')
        elseif code=='waiting'then items[#items+1]=line(tr('Waiting for %s',displayName(extra)),width,'warning')
        elseif R.coordName and R.coordName~=''then items[#items+1]=fact(tr('Coordinator'),shown(R.coordName),width)end
        if#R.hist>0 then
            items[#items+1]=head(tr('History'))
            for _,h in ipairs(R.hist)do
                local parts={tr(HOP[h.op]or h.op)}
                if h.op=='s'and h.n then parts[#parts+1]=h.n..' ×'end
                if h.by and h.by~=''then parts[#parts+1]=shown(h.by)end
                local text=stamp(h.at)..'  '..table.concat(parts,' · ')
                items[#items+1]={text=text,display=K.Paint('dim',stamp(h.at)..'  ')..K.Paint('text',table.concat(parts,' · ')),flat=true,textInset=0,height=wrapHeight(text,width)}
            end
        end
        for _,extraRow in ipairs(opts.rows or{})do items[#items+1]=extraRow end
    end
    H.rows(self.list,items,24)
end
function Detail:Place(x,y,w,h)sizeList(self.list,x,y,w,h);self.w,self.h=w,h end
function Detail:SetSize(w,h)
    local changed=self.w~=w or self.h~=h
    local _,_,_,x,y=self.list:GetPoint();sizeList(self.list,x or 0,y or 0,w,h);self.w,self.h=w,h
    if changed and self.record then self:Set(self.record,self.opts)end
end
function Detail:SetShown(on)self.list:SetShown(on)end
function Detail:GetRecord()return self.record end
-- The detail of a request as a flat list of quiet rows; shared with the officer views. :Set(R,opts), :SetSize(w,h), :Place(x,y,w,h), :SetShown(on).
function U.VaultDetail(parent)
    local d=setmetatable({},Detail)
    d.list=H.list(parent,0,0,400,300);K.InfoBlock(d.list);d.list:Hide()
    return d
end

-- Mode, screens -----------------------------------------------------------------------------------------------------------------
local function savedMode()
    local m=Z.uiCharacter and Z.uiCharacter.vaultMode
    return(m=='inbox'or m=='log')and m or'mine'
end
local function officerAllowed()
    local role,certain=GV.Role()
    return role=='officer'and certain==true and type(U.FillGuildVaultOfficer)=='function'
end
local function effectiveMode()
    local mode=U.vaultTempMode or savedMode()
    if mode~='mine'and not officerAllowed()then return'mine'end
    return mode
end
local function refresh()U.guildSig=nil;if U.RefreshGuildPage then U.RefreshGuildPage()end end

-- Form -------------------------------------------------------------------------------------------------------------------------
local function formDirty()
    if not U.vaultItem then return false end
    return(U.vaultItem:GetText()or'')~=''or(U.vaultReason:GetText()or'')~=''or(U.vaultQty:GetText()or'1')~='1'or U.vaultPartial:GetChecked()==true
end
-- Unsaved input of the form (UXNavigation): only while the form is on screen.
function U.VaultUnsaved()
    return U.vaultScreen=='form'and U.guildVault~=nil and U.guildVault:IsVisible()and formDirty()
end
local saving
local function saveDraft()
    if saving or not Z.UIState or not U.vaultItem then return end
    if not formDirty()then Z.UIState.Draft('vault',false);return end
    local reason=U.vaultReason:GetText()or''
    Z.UIState.Draft('vault',{item=U.vaultItem:GetText()or'',qty=U.vaultQty:GetText()or'1',reason=#reason<=192 and reason or'',partial=U.vaultPartial:GetChecked()==true})
end
local function clearForm()
    saving=true
    U.vaultItem:SetText('');U.vaultQty:SetText('1');U.vaultReason:SetText('');U.vaultPartial:SetChecked(false)
    saving=false
    U.vaultNote:SetText('');U.vaultGoto.rid=nil;U.vaultGoto:Hide()
    if Z.UIState then Z.UIState.Draft('vault',false)end
end
local function updateCounter()
    local n=chars(U.vaultReason:GetText()or'')
    U.vaultCounter:SetText(n>GV.REASON_MAX and K.Paint('warning',tr('%d / %d',n,GV.REASON_MAX))or K.Paint('dim',tr('%d / %d',n,GV.REASON_MAX)))
end
local function updatePreview()
    local text=U.vaultItem:GetText()or''
    local p=text~=''and GV.ParseItem(text)or nil
    U.vaultParsed=p
    if p then
        U.vaultSlot:SetItem({itemID=p.item,icon=p.icon,quality=p.quality});U.vaultSlot:Show()
        U.vaultPreview:SetText(colored(realName(p.name)or tr('Item %d',p.item),p.quality))
        U.vaultPreviewNote:SetText(p.bind==1 and K.Paint('warning',tr('Cannot be sent by mail.'))or'')
    else
        U.vaultSlot:SetEmpty();U.vaultSlot:Hide();U.vaultPreview:SetText('')
        U.vaultPreviewNote:SetText(text~=''and K.Paint('dim',tr('No item recognised.'))or'')
    end
end
local function formChanged()
    updatePreview();updateCounter();saveDraft()
    U.vaultNote:SetText('');if U.vaultGoto then U.vaultGoto.rid=nil;U.vaultGoto:Hide()end
end
local function openDetail(rid)
    U.vaultScreen,U.vaultRid='detail',rid;refresh()
end
local function closeForm()
    clearForm();U.vaultScreen,U.vaultTempMode='list',nil;refresh()
end
local function failure(text)
    U.vaultNote:SetText(K.Paint('warning',text))
end
-- One click makes at most one request: after a success the form is gone and empty.
local function send()
    if U.vaultScreen~='form'then return end
    local p=GV.ParseItem(U.vaultItem:GetText()or'')
    if not p then failure(errorText('item'));return end
    local qtyText=(U.vaultQty:GetText()or''):match('^%s*(%d+)%s*$')
    local qty=qtyText and#qtyText<=6 and tonumber(qtyText)or 0
    local reason=GV.CleanText(U.vaultReason:GetText()or'',GV.REASON_MAX)
    local input={item=p.item,var=p.var,name=realName(p.name),qty=qty,reason=reason or'',partial=U.vaultPartial:GetChecked()==true}
    local ok,code=GV.Validate(input)
    if not ok then failure(errorText(code));return end
    local dup=GV.Duplicate(p.item)
    if dup then failure(errorText('dup'));U.vaultGoto.rid=dup;U.vaultGoto:Show();return end
    local rid,why=GV.Create(input)
    if not rid then
        if why=='dup'then dup=GV.Duplicate(p.item);if dup then U.vaultGoto.rid=dup;U.vaultGoto:Show()end end
        failure(errorText(why));return
    end
    clearForm();openDetail(rid)
end
function U.OpenGuildVaultForm()
    U.vaultTempMode='mine';U.vaultScreen='form';U.vaultRid=nil
    if U.guildView~='vault'then if U.SetGuildView then U.SetGuildView('vault')end else refresh()end
end
-- A link put into the chat line (shift-click on an item) goes into the item field while it has the keyboard.
local function insertLink(link)
    local e=U.vaultItem
    if not e or U.vaultScreen~='form'or not U.guildVault or not U.guildVault:IsVisible()or not e:HasFocus()then return end
    if not A.Safe(link)or type(link)~='string'or link==''then return end
    if type(e.Insert)=='function'then e:Insert(link)else e:SetText((e:GetText()or'')..link)end
end
U.VaultInsertLink=insertLink
if type(hooksecurefunc)=='function'then
    if type(ChatFrameUtil)=='table'and type(ChatFrameUtil.InsertLink)=='function'then pcall(hooksecurefunc,ChatFrameUtil,'InsertLink',insertLink)
    elseif type(ChatEdit_InsertLink)=='function'then pcall(hooksecurefunc,'ChatEdit_InsertLink',insertLink)end
end

-- List -------------------------------------------------------------------------------------------------------------------------
local function listItem(R)
    local status,colorKey=U.VaultStatusText(R)
    local rest=tr('shipped %d / %d',R.sent or 0,R.qty)..' · '..tr('changed %s',U.VaultAgo(R.upd))
    local rid=R.id
    return{text=itemPlain(R),display=U.VaultItemText(R),subtitle=status..' · '..rest,subtitleDisplay=K.Paint(colorKey,status)..K.Paint('dim',' · '..rest),
        height=ROW,icon=U.Shared.itemIcon(R.item)or T.IconSpec('bell'),iconSize=28,noWrap=true,click=function()openDetail(rid)end}
end

-- Actions below the detail --------------------------------------------------------------------------------------------------------
local function doWithdraw()
    local R=GV.Get(U.vaultRid);if not R then return end
    local ok,code=GV.Withdraw(R.id)
    if ok==false or ok==nil then U.Message(errorText(code))end
    if not GV.Get(R.id)then U.vaultScreen,U.vaultRid='list',nil end
    refresh()
end
local function askWithdraw()
    if U.PlannerConfirm then U.PlannerConfirm(tr('Withdraw this request?'),'Withdraw',doWithdraw)else doWithdraw()end
end
local function askCancel()
    local R=GV.Get(U.vaultRid);if not R then return end
    local ok,code=GV.Act(R.id,'z')
    if not ok then U.Message(errorText(code))end
    refresh()
end
-- Which buttons the own request offers: what is not possible is not shown.
local function actionsFor(R)
    local out={}
    if not R or R.req~=GV.OwnID()then return out end
    if neverSent(R)then out[#out+1]='delete'
    elseif R.state=='open'and GV.Can(R.id,'z')then out[#out+1]='withdraw'
    elseif(R.state=='claimed'or R.state=='approved'or R.state=='partial')and not R.cancelAsked and GV.Can(R.id,'z')then out[#out+1]='ask'end
    return out
end

-- Page -------------------------------------------------------------------------------------------------------------------------
function U.BuildGuildVault(page,helpers)
    H=helpers
    local f=CreateFrame('Frame',nil,page);U.guildVault=f
    U.vaultBack=H.button(f,'Back',0,0,110,function()U.vaultScreen,U.vaultRid,U.vaultTempMode='list',nil,nil;refresh()end)
    U.vaultSwitch=K.Segmented(f,{{key='mine',label=tr(MODE_LABELS.mine)},{key='inbox',label=tr(MODE_LABELS.inbox)},{key='log',label=tr(MODE_LABELS.log)}},function(key)
        if Z.uiCharacter then Z.uiCharacter.vaultMode=key end
        U.vaultTempMode=nil;U.vaultScreen,U.vaultRid='list',nil;refresh()
    end)
    U.vaultSwitch:SetSegmentWidth(140)
    U.vaultNew=H.button(f,'New request',0,0,150,function()U.OpenGuildVaultForm()end,'primary')
    U.vaultList=H.list(f,0,-CONTENT,400,300)
    -- Detail of an own request.
    U.vaultDetail=U.VaultDetail(f)
    U.vaultActions=CreateFrame('Frame',nil,f)
    U.vaultDelete=H.button(U.vaultActions,'Delete',0,0,ACTION_W,function()doWithdraw()end,'danger')
    U.vaultWithdraw=H.button(U.vaultActions,'Withdraw',0,0,ACTION_W,askWithdraw)
    U.vaultAsk=H.button(U.vaultActions,'Request cancellation',0,0,ACTION_W,askCancel)
    -- Form.
    local form=CreateFrame('Frame',nil,f);U.vaultForm=form
    U.vaultItem=H.edit(form,'Item link or ID',0,0,FORM_W,256)
    U.vaultItem:SetScript('OnTextChanged',function()formChanged()end)
    U.vaultSlot=K.ItemSlot(form,36);U.vaultSlot:Hide()
    U.vaultPreview=oneLine(K.Text(form,'','body'));U.vaultPreview:SetHeight(16);U.vaultPreview:SetJustifyH('LEFT')
    U.vaultPreviewNote=oneLine(K.Text(form,'','caption','dim'));U.vaultPreviewNote:SetHeight(14);U.vaultPreviewNote:SetJustifyH('LEFT')
    U.vaultQty=H.edit(form,'Quantity',0,0,110,5);U.vaultQty:SetText('1')
    U.vaultQty:SetScript('OnTextChanged',function()formChanged()end)
    U.vaultRecipientCaption=oneLine(K.Text(form,tr('Recipient'),'caption','dim'));U.vaultRecipientCaption:SetHeight(14);U.vaultRecipientCaption:SetJustifyH('LEFT')
    U.vaultRecipient=oneLine(K.Text(form,'','body'));U.vaultRecipient:SetHeight(16);U.vaultRecipient:SetJustifyH('LEFT')
    U.vaultPartial=H.checkbox(form,'Accept partial quantity',0,0,220,function()saveDraft()end)
    oneLine(U.vaultPartial.text);U.vaultPartial.text:SetHeight(16)
    U.vaultReason=H.edit(form,'Reason',0,0,FORM_W,GV.REASON_MAX,true)
    -- 200 characters, not bytes: the umlauts must not cut the text short.
    if U.vaultReason.SetMaxBytes then U.vaultReason:SetMaxBytes(0)end
    U.vaultReason:SetScript('OnTextChanged',function()formChanged()end)
    U.vaultCounter=oneLine(K.Text(form,'','caption','dim'));U.vaultCounter:SetHeight(14);U.vaultCounter:SetJustifyH('RIGHT')
    U.vaultHint=K.Text(form,tr('Your guild officers read the reason. It may be mentioned in the officer chat.'),'caption','dim')
    U.vaultHint:SetHeight(28);U.vaultHint:SetJustifyH('LEFT');U.vaultHint:SetJustifyV('TOP');if U.vaultHint.SetWordWrap then U.vaultHint:SetWordWrap(true)end
    U.vaultNote=K.Text(form,'','body');U.vaultNote:SetHeight(32);U.vaultNote:SetJustifyH('LEFT');U.vaultNote:SetJustifyV('TOP');if U.vaultNote.SetWordWrap then U.vaultNote:SetWordWrap(true)end
    U.vaultGoto=H.button(form,'Go to request',0,0,140,function()
        local rid=U.vaultGoto.rid;if not rid then return end
        clearForm();openDetail(rid)
    end);U.vaultGoto:Hide()
    U.vaultSend=H.button(form,'Submit request',0,0,160,send,'primary')
    U.vaultCancel=H.button(form,'Cancel',0,0,120,closeForm)
    form:Hide()
    -- Officer views (inbox, vault log) take a frame of their own when their file is loaded.
    if type(U.BuildGuildVaultOfficer)=='function'then
        U.guildVaultOfficer=CreateFrame('Frame',nil,f);U.guildVaultOfficer:Hide()
        A.Guard('GuildVault: build officer views',U.BuildGuildVaultOfficer,U.guildVaultOfficer,H)
    end
    -- A draft of this session comes back.
    local draft=Z.UIState and Z.UIState.Draft('vault')
    if type(draft)=='table'then
        saving=true
        U.vaultItem:SetText(draft.item or'');U.vaultQty:SetText(draft.qty or'1');U.vaultReason:SetText(draft.reason or'');U.vaultPartial:SetChecked(draft.partial==true)
        saving=false
    end
    U.vaultScreen=U.vaultScreen or'list'
    if not U.vaultListener then U.vaultListener=GV.OnChange(function()
        if U.page==15 and U.guildPage and U.guildPage:IsVisible()then U.Shared.Debounce('guildVault',refresh,.1)end
    end)end
    f:Hide();return f
end
-- mw, mh = size of the page area below the tabs.
function U.LayoutGuildVault(mw,mh)
    local f=U.guildVault;if not f then return end
    place(U.vaultBack,0,0,110);place(U.vaultSwitch,0,0);place(U.vaultNew,mw-150,0,150)
    local body=math.max(80,mh-CONTENT)
    sizeList(U.vaultList,0,-CONTENT,mw,body)
    local actions=#actionsFor(GV.Get(U.vaultRid))
    local bar=actions>0 and ACTION_H or 0
    U.vaultDetail:Place(0,-CONTENT,mw,math.max(80,body-bar))
    place(U.vaultActions,0,-(CONTENT+math.max(80,body-bar)+4),mw,ACTION_H)
    -- Form.
    local w=math.min(mw,FORM_W);local form=U.vaultForm;place(form,0,-CONTENT,mw,body)
    place(U.vaultItem.caption,0,0,w);place(U.vaultItem,0,-17,w)
    place(U.vaultSlot,0,-48);place(U.vaultPreview,44,-50,w-44);place(U.vaultPreviewNote,44,-68,w-44)
    place(U.vaultQty.caption,0,-94,110);place(U.vaultQty,0,-111,110)
    place(U.vaultRecipientCaption,126,-94,170);place(U.vaultRecipient,126,-115,170)
    place(U.vaultPartial,w-260,-111);place(U.vaultPartial.text,w-260+27,-115,233)
    place(U.vaultReason.caption,0,-142,w-90);place(U.vaultCounter,w-90,-142,90)
    place(U.vaultReason,0,-159,w,64)
    place(U.vaultHint,0,-229,w);place(U.vaultNote,0,-261,w-(U.vaultGoto:IsShown()and 150 or 0));place(U.vaultGoto,w-140,-261,140)
    place(U.vaultSend,0,-297,160);place(U.vaultCancel,170,-297,120)
    if U.guildVaultOfficer then
        place(U.guildVaultOfficer,0,-CONTENT,mw,body)
        if type(U.LayoutGuildVaultOfficer)=='function'then A.Guard('GuildVault: officer layout',U.LayoutGuildVaultOfficer,mw,body)end
    end
end
function U.FillGuildVault()
    local role=GV.Role()
    local mode=effectiveMode()
    local officerView=mode~='mine'
    local allowedSwitch=officerAllowed()
    if not officerView and U.vaultScreen=='detail'then
        local R=GV.Get(U.vaultRid)
        if not(R and R.hasStatic and R.req==GV.OwnID())then U.vaultScreen,U.vaultRid='list',nil end
    end
    local screen=officerView and'officer'or U.vaultScreen
    -- Header: the switch (officers only) or the way back; the new request stays reachable from every list.
    U.vaultSwitch:SetShown(allowedSwitch and(officerView or screen=='list'))
    U.vaultSwitch:Select(mode)
    U.vaultBack:SetShown(screen=='detail')
    U.vaultNew:SetShown(role~=nil and(screen=='list'or officerView))
    U.vaultList:SetShown(screen=='list'and not officerView)
    U.vaultForm:SetShown(screen=='form')
    if U.guildVaultOfficer then U.guildVaultOfficer:SetShown(officerView)end
    local R=screen=='detail'and GV.Get(U.vaultRid)or nil
    U.vaultDetail:SetShown(R~=nil)
    U.vaultActions:SetShown(screen=='detail')
    if screen=='list'and not officerView then
        local items={}
        if role then for _,r in ipairs(GV.List('mine'))do items[#items+1]=listItem(r)end end
        U.SetEmptyHint(U.vaultList,role and'No requests.'or'The vault is not available right now.','bell')
        H.rows(U.vaultList,items,ROW)
    elseif R then
        U.vaultDetail:Set(R,nil)
        local list=actionsFor(R);local x=0
        for _,name in ipairs({'delete','withdraw','ask'})do
            local b=name=='delete'and U.vaultDelete or name=='withdraw'and U.vaultWithdraw or U.vaultAsk
            local on=false;for _,n in ipairs(list)do on=on or n==name end
            b:SetShown(on)
            if on then place(b,x,0,ACTION_W);x=x+ACTION_W+10 end
        end
    elseif screen=='form'then
        local id,name=GV.OwnID()
        U.vaultRecipient:SetText(shown(name or id or''))
        updatePreview();updateCounter()
    elseif officerView and type(U.FillGuildVaultOfficer)=='function'then
        A.Guard('GuildVault: officer fill',U.FillGuildVaultOfficer,mode)
    end
end
-- Selection by a route (guild/vault with a request id) or a message: the own request opens its detail, a request of somebody else
-- the officer view (U.SelectGuildVaultOfficer(rid), if there is one). Returns whether it was found.
function U.GuildVaultCanSelect(rid)
    local R=GV.Get(rid);if not(R and R.hasStatic)then return false end
    return R.req==GV.OwnID()or officerAllowed()
end
function U.OpenGuildVault(rid)
    if U.page~=15 or U.guildView~='vault'then
        if not U.OpenGuild('vault')then return false end
    end
    if rid==nil then U.vaultScreen,U.vaultRid='list',nil;refresh();return true end
    if not U.GuildVaultCanSelect(rid)then return false end
    local R=GV.Get(rid)
    if R.req==GV.OwnID()then U.vaultTempMode='mine';U.vaultScreen,U.vaultRid='detail',rid
    elseif officerAllowed()then
        U.vaultTempMode='inbox'
        if type(U.SelectGuildVaultOfficer)=='function'then A.Guard('GuildVault: officer select',U.SelectGuildVaultOfficer,rid)end
    else return false end
    refresh();return true
end
return U

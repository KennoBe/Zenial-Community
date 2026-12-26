-- Guild vault, view "Vault" of the guild page (GuildUI.lua; plan: _dev/addons/ZenialCommunity/GUILD-VAULT-PLAN.md section 8).
-- The stock of the guild bank (GuildVaultBank.lua), own requests, the form for a new request and the detail of a request.
-- Reads Z.GuildVault only; nothing is sent from here.
-- The officer views (inbox, vault log) come from GuildVaultOfficerUI.lua through U.BuildGuildVaultOfficer / U.LayoutGuildVaultOfficer /
-- U.FillGuildVaultOfficer and are used only when they exist. The detail (U.VaultDetail) and the texts (U.VaultItemText, U.VaultStatusText,
-- U.VaultAgo) are shared with them.
local Z,L,A,U=ZenialCommunity,ZenialCommunity.Logic,ZenialCommunity.Adapter,ZenialCommunity.UI
local T,K=Z.Theme,Z.Kit
local GV=Z.GuildVault
if type(T)~='table'or type(K)~='table'or type(GV)~='table'then return U end
local B=GV.Bank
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
local CONTENT=K.TabMetrics.rowHeight+K.TabMetrics.contentGap -- top of the content below the tab row
local ROW,FORM_W=48,620
local BACK_H=34
local MODE_LABELS={bank='Guild bank',mine='My vault requests',inbox='Inbox',log='Vault log'}
local BANK_SEARCH_W,BANK_TAB_W=280,220
-- One frame for every list of the vault: the filter row (the search with its caption first, the filters of the view beside it, fields 24 high),
-- the info line below it, then the list. "My vault requests" has no filter row: its list starts at the top of the content.
local SCAFFOLD={FIELD=24,CAPTION=17,INFO=-49,LIST=-70,ROW=ROW,BACK=BACK_H,SEARCH_MAX=240}
U.VaultScaffold=SCAFFOLD
-- Width of the search field in a filter row of this width.
function U.VaultSearchWidth(width)return math.max(120,math.min(SCAFFOLD.SEARCH_MAX,math.floor(width*.3)))end
-- The game has a guild bank at all.
local function bankOn()return type(B)=='table'and B.Available()end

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
    if itemCount>1200 then itemCache,itemAt,itemCount={},{},0 end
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
-- "Tab 2 · Materials", or "Tabs 1, 3" for several.
local function tabLabel(index,name)
    local text=tr('Tab %d',index)
    return type(name)=='string'and name~=''and text..' · '..name or text
end
local function tabsText(list)
    if#list==1 then
        local g=B.State();local tab=g and g.tabs[list[1]]
        return tabLabel(list[1],tab and tab.name)
    end
    return tr('Tabs %s',table.concat(list,', '))
end
-- Stock of an item in the guild bank as one line and its colour key; nil when the game has no guild bank. Unknown is not zero.
function U.VaultStockText(item)
    if not bankOn()then return nil end
    local n,at,tabs,complete=B.Stock(item)
    if n==nil then return tr('Stock unknown'),'dim'end
    local parts={}
    if n>0 then parts[1]=tr('%d in stock',n);parts[2]=tabsText(tabs)
    elseif complete then parts[1]=tr('Not in stock')
    else parts[1]=tr('Not in the tabs read')end
    parts[#parts+1]=tr('as of %s',U.VaultAgo(at))
    return table.concat(parts,' · '),n>0 and'text'or'warning'
end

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
    if code=='waiting'then text=type(extra)=='string'and extra~=''and tr(spec[1],displayName(extra))or tr('Looking for an officer')
    else
        text=tr(spec[1])
        if(code=='claimed'or code=='approved'or code=='partial'or code=='cancelAsked')and type(extra)=='string'and extra~=''then text=text..' · '..shown(extra)
        elseif code=='check'and type(extra)=='string'and extra~=''then text=text..' · '..extra end
    end
    return text,spec[2],code
end
local function neverSent(R)
    return R.delivery=='pending'and(R.tries or 0)==0 and not R.lastTry and R.term==0 and not R.pendingOp
end
-- Refusals of the model that both the own requests and the officer views can meet, one short sentence each; nil for any other code.
local COMMON={
    busy='Please wait for the last change.',stale='The request has changed.',state='This request cannot be changed any more.',
    right='You are not allowed to do this.',own='Not possible with your own request.',check='Shipment unclear. Check it first.',
}
function U.VaultCommonError(code)return COMMON[code]and tr(COMMON[code])or nil end
local ERRORS={
    item='Enter an item link or an item ID.',qty='Enter a quantity from 1 to %d.',text='Enter a reason of up to %d characters.',
    dup='You already have an open request for this item.',limit='You can have at most %d open requests.',member='You are not on the guild list.',
}
local function errorText(code)
    local text=ERRORS[code]
    if not text then return U.VaultCommonError(code)or tr('This is not possible right now.')end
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
        if R.state=='open'or R.state=='claimed'or R.state=='approved'or R.state=='partial'then
            local stock,stockKey=U.VaultStockText(R.item)
            if stock then
                local row=fact(tr('Guild bank'),stock,width)
                row.display=K.Paint('dim',tr('Guild bank')..': ')..K.Paint(stockKey,stock)
                items[#items+1]=row
            end
        end
        if R.fb and R.fb~=''then items[#items+1]=fact(tr('Feedback'),R.fb,width)end
        local code=GV.Status(R)
        -- The status above says what is going on; this line only says what happens next. Members do not see the coordinator.
        if code=='unsent'then items[#items+1]=line(tr('Delivered as soon as an officer is online.'),width,'warning')
        elseif R.coordName and R.coordName~=''and GV.Role()=='officer'then items[#items+1]=fact(tr('Coordinator'),shown(R.coordName),width)end
        if R.conflict and code~='conflict'then items[#items+1]=line(tr('Conflicting state'),width,'warning')end
        if#R.hist>0 then
            items[#items+1]=head(tr('Timeline'))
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

-- Action bar -----------------------------------------------------------------------------------------------------------------------
-- The area below a detail: the reasons why something is waiting or not possible as text lines, then the buttons. Shared by the own
-- requests and the officer views. specs = {key={label,colorOrStyle}}; onClick(key); :Arrange(width,{buttons={key,...},reasons={{text,colorKey},...}})
-- places everything and gives back the height (0: nothing to show).
local function buttonWidth(label)return math.max(100,chars(label)*7+30)end
local function arrange(self,width,act)
    local inner=width-20
    local text={}
    for _,r in ipairs(act and act.reasons or{})do text[#text+1]=K.Paint(r[2],r[1])end
    local joined=table.concat(text,'\n')
    self.text:SetText(joined)
    local lines=0
    if joined~=''then
        local cap=math.max(10,math.floor(inner/6.5))
        for row in(plain(joined)..'\n'):gmatch('(.-)\n')do lines=lines+math.max(1,math.ceil(chars(row)/cap))end
    end
    local textH=lines*14
    local x,y,rowsUsed,inRow=0,0,0,0
    local want={}
    for _,key in ipairs(act and act.buttons or{})do want[key]=true end
    for _,key in ipairs(act and act.buttons or{})do
        local b=self.buttons[key]
        local label=tr(self.specs[key][1]);b:SetText(label)
        local w=math.min(inner,buttonWidth(label))
        if inRow>0 and x+w>inner then x,y,inRow=0,y+34,0 end
        place(b,10+x,-(10+(textH>0 and textH+6 or 0)+y),w);b:Show()
        x=x+w+8;inRow=inRow+1;rowsUsed=math.max(rowsUsed,y/34+1)
    end
    for key,b in pairs(self.buttons)do if not want[key]then b:Hide()end end
    if joined==''and rowsUsed==0 then return 0 end
    place(self.text,10,-8,inner,textH);self.text:SetShown(joined~='')
    return 10+(textH>0 and textH+6 or 0)+rowsUsed*34-(rowsUsed>0 and 6 or 0)+10
end
function U.VaultBar(parent,helpers,specs,onClick)
    local bar=CreateFrame('Frame',nil,parent,BackdropTemplateMixin and'BackdropTemplate'or nil)
    T.Panel(bar,'surface');bar:Hide();bar.specs,bar.buttons,bar.Arrange=specs,{},arrange
    bar.text=K.Text(bar,'','body');bar.text:SetJustifyH('LEFT');bar.text:SetJustifyV('TOP');if bar.text.SetWordWrap then bar.text:SetWordWrap(true)end
    for key,spec in pairs(specs)do
        bar.buttons[key]=helpers.button(bar,spec[1],0,0,150,function()onClick(key)end,spec.style)
        bar.buttons[key]:Hide()
    end
    return bar
end

-- Mode, screens -----------------------------------------------------------------------------------------------------------------
-- The view chosen last; without a choice the guild bank, where the game has one.
local function savedMode()
    local m=Z.uiCharacter and Z.uiCharacter.vaultView
    if m=='inbox'or m=='log'or m=='mine'then return m end
    return bankOn()and'bank'or'mine'
end
local function officerAllowed()
    local role,certain=GV.Role()
    return role=='officer'and certain==true and type(U.FillGuildVaultOfficer)=='function'
end
local function effectiveMode()
    local mode=U.vaultTempMode or savedMode()
    if(mode=='inbox'or mode=='log')and not officerAllowed()then return'mine'end
    if mode=='bank'and not bankOn()then return'mine'end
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
        local stock,stockKey=U.VaultStockText(p.item)
        U.vaultPreviewNote:SetText(p.bind==1 and K.Paint('warning',tr('Cannot be sent by mail.'))or stock and K.Paint('dim',tr('Guild bank')..': ')..K.Paint(stockKey=='text'and'textSoft'or stockKey,stock)or'')
    else
        U.vaultSlot:SetEmpty();U.vaultSlot:Hide();U.vaultPreview:SetText('')
        U.vaultPreviewNote:SetText(text~=''and K.Paint('dim',tr('No item recognised.'))or'')
    end
end
-- An own open request for the same item is said as soon as the item is known, with the way to it.
local function showDuplicate()
    local p=U.vaultParsed
    local dup=p and GV.Duplicate(p.item)or nil
    if dup then
        U.vaultNote:SetText(K.Paint('warning',errorText('dup')));U.vaultGoto.rid=dup;U.vaultGoto:Show()
    elseif U.vaultGoto.rid then
        U.vaultNote:SetText('');U.vaultGoto.rid=nil;U.vaultGoto:Hide()
    end
end
local function formChanged()
    updatePreview();updateCounter();saveDraft()
    U.vaultNote:SetText('');if U.vaultGoto then U.vaultGoto.rid=nil;U.vaultGoto:Hide()end
    showDuplicate()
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
-- item: an item ID that goes into the item field (from the stock of the guild bank).
function U.OpenGuildVaultForm(item)
    U.vaultTempMode='mine';U.vaultScreen='form';U.vaultRid=nil
    if L.Int(item,1,GV.ITEM_MAX)and U.vaultItem then
        local p=itemInfo(item)
        U.vaultItem:SetText(p and type(p.link)=='string'and p.link or tostring(item))
    end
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

-- Guild bank -------------------------------------------------------------------------------------------------------------------
local bankFilter={query='',tab='ALL'}
local bankTabNames={}
-- Sort key of a name: lower case, the umlauts beside their base letters.
local FOLD={['ä']='a',['ö']='o',['ü']='u',['Ä']='a',['Ö']='o',['Ü']='u',['ß']='ss'}
local function sortKey(name)return(name:gsub('[\195][\128-\191]',FOLD):lower())end
local function bankRows()
    local query=bankFilter.query
    local list={}
    for _,e in ipairs(B.Items(tonumber(bankFilter.tab)))do
        local p=itemInfo(e.item)
        e.name,e.quality=realName(p and p.name),p and p.quality
        e.key=e.name and sortKey(e.name)
        if query==''or(e.name or tostring(e.item)):lower():find(query,1,true)then list[#list+1]=e end
    end
    table.sort(list,function(a,b)
        if(a.name==nil)~=(b.name==nil)then return a.name~=nil end
        if a.key~=b.key then return a.key<b.key end
        return a.item<b.item
    end)
    local items={}
    for i,e in ipairs(list)do
        local id=e.item;table.sort(e.tabs)
        local label=e.name or tr('Item %d',id)
        local open=function()U.OpenGuildVaultForm(id)end
        items[i]={text=e.count..' × '..label,display=e.count..' × '..colored(label,e.quality),subtitle=tabsText(e.tabs),height=ROW,
            icon=U.Shared.itemIcon(id)or T.IconSpec('bell'),iconSize=28,noWrap=true,itemID=id,click=open,action={text=tr('Request'),width=110,click=open}}
    end
    return items
end
local function bankInfo(shownCount)
    local g=B.State()
    if not g then return''end
    local parts={tr(shownCount==1 and'%d item'or'%d items',shownCount),tr('as of %s',U.VaultAgo(g.at))}
    local reader=B.Reader()
    if reader then parts[#parts+1]=tr('read by %s',reader)end
    local hidden,unread=B.Missing()
    if hidden>0 then parts[#parts+1]=K.Paint('warning',tr(hidden==1 and'%d tab is hidden from your rank'or'%d tabs are hidden from your rank',hidden))end
    if unread>0 then parts[#parts+1]=K.Paint('warning',tr(unread==1 and'%d tab not read yet'or'%d tabs not read yet',unread))end
    local withheld=GV.BankShare and GV.BankShare.Withheld()or 0
    if withheld>0 then parts[#parts+1]=K.Paint('warning',tr(withheld==1 and'%d tab is not shared'or'%d tabs are not shared',withheld))end
    return table.concat(parts,K.Paint('dim',' · '))
end
local function fillBank()
    local options,names={'ALL'},{}
    for _,t in ipairs(B.Tabs())do
        if not t.hidden then local key=tostring(t.index);options[#options+1]=key;names[key]=tabLabel(t.index,t.name)end
    end
    bankTabNames=names
    if bankFilter.tab~='ALL'and not names[bankFilter.tab]then bankFilter.tab='ALL'end
    local signature=table.concat(options,',')
    for _,key in ipairs(options)do signature=signature..'|'..(names[key]or'')end
    if U.vaultBankTabSig~=signature then U.vaultBankTabSig=signature;U.vaultBankTab:SetOptions(options,bankFilter.tab)end
    U.vaultBankTab:SetText(bankFilter.tab)
    local items=bankRows()
    local filtered=bankFilter.query~=''or bankFilter.tab~='ALL'
    U.SetEmptyHint(U.vaultBankList,B.State()and(filtered and'Nothing found.'or'No items in the tabs read.')or B.IsOpen()and'Reading the guild bank…'or GV.Role()~='officer'and'No stock yet. It arrives as soon as an officer is online.'or'Open the guild bank in the game to see its stock.','bell')
    H.rows(U.vaultBankList,items,ROW)
    U.vaultBankInfo:SetText(bankInfo(#items))
end
local function setBankFilter(key,value)
    if key=='query'then value=tostring(value or''):gsub('^%s+',''):gsub('%s+$',''):lower()end
    if bankFilter[key]==value then return end
    bankFilter[key]=value
    if U.vaultBank and U.vaultBank:IsVisible()then U.Shared.Debounce('guildVaultBank',fillBank,.15)end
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
-- What a waiting click of the member is doing: on its way, or the one it is waiting for is not online; after the time ran out, the
-- missing answer (the button is back then).
local function ownReasons(R)
    local out={}
    local net=GV.Net
    if R.pendingOp then
        local coord=R.coord or(R.term==0 and R.target and L.Identity(R.target))or nil
        if coord and net and net.Reachable and not net.Reachable(coord)then
            local name=R.coordName~=nil and R.coordName~=''and shown(R.coordName)or displayName(coord)
            out[1]={tr('%s is not online',name),'warning'}
        else out[1]={tr('Waiting for confirmation'),'accentBlue'}end
        return out
    end
    local err=net and net.LastError and net.LastError(R.id)
    if err and err.op=='z'and(err.at or 0)>=(R.upd or 0)then
        if err.code=='timeout'then out[1]={tr('No answer. Try again later.'),'warning'}
        elseif err.code=='stale'then out[1]={tr('The request has changed.'),'warning'}end
    end
    return out
end
local function ownAct(R)
    if not R or R.req~=GV.OwnID()then return nil end
    return{buttons=actionsFor(R),reasons=ownReasons(R)}
end
local BAR_SPECS={delete={'Delete',style='danger'},withdraw={'Withdraw'},ask={'Request cancellation'}}
local BAR_CLICK={delete=function()doWithdraw()end,withdraw=function()askWithdraw()end,ask=function()askCancel()end}

-- Page -------------------------------------------------------------------------------------------------------------------------
function U.BuildGuildVault(page,helpers)
    H=helpers
    local f=CreateFrame('Frame',nil,page);U.guildVault=f
    U.vaultBack=H.button(f,'Back',0,0,110,function()U.vaultScreen,U.vaultRid,U.vaultTempMode='list',nil,nil;refresh()end)
    -- Sub menu of the vault: the guild bank, the own requests, and for officers the inbox and the log.
    U.vaultSwitch=K.Tabs(f,{{key='bank',label=tr(MODE_LABELS.bank)},{key='mine',label=tr(MODE_LABELS.mine)},{key='inbox',label=tr(MODE_LABELS.inbox)},{key='log',label=tr(MODE_LABELS.log)}},function(key)
        if Z.uiCharacter then Z.uiCharacter.vaultView=key end
        U.vaultTempMode=nil;U.vaultScreen,U.vaultRid='list',nil;refresh()
    end)
    U.vaultNew=H.button(f,'New request',0,0,150,function()U.OpenGuildVaultForm()end,'primary')
    U.vaultList=H.list(f,0,-CONTENT,400,300)
    -- Stock of the guild bank: search, tab, one row per item; a click asks for the item.
    local bank=CreateFrame('Frame',nil,f);U.vaultBank=bank
    U.vaultBankSearch=H.edit(bank,'Search',0,0,BANK_SEARCH_W,64)
    U.vaultBankSearch:SetScript('OnTextChanged',function(self)setBankFilter('query',self:GetText())end)
    U.vaultBankTab=H.selector(bank,'Bank tab',0,0,BANK_TAB_W,{'ALL'},function(value)setBankFilter('tab',value)end,function(value)
        return value=='ALL'and tr('All tabs')or bankTabNames[value]or tr('Tab %d',tonumber(value)or 0)
    end)
    U.vaultBankTab:SetText('ALL')
    U.vaultBankInfo=oneLine(K.Text(bank,'','caption','dim'));U.vaultBankInfo:SetHeight(14);U.vaultBankInfo:SetJustifyH('LEFT')
    U.vaultBankList=H.list(bank,0,SCAFFOLD.LIST,400,300)
    bank:Hide()
    -- Detail of an own request: below the "Back" button, the actions and the reasons in the bar underneath.
    U.vaultDetail=U.VaultDetail(f)
    U.vaultActions=U.VaultBar(f,H,BAR_SPECS,function(key)BAR_CLICK[key]()end)
    U.vaultDelete,U.vaultWithdraw,U.vaultAsk=U.vaultActions.buttons.delete,U.vaultActions.buttons.withdraw,U.vaultActions.buttons.ask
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
    U.vaultHint=K.Text(form,tr('Only officers see the reason, also in the officer chat.'),'caption','dim')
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
    local function changed()
        if U.page==15 and U.guildPage and U.guildPage:IsVisible()then U.Shared.Debounce('guildVault',refresh,.1)end
    end
    if not U.vaultListener then U.vaultListener=GV.OnChange(changed)end
    if type(B)=='table'and not U.vaultBankListener then U.vaultBankListener=B.OnChange(changed)end
    -- Names and colours of items the game had not loaded yet.
    if not U.vaultItemEvents then
        local events=CreateFrame('Frame');U.vaultItemEvents=events
        if pcall(events.RegisterEvent,events,'GET_ITEM_INFO_RECEIVED')then
            events:SetScript('OnEvent',function(_,_,id)
                if type(id)=='number'then itemCache[id]=nil end
                if U.guildVault and U.guildVault:IsVisible()then U.Shared.Debounce('guildVaultItems',refresh,.5)end
            end)
        end
    end
    f:Hide();return f
end
-- The own detail: the "Back" button right below the sub menu, the detail under it, the action bar below that.
local function layoutDetail()
    local mw,mh=U.vaultMW,U.vaultMH;if not mw then return end
    local body=math.max(80,mh-CONTENT)
    place(U.vaultBack,0,-CONTENT,110)
    local R=U.vaultScreen=='detail'and GV.Get(U.vaultRid)or nil
    local barH=R and U.vaultActions:Arrange(mw,ownAct(R))or 0
    local dh=math.max(80,body-BACK_H-(barH>0 and barH+6 or 0))
    U.vaultDetail:Place(0,-(CONTENT+BACK_H),mw,dh)
    place(U.vaultActions,0,-(CONTENT+BACK_H+dh+6),mw,barH);U.vaultActions:SetShown(barH>0)
end
-- mw, mh = size of the page area below the tabs.
function U.LayoutGuildVault(mw,mh)
    local f=U.guildVault;if not f then return end
    U.vaultMW,U.vaultMH=mw,mh
    place(U.vaultSwitch,0,0);U.vaultSwitch:Fit(mw,150+12)
    U.vaultNew:ClearAllPoints();U.vaultNew:SetPoint('TOPRIGHT',U.vaultSwitch,'TOPRIGHT',0,-K.TabMetrics.actionY);U.vaultNew:SetWidth(150)
    local body=math.max(80,mh-CONTENT)
    sizeList(U.vaultList,0,-CONTENT,mw,body)
    -- Guild bank: search and tab side by side, the info line, the list.
    local sw=math.max(120,math.min(BANK_SEARCH_W,mw-BANK_TAB_W-10))
    place(U.vaultBank,0,-CONTENT,mw,body)
    place(U.vaultBankSearch.caption,0,0,sw);place(U.vaultBankSearch,0,-SCAFFOLD.CAPTION,sw,SCAFFOLD.FIELD)
    U.vaultBankTab:SetWidth(BANK_TAB_W);place(U.vaultBankTab.caption,sw+10,0,BANK_TAB_W);place(U.vaultBankTab.button,sw+10,-SCAFFOLD.CAPTION,BANK_TAB_W,SCAFFOLD.FIELD)
    place(U.vaultBankInfo,0,SCAFFOLD.INFO,mw)
    sizeList(U.vaultBankList,0,SCAFFOLD.LIST,mw,math.max(60,body+SCAFFOLD.LIST))
    layoutDetail()
    -- Form.
    local w=math.min(mw,FORM_W);local form=U.vaultForm;place(form,0,-CONTENT,mw,body)
    place(U.vaultItem.caption,0,0,w);place(U.vaultItem,0,-17,w)
    place(U.vaultSlot,0,-48);place(U.vaultPreview,44,-50,w-44);place(U.vaultPreviewNote,44,-68,w-44)
    place(U.vaultQty.caption,0,-94,110);place(U.vaultQty,0,-111,110)
    place(U.vaultRecipientCaption,126,-94,230);place(U.vaultRecipient,126,-115,230)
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
-- Why the list shows nothing without a guild role.
local function unavailableHint()
    return Z.offlineOnly and'The vault is not available in offline mode.'or'The vault needs a confirmed guild.'
end
function U.FillGuildVault()
    local role=GV.Role()
    local mode=role and effectiveMode()or'mine'
    local officerView=mode=='inbox'or mode=='log'
    local bankView=mode=='bank'
    local allowedSwitch=officerAllowed()
    if not officerView and U.vaultScreen=='detail'then
        local R=GV.Get(U.vaultRid)
        if not(R and R.hasStatic and R.req==GV.OwnID())then U.vaultScreen,U.vaultRid='list',nil end
    end
    local screen=officerView and'officer'or bankView and'bank'or U.vaultScreen
    -- Header: the sub menu stays in every view; the way back stands right below it. The new request has its own form.
    U.vaultSwitch:SetTabShown('bank',bankOn());U.vaultSwitch:SetTabShown('inbox',allowedSwitch);U.vaultSwitch:SetTabShown('log',allowedSwitch)
    U.vaultSwitch:SetShown(role~=nil)
    if screen=='form'then U.vaultSwitch:Select(nil)else U.vaultSwitch:Select(mode)end
    U.vaultSwitch:SetCount('inbox',allowedSwitch and GV.OpenCount()or 0)
    U.vaultBack:SetShown(screen=='detail')
    U.vaultNew:SetShown(role~=nil and screen~='form')
    U.vaultList:SetShown(screen=='list')
    U.vaultBank:SetShown(screen=='bank')
    U.vaultForm:SetShown(screen=='form')
    if U.guildVaultOfficer then U.guildVaultOfficer:SetShown(officerView)end
    local R=screen=='detail'and GV.Get(U.vaultRid)or nil
    U.vaultDetail:SetShown(R~=nil)
    U.vaultActions:SetShown(false)
    if screen=='bank'then fillBank()
    elseif screen=='list'then
        local items={}
        if role then for _,r in ipairs(GV.List('mine'))do items[#items+1]=listItem(r)end end
        U.SetEmptyHint(U.vaultList,role and'No requests.'or unavailableHint(),'bell')
        H.rows(U.vaultList,items,ROW)
    elseif R then
        layoutDetail()
        U.vaultDetail:Set(R,nil)
    elseif screen=='form'then
        local id,name=GV.OwnID()
        U.vaultRecipient:SetText(Z.me and type(Z.me.target)=='string'and Z.me.target~=''and Z.me.target or shown(name or id or''))
        updatePreview();updateCounter();showDuplicate()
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

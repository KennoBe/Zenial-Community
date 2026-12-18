-- Guild page, view "Help" (GuildHelp.lua): who in the guild needs help right now, the own requests on top, the switch for
-- shared wishes, the form for a crafter request and the two cards (an offer, a thanks). Reads Z.GuildHelp.View() only;
-- nothing is drawn while the page is closed.
local Z,U,A=ZenialCommunity,ZenialCommunity.UI,ZenialCommunity.Adapter
local T,K=Z.Theme,Z.Kit
if type(T)~='table'or type(K)~='table'then return U end
local function tr(s,...)return Z.T(s,...)end
local function place(f,x,y,w,h)
    f:ClearAllPoints();f:SetPoint('TOPLEFT',x,y);if w then f:SetWidth(w)end;if h then f:SetHeight(h)end
end
local function oneLine(fs)if fs.SetWordWrap then fs:SetWordWrap(false)end;return fs end
local ROW,HEAD,REQUEST_W,GAP,NOTE_H,TOP,FORM_HEAD=48,24,200,12,14,34,80
local RESULTS_MAX,SEARCH_MIN=30,2
local card={}

-- List ---------------------------------------------------------------------------------------------------------------
local function head(text,count)
    local label=tr(text)..(count and count>0 and'  '..count or'')
    return{text=label,noWrap=true,height=HEAD,header=true,section=true,textInset=0,display=K.Paint('goldBright',label)}
end
local function levelLine(data)
    if type(data)~='table'then return nil end
    return tr('Levels %d–%d',data.min,data.max)
end
local function join(parts)
    local clean={};for _,p in ipairs(parts)do if p and p~=''then clean[#clean+1]=p end end
    return table.concat(clean,' · ')
end
local function activityName(r)return Z.Locale.Activity(r.title)end
local function item(text,subtitle,icon,click,tooltip)
    return{text=text,subtitle=subtitle,height=ROW,icon=T.IconSpec(icon),iconColor='muted',iconSize=22,click=click,tooltip=tooltip}
end
local function lootTooltip(row)
    local GH=Z.GuildHelp;local lines={}
    for _,m in ipairs(row.members)do
        local names={};for i,id in ipairs(m.items)do if i<=6 then names[#names+1]=GH.ItemName(id)end end
        if#m.items>6 then names[#names+1]='+'..(#m.items-6)end
        lines[#lines+1]=m.name..': '..table.concat(names,', ')
    end
    return table.concat(lines,'\n')
end
local function openGroupFinder(activity)
    if not U.OpenFinderCreate then return end
    U.OpenFinderCreate(activity)
end
local function items(view)
    local GH=Z.GuildHelp;local list={}
    if#view.mine>0 then
        list[#list+1]=head('My requests',nil)
        for _,row in ipairs(view.mine)do
            if row.kind=='G'or row.kind=='Q'then
                local r=row.row;local key=r.key
                list[#list+1]=item(activityName(r),levelLine(r.data),row.kind=='G'and'members'or'bell',function()U.OpenActivity(key)end)
            elseif row.kind=='C'then
                local e=row.craft;local id=e.id
                local offers=#e.offers
                -- The first click asks, the second one within five seconds withdraws.
                local asked=U.guildHelpWithdraw==id and A.Clock()<(U.guildHelpWithdrawUntil or 0)
                list[#list+1]=item(GH.ItemName(e.item)..' ×'..e.qty,asked and tr('Click again to withdraw')or join({offers>0 and tr('Offers: %d',offers)or'',tr('Click to withdraw')}),'characters',function()
                    if U.guildHelpWithdraw==id and A.Clock()<(U.guildHelpWithdrawUntil or 0)then U.guildHelpWithdraw=nil;GH.CancelCraft(id)
                    else U.guildHelpWithdraw,U.guildHelpWithdrawUntil=id,A.Clock()+5 end
                    U.guildSig=nil;U.RefreshGuildPage()
                end)
            elseif row.kind=='O'then
                local e,o=row.craft,row.offer;local id,helper=e.id,o.id
                local entry=item(tr('%s can make it',o.name),tr('Click to request'),'characters',function()
                    local ok,err=GH.OpenOrder(id,helper);if not ok and err then U.Message(err)end
                end)
                entry.indent=16;list[#list+1]=entry
            elseif row.kind=='H'then
                local c=row.cand
                list[#list+1]=item(tr('Did %s help?',c.name),tr('Click to confirm'),'bell',function()GH.Confirm(c.id,c.kind)end)
            else
                list[#list+1]=item(tr('%s: %d wishes shared',row.name,#row.items),nil,'star',nil)
            end
        end
    end
    if#view.groups>0 then
        list[#list+1]=head('Looking for a group',#view.groups)
        for _,row in ipairs(view.groups)do
            local r=row.row;local key=r.key
            list[#list+1]=item(activityName(r)..' · '..r.ownerName,join({levelLine(r.data)or'',row.fit and tr('Fits your level')or nil}),'members',function()U.OpenActivity(key)end)
        end
    end
    if#view.quests>0 then
        list[#list+1]=head('Quests',#view.quests)
        for _,row in ipairs(view.quests)do
            local r=row.row;local key=r.key
            list[#list+1]=item(r.title..' · '..r.ownerName,join({levelLine(r.data)or'',row.fit and tr('Fits your level')or nil}),'bell',function()U.OpenActivity(key)end)
        end
    end
    if#view.crafts>0 then
        list[#list+1]=head('Crafters wanted',#view.crafts)
        for _,row in ipairs(view.crafts)do
            local e=row.craft;local peer,id=row.peer,e.id
            local sub=row.offered and tr('Offered')or row.can and tr('Click to offer')or nil
            local click=row.can and not row.offered and function()GH.Offer(peer,id)end or nil
            list[#list+1]=item(GH.ItemName(e.item)..' ×'..e.qty..' · '..row.name,join({row.can and tr('You can make this')or'',sub}),'characters',click)
        end
    end
    if#view.loot>0 then
        list[#list+1]=head('Loot wanted',#view.loot)
        for _,row in ipairs(view.loot)do
            local n=#row.members;local activity=row.activity
            local title=n==1 and tr('%s: %d member needs loot',row.name,n)or tr('%s: %d members need loot',row.name,n)
            list[#list+1]=item(title,join({tr('Click to create a group'),row.fit and tr('Fits your level')or nil}),'star',function()openGroupFinder(activity)end,lootTooltip(row))
        end
    end
    -- Profession cooldowns of the guild (GuildCooldowns.lua): who can craft now, who soon. Without data the section is gone.
    local CD=Z.GuildCooldowns;local cooldowns=CD and CD.Rows()or{}
    if#cooldowns>0 then
        list[#list+1]=head('Cooldowns',nil)
        for _,row in ipairs(cooldowns)do
            local ask=row.target and function()
                if not CD.Ask(row)then U.Message(tr('Whisper is unavailable.'))end
            end or nil
            local entry=item(CD.Label(row),CD.Text(row),'characters',ask)
            if ask then entry.action={text=tr('Ask'),width=80,click=ask}end
            list[#list+1]=entry
        end
    end
    return list
end

-- Form for a crafter request -----------------------------------------------------------------------------------------
local function results()
    local D=Z.CraftDirectory;local query=U.guildHelpSearch:GetText()or''
    local out={}
    if D and #query>=SEARCH_MIN then
        for _,row in ipairs(D.Search(query))do
            if row.itemID and row.itemID>0 and#out<RESULTS_MAX then out[#out+1]=row end
        end
    end
    return out
end
local function fillForm()
    local rows=results();local list={};local picked=U.guildHelpPick
    for _,row in ipairs(rows)do
        local selected=picked and picked.id==row.id
        list[#list+1]={text=row.name,subtitle=Z.Logic.PROFESSION_NAMES[row.professionID]and tr(Z.Logic.PROFESSION_NAMES[row.professionID])or nil,height=ROW,selected=selected,
            click=function()U.guildHelpPick=row;U.FillGuildHelp()end}
    end
    U.SetEmptyHint(U.guildHelpResults,'No results.','bell')
    U.guildHelpHelpers.rows(U.guildHelpResults,list,ROW)
end
function U.OpenGuildHelpForm()
    U.guildHelpMode='form';U.guildHelpPick=nil
    U.guildHelpSearch:SetText('');U.guildHelpQty:SetText('1')
    U.guildSig=nil;U.RefreshGuildPage()
end
local function closeForm()
    U.guildHelpMode=nil;U.guildHelpPick=nil
    U.guildHelpSearch:SetText('');U.guildHelpQty:SetText('1')
    U.guildSig=nil;U.RefreshGuildPage()
end
local function sendForm()
    local GH=Z.GuildHelp;local row=U.guildHelpPick
    if not row then U.Message('Select a recipe.');return end
    local qty=tonumber(U.guildHelpQty:GetText())
    local id,err=GH.RequestCraft(row.itemID,row.id,qty)
    if not id then U.Message(err or'Invalid request.');return end
    closeForm()
end

-- Page ---------------------------------------------------------------------------------------------------------------
function U.BuildGuildHelp(page,H)
    U.guildHelpHelpers=H
    local f=CreateFrame('Frame',nil,page);U.guildHelp=f
    local GH=Z.GuildHelp
    U.guildHelpWish=H.checkbox(f,'Share my wishes with the guild',0,0,420,function(self)
        local on=self:GetChecked()==true
        if not GH.SetShareWishes(on)then self:SetChecked(GH.WishChoice())end
        U.guildSig=nil;U.RefreshGuildPage()
    end)
    oneLine(U.guildHelpWish.text);U.guildHelpWish.text:SetHeight(16)
    U.guildHelpWishNote=oneLine(K.Text(f,'','caption','dim'));U.guildHelpWishNote:SetHeight(NOTE_H);U.guildHelpWishNote:SetJustifyH('LEFT')
    U.guildHelpRequest=H.button(f,'Request a crafter',0,0,REQUEST_W,function()U.OpenGuildHelpForm()end,'primary')
    U.guildHelpList=H.list(f,0,-TOP,400,300)
    local form=CreateFrame('Frame',nil,f);U.guildHelpForm=form
    U.guildHelpFormTitle=oneLine(K.Text(form,tr('Request a crafter'),'heading'));U.guildHelpFormTitle:SetHeight(18)
    U.guildHelpSearch=H.edit(form,'Item or recipe',0,-26,400,64)
    U.guildHelpSearch:SetScript('OnTextChanged',function()U.guildHelpPick=nil;if U.guildHelpMode=='form'then fillForm()end end)
    U.guildHelpResults=H.list(form,0,-70,400,200)
    U.guildHelpQty=H.edit(form,'Quantity',0,-300,120,2)
    U.guildHelpSend=H.button(form,'Send',0,-340,140,sendForm,'primary')
    U.guildHelpCancel=H.button(form,'Cancel',0,-340,140,closeForm)
    form:Hide();f:Hide()
    return f
end
-- mw, mh = size of the page area below the switch.
function U.LayoutGuildHelp(mw,mh)
    local f=U.guildHelp;if not f then return end
    local locked=not Z.GuildHelp.WishesAvailable()
    place(U.guildHelpWish,0,0);place(U.guildHelpWish.text,27,-4,math.max(100,mw-27-REQUEST_W-GAP))
    place(U.guildHelpRequest,mw-REQUEST_W,0,REQUEST_W)
    local top=TOP
    if locked then place(U.guildHelpWishNote,27,-TOP+2,math.max(100,mw-27));top=TOP+NOTE_H+6 end
    local sizeList=function(view,x,y,w,h)
        place(view,x,y,w,h);view.width=w-24;view.height=h;view.child:SetWidth(view.width);if view.zenialRender then view.zenialRender()end
    end
    sizeList(U.guildHelpList,0,-top,mw,math.max(80,mh-top))
    local form=U.guildHelpForm;place(form,0,0,mw,mh)
    place(U.guildHelpFormTitle,0,0,mw)
    local bottom=mh-30
    place(U.guildHelpSearch.caption,0,-26,mw);place(U.guildHelpSearch,0,-43,mw)
    local listH=math.max(80,mh-FORM_HEAD-100)
    sizeList(U.guildHelpResults,0,-FORM_HEAD-4,mw,listH)
    local qy=-(FORM_HEAD+4+listH+8)
    place(U.guildHelpQty.caption,0,qy,120);place(U.guildHelpQty,0,qy-17,120)
    place(U.guildHelpSend,mw-140*2-GAP,-(mh-28),140);place(U.guildHelpCancel,mw-140,-(mh-28),140)
end
function U.FillGuildHelp()
    local GH=Z.GuildHelp;local view=GH.View()
    local form=U.guildHelpMode=='form'
    U.guildHelpForm:SetShown(form)
    U.guildHelpWish:SetShown(not form);U.guildHelpRequest:SetShown(not form);U.guildHelpList:SetShown(not form)
    U.guildHelpWish.text:SetShown(not form)
    local locked=not view.available
    U.guildHelpWish:SetChecked(view.choice==true)
    -- Locked (no wish list yet): only switching off stays possible; switching on would be refused and is the default anyway.
    if U.guildHelpWish.SetEnabled then U.guildHelpWish:SetEnabled(not locked or view.choice==true)end
    U.guildHelpWishNote:SetText(locked and tr('Wishes come from the ZENIAL Companion.')or'')
    U.guildHelpWishNote:SetShown(locked and not form)
    if form then fillForm();return end
    local rows=items(view)
    U.SetEmptyHint(U.guildHelpList,'No open requests.','bell')
    U.guildHelpHelpers.rows(U.guildHelpList,rows,ROW)
end
function U.OnGuildHelpChanged()
    if U.page==15 and U.guildPage and U.guildPage:IsShown()and U.guildView=='help'and U.RefreshGuildPage then U.guildSig=nil;U.RefreshGuildPage()end
end

-- Cards --------------------------------------------------------------------------------------------------------------
local function cardFrame(index)
    local f=card[index]
    if f then return f end
    if not U.NewNotice then return nil end
    f=U.NewNotice('ZenialCommunityGuildHelpNotice'..index,96);card[index]=f;f.skipHistory=true
    f.heading:SetText(tr('Guild help'))
    f:SetScript('OnClick',function(self)
        self:Hide()
        local craft,helper=self.helpCraft,self.helpHelper
        if craft and helper then
            local ok,err=Z.GuildHelp.OpenOrder(craft,helper);if not ok and err and U.Message then U.Message(err)end
        end
    end)
    return f
end
-- One card per call, three at most at the same time (the oldest one is reused).
local nextCard=0
function U.GuildHelpCard(spec)
    if type(spec)~='table'or type(spec.name)~='string'then return false end
    nextCard=nextCard%3+1
    local f=cardFrame(nextCard);if not f then return false end
    f.helpCraft,f.helpHelper=nil,nil
    if spec.kind=='offer'then
        f.helpCraft,f.helpHelper=spec.craft,spec.helper
        f.text:SetText(tr('%s can make %s for you',spec.name,Z.GuildHelp.ItemName(spec.item)))
    else
        f.text:SetText(tr('%s thanks you for your help',spec.name))
    end
    f.hideAt=A.Clock()+10
    f:Show();return true
end
function U.GuildHelpCardsTick()
    local now=A.Clock()
    for _,f in pairs(card)do if f:IsShown()and f.hideAt and now>=f.hideAt and not f.hovered then f:Hide()end end
end
return U

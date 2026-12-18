-- Guild page, view "Raid access" (GuildAttune.lua): per raid the quest way with the number of members at each step, a click shows
-- the names; steps that need a group open the group finder or a quest request. Below: reputation of the new raids and the
-- members from level 55 without a report. Reads Z.GuildAttune.View() only; nothing is drawn while the page is closed.
local Z,U=ZenialCommunity,ZenialCommunity.UI
local T,K=Z.Theme,Z.Kit
if type(T)~='table'or type(K)~='table'then return U end
local function tr(s,...)return Z.T(s,...)end
local function place(f,x,y,w,h)
    f:ClearAllPoints();f:SetPoint('TOPLEFT',x,y);if w then f:SetWidth(w)end;if h then f:SetHeight(h)end
end
local ROW,HEAD,NAME_ROW,ACTION_W,NAMES_MAX=48,24,22,110,60
local open={}

local function head(text,count)
    local label=text..(count and count>0 and'  '..count or'')
    return{text=label,noWrap=true,height=HEAD,header=true,section=true,textInset=0,display=K.Paint('goldBright',label)}
end
local function short(name)return(tostring(name):match('^[^-]+'))or tostring(name)end
local function toggle(key)
    open[key]=not open[key]
    U.guildSig=nil;U.RefreshGuildPage()
end
-- Clicking a row shows or hides the names below it.
local function nameRows(list,key,names)
    if not open[key]then return end
    for i,e in ipairs(names)do
        if i>NAMES_MAX then
            list[#list+1]={text='+'..(#names-NAMES_MAX),height=NAME_ROW,indent=16,textInset=24}
            break
        end
        local text=short(e.name)
        list[#list+1]={text=text,height=NAME_ROW,indent=16,textInset=24,display=not e.online and K.Paint('dim',text)or nil}
    end
end
-- Who is meant: "you, Anna" up to three names (the own character first as "you"), else the number.
local NAMES_SHOWN=3
local function who(names,template,countTemplate)
    local n=#names
    if n==0 then return tr('Nobody')end
    if n>NAMES_SHOWN then return tr(countTemplate,n)end
    local list,own={},nil
    for _,e in ipairs(names)do
        if e.own and not own then own=true else list[#list+1]=short(e.name)end
    end
    if own then table.insert(list,1,tr('you'))end
    local text=table.concat(list,', ')
    return template and tr(template,text)or text
end
-- start = where the quest is picked up (GuildAttune.Start): "Quest giver · area x / y" follows the names in the second line.
local function countRow(list,key,title,names,action,template,countTemplate,start)
    local n=#names
    local line=who(names,template,countTemplate or'%d members')
    if start then line=line..'  ·  '..start.text end
    local A=Z.GuildAttune
    local entry={text=title,subtitle=line,height=ROW,icon=T.IconSpec('members'),iconColor='muted',iconSize=22,
        click=n>0 and function()toggle(key)end or nil,action=action,startMark=start and A and A.CanMark(start)and start or nil}
    list[#list+1]=entry
    nameRows(list,key,names)
end
local function groupAction(step)
    if step.elite then
        return{text=tr('Find a group'),width=ACTION_W,click=function()U.GuildAttuneRequest(step)end}
    elseif step.find then
        return{text=tr('Find a group'),width=ACTION_W,click=function()if U.OpenFinderCreate then U.OpenFinderCreate(step.find)end end}
    end
    return nil
end
local function items(view)
    local A=Z.GuildAttune;local list={}
    local intro=tr('Which access quest the members are at and who may already enter the raid.')
    list[#list+1]={text=intro,height=NAME_ROW,textInset=0,noWrap=true,display=K.Paint('dim',intro)}
    for _,item in ipairs(view.raids)do
        local raid=item.raid
        list[#list+1]=head(Z.Locale.Activity(raid.activity),item.reported)
        for _,st in ipairs(item.steps)do
            countRow(list,raid.key..':'..st.index,A.StepName(raid,st.index,st.step),st.names,groupAction(st.step),'Next quest for: %s','Next quest for %d members',A.Start(st.step))
        end
        countRow(list,raid.key..':done',tr('Access complete'),item.finished)
    end
    for _,item in ipairs(view.reps)do
        list[#list+1]=head(A.RepName(item.rep),item.reported)
        for _,lv in ipairs(item.levels)do
            countRow(list,item.rep.key..':'..lv.standing,A.StandingLabel(lv.standing),lv.names)
        end
    end
    if#view.silent>0 then
        list[#list+1]=head(tr('No report (level %d+)',A.MIN_LEVEL),#view.silent)
        for _,e in ipairs(view.silent)do
            local text=short(e.name)
            list[#list+1]={text=text,subtitle=tr('Level %d',e.level),height=NAME_ROW+14,textInset=8,display=not e.online and K.Paint('dim',text)or nil}
        end
    end
    return list
end

-- Small map button at the right end of a row with a quest giver: marks him on the map and opens the map. The list draws its rows
-- itself (UX.lua), so the buttons are put on the rows after each drawing.
local MARK_W=22
function U.GuildAttuneMarks(view)
    for _,b in ipairs(view.rows or{})do
        local item=b.zenialItem
        local start=b.IsShown and b:IsShown()and item and item.startMark or nil
        if start then
            if not b.zenialMark then
                local m=T.Button(b,'',MARK_W,MARK_W,nil,'secondary');b.zenialMark=m
                local icon=m:CreateTexture(nil,'OVERLAY');icon:SetSize(14,14);icon:SetPoint('CENTER');T.SetIcon(icon,'pin','textSoft')
                m:SetScript('OnClick',function(self)local A=Z.GuildAttune;if A and self.zenialStart then pcall(A.Mark,self.zenialStart)end end)
                m:SetScript('OnEnter',function(self)
                    if GameTooltip then GameTooltip:SetOwner(self,'ANCHOR_RIGHT');GameTooltip:SetText(tr('Mark on map'));GameTooltip:Show()end
                end)
                m:SetScript('OnLeave',function()if GameTooltip then GameTooltip:Hide()end end)
            end
            local m=b.zenialMark;m.zenialStart=start
            local right=8+(item.action and(item.action.width or 70)+6 or 0)
            m:ClearAllPoints();m:SetPoint('RIGHT',-right,0);m:Show()
            for _,fs in ipairs({b.text,b.subtitle})do
                local w=fs and fs.GetWidth and fs:GetWidth()
                if type(w)=='number'and w>MARK_W+8 then fs:SetWidth(w-MARK_W-8)end
            end
        elseif b.zenialMark then b.zenialMark:Hide()end
    end
end

-- A request for the quest of a step: the editor with the values of the quest, never sent by itself.
function U.GuildAttuneRequest(step)
    local A=Z.GuildAttune;local q=A and A.QuestRequest(step)
    if not q or not U.OpenQuestEditor then return false end
    if U.SetQuestView then U.SetQuestView('mine')end
    if Z.db and Z.db.quest then
        U.OpenQuestEditor(Z.db.quest)
        if U.Message then U.Message(tr('Your existing request is open for editing.'))end
        return true
    end
    U.OpenQuestEditor(nil)
    U.questEditQuestID=q.questID
    local f=U.questFields
    if f then
        f.title:SetText(q.title)
        if f.zone then f.zone:SetText(q.zone)end
        f.min:SetText(tostring(q.min));f.max:SetText(tostring(q.max))
        if f.note then f.note:SetText(q.note)end
    end
    if U.CaptureQuestDraft then U.CaptureQuestDraft()end
    return true
end

-- Page ---------------------------------------------------------------------------------------------------------------
function U.BuildGuildAttune(page,H)
    U.guildAttuneHelpers=H
    local f=CreateFrame('Frame',nil,page);U.guildAttune=f
    U.guildAttuneList=H.list(f,0,0,400,300)
    f:Hide()
    return f
end
-- mw, mh = size of the page area below the switch.
function U.LayoutGuildAttune(mw,mh)
    local f=U.guildAttune;if not f then return end
    local view=U.guildAttuneList
    place(view,0,0,mw,math.max(80,mh));view.width=mw-24;view.height=math.max(80,mh);view.child:SetWidth(view.width)
    if view.zenialRender then view.zenialRender()end
end
function U.FillGuildAttune()
    local A=Z.GuildAttune;local view=A and A.View()or{raids={},reps={},silent={}}
    local rows=view.has and items(view)or{}
    U.SetEmptyHint(U.guildAttuneList,'No raid access reported yet.','bell')
    local view=U.guildAttuneList
    U.guildAttuneHelpers.rows(view,rows,ROW)
    local draw=view.zenialRender
    if draw then
        view.zenialRender=function()draw();U.GuildAttuneMarks(view)end
        view.zenialRender()
    end
end
return U

-- Tooltip line for items that members of the own guild can craft: "Craftable in the guild: A, B (+n)". The index item -> crafter names
-- is built by a timer (T.Tick): at most every 30 s, never in a fight, only when the recipe cache or the guild changed. The tooltip
-- only reads the finished index, even a stale one; it never builds and never asks the craft directory. Switch: Z.ui.guildCraftTip.
local Z,L,A=ZenialCommunity,ZenialCommunity.Logic,ZenialCommunity.Adapter
local T={NAMES_MAX=3,BUILD_GAP=30,TICK_GAP=5,nextBuild=0}
Z.GuildCraftTooltip=T

local function enabled()return not Z.ui or Z.ui.guildCraftTip~=false end
local function short(name)return(tostring(name):match("^[^-]+"))or tostring(name)end
-- Coarse revision: the recipe cache and the guild, not the member revision and not who is online.
local function coarse()
    local C,S=Z.RecipeCache,Z.Social
    return(C and C.revision or 0)..":"..(S and S.GuildName()or"")
end

-- {[itemID]={names}} (short names, online ones first as they were at the build); the tooltip reads it only.
function T.Index()return T.index end
-- Builds the index when it is due; returns true if it was built. force skips the pause only (not the fight).
function T.Tick(force)
    local D=Z.CraftDirectory;if not D or not enabled()then return false end
    if A.Call(InCombatLockdown)==true then return false end
    local clock=A.Clock()
    if not force and clock<T.nextBuild then return false end
    if not D.HasGuild()then T.index,T.rev=nil,nil;return false end
    local rev=coarse()
    if T.index and T.rev==rev then return false end
    local refs={}
    for _,pid in ipairs(D.ORDER)do
        for _,row in ipairs(D.Recipes(pid,{mode="guild"}))do
            if type(row.itemID)=="number"and row.itemID>0 then
                local list=refs[row.itemID];if not list then list={};refs[row.itemID]=list end
                list[#list+1]={pid,row.id}
            end
        end
    end
    local index={}
    for itemID,list in pairs(refs)do
        local people,seen={},{}
        for _,ref in ipairs(list)do
            for _,c in ipairs(D.Crafters(ref[1],ref[2]))do
                if c.guild==true and not seen[c.key]then seen[c.key]=true;people[#people+1]=c end
            end
        end
        table.sort(people,function(a,b)
            if(a.online==true)~=(b.online==true)then return a.online==true end
            local x,y=string.lower(short(a.name)),string.lower(short(b.name));if x~=y then return x<y end
            return a.key<b.key
        end)
        if#people>0 then
            local names={};for i,c in ipairs(people)do names[i]=short(c.name)end
            index[itemID]=names
        end
    end
    T.index,T.rev,T.nextBuild=index,rev,clock+T.BUILD_GAP
    T.builds=(T.builds or 0)+1
    return true
end
-- Guild crafters of an item: short names (online first) from the finished index, or nil.
function T.Crafters(itemID)
    local index=T.index;local names=index and index[itemID]
    if not names or#names==0 then return nil end
    return names
end
function T.Line(itemID)
    local names=T.Crafters(itemID);if not names then return nil end
    local out={}
    for i,name in ipairs(names)do if i<=T.NAMES_MAX then out[#out+1]=name end end
    local text=table.concat(out,", ")
    if#names>T.NAMES_MAX then text=text.." (+"..(#names-T.NAMES_MAX)..")"end
    return Z.T("Craftable in the guild: %s",text)
end

-- Item ID of a tooltip: from the data of the game, else from the item link; secret values are never read.
local function itemOf(tooltip,data)
    if type(data)=="table"then
        local id=data.id
        if A.Safe(id)and type(id)=="number"and id>0 then return id end
    end
    if type(tooltip)=="table"and type(tooltip.GetItem)=="function"then
        local ok,_,link=pcall(tooltip.GetItem,tooltip)
        if ok and A.Safe(link)and type(link)=="string"then return tonumber(link:match("item:(%d+)"))end
    end
    return nil
end
function T.Add(tooltip,data)
    if not enabled()or type(tooltip)~="table"or type(tooltip.AddLine)~="function"then return false end
    local id=itemOf(tooltip,data);if not id then return false end
    if not(Z.Social and Z.Social.InGuild()==true)then return false end
    local line=T.Line(id);if not line then return false end
    local r,g,b=1,1,1
    if Z.Theme and Z.Theme.PaletteColor then r,g,b=Z.Theme.PaletteColor("goldText")end
    tooltip:AddLine(line,r,g,b)
    return true
end
local function safeAdd(tooltip,data)
    local ok,err=pcall(T.Add,tooltip,data)
    if not ok then T.lastError=tostring(err);A.ReportFault("GuildCraftTooltip: Add",err)end
end

-- Hooks: the tooltip data processor when the game has it, else the item scripts of the tooltips. Once each.
function T.Install()
    local processor,kinds=_G.TooltipDataProcessor,_G.Enum and _G.Enum.TooltipDataType
    if type(processor)=="table"and type(processor.AddTooltipPostCall)=="function"and type(kinds)=="table"and kinds.Item~=nil then
        if not T.processorHooked then T.processorHooked=pcall(processor.AddTooltipPostCall,kinds.Item,safeAdd)end
        if T.processorHooked then return"processor"end
    end
    if T.scriptsHooked then return"script"end
    local any=false
    for _,tooltip in ipairs({_G.GameTooltip,_G.ItemRefTooltip})do
        if type(tooltip)=="table"and type(tooltip.HookScript)=="function"then
            local ok=pcall(tooltip.HookScript,tooltip,"OnTooltipSetItem",function(self)
                if self.zenialGuildCraft then return end
                self.zenialGuildCraft=true;safeAdd(self)
            end)
            if ok then any=true;pcall(tooltip.HookScript,tooltip,"OnTooltipCleared",function(self)self.zenialGuildCraft=nil end)end
        end
    end
    T.scriptsHooked=any
    return any and"script"or nil
end
T.Install()
if type(CreateFrame)=="function"then
    local frame=CreateFrame("Frame");T.frame=frame
    local acc=0
    frame:SetScript("OnUpdate",function(_,dt)
        if type(dt)~="number"or not Z.db then return end
        acc=acc+dt
        if acc>=T.TICK_GAP then acc=0;A.Guard("GuildCraftTooltip: Tick",T.Tick)end
    end)
end
return T

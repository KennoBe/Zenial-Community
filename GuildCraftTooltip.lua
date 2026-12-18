-- Tooltip line for items that members of the own guild can craft: "Craftable in the guild: A, B (+n)". The index item -> recipes is
-- built on the first look-up from the guild recipes of the craft directory and dropped when the directory changes (its
-- revision covers the recipe cache and the guild list). In the tooltip only a look-up happens. Switch: Z.ui.guildCraftTip.
local Z,L,A=ZenialCommunity,ZenialCommunity.Logic,ZenialCommunity.Adapter
local T={NAMES_MAX=3}
Z.GuildCraftTooltip=T

local function enabled()return not Z.ui or Z.ui.guildCraftTip~=false end
local function short(name)return(tostring(name):match("^[^-]+"))or tostring(name)end

-- {[itemID]={{professionID,recipeID},...}} for the guild recipes; nil while there is no guild or no directory.
function T.Index()
    local D=Z.CraftDirectory;if not D or not D.HasGuild()then return nil end
    local rev=D.Revision()
    if T.index and T.indexRev==rev then return T.index end
    local index={}
    for _,pid in ipairs(D.ORDER)do
        for _,row in ipairs(D.Recipes(pid,{mode="guild"}))do
            if type(row.itemID)=="number"and row.itemID>0 then
                local list=index[row.itemID];if not list then list={};index[row.itemID]=list end
                list[#list+1]={pid,row.id}
            end
        end
    end
    T.index,T.indexRev=index,D.Revision()
    T.builds=(T.builds or 0)+1
    return index
end
-- Guild crafters of an item: names (online first) and the number of all.
function T.Crafters(itemID)
    local index=T.Index();local list=index and index[itemID];if not list then return nil end
    local D=Z.CraftDirectory;local names,seen={},{}
    for _,ref in ipairs(list)do
        for _,c in ipairs(D.Crafters(ref[1],ref[2]))do
            if c.guild==true and not seen[c.key]then seen[c.key]=true;names[#names+1]=c end
        end
    end
    if#names==0 then return nil end
    table.sort(names,function(a,b)
        if(a.online==true)~=(b.online==true)then return a.online==true end
        local x,y=string.lower(short(a.name)),string.lower(short(b.name));if x~=y then return x<y end
        return a.key<b.key
    end)
    return names
end
function T.Line(itemID)
    local names=T.Crafters(itemID);if not names then return nil end
    local out={}
    for i,c in ipairs(names)do if i<=T.NAMES_MAX then out[#out+1]=short(c.name)end end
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
    -- During a fight only a current index is used; nothing is built.
    local D=Z.CraftDirectory
    if A.Call(InCombatLockdown)==true and(not T.index or not D or T.indexRev~=D.Revision())then return false end
    local line=T.Line(id);if not line then return false end
    local r,g,b=1,1,1
    if Z.Theme and Z.Theme.PaletteColor then r,g,b=Z.Theme.PaletteColor("goldText")end
    tooltip:AddLine(line,r,g,b)
    return true
end
local function safeAdd(tooltip,data)
    local ok,err=pcall(T.Add,tooltip,data)
    if not ok then T.lastError=tostring(err)end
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
return T

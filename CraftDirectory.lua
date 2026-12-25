local Z,L,A=ZenialCommunity,ZenialCommunity.Logic,ZenialCommunity.Adapter
local D={counter=0}
Z.CraftDirectory=D

-- Logic layer of the craft page: professions, recipes, crafters and members, put together from the recipe cache, the
-- profiles of the contacts and the own characters. No frames, no network. Everything is kept per revision (see
-- D.Revision), so a page redraw does no work unless something changed.
D.ORDER={171,164,333,202,165,197,185,129,356,182,186,393}
D.GATHERING={[182]=true,[186]=true,[393]=true}
D.MAX_SEARCH=200
local MAX_FILTERS=128

local memo
local function lower(text)return string.lower(type(text)=="string"and text or"")end
local function profileID(row)
    local id=tonumber(row.id)
    if id and L.PROFESSION_NAMES[id]then return id end
    local name=L.ProfessionName(row.name or"")
    for pid,canonical in pairs(L.PROFESSION_NAMES)do if canonical==name then return pid end end
end

-- Changes with the cache, the own characters' recipes, the member lists and D.Invalidate(). Names that are still
-- unresolved add a coarse clock, so they are tried again every few seconds but never every frame.
-- Own guild as the guild cache knows it: a change of guild, roster or roster state rebuilds the guild marks.
local function guildSig()
    local S=Z.Social;local cache=S and S.guildCache
    if not cache then return""end
    return S.GuildName()..tostring(cache.membersRev)..(cache.loaded and"l"or"-")..(cache.complete and"c"or"-")
end
function D.HasGuild()local S=Z.Social;return S~=nil and S.InGuild()==true end
function D.Revision()
    local C,R=Z.RecipeCache,Z.AccountRecipes
    local index=R and R.Index()
    return(C and C.revision or 0)..":"..(index and index.sig or"")..":"..D.counter..":"..(Z.memberRevision or 0)..":"..guildSig()
        ..(memo and memo.unresolved and":"..math.floor(A.Clock()/10)or"")
end
function D.Invalidate()D.counter=D.counter+1 end

-- Name of a recipe: item name, else spell name, else fallback (an own or legacy name), else a numbered placeholder.
function D.RecipeName(id,itemID,fallback)
    if L.Int(itemID or 0,1,10000000)then
        local item=Z.Items and Z.Items.Get(itemID)
        if type(item)=="table"and type(item.name)=="string"and item.name~=""then return item.name,true end
    end
    local spell=A.SpellName(id)
    if spell then return spell,true end
    if type(fallback)=="string"and fallback~=""then return fallback,true end
    return Z.T("Recipe %d",tonumber(id)or 0),false
end

-- ===== Snapshot =====
local function supports(st,key)
    local value=st.supports[key]
    if value==nil then
        local sync=Z.RecipeSync
        value=sync and sync.Supports and A.Call(sync.Supports,key)and true or false
        st.supports[key]=value
    end
    return value
end
local function find(parent,key)
    parent[key]=parent[key]or key
    while parent[key]~=key do parent[key]=parent[parent[key]];key=parent[key]end
    return key
end
local function union(parent,a,b)
    a,b=find(parent,a),find(parent,b)
    if a~=b then if a<b then parent[b]=a else parent[a]=b end end
end
local function byOnlineName(a,b)
    if a.online~=b.online then return a.online==true end
    local x,y=lower(a.name),lower(b.name)
    if x~=y then return x<y end
    return a.key<b.key
end

local function visibleMembers(st)
    local db=Z.db;local me=Z.me and Z.me.key
    for key,peer in pairs(db and db.peers or{})do
        local contact=db.contacts[key]
        if key~=me and type(peer)=="table"and type(peer.data)=="table"and contact and not db.blocked[key]then
            local prof={}
            for _,row in ipairs(type(peer.data.professions)=="table"and peer.data.professions or{})do
                local id=type(row)=="table"and profileID(row)
                if id then prof[id]={rank=tonumber(row.rank)or 0,max=tonumber(row.max)or 0}end
            end
            local seen=math.max(tonumber(peer.memberSeenAt)or 0,tonumber(peer.lastContact)or 0,tonumber(peer.reportedAt)or 0)
            st.chars[key]={key=key,name=type(contact.target)=="string"and contact.target or key,classFile=peer.data.classFile,online=Z.IsOnline(key)==true,
                lastSeen=seen>0 and seen or nil,prof=prof,note=type(peer.data.professionNote)=="string"and peer.data.professionNote or"",
                main=type(peer.data.linkMain)=="string"and peer.data.linkMain or"",visible=true}
        end
    end
end
-- Alts of visible members that came through them (source "account"). They count once; a visible alt is a member itself.
local function cachedAlts(st)
    local root=type(ZenialCommunityDB)=="table"and ZenialCommunityDB.recipeCache
    local all=type(root)=="table"and root.lists
    local own=Z.account and Z.account.characters or{}
    for key,byProfession in pairs(type(all)=="table"and all or{})do
        if type(key)=="string"and type(byProfession)=="table"and not st.chars[key]and not Z.db.blocked[key]and key~=(Z.me and Z.me.key)and not own[key]then
            local via,name
            for _,entry in pairs(byProfession)do
                if type(entry)=="table"and entry.source=="account"and st.chars[entry.via]and(not via or entry.via<via)then via=entry.via;name=entry.target end
            end
            if via then
                local peer=Z.db.peers[key]
                local seen=peer and math.max(tonumber(peer.memberSeenAt)or 0,tonumber(peer.lastContact)or 0,tonumber(peer.reportedAt)or 0)or 0
                st.chars[key]={key=key,name=type(name)=="string"and name or key:match("^[^@]*@[^@]+@(.+)$")or key,online=Z.IsOnline(key)==true,lastSeen=seen>0 and seen or nil,
                    prof={},note="",main="",via=via}
            end
        end
    end
end
-- Same player: equal non-empty linkMain, or the via relation of the cache.
local function playerGroups(st)
    local parent={}
    for key,c in pairs(st.chars)do
        find(parent,key)
        if c.via then union(parent,key,c.via)end
        if c.main~=""then union(parent,key,c.main)end
    end
    local groups={}
    for key,c in pairs(st.chars)do
        if c.visible and c.online then
            local root=find(parent,key);groups[root]=groups[root]or{};groups[root][#groups[root]+1]=key
        end
    end
    for _,list in pairs(groups)do table.sort(list)end
    st.parent,st.groups=parent,groups
end
-- Contact options of one character, worked out once per snapshot.
local function contactOf(st,c)
    if c.contact then return c.contact end
    local out={}
    for _,key in ipairs(st.groups[find(st.parent,c.key)]or{})do if key~=c.key then out.playerOnlineKey=key;break end end
    if c.visible and c.online then out.whisperTarget=c.name;out.requestPeer=c.key
    elseif out.playerOnlineKey then
        out.whisperTarget=st.chars[out.playerOnlineKey].name
        if supports(st,out.playerOnlineKey)then out.requestPeer=out.playerOnlineKey end
    end
    c.contact=out;return out
end

local function ownProfile(key)
    if Z.db and key==Z.storageKey then return Z.db end
    local all=type(ZenialCommunityDB)=="table"and ZenialCommunityDB.characters;local p=type(all)=="table"and all[key]
    return type(p)=="table"and p or nil
end
-- Own characters of this world and faction.
local function ownCharacters(st)
    local me=Z.me or{}
    for key,c in pairs(Z.account and Z.account.characters or{})do
        if type(c)=="table"and c.realm==me.realm and c.faction==me.faction then
            local prof={}
            local p=ownProfile(key)
            for _,row in ipairs(p and type(p.professions)=="table"and p.professions or{})do
                local id=type(row)=="table"and profileID(row)
                if id then prof[id]={rank=tonumber(row.rank)or 0,max=tonumber(row.max)or 0}end
            end
            local current=key==Z.accountCharacterKey
            st.own[#st.own+1]={key=key,name=type(c.target)=="string"and c.target or key,own=true,online=current,classFile=current and me.classFile or nil,prof=prof,lastSeen=not current and L.Int(c.lastLogin,1,4102444800)and c.lastLogin or nil}
            st.ownByKey[key]=st.own[#st.own]
        end
    end
    table.sort(st.own,function(a,b)
        local x,y=lower(a.name),lower(b.name);if x~=y then return x<y end;return a.key<b.key
    end)
end

local function newProfession(st,id)
    return{id=id,members={},recipes={},ownChars={},crafterLists={},filters={},count=0}
end
local function addRecipe(pd,id,itemID,materials)
    local r=pd.recipes[id]
    if not r then r={id=id,itemID=itemID,materials=materials,holders={},ownChars={}};pd.recipes[id]=r;pd.count=pd.count+1
    else
        if r.itemID==0 and itemID~=0 then r.itemID=itemID end
        if r.materials==""and materials~=""then r.materials=materials end
    end
    return r
end

local function build()
    local C=Z.RecipeCache
    local st={chars={},own={},ownByKey={},supports={},professions={}}
    for _,id in ipairs(D.ORDER)do st.professions[id]=newProfession(st,id)end
    st.nameToID={};for id,name in pairs(L.PROFESSION_NAMES)do st.nameToID[name]=id end
    if not Z.db or not Z.db.peers then st.empty=true;return st end
    visibleMembers(st);cachedAlts(st);playerGroups(st);ownCharacters(st)
    -- Members per profession: the profession in the profile, or a list in the cache.
    for key,c in pairs(st.chars)do
        for id,pd in pairs(st.professions)do
            local entry=C and C.Get(key,id)
            if c.prof[id]or entry then
                local prof=c.prof[id]or{rank=0,max=0}
                if c.guild==nil then c.guild=Z.Social~=nil and Z.Social.IsGuildMember(key)==true end
                pd.members[#pd.members+1]={key=key,name=c.name,classFile=c.classFile,online=c.online,lastSeen=c.lastSeen,rank=prof.rank,max=prof.max,
                    note=c.note,hasList=entry~=nil,recipes=entry and entry.count or 0,char=c,entry=entry,guild=c.guild}
                if entry then
                    local names=entry.names and C.Names(key,id)or nil
                    for _,row in ipairs(C.Rows(key,id))do
                        local r=addRecipe(pd,row.id,row.itemID,row.materials)
                        r.holders[#r.holders+1]=pd.members[#pd.members]
                        if names and names[row.id]and not r.fallback then r.fallback=names[row.id]end
                    end
                end
            end
        end
    end
    for _,pd in pairs(st.professions)do table.sort(pd.members,byOnlineName)end
    -- Own characters and their recipes.
    for _,c in ipairs(st.own)do
        for id,prof in pairs(c.prof)do
            local pd=st.professions[id];if pd then pd.ownChars[#pd.ownChars+1]={key=c.key,name=c.name,rank=prof.rank,max=prof.max,char=c}end
        end
    end
    local R=Z.AccountRecipes
    for _,e in ipairs(R and R.Index().entries or{})do
        local id=st.nameToID[L.ProfessionName(e.profession or"")];local pd=id and st.professions[id]
        if pd then
            local r=addRecipe(pd,e.id,e.itemID or 0,e.materials or"")
            for _,holder in ipairs(e.holders)do
                local c=st.ownByKey[holder]
                if c then
                    r.ownChars[#r.ownChars+1]=c
                    if not pd.ownSeen then pd.ownSeen={}end
                    if not pd.ownSeen[holder]then
                        pd.ownSeen[holder]=true
                        local has=false;for _,o in ipairs(pd.ownChars)do if o.key==holder then has=true;break end end
                        if not has then pd.ownChars[#pd.ownChars+1]={key=holder,name=c.name,rank=0,max=0,char=c}end
                    end
                end
            end
            if not r.fallback and type(e.name)=="string"and e.name~=""then r.fallback=e.name end
        end
    end
    for _,pd in pairs(st.professions)do
        table.sort(pd.ownChars,function(a,b)local x,y=lower(a.name),lower(b.name);if x~=y then return x<y end;return a.key<b.key end)
        for _,r in pairs(pd.recipes)do table.sort(r.ownChars,function(a,b)local x,y=lower(a.name),lower(b.name);if x~=y then return x<y end;return a.key<b.key end)end
    end
    return st
end

local function state()
    local rev=D.Revision()
    if memo and memo.rev==rev then return memo end
    memo=build();memo.rev=D.Revision()
    return memo
end
local function markUnresolved(st)
    if not st.unresolved then st.unresolved=true;st.rev=D.Revision()end
end
local function named(st,r)
    if r.name==nil then
        r.name,r.resolved=D.RecipeName(r.id,r.itemID,r.fallback)
        r.lname=lower(r.name)
        if not r.resolved then markUnresolved(st)end
    end
    return r
end
local function requestable(st,r)
    local n,guildN,guildOnline=0,0,0
    for _,h in ipairs(r.holders)do
        local reachable=contactOf(st,h.char).requestPeer~=nil
        if reachable then n=n+1 end
        if h.guild then guildN=guildN+1;if reachable then guildOnline=guildOnline+1 end end
    end
    return n,guildN,guildOnline
end

-- ===== Public queries =====
function D.Professions()
    local st=state()
    if st.list then return st.list end
    local C=Z.RecipeCache;local out={}
    local T=Z.Theme
    for _,id in ipairs(D.ORDER)do
        local pd=st.professions[id];local online,withLists=0,0
        for _,m in ipairs(pd.members)do
            if m.online then online=online+1 end
            if m.hasList then withLists=withLists+1 end
        end
        local own={};for i,o in ipairs(pd.ownChars)do own[i]={name=o.name,rank=o.rank,max=o.max,key=o.key}end
        local name=L.PROFESSION_NAMES[id]
        out[#out+1]={id=id,name=name,icon=T and T.ProfessionIcon and T.ProfessionIcon(name)or nil,members=#pd.members,online=online,withLists=withLists,
            recipes=pd.count,own=own,gathering=D.GATHERING[id]==true}
    end
    st.list=out;return out
end

-- Ingredients from the game data, for recipes whose list came without them.
local function catalogMaterials(professionID,id)
    local info=Z.CraftGrouping and Z.CraftGrouping.Info(professionID,id)
    return info and info.materials or""
end
local function recipeRows(st,pd)
    if pd.rows then return pd.rows end
    local rows={}
    for _,r in pairs(pd.recipes)do
        named(st,r)
        local own={};for i,o in ipairs(r.ownChars)do own[i]=o.name end
        local reachable,guildN,guildOnline=requestable(st,r)
        -- guild / guildOnline: crafters of the own guild (never the own characters, those are "own").
        r.row={id=r.id,professionID=pd.id,itemID=r.itemID,name=r.name,resolved=r.resolved,materials=r.materials~=""and r.materials or catalogMaterials(pd.id,r.id),crafters=#r.holders+#r.ownChars,
            online=r.resolved and reachable or 0,own=own,guild=guildN,guildOnline=r.resolved and guildOnline or 0}
        rows[#rows+1]=r
    end
    table.sort(rows,function(a,b)
        if a.lname~=b.lname then return a.lname<b.lname end
        return a.id<b.id
    end)
    pd.rows=rows;return rows
end
-- Recipes of the catalogue (CraftRecipeData) that no known crafter has: no holders, no own character. Built on first use per
-- snapshot. The names come from the client at once (item cache, else spell name); a missing name never raises the revision.
local function catalogRows(st,pd)
    if pd.catalogRows then return pd.catalogRows end
    local rows={}
    local text=Z.CraftRecipeData and Z.CraftRecipeData[pd.id]
    if type(text)=="string"then
        for spell,item in text:gmatch("(%d+),%d+,%d+,%d+,%d+,(%d+),%d+,%d+")do
            local id=tonumber(spell)
            if not pd.recipes[id]then
                local itemID=tonumber(item)
                local name,resolved=D.RecipeName(id,itemID,nil)
                local r={id=id,itemID=itemID,name=name,lname=lower(name),catalog=true,holders={},ownChars={}}
                r.row={id=id,professionID=pd.id,itemID=itemID,name=name,resolved=resolved,materials=catalogMaterials(pd.id,id),crafters=0,online=0,own={},guild=0,guildOnline=0,nobody=true}
                rows[#rows+1]=r
            end
        end
    end
    pd.catalogRows=rows;return rows
end
-- Recipes of the catalogue of a profession, known ones included (the "All" list of the profession).
function D.CatalogCount(professionID)
    local st=state();local pd=st.professions[professionID]
    if not pd then return 0 end
    if pd.catalogTotal then return pd.catalogTotal end
    local n=pd.count or 0
    local text=Z.CraftRecipeData and Z.CraftRecipeData[professionID]
    if type(text)=="string"then
        for spell in text:gmatch("(%d+),%d+,%d+,%d+,%d+,%d+,%d+,%d+")do
            if not pd.recipes[tonumber(spell)]then n=n+1 end
        end
    end
    pd.catalogTotal=n;return n
end
local function byName(a,b)
    if a.lname~=b.lname then return a.lname<b.lname end
    return a.id<b.id
end
-- Known recipes and the catalogue ones together, sorted by name.
local function allRows(st,pd)
    if pd.allRows then return pd.allRows end
    local rows={}
    for _,r in ipairs(recipeRows(st,pd))do rows[#rows+1]=r end
    for _,r in ipairs(catalogRows(st,pd))do rows[#rows+1]=r end
    table.sort(rows,byName)
    pd.allRows=rows;return rows
end
local function hasCrafter(r,key)
    for _,h in ipairs(r.holders)do if h.key==key then return true end end
    for _,o in ipairs(r.ownChars)do if o.key==key then return true end end
    return false
end
-- filter: {query=string, mode="all"|"online"|"mine"|"guild", crafter=memberKey|nil, catalog=true|nil}
-- catalog: mode "all" also lists the recipes of the catalogue that nobody known has (row.nobody); without it only recipes someone knows.
function D.Recipes(professionID,filter)
    local st=state();local pd=st.professions[professionID]
    if not pd then return{}end
    filter=type(filter)=="table"and filter or{}
    local mode=(filter.mode=="online"or filter.mode=="mine"or filter.mode=="guild")and filter.mode or"all"
    local query=lower(filter.query);local crafter=type(filter.crafter)=="string"and filter.crafter or nil
    local withCatalog=mode=="all"and not crafter and filter.catalog==true
    local id=mode.."|"..(crafter or"").."|"..(withCatalog and"c|"or"")..query
    local hit=pd.filters[id];if hit then return hit end
    local out={}
    for _,r in ipairs(withCatalog and allRows(st,pd)or recipeRows(st,pd))do
        local row=r.row
        if(mode=="all"or mode=="online"and row.online>0 or mode=="mine"and#row.own>0 or mode=="guild"and row.guild>0)and(not crafter or hasCrafter(r,crafter))
            and(query==""or r.lname:find(query,1,true))then out[#out+1]=row end
    end
    pd.nFilters=(pd.nFilters or 0)+1
    if pd.nFilters>MAX_FILTERS then pd.filters={};pd.nFilters=1 end
    pd.filters[id]=out;return out
end

-- Crafting spells of the catalogue (CraftRecipeData) of a profession that no member of the own guild knows according to the guild
-- recipes, with the number of guild members whose lists the answer rests on: {rows={{id,name,min}},members=n}. The recipes of the
-- character that is logged in count as known in the guild (and he counts as a member) when he is in the guild; the other own
-- characters do not count. The names come from the client (display only); a spell without a name gets a numbered placeholder.
function D.Missing(professionID)
    local st=state();local pd=st.professions[professionID]
    if not pd then return{rows={},members=0}end
    if pd.missing then return pd.missing end
    local members=0
    local me=Z.accountCharacterKey;local inGuild=me~=nil and Z.Social~=nil and Z.Social.InGuild()==true
    local meListed=false
    for _,m in ipairs(pd.members)do
        if m.guild==true and m.hasList then members=members+1 end
        if m.key==me then meListed=true end
    end
    local function mine(r)
        if not inGuild then return false end
        for _,o in ipairs(r.ownChars)do if o.key==me then return true end end
        return false
    end
    if inGuild and not meListed then
        for _,r in pairs(pd.recipes)do if mine(r)then members=members+1;break end end
    end
    local rows={}
    local G=Z.CraftGrouping;local text=Z.CraftRecipeData and Z.CraftRecipeData[professionID]
    if members>0 and type(text)=="string"then
        for spell in text:gmatch("(%d+),%d+,%d+,%d+,%d+,%d+,%d+,%d+")do
            local id=tonumber(spell);local r=pd.recipes[id];local known=false
            for _,h in ipairs(r and r.holders or{})do if h.guild==true then known=true;break end end
            if not known and r and mine(r)then known=true end
            if not known then
                local name=A.SpellName(id);if not name then markUnresolved(st)end
                local info=G and G.Info(professionID,id)
                rows[#rows+1]={id=id,name=name or Z.T("Recipe %d",id),min=info and info.min or 0}
            end
        end
        table.sort(rows,function(a,b)
            if a.min~=b.min then return a.min<b.min end
            local x,y=lower(a.name),lower(b.name);if x~=y then return x<y end
            return a.id<b.id
        end)
    end
    pd.missing={rows=rows,members=members}
    return pd.missing
end

function D.Crafters(professionID,recipeID)
    local st=state();local pd=st.professions[professionID];local r=pd and pd.recipes[recipeID]
    if not r then return{}end
    if pd.crafterLists[recipeID]then return pd.crafterLists[recipeID]end
    named(st,r)
    local out={}
    for _,h in ipairs(r.holders)do
        local c=h.char;local contact=contactOf(st,c);local entry=h.entry
        out[#out+1]={key=c.key,name=c.name,classFile=c.classFile,own=false,guild=h.guild==true,online=c.online,lastSeen=c.lastSeen,via=c.via,
            playerOnlineKey=contact.playerOnlineKey,whisperTarget=contact.whisperTarget,requestPeer=contact.requestPeer,
            canRequest=contact.requestPeer~=nil and r.resolved==true,source=entry and entry.source,scanAt=entry and entry.scanAt,receivedAt=entry and entry.receivedAt}
    end
    for _,o in ipairs(r.ownChars)do
        out[#out+1]={key=o.key,name=o.name,classFile=o.classFile,own=true,online=o.online,lastSeen=o.lastSeen,canRequest=false}
    end
    -- Guild members first, then reachable ones, then by name.
    table.sort(out,function(a,b)
        if(a.guild==true)~=(b.guild==true)then return a.guild==true end
        return byOnlineName(a,b)
    end)
    pd.crafterLists[recipeID]=out;return out
end

function D.Members(professionID)
    local st=state();local pd=st.professions[professionID]
    if not pd then return{}end
    if pd.memberList then return pd.memberList end
    local out={}
    for i,m in ipairs(pd.members)do
        out[i]={key=m.key,name=m.name,classFile=m.classFile,online=m.online,lastSeen=m.lastSeen,rank=m.rank,max=m.max,note=m.note,hasList=m.hasList,recipes=m.recipes}
    end
    pd.memberList=out;return out
end

-- options.catalog=true also finds the catalogue recipes that nobody known can make (row.nobody); without it only recipes someone
-- knows (the crafter request needs a maker). Cached per snapshot and query, the catalogue variant under its own key.
function D.Search(query,options)
    query=lower(query)
    if query==""then return{}end
    local withCatalog=type(options)=="table"and options.catalog==true
    local cacheKey=(withCatalog and"c|"or"")..query
    local st=state();st.searches=st.searches or{}
    if st.searches[cacheKey]then return st.searches[cacheKey]end
    local out={}
    for _,id in ipairs(D.ORDER)do
        for _,row in ipairs(D.Recipes(id,{query=query,catalog=withCatalog or nil}))do
            out[#out+1]=row;if#out>=D.MAX_SEARCH then break end
        end
        if#out>=D.MAX_SEARCH then break end
    end
    -- D.Recipes may have raised the revision (unresolved names); the cache lives in the snapshot that is current now.
    st=state();st.searches=st.searches or{}
    local count=0;for _ in pairs(st.searches)do count=count+1 end
    if count>=MAX_FILTERS then st.searches={}end
    st.searches[cacheKey]=out;return out
end

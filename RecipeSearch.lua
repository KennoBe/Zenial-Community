local Z,L=ZenialCommunity,ZenialCommunity.Logic
-- Answers the recipe search RQ of older versions. The asking side is gone; RR and RB that older versions still send are dropped.
local R={}
Z.RecipeSearch=R
local function receiveQuery(sender,wire)
    local f=Z.Network3.Unpack(wire);if not f or#f~=3 or not L.Text(f[1],32)or not L.Text(f[2],64)or not L.Text(f[3],64)then return false end
    if not Z.db.visible or not Z.db.shareProfessions then return false end
    local key=Z.ResolvePeerKey(sender);local target=key and Z.db.contacts[key]and Z.db.contacts[key].target;if not key or not target then return false end
    if#Z.Network3.jobs>220 then Z.Network3.QueueDirect(target,"RB",Z.Network3.Pack({f[1],10}),20);return true end
    local matches={};local q=string.lower(f[3]);local total=0
    for _,recipe in ipairs(Z.db.recipes or{})do local profession=L.ProfessionName(recipe.profession);local hay=string.lower((recipe.name or"").." "..(recipe.itemName or"").." "..L.ProfessionSearchText(profession));if(f[2]=="ALL_PROFESSIONS"or f[2]==""or profession==L.ProfessionName(f[2]))and hay:find(q,1,true)then total=total+1;if#matches<3 then matches[#matches+1]=recipe end end end
    local materials=L.RecipeMaterialsRequested(f[1])
    local function responseWire()
        local values={f[1],Z.db.recipeRev,total,#matches}
        for _,recipe in ipairs(matches)do values[#values+1]=recipe.id;values[#values+1]=recipe.itemID or 0;values[#values+1]=recipe.name;values[#values+1]=recipe.itemName or"";values[#values+1]=recipe.profession or"";if materials then values[#values+1]=recipe.materials or""end end
        return Z.Network3.Pack(values)
    end
    local response=responseWire();while#response>768 and#matches>0 do table.remove(matches);response=responseWire()end
    Z.Network3.QueueDirect(target,"RR",response,30);return true
end
function R.Receive(sender,kind,wire)if kind=="RQ"then return receiveQuery(sender,wire)end;return false end
return R

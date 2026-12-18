-- Where the access quests of the raid access page (GuildAttune.lua) are picked up: quest giver, area and coordinates.
-- Own table of single facts, written by hand from public pages (Wowhead Classic: quest=<id> for the quest giver, npc=<id> and
-- de/npc=<id> for names and map position, item=<id> for quest items; checked 2026-12-18). Nothing is copied from addon data
-- (ZENIAL Community is proprietary).
--   [questID] = {npc=ID, en="...", de="...", map=uiMapID, x=percent, y=percent}
--   map = uiMapID of Classic; the area name is read from the game (C_Map.GetMapInfo), the names of the quest giver are facts
--   in both languages and are chosen by the game language, nothing is parsed.
--   No x/y: the quest giver walks around (Rexxar) or the map has no position for him; shown without a waypoint.
--   inst = activity of the group finder (Z.Locale.Activity) for a quest giver inside a dungeon, no map position known.
--   item = the quest starts from an item ({en,de}); the place of the item is optional.
--   Quests without an entry have no second line. Only the first quest of a step is listed (the others start at the same place).
local Z=ZenialCommunity
Z.GuildAttuneStarts={
    [4903]={npc=9077,en="Warlord Goretooth",de="Kriegsherr Goretooth",map=1418,x=3.0,y=47.6}, -- Wowhead Classic quest=4903, npc=9077
    [4941]={npc=9077,en="Warlord Goretooth",de="Kriegsherr Goretooth",map=1418,x=3.0,y=47.6}, -- Wowhead Classic quest=4941, npc=9077
    [4974]={npc=4949,en="Thrall",de="Thrall",map=1454,x=32.0,y=37.8}, -- Wowhead Classic quest=4974, npc=4949
    [6566]={npc=4949,en="Thrall",de="Thrall",map=1454,x=32.0,y=37.8}, -- Wowhead Classic quest=6566, npc=4949
    [6567]={npc=4949,en="Thrall",de="Thrall",map=1454,x=32.0,y=37.8}, -- Wowhead Classic quest=6567, npc=4949
    [6568]={npc=10182,en="Rexxar",de="Rexxar",map=1443}, -- Wowhead Classic quest=6568, npc=10182 (walks around in Desolace, no fixed position)
    [6569]={npc=11872,en="Myranda the Hag",de="Myranda die Vettel",map=1422,x=50.8,y=77.8}, -- Wowhead Classic quest=6569, npc=11872
    [6570]={npc=11872,en="Myranda the Hag",de="Myranda die Vettel",map=1422,x=50.8,y=77.8}, -- Wowhead Classic quest=6570, npc=11872
    [6584]={npc=10321,en="Emberstrife",de="Aschenschwinge",map=1445,x=56.2,y=88.0}, -- Wowhead Classic quest=6584, npc=10321
    [6582]={npc=10321,en="Emberstrife",de="Aschenschwinge",map=1445,x=56.2,y=88.0}, -- Wowhead Classic quest=6582, npc=10321
    [6583]={npc=10321,en="Emberstrife",de="Aschenschwinge",map=1445,x=56.2,y=88.0}, -- Wowhead Classic quest=6583, npc=10321
    [6585]={npc=10321,en="Emberstrife",de="Aschenschwinge",map=1445,x=56.2,y=88.0}, -- Wowhead Classic quest=6585, npc=10321
    [6601]={npc=10321,en="Emberstrife",de="Aschenschwinge",map=1445,x=56.2,y=88.0}, -- Wowhead Classic quest=6601, npc=10321
    [6602]={npc=10182,en="Rexxar",de="Rexxar",map=1443}, -- Wowhead Classic quest=6602, npc=10182 (walks around in Desolace, no fixed position)
    [4182]={npc=9562,en="Helendis Riverhorn",de="Helendis Riverhorn",map=1428,x=85.4,y=68.8}, -- Wowhead Classic quest=4182, npc=9562
    [4183]={npc=9562,en="Helendis Riverhorn",de="Helendis Riverhorn",map=1428,x=85.4,y=68.8}, -- Wowhead Classic quest=4183, npc=9562
    [4184]={npc=344,en="Magistrate Solomon",de="Magistrat Solomon",map=1433,x=29.8,y=44.6}, -- Wowhead Classic quest=4184, npc=344
    [4185]={npc=1748,en="Highlord Bolvar Fordragon",de="Hochlord Bolvar Fordragon",map=1453,x=77.4,y=18.8}, -- Wowhead Classic quest=4185, npc=1748
    [4186]={npc=1748,en="Highlord Bolvar Fordragon",de="Hochlord Bolvar Fordragon",map=1453,x=77.4,y=18.8}, -- Wowhead Classic quest=4186, npc=1748
    [4223]={npc=344,en="Magistrate Solomon",de="Magistrat Solomon",map=1433,x=29.8,y=44.6}, -- Wowhead Classic quest=4223, npc=344
    [4224]={npc=9560,en="Marshal Maxwell",de="Marshal Maxwell",map=1428,x=84.6,y=68.8}, -- Wowhead Classic quest=4224, npc=9560
    [4241]={npc=9560,en="Marshal Maxwell",de="Marshal Maxwell",map=1428,x=84.6,y=68.8}, -- Wowhead Classic quest=4241, npc=9560
    [4242]={npc=9023,en="Marshal Windsor",de="Marshal Windsor",inst="Blackrock Depths"}, -- Wowhead Classic quest=4242, npc=9023 (inside Blackrock Depths, no map position)
    -- 4264 A Crumpled Up Note: starts from the item (Wowhead Classic item=11446, looted from Anvilrage Overseer in Blackrock Depths)
    [4264]={item={en="A Crumpled Up Note",de="Eine zusammengeknüllte Notiz"},inst="Blackrock Depths"},
    [4282]={npc=9023,en="Marshal Windsor",de="Marshal Windsor",inst="Blackrock Depths"}, -- Wowhead Classic quest=4282, npc=9023 (inside Blackrock Depths, no map position)
    [4322]={npc=9023,en="Marshal Windsor",de="Marshal Windsor",inst="Blackrock Depths"}, -- Wowhead Classic quest=4322, npc=9023 (inside Blackrock Depths, no map position)
    [6402]={npc=9560,en="Marshal Maxwell",de="Marshal Maxwell",map=1428,x=84.6,y=68.8}, -- Wowhead Classic quest=6402, npc=9560
    [6403]={npc=12580,en="Reginald Windsor",de="Reginald Windsor",map=1429,x=32.0,y=49.2}, -- Wowhead Classic quest=6403, npc=12580
    [6501]={npc=1748,en="Highlord Bolvar Fordragon",de="Hochlord Bolvar Fordragon",map=1453,x=77.4,y=18.8}, -- Wowhead Classic quest=6501, npc=1748
    [6502]={npc=10929,en="Haleh",de="Haleh",map=1452,x=54.4,y=51.2}, -- Wowhead Classic quest=6502, npc=10929
    [7848]={npc=14387,en="Lothos Riftwaker",de="Lothos Riftwaker"}, -- Wowhead Classic quest=7848, npc=14387 (no map position known)
    -- 7761 Blackhand's Command: starts from the item (Wowhead Classic item=18987, looted from Scarshield Quartermaster in Blackrock Spire)
    [7761]={item={en="Blackhand's Command",de="Blackhands Befehl"}},
    [9121]={npc=16116,en="Archmage Angela Dosantos",de="Erzmagierin Angela Dosantos",map=1423,x=81.4,y=58.2}, -- Wowhead Classic quest=9121, npc=16116
}
return Z.GuildAttuneStarts

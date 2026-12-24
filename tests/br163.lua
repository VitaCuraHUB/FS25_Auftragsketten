-- Offer mix on the real field sizes of the BR-163 map (areas and positions from the map's field
-- polygons). Run: python -I tests\run.py br163
dofileFn("alte_welt.lua")
local AK = Auftragsketten
local fails, passes = 0, 0
local function check(cond, msg)
    if cond then passes = passes + 1 else fails = fails + 1; realPrintFn("  FEHLER: " .. msg) end
end

local list = dofileFn("br163_fields.lua")
math.randomseed(11)
for i, d in ipairs(list) do
    local f = Field.new(d.id, d.x, d.z, d.ha, false)
    -- mixed field states so that every kind can be offered
    local r = i % 4
    if r == 0 then f.state.ripe = true
    elseif r == 1 then f.state.stones = (i % 8 == 1)
    elseif r == 2 then f.state.grass = true
    else f.state.plowed = true end
    g_fieldManager.fields[d.id] = f
end

Mission00.loadMission00Finished()
g_messageCenter:publish(MessageType.SAVEGAME_LOADED)

local stats = {small = {}, medium = {}, large = {}}
local kinds = {"multi", "prep", "season", "bale"}
local perKind = {}
pairs2 = 0
for round = 1, 60 do
    local kind = kinds[(round % 4) + 1]
    local c = AK.generateOffer(kind)
    if c ~= nil then
        local total = c.estSum + AK.calcBonus(c, c.estSum)
        table.insert(stats[c.tier], total)
        perKind[kind] = (perKind[kind] or 0) + 1
        if c.kind ~= "multi" and #AK.getChainFields(c) > 1 then pairs2 = pairs2 + 1 end
        check(c.estSum >= AK.cfg("chainMinSum"), "Mindestsumme")
    end
    -- like in the game: about 5 chain offers at the same time, the oldest one expires
    if #AK.chainOrder > 5 then
        local old = AK.chains[AK.chainOrder[1]]
        for _, st in ipairs(old.steps) do
            local m = AK.findMission(st.type, st.fieldId)
            if m ~= nil then m:delete() end
        end
        AK.removeChain(old.id)
    end
end

local function range(t)
    if #t == 0 then return "-" end
    table.sort(t)
    return string.format("%d Angebote, %d - %d EUR (Mitte %d)", #t, t[1], t[#t], t[math.ceil(#t / 2)])
end
realPrintFn("  Stufe klein:  " .. range(stats.small))
realPrintFn("  Stufe mittel: " .. range(stats.medium))
realPrintFn("  Stufe gross:  " .. range(stats.large))
realPrintFn(string.format("  je Art: Grossauftrag %d, herrichten %d, Saison %d, Gras %d",
    perKind.multi or 0, perKind.prep or 0, perKind.season or 0, perKind.bale or 0))
-- grass chains have 3-4 steps of at least 5,000 (minimum reward): never "small", so fewer of them
for _, k in ipairs(kinds) do check((perKind[k] or 0) >= ((k == "bale") and 3 or 6), "genug Angebote: " .. k) end
realPrintFn("  Ketten mit 2 Feldern nacheinander: " .. pairs2)
check(#stats.small > 0 and #stats.medium > 0 and #stats.large > 0, "alle drei Stufen kommen vor")
local n = #stats.small + #stats.medium + #stats.large
check(n > 0 and #stats.large / n <= 0.25, "grosse Ketten selten")
for _, v in ipairs(stats.large) do check(v <= 110000, "grosse Kette hoechstens ca. 100.000 EUR (" .. v .. ")") end

realPrintFn(string.format("Ergebnis: %d ok, %d Fehler", passes, fails))
return fails

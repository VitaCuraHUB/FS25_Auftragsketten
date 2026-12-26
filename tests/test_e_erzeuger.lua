-- Erzeuger-Ermittlung (ABSupply.lua)
local AK = Auftragsketten
local check, finish = T.suite()
T.addWares({"WOOL", "EGG", "MILK", "HONEY", "STONE", "WOOD", "FURNITURE", "TOMATO", "SEEDS", "STRAW", "MANURE", "BARLEY", "CLOTHES", "CEMENT"})
T.loadSupply()
T.tradeWorld()
T.supplyWorld()
T.fakeBook()
T.startWorld()
local supply = AK.supply

local function producers(farmId)
    local t = {}
    for _, p in ipairs(supply.getProducers(farmId)) do t[p.name] = p end
    return t
end
local function fresh(build)
    T.clearSupply()
    AK.book.sold = {}
    g_fieldManager.fields = {}
    build()
    supply.invalidate()
    return producers(1)
end

local p = fresh(function() T.addStable(1, 0, {"MILK"}, {"WOOL"}) end)
check(next(p) == nil, "Stall ohne Tiere: nichts")
check(supply.canMake(1, "WOOL") and supply.canMake(1, "MILK"), "bauen kann der Stall die Ware trotzdem")

p = fresh(function()
    T.addStable(1, 5, nil, {"WOOL"}, {STRAW = 900, MANURE = 500})
    for _ = 1, 3 do T.addPallet(1, "WOOL", 66) end
    T.addPallet(2, "WOOL", 500)
end)
check(p.WOOL ~= nil and p.WOOL.group == "farm" and p.WOOL.revier == "stall" and p.WOOL.onHand == 198, "drei Wollpaletten: 198 l, fremde zaehlen nicht")
check(p.STRAW == nil and p.MANURE == nil, "Stroh und Mist sind nichts zum Liefern")
check(supply.onHand(1, "WOOL") == 198, "onHand")
check(p.WOOL.index == T.index("WOOL"), "Index der Ware")

p = fresh(function() T.addFactory(1, {{output = "FURNITURE", amount = 200, cycles = 100}, {output = "CLOTHES", active = false},
    {output = "CEMENT", disabled = true, active = false}}, {FURNITURE = 300}) end)
check(p.FURNITURE ~= nil and p.FURNITURE.group == "factory" and p.FURNITURE.perMonth == 20000 and p.FURNITURE.onHand == 300, "laufende Linie mit Menge je Monat")
check(p.CLOTHES == nil and supply.canMake(1, "CLOTHES"), "pausierte Linie: nichts erzeugt, aber moeglich")
check(not supply.canMake(1, "CEMENT"), "abgeschaltetes Rezept kann er nicht")

p = fresh(function() T.addFactory(1, {{output = "FURNITURE", amount = 200}, {output = "CLOTHES", amount = 100}}) end)
check(p.FURNITURE.perMonth == 10000 and p.CLOTHES.perMonth == 5000, "zwei Linien teilen sich den Takt")

p = fresh(function() T.addFactory(1, {{output = "TOMATO", amount = 10}}, nil, "placeables/greenhouse/greenhouseSmall.xml") end)
check(p.TOMATO ~= nil and p.TOMATO.group == "farm", "Gewaechshaus zaehlt als Garten")

p = fresh(function() T.addFactory(2, {{output = "FURNITURE"}}); T.addStable(2, 5, {"MILK"}) end)
check(next(p) == nil and not supply.canMake(1, "FURNITURE"), "fremder Hof zaehlt nicht")

p = fresh(function() T.beeFarms[1] = true end)
check(p.HONEY ~= nil and p.HONEY.group == "farm" and supply.canMake(1, "HONEY"), "Bienen: Honig")

p = fresh(function()
    T.addSilo(1, {STONE = 3000, WOOD = 500, BARLEY = 4000})
    T.addBale(1, "STRAW", 4000)
    T.addOwnField(1, 1, 2, {sown = true})
end)
check(p.STONE.group == "stone" and p.STONE.revier == "wald" and p.WOOD.group == "wood", "Steine und Holz")
check(p.STRAW ~= nil and p.STRAW.group == "field" and p.STRAW.onHand == 4000, "Ballen zaehlen")
check(p.WHEAT ~= nil and p.WHEAT.group == "field" and p.WHEAT.revier == "acker", "eigenes Feld mit Frucht")
check(p.BARLEY == nil and supply.onHand(1, "BARLEY") == 4000, "Getreide nur im Silo: Bestand, kein Erzeuger")

p = fresh(function() T.addPallet(1, "SEEDS", 2000); T.addPallet(1, "EGG", 100) end)
check(p.SEEDS == nil and p.EGG ~= nil and p.EGG.group == "farm", "Saatgut ist keine Ware, Eier auf der Palette schon")

p = fresh(function() T.addPallet(1, "FURNITURE", 500) end)
check(p.FURNITURE == nil and supply.onHand(1, "FURNITURE") == 500, "zugekaufte Fabrikware: Bestand, kein Erzeugnis")
p = fresh(function() T.addFactory(1, {{output = "FURNITURE", active = false}}); T.addPallet(1, "FURNITURE", 500) end)
check(p.FURNITURE ~= nil and p.FURNITURE.group == "factory" and p.FURNITURE.perMonth == 0, "Fabrik steht, Ware liegt noch da")

-- Familien
fresh(function() T.addStable(1, 5, {"MILK"}, {"EGG"}); T.addSilo(1, {STONE = 3000}) end)
local f = supply.families(1)
check(f.milch and f.eierhonig and f.stein and not f.wolle, "Familien aus Stall und Lager")

-- eine Quelle faellt aus, die anderen zaehlen trotzdem
p = fresh(function()
    table.insert(T.placed, {getOwnerFarmId = function() error("kaputt") end})
    table.insert(T.vehicles, {spec_fillUnit = {fillUnits = {{}}}, getOwnerFarmId = function() return 1 end, getFillUnitFillType = function() error("kaputt") end})
    g_currentMission.beehiveSystem.getFarmHasBeehive = function() error("kaputt") end
    T.addStable(1, 5, {"MILK"})
end)
check(p.MILK ~= nil, "Fehler in einer Quelle bricht die anderen nicht ab")
g_currentMission.beehiveSystem.getFarmHasBeehive = function(_, farmId) return T.beeFarms[farmId] == true end

-- hoechstens einmal je Spielstunde und Hof
local calls = 0
T.clearSupply()
T.addStable(1, 5, {"MILK"}).getNumOfAnimals = function() calls = calls + 1 return 5 end
supply.getProducers(1); supply.getProducers(1); supply.onHand(1, "MILK"); supply.families(1)
check(calls == 1, "einmal gerechnet, nicht " .. calls)
T.hour()
supply.getProducers(1)
check(calls == 2, "neue Stunde: neu gerechnet")

-- Hof 0 und Mitspieler
check(#supply.getProducers(0) == 0, "Zuschauer: nichts")
local server = g_server
g_server = nil
supply.invalidate()
check(#supply.getProducers(1) == 0, "Mitspieler rechnet nicht")
g_server = server
T.log = {}

return finish()

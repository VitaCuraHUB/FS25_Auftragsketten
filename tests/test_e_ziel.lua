-- Maschinen fuer Vorhaben anderer Mods (ABGoal.lua): Auswahl Feld/Stall/beides, Lieferung mit Neustart, Verkaufsgrenze,
-- die Karten fremder Anbieter unter "Besonderes" samt Netz, und die Kopplung mit dem Fund
local AK, sim = Auftragsketten, T.sim
local F, G, S = AK.fund, AK.goal, AK.special
local check, finish = T.suite()

---------------------------------------------------------------------------------------------------
-- Welt
---------------------------------------------------------------------------------------------------
MoneyType.OTHER = "other"
Vehicle = {calculateSellPrice = function(_, age, ms, price, repair, paint) return price * 0.8 - repair - paint end}
Wearable = {calculateRepairPrice = function(p, d) return p * d * 0.1 end, calculateRepaintPrice = function(p, w) return p * w * 0.05 end}
NetworkUtil.convertToNetworkFilename = function(p) return "NET:" .. p end
NetworkUtil.convertFromNetworkFilename = function(p) return (string.gsub(p, "^NET:", "")) end

local function item(xml, cat, price, brand, specs)
    return {xmlFilename = xml, name = xml, categoryName = cat, categoryNames = {cat}, price = price, brandIndex = brand,
        specs = specs or {}, species = StoreSpecies.VEHICLE, showInStore = true, imageFilename = xml .. ".dds"}
end
local function setShop(list)
    for i = #T.storeItems, 1, -1 do T.storeItems[i] = nil end
    for _, v in ipairs(list) do table.insert(T.storeItems, v) end
    AK.vehiclePool = nil
end

local nextUid = 0
local loadQueue, deferLoad, failXml = {}, false, nil
local VehicleMeta = {__index = {
    getSellPrice = function(self) return self.sell end,
    setOperatingTime = function(self, ms) self.opTime = ms end,
    setDamageAmount = function(self, d) self.damage = d end,
    addWearAmount = function(self, w) self.wearAmount = w end,
    setOwnerFarmId = function(self, f) self.ownerFarmId = f end,
    delete = function(self) table.removeElement(g_currentMission.vehicleSystem.vehicles, self) end
}}
g_currentMission.vehicleSystem = {vehicles = {}, getVehicleByUniqueId = function() return nil end}
function VehicleLoadingData:load(cb, target, args)
    local data = self
    local function run()
        nextUid = nextUid + 1
        local v = setmetatable({configFileName = data.storeItem.xmlFilename, ownerFarmId = data.ownerFarmId,
            sell = data.storeItem.price, propertyState = data.propertyState, uniqueId = "uid" .. nextUid, age = 0}, VehicleMeta)
        T.registerObject(v)
        table.insert(g_currentMission.vehicleSystem.vehicles, v)
        cb(target, {v}, failXml == v.configFileName and VehicleLoadingState.ERROR or VehicleLoadingState.OK, args)
    end
    if deferLoad then table.insert(loadQueue, run) else run() end
end

local bank = {gifts = {}}
FS25_Hofwirtschaft = {HWBank = {geschenk = function(farmId, uid) table.insert(bank.gifts, {farmId, uid}) end}}

-- 60+ Maschinen quer durch alle Faecher, 12 Marken
local function fullShop()
    local list, n = {}, 0
    local function add(cat, price, specs, tag)
        n = n + 1
        table.insert(list, item((tag or cat) .. "_" .. price .. ".xml", cat, price, (n % 12) + 10, specs))
    end
    -- Zugmaschinen und Fahrzeuge
    for _, t in ipairs({{"TRACTORSS", 40000, 100}, {"TRACTORSS", 70000, 120}, {"TRACTORSM", 110000, 180}, {"TRACTORSM", 160000, 220},
        {"TRACTORSL", 260000, 350}, {"TRACTORSL", 330000, 420}, {"TRACTORSL", 380000, 500}, {"TRUCKS", 150000, 450}, {"TRUCKS", 210000, 500}}) do
        add(t[1], t[2], {power = t[3]})
    end
    for _, p in ipairs({25000, 45000, 90000, 150000, 240000, 330000, 420000}) do add("PLOWS", p, {neededPower = 90 + p / 3000}) end
    for _, p in ipairs({30000, 60000, 130000, 260000}) do add("CULTIVATORS", p, {neededPower = 80 + p / 2000}) end
    for _, p in ipairs({80000, 190000, 370000}) do add("SEEDERS", p, {neededPower = 130}) end
    for _, p in ipairs({35000, 95000, 180000}) do add("SPRAYERS", p, {neededPower = 60}) end
    for _, p in ipairs({12000, 50000}) do add("FERTILIZERSPREADERS", p, {neededPower = 50}) end
    for _, p in ipairs({20000, 55000, 140000}) do add("MOWERS", p, {neededPower = 60 + p / 1000}) end
    for _, p in ipairs({18000, 40000}) do add("TEDDERS", p, {neededPower = 50}) end
    for _, p in ipairs({45000, 85000, 125000}) do add("BALERSROUND", p, {neededPower = 110}) end
    for _, p in ipairs({60000, 120000, 200000, 300000}) do add("LOADERWAGONS", p, {neededPower = 130}) end
    for _, p in ipairs({70000, 130000}) do add("FORAGEMIXERS", p, {neededPower = 100}) end
    for _, p in ipairs({110000, 170000, 240000}) do add("TELELOADERVEHICLES", p, {power = 150}) end
    for _, p in ipairs({5000, 14000}) do add("TELELOADERTOOLS", p) end
    for _, p in ipairs({150000, 310000}) do add("WHEELLOADERVEHICLES", p, {power = 200}) end
    for _, p in ipairs({25000, 40000}) do add("FORKLIFTS", p, {power = 60}) end
    for _, p in ipairs({18000, 35000, 70000, 125000, 200000}) do add("TRAILERS", p, {neededPower = 60 + p / 1500}) end
    for _, p in ipairs({90000, 150000}) do add("TRAILERSSEMI", p) end
    for _, p in ipairs({30000, 55000}) do add("CARS", p, {power = 150}) end
    for _, p in ipairs({200000, 420000, 550000}) do add("HARVESTERS", p, {power = 400}) end
    for _, p in ipairs({30000, 60000, 90000}) do add("CUTTERS", p) end
    for _, p in ipairs({60000, 90000}) do add("WOODTRANSPORT", p) end
    -- kleine Stuecke, damit der Fund seine unteren Stufen hat
    add("MOWERS", 6000)
    add("TRAILERS", 7000)
    return list
end

local function setGroups(list)
    local vehicles = {}
    for _, v in ipairs(list) do
        local c = v.categoryNames[1]
        if c == "HARVESTERS" or c == "CUTTERS" then table.insert(vehicles, {filename = v.xmlFilename}) end
    end
    g_missionManager.missionVehicles = {harvestMission = {small = {{vehicles = vehicles}}}}
end

local function world(shop, keepShop)
    sim.begin(5, {}, function() end, {1})
    if not keepShop then
        local list = shop or fullShop()
        setShop(list)
        setGroups(list)
    end
    g_currentMission.vehicleSystem.vehicles = {}
    F.clear()
    G.clear()
    T.money, bank.gifts, loadQueue, deferLoad, failXml = {}, {}, {}, false, nil
    T.spawnBlocked = false
end
local function finishLoads() local q = loadQueue loadQueue = {} for _, run in ipairs(q) do run() end end
local function second() AK.callModules("onSecond") end

local FAECHER = {feld = {"tractor", "soil"}, tiere = {"grass", "yard"}, beide = {"transport", "tractor"}}
local function ask(n, extra, farmId)
    local w = {n = n, nr = 3, zustand = "gebraucht", gespann = true, faecher = FAECHER, meiden = {}}
    for k, v in pairs(extra or {}) do w[k] = v end
    return g_currentMission.hofMaschine.kandidaten(farmId or 1, w)
end
local function serialize(v)
    if type(v) ~= "table" then return tostring(v) end
    local keys = {}
    for k in pairs(v) do table.insert(keys, k) end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    local parts = {}
    for _, k in ipairs(keys) do table.insert(parts, tostring(k) .. "=" .. serialize(v[k])) end
    return "{" .. table.concat(parts, ",") .. "}"
end
local function byXml(xml) return g_storeManager:getItemByXMLFilename(xml) end
local function catOf(xml) return byXml(xml).categoryNames[1] end
local function sideOf(list, side) for _, e in ipairs(list) do if e.seite == side then return e end end return nil end

---------------------------------------------------------------------------------------------------
-- Schnittstellen sind da
---------------------------------------------------------------------------------------------------
world()
do
    local m = g_currentMission.hofMaschine
    check(m ~= nil and m.api == 1 and type(m.kandidaten) == "function" and type(m.liefern) == "function"
        and type(m.letzterGrosserFund) == "function" and type(g_currentMission.hofBesonderes) == "function", "hofMaschine und hofBesonderes")
    check(#fullShop() >= 60, "Shop mit mindestens 60 Maschinen: " .. #fullShop())
    check(F.fits ~= nil and F.owned ~= nil and F.applyCondition ~= nil and F.uniqueIdOf ~= nil and F.addMark ~= nil
        and F.FACH_BY_NAME.soil.set.PLOWS == true, "Oeffnungen im Fund")
end

---------------------------------------------------------------------------------------------------
-- Auswahl fuer drei Preisrahmen
---------------------------------------------------------------------------------------------------
for _, n in ipairs({150000, 300000, 450000}) do
    world()
    local money = #T.money
    local list = ask(n)
    check(#list == 3, n .. ": drei Eintraege, sind " .. #list)
    local brands, files = {}, {}
    for i, e in ipairs(list) do
        check(e.seite == ({"feld", "tiere", "beide"})[i], n .. ": Reihenfolge der Seiten")
        check(e.neu >= 0.85 * n - 1 and e.neu <= 1.15 * n + 1, n .. " " .. e.seite .. ": Neupreis im Rahmen " .. e.neu)
        local sum, names = 0, {}
        for j, file in ipairs(e.files) do
            check(byXml(file) ~= nil and not files[file], "Datei im Shop, nicht doppelt")
            files[file] = true
            sum = sum + byXml(file).price
            names[j] = AK.getVehicleName(byXml(file))
        end
        check(sum == e.neu and e.name == table.concat(names, " + ") and e.wert > 0 and e.wert < e.neu, "Neupreis, Name, Wert")
        local brand = byXml(e.files[1]).brandIndex
        check(not brands[brand], n .. ": verschiedene Marken")
        brands[brand] = true
        check(e.age >= 48 and e.age <= 96 and e.hours >= math.floor(14 * e.age / 12) and e.hours <= math.ceil(36 * e.age / 12) + 1 and e.wert >= 0.2 * e.neu and e.wert <= 0.9 * e.neu
            and e.damage >= 0.02 and e.damage <= 0.08 and e.wear >= 0.1 and e.wear <= 0.3, "gebraucht: " .. serialize(e))
        for k, v in pairs(e) do
            check(type(v) == "number" or type(v) == "string" or type(v) == "table", "nur speicherbare Werte: " .. k)
        end
        if #e.files == 2 then
            local a, b = byXml(e.files[1]), byXml(e.files[2])
            local cat = a.categoryNames[1]
            if string.sub(cat, 1, 8) == "TRACTORS" or cat == "TRUCKS" or cat == "TELELOADERVEHICLES" or cat == "WHEELLOADERVEHICLES" then
                local share = a.price / (a.price + b.price)
                check(share >= 0.5 and share <= 0.85, "Anteil der Zugmaschine: " .. share)
                check((b.specs.neededPower or 0) <= a.specs.power, "Zugkraft reicht")
            else
                check(cat == "HARVESTERS" and b.categoryNames[1] == "CUTTERS", "sonst Erntemaschine mit Vorsatz: " .. e.name)
            end
        end
    end
    check(serialize(ask(n)) == serialize(list), n .. ": gleiche Eingabe, gleiches Ergebnis")
    check(next(F.farms) == nil and next(G.pending) == nil and #g_currentMission.vehicleSystem.vehicles == 0 and #T.money == money,
        "Suche hat keine Nebenwirkung")
    check(serialize(ask(n, {nr = 4})) ~= serialize(list), n .. ": andere Nummer, andere Auswahl")
end

do
    world()
    local v = ask(150000, {zustand = "vorfuehr"})
    for _, e in ipairs(v) do
        check(e.age >= 12 and e.age <= 24 and e.hours >= math.floor(5 * e.age / 12) and e.hours <= 12 * e.age / 12 + 1
            and e.damage <= 0.01 and e.wear <= 0.03, "Vorfuehrmaschine: " .. serialize(e))
    end
    for _, e in ipairs(ask(150000, {zustand = "neu"})) do
        check(e.age == 0 and e.hours == 0 and e.damage == 0 and e.wear == 0 and e.wert == e.neu, "neu")
    end
    check(#ask(0) == 0 and #ask(5000000) == 0, "ohne passenden Preis nichts")
end

---------------------------------------------------------------------------------------------------
-- nur ueber ein Gespann auf N
---------------------------------------------------------------------------------------------------
do
    local list = {
        item("tA.xml", "TRACTORSM", 100000, 1, {power = 180}),
        item("tB.xml", "TRACTORSM", 120000, 2, {power = 200}),
        item("m1.xml", "MOWERS", 40000, 3, {neededPower = 90}),
        item("m2.xml", "BALERSROUND", 50000, 4, {neededPower = 110}),
        item("m3.xml", "TEDDERS", 30000, 5, {neededPower = 900}),
        item("p1.xml", "PLOWS", 150000, 6, {neededPower = 10}),
        item("tr.xml", "TRAILERS", 45000, 7)
    }
    world(list)
    g_currentMission.vehicleSystem.vehicles = {{configFileName = "x.xml", ownerFarmId = 1, propertyState = 1}}
    local r = ask(150000)
    local tiere = sideOf(r, "tiere")
    check(tiere ~= nil and #tiere.files == 2, "Stall nur ueber ein Gespann: " .. serialize(r))
    if tiere ~= nil then
        check(string.sub(catOf(tiere.files[1]), 1, 8) == "TRACTORS", "mit Zugmaschine vorne")
        check(tiere.files[2] ~= "m3.xml", "zu wenig Zugkraft wird nie gepaart")
        check(tiere.neu >= 127500 and tiere.neu <= 172500, "Rahmen: " .. tiere.neu)
    end
    check(sideOf(ask(150000, {gespann = false}), "tiere") == nil, "ohne Gespann fehlt die Seite")
    -- ohne eigene Zugmaschine gibt es keinen einzelnen Pflug (wie beim Fund), wohl aber ein Gespann
    local feld = sideOf(r, "feld")
    check(feld ~= nil and #feld.files == 2, "Feld: ohne eigene Kraft nur als Gespann " .. serialize(feld or {}))
    g_currentMission.vehicleSystem.vehicles = {{configFileName = "tA.xml", ownerFarmId = 1, propertyState = 1}}
    feld = sideOf(ask(150000), "feld")
    check(feld ~= nil and feld.files[1] == "p1.xml", "mit eigener Zugmaschine: einzelner Pflug " .. serialize(feld or {}))
end

---------------------------------------------------------------------------------------------------
-- Erntemaschine mit Vorsatz, Rahmen weiten, Filter
---------------------------------------------------------------------------------------------------
do
    local list = {item("combine.xml", "HARVESTERS", 120000, 1, {power = 300}), item("cutSmall.xml", "CUTTERS", 20000, 2),
        item("cutBig.xml", "CUTTERS", 45000, 3)}
    world(list)
    local r = ask(150000, {faecher = {feld = {"harvest"}, tiere = {}, beide = {}}})
    check(#r == 1 and r[1].seite == "feld" and r[1].files[1] == "combine.xml" and r[1].files[2] ~= nil, "Maschine mit Vorsatz: " .. serialize(r))
    check(r[1].neu >= 127500 and r[1].neu <= 172500, "Vorsatz passend gewaehlt: " .. r[1].neu)

    -- Rahmen weiten: 112.000 liegt unter 0.85*150.000, ueber 0.7*150.000
    world({item("w.xml", "PLOWS", 112000, 1)})
    local w = ask(150000, {faecher = {feld = {"soil"}}, gespann = false})
    check(#w == 1 and w[1].neu == 112000, "0.7 bis 1.3 als Notfall")
    world({item("w.xml", "PLOWS", 100000, 1)})
    check(#ask(150000, {faecher = {feld = {"soil"}}, gespann = false}) == 0, "unter 0.7 nie")

    -- Besitz, Marke je Kategorie, Meiden, Rolle, Zugkraft, Wein
    local shop = {item("a.xml", "PLOWS", 150000, 1), item("b.xml", "PLOWS", 150000, 1), item("c.xml", "PLOWS", 150000, 2),
        item("d.xml", "PLOWS", 150000, 3, {neededPower = 500}), item("e.xml", "PLOWS", 150000, 4)}
    local only = {faecher = {feld = {"soil"}}, gespann = false}
    world(shop)
    g_currentMission.vehicleSystem.vehicles = {{configFileName = "a.xml", ownerFarmId = 1, propertyState = 1}}
    local got = ask(150000, {faecher = only.faecher, gespann = false, meiden = {["c.xml"] = true}})
    check(#got == 1 and got[1].files[1] == "e.xml", "eigener Besitz, Marke, Meiden und Zugkraft: " .. serialize(got))
    ServerRulesRoles = {getRoleOfFarm = function() return "x" end, canBuy = function(_, it) return it.xmlFilename ~= "e.xml" end,
        getMode = function() return "block" end}
    check(#ask(150000, {faecher = only.faecher, gespann = false, meiden = {["c.xml"] = true}}) == 0, "Rolle gesperrt")
    ServerRulesRoles = nil
    AK.isVineItem = function(cats) return cats.PLOWS == true end
    check(#ask(150000, only) == 0, "Wein- und Olivengeraete nie (ueber AK.isVineItem)")
    AK.isVineItem = nil
    AK.isUseful = function(_, it) return it.xmlFilename == "c.xml" end
    check(ask(150000, only)[1].files[1] == "c.xml", "AK.isUseful wird gefragt")
    AK.isUseful = function() error("kaputt") end
    check(#ask(150000, only) == 1, "Fehler in der fremden Pruefung sperrt nichts")
    AK.isUseful = nil
end

---------------------------------------------------------------------------------------------------
-- Lieferung
---------------------------------------------------------------------------------------------------
local function machine(list)
    local r = ask(150000, {faecher = {feld = {"harvest"}, tiere = {}, beide = {}}})
    return r[1]
end
local function setOfTwo()
    local list = {item("combine.xml", "HARVESTERS", 120000, 1, {power = 300}), item("cutter.xml", "CUTTERS", 40000, 2)}
    world(list)
    local m = machine()
    assert(m ~= nil and #m.files == 2)
    return m
end
local function liefern(m, o, farmId)
    local results = {}
    local ok, why = g_currentMission.hofMaschine.liefern(farmId or 1, m, o or {deckel = 30001, monate = 24},
        function(x) table.insert(results, x) end)
    return ok, why, results
end
local function vehicles() return g_currentMission.vehicleSystem.vehicles end

do
    local m = setOfTwo()
    local ok, why, results = liefern(m)
    check(ok == true and #results == 1 and results[1] == true, "geliefert, fertig sofort: " .. tostring(why))
    check(#vehicles() == 2, "beide Teile")
    local sum, caps = 0, {}
    for _, v in ipairs(vehicles()) do
        check(v.age == m.age and v.opTime == m.hours * 3600000 and v.damage == m.damage and v.wearAmount == m.wear, "Zustand gesetzt")
        caps[v.configFileName] = v:getSellPrice()
        sum = sum + v:getSellPrice()
    end
    check(sum == 30001, "Deckel auf die Teile verteilt: " .. sum)
    check(caps["combine.xml"] > caps["cutter.xml"] and math.abs(caps["combine.xml"] - 30001 * 120000 / 160000) <= 2,
        "nach Neupreis: " .. caps["combine.xml"])
    check(#F.farm(1).marks == 2 and #bank.gifts == 2, "Marken beim Fund und Bank")
    check(next(G.pending) == nil, "keine offene Lieferung")

    -- nach 24 Monaten ist die Grenze weg
    sim.month(23)
    second()
    check(vehicles()[1]:getSellPrice() < 130000 and #F.farm(1).marks == 2, "nach 23 Monaten noch gedeckelt")
    sim.month(1)
    second()
    check(#F.farm(1).marks == 0, "nach 24 Monaten keine Marke")
    for _, v in ipairs(vehicles()) do
        check(v:getSellPrice() == byXml(v.configFileName).price, "voller Verkaufswert nach 24 Monaten")
    end
end

do
    local m = setOfTwo()
    local ok, why, results = liefern(m, {deckel = 0})
    check(ok and vehicles()[1]:getSellPrice() == 0, "Geschenk ohne Eigenanteil: Deckel 0")

    -- neu: kein Zustand
    m = setOfTwo()
    m.age, m.hours, m.damage, m.wear = 0, 0, 0, 0
    liefern(m)
    check(vehicles()[1].opTime == nil and vehicles()[1].damage == nil, "neue Maschine unveraendert")
end

do
    -- Uebergabe: gewaschen und vollgetankt, die Kennungen gehen mit
    local m = setOfTwo()
    local gefuellt, gewaschen = {}, {}
    local alt = VehicleMeta.__index.setOwnerFarmId
    VehicleMeta.__index.setOwnerFarmId = function(self, f)
        alt(self, f)
        self.spec_motorized = {consumers = {{fillUnitIndex = 1, fillType = 7}, {fillUnitIndex = 2, fillType = 9}}}
    end
    VehicleMeta.__index.getFillUnitCapacity = function(self, i) return i == 1 and 400 or 40 end
    VehicleMeta.__index.addFillUnitFillLevel = function(self, f, i, delta, t) table.insert(gefuellt, {f, i, delta, t}) end
    VehicleMeta.__index.setDirtAmount = function(self, d) gewaschen[self] = d end
    local uids = nil
    local ok = g_currentMission.hofMaschine.liefern(1, m, {deckel = 100}, function(x, u) uids = u end)
    check(ok == true, "geliefert")
    check(#gefuellt == 4 and gefuellt[1][3] == 400 and gefuellt[2][3] == 40, "vollgetankt: " .. #gefuellt)
    for _, v in ipairs(vehicles()) do check(gewaschen[v] == 0, "gewaschen") end
    check(uids ~= nil and #uids == 2 and m.uids == uids, "Kennungen bei fertig und im Eintrag")
    VehicleMeta.__index.setOwnerFarmId = alt
    VehicleMeta.__index.getFillUnitCapacity = nil
    VehicleMeta.__index.addFillUnitFillLevel = nil
    VehicleMeta.__index.setDirtAmount = nil
end

do
    local m = setOfTwo()
    T.spawnBlocked = true
    local ok, why, results = liefern(m)
    check(ok == false and why == "blocked" and #results == 0 and #vehicles() == 0, "kein Platz: blocked, fertig kommt nicht")
    check(next(G.pending) == nil, "nichts offen")
    T.spawnBlocked = false
    ok = liefern(m)
    check(ok and #vehicles() == 2, "danach geht es")

    m = setOfTwo()
    local ok2, why2 = liefern({files = {"weg.xml"}})
    check(ok2 == false and why2 == "missing", "Datei nicht mehr im Shop")
    ServerRulesRoles = {getRoleOfFarm = function() return "x" end, canBuy = function() return false end, getMode = function() return "block" end}
    ok2, why2 = liefern(m)
    check(ok2 == false and why2 == "role", "Rolle")
    ServerRulesRoles = nil
    ok2, why2 = liefern(m, nil, 9)
    check(ok2 == false and why2 == "missing", "kein solcher Hof")

    -- Laden scheitert: nichts bleibt, fertig(false)
    m = setOfTwo()
    failXml = "cutter.xml"
    local ok3, _, res = liefern(m)
    check(ok3 == true and #res == 1 and res[1] == false and #vehicles() == 0 and #F.farm(1).marks == 0 and #bank.gifts == 0,
        "Ladefehler: alles zurueck")

    -- Fehler in der Rueckmeldung haelt nichts auf
    m = setOfTwo()
    local ok4 = g_currentMission.hofMaschine.liefern(1, m, {deckel = 100}, function() error("peng") end)
    check(ok4 == true and #vehicles() == 2 and next(G.pending) == nil, "fertig darf scheitern")
    local noted = false
    for _, line in ipairs(T.log) do noted = noted or string.find(line, "peng") ~= nil end
    check(noted, "Fehler steht im Log")
    T.log = {}
end

do
    -- spaeter fertig, zweiter Aufruf waehrenddessen, Hof geloescht
    local m = setOfTwo()
    deferLoad = true
    local ok, _, results = liefern(m)
    check(ok == true and #results == 0, "Laden laeuft")
    local ok2, why2 = liefern(m)
    check(ok2 == false and why2 == "busy", "nicht zweimal")
    deferLoad = false
    finishLoads()
    check(#results == 1 and results[1] == true and #vehicles() == 2, "dann einmal fertig")

    m = setOfTwo()
    deferLoad = true
    local _, _, res = liefern(m)
    AK.callModules("onFarmDeleted", 1)
    deferLoad = false
    finishLoads()
    check(#res == 1 and res[1] == false and #vehicles() == 0 and next(G.pending) == nil, "Hof geloescht: Maschinen weg")
end

do
    -- Neustart mittendrin
    local function roundtrip()
        local xml = createXMLFile("x", "/sg/zieltest.xml", "r")
        G.save(xml, "auftragsketten.ziel")
        F.save(xml, "auftragsketten.fund")
        saveXMLFile(xml)
        delete(xml)
        G.clear()
        F.clear()
        xml = loadXMLFile("x", "/sg/zieltest.xml")
        G.load(xml, "auftragsketten.ziel")
        F.load(xml, "auftragsketten.fund")
        delete(xml)
    end
    local m = setOfTwo()
    deferLoad = true
    local _, _, results = liefern(m)
    table.remove(loadQueue, 1)()
    check(#vehicles() == 1, "halb geladen")
    roundtrip()
    check(G.pending[1] ~= nil and #G.pending[1].parts == 1 and not G.pending[1].loading, "halbe Lieferung gemerkt")
    loadQueue, deferLoad = {}, false
    second()
    check(#vehicles() == 0 and next(G.pending) == nil, "nach dem Neustart weg")
    local ok = liefern(m)
    check(ok and #vehicles() == 2, "genau ein Satz")

    -- ohne den Takt dazwischen: liefern raeumt selbst
    m = setOfTwo()
    deferLoad = true
    liefern(m)
    table.remove(loadQueue, 1)()
    roundtrip()
    loadQueue, deferLoad = {}, false
    liefern(m)
    check(#vehicles() == 2, "keine drei Teile")

    -- der Knoten haengt am Auftragsbuch
    local found = false
    for _, e in ipairs(AK.saveNodes) do found = found or e.name == "ziel" end
    check(found, "Speicherknoten angemeldet")

    -- Marken ueberleben den Neustart
    m = setOfTwo()
    liefern(m)
    local before = vehicles()[1]:getSellPrice()
    roundtrip()
    second()
    check(#F.farm(1).marks == 2 and vehicles()[1]:getSellPrice() == before, "Grenze nach dem Neustart")
end

---------------------------------------------------------------------------------------------------
-- Kopplung mit dem Fund
---------------------------------------------------------------------------------------------------
do
    world()
    local st = F.farm(1)
    st.nextLegend = 5
    check(F.drawTier(1, 5, 25000, "legend") == "legend", "ohne Programm: grosser Fund")
    g_currentMission.hofJahr = {fundPause = function(farmId) return farmId == 1 end}
    local stufen = {}
    for draw = 5, 200 do
        local tier = F.drawTier(1, draw, 25000, "legend")
        check(tier ~= "legend", "Pause: nie der grosse")
        stufen[tostring(tier)] = true
    end
    check(stufen["nil"] and stufen.useful and stufen.nice and stufen.rare, "Pause: ganz normal gelost")
    check(F.drawTier(1, 5, 24999, "legend") ~= "legend", "kleiner Anlass weiter ohne grossen")
    check(st.nextLegend == 5, "der grosse bleibt faellig")
    g_currentMission.hofJahr = {fundPause = function() error("x") end}
    check(F.drawTier(1, 5, 25000, "legend") == "legend", "Fehler in der fremden Frage: wie ohne")
    g_currentMission.hofJahr = nil

    check(g_currentMission.hofMaschine.letzterGrosserFund(1) == nil and g_currentMission.hofMaschine.letzterGrosserFund(7) == nil,
        "noch nie")
    check(F.farms[7] == nil, "die Frage legt nichts an")
    F.farm(1).born = AK.cal.monthNo() - 30
    local fund = F.pick(1, 1, "legend", 1e6)
    check(fund ~= nil and fund.tier == "legend", "Shop hat einen grossen Fund: " .. tostring(fund and fund.tier))
    check(g_currentMission.hofMaschine.letzterGrosserFund(1) == 0, "gerade eben")
    sim.month(3)
    check(g_currentMission.hofMaschine.letzterGrosserFund(1) == 3, "drei Monate")
    local xml = createXMLFile("x", "/sg/f.xml", "r")
    F.save(xml, "a.fund")
    saveXMLFile(xml)
    delete(xml)
    F.clear()
    xml = loadXMLFile("x", "/sg/f.xml")
    F.load(xml, "a.fund")
    delete(xml)
    check(F.monthsSinceLegend(1) == 3, "bleibt nach dem Neustart")
end

---------------------------------------------------------------------------------------------------
-- Karten fremder Mods, Texte, Netz
---------------------------------------------------------------------------------------------------
local function texts()
    g_currentMission.hofText = {hw = function(key, ...)
        local t = {hw_jp_title = "Das Vorhaben", hw_jp_line = "Noch %s von %s", hw_jp_btn = "Das machen wir",
            hw_jp_sure = "Wirklich %s?", hw_jp_ok = "Abgemacht", hw_jp_named = "Namen geben"}
        return t[key] ~= nil and string.format(t[key], ...) or key
    end}
end

do
    world()
    texts()
    check(S.text("!hw_jp_title") == "Das Vorhaben" and AK.argText("!hw_jp_title") == "Das Vorhaben", "! ueber hofText")
    check(S.text("!hw_jp_line|#2|#4") == "Noch 2 von 4", "Werte wie bei @ uebersetzt: " .. S.text("!hw_jp_line|#2|#4"))
    check(AK.argText("!hw_jp_line|$500|x") == "Noch " .. AK.formatMoney(500) .. " von x", "argText")
    check(S.text("!xy_unbekannt|1") == "xy_unbekannt" and S.text("!") == "!", "ohne Funktion bleibt der Schluessel")
    -- ein Name, der nur zufaellig mit "!" beginnt (Herde, Spieler), ist kein Schluessel und bleibt ganz
    check(S.text("!Rudi") == "!Rudi" and AK.argText("!Rudi") == "!Rudi", "Name mit ! bleibt: " .. S.text("!Rudi"))
    g_currentMission.hofText = {hw = function() error("x") end}
    check(S.text("!hw_jp_title") == "hw_jp_title", "Fehler: Schluessel")
    g_currentMission.hofText = nil
    check(S.text("!hw_jp_title") == "hw_jp_title" and S.text("@ak_hm_ok") == AK.text("ak_hm_ok"), "ohne hofText")
end

local actions = {}
local cards = {}
local function jahrProvider(list)
    return {rang = 2, entries = function() return list end, action = function(farmId, key, id)
        table.insert(actions, {farmId, key, id})
        return true, "!hw_jp_ok"
    end}
end

do
    world()
    texts()
    -- alte Anbieter: Fund liefert fertige Texte und Bildpfade wie vorher
    local st = F.farm(1)
    st.fund = F.pick(1, 1, "useful", 1e6)
    st.fund.from = ""
    local fundBefore = F.entries(1)[1]
    cards = {{key = "v", revier = "zusammen", title = "!hw_jp_title", lines = {"!hw_jp_line|#1|#2"},
        image = "xml:PLOWS_90000.xml",
        buttons = {{id = "do", text = "!hw_jp_btn", confirm = "!hw_jp_sure|@ak_hm_ok"},
        }}, {key = "q", title = "!hw_jp_title", lines = {}, leise = true, buttons = {{id = "pay", text = "!hw_jp_btn"}}},
        {key = "n", title = "!hw_jp_title", lines = {}, buttons = {{id = "name:x", text = "!hw_jp_named"}}}}
    check(g_currentMission.hofBesonderes("jahr", jahrProvider(cards)) == true, "angemeldet")
    check(g_currentMission.hofBesonderes("a:b", jahrProvider({})) == false and g_currentMission.hofBesonderes("x", {}) == false,
        "Unsinn abgelehnt")
    T.log = {}
    local count = #S.order
    g_currentMission.hofBesonderes("jahr", jahrProvider(cards))
    check(#S.order == count, "nochmal anmelden ersetzt")
    check(g_server ~= nil and AK.special.providers.jahr.rang == 2, "Rang")

    local book = AK.getBookEntries("offers", 1)
    local byKey = {}
    for i, e in ipairs(book) do byKey[e.key] = {e = e, i = i} end
    local v = byKey["s:jahr:v"]
    check(v ~= nil, "Karte in Besonderes")
    if v ~= nil then
        check(v.e.image == "PLOWS_90000.xml.dds", "Bild aus dem Shop: " .. tostring(v.e.image))
        check(string.find(v.e.title, "Das Vorhaben", 1, true) ~= nil and v.e.rows[1].c1 == "Noch 1 von 2", "Texte")
        local opt = v.e.actions[1].options[1]
        check(opt.text == "Das machen wir" and opt.confirm == "Wirklich " .. AK.text("ak_hm_ok") .. "?", "Rueckfrage uebersetzt: " .. tostring(opt.confirm))
        local fund = byKey["s:fund:fund"]
        check(fund ~= nil and v.i < fund.i, "das Vorhaben steht zuerst, dann der Fund")
        check(fund.e.image == fundBefore.image and fund.e.title ~= nil, "Fund wie vorher")
        for _, o in ipairs(fund.e.actions[1].options) do
            if o.id == "cashOut" then check(o.confirm == AK.text("ak_hm_fund_confirm", AK.formatMoney(st.fund.cash)), "Fund-Rueckfrage unveraendert") end
        end
    end
    check(S.image("xml:weg.xml") == nil and S.image("") == nil and S.image("x.dds") == "x.dds", "Bild")
    local vorherBild = g_currentMission.hofBild
    g_currentMission.hofBild = {hw = function(name) return "mods/hw/" .. name .. ".dds" end, kaputt = function() error("weg") end}
    check(S.image("bild:hw:leute_werkstatt") == "mods/hw/leute_werkstatt.dds", "Bild der anbietenden Mod")
    check(S.image("bild:kaputt:a") == nil and S.image("bild:fehlt:a") == nil, "Bild: kaputter oder fehlender Anbieter")
    g_currentMission.hofBild = vorherBild

    -- Heute: leise nicht, laute schon
    local heute = AK.getHeute(1)
    local keys = {}
    for _, row in ipairs(heute or {}) do keys[row.key] = row end
    check(keys["hof:ak:s:jahr:v"] ~= nil and keys["hof:ak:s:jahr:q"] == nil, "leise Karte steht nicht auf Heute")
    check(keys["hof:ak:s:jahr:v"] ~= nil and string.find(keys["hof:ak:s:jahr:v"].text, "Das Vorhaben", 1, true) ~= nil, "Titel uebersetzt")

    -- Rang: unbekannte Anbieter ohne Rang hinter dem Vorhaben
    g_currentMission.hofBesonderes("zzz", {entries = function() return {{key = "a", title = "Z", lines = {}, revier = "zusammen",
        buttons = {{id = "a", text = "A"}}}} end, action = function() return true end})
    g_currentMission.hofBesonderes("spaet", {rang = 9, entries = function() return {{key = "a", title = "S", lines = {},
        revier = "zusammen", buttons = {{id = "a", text = "A"}}}} end, action = function() return true end})
    local order = {}
    AK.specialShowAll = true
    for i, e in ipairs(AK.getBookEntries("offers", 1)) do order[e.key] = i end
    AK.specialShowAll = false
    check(order["s:jahr:v"] < order["s:zzz:a"] and order["s:zzz:a"] < order["s:spaet:a"], "Reihenfolge nach Rang")
    S.providers.zzz.entries = function() return {} end
    S.providers.spaet.entries = function() return {} end

    -- Knopfdruck am Gastgeber: Antwort mit "!"-Text, Namensfrage mit dem Knopftext
    local shown = {}
    local oldResult = AKBookMenu.onResult
    AKBookMenu.onResult = function(ok, text) table.insert(shown, {ok, text}) end
    S.send("s:jahr:v", "do")
    check(shown[#shown][1] == true and shown[#shown][2] == "Abgemacht", "Antwort uebersetzt: " .. tostring(shown[#shown][2]))
    local asked = {}
    TextInputDialog = {show = function(cb, target, default, prompt) table.insert(asked, prompt) cb("Berta", true) end}
    S.send("s:jahr:n", "name:x")
    check(asked[1] == "Namen geben", "Frage aus dem Knopftext: " .. tostring(asked[1]))
    check(actions[#actions][3] == "name:x:Berta", "Name kommt an")
    g_currentMission.hofBesonderes("stall2", {entries = function() return {} end, action = function() return true end})
    S.send("s:stall:q", "name:1")
    check(asked[#asked] == AK.text("ak_hm_name_prompt"), "Herden wie bisher")
    TextInputDialog = nil
    -- Antworttext mit Zahl: uebersetzt wie auf der Karte
    S.providers.jahr.action = function() return true, "!hw_jp_line|#2|#4" end
    S.send("s:jahr:v", "do")
    check(shown[#shown][2] == "Noch 2 von 4", "Zahlen in der Antwort: " .. tostring(shown[#shown][2]))
    AKBookMenu.onResult = oldResult

    -- Netz: neue Felder hin und her, Signatur
    local anna = T.join("Anna", {farmId = 1, rights = true})
    local function broadcasts()
        local n = 0
        for _, p in ipairs(anna.inbox) do n = n + (p.cls == ABSpecialStateEvent and 1 or 0) end
        return n
    end
    S.sync()
    anna.inbox = {}
    S.sync()
    check(broadcasts() == 0, "ohne Aenderung nichts")
    local function changed(what, edit)
        anna.inbox = {}
        edit()
        S.sync()
        check(broadcasts() == 1, what .. ": neuer Stand")
    end
    changed("Revier", function() cards[1].revier = "acker" end)
    changed("Knopftext", function() cards[1].buttons[1].text = "!hw_jp_named" end)
    changed("Rueckfrage", function() cards[1].buttons[1].confirm = "!hw_jp_sure|x" end)
    changed("leise", function() cards[1].leise = true end)
    changed("Bild", function() cards[1].image = "xml:PLOWS_150000.xml" end)
    local entry
    for _, p in ipairs(anna.inbox) do
        if p.cls == ABSpecialStateEvent then
            T.at(anna, function()
                p.cls.emptyNew():readStream(p.stream, anna.toServer)
                assert(p.stream.pos == #p.stream + 1, "Rest im Strom")
                for _, e in ipairs(S.cache[1] or {}) do if e.key == "s:jahr:v" then entry = e end end
            end)
        end
    end
    check(entry ~= nil and entry.leise == true and entry.rang == 2 and entry.revier == "acker"
        and entry.image == "xml:PLOWS_150000.xml" and entry.buttons[1].confirm == "!hw_jp_sure|x"
        and entry.title == "!hw_jp_title", "Netzrundreise: " .. tostring(entry and entry.image))
    for _, p in ipairs(anna.inbox) do
        if p.cls == ABSpecialStateEvent then
            local found = false
            for _, v in ipairs(p.stream) do found = found or v[2] == "xml:NET:PLOWS_150000.xml" end
            check(found, "Bild im Netz in der Schreibweise fuer alle PCs")
        end
    end
    S.cache = {}
    T.leave(anna)
    g_currentMission.hofText = nil
    AK.special.providers.jahr.entries = function() return {} end
    AK.special.providers.stall2.entries = function() return {} end
end

return finish()

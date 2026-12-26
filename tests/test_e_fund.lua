-- Der Fund: Anteile und Termin, fester Zufall, Auswahl, Anlaesse, Abholen/Abloesen, Verkaufsgrenze, Spielstand, Netz
local AK, sim = Auftragsketten, T.sim
if AK.fund == nil or AK.fund.pick == nil then
    dofileFn("../scripts/ABFund.lua")      -- noch nicht in modDesc.xml
end
local F = AK.fund
local check, finish = T.suite()

---------------------------------------------------------------------------------------------------
-- Welt: eigener Shop mit je Fach Maschinen, Spielfunktionen fuer Gebrauchtwert und Laden
---------------------------------------------------------------------------------------------------
MoneyType.OTHER = "other"
Vehicle = {calculateSellPrice = function(_, age, ms, price, repair, paint) return price * 0.8 - repair - paint end}
Wearable = {calculateRepairPrice = function(p, d) return p * d * 0.1 end, calculateRepaintPrice = function(p, w) return p * w * 0.05 end}

local function item(xml, cat, price, brand, specs)
    return {xmlFilename = xml, name = xml, categoryName = cat, categoryNames = {cat}, price = price, brandIndex = brand, specs = specs,
        species = StoreSpecies.VEHICLE, showInStore = true, imageFilename = xml .. ".dds"}
end
local function setShop(list)
    for i = #T.storeItems, 1, -1 do T.storeItems[i] = nil end
    for _, v in ipairs(list) do table.insert(T.storeItems, v) end
    AK.vehiclePool = nil
end
local brands = 10
local function brand() brands = brands + 1 return brands end
---je Fach eine Maschine je Preisklasse (Neupreis; der Gebrauchtwert ist rund 70 %)
local function fullShop()
    local list = {}
    for _, cat in ipairs({"PLOWS", "SPRAYERS", "AUGERWAGONS", "MOWERS", "FORKLIFTS", "TRAILERS", "TRACTORSM", "WOODTRANSPORT"}) do
        for _, price in ipairs({6000, 22000, 60000, 220000}) do
            table.insert(list, item(cat .. price .. ".xml", cat, price, brand()))
        end
    end
    return list
end

local nextUid = 0
local loadQueue, deferLoad, failXml = {}, false, nil
local deleted = {}
local VehicleMeta = {__index = {
    getSellPrice = function(self) return self.sell end,
    setOperatingTime = function(self, ms) self.opTime = ms end,
    setDamageAmount = function(self, d) self.damage = d end,
    addWearAmount = function(self, w) self.wearAmount = w end,
    setOwnerFarmId = function(self, f) self.ownerFarmId = f end,
    delete = function(self) table.removeElement(g_currentMission.vehicleSystem.vehicles, self); table.insert(deleted, self) end
}}
g_currentMission.vehicleSystem = {vehicles = {}, getVehicleByUniqueId = function() return nil end}
function VehicleLoadingData:load(cb, target, args)
    local data = self
    local function run()
        nextUid = nextUid + 1
        local v = setmetatable({configFileName = data.storeItem.xmlFilename, ownerFarmId = data.ownerFarmId, sell = data.storeItem.price,
            propertyState = data.propertyState, uniqueId = "uid" .. nextUid, age = 0}, VehicleMeta)
        T.registerObject(v)
        table.insert(g_currentMission.vehicleSystem.vehicles, v)
        cb(target, {v}, failXml == v.configFileName and VehicleLoadingState.ERROR or VehicleLoadingState.OK, args)
    end
    if deferLoad then table.insert(loadQueue, run) else run() end
end
local function finishLoads() local q = loadQueue loadQueue = {} for _, run in ipairs(q) do run() end end

local bank = {gifts = {}, pays = {}}
FS25_Hofwirtschaft = {HWBank = {geschenk = function(farmId, uid) table.insert(bank.gifts, {farmId, uid}) end,
    sachEinnahme = function(farmId, money) table.insert(bank.pays, {farmId, money}) end}}

local function world(shop)
    sim.begin(5, {}, function() end, {1})
    setShop(shop or fullShop())
    g_currentMission.vehicleSystem.vehicles = {}
    g_missionManager.missionVehicles = {}
    F.clear()
    T.money, bank.gifts, bank.pays, deleted, loadQueue, deferLoad, failXml = {}, {}, {}, {}, {}, false, nil
end
local function money(farmId, moneyType)
    local sum = 0
    for _, m in ipairs(T.money) do if m.farmId == farmId and m.type == moneyType then sum = sum + m.amount end end
    return sum
end
local function ready(farmId) local st = F.farm(farmId); st.ready = true; return st end
local function second() AK.callModules("onSecond") end
local nextId = 900
local function contract(c)
    nextId = nextId + 1
    c.id, c.state = c.id or nextId, "done"
    c.kind, c.farmId = c.kind or "season", c.farmId or 1
    c.customerName = c.customerName or "Bauer Otto"
    c.group, c.bonus = c.group or "", c.bonus or 0
    c.steps, c.parties, c.bonusPercent, c.customer = {{pay = c.pay or 20000, optional = false, state = "paid", farmId = 1, leaseCost = 0}}, {}, 0, "npc:X"
    return c
end

---------------------------------------------------------------------------------------------------
-- Anteile und Termin
---------------------------------------------------------------------------------------------------
world()
do
    local count, n = {}, 0
    for farmId = 1, 4 do
        for draw = 1, 2500 do
            local tier = F.drawTier(farmId, draw, 1e6, "rare") or "nothing"
            count[tier], n = (count[tier] or 0) + 1, n + 1
        end
    end
    for tier, share in pairs({nothing = 53, useful = 30, nice = 12, rare = 5}) do
        local got = 100 * (count[tier] or 0) / n
        check(math.abs(got - share) <= 2, string.format("Anteil %s: %.1f statt %d", tier, got, share))
    end
    check(count.legend == nil, "ohne legend-Anlass kein grosser Fund")

    for farmId = 1, 6 do
        local st = F.farm(farmId)
        local last, seen = 0, 0
        for draw = 1, 3000 do
            if F.drawTier(farmId, draw, 1e6, "legend") == "legend" then
                local gap = draw - last
                check(gap >= 20 and gap <= 40, "Abstand 20 bis 40: " .. gap)
                last, seen = draw, seen + 1
                st.nextLegend = F.nextLegendAfter(farmId, draw)
            end
        end
        check(seen > 70, "grosse Funde kommen regelmaessig")
    end
    F.clear()
    local st = F.farm(1)
    st.nextLegend = 5
    for draw = 5, 12 do
        check(F.drawTier(1, draw, 24999, "legend") ~= "legend", "Anlass unter 25.000: kein grosser Fund")
    end
    check(F.drawTier(1, 13, 25000, "legend") == "legend", "bleibt faellig, bis der Anlass reicht")
    for draw = 1, 2000 do
        local tier = F.drawTier(1, draw, 24999, "rare")
        check(tier ~= "rare", "selten erst ab 25.000")
    end
end

---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
-- Last: bei 1.300 Fahrzeugen werden je Ziehung nur wenige Fahrzeugdateien gelesen
---------------------------------------------------------------------------------------------------
do
    local cats = {"PLOWS", "SPRAYERS", "AUGERWAGONS", "MOWERS", "FORKLIFTS", "TRAILERS", "TRACTORSM", "WOODTRANSPORT"}
    local list = {}
    for i = 1, 1300 do
        local v = item("m" .. i .. ".xml", cats[i % #cats + 1], 2000 + (i * 977) % 500000, 100 + i)
        v.specs = nil
        list[#list + 1] = v
    end
    world(list)
    local loads = 0
    local old = StoreItemUtil.loadSpecsFromXML
    StoreItemUtil.loadSpecsFromXML = function(it) loads = loads + 1; it.specs = {} end
    for _, case in ipairs({{"useful", 1e5}, {"nice", 1e5}, {"rare", 1e5}, {"legend", 1e6}}) do
        F.farm(1).born = AK.cal.monthNo() - 24
        for draw = 1, 5 do
            for _, v in ipairs(list) do v.specs = nil end
            loads = 0
            local f = F.pick(1, draw, case[1], case[2])
            check(f ~= nil and loads <= 60, "Ladevorgaenge " .. case[1] .. ": " .. loads)
        end
    end
    StoreItemUtil.loadSpecsFromXML = old
end

---------
-- Auswahl: Stufe und Fenster, nichts Doppeltes, leeres Fach, Zugkraft, Vorsatz
---------------------------------------------------------------------------------------------------
world()
do
    local fund = F.pick(1, 1, "useful", 10000)
    check(fund ~= nil and fund.tier == "useful" and fund.value >= 2000 and fund.value <= 5000, "nuetzlich: hoechstens halber Anlass")
    check(fund.used and fund.age >= 12 and fund.age <= 96 and fund.hours >= math.floor(5 * fund.age / 12) and fund.damage <= 0.2,
        "gebraucht: Alter, Stunden, Schaden")
    check(fund.cash == math.floor(fund.value * 0.3), "Abloese 30 %")
    F.clear()
    local again = F.pick(1, 1, "useful", 10000)
    check(again.files[1] == fund.files[1] and again.value == fund.value and again.age == fund.age, "fester Zufall: gleiche Maschine")

    -- Acker und Stall wechseln, Beutel ohne Zuruecklegen
    F.clear()
    local sides, seen, last = {}, {}, ""
    local SIDE = {soil = "acker", care = "acker", harvest = "acker", grass = "stall", yard = "stall"}
    for draw = 1, 8 do
        local open = {}
        for _, name in ipairs(F.farm(1).bag) do open[SIDE[name] or ""] = true end
        local f = F.pick(1, draw, "nice", 1e6)
        check(f ~= nil and not seen[f.files[1]], "jede Maschine nur einmal")
        seen[f.files[1]] = true
        if f.side == "acker" or f.side == "stall" then
            if last ~= "" and open[last == "acker" and "stall" or "acker"] then check(last ~= f.side, "Acker und Stall im Wechsel: " .. last .. " " .. f.side) end
            last = f.side
        end
    end
    check(#F.farm(1).bag == 0, "acht Ziehungen, jedes Fach einmal")

    -- nichts, was der Hof schon hat: gleiche Datei oder gleiche Marke in gleicher Kategorie
    world({item("a.xml", "PLOWS", 6000, 1), item("b.xml", "PLOWS", 6000, 1), item("c.xml", "PLOWS", 6000, 2)})
    table.insert(g_currentMission.vehicleSystem.vehicles, {configFileName = "a.xml", ownerFarmId = 1,
        propertyState = VehiclePropertyState.OWNED})
    local f = F.pick(1, 1, "useful", 1e5)
    check(f ~= nil and f.files[1] == "c.xml", "eigene Datei und Marke fallen raus")
    check(F.pick(1, 2, "useful", 1e5) == nil, "was schon Fund war, kommt nie wieder")
    check(#F.candidates(1, "useful", "soil", 1e5, F.condition(1, 1)) == 0, "keine Kandidaten mehr")

    -- leeres Fach und leere Stufe: tiefer bzw. weiter
    world({item("only.xml", "MOWERS", 6000, 3)})
    f = F.pick(1, 1, "rare", 1e6)
    check(f ~= nil and f.tier == "useful" and f.files[1] == "only.xml", "keine seltene Maschine: Stufe tiefer")
    world({item("big.xml", "TRACTORSL", 180000, 3, {power = 300}), item("only.xml", "MOWERS", 6000, 4)})
    F.farm(1).bag = {"grass"}
    f = F.pick(1, 1, "legend", 1e6)
    check(f ~= nil and f.tier == "legend" and f.files[1] == "big.xml", "grosser Fund wird in allen Faechern gesucht")
    check(F.farm(1).nextLegend >= 21, "neuer Termin")

    -- junger Hof: grosser Fund bis 150.000, spaeter bis 300.000; Neupreis bis 600.000
    world({item("l1.xml", "TRACTORSL", 260000, 3, {power = 300}), item("l2.xml", "TRACTORSL", 700000, 4, {power = 600})})
    check(#F.candidates(1, "legend", "tractor", 1e6, F.condition(1, 1)) == 0, "jung: hoechstens 150.000")
    F.farm(1).born = AK.cal.monthNo() - 24
    local list = F.candidates(1, "legend", "tractor", 1e6, F.condition(1, 1))
    check(#list == 1 and list[1].parts[1].item.xmlFilename == "l1.xml", "spaeter bis 300.000, nie ueber 600.000 neu")

    -- Anbaugeraet nur mit starkem Schlepper
    world({item("plow.xml", "PLOWS", 6000, 3, {neededPower = 150}), item("tr.xml", "TRACTORSM", 100, 5, {power = 100})})
    check(F.pick(1, 1, "useful", 1e5) == nil, "Pflug ohne starken Schlepper: nichts")
    table.insert(g_currentMission.vehicleSystem.vehicles, {configFileName = "tr.xml", ownerFarmId = 1})
    check(F.pick(1, 2, "useful", 1e5) == nil, "Schlepper zu schwach")
    T.storeItems[2].specs.power = 160
    f = F.pick(1, 3, "useful", 1e5)
    check(f ~= nil and f.files[1] == "plow.xml", "mit starkem Schlepper passt es")

    -- Vorsatz nur zum eigenen Drescher, Drescher nur als Satz
    world({item("cutter.xml", "CUTTERS", 8000, 3), item("combine.xml", "HARVESTERS", 20000, 4, {power = 300})})
    check(F.pick(1, 1, "nice", 1e5) == nil, "weder Vorsatz ohne Drescher noch Drescher ohne Vorsatz")
    g_missionManager.missionVehicles = {harvestMission = {small = {{vehicles = {{filename = "combine.xml"}, {filename = "cutter.xml"}}}}}}
    f = F.pick(1, 2, "nice", 1e5)
    check(f ~= nil and #f.files == 2 and f.files[1] == "combine.xml" and f.files[2] == "cutter.xml", "Satz aus Drescher und Vorsatz")
    check(f.value == f.values[1] + f.values[2] and string.find(f.name, "+", 1, true) ~= nil, "Satzwert zaehlt als ein Fund")
    world({item("cutter.xml", "CUTTERS", 8000, 3), item("combine.xml", "HARVESTERS", 20000, 4, {power = 300})})
    g_storeManager.getItemsByCombinationData = function(_, c) return {{storeItem = g_storeManager:getItemByXMLFilename(c.xml)}} end
    T.storeItems[2].specs.combinations = {{xml = "cutter.xml"}}
    table.insert(g_currentMission.vehicleSystem.vehicles, {configFileName = "combine.xml", ownerFarmId = 1})
    f = F.pick(1, 3, "useful", 1e5)
    check(f ~= nil and f.files[1] == "cutter.xml" and #f.files == 1, "Vorsatz zum eigenen Drescher")

    -- ohne Gebrauchtwert-Rechnung: Neupreis, kommt neu
    local calc = Vehicle.calculateSellPrice
    Vehicle.calculateSellPrice = nil
    world({item("n.xml", "PLOWS", 4000, 3)})
    f = F.pick(1, 1, "useful", 1e5)
    check(f ~= nil and not f.used and f.value == 4000, "Ersatz: Neupreis")
    Vehicle.calculateSellPrice = calc
end

---------------------------------------------------------------------------------------------------
-- Anlaesse und Guthaben
---------------------------------------------------------------------------------------------------
world()
do
    AK.settings.fundHours = 0.001      -- 3,6 Sekunden
    for _ = 1, 3 do second() end
    check(F.farms[1] ~= nil and not F.farm(1).ready and F.farms[2] == nil, "noch keine Ziehung; nur Hoefe mit Spielern zaehlen")
    for _ = 1, 3 do second() end
    check(F.farm(1).ready, "Ziehung liegt bereit")
    for _ = 1, 20 do second() end
    check(F.farm(1).seconds == 0, "hoechstens eine liegt bereit")
    AK.settings.fundHours = 2.5

    local function used(c, state)
        ready(1)
        local before = F.farm(1).draws
        F.onClosed(c, state or "done")
        second()
        return F.farm(1).draws - before
    end
    check(used(contract({pay = 9999})) == 0, "unter 10.000 verbraucht nichts")
    check(used(contract({shared = true})) == 0, "Gemeinschaftsvertrag nie")
    check(used(contract({vehicle = {xml = "x"}})) == 0, "Fahrzeug-Lohn nie")
    check(used(contract({kind = "toll"})) == 0, "Verarbeitung in der Fabrik nie")
    check(used(contract({}), "cancelled") == 0, "nur erfuellte")
    local c = contract({})
    F.farm(1).fund = nil
    check(used(c) == 1, "grosser Auftrag verbraucht die Ziehung")
    F.farm(1).fund = nil
    check(used(c) == 0, "derselbe Vertrag zaehlt nur einmal")
    local delivery = contract({kind = "delivery"})
    delivery.delivery = {liters = 10000, price = 0.9, premium = 1500}
    check(F.contractValue(delivery) == 10500, "Lieferung: Warenwert und Praemie")
    check(used(delivery) == 1, "Lieferung zaehlt")
    local lost = F.farm(1)
    lost.ready = false
    F.onClosed(contract({}), "done"); second()
    check(F.farm(1).draws == lost.draws, "ohne Guthaben nichts")

    -- offener Fund sperrt, Meldung nur mit Fund
    ready(1).fund = {files = {"x.xml"}, loading = false, value = 1, values = {1}, name = "x", from = "", tier = "useful", side = "acker",
        cash = 0, age = 1, hours = 1, damage = 0, wear = 0, used = false}
    local d0 = F.farm(1).draws
    F.onClosed(contract({}), "done"); second()
    check(F.farm(1).draws == d0 and F.farm(1).ready, "solange ein Fund liegt, keine neue Ziehung")
    F.farm(1).fund = nil

    -- Gruppe und Etappe: Summe zaehlt, Etappe hoechstens selten
    AK.settings.bookFund = false
    ready(1); F.onGroupDone(1, "g1", 50000); second()
    check(F.farm(1).draws == d0, "Schalter aus: keine Ziehung")
    AK.settings.bookFund = true
    F.onStage(1, 50000); F.onGroupDone(1, "g1", 30000); second()
    check(F.farm(1).draws == d0 + 1, "Anlaesse derselben Sekunde: eine Ziehung")
    check(AK.fund.onClosed ~= nil and AK.fund.onGroupDone ~= nil and AK.fund.onStage ~= nil, "Schnittstelle S9")

    local legendSeen = false
    for i = 1, 80 do
        ready(1).fund = nil
        F.farm(1).nextLegend = 1
        F.onStage(1, 1e6); second()
        legendSeen = legendSeen or (F.farm(1).fund ~= nil and F.farm(1).fund.tier == "legend")
    end
    check(not legendSeen, "Etappe: nie ein grosser Fund")

    -- Meldung bei Fund, keine bei nichts
    T.sim.listen()
    local found, nothing = 0, 0
    local notify = AK.notify
    local messages = 0
    AK.notify = function(farmId, key) if key == "ak_hm_notify_fund" then messages = messages + 1 end end
    for i = 1, 60 do
        ready(1).fund = nil
        F.onGroupDone(1, "g", 30000); second()
        if F.farm(1).fund ~= nil then found = found + 1 else nothing = nothing + 1 end
    end
    AK.notify = notify
    check(found > 0 and nothing > 0 and messages == found, "nur bei einem Fund eine Meldung")
    AK.fund.clear()
    -- ein geschlossener Vertrag erreicht den Fund auch ueber die Module
    AK.callModules("onContractClosed", contract({}), "done")
    ready(1); second()
    check(F.farm(1).draws == 1, "Modulruf zaehlt den Vertrag")
end

---------------------------------------------------------------------------------------------------
-- Abholen, Abloesen, Verkaufsgrenze
---------------------------------------------------------------------------------------------------
local function give(shop, tier)
    world(shop)
    local st = F.farm(1)
    st.fund = F.pick(1, 1, tier or "useful", 1e6)
    st.fund.from = "Bauer Otto"
    return st, st.fund
end
do
    local st, fund = give()
    T.spawnBlocked = true
    local ok, err = F.claim(1)
    check(ok == false and err == "ak_hm_fund_err_blocked" and st.fund == fund and not fund.loading, "voller Platz: Fund bleibt liegen")
    T.spawnBlocked = false
    sim.hour(30)
    check(st.fund == fund and money(1, "missions") == 0, "keine Frist, kein Ersatzgeld")

    local age, hours = fund.age, fund.hours
    check(F.claim(1) == true, "abgeholt")
    local v = g_currentMission.vehicleSystem.vehicles[1]
    check(#g_currentMission.vehicleSystem.vehicles == 1 and v.ownerFarmId == 1 and v.propertyState == VehiclePropertyState.OWNED, "gehoert dem Hof")
    check(v.age == age and v.opTime == hours * 3600000 and v.damage == fund.damage and v.wearAmount == fund.wear, "Zustand gesetzt")
    check(st.fund == nil and #bank.gifts == 1 and bank.gifts[1][2] == v.uniqueId, "Bank erfaehrt: Geschenk")
    check(#bank.pays == 0 and money(1, "missions") == 0 and money(1, "other") == 0, "keine Bankmeldung, kein Geld")
    check(v:getSellPrice() == fund.cash, "Verkauf im ersten Jahr hoechstens die Abloese")
    v.sell = 10
    check(v:getSellPrice() == 10, "nie mehr als der normale Wert")
    v.sell = 6000
    check(F.claim(1) == false, "zweiter Klick")
    check(select(2, F.claim(1)) == "akb_err_gone", "weg")
    st.marks[1].till = AK.cal.monthNo()
    second()
    check(#st.marks == 0 and v:getSellPrice() == 6000, "nach zwoelf Monaten normal")

    -- Abloese
    st, fund = give()
    local cash = fund.cash
    check(F.cashOut(1) == true and st.fund == nil and money(1, "other") == cash and money(1, "missions") == 0, "Abloese als OTHER")
    check(#bank.pays == 0 and #bank.gifts == 0, "keine Bankmeldung")
    check(select(2, F.cashOut(1)) == "akb_err_gone", "nur einmal")

    -- Rolle gesperrt, Maschine nicht mehr im Shop
    st, fund = give()
    ServerRulesRoles = {getRoleOfFarm = function() return "x" end, canBuy = function() return false end, getMode = function() return "block" end}
    check(select(2, F.claim(1)) == "ak_hm_fund_err_role" and st.fund == fund, "Rolle gesperrt")
    ServerRulesRoles = nil
    setShop({})
    check(select(2, F.claim(1)) == "ak_hm_fund_err_missing" and st.fund == fund, "nicht mehr im Shop")
    check(F.cashOut(1) == true, "Abloese geht trotzdem")

    -- Hof geloescht, waehrend geladen wird
    st, fund = give()
    deferLoad = true
    F.claim(1)
    AK.callModules("onFarmDeleted", 1)
    finishLoads()
    check(#g_currentMission.vehicleSystem.vehicles == 0 and #deleted == 1 and #bank.gifts == 0, "Fahrzeug eines geloeschten Hofs weg")
    check(F.farms[1] == nil, "Hof weg")

    -- Satz: ganz oder gar nicht
    world({item("cutter.xml", "CUTTERS", 8000, 3), item("combine.xml", "HARVESTERS", 20000, 4, {power = 300})})
    g_missionManager.missionVehicles = {harvestMission = {small = {{vehicles = {{filename = "combine.xml"}, {filename = "cutter.xml"}}}}}}
    st = F.farm(1)
    st.fund = F.pick(1, 1, "nice", 1e5)
    failXml = "cutter.xml"
    check(F.claim(1) == true and #g_currentMission.vehicleSystem.vehicles == 0 and st.fund ~= nil and not st.fund.loading, "ein Teil scheitert: alles zurueck")
    failXml = nil
    check(F.claim(1) == true and #g_currentMission.vehicleSystem.vehicles == 2 and st.fund == nil and #bank.gifts == 2, "Satz geliefert")
    local sum = 0
    for _, v in ipairs(g_currentMission.vehicleSystem.vehicles) do sum = sum + v:getSellPrice() end
    check(sum <= math.floor((st.marks[1].cap + st.marks[2].cap) + 0.5) and #st.marks == 2, "beide gedeckelt")
end

---------------------------------------------------------------------------------------------------
-- Spielstand
---------------------------------------------------------------------------------------------------
local function roundtrip()
    local xml = createXMLFile("x", "/sg/fundtest.xml", "r")
    F.save(xml, "auftragsketten.fund")
    saveXMLFile(xml)
    delete(xml)
    F.clear()
    xml = loadXMLFile("x", "/sg/fundtest.xml")
    F.load(xml, "auftragsketten.fund")
    delete(xml)
end
do
    local st, fund = give()
    st.draws, st.seconds, st.ready, st.lastSide = 7, 321, true, "stall"
    st.brands = {11, 12}
    st.marks = {{uid = "u1", cap = 500, till = 40}}
    local nextLegend, born, bag, file = st.nextLegend, st.born, table.concat(st.bag, " "), fund.files[1]
    roundtrip()
    local s = F.farms[1]
    check(s.draws == 7 and s.seconds == 321 and s.ready and s.lastSide == "stall" and s.nextLegend == nextLegend and s.born == born, "Zustand")
    check(table.concat(s.bag, " ") == bag and s.brands[1] == 11 and s.brands[2] == 12 and s.used[file], "Beutel, Marken, vergebene")
    check(s.marks[1].uid == "u1" and s.marks[1].cap == 500 and s.marks[1].till == 40, "Merker")
    for _, k in ipairs({"name", "from", "tier", "side", "value", "cash", "age", "hours", "used"}) do
        check(s.fund[k] == fund[k], "Fund: " .. k)
    end
    check(s.fund.files[1] == file and s.fund.values[1] == fund.values[1] and not s.fund.loading, "Fund: Dateien")

    -- Neuladen vor der Ziehung: gleiche Stufe und Maschine
    world()
    ready(1)
    roundtrip()
    local function drawOnce()
        ready(1).draws = 3
        F.farm(1).fund = nil
        F.onGroupDone(1, "g", 1e6); second()
        local f = F.farm(1).fund
        return f == nil and "nichts" or f.tier .. f.files[1]
    end
    local xml = createXMLFile("x", "/sg/before.xml", "r")
    ready(1)
    F.save(xml, "auftragsketten.fund")
    saveXMLFile(xml); delete(xml)
    local first = drawOnce()
    xml = loadXMLFile("x", "/sg/before.xml")
    F.load(xml, "auftragsketten.fund")
    delete(xml)
    check(drawOnce() == first, "Neuladen aendert nichts: " .. first)

    -- Speichern mitten im Laden: genau ein Fahrzeug
    st, fund = give()
    deferLoad = true
    check(F.claim(1) == true, "Laden laeuft")
    check(select(2, F.claim(1)) == "akb_err_already", "kein zweites Laden")
    check(select(2, F.cashOut(1)) == "akb_err_already", "keine Abloese waehrend des Ladens")
    roundtrip()
    loadQueue = {}      -- Server weg, der alte Ladevorgang kommt nie an
    check(F.farms[1].fund ~= nil and not F.farms[1].fund.loading, "steht als offen im Spielstand")
    deferLoad = false
    check(F.claim(1) == true and #g_currentMission.vehicleSystem.vehicles == 1, "genau ein Fahrzeug")

    -- Spielstand ohne Knoten (0.12.0): leer
    F.load(createXMLFile("x", "/sg/leer.xml", "r"), "auftragsketten.fund")
    check(next(F.farms) == nil, "alter Stand: nichts")
end

---nur die Ereignisse des Funds lesen (T.receive kennt ihre Namen nicht)
local function deliver(c)
    local inbox = c.inbox
    c.inbox = {}
    T.at(c, function()
        for _, packet in ipairs(inbox) do
            if packet.cls == ABFundEvent then
                packet.cls.emptyNew():readStream(packet.stream, c.toServer)
                assert(packet.stream.pos == #packet.stream + 1, "Rest im Strom")
            end
        end
    end)
end

---------------------------------------------------------------------------------------------------
-- "Besonderes", Mitspieler
---------------------------------------------------------------------------------------------------
do
    local st, fund = give()
    local e = F.entries(1)
    check(#e == 1 and e[1].key == "fund" and #e[1].buttons == 2 and e[1].image == fund.files[1] .. ".dds" and e[1].revier == fund.side, "Eintrag")
    check(#F.entries(2) == 0, "nur der eigene Hof")
    check(F.action(1, "other", "claim") == false and F.action(1, "fund", "x") == false, "unbekannt")
    check(select(2, F.action(2, "fund", "claim")) == "akb_err_gone", "fremder Hof: nichts")

    AK.special = nil
    local got = {}
    AK.special = {register = function(name, provider) got[name] = provider end}
    AK.callModules("onLoaded")
    check(got.fund ~= nil and got.fund.entries == F.entries, "als Anbieter angemeldet (S8)")

    -- Netz
    local anna = T.join("Anna", {farmId = 1, rights = true})
    AK.callModules("onPlayerJoined", anna.toClient, 1)
    local server = F.farms
    F.farms = {}
    deliver(anna)
    local client = F.farms
    check(client[1] ~= nil and client[1].fund.value == fund.value and client[1].fund.cash == fund.cash and client[1].fund.name == fund.name,
        "Mitspieler sieht den Fund")
    local entries = F.entries(1)
    check(#entries == 1 and #entries[1].buttons == 2, "Eintrag beim Mitspieler")
    F.farms = server
    check(F.action(1, "fund", "claim") == true, "Knopf wirkt am Server")
    local v = g_currentMission.vehicleSystem.vehicles[1]
    anna.objects[T.objectIds[v]] = setmetatable({configFileName = v.configFileName, sell = 6000}, VehicleMeta)
    second()
    F.farms = {}
    deliver(anna)
    T.at(anna, function() F.updateMarks() end)
    check(anna.objects[T.objectIds[v]]:getSellPrice() == fund.cash, "Grenze auch beim Mitspieler")
    F.farms = server
    T.leave(anna)
    local nobody = T.join("Ben", {farmId = 2})
    F.clear()
    AK.callModules("onPlayerJoined", nobody.toClient, 2)
    local funds = 0
    for _, packet in ipairs(nobody.inbox) do funds = funds + (packet.cls == ABFundEvent and 1 or 0) end
    check(funds == 0, "ohne Fund nichts zu schicken")
    T.leave(nobody)
end

---------------------------------------------------------------------------------------------------
-- Nachpruefung: Werkzeug ohne Traeger, halber Satz im Spielstand, Fehler beim Laden, Anzeige beim Mitspieler
---------------------------------------------------------------------------------------------------
world({item("fork.xml", "FRONTLOADERTOOLS", 5000, 3), item("semi.xml", "TRAILERSSEMI", 6000, 4), item("bucket.xml", "WHEELLOADERTOOLS", 5000, 5),
    item("lader.xml", "FRONTLOADERS", 900, 6), item("truck.xml", "TRUCKS", 900, 7)})
do
    check(F.pick(1, 1, "useful", 1e5) == nil, "Gabel, Schaufel, Auflieger ohne Traeger: nichts")
    table.insert(g_currentMission.vehicleSystem.vehicles, {configFileName = "lader.xml", ownerFarmId = 1})
    local f = F.pick(1, 2, "useful", 1e5)
    check(f ~= nil and f.files[1] == "fork.xml", "mit Frontlader: die Gabel passt")
    table.insert(g_currentMission.vehicleSystem.vehicles, {configFileName = "truck.xml", ownerFarmId = 1})
    f = F.pick(1, 3, "useful", 1e5)
    check(f ~= nil and f.files[1] == "semi.xml", "mit LKW: der Auflieger passt; die Schaufel nie ohne Radlader")
end

local function setOfTwo()
    world({item("cutter.xml", "CUTTERS", 8000, 3), item("combine.xml", "HARVESTERS", 20000, 4, {power = 300})})
    g_missionManager.missionVehicles = {harvestMission = {small = {{vehicles = {{filename = "combine.xml"}, {filename = "cutter.xml"}}}}}}
    local st = F.farm(1)
    st.fund = F.pick(1, 1, "nice", 1e5)
    deferLoad = true
    F.claim(1)
    return st
end
do
    setOfTwo()
    local first = table.remove(loadQueue, 1)
    first()                     -- das erste Fahrzeug steht schon in der Welt, das zweite noch nicht
    check(#g_currentMission.vehicleSystem.vehicles == 1, "halb geladen")
    roundtrip()
    loadQueue, deferLoad = {}, false
    second()
    check(#g_currentMission.vehicleSystem.vehicles == 0, "nach dem Neustart: die halbe Lieferung ist weg")
    check(F.farms[1].fund ~= nil and F.claim(1) == true and #g_currentMission.vehicleSystem.vehicles == 2, "Satz genau einmal")

    -- Ablosen statt Abholen nach dem Neustart: das halbe Fahrzeug bleibt nicht geschenkt
    setOfTwo()
    table.remove(loadQueue, 1)()
    roundtrip()
    loadQueue, deferLoad = {}, false
    check(F.cashOut(1) == true and #g_currentMission.vehicleSystem.vehicles == 0, "Abloese: kein Fahrzeug dazu")

    -- ein Fehler beim Laden darf den Fund nicht festhalten und nichts verschenken
    local load = VehicleLoadingData.load
    world()
    local st = F.farm(1)
    st.fund = F.pick(1, 1, "useful", 1e5)
    VehicleLoadingData.load = function() error("kaputt") end
    local ok = pcall(F.claim, 1)
    check(ok and st.fund ~= nil and not st.fund.loading, "Fehler beim Laden: Fund bleibt abholbar")
    VehicleLoadingData.load = function(data, cb, target) cb(target, {}, VehicleLoadingState.OK) end
    F.claim(1)
    check(st.fund ~= nil and not st.fund.loading, "ohne Fahrzeug ist nichts geliefert")
    VehicleLoadingData.load = load
    check(F.claim(1) == true and st.fund == nil, "danach geht es")
end

do
    local refreshed = 0
    local menu = AKBookMenu.onDataChanged
    AKBookMenu.onDataChanged = function() refreshed = refreshed + 1 end
    local st = give()
    local anna = T.join("Anna2", {farmId = 1, rights = true})
    F.claim(1)
    local v = g_currentMission.vehicleSystem.vehicles[1]
    second()
    anna.objects[T.objectIds[v]] = setmetatable({configFileName = v.configFileName, sell = 6000}, VehicleMeta)
    local server = F.farms
    F.farms, refreshed = {}, 0
    deliver(anna)
    check(refreshed > 0, "Seite beim Mitspieler neu zeichnen")
    local copy = anna.objects[T.objectIds[v]]
    check(copy:getSellPrice() < 6000, "gedeckelt")
    F.farms = server
    -- Grenze abgelaufen: der Server schickt sie nicht mehr, der Mitspieler muss sie loesen
    anna.inbox = {}
    st.marks[1].till = AK.cal.monthNo()
    second()
    F.farms = {[1] = {marks = {{objectId = T.objectIds[v], cap = 1, till = 999}}}}
    F.farms[1].marks[1].cap = math.floor(6000 * 0.1)
    T.at(anna, function() F.updateMarks() end)
    deliver(anna)
    check(copy:getSellPrice() == 6000, "Mitspieler: abgelaufene Grenze ist weg")
    F.farms = server
    T.leave(anna)
    AKBookMenu.onDataChanged = menu

    -- Werkstatt baut das Fahrzeug neu (neue Netz-Nummer): der Mitspieler bekommt die Grenze wieder
    st = give()
    local ben = T.join("Ben2", {farmId = 1})
    F.claim(1)
    second()
    local old = g_currentMission.vehicleSystem.vehicles[1]
    local rebuilt = setmetatable({configFileName = old.configFileName, ownerFarmId = 1, uniqueId = old.uniqueId, sell = 6000}, VehicleMeta)
    old:delete()
    T.registerObject(rebuilt)
    table.insert(g_currentMission.vehicleSystem.vehicles, rebuilt)
    ben.inbox = {}
    second()
    local sent = 0
    for _, packet in ipairs(ben.inbox) do sent = sent + (packet.cls == ABFundEvent and 1 or 0) end
    check(sent == 1, "neue Netz-Nummer wird nachgeschickt")
    T.leave(ben)
end

-- Name und Absender entstehen auf dem PC, der sie zeigt
do
    world()
    ready(1)
    F.onClosed(contract({group = "order:A1:2:1", customerName = "Serversprache"}), "done")
    F.farm(1).draws = 0
    F.farm(1).fund = F.pick(1, 1, "useful", 1e5)
    local fund = F.farm(1).fund
    fund.from, fund.name = "@ak_hm_who_order_2", "Servername"
    local e = F.entries(1)[1]
    local text = e.title .. " " .. table.concat(e.lines, " ")
    check(string.find(text, AK.text("ak_hm_who_order_2"), 1, true) ~= nil and string.find(text, "Servername", 1, true) == nil, "eigene Sprache: " .. text)
    check(string.find(text, AK.text("ak_hm_fund_pickup"), 1, true) ~= nil, "Hinweis auf den Haendler")
end

return finish()

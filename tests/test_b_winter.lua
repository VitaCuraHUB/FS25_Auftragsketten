-- Winter: Holzlieferung, Lieferung aus dem Lager, ein Angebot mehr von Dezember bis Februar
local AK = Auftragsketten
local check, finish = T.suite()
table.insert(T.fillTypes, {name = "WOOD", title = "Holz"})
table.insert(T.fillTypes, {name = "STRAW", title = "Stroh"})
table.insert(T.fillTypes, {name = "BARLEY", title = "Gerste"})
table.insert(T.fillTypes, {name = "OAT", title = "Hafer"})
T.tradeWorld()
T.fakeBook()
local saw = T.addStation("saw", "Saegewerk", {WOOD = 1.565})
local mill = T.addStation("mill", "Muehle", {WHEAT = 0.337, BARLEY = 0.3, OAT = 0.4, FLOUR = 0.69, STRAW = 0.1})
local WOOD = 7
T.startWorld()
local trade, env = AK.trade, g_currentMission.environment

local function deliveries(farmId, fillType, state)
    local list = {}
    for _, id in ipairs(AK.book.order) do
        local c = AK.getContract(id)
        if c.kind == "delivery" and (farmId == nil or c.forFarmId == farmId) and (fillType == nil or c.delivery.fillType == fillType)
            and (state == nil or c.state == state) then
            table.insert(list, c)
        end
    end
    return list
end
local placeables = {}
g_currentMission.placeableSystem = {placeables = placeables}
local function clear(period)
    -- der Test stellt den Monat von Hand: das Buch merkt den Wechsel spaetestens bei der zweiten vollen Stunde
    env.currentPeriod = period
    T.hour()
    T.hour()
    AK.book.contracts, AK.book.order, AK.book.sold, AK.book.rep, AK.book.history = {}, {}, {}, {}, {}
    AK.book.done = {}   -- 0.13.0: Sperre je Ware und Monat (test_e_kunden)
    T.paid, T.farmNews = {}, {}
    for i = #placeables, 1, -1 do placeables[i] = nil end
end
local function sold(farmId, name, liters)
    AK.book.sold[farmId] = AK.book.sold[farmId] or {}
    AK.book.sold[farmId][name] = {month0 = liters, month1 = 0, month2 = 0}
end
local function ware(farmId, name, forShared)
    for _, w in ipairs(trade.getWares(farmId, forShared)) do
        if w.name == name then return w end
    end
    return nil
end
local function storage(levels)
    local t = {}
    for i, ft in ipairs(T.fillTypes) do if levels[ft.name] ~= nil then t[i] = levels[ft.name] end end
    return {getFillLevels = function() return t end}
end
local function building(farmId, specs)
    local p = {getOwnerFarmId = function() return farmId end}
    for k, v in pairs(specs) do p[k] = v end
    table.insert(placeables, p)
    return p
end
local function silo(farmId, levels, perFarm)
    return building(farmId, {spec_silo = {storages = {storage(levels)}, storagePerFarm = perFarm}})
end

-- Jahreszeit
for period = 1, 12 do
    env.currentPeriod = period
    local w = ware(1, "WOOD")
    if period >= 9 or period <= 2 then
        check(w ~= nil and w.liters == 8000, "Monat " .. period .. ": Holz, auch ohne Vorverkauf")
        check(ware(1, "WOOD", true) == nil, "Winterholz nicht fuer mehrere Hoefe")
    else
        -- 0.13.0: Holz das ganze Jahr, im Sommer die kleinere Menge
        check(w ~= nil and w.liters == 4000, "Monat " .. period .. ": Holz im Sommer")
    end
end
env.currentPeriod = 11
AK.settings.winterWoodLiters = 0
check(ware(1, "WOOD") == nil, "Menge 0: keine Holzlieferung")
AK.settings.winterWoodLiters = 8000
env.currentPeriod = 6
AK.settings.woodLiters = 0
check(ware(1, "WOOD") == nil, "Sommermenge 0: kein Holz im Sommer")
AK.settings.woodLiters = 4000

-- Lager
local function stocked(build, name)
    clear(6)
    build()
    return ware(1, name or "WHEAT")
end
check(stocked(function() silo(1, {WHEAT = 4000}) end) == nil, "4.000 l im Silo: nichts")
for _ = 1, 30 do
    local w = stocked(function() silo(1, {WHEAT = 12500}) end)
    if w == nil or w.stock ~= 12000 or w.liters < 6000 or w.liters > 12000 then check(false, "12.500 l: halb bis alles") end
end
check(stocked(function() silo(1, {WHEAT = 3000}); building(1, {spec_siloExtension = {storage = storage({WHEAT = 3000})}}) end) ~= nil,
    "Silo und Anbau zusammen")
check(stocked(function() building(1, {spec_husbandry = {storage = storage({WHEAT = 9000, STRAW = 9000})}}) end) ~= nil, "Lager im Stall zaehlt")
check(stocked(function() building(1, {spec_husbandry = {storage = storage({STRAW = 9000})}}) end, "STRAW") == nil, "Stroh im Stall nicht")
check(stocked(function() silo(2, {WHEAT = 12000}) end) == nil, "fremdes Lager nicht")
check(stocked(function() silo(1, {WHEAT = 12000}, true) end) == nil, "Mietlager nicht")
check(stocked(function() silo(1, {WHEAT = 12000}).spec_productionPoint = {} end) == nil, "Fabriklager nicht")
check(stocked(function() silo(1, {WHEAT = 12000}).spec_factory = {} end) == nil, "Werk nicht")

-- ein Angebot, nie groesser als der Vorrat, auch mit viel Ruf
clear(6)
silo(1, {WHEAT = 12000})
AK.book.rep[1] = {["station:mill"] = 16}
T.hour()
local list = deliveries(1, "WHEAT")
check(#list == 1 and #deliveries(1) == 2 and list[1].delivery.fillType == "WHEAT" and list[1].delivery.liters <= 12000 and list[1].delivery.liters >= 6000,
    "12.000 l im Silo: ein Angebot, hoechstens der Vorrat")
check(#deliveries(2) == 1 and #deliveries(2, "WOOD") == 1, "Hof ohne Lager bekommt nur Holz")

-- Anzahl je Monat
local function full(period)
    clear(period)
    for _, name in ipairs({"WHEAT", "BARLEY", "OAT", "FLOUR"}) do sold(1, name, 20000) end
    T.hour()
    return #deliveries(1), #deliveries(1, "WOOD")
end
for period = 1, 12 do
    local n, wood = full(period)
    local winter = period >= 10
    -- 0.13.0: Holz liegt zusaetzlich, die Plaetze fuer andere Ware bleiben
    check(n == (winter and 4 or 3), "Monat " .. period .. ": Anzahl " .. n)
    check(wood == 1, "Monat " .. period .. ": Holz " .. wood)
end
full(11)
T.hour()
check(#deliveries(1) == 4 and #deliveries(1, "WOOD") == 1, "naechste Stunde: nichts doppelt")
check(#deliveries(nil, "WOOD") >= 2 and #deliveries(2, "WOOD") == 1, "jeder Hof sein Holz")
for _, c in ipairs(deliveries(nil, "WOOD")) do check(not c.shared, "kein gemeinsames Holz") end

-- Praemie und Frist: fester Wert statt Nennpreis
clear(11)
T.hour()
local c = deliveries(1, "WOOD")[1]
local d = c.delivery
check(d.liters == 8000 and c.tier == "small" and d.stationId == "saw", "8.000 l, klein, Saegewerk")
check(d.price == 0.8 and d.premiumPercent == 10 and d.premium == 600, "Praemie 600 statt 1.300 nach Nennpreis")
check(d.dueMonth == AK.cal.monthNo() + 1, "Frist wie kleine Lieferung")
AK.book.rep[1] = {["station:saw"] = 3}
T.seconds(1)
check(d.premium == 1000, "Bekannt: 15 %")
AK.book.rep = {}

-- altes Holz-Angebot mit Nennpreis wird berichtigt, ein laufender Vertrag bleibt
d.price, d.premium = 1.565, 1300
T.seconds(1)
check(d.price == 0.8 and d.premium == 600, "altes Angebot: neuer Wert")
AK.runBookAction(1, "accept", "c" .. c.id, "Anna", 0)
d.price, d.premium = 1.565, 1300
T.hour()
check(d.price == 1.565 and d.premium == 1300, "laufender Vertrag unveraendert")
d.price, d.premium = 0.25, 200
T.hour()
check(#deliveries(1, "WOOD") == 1, "kein zweites Holz neben dem laufenden")

-- mehrere Staemme, falscher Hof, falsche Stelle, Speichern mitten drin, Uebermenge
T.money = {}
local price = saw:sellFillType(1, 567, WOOD)
check(math.abs(price - 567 * 1.565) < 0.001, "der Haken gibt den Preis des Spiels zurueck")
saw:sellFillType(1, 1482, WOOD)
saw:sellFillType(2, 5000, WOOD)
T.seconds(1)
check(d.delivered == 2049 and c.state == "active", "Staemme zaehlen, fremder Hof nicht")

local id = c.id
check(AK.saveBook("/sg"), "speichern mitten in der Lieferung")
AK.book = AK.newBook()
check(AK.loadBook("/sg"), "laden")
c = AK.getContract(id)
d = c.delivery
check(c.state == "active" and d.fillType == "WOOD" and d.delivered == 2049 and d.premium == 200 and d.price == 0.25, "Stand unveraendert")
saw:sellFillType(1, 4000, WOOD)
saw:sellFillType(1, 11207, WOOD)
T.seconds(2)
check(c.state == "done" and d.delivered == 8000 and T.sumPaid(1) == 200, "erfuellt, Uebermenge zaehlt nicht, Praemie einmal")
saw:sellFillType(1, 2000, WOOD)
T.seconds(1)
check(T.sumPaid(1) == 200, "danach nichts mehr")

-- Frist
clear(11)
T.hour()
c = deliveries(1, "WOOD")[1]
AK.runBookAction(1, "accept", "c" .. c.id, "Anna", 0)
saw:sellFillType(1, 3000, WOOD)
T.month()
check(c.state == "active", "letzter Monat")
T.month()
check(c.state == "missed" and T.sumPaid(1) == 0, "Frist vorbei: keine Praemie")

-- Texte der Seite
for _, key in ipairs({"akb_delivery_wood", "akb_delivery_valueWood"}) do
    check(g_i18n.texts[key] ~= nil, "Text " .. key)
end

-- November: beide Plaetze sind noch mit Angeboten aus dem Oktober belegt, das Holz kommt trotzdem (Pruefer-Fund 26.12.)
clear(8)
sold(1, "WHEAT", 9000)
sold(1, "BARLEY", 9000)
T.hour()
local vorher = #deliveries(1, nil, "offer")
env.currentPeriod = 9
T.hour()
T.hour()
check(vorher >= 2 and #deliveries(1, "WOOD", "offer") == 1, "November: Holz auch bei belegten Plaetzen (" .. vorher .. " Angebote vorher)")
T.hour()
check(#deliveries(1, "WOOD", "offer") == 1 and #deliveries(1, nil, "offer") <= 4, "bleibt bei einem Holzangebot")

return finish()

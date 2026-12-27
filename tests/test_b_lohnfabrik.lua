-- Fabriken der Karte: Betriebe finden, Rechnung auf den Euro, Kontingent, Abkippen, Monatswechsel, Seite und Netz
local AK, sim = Auftragsketten, T.sim
local check, finish = T.suite()
sim.neutral()
sim.listen()
AK.DEFAULTS.marketReport, AK.DEFAULTS.bookLots = false, false

-- Waren wie im Spiel: Titel, Preis je Liter, Saisonfaktoren (1 = Maerz)
local GRAIN = {0.94, 0.85, 0.86, 0.9, 0.83, 0.81, 0.9, 1, 1.08, 1.13, 1.21, 1.08}
local function flat(peak) return {1, 1, 1, 1, 1, 1, 1, 1, 1, 1, peak, 1} end
local GOODS = {
    WHEAT = {"Weizen", 0.337, GRAIN}, BARLEY = {"Gerste", 0.313, GRAIN}, OAT = {"Hafer", 0.532, GRAIN}, SORGHUM = {"Hirse", 0.43, GRAIN},
    CANOLA = {"Raps", 0.603, flat(1.21)}, SUNFLOWER = {"Sonnenblumen", 0.673, flat(1.2)}, FLOUR = {"Mehl", 0.69, GRAIN},
    CANOLA_OIL = {"Raps\195\182l", 1.64, flat(1.21)}, SUNFLOWER_OIL = {"Sonnenblumen\195\182l", 1.78, flat(1.2)}, CEREAL = {"M\195\188sli", 3.8, flat(1.12)},
    MILK = {"Milch", 0.7, flat(1.09)}, BUTTER = {"Butter", 1.12, flat(1.09)}, CHEESE = {"K\195\164se", 1.8, flat(1.09)},
    MILK_BOTTLED = {"Flaschenmilch", 0.58, flat(1.09)}, BREAD = {"Brot", 1.65, flat(1.21)}, SUGAR = {"Zucker", 0.5, flat(1.05)},
    WOOD = {"Holz", 1.0, flat(1)}, BOARDS = {"Bretter", 1.3, flat(1.1)}, WOODCHIPS = {"Hackschnitzel", 0.32, flat(1.69)},
    WATER = {"Wasser", 0, flat(1)}
}
EconomyManager = {getPriceMultiplier = function() return 1 end}
local function fillTypes()
    T.fillTypes = {}
    for name, g in pairs(GOODS) do
        table.insert(T.fillTypes, {name = name, title = g[1], pricePerLiter = g[2], economy = {factors = g[3]}, hudOverlayFilename = name .. ".dds"})
    end
    table.sort(T.fillTypes, function(a, b) return a.name < b.name end)
    for i, ft in ipairs(T.fillTypes) do ft.index = i end
end
local function index(name) return g_fillTypeManager:getFillTypeIndexByName(name) end

local placeables, sold
local function building(id, name, file, accepted)
    local prices = {}
    for _, ware in ipairs(accepted) do prices[ware] = 1 end
    local station = T.addStation(id, name, prices)
    station.addFillLevelFromTool = function(_, farmId, delta, fillType) table.insert(sold, {farmId, delta, fillType}) return delta end
    station.getFreeCapacity = function() return 1000000 end
    local p = {owner = 0, id = id, name = name, configFileName = file, rootNode = {x = 100 * (#placeables + 1), z = 50}}
    function p:getUniqueId() return self.id end
    function p:getOwnerFarmId() return self.owner end
    function p:getName() return self.name end
    station.owningPlaceable = p
    table.insert(placeables, p)
    return p, station
end

local function recipe(inputs, outputs, extra)
    local r = {cyclesPerHour = 1, inputs = {}, outputs = {}}
    for _, i in ipairs(inputs) do table.insert(r.inputs, {type = index(i[1]), amount = i[2]}) end
    for _, o in ipairs(outputs) do table.insert(r.outputs, {type = index(o[1]), amount = o[2]}) end
    for k, v in pairs(extra or {}) do r[k] = v end
    return r
end
local function production(id, name, accepted, recipes)
    local p, station = building(id, name, "x/productionPointsGeneric/" .. id .. ".xml", accepted)
    p.spec_productionPoint = {productionPoint = {productions = recipes, unloadingStation = station}}
    return p, station
end
local function selling(id, name, file, accepted)
    local p, station = building(id, name, file, accepted)
    p.spec_sellingStation = {sellingStation = station}
    return p, station
end

local mill, millStation, dairy, bakery, bakeryStation, saw, owned
---neue Welt im Monat period
local function world(period)
    sim.begin(period, {marketReport = false, bookLots = false}, function() sim.field({id = 1, ha = 2, cut = true, fruit = 1}) end, {1, 2, 3})
    fillTypes()
    T.tradeWares()
    placeables, sold = {}, {}
    g_currentMission.placeableSystem = {placeables = placeables, getPlaceableByUniqueId = function(_, id)
        for _, p in ipairs(placeables) do if p.id == id then return p end end
        return nil
    end}
    mill, millStation = selling("mill", "Getreidem\195\188hle", "data\\maps\\mapEU\\sellingPoints\\grainMill\\grainMill.xml",
        {"WHEAT", "BARLEY", "OAT", "SORGHUM", "CANOLA", "SUNFLOWER"})
    dairy = selling("dairy", "Molkerei", "data/maps/mapEU/dairy/dairy.xml", {"MILK", "SUGAR"})
    selling("bahn", "Bahnhof", "data/maps/mapEU/train/train.xml", {"WHEAT"})
    bakery, bakeryStation = production("bakery", "B\195\164ckerei", {"FLOUR", "SUGAR", "WATER"},
        {recipe({{"FLOUR", 90}}, {{"BREAD", 60}}), recipe({{"SUGAR", 10}}, {{"BREAD", 100}}, {serverRulesDisabled = true}),
            recipe({{"WATER", 10}, {"FLOUR", 10}}, {{"BREAD", 100}})})
    saw = production("saw", "S\195\164gewerk", {"WOOD"}, {recipe({{"WOOD", 416}}, {{"BOARDS", 410}, {"WOODCHIPS", 120}})})
    owned = production("eigen", "Eigene B\195\164ckerei", {"FLOUR"}, {recipe({{"FLOUR", 90}}, {{"BREAD", 60}})})
    owned.owner = 1
    T.sim.notes = {}
    sim.run(12000)
end

local function orders(state) return sim.contracts("toll", state or "active") end
local function offer(id)
    for _, c in ipairs(sim.contracts("toll", "offer")) do if c.toll.stationId == id then return c end end
    return nil
end
local function productIndex(c, input, output)
    for i, p in ipairs(c.toll.products) do if p.input == input and p.output == output then return i end end
    return nil
end
---bestellen; amount = Nummer in AK.toll.AMOUNTS
local function order(farmId, id, input, output, amount)
    local c = offer(id)
    local ok, key = sim.act(farmId, "process", c, AK.toll.arg(productIndex(c, input, output), amount))
    local list = orders()
    return ok and list[#list] or nil, key
end
local function tip(station, farmId, liters, name) return station:addFillLevelFromTool(farmId, liters, index(name)) end
local function room(station, farmId, name) return station:getFreeCapacity(index(name), farmId) end
---Lohn fuer liters Weizen als Mehl im Monat period, fee in Prozent
local function wheat(liters, period, fee)
    local value = 0.8 * 0.69 * GRAIN[period] * (1 - fee / 100)
    return math.floor(liters * math.min(value, 1.09 * 0.337 * 1.21) + 0.5)
end
local function now() return g_currentMission.environment.currentPeriod end

---------------------------------------------------------------------------------------------------
-- Betriebe und Produkte
---------------------------------------------------------------------------------------------------
world(4)
check(#sim.contracts("toll", "offer") == 4, "vier Betriebe: " .. #sim.contracts("toll", "offer"))
check(offer("mill") ~= nil and offer("dairy") ~= nil and offer("bakery") ~= nil and offer("saw") ~= nil, "Muehle, Molkerei, Baeckerei, Saegewerk")
check(offer("bahn") == nil and offer("eigen") == nil, "keine gewoehnliche Verkaufsstelle, kein Gebaeude eines Hofs")
local c = offer("mill")
check(productIndex(c, "WHEAT", "FLOUR") and productIndex(c, "BARLEY", "FLOUR") and productIndex(c, "OAT", "CEREAL"), "Muehle: Mehl und Muesli")
check(productIndex(c, "CANOLA", "CANOLA_OIL") == nil and productIndex(c, "SUNFLOWER", "SUNFLOWER_OIL") == nil, "eine Getreidemuehle macht kein Oel")
check(#offer("bakery").toll.products == 1 and offer("bakery").toll.products[1].input == "FLOUR",
    "abgeschaltete Rezepte und Waren ohne Preis fallen weg")
check(#offer("saw").toll.products[1].parts == 2 and offer("saw").toll.products[1].output == "BOARDS", "Nebenprodukt zaehlt mit")
local milk = 0
for _, p in ipairs(offer("dairy").toll.products) do milk = milk + (p.input == "MILK" and 1 or 0) end
check(milk == 3, "Molkerei: drei Produkte aus Milch: " .. milk)

-- eine Ware, die es nicht gibt, faellt still weg
GOODS.CEREAL[2], GOODS.CHEESE[2] = 0, 0
fillTypes()
AK.toll.refresh()
check(productIndex(offer("mill"), "OAT", "CEREAL") == nil and productIndex(offer("dairy"), "MILK", "CHEESE") == nil,
    "ohne Muesli und Kaese im Spiel keine Angebote dafuer")
GOODS.CEREAL, GOODS.CHEESE = {"M\195\188sli", 3.8, flat(1.12)}, {"K\195\164se", 1.8, flat(1.09)}

-- spaeter aufgestellt: kommt beim naechsten Suchlauf dazu
world(4)
production("neu", "Zweite B\195\164ckerei", {"FLOUR"}, {recipe({{"FLOUR", 90}}, {{"BREAD", 60}})})
sim.run(12000)
check(offer("neu") ~= nil, "zur Laufzeit aufgestellte Produktion")

---------------------------------------------------------------------------------------------------
-- Gelddrucker: gekaufte Ware (ab 1,1 mal bester Monat) bringt ueber keinen Betrieb Gewinn
---------------------------------------------------------------------------------------------------
local checked, worst = 0, 0
for _, business in ipairs(sim.contracts("toll", "offer")) do
    for _, p in ipairs(business.toll.products) do
        for period = 1, 12 do
            g_currentMission.environment.currentPeriod = period
            local peak = 0
            for _, f in ipairs(GOODS[p.input][3]) do peak = math.max(peak, f) end
            local ratio = AK.toll.getValue(p, 100000, 15) / (100000 * 1.1 * GOODS[p.input][2] * peak)
            worst, checked = math.max(worst, ratio), checked + 1
        end
    end
end
check(checked > 100 and worst < 1, string.format("%d Faelle, hoechstens %.3f vom Einkaufspreis", checked, worst))

---------------------------------------------------------------------------------------------------
-- Rechnung auf den Euro, Kontingent mit drei Hoefen, voller Auftrag, Wartezeit
---------------------------------------------------------------------------------------------------
world(4)
local first = order(1, "mill", "WHEAT", "FLOUR", 2)
check(first ~= nil and first.toll.liters == 10000 and first.farmId == 1, "Auftrag ueber 10.000 Liter")
check(AK.toll.getFree("mill") == 20000, "Kontingent: noch 20.000")
check(sim.noted(1, "akb_farm_tollTaken") == 1, "Meldung an den Hof")
AK.settings.tollQuota = 18000
local cut = AK.toll.getAmounts("mill")
check(#cut == 2 and cut[1].liters == 5000 and cut[2].liters == 8000, "Mengen auf das freie Kontingent gekuerzt")
AK.settings.tollQuota = 30000
local second = order(2, "mill", "BARLEY", "FLOUR", 3)
check(second ~= nil and second.toll.liters == 20000 and AK.toll.getFree("mill") == 0, "der zweite Hof bekommt nur den Rest")
local c3 = offer("mill")
local button = sim.button(c3, 3, "process")
check(button ~= nil and button.off == "akb_off_tollFull", "der dritte Hof: ausgebucht")
local ok, key = sim.act(3, "process", c3, AK.toll.arg(1, 1))
check(not ok and #orders() == 2, "und der Server lehnt ab: " .. tostring(key))

check(room(millStation, 1, "WHEAT") == 10000, "Platz = offene Menge")
check(tip(millStation, 1, 4000, "WHEAT") == 4000 and #sold == 0 and sim.money(1) == 0, "abkippen: kein Verkauf, kein Geld")
check(room(millStation, 1, "WHEAT") == 6000, "noch 6.000")
check(tip(millStation, 3, 500, "WHEAT") == 500 and #sold == 1, "ein Hof ohne Auftrag verkauft wie immer")
check(tip(millStation, 1, 500, "OAT") == 500 and #sold == 2, "eine andere Ware auch")
millStation.missions.a = {fillTypeIndex = index("WHEAT"), farmId = 1}
check(tip(millStation, 1, 100, "WHEAT") == 100 and #sold == 3, "Ernteauftrag an der Station hat Vorrang")
millStation.missions.a = nil
check(tip(millStation, 1, 8000, "WHEAT") == 6000, "voll: nur der Rest wird angenommen")
check(tip(millStation, 1, 2000, "WHEAT") == 0 and room(millStation, 1, "WHEAT") == 0, "der Rest bleibt im Anhaenger")
g_time = g_time + 8000
check(tip(millStation, 1, 2000, "WHEAT") == 0, "solange weiter gekippt wird")
g_time = g_time + 11000
check(tip(millStation, 1, 2000, "WHEAT") == 2000 and #sold == 4, "nach 10 Sekunden Ruhe wieder normal")
check(AK.getContract(first.id).toll.delivered == 10000, "geliefert: 10.000")

local progress = AK.getContract(first.id)
local anna = T.join("Anna", {farmId = 1, rights = true})
g_server:broadcastEvent(ABStateEvent.new())
T.receive(anna)
T.at(anna, function()
    local mine = AK.getContract(progress.id)
    check(mine ~= nil and mine.toll.delivered == 10000 and mine.toll.products[1].parts[1].fillType == "FLOUR", "Mitspieler sehen denselben Stand")
    AK.tollShowAll = true
    check(AK.toll.getFree("mill") == 0 and #AK.getBookEntries("offers", 1) > 4, "und dasselbe Kontingent")
    AK.tollShowAll = false
end)
tip(millStation, 2, 700, "BARLEY")
sim.run(2000)
T.receive(anna)
T.at(anna, function() check(AK.getContract(second.id).toll.delivered == 700, "die abgekippte Menge kommt beim Mitspieler an") end)
T.leave(anna)

sim.month(); sim.settle()
check(now() == 5 and sim.money(1) == wheat(10000, 4, 20), "10.000 l Weizen zu Mehl im " .. now() .. ": " .. sim.money(1))
check(wheat(10000, 4, 20) == math.floor(10000 * 0.8 * 0.69 * GRAIN[4] * 0.8 + 0.5), "von Hand gerechnet, Preis des Monats der Lieferung")
check(AK.getContract(first.id) == nil and AK.book.history[1][1].state == "done" and AK.book.history[1][1].toll.paid == wheat(10000, 4, 20), "erfuellt")
check(sim.noted(1, "akb_farm_tollPaid") == 1 and AK.book.tollFarm[1].mill == 10000 and AK.book.tollTotal.mill == 10700, "gezaehlt")
local barley = math.floor(700 * 22 / 30 * 0.69 * GRAIN[4] * 0.8 + 0.5)
check(sim.money(2) == barley and AK.getContract(second.id).toll.liters == 19300 and AK.toll.getFree("mill") == 10700,
    "angefangener Auftrag laeuft weiter und belegt Kontingent: " .. sim.money(2))
sim.month(); sim.settle()
check(AK.getContract(second.id) == nil and sim.money(2) == barley and AK.book.history[2][1].state == "ended", "nach dem zweiten Monat ohne Strafe zu Ende")
check(AK.toll.getFree("mill") == 30000, "Kontingent wieder frei")

---------------------------------------------------------------------------------------------------
-- Teilmenge, zwei Auftraege am selben Betrieb, Speichern und Laden mitten drin, Deckel
---------------------------------------------------------------------------------------------------
world(4)
first = order(1, "mill", "WHEAT", "FLOUR", 2)
second = order(2, "mill", "WHEAT", "FLOUR", 1)
tip(millStation, 1, 3000, "WHEAT")
tip(millStation, 2, 1000, "WHEAT")
check(AK.getContract(first.id).toll.delivered == 3000 and AK.getContract(second.id).toll.delivered == 1000, "jeder Hof fuellt seinen Auftrag")
sim.restart()
sim.run(6000)
check(#orders() == 2 and orders()[1].toll.delivered == 3000 and #sim.contracts("toll", "offer") == 4, "nach dem Laden alles da")
tip(millStation, 1, 500, "WHEAT")
check(orders()[1].toll.delivered == 3500, "und es geht weiter")
sim.month(); sim.settle()
check(sim.money(1) == wheat(3500, 4, 20) and sim.money(2) == wheat(1000, 4, 20), "Teilmenge bezahlt: " .. sim.money(1))
check(orders()[1].toll.liters == 6500 and orders()[1].toll.delivered == 0 and AK.toll.getFree("mill") == 30000 - 6500 - 4000, "der Rest laeuft weiter")
tip(millStation, 1, 6500, "WHEAT")
sim.toHour(23)
check(#orders() == 1 and AK.book.history[1][1].state == "done", "alles geliefert: mit dem Lohn in der letzten Stunde auch gleich erledigt")
sim.month(); sim.settle()
check(sim.money(1) == wheat(3500, 4, 20) + wheat(6500, 5, 20) and AK.book.history[1][1].state == "done", "im zweiten Monat fertig")
check(AK.book.history[1][1].toll.done == 10000, "zusammen 10.000 Liter")

-- in der besten Saison greift der Deckel
world(10)
order(1, "mill", "WHEAT", "FLOUR", 2)
tip(millStation, 1, 10000, "WHEAT")
sim.month(); sim.settle()
check(now() == 11 and sim.money(1) == math.floor(10000 * 1.09 * 0.337 * 1.21 + 0.5), "gedeckelt auf 1,09 mal Spitzenpreis: " .. sim.money(1))
check(sim.money(1) > 10000 * 0.337 * 1.21, "immer noch mehr als der direkte Verkauf")

---------------------------------------------------------------------------------------------------
-- Kuendigen, Kauf, Abriss, geloeschter Hof, Schalter
---------------------------------------------------------------------------------------------------
world(4)
first = order(1, "mill", "WHEAT", "FLOUR", 2)
check(sim.act(1, "cancel", first, 0) == true and #orders() == 0 and AK.toll.getFree("mill") == 30000, "kuendigen ohne Ware: sofort weg")
first = order(1, "mill", "WHEAT", "FLOUR", 2)
tip(millStation, 1, 2000, "WHEAT")
check(sim.act(1, "cancel", first, 0) == true and #orders() == 1 and AK.toll.getFree("mill") == 28000, "kuendigen mit Ware: wartet auf den Monatswechsel")
check(sim.button(AK.getContract(first.id), 1, "cancel") == nil, "kein zweites Kuendigen")
check(tip(millStation, 1, 100, "WHEAT") == 100 and #sold == 1, "danach verkauft der Hof wieder normal")
sim.month(); sim.settle()
check(sim.money(1) == wheat(2000, 4, 20) and AK.book.history[1][1].state == "cancelled", "Geliefertes bezahlt")

world(4)
first = order(1, "mill", "WHEAT", "FLOUR", 2)
tip(millStation, 1, 5000, "WHEAT")
mill.owner = 2
check(tip(millStation, 1, 100, "WHEAT") == 100, "gekauft: kein Lohnbetrieb mehr")
sim.run(12000)
check(#orders() == 0 and sim.money(1) == wheat(5000, 4, 20) and AK.book.history[1][1].closeReason == "akb_reason_tollSold", "sofort fair ausgezahlt")
check(offer("mill") == nil, "Angebot verschwindet")
mill.owner = 0
sim.run(12000)
check(offer("mill") ~= nil, "wieder ohne Besitzer: wieder da")

world(4)
first = order(2, "bakery", "FLOUR", "BREAD", 1)
tip(bakeryStation, 2, 5000, "FLOUR")
FSCareerMissionInfo:saveToXMLFile()
table.removeElement(placeables, bakery)
sim.restart()
sim.run(8000)
check(#orders() == 0 and sim.money(2) == math.floor(5000 * 2 / 3 * 1.65 * 0.8 + 0.5) and offer("bakery") == nil,
    "Gebaeude fehlt nach dem Laden: ausgezahlt und beendet, " .. sim.money(2))

world(4)
first = order(1, "mill", "WHEAT", "FLOUR", 2)
AK.book.tollFarm[1] = {mill = 5}
g_messageCenter:publish(MessageType.FARM_DELETED, 1)
check(#orders() == 0 and AK.book.tollFarm[1] == nil and AK.toll.getFree("mill") == 30000, "geloeschter Hof: Auftrag weg, Kontingent frei")

world(4)
first = order(1, "mill", "WHEAT", "FLOUR", 2)
tip(millStation, 1, 1000, "WHEAT")
AK.settings.enabled = false
sim.run(12000)
check(#orders() == 1 and #sim.contracts("toll", "offer") == 0 and tip(millStation, 1, 100, "WHEAT") == 100 and #sold == 0,
    "Auftragsbuch aus: keine Angebote, der laufende Auftrag geht weiter")
AK.settings.enabled, AK.settings.bookToll = true, false
sim.run(12000)
check(#orders() == 0 and #sim.contracts("toll") == 0 and sim.money(1) == wheat(1100, 4, 20), "abgeschaltet: ausgezahlt, keine Angebote")
AK.settings.bookToll = true

---------------------------------------------------------------------------------------------------
-- Stammkunde und gemeinsamer Ausbau
---------------------------------------------------------------------------------------------------
world(4)
AK.settings.tollLoyalLiters, AK.settings.tollUpgradeLiters = 10000, 20000
check(AK.toll.getFee(1, "mill") == 20, "Lohn 20 Prozent")
order(1, "mill", "WHEAT", "FLOUR", 2)
order(2, "mill", "WHEAT", "FLOUR", 2)
tip(millStation, 1, 10000, "WHEAT")
tip(millStation, 2, 10000, "WHEAT")
check(AK.toll.getQuota("mill") == 30000, "noch nicht ausgebaut")
sim.month(); sim.settle()
check(AK.toll.getFee(1, "mill") == 15 and AK.toll.getFee(3, "mill") == 20 and AK.toll.getFee(1, "bakery") == 20, "Stammkunde je Hof und Betrieb")
check(AK.toll.getQuota("mill") == 60000 and AK.toll.getFree("mill") == 60000 and AK.toll.getQuota("bakery") == 30000, "Ausbau verdoppelt")
check(sim.noted(1, "akb_farm_tollUpgrade") == 1 and sim.noted(3, "akb_farm_tollUpgrade") == 1, "Meldung an alle, einmal")
local money = sim.money(1)
order(1, "mill", "WHEAT", "FLOUR", 1)
tip(millStation, 1, 5000, "WHEAT")
sim.month(); sim.settle()
check(sim.money(1) - money == wheat(5000, 5, 15), "mit 15 Prozent: " .. (sim.money(1) - money))
check(sim.noted(1, "akb_farm_tollUpgrade") == 1, "Ausbau wird nicht noch einmal gemeldet")
AK.settings.tollUpgradeLiters = 0
check(AK.toll.getQuota("mill") == 30000, "Ausbau abschaltbar")

---------------------------------------------------------------------------------------------------
-- Seite
---------------------------------------------------------------------------------------------------
world(4)
local function entry(tab, id)
    local group = nil
    for _, e in ipairs(AK.getBookEntries(tab, 1)) do
        if e.header then group = e.title elseif e.key == "c" .. id then return e, group end
    end
    return nil
end
AK.tollShowAll = true
local e, group = entry("offers", offer("mill").id)
check(group == "Fabriken der Karte" and e.title == "Getreidem\195\188hle" and e.duration == "30000 l frei", "Eintrag: " .. tostring(group) .. ", " .. tostring(e.duration))
check(string.find(e.customer, "Gerste", 1, true) ~= nil, "was der Betrieb annimmt: " .. e.customer)
check(#e.actions == 1 and e.actions[1].id == "process" and e.actions[1].off == nil, "ein Knopf")
local choice = e.actions[1].options[productIndex(offer("mill"), "WHEAT", "FLOUR")]
check(choice.text == "Weizen zu Mehl" and #choice.options == 4, "erst Produkt, dann Menge")
check(choice.options[2].text == "10000 Liter: rund 3974 EUR (direkt verkauft 3033 EUR)", "Menge mit Erloes und Vergleich: " .. choice.options[2].text)
AKBookView.displayRows(e)
check(e.marks.places[1].stationId == "mill", "auf der Karte zu finden")
ok, key = sim.act(1, "process", offer("mill"), choice.options[2].arg)
check(ok == true and key == "akb_ok_tollTaken", "bestellt ueber den Knopf")
first = orders()[1]
e, group = entry("active", first.id)
check(e ~= nil and e.status == "Noch 10000 Liter abkippen" and e.actions[1].id == "cancel", "unter Laufende")
check(string.find(e.actions[1].options[1].confirm, "0 Liter", 1, true) ~= nil, "Frage vor dem Kuendigen")
tip(millStation, 1, 10000, "WHEAT")
e = entry("active", first.id)
check(e.status == "Alles da. Geld zum Monatsende", "voll")
sim.month(); sim.settle()
e = entry("done", first.id)
check(e ~= nil and e.sum == wheat(10000, 4, 20) .. " EUR", "unter Erledigte mit dem Lohn")
for _, x in ipairs(AK.getBookEntries("customers", 1)) do
    check(x.key == nil or string.sub(x.key, 1, 1) ~= "k" or x.title ~= "Getreidem\195\188hle", "Betriebe sind keine Kunden")
end

-- teure Ernte (z. B. FS25_R3_HarvestProfit): die Muehle bietet trotzdem Mehl an, mit mindestens 8 % Vorteil
local cheap = {}
for _, name in ipairs({"WHEAT", "BARLEY", "OAT", "SORGHUM", "CANOLA", "SUNFLOWER"}) do cheap[name] = GOODS[name][2]; GOODS[name][2] = cheap[name] * 1.5 end
world(6)
local c = offer("mill")
check(productIndex(c, "WHEAT", "FLOUR") ~= nil and productIndex(c, "BARLEY", "FLOUR") ~= nil, "teure Ernte: Weizen und Gerste zu Mehl im Angebot")
for _, product in ipairs(c.toll.products) do
    local gain = product.parts[1].ratio * GOODS[product.output][2] * 0.8 / GOODS[product.input][2]
    check(gain >= 1.079, product.input .. ": mindestens 8 % mehr als direkt, " .. gain)
end
for name, price in pairs(cheap) do GOODS[name][2] = price end

return finish()

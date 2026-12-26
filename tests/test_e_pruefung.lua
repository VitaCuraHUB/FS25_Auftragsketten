-- Gefundene Fehler der Nachpruefung (A5): Hof geloescht, Gemeinschaft, Fabrikware, Hofladen zweier Hoefe
local AK = Auftragsketten
local check, finish = T.suite()
T.addWares({"EGG", "FURNITURE", "CEMENT", "STONE", "WOOD"})
T.loadSupply()
T.tradeWorld()
T.supplyWorld()
T.fakeBook()
local shop = T.addStation("shop", "Hofladen Eins", {EGG = 3})
shop.owningPlaceable.owner = 1
local shop2 = T.addStation("shop2", "Hofladen Zwei", {EGG = 3})
shop2.owningPlaceable.owner = 2
local market = T.addStation("market", "Markt", {WHEAT = 0.337, BREAD = 1.2, EGG = 1.2, FURNITURE = 3.1, CEMENT = 0.5, WOOD = 1.5})
T.startWorld()
local env = g_currentMission.environment

local function clear()
    env.currentPeriod = 4
    T.hour(); T.hour()
    AK.book.contracts, AK.book.order, AK.book.sold, AK.book.rep, AK.book.history, AK.book.done, AK.book.groups = {}, {}, {}, {}, {}, {}, {}
    T.paid, T.farmNews = {}, {}
    T.clearSupply()
    g_fieldManager.fields = {}
    market.missions = {}
end
local function byWare(farmId, name)
    for _, id in ipairs(AK.book.order) do
        local c = AK.getContract(id)
        if c.kind == "delivery" and not c.shared and c.forFarmId == farmId and c.delivery.fillType == name then return c end
    end
end
local function make(farmId, spec)
    return AK.delivery.addOffer(farmId, AK.delivery.makeOffer(spec))
end
local function setSold(farmId, name, m0, m1)
    AK.book.sold[farmId] = AK.book.sold[farmId] or {}
    AK.book.sold[farmId][name] = {month0 = m0, month1 = m1 or 0, month2 = 0}
end

-- geloeschter Hof: auch ein laufender Gruppenvertrag hinterlaesst nichts
clear()
local c = make(1, {fillType = "BREAD", liters = 100, bonus = 500, group = "g", chapter = 1})
AK.runBookAction(1, "accept", "c" .. c.id, "Anna", 0)
g_messageCenter:publish(MessageType.FARM_DELETED, 1)
check(AK.book.groups[1] == nil, "Gruppenstand des geloeschten Hofs bleibt weg")
T.log = {}

-- Gemeinschaftslieferung nimmt kein besonderes Angebot weg
clear()
c = make(1, {fillType = "BREAD", liters = 100, bonus = 500, group = "g", chapter = 1, stationId = "market"})
local index = T.index("BREAD")
local shared = AK.trade.addOffer({{name = "BREAD", index = index, liters = 20000}}, nil)
check(shared ~= nil and AK.getContract(c.id) == c, "besonderes Angebot bleibt neben dem gemeinsamen")

-- dasselbe Angebot nicht zweimal anlegen
clear()
local offer = AK.delivery.makeOffer({fillType = "BREAD", liters = 100, bonus = 500})
check(AK.delivery.addOffer(1, offer) ~= nil and AK.delivery.addOffer(2, offer) == nil and #AK.book.order == 1, "einmal angelegt")

-- laeuft dort ein Ernteauftrag des Hofs, kommt kein Angebot (es verschwaende sofort wieder)
clear()
offer = AK.delivery.makeOffer({fillType = "BREAD", liters = 100, bonus = 500})
market.missions = {{fillTypeIndex = T.index("BREAD"), farmId = 1}}
check(AK.delivery.addOffer(1, offer) == nil and #AK.book.order == 0, "Ernteauftrag: erst spaeter")

-- Hofladen zweier Hoefe: jeder mit dem Namen seines Ladens
clear()
local one = make(1, {fillType = "EGG", liters = 100, bonus = 500, ownShop = true})
local two = make(2, {fillType = "EGG", liters = 100, bonus = 500, ownShop = true})
check(one.customerName == "Hofladen Eins" and two.customerName == "Hofladen Zwei",
    "Name des eigenen Ladens: " .. one.customerName .. " / " .. two.customerName)

-- Fabrikware fuer Neukunden: hoechstens mittlere Menge, sonst nie annehmbar
clear()
T.addFactory(1, {{output = "FURNITURE", amount = 2000, cycles = 100}})
T.hour()
c = byWare(1, "FURNITURE")
check(c ~= nil and c.delivery.liters <= AK.cfg("deliveryMediumLiters"), "Menge " .. tostring(c and c.delivery.liters))
check(c ~= nil and AK.getActions(c, 1)[1].off == nil, "annehmbar")

-- Fabrik angehalten: die Ware bleibt Fabrikware mit Deckel
clear()
T.addFactory(1, {{output = "FURNITURE", amount = 200, active = false}})
setSold(1, "FURNITURE", 40000, 40000)
AK.book.rep[1] = {["station:market"] = 16}
T.hour()
c = byWare(1, "FURNITURE")
check(c ~= nil and c.delivery.wareGroup == "factory" and c.delivery.premium <= 4000, "angehaltene Linie: "
    .. tostring(c and c.delivery.wareGroup) .. " " .. tostring(c and c.delivery.premium))

-- Gemeinschaftslieferung mit Fabrikware: derselbe Deckel
clear()
T.addFactory(1, {{output = "FURNITURE", amount = 200}})
setSold(1, "FURNITURE", 30000); setSold(2, "FURNITURE", 30000)
T.setOnline({1, 2})
T.hour()
local found
for _, x in pairs(AK.book.contracts) do
    if x.shared and x.delivery.fillType == "FURNITURE" then found = x end
end
check(found ~= nil and found.delivery.premium <= 4000, "gemeinsam: " .. tostring(found and found.delivery.premium))
T.setOnline({})

-- Zement im Lager einer Fabrik ist deren Zutat, kein Angebot an die Gemeinde
clear()
T.addFactory(1, {{output = "FURNITURE", amount = 200}}, {CEMENT = 8000})
T.hour()
check(byWare(1, "CEMENT") == nil, "Zutat der Fabrik bleibt drin")

-- laengere Sperre als drei Monate haelt
clear()
AK.settings.deliveryLockMonths = 5
AK.book.done[1] = {BREAD = AK.cal.monthNo()}
for _ = 1, 4 do T.month() end
check(AK.book.done[1] ~= nil and AK.book.done[1].BREAD ~= nil, "Sperre 5 Monate bleibt gemerkt")
AK.settings.deliveryLockMonths = 1

return finish()

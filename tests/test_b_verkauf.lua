-- Haken am Verkauf: Das Spiel bekommt immer seinen Preis zurueck, sonst verkauft und bezahlt es dieselbe Ladung in jedem Bild noch einmal
local AK = Auftragsketten
local check, finish = T.suite()
T.tradeWorld()
T.fakeBook()
local mill = T.addStation("ps1", "Muehle", {WHEAT = 0.5, FLOUR = 0.7})
local bakery = T.addStation("ps2", "Baeckerei", {WHEAT = 0.5, FLOUR = 0.7})

local WHEAT, FLOUR = 1, 5

-- vor dem Laden des Spielstands
check(mill:sellFillType(1, 100, WHEAT) == 50 and next(AK.book.sold) == nil, "vor dem Laden: Preis stimmt, nichts gezaehlt")
T.startWorld()

local function logged(text)
    local n = 0
    for _, line in ipairs(T.log) do if string.find(line, text, 1, true) ~= nil then n = n + 1 end end
    return n
end
local function sumMoney()
    local sum = 0
    for _, m in ipairs(T.money) do sum = sum + m.amount end
    return sum
end

-- Preis und alle Werte des Originals
local price, second, third = mill:sellFillType(1, 100, WHEAT, "TRAILER", {humidity = 1})
check(price == 50 and second == "zweiter Wert" and third == nil, "alle Rueckgabewerte des Spiels kommen durch")
check(mill.lastSale.toolType == "TRAILER" and mill.lastSale.extraAttributes.humidity == 1, "alle Angaben kommen beim Spiel an")
check(AK.book.sold[1].WHEAT.month0 == 100, "Verkauf gezaehlt")

-- das Spiel in jedem Bild: eine andere Mod rechnet mit dem Preis, erst danach ist die Ladung weg (wie Precision Farming)
local base = SellingStation.sellFillType
SellingStation.sellFillType = function(self, ...) return base(self, ...) + 0 end
local function unload(station, liters)
    local trips = 0
    while liters > 0 and trips < 50 do
        trips = trips + 1
        local ok = pcall(station.sellFillType, station, 1, 100, WHEAT, "TRAILER")
        if ok then liters = liters - 100 end
    end
    return trips
end
T.money = {}
check(unload(mill, 1000) == 10 and sumMoney() == 500, "1.000 Liter: zehnmal verkauft, 500 Euro")

-- Fehler beim Zaehlen
local onSold = AK.onSold
AK.onSold = function() error("Absicht") end
T.money = {}
check(unload(mill, 1000) == 10 and sumMoney() == 500, "Fehler beim Zaehlen: trotzdem genau einmal verkauft und bezahlt")
check(mill:sellFillType(1, 100, WHEAT) == 50, "Fehler beim Zaehlen: Preis kommt zurueck")
check(logged("Fehler beim Zaehlen eines Verkaufs") == 1, "Fehler steht nur einmal im Log")
AK.onSold = function() return 999999 end
check(mill:sellFillType(1, 100, WHEAT) == 50, "was AK.onSold zurueckgibt, ist egal")
AK.onSold = onSold
T.log = {}

-- echter Fehler im Zaehlen: kaputtes Buch
local book = AK.book
AK.book = nil
check(mill:sellFillType(1, 100, WHEAT) == 50, "kaputtes Buch: Preis kommt zurueck")
AK.book = book

-- Stelle ohne Gebaeude, Zuschauer, nichts, negativ
local loose = T.addStation("ps3", "lose", {WHEAT = 0.5})
loose.owningPlaceable = nil
check(loose:sellFillType(1, 100, WHEAT) == 50, "Stelle ohne Gebaeude: Preis kommt zurueck")
T.removeStation(loose)
AK.book.sold = {}
check(mill:sellFillType(0, 100, WHEAT) == 50 and mill:sellFillType(1, 0, WHEAT) == 0 and mill:sellFillType(1, -10, WHEAT) == -5, "Preis immer wie im Spiel")
check(next(AK.book.sold) == nil, "ohne Hof, ohne Menge: nichts gezaehlt")

-- Fehler im Spiel selbst: kommt durch wie ohne die Mod, gezaehlt wird nichts
local prices = mill.prices
mill.prices = {}
check(not pcall(mill.sellFillType, mill, 1, 100, WHEAT) and next(AK.book.sold) == nil, "Fehler des Spiels bleibt ein Fehler des Spiels")
mill.prices = prices

-- Mitspieler zaehlen nicht
local server = g_server
g_server = nil
check(mill:sellFillType(1, 100, WHEAT) == 50 and next(AK.book.sold) == nil, "Mitspieler: Preis stimmt, nichts gezaehlt")
g_server = server

-- zaehlen: Ware, Stelle, Hof, Zustand
local function addDelivery(state, farmId, stationId, fillType, liters)
    return AK.getContract(AK.addContract({kind = "delivery", state = state, farmId = farmId, forFarmId = farmId, customer = "station:" .. stationId,
        customerName = "Kunde", tier = "small", offerUntil = 99,
        delivery = {stationId = stationId, fillType = fillType, liters = liters, price = 0.5, premiumPercent = 10, premium = 1000, dueMonth = 9}}))
end
local c = addDelivery("active", 1, "ps1", "FLOUR", 20000)
local other = addDelivery("active", 2, "ps1", "FLOUR", 20000)
bakery:sellFillType(1, 500, FLOUR)
mill:sellFillType(1, 500, WHEAT)
mill:sellFillType(3, 500, FLOUR)
check(c.delivery.delivered == 0 and other.delivery.delivered == 0, "falsche Stelle, falsche Ware, falscher Hof zaehlen nicht")
c.state = "offer"
mill:sellFillType(1, 500, FLOUR)
check(c.delivery.delivered == 0, "ein Angebot zaehlt noch nicht")
c.state = "active"
mill:sellFillType(1, 500, FLOUR)
check(c.delivery.delivered == 500 and other.delivery.delivered == 0, "richtiger Verkauf zaehlt, nur beim richtigen Hof")

-- viele kleine Verkaeufe wie ein grosser, der neue Stand geht hoechstens einmal je Sekunde raus
T.seconds(1)
T.progressSent = {}
for _ = 1, 1000 do mill:sellFillType(1, 7.3, FLOUR) end
mill:sellFillType(2, 7300, FLOUR)
check(math.abs(c.delivery.delivered - 500 - other.delivery.delivered) < 0.001, "1.000 kleine Verkaeufe = ein grosser")
check(T.progressSent[c.id] == nil, "beim Verkaufen selbst wird nichts verschickt")
T.seconds(1)
check(T.progressSent[c.id] == 1 and T.progressSent[other.id] == 1, "eine Meldung je Vertrag und Sekunde")
T.seconds(3)
check(T.progressSent[c.id] == 1, "ohne Verkauf keine Meldung")

return finish()

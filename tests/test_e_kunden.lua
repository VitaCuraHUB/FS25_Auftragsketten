-- Liefervertraege 0.13.0: Sperre je Ware, Fabrikdeckel, Stallplatz, Holz, Steine, Hofladen, besondere Angebote
local AK = Auftragsketten
local check, finish = T.suite()
T.addWares({"WOOL", "EGG", "MILK", "HONEY", "STONE", "WOOD", "FURNITURE", "CLOTHES", "CHEESE", "SAND", "ROADSALT"})
T.loadSupply()
T.tradeWorld()
T.supplyWorld()
T.fakeBook()
local shop = T.addStation("shop", "Hofladen", {EGG = 3, CHEESE = 2, WOOL = 2})
shop.owningPlaceable.owner = 1
local market = T.addStation("market", "Markt", {WHEAT = 0.337, FLOUR = 0.69, BREAD = 1.2, WOOL = 1.73, EGG = 1.2, MILK = 0.8,
    HONEY = 3, STONE = 0.5, WOOD = 1.565, FURNITURE = 3.1, CLOTHES = 4, CHEESE = 1.9, SAND = 0.1, ROADSALT = 0.1, POTATO = 0.2, MAIZE = 0.3})
T.startWorld()
local env = g_currentMission.environment

local function clear(period)
    env.currentPeriod = period or 4     -- Sommer, ausser anders gestellt
    T.hour(); T.hour()
    AK.book.contracts, AK.book.order, AK.book.sold, AK.book.rep, AK.book.history, AK.book.done, AK.book.groups = {}, {}, {}, {}, {}, {}, {}
    T.paid, T.farmNews = {}, {}
    T.clearSupply()
    g_fieldManager.fields = {}
end
local function list(farmId, filter)
    local result = {}
    for _, id in ipairs(AK.book.order) do
        local c = AK.getContract(id)
        if c.kind == "delivery" and not c.shared and c.forFarmId == farmId and (filter == nil or filter(c)) then
            table.insert(result, c)
        end
    end
    return result
end
local function byWare(farmId, name)
    return list(farmId, function(c) return c.delivery.fillType == name end)[1]
end
local function setSold(farmId, name, m0, m1)
    AK.book.sold[farmId] = AK.book.sold[farmId] or {}
    AK.book.sold[farmId][name] = {month0 = m0, month1 = m1 or 0, month2 = 0}
end
local function accept(c, farmId)
    return AK.runBookAction(farmId or 1, "accept", "c" .. c.id, "Anna", 0)
end
local function sell(liters, name, station, farmId)
    (station or market):sellFillType(farmId or 1, liters, T.index(name))
    T.seconds(1)
end
local function round100(v) return math.floor(v / 100 + 0.5) * 100 end
AK.settings.offerDelivery = 2

---------------------------------------------------------------------------------------------------
-- Abnahme 1 bis 3: Stallware
---------------------------------------------------------------------------------------------------
for i = 1, 30 do
    clear()
    T.addStable(1, 5, nil, {"WOOL"})
    for _ = 1, 3 do T.addPallet(1, "WOOL", 66) end
    T.hour()
    local c = byWare(1, "WOOL")
    if c == nil or (c.delivery.liters ~= 100 and c.delivery.liters ~= 200) or c.delivery.premium ~= 100 or c.delivery.wareGroup ~= "farm" then
        check(false, "198 l Wolle: 100 oder 200 l, 100 EUR, nie 0 (" .. i .. ": " .. tostring(c and c.delivery.liters) .. "/" .. tostring(c and c.delivery.premium) .. ")")
        break
    end
end
clear()
T.addStable(1, 5, nil, {"EGG"})
T.addPallet(1, "EGG", 300)
T.hour()
local c = byWare(1, "EGG")
check(c ~= nil and c.delivery.liters >= 200 and c.delivery.liters <= 300, "300 l Eier: 200 bis 300 l")
check(c.delivery.premium == round100(c.delivery.liters * 1.2 * 0.3), "Zuschlag = 30 % gerundet: " .. c.delivery.premium)
check(c.delivery.premium <= 400, "nicht mehr als 400")
check(c.delivery.dueMonth == AK.cal.monthNo() + 2 and c.tier == "small", "Stallware: zwei Monate Frist")
clear()
T.addStable(1, 5, nil, {"WOOL"})
T.addPallet(1, "WOOL", 2400)
AK.book.rep[1] = {["station:market"] = 3}
T.hour()
c = byWare(1, "WOOL")
check(c.delivery.premiumPercent == 15 and c.delivery.premium == round100(c.delivery.liters * 1.73 * 0.15) and c.delivery.premium > 400,
    "2.400 l Wolle: Rufpraemie, nicht 30 %")
clear()
T.addStable(1, 5, nil, {"EGG"})
T.addPallet(1, "EGG", 60)
T.hour()
check(byWare(1, "EGG") == nil, "unter 100 l: kein Angebot")

---------------------------------------------------------------------------------------------------
-- Abnahme 7: Stallplatz
---------------------------------------------------------------------------------------------------
clear()
setSold(1, "FLOUR", 20000); setSold(1, "WHEAT", 20000); setSold(1, "BREAD", 20000)
T.hour()
check(#list(1, function(x) return x.delivery.wareGroup == "farm" end) == 0, "Hof ohne Erzeuger: kein Stallplatz")
clear()
setSold(1, "FLOUR", 20000); setSold(1, "WHEAT", 20000)
T.addStable(1, 5, {"MILK"}, {"EGG"}, {MILK = 4000})
T.addPallet(1, "EGG", 500)
T.hour()
check(#list(1, function(x) return x.delivery.wareGroup == "farm" end) == 1, "Hof mit Stall: genau ein Stallangebot")
check(#list(1, function(x) return x.delivery.wareGroup == "field" end) == 2, "die zwei Feldplaetze bleiben")
T.hour()
check(#list(1, function(x) return x.delivery.wareGroup == "farm" end) == 1, "bleibt bei einem")
clear()
AK.settings.offerFarm = 0
T.addStable(1, 5, {"MILK"}, nil, {MILK = 3000})
T.hour()
check(byWare(1, "MILK") == nil, "offerFarm 0: wie bisher, 3.000 l im Stall reichen nicht")
AK.settings.offerFarm = 1

---------------------------------------------------------------------------------------------------
-- Abnahme 6: Sperre je Ware und Monat
---------------------------------------------------------------------------------------------------
clear()
setSold(1, "FLOUR", 20000)
T.hour()
c = byWare(1, "FLOUR")
accept(c)
sell(c.delivery.liters, "FLOUR")
check(c.state == "done", "erfuellt")
setSold(1, "FLOUR", 20000)
for _ = 1, 24 do T.hour() end
check(byWare(1, "FLOUR") == nil, "im selben Monat kein neues Angebot derselben Ware")
check(AK.book.done[1].FLOUR == AK.cal.monthNo(), "gemerkt")
T.month()
setSold(1, "FLOUR", 20000)
T.hour()
check(byWare(1, "FLOUR") ~= nil, "im Folgemonat wieder")
AK.settings.deliveryLockMonths = 0
AK.book.done[1].FLOUR = AK.cal.monthNo()
AK.book.contracts, AK.book.order = {}, {}
T.hour()
check(byWare(1, "FLOUR") ~= nil, "Sperre 0: wie frueher")
AK.settings.deliveryLockMonths = 1
for _ = 1, 4 do T.month() end
check(AK.book.done[1] == nil or AK.book.done[1].FLOUR == nil, "alte Sperren fallen weg")

-- ein nicht angenommenes Angebot sperrt nichts
clear()
setSold(1, "FLOUR", 20000)
T.hour()
AK.dropOffer(byWare(1, "FLOUR"))
T.hour()
check(byWare(1, "FLOUR") ~= nil, "verfallenes Angebot sperrt nicht")

-- auch Abbrechen sperrt
clear()
setSold(1, "FLOUR", 20000)
T.hour()
c = byWare(1, "FLOUR")
accept(c)
AK.runBookAction(1, "cancel", "c" .. c.id, "Anna", 0)
T.hour()
check(byWare(1, "FLOUR") == nil, "gekuendigt sperrt auch")

---------------------------------------------------------------------------------------------------
-- Holz: ganzjaehrig, Menge nach Jahreszeit, mit Sperre
---------------------------------------------------------------------------------------------------
clear()
T.hour()
c = byWare(1, "WOOD")
check(c ~= nil and c.delivery.liters == 4000 and c.delivery.wareGroup == "wood", "Sommer: 4.000 l")
accept(c)
sell(4000, "WOOD")
T.hour()
check(c.state == "done" and byWare(1, "WOOD") == nil, "Holz: hoechstens ein Abschluss im Monat")
clear(10)
T.hour()
check(byWare(1, "WOOD").delivery.liters == 8000, "Winter: 8.000 l")

---------------------------------------------------------------------------------------------------
-- Fabrikware: Praemie hoechstens 4.000, ein Fabrikvertrag je Hof und Monat
---------------------------------------------------------------------------------------------------
local function factory()
    clear()
    T.addFactory(1, {{output = "FURNITURE", amount = 200, cycles = 100}})
    T.addFactory(1, {{output = "CLOTHES", amount = 100, cycles = 100}})
    AK.book.rep[1] = {["station:market"] = 16}
end
factory()
T.hour()
local made = list(1, function(x) return x.delivery.wareGroup == "factory" end)
check(#made == 1, "ein Fabrikangebot, nicht zwei")
c = made[1]
check(c.delivery.liters == (c.delivery.fillType == "FURNITURE" and 10000 or 5000), "halbe Monatserzeugung: " .. c.delivery.liters)
check(c.delivery.premium <= 4000, "Deckel 4.000: " .. c.delivery.premium)
-- Abnahme 4: 20.000 l Moebel je Monat zu 3,10 -> 10.000 l, Zuschlag am Deckel
clear()
T.addFactory(1, {{output = "FURNITURE", amount = 200, cycles = 100}})
AK.book.rep[1] = {["station:market"] = 16}
T.hour()
c = byWare(1, "FURNITURE")
check(c.delivery.liters == 10000 and c.delivery.premium == 4000 and c.delivery.premiumPercent == 13, "10.000 l, 4.000 EUR: " .. c.delivery.premium)
accept(c)
sell(c.delivery.liters, c.delivery.fillType)
T.hour(); T.hour()
check(#list(1, function(x) return x.delivery.wareGroup == "factory" end) == 0, "nach dem Abschluss keines, auch nicht fuer andere Ware")
T.month()
T.hour()
check(#list(1, function(x) return x.delivery.wareGroup == "factory" end) == 1, "im Folgemonat wieder")
clear()
T.addFactory(1, {{output = "FURNITURE", amount = 200, cycles = 100}})
AK.book.rep[1] = {["station:market"] = 16}
AK.settings.factoryPremiumMax = 0
T.hour()
c = list(1, function(x) return x.delivery.wareGroup == "factory" end)[1]
check(c.delivery.premium > 4000 and c.delivery.premiumPercent == 25, "Deckel 0: Prozente wie bisher")
AK.settings.factoryPremiumMax = 4000
T.seconds(1)
check(c.delivery.premium == 4000, "Deckel gilt fuer Angebote sofort")

---------------------------------------------------------------------------------------------------
-- Steine und Salz
---------------------------------------------------------------------------------------------------
clear()
T.addSilo(1, {STONE = 8000, ROADSALT = 8000})
T.hour()
c = byWare(1, "STONE")
check(c ~= nil and c.delivery.wareGroup == "stone" and c.delivery.liters >= 2000 and c.delivery.liters <= 8000, "Steine aus dem Lager")
check(c.delivery.premiumPercent == 10, "Rufpraemie wie Feldware")
check(byWare(1, "ROADSALT").delivery.wareGroup == "field", "Salz im Sommer: nur wie jede Ware aus dem Lager, nicht an die Gemeinde")
clear(11)
T.addSilo(1, {ROADSALT = 20000})     -- billig: unter 100 EUR Zuschlag gaebe es kein Angebot
T.hour()
check(byWare(1, "ROADSALT").delivery.wareGroup == "stone", "Winter: Salz an die Gemeinde")

---------------------------------------------------------------------------------------------------
-- Ein Hof am Anfang verliert nichts: nur Feld und Silo wie in 0.12.0
---------------------------------------------------------------------------------------------------
for i = 1, 20 do
    clear()
    T.addOwnField(1, 1, 2, {ripe = true})
    setSold(1, "FLOUR", 6000, 3000)
    T.addSilo(1, {WHEAT = 12000})
    T.hour()
    local field = list(1, function(x) return x.delivery.fillType ~= "WOOD" end)
    if #field ~= 2 then check(false, "Anfang: zwei Angebote wie bisher, nicht " .. #field) break end
    for _, x in ipairs(field) do
        local d = x.delivery
        if d.wareGroup ~= "field" or d.liters < 5000 or d.premium ~= round100(math.floor(d.liters * d.price * d.premiumPercent / 100 + 0.5))
            or d.premiumPercent ~= 10 then
            check(false, "Anfang: Menge und Zuschlag wie bisher (" .. d.fillType .. " " .. d.liters .. "/" .. d.premium .. ")")
        end
    end
end

---------------------------------------------------------------------------------------------------
-- Stand 0.12.0 laden: laufende Vertraege und Angebote auf den Euro unveraendert, done leer
---------------------------------------------------------------------------------------------------
clear()
setSold(1, "FLOUR", 20000); setSold(1, "WHEAT", 20000)
T.hour()
local a, b = byWare(1, "FLOUR"), byWare(1, "WHEAT")
accept(a)
sell(1000, "FLOUR")
local before = {a.delivery.premium, a.delivery.premiumPercent, a.delivery.dueMonth, a.delivery.delivered, b.delivery.premium, b.delivery.dueMonth}
check(AK.saveBook("/sg"), "speichern")
-- wie 0.12.0 geschrieben: ohne die neuen Felder
local file, removed = T.files["/sg/auftragsbuch.xml"], 0
for key in pairs(file) do
    if string.find(key, "#wareGroup$") or string.find(key, "#special$") or string.find(key, "%.done%(") or string.find(key, "%.groups%(")
        or string.find(key, "contracts%(%d+%)%.value#group$") or string.find(key, "#bonusFix$") or string.find(key, "#notBefore$")
        or string.find(key, "contracts%(%d+%)%.value#months$") or string.find(key, "#ownShop$") then
        file[key] = nil
        removed = removed + 1
    end
end
check(removed > 0, "neue Felder entfernt")
AK.book = AK.newBook()
check(AK.loadBook("/sg"), "laden")
a, b = byWare(1, "FLOUR"), byWare(1, "WHEAT")
check(a.delivery.wareGroup == "" and not a.delivery.special and next(AK.book.done) == nil, "leer: Gruppe, done")
T.hour()
check(a.state == "active" and a.delivery.premium == before[1] and a.delivery.premiumPercent == before[2] and a.delivery.dueMonth == before[3]
    and a.delivery.delivered == before[4], "laufender Vertrag unveraendert")
check(b.delivery.premium == before[5] and b.delivery.dueMonth == before[6], "stehendes Angebot unveraendert")

---------------------------------------------------------------------------------------------------
-- Besondere Angebote
---------------------------------------------------------------------------------------------------
local function make(spec)
    return AK.delivery.addOffer(1, AK.delivery.makeOffer(spec))
end
clear()
check(AK.delivery.makeOffer({fillType = "NIX", liters = 500}) == nil and AK.delivery.makeOffer({fillType = "EGG", liters = 0}) == nil,
    "unbekannte Ware oder Menge 0: nil")
c = AK.delivery.makeOffer({fillType = "BREAD", liters = 500, bonus = 2000, customerName = "Baeckerin", group = "korn:1", chapter = 1,
    revier = "acker", months = 2, stationId = "gibtsnicht"})
check(c ~= nil and c.id == nil and #list(1) == 0, "makeOffer legt nichts an")
check(c.group == "korn:1" and c.chapter == 1 and c.revier == "acker" and c.months == 2 and c.groupBonus == 0 and c.once == false, "Felder aus spec")
check(c.delivery.stationId == "market" and c.delivery.premium == 2000 and c.customerName == "Baeckerin", "Ersatzstelle, feste Praemie")
check(AK.delivery.addOffer(99, c) == nil and AK.delivery.addOffer(1, nil) == nil, "kein Hof oder nil: nil")
c = AK.delivery.addOffer(1, c)
check(c ~= nil and c.id ~= nil and c.createdMonth == AK.book.monthNo and c.forFarmId == 1 and c.delivery.special and c.group == "korn:1" and c.delivery.dueMonth == AK.cal.monthNo() + 2,
    "angelegt")
-- eigene Plaetze: gewoehnliche Angebote und Grenzen merken nichts davon
setSold(1, "FLOUR", 20000); setSold(1, "WHEAT", 20000)
T.hour()
check(#list(1, function(x) return not x.delivery.special and x.delivery.fillType ~= "WOOD" end) == 2, "zwei gewoehnliche Angebote daneben")
AK.settings.maxActiveDeliveries = 0
check(AK.getActions(c, 1)[1].off == nil, "besondere zaehlen nicht gegen die Grenze")
AK.settings.maxActiveDeliveries = 3
accept(c)
sell(500, "BREAD")
T.seconds(1)
check(c.state == "done" and T.sumPaid(1) == 2000, "Praemie 2.000")
local ok, sum = AK.groupDone(1, "korn:1")
check(ok and sum == 2000, "Gruppe fertig")

-- Gruppe mit drei Teilen: erst wenn alle erfuellt sind
clear()
local one = make({fillType = "BREAD", liters = 100, bonus = 1000, group = "paket:1", chapter = 1})
local two = make({fillType = "EGG", liters = 100, bonus = 500, group = "paket:1", chapter = 2})
accept(one); accept(two)
sell(100, "BREAD")
ok = AK.groupDone(1, "paket:1")
check(not ok, "noch ein Teil offen")
sell(100, "EGG")
ok, sum = AK.groupDone(1, "paket:1")
check(ok and sum == 1500, "beide: " .. sum)
clear()
one = make({fillType = "BREAD", liters = 100, bonus = 1000, group = "paket:2"})
two = make({fillType = "EGG", liters = 100, bonus = 500, group = "paket:2"})
accept(one)
sell(100, "BREAD")
AK.dropOffer(two)
check(not AK.groupDone(1, "paket:2"), "ein Teil verfallen: Gruppe nicht fertig")
check(select(1, AK.groupDone(1, "gibtsnicht")) == false, "unbekannte Gruppe")

-- Frist eines besonderen Vertrags: endet ohne Rufverlust, anteilig
clear()
c = make({fillType = "BREAD", liters = 1000, bonus = 1000, group = "g", chapter = 1, months = 1})
accept(c)
sell(500, "BREAD")
local rep = AK.book.rep[1] and AK.book.rep[1]["station:market"] or 0
T.month(); T.month()
check(c.state == "ended" and T.sumPaid(1) == 500, "Frist vorbei: endet, halbe Praemie")
check((AK.book.rep[1] and AK.book.rep[1]["station:market"] or 0) >= rep, "kein Rufverlust")
check(not AK.groupDone(1, "g"), "beendet ist nicht erfuellt")

-- nie zwei Vertraege fuer denselben Liter
clear()
setSold(1, "BREAD", 20000)
T.hour()
local normal = byWare(1, "BREAD")
accept(normal)
c = make({fillType = "BREAD", liters = 1000, bonus = 500})
accept(c)
local need = normal.delivery.liters
sell(need - 100, "BREAD")
check(normal.delivery.delivered == need - 100 and c.delivery.delivered == 0, "erst der gewoehnliche")
sell(400, "BREAD")
check(normal.delivery.delivered == need and c.delivery.delivered == 300, "Rest an den besonderen: " .. c.delivery.delivered)

-- Deckel der Gelegenheit: bonusFix und hoechstens so viel Prozent
clear()
c = make({fillType = "BREAD", liters = 1000, bonusFix = 12000, bonusCapShare = 60, occasion = "lkw"})
check(c.delivery.premium == 700 and c.occasion == "lkw", "60 % von 1.200 = 700 (gerundet): " .. c.delivery.premium)
clear()
c = make({fillType = "BREAD", liters = 10000, bonusFix = 6000, bonusCapShare = 100, occasion = "x"})
check(c.delivery.premium == 6000, "unter dem Deckel: fester Wert")

-- Hofladen: nur eigene Verkaufsstellen
clear()
c = make({fillType = "EGG", liters = 300, bonus = 800, ownShop = true, customerName = "Laden"})
check(c ~= nil and c.delivery.stationId == "shop" and c.ownShop and c.customer == "station:shop", "am eigenen Laden")
check(AK.delivery.addOffer(2, AK.delivery.makeOffer({fillType = "EGG", liters = 300, ownShop = true})) == nil, "Hof ohne Laden: nil")
accept(c)
T.hour()
check(c.state == "active", "bleibt")
sell(300, "EGG", market)
check(c.delivery.delivered == 0, "Verkauf am Markt zaehlt nicht")
sell(300, "EGG", shop)
check(c.state == "done" and T.sumPaid(1) == 800, "am eigenen Laden zaehlt")

-- Winterkunde: erst ab notBefore
clear()
local start = AK.cal.monthNo() + 2
c = make({fillType = "EGG", liters = 200, bonus = 300, notBefore = start, months = 2})
check(c.delivery.dueMonth == start + 2, "Frist ab Beginn")
accept(c)
sell(200, "EGG")
check(c.delivery.delivered == 0, "vorher zaehlt nichts")
T.month(); T.month()
sell(200, "EGG")
check(c.state == "done", "ab dem Monat zaehlt es")

-- Ware gibt es nicht mehr (Mod entfernt): endet still, ohne Strafe
clear()
c = make({fillType = "CHEESE", liters = 1000, bonus = 900})
accept(c)
sell(500, "CHEESE")
c.delivery.fillType = "HM_WEG"
AK.book.rep = {}
T.log = {}
T.hour()
check(c.state == "ended" and c.closeReason == "akb_hm_reason_ware" and T.sumPaid(1) == 500, "endet, halbe Praemie")
check(AK.book.rep[1] == nil or next(AK.book.rep[1]) == nil or AK.book.rep[1]["station:market"] >= 0, "keine Strafe")
check(AK.getContract(c.id) == nil and pcall(AK.trade.getTitle, c), "Name bleibt lesbar")
clear()
c = make({fillType = "CHEESE", liters = 1000, bonus = 900})
c.delivery.fillType = "HM_WEG"
T.hour()
check(AK.getContract(c.id) == nil, "Angebot verschwindet")

return finish()

-- Liefervertraege: Angebote, Bedingungen, Praemie, Ende
local AK = Auftragsketten
local check, finish = T.suite()
T.tradeWorld()
T.fakeBook()
local mill = T.addStation("ps1", "Muehle", {WHEAT = 0.337, FLOUR = 0.69})
T.startWorld()

local function deliveries(state)
    local list = {}
    for _, id in ipairs(AK.book.order) do
        local c = AK.getContract(id)
        if c.kind == "delivery" and (state == nil or c.state == state) then table.insert(list, c) end
    end
    return list
end
local function clear()
    AK.book.contracts, AK.book.order, AK.book.sold, AK.book.rep, AK.book.history = {}, {}, {}, {}, {}
    T.paid, T.farmNews = {}, {}
    g_fieldManager.fields = {}
end
local function setSold(farmId, name, m0, m1, m2)
    AK.book.sold[farmId] = AK.book.sold[farmId] or {}
    AK.book.sold[farmId][name] = {month0 = m0, month1 = m1 or 0, month2 = m2 or 0}
end
local function key(c) return "c" .. c.id end
local function button(c, farmId)
    local list = AK.getActions(c, farmId)
    return list[1], #list
end

---------------------------------------------------------------------------------------------------
-- Welche Ware, wie viel
---------------------------------------------------------------------------------------------------

check(#deliveries() == 0, "nichts verkauft, nichts auf dem Feld: kein Angebot")
T.addOwnField(1, 1, 2, {sown = true})
T.addOwnField(2, 2, 2, {ripe = true})
T.addOwnField(3, 1, 0.5, {ripe = true})
T.hour()
check(#deliveries() == 1 and deliveries()[1].forFarmId == 2, "nur reife oder gerade geerntete eigene Felder, und genug Flaeche")
clear()
T.addOwnField(1, 1, 2, {cut = true})
T.hour()
local c = deliveries()[1]
check(#deliveries() == 1 and c.forFarmId == 1 and c.delivery.fillType == "WHEAT", "gerade geerntet: Angebot fuer diese Frucht")
check(c.delivery.liters == 12000 and c.tier == "small", "2 ha: 12.000 Liter, klein")
check(c.state == "offer" and c.farmId == 0 and not c.shared and c.customer == "station:ps1" and c.customerName == "Muehle"
    and c.delivery.stationId == "ps1" and #c.steps == 0, "Angebot vollstaendig")
check(c.delivery.dueMonth == 1 and c.offerUntil == 1, "klein: Frist und Angebot bis Ende des naechsten Monats")
T.hour()
check(#deliveries() == 1, "dieselbe Ware nicht zweimal")

for _ = 1, 40 do
    clear()
    setSold(1, "FLOUR", 20000, 15000, 5000)
    T.hour()
    c = deliveries()[1]
    if c.delivery.liters < 20000 or c.delivery.liters > 40000 or c.delivery.liters % 1000 ~= 0 or c.tier ~= "medium" or c.delivery.dueMonth ~= 2 then
        check(false, "Menge zwischen halb und ganz verkauft, volle 1.000, mittel: Ende uebernaechster Monat")
    end
end
clear()
setSold(1, "FLOUR", 1999)
T.hour()
check(#deliveries() == 0, "unter 2.000 Litern verkauft: kein Angebot")
setSold(1, "FLOUR", 700, 700, 700)
T.hour()
check(#deliveries() == 1 and deliveries()[1].delivery.liters == 5000, "2.100 Liter in 3 Monaten: kleinste Menge 5.000")
clear()
setSold(1, "FLOUR", 900000)
T.hour()
check(deliveries()[1].delivery.liters == 50000 and deliveries()[1].tier == "medium", "Neukunde: hoechstens ein mittlerer Vertrag")

-- zwei Angebote je Hof, jede Ware einmal, mehr nicht
clear()
setSold(1, "FLOUR", 20000)
setSold(1, "WHEAT", 20000)
setSold(1, "BREAD", 20000)
T.hour()
check(#deliveries() == 2, "Brot nimmt niemand, sonst je Ware ein Angebot")
local bakery = T.addStation("ps2", "Baeckerei", {BREAD = 1.2, WHEAT = 0.2})
T.hour()
check(#deliveries() == 2, "hoechstens zwei Angebote je Hof")

---------------------------------------------------------------------------------------------------
-- Welche Stelle
---------------------------------------------------------------------------------------------------

clear()
setSold(1, "WHEAT", 20000)
for _ = 1, 20 do
    AK.book.contracts, AK.book.order = {}, {}
    T.hour()
    if deliveries()[1].customer ~= "station:ps1" then check(false, "nie eine Stelle, die trotz Praemie viel schlechter zahlt") end
end
bakery.prices[1] = 0.32
local seen = {}
for _ = 1, 40 do
    AK.book.contracts, AK.book.order = {}, {}
    T.hour()
    seen[deliveries()[1].customer] = true
end
check(seen["station:ps1"] and seen["station:ps2"], "aehnlicher Preis: beide Stellen kommen vor")
T.removeStation(bakery)

local function noOffer(msg)
    AK.book.contracts, AK.book.order = {}, {}
    T.hour()
    check(#deliveries() == 0, msg)
end
mill.missions = {{fillTypeIndex = 1, farmId = 1}}
noOffer("laufender Ernteauftrag des Hofs mit dieser Ware an dieser Stelle: kein Angebot")
mill.missions = {{fillTypeIndex = 1, farmId = 2}, {fillTypeIndex = 5, farmId = 1}, {fillTypeIndex = 1}}
T.hour()
check(#deliveries() == 1, "Ernteauftrag eines anderen Hofs, anderer Ware oder nur angeboten: stoert nicht")
mill.missions = {{fillTypeIndex = 1, farmId = 1}}
T.hour()
check(#deliveries() == 0, "Ernteauftrag danach angenommen: das Angebot verschwindet")
mill.missions = {}
mill.owningPlaceable.owner = 3
noOffer("Stelle gehoert einem Hof: kein Angebot")
mill.owningPlaceable.owner = 0
mill.hideFromPricesMenu = true
noOffer("Stelle steht nicht im Preismenue: kein Angebot")
mill.hideFromPricesMenu = nil
FS25_ServerRules = {ServerRulesRoles = {getRoleOfFarm = function() return {} end, getMode = function() return "block" end,
    canSell = function(role, index) return index ~= 1 end}}
noOffer("die Hof-Rolle verbietet den Verkauf: kein Angebot")
FS25_ServerRules = nil
AK.settings.bookDelivery = false
noOffer("Lieferungen abgeschaltet: kein Angebot")
AK.settings.bookDelivery = true
AK.settings.enabled = false
noOffer("Mod abgeschaltet: kein Angebot")
AK.settings.enabled = true

---------------------------------------------------------------------------------------------------
-- Praemie: die vier Zeilen aus dem Bauplan
---------------------------------------------------------------------------------------------------

local function offer(fillType, liters, price, farmId)
    local tier = liters <= 15000 and "small" or liters <= 50000 and "medium" or "large"
    return AK.getContract(AK.addContract({kind = "delivery", state = "offer", forFarmId = farmId or 1, customer = "station:ps1", customerName = "Muehle",
        tier = tier, offerUntil = AK.cal.monthNo() + 1, delivery = {stationId = "ps1", fillType = fillType, liters = liters, price = price}}))
end
for _, t in ipairs({{"WHEAT", 12000, 0.337, 400, 800, 1000}, {"WHEAT", 30000, 0.337, 1000, 2000, 2500},
    {"WHEAT", 90000, 0.337, 3000, 6100, 7600}, {"FLOUR", 20000, 0.69, 1400, 2800, 3500}}) do
    clear()
    c = offer(t[1], t[2], t[3])
    for i, points in ipairs({0, 8, 16}) do
        AK.book.rep[1] = {["station:ps1"] = points}
        T.seconds(1)
        check(c.delivery.premium == t[3 + i] and AK.calcSums(c, 1).bonus == t[3 + i],
            string.format("%s %d l, Ruf %d: Praemie %d", t[1], t[2], points, t[3 + i]))
    end
    check(c.delivery.dueMonth == AK.cal.monthNo() + (t[2] <= 15000 and 2 or 3), "Vertrauter: ein Monat mehr Zeit")
end

-- der Ruf macht die Menge groesser
for _, t in ipairs({{0, 12000}, {3, 12000}, {8, 18000}, {16, 24000}}) do
    clear()
    T.addOwnField(1, 1, 2, {ripe = true})
    AK.book.rep[1] = {["station:ps1"] = t[1]}
    T.hour()
    check(deliveries()[1].delivery.liters == t[2], string.format("Ruf %d: %d Liter", t[1], t[2]))
end
clear()
setSold(1, "FLOUR", 900000)
AK.book.rep[1] = {["station:ps1"] = 16}
T.hour()
check(deliveries()[1].delivery.liters == 150000 and deliveries()[1].tier == "large", "nie mehr als 150.000 Liter")

---------------------------------------------------------------------------------------------------
-- Knoepfe und Annehmen
---------------------------------------------------------------------------------------------------

clear()
c = offer("FLOUR", 20000, 0.69)
T.seconds(1)
local b, n = button(c, 1)
check(n == 1 and b.id == "accept" and b.arg == 0 and b.off == nil, "Angebot: Annehmen")
check(select(2, button(c, 2)) == 0 and select(2, button(c, 0)) == 0, "fremder Hof und Zuschauer: kein Knopf")
check(not AK.runBookAction(2, "accept", key(c), "Ben", 0) and c.state == "offer", "fremder Hof kann nicht annehmen")
local large = offer("WHEAT", 90000, 0.337)
b = button(large, 1)
check(b.off == "akb_off_rep" and b.offArgs[1] == "Muehle" and b.offArgs[2] == 3, "gross: erst ab Bekannt")
AK.book.rep[1] = {["station:ps1"] = 3}
check(button(large, 1).off == nil, "Bekannter darf gross")
AK.book.rep = {}

T.month()
check(c.delivery.dueMonth == AK.cal.monthNo() + 2 and c.state == "offer", "Angebot im naechsten Monat: Frist zaehlt ab jetzt")
check(AK.runBookAction(1, "accept", key(c), "Anna", 0) and c.state == "active" and c.farmId == 1, "angenommen")
local premium, due = c.delivery.premium, c.delivery.dueMonth
AK.book.rep[1] = {["station:ps1"] = 16}
T.seconds(2)
T.month()
check(c.delivery.premium == premium and c.delivery.dueMonth == due, "nach dem Annehmen aendern sich Praemie und Frist nicht mehr")
AK.book.rep = {}
b, n = button(c, 1)
check(n == 1 and b.id == "cancel" and select(2, button(c, 2)) == 0, "laeuft: Kuendigen, nur fuer den eigenen Hof")
T.month()
check(#deliveries("offer") == 0, "Angebot verfaellt nach dem naechsten Monat, ohne Eintrag im Verlauf")
check(AK.book.history[1] == nil and AK.getContract(large.id) == nil, "verfallenes Angebot ist ganz weg")

offer("WHEAT", 12000, 0.337)
local third = offer("BREAD", 12000, 1)
check(AK.runBookAction(1, "accept", key(deliveries("offer")[1]), "Anna", 0), "zweiter Vertrag geht")
b = button(third, 1)
check(b.off == nil, "0.13.0: drei laufende Vertraege erlaubt")
AK.settings.maxActiveDeliveries = 2
b = button(third, 1)
check(b.off == "akb_off_limit" and b.offArgs[1] == 2, "Grenze erreicht")
AK.settings.maxActiveDeliveries = 3
FS25_ServerRules = {ServerRulesRoles = {getRoleOfFarm = function() return {} end, getMode = function() return "block" end, canSell = function() return false end}}
check(button(third, 1).off == "akb_off_role", "Rolle verbietet den Verkauf: grau")
FS25_ServerRules = nil

---------------------------------------------------------------------------------------------------
-- Liefern
---------------------------------------------------------------------------------------------------

local function start(fillType, liters, price)
    clear()
    local new = offer(fillType, liters, price)
    T.seconds(1)
    AK.runBookAction(1, "accept", key(new), "Anna", 0)
    return new
end
local FLOUR = 5
T.money = {}
c = start("FLOUR", 20000, 0.69)
mill:sellFillType(1, 9999, FLOUR)
T.seconds(1)
check(#T.takeNews(1, "akb_farm_deliveryHalf") == 0, "knapp unter der Haelfte: keine Meldung")
mill:sellFillType(1, 1, FLOUR)
T.seconds(2)
mill:sellFillType(1, 100, FLOUR)
T.seconds(2)
local news = T.takeNews(1, "akb_farm_deliveryHalf")
check(#news == 1 and news[1].args[1] == "Muehle", "Haelfte geschafft: genau eine Meldung")
check(#T.paid == 0 and c.state == "active", "noch keine Praemie")
for _ = 1, 30 do mill:sellFillType(1, 1000, FLOUR) end
check(#T.paid == 0 and c.delivery.delivered == 20000, "beim Verkaufen selbst wird nichts gezahlt, gezaehlt wird bis zur Menge")
T.seconds(1)
check(c.state == "done" and #T.paid == 1 and T.paid[1].farmId == 1 and T.paid[1].amount == 1400, "Menge erreicht: Praemie gezahlt")
for _ = 1, 30 do mill:sellFillType(1, 1000, FLOUR); T.seconds(1) end
T.month()
check(#T.paid == 1 and AK.getContract(c.id) == nil, "weiter verkauft: Praemie bleibt bei einmal")
news = T.takeNews(1, "akb_farm_delivered")
check(#news == 1 and news[1].args[1] == "20000" and news[1].args[2] == "Mehl" and news[1].args[3] == "Muehle" and news[1].args[4] == "$1400",
    "Meldung: Lieferung erfuellt")
check(AK.getRep(1, "station:ps1") == 1 and AK.book.history[1][1] == c, "Ruf +1, steht im Verlauf")
local sums = AK.calcSums(c, 1)
check(sums.paid == 1400 and sums.open == 0 and sums.total == 1400 and sums.fixed == 0, "Summen nach dem Ende")
local sold = 0
for _, m in ipairs(T.money) do sold = sold + m.amount end
check(math.abs(sold - (9999 + 1 + 100 + 60000) * 0.69) < 0.01, "der normale Erlos laeuft wie immer, die Praemie steckt nicht darin")

-- krumme Mengen: der letzte Liter fehlt nur durch Rundung
c = start("FLOUR", 20000, 0.69)
for _ = 1, 3 do mill:sellFillType(1, 20000 / 3 - 0.1, FLOUR) end
T.seconds(1)
check(c.state == "done" and c.delivery.delivered == 20000, "Rundung beim Abladen: gilt als geliefert")

-- alles in einer Ladung: nur die Schluss-Meldung
c = start("FLOUR", 20000, 0.69)
mill:sellFillType(1, 25000, FLOUR)
T.seconds(1)
check(#T.takeNews(1, "akb_farm_deliveryHalf") == 0 and #T.takeNews(1, "akb_farm_delivered") == 1, "alles auf einmal: eine Meldung")

---------------------------------------------------------------------------------------------------
-- Ende ohne Erfolg
---------------------------------------------------------------------------------------------------

-- kuendigen
c = start("FLOUR", 20000, 0.69)
AK.book.rep[1] = {["station:ps1"] = 2}
mill:sellFillType(1, 15000, FLOUR)
check(AK.runBookAction(1, "cancel", key(c), "Anna", 0) and c.state == "cancelled" and #T.paid == 0, "gekuendigt: keine Praemie")
check(AK.getRep(1, "station:ps1") == 1 and #T.takeNews(1, "akb_farm_cancelled") == 1, "gekuendigt: Ruf -1, Meldung")

-- alles geliefert und gekuendigt, bevor es gemeldet ist: erfuellt, nicht gekuendigt
c = start("FLOUR", 20000, 0.69)
mill:sellFillType(1, 20000, FLOUR)
local ok, textKey, args = AK.runBookAction(1, "cancel", key(c), "Anna", 0)
check(ok and textKey == "akb_ok_settled" and args[1] == "$1400" and c.state == "done" and T.sumPaid(1) == 1400, "Menge erreicht: die Praemie kommt trotzdem")
T.seconds(2)
check(T.sumPaid(1) == 1400 and #T.takeNews(1, "akb_farm_cancelled") == 0, "genau einmal")

-- ein Ernteauftrag mit derselben Ware an derselben Stelle nimmt die Ladungen zuerst
c = start("FLOUR", 20000, 0.69)
T.seconds(1)
T.progressSent = {}
check(c.delivery.harvest == false, "kein Ernteauftrag, kein Hinweis")
mill.missions = {{fillTypeIndex = 5, farmId = 2}, {fillTypeIndex = 1, farmId = 1}}
T.seconds(2)
check(c.delivery.harvest == false and T.progressSent[c.id] == nil, "anderer Hof oder andere Ware: egal")
mill.missions = {{fillTypeIndex = 5, farmId = 1}}
T.seconds(3)
check(c.delivery.harvest == true and T.progressSent[c.id] == 1, "eigener Ernteauftrag: die Seite warnt, einmal verschickt")
mill.missions = {}
T.seconds(3)
check(c.delivery.harvest == false and T.progressSent[c.id] == 2, "Ernte vorbei: Hinweis weg")

-- Frist
c = start("FLOUR", 12000, 0.69)
AK.book.rep[1] = {["station:ps1"] = 2}
T.month()
check(c.state == "active", "letzter Monat laeuft noch")
T.month()
check(c.state == "missed" and #T.paid == 0 and AK.getRep(1, "station:ps1") == 1, "Frist vorbei: verpasst, keine Praemie, Ruf -1")
check(AK.book.history[1][1] == c, "verpasst steht im Verlauf")

-- Menge in der letzten Sekunde vor dem Monatswechsel erreicht
c = start("FLOUR", 12000, 0.69)
T.month()
mill:sellFillType(1, 12000, FLOUR)
T.month()
check(c.state == "done" and T.sumPaid(1) == 800, "Menge gerade noch vor der Frist erreicht: erfuellt")

-- niemand da
c = start("FLOUR", 12000, 0.69)
AK.book.rep[1] = {["station:ps1"] = 2}
mill:sellFillType(1, 3000, FLOUR)
local asked
T.seen = function(farmId, from, to) asked = {farmId, from, to}; return false end
T.month()
T.month()
T.seen = nil
check(c.state == "ended" and c.closeReason == "akb_reason_away" and AK.getRep(1, "station:ps1") == 2, "niemand da: ohne Schuld beendet")
check(asked[1] == 1 and asked[2] == c.acceptedMonth + 1 and asked[3] == c.delivery.dueMonth, "gefragt wird ab dem Monat nach dem Annehmen")
check(T.sumPaid(1) == 200 and c.bonus == 200, "ein Viertel geliefert: ein Viertel der Praemie")

-- Stelle verschwindet oder wird gekauft
c = start("FLOUR", 20000, 0.69)
AK.book.rep[1] = {["station:ps1"] = 2}
mill:sellFillType(1, 10000, FLOUR)
T.removeStation(mill)
T.hour()
check(c.state == "ended" and c.closeReason == "akb_reason_station" and T.sumPaid(1) == 700 and AK.getRep(1, "station:ps1") == 2,
    "Stelle gibt es nicht mehr: ohne Schuld beendet, Praemie anteilig")
table.insert(T.stations, mill)
c = start("FLOUR", 20000, 0.69)
mill.owningPlaceable.owner = 2
T.hour()
check(c.state == "ended" and c.closeReason == "akb_reason_stationOwned" and #T.paid == 1 and T.paid[1].amount == 0, "Stelle verkauft: beendet")
mill.owningPlaceable.owner = 0

-- Hof geloescht
c = start("FLOUR", 20000, 0.69)
mill:sellFillType(1, 10000, FLOUR)
local open = offer("WHEAT", 12000, 0.337)
local foreign = offer("WHEAT", 12000, 0.337, 2)
local farm = T.farms[1]
T.farms[1] = nil
g_messageCenter:publish(MessageType.FARM_DELETED, 1)
check(c.state == "ended" and c.closeReason == "akb_reason_farm" and #T.paid == 0, "Hof geloescht: Vertrag zu, nichts gezahlt")
check(AK.getContract(open.id) == nil and AK.getContract(foreign.id) == foreign and AK.book.sold[1] == nil, "Angebote des Hofs weg, andere bleiben")
T.farms[1] = farm

-- abgeschaltet: Angebote weg, laufende gehen normal zu Ende
c = start("FLOUR", 20000, 0.69)
open = offer("WHEAT", 12000, 0.337)
AK.settings.bookDelivery = false
T.hour()
check(AK.getContract(open.id) == nil and c.state == "active", "abgeschaltet: Angebot weg, Vertrag laeuft")
mill:sellFillType(1, 20000, FLOUR)
T.seconds(1)
check(c.state == "done" and T.sumPaid(1) == 1400, "abgeschaltet: laufender Vertrag wird bezahlt")
AK.settings.bookDelivery = true

---------------------------------------------------------------------------------------------------
-- Verkaufsmengen der letzten drei Monate
---------------------------------------------------------------------------------------------------

clear()
mill:sellFillType(1, 100, FLOUR)
T.month()
mill:sellFillType(1, 200, FLOUR)
T.month()
mill:sellFillType(1, 300, FLOUR)
local s = AK.book.sold[1].FLOUR
check(s.month0 == 300 and s.month1 == 200 and s.month2 == 100, "drei Monate getrennt gezaehlt")
T.month()
s = AK.book.sold[1].FLOUR
check(s.month0 == 0 and s.month1 == 300 and s.month2 == 200, "der aelteste Monat faellt heraus")
T.month()
T.month()
check(AK.book.sold[1].FLOUR == nil, "drei Monate nichts verkauft: Eintrag weg")

-- alle Felder des Vertrags stehen in der gemeinsamen Liste, sonst gehen sie beim Speichern verloren
c = start("FLOUR", 20000, 0.69)
for _, pair in ipairs({{c, "contract"}, {c.delivery, "delivery"}}) do
    local known = {}
    for _, f in ipairs(AK.SCHEMA[pair[2]]) do known[f.name] = true end
    for name in pairs(pair[1]) do check(known[name], "Feld steht in AK.SCHEMA." .. pair[2] .. ": " .. name) end
end

return finish()

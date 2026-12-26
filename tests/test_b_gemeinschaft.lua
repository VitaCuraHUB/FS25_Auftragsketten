-- Vertraege fuer mehrere Hoefe: Gemeinschafts-Ernte und Gemeinschafts-Lieferung
local AK = Auftragsketten
local check, finish = T.suite()
T.tradeWorld()
T.fakeBook()
local mill = T.addStation("ps1", "Muehle", {WHEAT = 0.337, FLOUR = 0.69})
local FLOUR = 5
AK.settings = nil
local multi, multiCalls = nil, {}
AK.buildMultiOffer = function(tier, opts)
    table.insert(multiCalls, {tier = tier, opts = opts})
    return multi ~= nil and multi(tier) or nil
end
T.startWorld()

local function shared(isDelivery)
    local list = {}
    for _, id in ipairs(AK.book.order) do
        local c = AK.getContract(id)
        if c.shared and (c.kind == "delivery") == isDelivery then table.insert(list, c) end
    end
    return list
end
local function clear()
    AK.book.contracts, AK.book.order, AK.book.sold, AK.book.rep, AK.book.history = {}, {}, {}, {}, {}
    AK.book.done = {}   -- 0.13.0: Sperre je Ware und Monat (test_e_kunden)
    T.paid, T.farmNews, T.allNews, multiCalls = {}, {}, {}, {}
    multi = nil
end
local function setSold(farmId, name, liters)
    AK.book.sold[farmId] = AK.book.sold[farmId] or {}
    AK.book.sold[farmId][name] = {month0 = liters, month1 = 0, month2 = 0}
end
local function act(farmId, action, c, arg, name)
    return AK.runBookAction(farmId, action, "c" .. c.id, name or ("Spieler" .. farmId), arg or 0)
end
local function sharesOf(c, pool)
    local byFarm, sum = {}, 0
    for _, s in ipairs(AK.splitBonus(c, pool)) do byFarm[s.farmId] = s.amount; sum = sum + s.amount end
    return byFarm, sum
end

---Grossauftrag wie aus ABOffers.lua, fields = Liste {Hektar, Lohn}
local function buildMulti(fields, tier, bonusPercent)
    local steps, ha = {}, 0
    for i, f in ipairs(fields) do
        g_fieldManager.fields[i] = Field.new(i, 0, 0, f[1], true)
        steps[i] = {type = "harvestMission", types = "harvestMission", fieldId = i, group = 1, state = "ready", pay = f[2]}
        ha = ha + f[1]
    end
    return {kind = "multi", state = "offer", customer = "npc:FARMER", customerName = "Bauer Otto", fruit = "WHEAT", areaHa = ha, tier = tier or "medium",
        payFactor = 1, bonusPercent = bonusPercent or 35, steps = steps}
end
local function offerMulti(fields, tier, bonusPercent)
    clear()
    multi = function() multi = nil; return buildMulti(fields, tier, bonusPercent) end
    T.setOnline({1, 2})
    T.hour()
    return shared(false)[1]
end
local function setPaid(c, index) c.steps[index].state = "paid" end

---------------------------------------------------------------------------------------------------
-- Angebote nur, wenn zwei Hoefe da sind
---------------------------------------------------------------------------------------------------

local FIVE = {{5, 15430}, {5, 15430}, {5, 15430}}
local function fill(online, common)
    clear()
    multi = function(tier) return tier == "small" and buildMulti(FIVE, "small") or nil end
    setSold(1, "FLOUR", 20000)
    setSold(common or 2, "FLOUR", 20000)
    T.setOnline(online)
    T.hour()
    return #shared(false), #shared(true)
end
local nMulti, nDelivery = fill({1})
check(nMulti == 0 and nDelivery == 0 and #multiCalls == 0, "ein Hof da: nichts Gemeinsames")
nMulti, nDelivery = fill({1, 1, 0})
check(nMulti == 0 and nDelivery == 0, "zwei Spieler desselben Hofs und ein Zuschauer: nichts Gemeinsames")
nMulti, nDelivery = fill({1, 2})
check(nMulti == 1 and nDelivery == 1, "zwei Hoefe da: eine Ernte, eine Lieferung")
check(multiCalls[1].tier == "medium" and multiCalls[2].tier == "small" and #multiCalls == 2, "mittlere Groesse zuerst, sonst eine andere")
check(multiCalls[1].opts.type == "harvestMission" and multiCalls[1].opts.minFields == 3 and multiCalls[1].opts.maxFields == 4,
    "nur Ernten, 3 oder 4 Felder")
check(#T.allNews == 2 and T.allNews[1].key == "akb_all_shared" and T.allNews[1].args[1] == "@akb_name_sharedMulti|3"
    and T.allNews[2].args[1] == "@akb_name_sharedDelivery|Mehl", "beide werden allen gemeldet")
T.hour()
check(#shared(false) == 1 and #shared(true) == 1 and #T.allNews == 2, "nicht mehr als je eins gleichzeitig")
nMulti, nDelivery = fill({1, 2}, 3)
check(nDelivery == 0, "Ware, die nur ein anwesender Hof hat: keine Lieferung")
AK.settings.bookShared = false
nMulti, nDelivery = fill({1, 2})
check(nMulti == 0 and nDelivery == 0, "abgeschaltet: nichts")
AK.settings.bookShared = true
AK.settings.bookDelivery = false
nMulti, nDelivery = fill({1, 2})
check(nMulti == 1 and nDelivery == 0, "nur Lieferungen abgeschaltet: Ernte bleibt")
AK.settings.bookDelivery = true
fill({1, 2})
AK.settings.bookShared = false
T.hour()
check(#shared(false) == 0 and #shared(true) == 0, "nachtraeglich abgeschaltet: offene Angebote verschwinden")
AK.settings.bookShared = true

---------------------------------------------------------------------------------------------------
-- Gemeinschafts-Ernte: Beispiel aus dem Bauplan, 3 x 5 ha, Hof 1 zwei Felder, Hof 2 eins
---------------------------------------------------------------------------------------------------

local c = offerMulti(FIVE)
check(c.shared and c.farmId == 0 and c.state == "offer" and #c.parties == 0, "Angebot fuer alle")
local sums = AK.calcSums(c, 0)
check(AK.getSharedBonus(c) == 20800 and AK.getSharedExtra(c) == 4600 and sums.total == 46290 + 20800, "35 % = 16.200, Zuschlag 4.600")
check(act(1, "take", c, 1, "Anna") and c.state == "active" and c.acceptedBy == "Anna" and c.acceptedMonth == AK.cal.monthNo(), "erstes Feld: Vertrag beginnt")
check(c.steps[1].farmId == 1 and c.steps[1].by == "Anna" and c.steps[1].useLease == false, "Feld 1 gehoert Hof 1")
local ok, reason = act(2, "take", c, 1)
check(not ok and #c.parties == 1, "vergebenes Feld bekommt kein zweiter Hof")
AK.getActions = function() return {{id = "take", arg = 1}, {id = "take", arg = 2}, {id = "takeLease", arg = 3}} end
ok, reason = act(2, "take", c, 1)
check(not ok and reason == "akb_off_otherFarm" and #c.parties == 1, "Uebernehmen abgelehnt: Hof wird nicht eingetragen")
check(act(1, "take", c, 2) and #c.parties == 1, "zweites Feld: Hof steht nur einmal in der Liste")
check(act(2, "takeLease", c, 3, "Ben") and c.steps[3].useLease == true, "mit Leihgeraeten")
check(#c.parties == 2 and c.parties[1].farmId == 1 and c.parties[2].farmId == 2 and c.parties[2].joinedBy == "Ben", "beide Hoefe beteiligt")
check(#T.takeNews(1, "akb_farm_accepted") == 1 and #T.takeNews(2, "akb_farm_accepted") == 1, "eine Meldung je Hof")
setPaid(c, 1)
local rev = c.rev
T.seconds(1)
check(c.parties[1].amount == 5 and c.parties[1].pay == 15430 and c.parties[2].amount == 0 and c.rev == rev + 1, "fertiges Feld steht beim Hof")
T.seconds(3)
check(c.rev == rev + 1, "ohne Aenderung geht nichts raus")
setPaid(c, 2)
setPaid(c, 3)
AK.closeContract(c, "done", "")
check(T.sumPaid(1) == 13900 and T.sumPaid(2) == 6900 and c.bonus == 20800, "Hof 1: 10.800 + 3.100, Hof 2: 5.400 + 1.500")
check(c.parties[1].share == 13900 and c.parties[2].share == 6900 and c.parties[1].amount == 10 and c.parties[1].pay == 30860, "Anteile stehen im Vertrag")
local news = T.takeNews(1, "akb_farm_sharedDone")
check(#news == 1 and news[1].args[1] == "@akb_name_sharedMulti|3" and news[1].args[2] == "$13900", "Meldung mit eigenem Anteil")
check(AK.getRep(1, "npc:FARMER") == 2 and AK.getRep(2, "npc:FARMER") == 2, "Ruf +2 fuer beide")

-- ein Hof verpasst sein Feld
c = offerMulti(FIVE)
AK.book.rep[2] = {["npc:FARMER"] = 3}
act(1, "take", c, 1)
act(1, "take", c, 2)
act(2, "takeLease", c, 3)
setPaid(c, 1)
setPaid(c, 2)
c.steps[3].state = "missed"
check(AK.getSharedBonus(c) == 10800, "Feld verloren: sein Bonus und der Zuschlag fehlen")
AK.closeContract(c, "done", "")
check(T.sumPaid(1) == 10800 and T.sumPaid(2) == 0, "der andere Hof behaelt seinen Bonus")
check(AK.getRep(1, "npc:FARMER") == 2 and AK.getRep(2, "npc:FARMER") == 2, "Ruf: +2 fuer den einen, -1 fuer den anderen")
check(c.parties[2].share == 0 and c.parties[1].share == 10800, "Anteile stimmen")

-- ein Feld hat niemand uebernommen
c = offerMulti(FIVE)
act(1, "take", c, 1)
setPaid(c, 1)
c.steps[2].state, c.steps[3].state = "missed", "missed"
AK.closeContract(c, "done", "")
check(T.sumPaid(1) == 5400 and AK.getRep(1, "npc:FARMER") == 2, "freie Felder verfallen: niemand hat Schuld, kein Zuschlag")

-- Feld ohne Schuld verloren (der Besitzer hat selbst geerntet)
c = offerMulti(FIVE)
AK.book.rep[2] = {["npc:FARMER"] = 3}
act(1, "take", c, 1)
act(1, "take", c, 2)
act(2, "takeLease", c, 3)
setPaid(c, 1)
setPaid(c, 2)
c.steps[3].state = "skipped"
check(#c.parties == 2, "beide Hoefe dabei")
AK.closeContract(c, "done", "")
check(T.sumPaid(1) == 10800 and T.sumPaid(2) == 0 and AK.getRep(2, "npc:FARMER") == 3, "ohne Schuld verloren: kein Bonus dafuer, Ruf bleibt")

-- Hof mit fertigem Feld geloescht
c = offerMulti(FIVE)
act(1, "take", c, 1)
act(2, "take", c, 2)
act(1, "takeLease", c, 3)
for i = 1, 3 do setPaid(c, i) end
local gone = T.farms[2]
T.farms[2] = nil
g_messageCenter:publish(MessageType.FARM_DELETED, 2)
AK.closeContract(c, "done", "")
check(T.sumPaid(1) == 10800 and #T.paid == 1 and c.bonus == 10800, "Hof geloescht: sein Bonus geht nicht an die anderen")
T.farms[2] = gone

-- Obergrenze fuer den Bonus
c = offerMulti({{15, 41250}, {15, 41250}, {15, 41250}}, "large", 50)
local field = AK.getSharedFieldBonus(c, c.steps[1])
check(field == 13300 and 3 * field <= 40000 and AK.getSharedExtra(c) == 12400, "grosse Felder: zusammen hoechstens 40.000, dazu der Zuschlag")

---------------------------------------------------------------------------------------------------
-- Aufteilen: Summe der Anteile = Topf, nie negativ
---------------------------------------------------------------------------------------------------

math.randomseed(7)
local bad = 0
for _ = 1, 500 do
    local parties = {}
    for farmId = 1, math.random(1, 6) do parties[farmId] = {farmId = farmId, amount = math.random(0, 3) * math.random() * 10000} end
    parties[1].amount = parties[1].amount + 1
    local pool = math.random(0, 60) * 100
    local byFarm, sum = sharesOf({kind = "delivery", parties = parties}, pool)
    if math.abs(sum - pool) > 0.001 then bad = bad + 1 end
    for farmId, amount in pairs(byFarm) do
        if amount < 0 or (parties[farmId].amount == 0 and amount > 0) then bad = bad + 1 end
    end
end
check(bad == 0, "500 zufaellige Lieferungen: Summe stimmt, wer nichts bringt, bekommt nichts")
for _ = 1, 500 do
    local fields = {}
    for i = 1, math.random(3, 4) do fields[i] = {0.5 + math.random() * 20, math.random(500, 6000) * 10} end
    c = AK.fillFields(buildMulti(fields, "medium", ({25, 35, 50})[math.random(1, 3)]), "contract")
    for farmId = 1, 3 do table.insert(c.parties, AK.fillFields({farmId = farmId}, "party")) end
    for _, step in ipairs(c.steps) do
        step.farmId = math.random(1, 3)
        step.state = math.random() < 0.8 and "paid" or "missed"
    end
    local pool = AK.getSharedBonus(c)
    local byFarm, sum = sharesOf(c, pool)
    if math.abs(sum - pool) > 0.001 then bad = bad + 1 end
    for _, amount in pairs(byFarm) do if amount < 0 then bad = bad + 1 end end
    local _, none = sharesOf(c, 0)
    if none ~= 0 then bad = bad + 1 end
end
check(bad == 0, "500 zufaellige Ernten: Summe stimmt, nie negativ")
check(#AK.splitBonus({kind = "delivery", parties = {}}, 1000) == 0, "niemand beteiligt: leere Liste")

---------------------------------------------------------------------------------------------------
-- Gemeinschafts-Lieferung
---------------------------------------------------------------------------------------------------

AK.getActions = function(contract, farmId) return AK.kindHandlers[contract.kind].getActions(contract, farmId) end
local function offerDelivery(online)
    clear()
    for farmId = 1, 3 do setSold(farmId, "FLOUR", 20000) end
    T.setOnline(online or {1, 2})
    T.hour()
    return shared(true)[1]
end
for _ = 1, 30 do
    c = offerDelivery()
    local liters = c.delivery.liters
    if liters < 30000 or liters > 60000 or liters % 1000 ~= 0 then check(false, "Menge: Summe der beiden Hoefe mal 1,5") end
end
check(c.forFarmId == 0 and c.customer == "station:ps1" and c.delivery.premiumPercent == 15 and #c.steps == 0, "fuer alle, 15 %")
check(c.delivery.dueMonth == AK.cal.monthNo() + 2 and AK.calcSums(c, 0).bonus == c.delivery.premium, "Frist und Summe")
for _, id in ipairs(AK.book.order) do
    local own = AK.getContract(id)
    check(own.shared or own.delivery.fillType ~= "FLOUR", "dieselbe Ware an derselben Stelle nicht noch einmal fuer einen Hof")
end

-- feste Zahlen: 30.000 Liter Mehl zu 0,69
local function startDelivery(farms)
    c = offerDelivery()
    c.delivery.liters, c.delivery.price = 30000, 0.69
    T.seconds(1)
    for _, farmId in ipairs(farms) do act(farmId, "join", c) end
    T.paid, T.farmNews, AK.book.rep = {}, {}, {}
    return c
end
c = startDelivery({})
check(AK.getActions(c, 1)[1].id == "join" and #AK.getActions(c, 0) == 0, "Mitmachen, nicht fuer Zuschauer")
mill:sellFillType(1, 5000, FLOUR)
check(c.delivery.delivered == 0 and c.state == "offer", "vor dem Mitmachen zaehlt nichts")
ok, reason = act(1, "join", c, 0, "Anna")
for name in pairs(c.parties[1]) do
    local known = false
    for _, f in ipairs(AK.SCHEMA.party) do known = known or f.name == name end
    check(known, "Feld steht in AK.SCHEMA.party: " .. name)
end
check(ok and reason == "akb_ok_joined" and c.state == "active" and c.acceptedBy == "Anna" and c.delivery.premium == 3100, "erster Hof: Vertrag beginnt")
check(AK.getActions(c, 1)[1].id == "cancel" and AK.getActions(c, 3)[1].id == "join" and not act(1, "join", c), "nur einmal mitmachen, andere noch dazu")
check(select(2, act(1, "join", c)) == "akb_err_already", "zweiter Spieler des Hofs: hat schon jemand gemacht")
mill:sellFillType(2, 5000, FLOUR)
check(c.delivery.delivered == 0, "Verkauf eines Hofs, der nicht mitmacht, zaehlt nicht")
FS25_ServerRules = {ServerRulesRoles = {getRoleOfFarm = function() return {} end, getMode = function() return "block" end, canSell = function() return false end}}
check(AK.getActions(c, 2)[1].off == "akb_off_role", "Rolle verbietet den Verkauf: grau")
FS25_ServerRules = nil
act(2, "join", c)
act(3, "join", c)
mill:sellFillType(1, 20000, FLOUR)
T.seconds(1)
check(#T.takeNews(1, "akb_farm_deliveryHalf") == 1 and #T.takeNews(3, "akb_farm_deliveryHalf") == 1, "Haelfte: Meldung an alle Beteiligten")
mill:sellFillType(2, 40000, FLOUR)
check(c.parties[1].amount == 20000 and c.parties[2].amount == 10000 and c.delivery.delivered == 30000, "gezaehlt wird nur bis zur Menge")
T.seconds(1)
check(c.state == "done" and T.sumPaid(1) == 2100 and T.sumPaid(2) == 1000 and T.sumPaid(3) == 0, "3.100 nach Litern geteilt")
T.seconds(3)
check(#T.paid == 3 and c.parties[1].share == 2100 and c.parties[2].share == 1000 and c.parties[3].share == 0, "genau einmal gezahlt")
check(AK.getRep(1, "station:ps1") == 2 and AK.getRep(2, "station:ps1") == 2 and AK.getRep(3, "station:ps1") == 0, "Ruf nur fuer die, die geliefert haben")
check(#T.takeNews(1, "akb_farm_delivered") == 0 and T.takeNews(2, "akb_farm_sharedDone")[1].args[2] == "$1000"
    and #T.takeNews(3, "akb_farm_sharedDone") == 1, "Meldung mit eigenem Anteil")

-- einer steigt aus
c = startDelivery({1, 2})
AK.book.rep[1], AK.book.rep[2] = {["station:ps1"] = 5}, {["station:ps1"] = 5}
mill:sellFillType(1, 6000, FLOUR)
check(act(1, "cancel", c) and c.state == "active" and #c.parties == 1 and c.delivery.delivered == 6000, "Ausstieg: Vertrag laeuft weiter, Liter bleiben")
check(AK.getRep(1, "station:ps1") == 4 and AK.getRep(2, "station:ps1") == 5 and #T.takeNews(1, "akb_farm_cancelled") == 1, "Ruf -1 nur fuer ihn")
mill:sellFillType(1, 6000, FLOUR)
check(c.delivery.delivered == 6000, "seine Verkaeufe zaehlen nicht mehr")
mill:sellFillType(2, 24000, FLOUR)
T.seconds(1)
check(c.state == "done" and T.sumPaid(2) == 3100 and T.sumPaid(1) == 0, "der andere bekommt die ganze Praemie")
c = startDelivery({1, 2, 3})
mill:sellFillType(3, 30000, FLOUR)
local settled, textKey, values = act(3, "cancel", c)
check(settled and textKey == "akb_ok_settled" and values[1] == "$3100" and c.state == "done" and T.sumPaid(3) == 3100 and T.sumPaid(1) == 0,
    "alles geliefert und sofort ausgestiegen: die Praemie bleibt bei ihm")
c = startDelivery({1})
AK.book.rep[1] = {["station:ps1"] = 5}
act(1, "cancel", c)
check(c.state == "cancelled" and AK.getContract(c.id) == nil and AK.getRep(1, "station:ps1") == 4 and #T.paid == 0, "der letzte steigt aus: Vertrag zu, Ruf -1")

-- Frist
c = startDelivery({1, 2, 3})
AK.book.rep = {{["station:ps1"] = 5}, {["station:ps1"] = 5}, {["station:ps1"] = 5}}
mill:sellFillType(1, 6000, FLOUR)
T.seen = function(farmId) return farmId ~= 3 end
T.month()
T.month()
check(c.state == "active", "Frist laeuft noch")
T.month()
check(c.state == "missed" and #T.paid == 0 and #T.takeNews(2, "akb_farm_missed") == 1, "Frist vorbei: verpasst")
check(AK.getRep(1, "station:ps1") == 5 and AK.getRep(2, "station:ps1") == 4 and AK.getRep(3, "station:ps1") == 5,
    "Ruf -1 nur, wer da war und nichts geliefert hat")
c = startDelivery({1, 2})
mill:sellFillType(1, 15000, FLOUR)
T.seen = function() return false end
for _ = 1, 3 do T.month() end
T.seen = nil
news = T.takeNews(1, "akb_farm_ended")
check(c.state == "ended" and T.sumPaid(1) == 1600 and #news == 1 and news[1].args[2] == "@akb_reason_away" and news[1].args[3] == "$1600",
    "niemand da: ohne Schuld beendet, Praemie anteilig")

-- Hof geloescht
c = startDelivery({1, 2})
local farm = T.farms[1]
T.farms[1] = nil
g_messageCenter:publish(MessageType.FARM_DELETED, 1)
check(c.state == "active" and #c.parties == 1 and c.parties[1].farmId == 2, "ein Hof geloescht: die anderen machen weiter")
T.farms[1] = farm
g_messageCenter:publish(MessageType.FARM_DELETED, 2)
check(c.state == "ended" and AK.getContract(c.id) == nil, "alle Hoefe weg: Vertrag zu")

-- kein Verkauf zaehlt fuer zwei Vertraege
local function offerOwnFirst()
    clear()
    for farmId = 1, 2 do setSold(farmId, "FLOUR", 20000) end
    AK.settings.bookShared = false
    T.hour()
    AK.settings.bookShared = true
    return AK.getContract(AK.book.order[1])
end
local own = offerOwnFirst()
check(not own.shared and #AK.book.order == 2, "erst je Hof ein eigenes Angebot")
T.hour()
check(#shared(true) == 1 and #AK.book.order == 1, "die gemeinsame Lieferung ersetzt die Angebote fuer dieselbe Ware und Stelle")
own = offerOwnFirst()
own.state, own.farmId = "active", own.forFarmId
T.hour()
check(#shared(true) == 0 and AK.getContract(own.id) == own, "laeuft schon ein eigener Vertrag dafuer: keine gemeinsame Lieferung")

return finish()

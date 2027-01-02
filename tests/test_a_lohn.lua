-- Loehne, Stufen, Bonus aus dem Bauplan (Abschnitt 4.2), Auszahlung auf den Euro, Fahrzeug statt Geld, Kuendigen
local AK, sim = Auftragsketten, T.sim
local check, finish = T.suite()

sim.neutral()
sim.listen()
sim.planRates()
T.npcWork, T.fieldDelay = true, 3000

---alle Schritte dieses Vertrags machen, freiwillige nur mit withOptional
local function playThrough(c, withOptional)
    sim.act(1, "accept", c, 0)
    for _ = 1, 400 do
        if c.state ~= "active" then return end
        local isIdle = true
        for i, st in ipairs(c.steps) do
            if st.state == "running" then
                sim.work(c, i)
                sim.act(1, "settle", c, i)
                isIdle = false
            elseif st.state == "ready" and (not st.optional or withOptional) and sim.act(1, "start", c, i) then
                isIdle = false
            end
        end
        if isIdle then sim.hour() end
        sim.settle()
    end
end

local TABLE = {
    -- Art, Angebot, Monat, ha, Summe der Pflichtschritte, Prozent, Bonus, Gesamtsumme
    {"evening", "offerEvening", 6, 2, 32480, 35, 11400, 43880},
    {"evening", "offerEvening", 6, 5, 61720, 50, 30900, 92620},
    {"evening", "offerEvening", 6, 15, 148780, 50, 40000, 188780},
    {"season", "offerSeason", 7, 2, 16240, 25, 4100, 20340},
    {"season", "offerSeason", 7, 5, 30860, 35, 10800, 41660},
    {"season", "offerSeason", 7, 15, 74530, 50, 37300, 111830},
    {"prep", "offerPrep", 7, 2, 16240, 25, 4100, 20340},
    {"prep", "offerPrep", 7, 5, 30860, 35, 10800, 41660},
    {"prep", "offerPrep", 7, 15, 79480, 50, 39700, 119180},
    {"multi", "offerMulti", 6, 2, 24360, 35, 8500, 32860},
    {"multi", "offerMulti", 6, 5, 46290, 35, 16200, 62490},
    {"multi", "offerMulti", 6, 15, 123750, 50, 40000, 163750}
}
local isWorkPossible = AK.isWorkPossible
for _, row in ipairs(TABLE) do
    local kind, offer, period, ha, fixed, percent, bonus, total = unpack(row)
    local label = kind .. " " .. ha .. " ha"
    -- Feld herrichten: hier immer mit Pflug
    AK.isWorkPossible = function(typeName, ...)
        return not (kind == "prep" and typeName == "cultivateMission") and isWorkPossible(typeName, ...)
    end
    sim.begin(period, {[offer] = 1, multiTypes = "harvestMission", multiMinFields = 3}, function()
        for i = 1, kind == "multi" and 3 or 1 do
            sim.field({id = i, ha = ha, ripe = kind == "evening" or kind == "multi", cut = kind == "prep", plowed = kind == "season", fruit = kind ~= "season" and 1 or nil})
        end
    end)
    local c = sim.contracts(kind, "offer")[1]
    check(c ~= nil, label .. ": Angebot")
    if c ~= nil then
        local sums = AK.calcSums(c, 1)
        check(sums.fixed == fixed, string.format("%s: Summe %d statt %d", label, sums.fixed, fixed))
        check(sums.bonusPercent == percent and sums.bonus == bonus and sums.total == total,
            string.format("%s: %d %% %d = %d", label, sums.bonusPercent, sums.bonus, sums.total))
        check(c.bonusPercent == percent and c.tier == (percent == 50 and "large" or percent == 35 and "medium" or "small"), label .. ": Stufe " .. c.tier)
        playThrough(c, false)
        check(c.state == "done" and sim.money(1) == total, string.format("%s: %s, ausgezahlt %d statt %d", label, c.state, sim.money(1), total))
        sums = AK.calcSums(c, 1)
        check(sums.paid == fixed and sums.open == bonus and c.bonus == bonus, label .. ": Verlauf zeigt dieselben Zahlen")
    end
end
AK.isWorkPossible = isWorkPossible

---------------------------------------------------------------------------------------------------
-- Ruf-Zuschlag (+8), Grenzen fuer grosse Vertraege und Rollen
---------------------------------------------------------------------------------------------------
local function season5()
    sim.begin(7, {offerSeason = 1}, function() sim.field({id = 1, ha = 5, plowed = true}) end)
    return sim.contracts("season", "offer")[1]
end
local getRepBonus, canTakeTier, roleAllows = AK.getRepBonus, AK.canTakeTier, AK.roleAllows
function AK.getRepBonus(farmId) return farmId == 1 and 8 or 0 end
local c = season5()
check(AK.calcSums(c, 1).total == 44160 and AK.calcSums(c, 1).bonus == 13300, "Vertrauter: 43 %")
check(AK.calcSums(c, 2).total == 41660 and AK.calcSums(c, 0).total == 41660, "ein anderer Hof sieht seinen Satz")
playThrough(c)
check(sim.money(1) == 44160 and c.bonusPercent == 43, "ausgezahlt mit Zuschlag: " .. sim.money(1))
AK.getRepBonus = getRepBonus
c = season5()
function AK.canTakeTier() return false, 3 end
local button = sim.button(c, 1, "accept")
check(button.off == "akb_off_rep" and button.offArgs[2] == 3 and not sim.act(1, "accept", c, 0), "Ruf zu klein: grau, Server lehnt ab")
AK.canTakeTier = canTakeTier
function AK.roleAllows(farmId, typeName) return typeName ~= "harvestMission" end
check(sim.button(c, 1, "accept").off == "akb_off_role", "die Rolle darf nicht ernten: ganzer Vertrag grau")
function AK.roleAllows(farmId, typeName) return typeName ~= "fertilizeMission" end
check(sim.button(c, 1, "accept").off == nil, "nur ein freiwilliger Schritt gesperrt: Vertrag geht")
sim.act(1, "accept", c, 0); sim.run(3000); sim.work(c, 1); sim.act(1, "settle", c, 1); sim.settle()
check(sim.button(c, 1, "start", 2).off == "akb_off_role", "der Schritt selbst ist grau")
AK.roleAllows = roleAllows

---------------------------------------------------------------------------------------------------
-- Zufallslohn: einmal je Vertrag, steht im Angebot fest
---------------------------------------------------------------------------------------------------
local seen = {}
for i = 1, 40 do
    sim.begin(7, {offerSeason = 0}, function() sim.field({id = 1, ha = 5, plowed = true}) end)
    AK.settings.offerSeason, AK.settings.randomReward = 1, true
    sim.hour()
    c = sim.contracts("season", "offer")[1]
    check(c.payFactor >= 0.85 and c.payFactor <= 1.6, "Faktor " .. c.payFactor)
    for _, st in ipairs(c.steps) do check(st.pay % 10 == 0 and math.abs(st.pay - AK.getRewardFloor(5) * c.payFactor) <= 5, "gleicher Faktor in allen Schritten") end
    seen[c.payFactor] = true
end
local n = 0
for _ in pairs(seen) do n = n + 1 end
check(n > 20, "der Faktor wechselt von Vertrag zu Vertrag: " .. n)
AK.learnedRates.sowMission, AK.learnedRates.harvestMission = 9000, 9000
local total = AK.calcSums(c, 1).total
playThrough(c)
check(sim.money(1) == total, "der Lohn aendert sich nach dem Angebot nicht mehr")

-- steht der Merker schon im Buch, zahlt das Schliessen nichts mehr; zweimal schliessen auch nicht
c = season5()
sim.act(1, "accept", c, 0); sim.run(3000); sim.work(c, 1); sim.act(1, "settle", c, 1)
local before = sim.money(1)
c.bonusPaid, c.bonus = true, 5000
AK.closeContract(c, "done", "")
AK.closeContract(c, "done", "")
check(sim.money(1) == before and #AK.book.history[1] == 1, "Bonus kommt nie doppelt")

---------------------------------------------------------------------------------------------------
-- Fahrzeug statt Geld
---------------------------------------------------------------------------------------------------
local function vehicleContract()
    sim.begin(6, {offerEvening = 0}, function() sim.field({id = 1, ha = 5, ripe = true, fruit = 1}) end)
    T.spawned = {}
    local s = AK.settings
    s.offerEvening, s.vehicleReward, s.vehicleShare = 1, true, 1
    sim.hour()
    return sim.contracts("evening", "offer")[1]
end
c = vehicleContract()
check(c.vehicle ~= nil and c.vehicle.price <= 92620 and c.vehicle.price >= 0.6 * 92620, "Fahrzeug passend zur Gesamtsumme")
check(AK.countVehicleOffers() == 1, "zaehlt als Fahrzeug-Angebot")
sim.act(1, "accept", c, 0); sim.run(3000)
local m = c.steps[1].mission
local vehicle, isContract = AK.getVehicleReward(m)
check(vehicle == c.vehicle and isContract and AK.isPaidAsVehicle(m), "Abfrage fuer das Menue des Spiels")
sim.work(c, 1)
check(m:getReward() == 15430 and m:getActualReward() == 0, "Lohn wird zurueckgehalten")
sim.act(1, "settle", c, 1)
check(c.heldMoney == 15430 and sim.money(1) == 0, "noch kein Geld")
sim.settle()
playThrough(c)
check(c.state == "done" and c.vehicle.choice == AK.CHOICE_OPEN and #T.spawned == 0 and sim.money(1) == 0, "erst waehlen")
check(T.choose("vehicle") == 1, "Fahrzeug gewaehlt")
sim.run(3000)
check(c.state == "done" and #T.spawned == 1 and T.spawned[1].farmId == 1 and sim.money(1) == 0, "Fahrzeug geliefert, kein Geld")
check(sim.noted(1, "akb_farm_doneVehicle") == 1 and c.heldMoney == 61720 and c.heldPaid, "Meldung mit Fahrzeug")
sim.run(5000)
check(#T.spawned == 1, "genau eins")

-- kann es nicht kommen, gibt es die ganze Summe
c = vehicleContract()
T.loadFails = true
playThrough(c); T.choose("vehicle"); sim.run(3000)
T.loadFails = false
check(sim.money(1) == 92620, "Fahrzeug laedt nicht: Gesamtsumme in Geld, " .. sim.money(1))

-- gekuendigt: der zurueckgehaltene Lohn genau einmal, kein Bonus, kein Fahrzeug
c = vehicleContract()
sim.act(1, "accept", c, 0); sim.run(3000); sim.work(c, 1); sim.act(1, "settle", c, 1); sim.settle()
T.spawned = {}
sim.act(1, "startLease", c, 2); sim.run(3000)
m = c.steps[2].mission
local gear = m.vehicles
check(#gear == 2, "Leihgeraete sind da")
check(sim.button(c, 1, "cancel").off == nil and sim.act(1, "cancel", c, 0), "kuendigen")
check(c.state == "cancelled" and sim.money(1) == 15430 - 2 * 260 and c.bonus == 0, "Lohn des bezahlten Schritts minus Miete: " .. sim.money(1))
check(gear[1].deleted and gear[2].deleted and m.isDeleted and #T.spawned == 0, "Geraete zurueck, Auftrag weg")
AK.closeContract(c, "done", ""); sim.act(1, "cancel", c, 0)
check(sim.money(1) == 15430 - 520, "noch einmal schliessen zahlt nichts")
check(sim.noted(1, "akb_farm_cancelled") == 1 and AK.book.history[1][1] == c, "Meldung, Verlauf")

-- nach dem letzten fertigen Schritt kuendigen: erfuellt statt gekuendigt
c = season5()
sim.begin(6, {offerMulti = 1, multiTypes = "harvestMission"}, function() sim.field({id = 1, ha = 5, ripe = true, fruit = 1}); sim.field({id = 2, ha = 5, ripe = true, fruit = 1}) end)
c = sim.contracts("multi", "offer")[1]
sim.act(1, "accept", c, 0); sim.act(1, "start", c, 2); sim.run(5000)
sim.work(c, 1); sim.work(c, 2)
local ok, key = sim.act(1, "cancel", c, 0)
check(ok and key == "akb_ok_settled" and c.state == "done" and sim.money(1) == 41660, "alles war schon fertig: Lohn und Bonus")

---------------------------------------------------------------------------------------------------
-- Feld gekauft, Hof geloescht (F14), Verlauf hoechstens 20
---------------------------------------------------------------------------------------------------
c = season5()
sim.act(1, "accept", c, 0); sim.run(3000); sim.work(c, 1); sim.act(1, "settle", c, 1); sim.settle()
AK.getFieldById(1).owned = true
sim.hour()
check(c.state == "ended" and c.closeReason == "akb_reason_owned" and sim.money(1) == 15430 + 5400, "Feld gekauft: Bonus anteilig, " .. c.state)
check(sim.noted(1, "akb_farm_ended") == 1, "Meldung mit Grund")

sim.begin(6, {offerEvening = 1}, function() sim.field({id = 1, ha = 5, ripe = true, fruit = 1}) end)
c = sim.contracts("evening", "offer")[1]
sim.act(1, "accept", c, 0); sim.run(3000)
AK.getFieldById(1).owned = true
sim.run(3000)
check(c.state == "ended" and c.closeReason == "akb_reason_owned" and #g_missionManager.missions == 0, "Feld waehrend der Arbeit gekauft: ohne Schuld, " .. c.state)

sim.begin(6, {offerEvening = 1}, function() sim.field({id = 1, ha = 5, ripe = true, fruit = 1}) end)
c = sim.contracts("evening", "offer")[1]
sim.act(1, "accept", c, 0); sim.run(3000); sim.work(c, 1); sim.act(1, "settle", c, 1); sim.settle()
sim.act(1, "start", c, 2); sim.run(3000)
local before = sim.money(1)
sim.farms[1] = nil
sim.online({})
g_messageCenter:publish(MessageType.FARM_DELETED, 1)
sim.run(2000)
check(c.state == "ended" and c.closeReason == "akb_reason_farm" and sim.money(1) == before and c.bonus == 0, "Hof geloescht: kein Bonus")
check(AK.getContract(c.id) == nil and #g_missionManager.missions == 0 and AK.book.history[1] == nil and next(AK.stepByUid) == nil, "nichts bleibt uebrig")
T.log = {}
check(not AK.pay(1, 500) and sim.money(1) == before and #T.log == 1, "Zahlung an einen geloeschten Hof: nur eine Zeile im Log")
check(AK.pay(2, 0) and sim.money(2) == 0, "0 Euro werden nicht gebucht")

sim.begin(6, {offerEvening = 1}, function() for i = 1, 25 do sim.field({id = i, ha = 5, ripe = true, fruit = 1}) end end)
local last
for _ = 1, 25 do
    last = sim.contracts("evening", "offer")[1]
    sim.act(1, "accept", last, 0); sim.run(2500)
    sim.act(1, "cancel", last, 0)
    AK.updateOffers()
end
check(#AK.book.history[1] == 20 and AK.book.history[1][1] == last, "Verlauf: die letzten 20, neueste zuerst")

return finish()

-- Seltene Lagen: Felder nach dem Wachstum spaet gemessen, Server voll, Neustart mitten im Start, Kuendigen mit fertiger Arbeit
local AK, sim = Auftragsketten, T.sim
local check, finish = T.suite()

sim.neutral()
sim.listen()
sim.planRates()
T.npcWork, T.fieldDelay = true, 3000

local function evening(settings)
    sim.begin(6, {offerEvening = 0}, function() sim.field({id = 1, ha = 5, ripe = true, fruit = 1}); sim.field({id = 2, ha = 5, grass = true}) end)
    for name, v in pairs(settings or {}) do AK.settings[name] = v end
    AK.settings.offerEvening = 1
    sim.hour()
    return sim.contracts("evening", "offer")[1]
end

---------------------------------------------------------------------------------------------------
-- Gefahr 7: das Spiel kennt nach dem Wachstum noch eine Weile den alten Zustand der Felder
---------------------------------------------------------------------------------------------------
sim.begin(7, {offerSeason = 1, contractFruits = "WHEAT"}, function() sim.field({id = 1, ha = 5, plowed = true}) end)
local c = sim.contracts("season", "offer")[1]
sim.act(1, "accept", c, 0); sim.run(3000)
sim.work(c, 1); sim.act(1, "settle", c, 1); sim.settle()
local harvest = c.steps[4]
check(harvest.type == "harvestMission" and harvest.readyMonth == 10 and harvest.dueMonth == 11, "Ernte in zehn Monaten, " .. harvest.readyMonth .. "-" .. harvest.dueMonth)
T.growthDelay = 8000
local wrong = 0
for _ = 1, 10 * 24 do
    sim.hour()
    if harvest.readyMonth ~= 10 or harvest.dueMonth ~= 11 or c.state ~= "active" then wrong = wrong + 1 end
end
check(wrong == 0, "die Ernte bleibt die ganze Zeit im selben Monat stehen (" .. wrong .. " Stunden falsch)")
sim.toHour(4); sim.settle()
check(AK.cal.monthNo() == 10 and harvest.state == "ready" and c.state == "active", "dann ist sie bereit: " .. sim.states(c))
T.growthDelay = nil

---------------------------------------------------------------------------------------------------
-- Gleich nach dem Abrechnen sieht ein geerntetes Feld noch reif aus: daraus wird kein neues Angebot
---------------------------------------------------------------------------------------------------
c = evening()
sim.act(1, "accept", c, 0); sim.run(3000)
T.fieldDelay = 5000
AK.settings.offerEvening = 0
sim.act(1, "cancel", c, 0)
check(#sim.contracts() == 0 and AK.isWorkPossible("harvestMission", AK.getFieldById(1)) and AK.isFieldChanging(1), "Vertrag weg, das Feld zeigt noch reifes Getreide")
AK.settings.offerEvening = 1
AK.updateOffers()
check(#sim.contracts() == 0, "noch kein Angebot auf diesem Feld")
sim.settle()
check(not AK.isFieldChanging(1) and not AK.isWorkPossible("harvestMission", AK.getFieldById(1)), "danach stimmt der Zustand")
T.fieldDelay = 3000

---------------------------------------------------------------------------------------------------
-- Felder sofort beim Annehmen von der Arbeitsliste der Bauern nehmen
---------------------------------------------------------------------------------------------------
c = evening()
local field, other = AK.getFieldById(1), AK.getFieldById(2)
g_fieldManager.pendingFieldUpdates = {field, other}
g_fieldManager.pendingFieldUpdatesMapping = {[field] = true, [other] = true}
sim.act(1, "accept", c, 0)
check(#g_fieldManager.pendingFieldUpdates == 1 and g_fieldManager.pendingFieldUpdates[1] == other and g_fieldManager.pendingFieldUpdatesMapping[field] == nil,
    "Vertragsfeld weg, das andere bleibt")

---------------------------------------------------------------------------------------------------
-- Server voll
---------------------------------------------------------------------------------------------------
c = evening({maxRunningServer = 1})
sim.act(1, "accept", c, 0)
check(c.steps[1].state == "queued", "angestellt")
local single = AK.generateOnField("mowMission", other and AK.getFieldById(2))
g_missionManager:registerMission(single, g_missionManager:getMissionType("mowMission"))
T.instantStart = true
g_missionManager:startMission(single, 2, false)
T.instantStart = false
sim.run(1500)
check(c.steps[1].state == "ready" and c.steps[1].note == "akb_off_server", "ein Einzelauftrag war schneller: zurueck an den Hof, " .. sim.states(c))

---------------------------------------------------------------------------------------------------
-- Neustart, waehrend ein Start noch wartet
---------------------------------------------------------------------------------------------------
c = evening()
sim.act(1, "acceptLease", c, 0)
check(c.steps[1].state == "queued" and c.steps[1].useLease, "Start wartet")
sim.restart()
c = AK.getContract(c.id)
check(c.state == "active" and c.steps[1].state == "ready" and not c.steps[1].useLease, "danach wieder bereit: " .. sim.states(c))
check(sim.act(1, "start", c, 1), "und laesst sich starten")
sim.run(3000)
check(c.steps[1].state == "running", sim.states(c))

---------------------------------------------------------------------------------------------------
-- Gefahr 2: das Spiel gibt jedem Auftrag die gemeinsame Geraeteliste, auch nach dem Laden. Die Mod macht daraus eine eigene.
---------------------------------------------------------------------------------------------------
local groups = g_missionManager.missionVehicles.harvestMission.large
c.steps[1].mission.vehiclesToLoad = groups[1].vehicles
sim.restart()
c = AK.getContract(c.id)
check(c.steps[1].mission.vehiclesToLoad ~= groups[1].vehicles and #c.steps[1].mission.vehiclesToLoad == #groups[1].vehicles, "Vertrag nach dem Laden: eigene Liste")
sim.begin(6, {}, function() sim.field({id = 1, ha = 5, ripe = true, fruit = 1}) end)
single = AK.generateOnField("harvestMission", AK.getFieldById(1))
local isShared = false
for _, group in ipairs(g_missionManager.missionVehicles.harvestMission.large) do isShared = isShared or single.vehiclesToLoad == group.vehicles end
g_missionManager:registerMission(single, g_missionManager:getMissionType("harvestMission"))
for _, group in ipairs(g_missionManager.missionVehicles.harvestMission.large) do
    check(isShared and single.vehiclesToLoad ~= group.vehicles, "neuer Einzelauftrag: eigene Liste")
end

---------------------------------------------------------------------------------------------------
-- Ein wartender Start hat noch keine Geraete: Kuendigen kostet keine Miete, im Buch steht auch keine
---------------------------------------------------------------------------------------------------
c = evening()
sim.act(1, "acceptLease", c, 0)
sim.act(1, "cancel", c, 0)
check(c.state == "cancelled" and c.steps[1].state == "failed" and not c.steps[1].useLease and sim.money(1) == 0, "gekuendigt vor dem Start: keine Miete")

---------------------------------------------------------------------------------------------------
-- Der Monat wechselt, waehrend ein Start noch wartet: die Arbeit startet danach und hat einen Monat Zeit
---------------------------------------------------------------------------------------------------
c = evening()
sim.act(1, "accept", c, 0); sim.run(3000)
sim.work(c, 1); sim.act(1, "settle", c, 1); sim.settle()
sim.toHour(22)
check(not c.steps[2].optional and c.steps[2].state == "ready", "Schritt 2 ist Pflicht und bereit: " .. sim.states(c))
c.steps[2].dueMonth = AK.cal.monthNo()
T.preparingHangs = true
single = AK.generateOnField("mowMission", AK.getFieldById(2))
g_missionManager:registerMission(single, g_missionManager:getMissionType("mowMission"))
g_missionManager:startMission(single, 2, false)
check(sim.act(1, "startLease", c, 2), "angestellt, ein anderer Auftrag wird noch vorbereitet")
sim.month(); sim.run(1000)
check(c.steps[2].state == "queued", "wartet ueber den Monatswechsel: " .. sim.states(c))
T.preparingHangs = false
single:finish(MissionFinishState.FAILED)
g_missionManager:dismissMission(single)
local balance = sim.money(1)
sim.settle(); sim.hour()
check(c.state == "active" and c.steps[2].state == "running" and c.steps[2].dueMonth == AK.cal.monthNo() + 1 and sim.money(1) == balance,
    "startet im neuen Monat und hat bis zum naechsten Zeit, statt zu verfallen: " .. sim.states(c) .. " bis " .. c.steps[2].dueMonth)

---------------------------------------------------------------------------------------------------
-- Der Auftrag eines fertigen Schritts verschwindet: Lohn minus Miete, wie beim Abrechnen
---------------------------------------------------------------------------------------------------
c = evening()
sim.act(1, "acceptLease", c, 0); sim.run(5000)
sim.work(c, 1)
c.steps[1].mission:delete()
check(c.steps[1].state == "paid" and sim.money(1) == c.steps[1].pay - c.steps[1].leaseCost and c.steps[1].leaseCost == 1300, "bezahlt: " .. sim.money(1))

---------------------------------------------------------------------------------------------------
-- Schliessen, wenn alles fertig, aber nicht abgerechnet ist: alles genau einmal
---------------------------------------------------------------------------------------------------
local closed = 0
local function allButSettled()
    c = evening()
    sim.act(1, "accept", c, 0); sim.run(3000)
    for i = 1, #c.steps do
        if i > 1 then sim.act(1, "start", c, i); sim.run(3000) end
        sim.work(c, i)
        if i < #c.steps then sim.act(1, "settle", c, i); sim.settle() end
    end
    check(c.state == "active" and c.steps[#c.steps].state == "finished", "letzter Schritt fertig: " .. sim.states(c))
    closed = 0
    local pay = 0
    for _, st in ipairs(c.steps) do pay = pay + st.pay end
    return pay
end
AK.registerModule("pruefer", {onContractClosed = function() closed = closed + 1 end})
local pay = allButSettled()
check(sim.act(1, "cancel", c, 0) and c.state == "done" and c.bonus > 0 and sim.money(1) == pay + c.bonus, "gekuendigt, obwohl alles fertig war: erfuellt, mit Bonus")
check(#AK.book.history[1] == 1 and closed == 1, "einmal im Verlauf, einmal gemeldet")
pay = allButSettled()
AK.closeContract(c, "missed", "")
check(c.state == "missed" and c.bonus == 0 and sim.money(1) == pay, "von aussen geschlossen: fertige Arbeit wird bezahlt, kein Bonus")
check(#AK.book.history[1] == 1 and closed == 1, "auch das nur einmal")

---------------------------------------------------------------------------------------------------
-- Grosser Vertrag angenommen: Pause fuer grosse Angebote
---------------------------------------------------------------------------------------------------
c = evening({largeCooldownHours = 24})
sim.act(1, "accept", c, 0)
check(c.tier == "large" and AK.largeCooldownUntil == AK.getGameHours() + 24, "24 Stunden Pause")

---------------------------------------------------------------------------------------------------
-- Spielstand des Buchs nicht lesbar: keine Angebote, denn was jetzt jemand annimmt, waere nach dem Neustart weg
---------------------------------------------------------------------------------------------------
sim.begin(6, {offerEvening = 1}, function()
    T.tradeWares()
    sim.field({id = 1, ha = 5, ripe = true, fruit = 1})
    T.addOwnField(101, 1, 4, {ripe = true, fruit = 1})
    T.addStation("ps1", "Muehle", {WHEAT = 0.3})
end)
sim.hour()
check(#sim.contracts("evening") == 1 and #sim.contracts("delivery") > 0, "hier gibt es Angebote")
local loadBook = AK.loadBook
AK.loadBook = function() return false end
sim.restart()
AK.loadBook = loadBook
local function offers()
    AK.settings.offerEvening, AK.settings.bookDelivery, AK.settings.bookShared, AK.settings.offerDelivery = 1, true, true, 2
    sim.hour(2)
    return #sim.contracts()
end
check(AK.loadFailed and AK.book.broken and offers() == 0, "nach dem Ladefehler keins")
T.log = {}
AK.book.broken = false
check(offers() > 0, "die Welt haette welche")

return finish()

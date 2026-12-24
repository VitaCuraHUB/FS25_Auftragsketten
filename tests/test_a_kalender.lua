-- Monate, Reife, Saatzeit (ABCalendar.lua), Geraetesaetze (ABGear.lua), Zuordnung beim Mitspieler
local AK, sim = Auftragsketten, T.sim
local check, finish = T.suite()
sim.neutral()

sim.begin(6, {}, function() sim.field({id = 1, ha = 1, ripe = true, fruit = 1}); sim.field({id = 2, ha = 9, ripe = true, fruit = 2}) end)
local env = g_currentMission.environment

---------------------------------------------------------------------------------------------------
-- Monate und Tage
---------------------------------------------------------------------------------------------------
check(AK.cal.monthNo() == 0 and AK.cal.period() == 6 and AK.cal.periodOf(0) == 6, "Beginn im August")
check(AK.cal.periodOf(6) == 12 and AK.cal.periodOf(7) == 1 and AK.cal.periodOf(12) == 6 and AK.cal.periodOf(30) == 12, "kommende Monate")
sim.month(8)
check(AK.cal.monthNo() == 8 and AK.cal.period() == 2 and AK.cal.periodOf(0) == 6 and AK.cal.periodOf(7) == 1, "nach acht Monaten, auch rueckwaerts")
for _, days in ipairs({1, 3, 28}) do
    env.daysPerPeriod = days
    for day = 1, 60 do
        env.currentMonotonicDay = day
        local ends = AK.cal.endDay(AK.cal.monthNo())
        check(ends >= day and ends - day < days and ends % days == 0, "letzter Tag des Monats: Tag " .. day .. " bei " .. days)
        check(AK.cal.endDay(AK.cal.monthNo() + 2) == ends + 2 * days, "zwei Monate spaeter")
    end
end
env.daysPerPeriod, env.currentMonotonicDay, env.dayTime = 3, 4, 23 * 3600000
check(not AK.cal.isLastDayFrom(23), "erster von drei Tagen")
env.currentMonotonicDay = 6
check(AK.cal.isLastDayFrom(23) and AK.cal.isLastDayFrom(12) and AK.cal.hour() == 23, "letzter Tag, 23 Uhr")
env.dayTime = 22.9 * 3600000
check(not AK.cal.isLastDayFrom(23), "vor 23 Uhr")
check(AK.cal.hoursPerMonth() == 24, "3 Tage bei dreifacher Zeit: 24 echte Stunden")
env.daysPerPeriod = 1
check(AK.cal.hoursPerMonth() == 8, "1 Tag: 8 Stunden")
check(AK.cal.isWinter(10) and AK.cal.isWinter(12) and not AK.cal.isWinter(9) and not AK.cal.isWinter(1), "Winter: Dezember bis Februar")

---------------------------------------------------------------------------------------------------
-- Reife: nach wie vielen Monaten, wie lange (Daten des Spiels)
---------------------------------------------------------------------------------------------------
local WINDOWS = {
    WHEAT = {[7] = {10, 2}, [8] = {10, 1}}, BARLEY = {[7] = {9, 2}, [8] = {9, 1}}, OAT = {[1] = {4, 2}, [2] = {4, 1}},
    CANOLA = {[6] = {11, 2}, [7] = {11, 1}}, SORGHUM = {[2] = {4, 2}, [3] = {4, 1}}, MAIZE = {[2] = {6, 2}, [3] = {6, 1}},
    SOYBEAN = {[2] = {6, 2}, [3] = {6, 1}}, SUNFLOWER = {[1] = {7, 2}, [2] = {7, 1}}
}
for name, periods in pairs(WINDOWS) do
    local desc = g_fruitTypeManager:getFruitTypeByName(name)
    for period = 1, 12 do
        check(AK.cal.canSow(desc, period) == (periods[period] ~= nil), name .. ": Saatzeit im Monat " .. period)
        if periods[period] ~= nil then
            local after, months, state = AK.cal.ripeWindow(desc, period, 1)
            check(after == periods[period][1] and months == periods[period][2] and desc:getIsWithered(state), name .. " aus Monat " .. period .. ": " .. tostring(after) .. "/" .. tostring(months))
        end
    end
end
local wheat, grass = T.fruits[1], T.fruits[4]
check(AK.cal.ripeWindow(wheat, 5, 8) == 0 and select(2, AK.cal.ripeWindow(wheat, 5, 8)) == 2 and select(2, AK.cal.ripeWindow(wheat, 6, 8)) == 1, "schon reif: noch zwei Monate, noch einer")
check(AK.cal.ripeWindow(wheat, 7, 9) == nil and AK.cal.ripeWindow(wheat, 9, 1) == nil, "verwelkt oder zu spaet: wird nicht reif")
check(AK.cal.ripeWindow(grass, 5, 1) == nil, "Gras hat keinen Kalender")
g_currentMission.missionInfo.growthMode = 2
check(not AK.cal.isSeasonal() and AK.cal.ripeWindow(wheat, 7, 1) == nil, "Wachstum ohne Jahreszeiten")
g_currentMission.missionInfo.growthMode = 1

-- ohne Jahreszeiten endet ein Saisonvertrag nicht, die Ernte ist bereit, sobald sie reif ist
sim.begin(7, {offerSeason = 1}, function() sim.field({id = 1, ha = 5, plowed = true}) end)
local c = sim.contracts("season")[1]
sim.act(1, "accept", c, 0); sim.run(3000)
g_currentMission.missionInfo.growthMode = 2
sim.work(c, 1); sim.act(1, "settle", c, 1); sim.settle(); sim.hour(3)
check(c.state == "active" and c.steps[4].state == "pending", "waechst noch: " .. c.state)
AK.getFieldById(1).state.ripe, AK.getFieldById(1).state.growth = true, g_fruitTypeManager:getFruitTypeByName(c.fruit).maxHarvestingGrowthState
sim.hour()
check(c.steps[4].state == "ready", "reif: Ernte bereit, " .. sim.states(c))
g_currentMission.missionInfo.growthMode = 1

---------------------------------------------------------------------------------------------------
-- Geraetesaetze
---------------------------------------------------------------------------------------------------
check(AK.getLeaseSize(1.5) == "small" and AK.getLeaseSize(1.6) == "medium" and AK.getLeaseSize(4) == "medium" and AK.getLeaseSize(4.1) == "large", "Groessen wie im Spiel")
check(AK.getLeaseCost(5) == 1300 and AK.getLeaseCost(0) == 0, "260 EUR je Geraet")
check(AK.getGearVariant("harvestMission", 1) == "GRAIN" and AK.getGearVariant("harvestMission", 2) == "MAIZE" and AK.getGearVariant("mowMission", 1) == nil, "Variante nach Frucht")
local st = {}
AK.pickLease(st, "harvestMission", 3, 2)
check(st.leaseSize == "medium" and st.leaseVariant == "MAIZE" and st.leaseCount == 5 and st.leaseCost == 1300 and #st.leaseFiles > 0, "Satz fuer Mais, mittleres Feld")
local group = g_missionManager.missionVehicles.harvestMission.medium[st.leaseGroup]
check(group.identifier == st.leaseGroup and string.find(st.leaseFiles, group.vehicles[1].filename, 1, true) == 1, "Nummer und Dateien passen zusammen")
AK.pickLease(st, "hoeMission", 3, nil)
check(st.leaseCount == 0 and st.leaseGroup == 0 and st.leaseCost == 0 and st.leaseFiles == "", "Art ohne Geraete")
g_missionManager.missionVehicles.mowMission = nil
AK.pickLease(st, "mowMission", 3, nil)
check(st.leaseCount == 0, "Art unbekannt: kein Fehler")
T.makeGear()

---------------------------------------------------------------------------------------------------
-- Mitspieler: der Schritt zu einem Auftrag ueber das Objekt, sonst ueber Art, Feld und Hof
---------------------------------------------------------------------------------------------------
sim.begin(6, {offerEvening = 1}, function() sim.field({id = 1, ha = 5, ripe = true, fruit = 1}) end)
c = sim.contracts("evening")[1]
sim.act(1, "accept", c, 0); sim.run(3000)
local m = c.steps[1].mission
local other = {type = {name = "harvestMission"}, field = AK.getFieldById(1), farmId = 2}
local server = g_server
g_server, AK.stepByUid = nil, {}
check(select(2, AK.getEntry(m)) == 1 and m:getReward() == c.steps[1].pay, "Lohn des Schritts auch beim Mitspieler")
c.steps[1].mission = nil
check(AK.getEntry(m) == c and AK.getEntry(other) == nil, "solange das Objekt fehlt: Art, Feld und Hof")
check(#AK.getActions(c, 1) > 0 and AK.calcSums(c, 1).total > 0, "Knoepfe und Summen ohne Server")
g_server = server

return finish()

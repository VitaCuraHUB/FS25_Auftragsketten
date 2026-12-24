-- Der Nachbau des Spiels selbst: Fristen, Vorbereitung, Leihgeraete, Wachstum, Hoefe (Bauplan 6.1)
local check, finish = T.suite()
local env

local function mission(typeName, field)
    local mt = g_missionManager:getMissionType(typeName)
    local before = rawget(g_fieldManager, "getFieldForMission")
    g_fieldManager.getFieldForMission = function() return field end
    local m = mt.classObject.tryGenerateMission()
    g_fieldManager.getFieldForMission = before
    if m ~= nil then g_missionManager:registerMission(m, mt) end
    return m
end

T.sim.world({period = 5, online = {1, 2}})
env = g_currentMission.environment
T.npcWork = false

-- Frist: Ende des Monats, danach abgelaufen
local wheat = T.sim.field({id = 1, ha = 3, ripe = true, fruit = 1})
local m = mission("harvestMission", wheat)
check(m.uniqueId ~= nil and g_missionManager:getMissionByUniqueId(m.uniqueId) == m, "Auftrag ueber uniqueId auffindbar")
check(m.endDate.endDay == 1 and m:getMinutesLeft() > 1439 and not m:isTimedOut(), "Frist: Ende dieses Monats")
check(m:getVehicleSize() == "medium" and #m.vehiclesToLoad == 5 and m:getVehicleVariant() == "GRAIN", "Geraetesatz Getreide, mittel")
check(math.abs(m:getVehicleCosts() - 1300) < 0.01, "Miete 5 x 260")

-- Start: erst Vorbereitung, dann laeuft er
check(g_missionManager:startMission(m, 1, true) == MissionStartState.OK and m.status == MissionStatus.PREPARING, "Vorbereitung")
local second = mission("cultivateMission", T.sim.field({id = 2, ha = 5, cut = true, fruit = 1}))
check(g_missionManager:startMission(second, 2, false) == MissionStartState.PENDING_MISSION, "waehrend der Vorbereitung startet nichts")
T.sim.run(1000)
check(m.status == MissionStatus.RUNNING and #m.vehicles == 5, "laeuft mit fuenf Geraeten")
check(g_missionManager:startMission(m, 1, false) == MissionStartState.ALREADY_STARTED, "laeuft schon")

-- laufender Auftrag haelt das Wachstum an, Frist beendet ihn
m:setEndDate(2, 86399999)
local free = T.sim.field({id = 3, ha = 3, ripe = true, fruit = 1})
T.sim.month(1)
check(wheat.state.ripe and wheat.state.growth == nil and free.state.ripe, "Juli auf August: noch reif")
check(m.status == MissionStatus.RUNNING, "laeuft ueber den Monatswechsel")
check(not g_missionManager:getMissionByUniqueId(second.uniqueId), "nicht angenommener Auftrag ist verfallen")
T.sim.month(1)
check(m.status == MissionStatus.FINISHED and m.finishState == MissionFinishState.TIMED_OUT and #m.vehicles == 0, "Frist vorbei")
check(wheat.state.withered and free.state.withered, "danach verdirbt die Frucht")

-- Geraet laedt nicht: Auftrag gescheitert, die gemeinsame Liste ist leer (so macht es das Spiel)
local maize = T.sim.field({id = 4, ha = 1, ripe = true, fruit = 2})
m = mission("harvestMission", maize)
local group = g_missionManager.missionVehicles.harvestMission.small[m.vehicleGroupIdentifier]
check(m.vehiclesToLoad == group.vehicles and group.variant == "MAIZE", "Auftrag benutzt die gemeinsame Tabelle")
T.gearFails = true
g_missionManager:startMission(m, 1, true)
T.sim.run(1500)
check(m.failedToLoadVehicles and m.finishState == MissionFinishState.FAILED and #group.vehicles == 0, "Geraetefehler leert die gemeinsame Liste")
check(m:getTotalReward() == 0, "Geraetefehler kostet nichts")
T.gearFails = false
T.makeGear()

-- keine freie Nummer: der Auftrag bleibt liegen und gilt danach als schon gestartet
m = mission("harvestMission", T.sim.field({id = 5, ha = 1, ripe = true, fruit = 1}))
T.noFreeId = true
check(g_missionManager:startMission(m, 1, false) == MissionStartState.CANNOT_BE_STARTED_NOW, "keine freie Nummer")
T.noFreeId = false
check(g_missionManager:startMission(m, 1, false) == MissionStartState.ALREADY_STARTED, "danach nicht mehr startbar")

-- Kalender: Saat bis reif, je Frucht und Saatmonat {Monate bis reif, Monate reif}
local WINDOWS = {WHEAT = {[7] = {10, 2}, [8] = {10, 1}}, BARLEY = {[7] = {9, 2}, [8] = {9, 1}}, OAT = {[1] = {4, 2}, [2] = {4, 1}},
    CANOLA = {[6] = {11, 2}, [7] = {11, 1}}, SORGHUM = {[2] = {4, 2}, [3] = {4, 1}}, MAIZE = {[2] = {6, 2}, [3] = {6, 1}},
    SOYBEAN = {[2] = {6, 2}, [3] = {6, 1}}, SUNFLOWER = {[1] = {7, 2}, [2] = {7, 1}}}
g_fieldManager.fields = {}
for name, list in pairs(WINDOWS) do
    for sow, want in pairs(list) do
        env.currentPeriod = sow
        local desc = g_fruitTypeManager:getFruitTypeByName(name)
        check(desc:getIsPlantableInPeriod(1, sow) and not desc:getIsPlantableInPeriod(1, 11), name .. " Saatmonat " .. sow)
        local f = T.sim.field({id = 1, ha = 1, sown = true, growth = 1, fruit = desc.index})
        local months, ripe = 0, 0
        while not f.state.ripe and months < 14 do T.sim.month(1); months = months + 1 end
        while f.state.ripe do T.sim.month(1); ripe = ripe + 1 end
        check(months == want[1] and ripe == want[2] and f.state.withered,
            string.format("%s, Saat %d: reif nach %d (soll %d), %d Monate lang (soll %d)", name, sow, months, want[1], ripe, want[2]))
    end
end

-- Bauern arbeiten auf freien Feldern
g_fieldManager.fields = {}
env.currentPeriod = 5
local f = T.sim.field({id = 1, ha = 1, ripe = true, fruit = 1})
T.npcWork = true
T.sim.month(1)
check(f.state.cut, "der Bauer erntet")
T.sim.month(1)
check(f.state.plowed and not f.state.cut, "der Bauer grubbert")
T.sim.month(1)
check(f.state.sown and f.state.fruit == 1, "der Bauer saet")
T.npcWork = false

-- Steine kommen beim Pfluegen hoch, nicht im Winter
f = T.sim.field({id = 2, ha = 1, cut = true, fruit = 1, stonesBelow = true})
check(mission("stonePickMission", f) == nil, "keine Steine auf Stoppeln")
T.types.plowMission.apply(f)
env.currentPeriod = 10
check(f.state.stones and mission("stonePickMission", f) == nil, "im Winter keine Steine")
env.currentPeriod = 9
m = mission("stonePickMission", f)
check(m ~= nil, "Steine auf gepfluegtem Boden")

-- Hof geloescht: sein Auftrag verschwindet
g_missionManager:startMission(m, 2, false)
T.sim.farms[2] = nil
g_messageCenter:publish(MessageType.FARM_DELETED, 2)
T.sim.run(1000)
check(g_missionManager:getMissionByUniqueId(m.uniqueId) == nil and g_farmManager:getFarmById(3) ~= nil, "Auftrag des geloeschten Hofs ist weg")

return finish()

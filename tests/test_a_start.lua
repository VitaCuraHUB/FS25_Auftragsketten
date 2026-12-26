-- Starten: Warteschlange, Geraete, Ablehnungen, Doppelklick, fremde Auftraege auf Vertragsfeldern
local AK, sim = Auftragsketten, T.sim
local check, finish = T.suite()

sim.neutral()
sim.listen()
sim.planRates()
T.npcWork, T.fieldDelay = true, 3000

local function twoFields()
    sim.field({id = 1, ha = 5, ripe = true, fruit = 1})
    sim.field({id = 2, ha = 5, ripe = true, fruit = 1})
end

---Grossauftrag: Ernte auf n Feldern
local function harvest(n, online)
    sim.begin(6, {offerMulti = 1, multiTypes = "harvestMission", multiMinFields = n, multiMaxFields = n}, function()
        for i = 1, n do sim.field({id = i, ha = 5, ripe = true, fruit = 1}) end
    end, online)
    return sim.contracts("multi", "offer")[1]
end

---------------------------------------------------------------------------------------------------
-- Geraetefehler (F8, F9, Gefahr 3)
---------------------------------------------------------------------------------------------------
local c = harvest(2)
local st = c.steps[1]
local group = g_missionManager.missionVehicles.harvestMission[st.leaseSize][st.leaseGroup]
check(st.leaseCount == 5 and st.leaseCost == 1300 and group.variant == "GRAIN", "Geraete stehen schon im Angebot")
local files = st.leaseFiles
T.gearFails = true
sim.act(1, "acceptLease", c, 0)
sim.run(1000)
local mission = st.mission
check(mission ~= nil and mission.vehiclesToLoad ~= group.vehicles and mission.vehicleGroupIdentifier == st.leaseGroup, "eigene Liste, derselbe Satz")
sim.run(4000)
check(st.state == "ready" and st.note == "akb_err_gear" and st.uniqueId == "" and st.mission == nil, "Geraetefehler: Schritt wieder bereit, mit Grund")
check(c.state == "active" and sim.money(1) == 0 and sim.noted(1, "akb_err_gear") == 1, "Vertrag lebt, kostet nichts, eine Meldung")
check(#group.vehicles == 5, "der gemeinsame Satz ist noch voll")
check(mission.isDeleted and #g_missionManager.missions == 0 and g_fieldManager.fields[1].state.ripe, "Auftrag weg, das Feld ist noch reif")
T.gearFails = false
check(sim.act(1, "startLease", c, 1), "noch einmal")
sim.run(4000)
check(st.state == "running" and st.leaseFiles == files and #st.mission.vehicles == 5 and st.note == "", "zweiter Versuch laeuft mit demselben Satz")
sim.work(c, 1); sim.act(1, "settle", c, 1)
check(sim.money(1) == 15430 - 1300, "Lohn minus Miete")

-- der Satz aus dem Angebot fehlt nach einer Aenderung der Mods: ein anderer passt auch
c = harvest(2)
st = c.steps[1]
st.leaseFiles, st.leaseGroup = "gibtsnicht.xml", 99
sim.act(1, "acceptLease", c, 0); sim.run(4000)
check(st.state == "running" and st.leaseGroup ~= 99 and string.find(st.leaseFiles, "harvestMission_large_GRAIN") ~= nil, "Ersatz fuer einen fehlenden Satz")
check(sim.noted(1, "akb_gear_changed") == 1, "der Hof erfaehrt, dass es andere Geraete sind")
local note
for _, n in ipairs(sim.notes) do if n[2] == "akb_gear_changed" then note = n end end
check(note[3] ~= "" and note[4] == "$" .. st.leaseCost and AK.argText(note[3]) ~= "", "mit Namen oder Anzahl und Miete: " .. note[3])

-- gar kein Satz: grauer Knopf, ohne Miete geht es
c = harvest(2)
for _, s in ipairs(c.steps) do s.leaseCount, s.leaseGroup = 0, 0 end
check(sim.button(c, 1, "acceptLease").off == "akb_off_noGear" and sim.button(c, 1, "accept").off == nil, "ohne Geraetesatz nur mit eigenen Maschinen")

-- Platz am Shop belegt
T.spawnBlocked = true
sim.act(1, "accept", c, 0); sim.run(3000)
check(c.steps[1].state == "running", "ohne Miete egal")
c = harvest(2)
T.spawnBlocked = true
sim.act(1, "acceptLease", c, 0); sim.run(3000)
check(c.steps[1].state == "ready" and c.steps[1].note == "akb_off_space" and #g_missionManager.missions == 0, "Ausgabeplatz belegt: wieder bereit, mit Grund")
T.spawnBlocked = false
sim.act(1, "startLease", c, 1); sim.run(4000)
check(c.steps[1].state == "running", "danach geht es")

---------------------------------------------------------------------------------------------------
-- Zwei Hoefe in derselben Sekunde (F11), haengende und abgelehnte Starts (F13, Gefahr 8)
---------------------------------------------------------------------------------------------------
local function twoChains()
    sim.begin(6, {offerEvening = 2}, twoFields, {1, 2})
    return sim.contracts("evening")[1], sim.contracts("evening")[2]
end
local a, b = twoChains()
local _, key = sim.act(1, "accept", a, 0)
check(key == "akb_ok_accepted", "Hof 1 nimmt an")
sim.act(2, "acceptLease", b, 0)
sim.run(5000)
check(a.steps[1].state == "running" and b.steps[1].state == "running", "beide laufen, nacheinander gestartet")
check(a.steps[1].mission.farmId == 1 and b.steps[1].mission.farmId == 2, "jeder fuer seinen Hof")

a, b = twoChains()
local broken = AK.getFieldById(a.steps[1].fieldId)
sim.act(1, "accept", a, 0)
broken.isMissionAllowed = false
local validate = AbstractFieldMission.validate
function AbstractFieldMission:validate() return validate(self) and self.field ~= broken end     -- das Spiel loescht ihn bei jedem Start
sim.act(2, "accept", b, 0)
sim.run(4000)
check(a.steps[1].state == "queued" and b.steps[1].state == "running", "ein abgelehnter Start haelt den naechsten nicht auf")
sim.run(130000)
check(a.steps[1].state == "ready" and a.steps[1].note == "akb_err_field", "nach 60 Versuchen: bereit mit Grund (" .. a.steps[1].state .. ")")
check(a.state == "active" and sim.noted(1, "akb_err_field") == 1, "eine Meldung, der Vertrag lebt")
AbstractFieldMission.validate = validate
sim.act(1, "start", a, 1); sim.run(3000)
check(a.steps[1].state == "running", "spaeter klappt es")

-- das Spiel loescht den angemeldeten Auftrag schon vor dem Start
a, b = twoChains()
broken = AK.getFieldById(a.steps[1].fieldId)
local register = g_missionManager.registerMission
function g_missionManager:registerMission(mission, ...)
    register(self, mission, ...)
    if mission.field == broken then self:markMissionForDeletion(mission) end
end
sim.act(1, "accept", a, 0); sim.act(2, "accept", b, 0)
sim.run(4000)
check(a.steps[1].state == "queued" and b.steps[1].state == "running", "auch das haelt den naechsten nicht auf")
g_missionManager.registerMission = register
sim.run(4000)
check(a.steps[1].state == "running", "danach startet er mit einem neuen Auftrag")

-- Anmelden und Starten liegen eine Sekunde auseinander: dazwischen haengt der Auftrag schon am Vertrag, laeuft aber noch nicht
local function prepared(useLease)
    a = twoChains()
    sim.act(1, useLease and "acceptLease" or "accept", a, 0)
    sim.run(1000)
    local m = a.steps[1].mission
    check(a.steps[1].state == "queued" and m ~= nil and not m:getWasStarted() and AK.getEntry(m) == a, "angemeldet, noch nicht gestartet")
    return a, m
end
local waiting
a, waiting = prepared(true)
check(g_missionManager:startMission(waiting, 2, false) == MissionStartState.CANNOT_BE_STARTED_NOW, "niemand kann ihn wegschnappen")
sim.run(1000)
check(a.steps[1].state == "running" and a.steps[1].mission == waiting and waiting:getWasStarted(), "eine Sekunde spaeter laeuft er")
a, waiting = prepared(true)
sim.act(1, "cancel", a, 0)
check(waiting.isDeleted and #g_missionManager.missions == 0 and sim.money(1) == 0, "dazwischen gekuendigt: Auftrag weg, keine Miete")
a, waiting = prepared(false)
sim.restart()
a = AK.getContract(a.id)
sim.run(3000)
check(a.steps[1].state == "ready" and #g_missionManager.missions == 0, "dazwischen gespeichert: wieder bereit, kein Rest im Spiel")

-- jemand anderes bereitet ewig vor
a, b = twoChains()
T.preparingHangs = true
sim.act(1, "accept", a, 0); sim.run(2000)
_, key = sim.act(2, "accept", b, 0)
check(key == "akb_ok_accepted" and b.steps[1].state == "queued", "steht an")
sim.run(70000)
check(b.steps[1].state == "ready" and b.steps[1].note == "akb_off_server", "nach einer Minute zurueck an den Hof")
_, key = sim.act(2, "start", b, 1)
check(key == "akb_err_busy", "Antwort: es laeuft gerade ein anderer Start")
T.preparingHangs = false
sim.run(4000)
check(b.steps[1].state == "running", "danach von selbst")

-- alle Nummern vergeben: der Auftrag bleibt im Spiel liegen und muss weg
a = twoChains()
T.noFreeId = true
sim.act(1, "accept", a, 0); sim.run(3000)
check(a.steps[1].state == "ready" and a.steps[1].note == "akb_off_server" and #g_missionManager.missions == 0, "keine freie Nummer: aufgeraeumt")
T.noFreeId = false

---------------------------------------------------------------------------------------------------
-- Doppelklick, zwei Spieler desselben Hofs, fremde Hoefe
---------------------------------------------------------------------------------------------------
a = twoChains()
local ok
check(sim.act(1, "accept", a, 0), "erster Klick")
ok, key = sim.act(1, "accept", a, 0)
check(not ok and key == "akb_err_already", "zweiter Klick auf Annehmen")
ok, key = sim.act(2, "accept", a, 0)
check(not ok and key == "akb_err_taken", "anderer Hof war zu langsam")
sim.run(3000)
ok, key = sim.act(1, "start", a, 1)
check(not ok and key == "akb_err_already", "laeuft schon")
check(#g_missionManager.missions == 1, "nur ein Auftrag im Spiel")
check(#AK.getActions(a, 2) == 0 and not sim.act(2, "cancel", a, 0) and not sim.act(2, "settle", a, 1), "ein anderer Hof kann nichts tun")
sim.work(a, 1)
check(sim.act(1, "settle", a, 1), "abrechnen")
ok, key = sim.act(1, "settle", a, 1)
check(not ok and key == "akb_err_already" and sim.money(1) == 15430, "zweites Abrechnen: nichts doppelt")
ok, key = AK.runBookAction(1, "accept", "c999", "Anna", 0)
check(not ok and key == "akb_err_gone", "unbekannter Vertrag")
check(not AK.runBookAction(1, "gibtsnicht", "c" .. a.id, "Anna", 0) and not AK.runBookAction(1, "accept", "unsinn", "Anna", nil), "Unsinn wird abgelehnt")
check(sim.button(sim.contracts("evening", "offer")[1], 0, "accept").off == "akb_off_noFarm", "Zuschauer: grau")

---------------------------------------------------------------------------------------------------
-- Grenzen: 3 Einzelauftraege (F19), 4 Schritte, 3 Vertraege, 14 auf dem Server
---------------------------------------------------------------------------------------------------
sim.begin(6, {offerEvening = 4}, function()
    for i = 1, 4 do sim.field({id = i, ha = 5, ripe = true, fruit = 1}) end
    for i = 11, 14 do sim.field({id = i, ha = 1, grass = true}) end
end)
for i = 11, 13 do
    local mt = g_missionManager:getMissionType("mowMission")
    local m = AK.generateOnField("mowMission", AK.getFieldById(i))
    g_missionManager:registerMission(m, mt)
    check(g_missionManager:startMission(m, 1, false) == MissionStartState.OK, "Einzelauftrag " .. i)
    sim.run(1000)
end
check(g_missionManager:hasFarmReachedMissionLimit(1), "drei Einzelauftraege: Grenze des Spiels")
local list = sim.contracts("evening", "offer")
check(#list == 4, "vier Angebote")
for i = 1, 3 do sim.act(1, "accept", list[i], 0); sim.run(3000) end
check(list[1].steps[1].state == "running" and list[3].steps[1].state == "running", "Vertragsschritte laufen trotzdem")
local button = sim.button(list[4], 1, "accept")
check(button.off == "akb_off_limit" and button.offArgs[1] == 3, "vierter Vertrag: grau")
AK.settings.maxActiveChainsPerFarm, AK.settings.maxRunningSteps = 9, 3
button = sim.button(list[4], 1, "accept")
check(button.off == "akb_off_steps" and button.offArgs[1] == 3, "zu viele laufende Schritte")
AK.settings.maxRunningSteps, AK.settings.maxRunningServer = 9, 6
check(sim.button(list[4], 2, "accept").off == "akb_off_server" and AK.countServerMissions() == 6, "Server voll: gilt fuer alle Hoefe")
AK.settings.maxRunningServer = 7
check(sim.act(1, "accept", list[4], 0), "einer passt noch")
sim.run(3000)
check(list[4].steps[1].state == "running", "und laeuft")

---------------------------------------------------------------------------------------------------
-- Binden nur ueber uniqueId, Vertragsfelder sind reserviert (F12, Gefahr 4)
---------------------------------------------------------------------------------------------------
c = harvest(3)
sim.act(1, "accept", c, 0); sim.run(3000)
sim.work(c, 1); sim.act(1, "settle", c, 1); sim.settle()
local field = AK.getFieldById(c.steps[1].fieldId)
check(c.state == "active" and field.currentMission == nil, "ein Feld ist abgerechnet, der Vertrag laeuft weiter")
for _ = 1, 20 do
    local f = g_fieldManager:getFieldForMission()
    check(f == nil or not AK.isReservedField(f:getId()), "das Spiel bekommt kein Vertragsfeld")
end
field.state.cut, field.state.ripe = false, true
field:updateState()
local m = AK.generateOnField("harvestMission", field)
g_missionManager:registerMission(m, g_missionManager:getMissionType("harvestMission"))
check(AK.getEntry(m) == nil and c.steps[1].state == "paid" and c.steps[1].uniqueId == "", "ein neuer Auftrag gleicher Art auf dem Feld gehoert nicht zum Vertrag")
check(m:getReward() ~= c.steps[1].pay or AK.getEntry(m) == nil, "und bekommt seinen eigenen Lohn")
check(g_missionManager:startMission(m, 2, false) == MissionStartState.OK, "ein anderer Hof kann ihn annehmen")
sim.run(1000)
m:finish(MissionFinishState.SUCCESS)
g_missionManager:dismissMission(m)
check(c.steps[1].state == "paid" and sim.money(1) == 15430 and sim.money(2) > 0, "sein Abrechnen aendert den Vertrag nicht")

-- Leihgeraete nach einem Neustart des Servers
do
    local function gear(id, file, farmId, state)
        return {uniqueId = id, configFileName = file, propertyState = state or VehiclePropertyState.MISSION, getOwnerFarmId = function() return farmId end,
            getIsBeingDeleted = function(self) return self.deleted end, delete = function(self) self.deleted = true end}
    end
    local old = g_currentMission.vehicleSystem
    local tractor, drill, foreign, own = gear("v1", "traktor.xml", 2), gear("v2", "drille.xml", 2), gear("v3", "traktor.xml", 1),
        gear("v4", "traktor.xml", 2, VehiclePropertyState.OWNED)
    local list = {own, foreign, tractor, drill}
    g_currentMission.vehicleSystem = {vehicles = list, getVehicleByUniqueId = function(_, id)
        for _, v in ipairs(list) do if v.uniqueId == id then return v end end
    end}
    local function loaded(ids)
        T.spawnedAgain = 0
        return setmetatable({isServer = true, farmId = 2, status = MissionStatus.RUNNING, vehicles = {}, tryToAddMissingVehicles = true,
            pendingVehicleUniqueIds = ids, vehiclesToLoad = {{filename = "traktor.xml"}, {filename = "drille.xml"}}, isTimedOut = function() return false end,
            validate = function() return true end}, {__index = AbstractMission})
    end
    -- pausiert, noch nie gelaufen, wird gespeichert
    local xml, mission = {}, loaded({"v1", "v2"})
    mission:saveToXMLFile(xml, "")
    check(#xml == 2 and mission.pendingVehicleUniqueIds == nil, "Speichern ohne Spieler: die Leihgeraete bleiben beim Auftrag")
    mission:update(16)
    check(#mission.vehicles == 2 and T.spawnedAgain == 0, "und keines kommt doppelt")
    -- Spielstand, in dem die Verbindung schon fehlt
    mission = loaded(nil)
    mission:update(16)
    check(#mission.vehicles == 2 and T.spawnedAgain == 0 and (mission.vehicles[1] == tractor or mission.vehicles[2] == tractor),
        "verlorene Leihgeraete gehoeren wieder zum Auftrag")
    mission:removeAccess()
    check(tractor.deleted and drill.deleted and not own.deleted and not foreign.deleted, "nach dem Auftrag sind sie weg, eigene und fremde bleiben")
    -- ein Geraet gehoert schon einem anderen Auftrag, das zweite gibt es nicht mehr
    tractor.deleted = nil
    local other = {vehicles = {tractor}}
    table.insert(g_missionManager.missions, other)
    mission = loaded(nil)
    mission:update(16)
    check(#mission.vehicles == 0 and T.spawnedAgain == 2, "Geraete anderer Auftraege bleiben dort, was fehlt, stellt das Spiel neu")
    table.removeElement(g_missionManager.missions, other)
    -- eines noch nicht geladen: nichts uebernehmen, solange gesucht wird
    mission = loaded({"v1", "fehlt"})
    mission:update(16)
    check(#mission.vehicles == 1 and #mission.pendingVehicleUniqueIds == 1 and T.spawnedAgain == 0, "solange eines noch laedt, wird gewartet")
    g_currentMission.vehicleSystem = old
end

-- das eigene Menue des Spiels: Schritte lassen sich dort nicht annehmen, aber abrechnen
sim.act(1, "start", c, 2); sim.run(3000)
sim.work(c, 2)
g_missionManager:dismissMission(c.steps[2].mission)
check(c.steps[2].state == "paid" and sim.money(1) == 2 * 15430, "Abrechnen im Menue des Spiels zahlt denselben Lohn")

-- ein nicht angenommener Auftrag des Spiels auf dem Feld stoert den Start nicht
c = harvest(2)
m = AK.generateOnField("harvestMission", AK.getFieldById(1))
g_missionManager:registerMission(m, g_missionManager:getMissionType("harvestMission"))
sim.act(1, "accept", c, 0); sim.act(1, "start", c, 2); sim.run(5000)
check(m.isDeleted and sim.states(c) == "running running", "das Feld gehoert jetzt dem Vertrag: " .. sim.states(c))

---------------------------------------------------------------------------------------------------
-- Einzelauftrag und Angebot auf demselben Feld: wer zuerst beginnt, bekommt es
---------------------------------------------------------------------------------------------------
a, b = twoChains()
m = AK.generateOnField("harvestMission", AK.getFieldById(a.steps[1].fieldId))
g_missionManager:registerMission(m, g_missionManager:getMissionType("harvestMission"))
check(g_missionManager:startMission(m, 2, false) == MissionStartState.OK, "Einzelauftrag angenommen")
check(AK.getContract(a.id) == nil and AK.getContract(b.id) == b, "nur das Angebot auf diesem Feld ist weg")

---------------------------------------------------------------------------------------------------
-- Monatswechsel: aufraeumen und auffuellen gleich nach dem Wachstum, ohne auf die naechste volle Stunde zu warten
---------------------------------------------------------------------------------------------------
T.npcWork = false
sim.begin(6, {offerMulti = 1, multiTypes = "harvestMission", multiMinFields = 2, multiMaxFields = 2}, function()
    for i = 1, 4 do sim.field({id = i, ha = 5, ripe = true, fruit = 1}) end
end)
local old = sim.contracts("multi", "offer")[1]
sim.month()
local env = g_currentMission.environment
local hour = env.currentHour
check(AK.isFieldStateOld() and AK.getContract(old.id) == old, "kurz nach dem Wechsel: die Felder sind noch nicht gemessen")
-- wie nach dem Wachstum: auf den Feldern des Angebots geht die Ernte nicht mehr, auf den anderen schon
local used = {}
for _, st in ipairs(old.steps) do used[st.fieldId] = true end
for i, f in pairs(g_fieldManager.fields) do
    f.state.ripe, f.state.withered, f.state.growth = not used[i], false, nil
    f:updateState()
end
sim.settle()
local offers = sim.contracts("multi", "offer")
check(env.currentHour == hour and AK.getContract(old.id) == nil, "altes Angebot weg, ohne volle Stunde")
check(#offers == 1 and offers[1].id ~= old.id, "genau eines nachgezogen: " .. #offers)
sim.hour()
check(#sim.contracts("multi", "offer") == 1 and sim.contracts("multi", "offer")[1].id == offers[1].id, "zur vollen Stunde nichts doppelt")

return finish()

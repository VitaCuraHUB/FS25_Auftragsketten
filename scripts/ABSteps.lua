-- FS25_Auftragsketten - Auftragsbuch: Bruecke zu den Auftraegen des Spiels (binden, starten, abrechnen, Fristen, Lohn, Haken)
--
-- Der Auftrag des Spiels entsteht erst, wenn ein Schritt startet, und gehoert ueber seine uniqueId zum Schritt.
-- Was mit dem Vertrag passiert, entscheidet ABContracts.lua.

local AK = Auftragsketten

AK.registerDefaults({
    singleMonths = 1,       -- angenommener Einzelauftrag: fertig bis zum Ende des Monats nach so vielen Monaten
    maxRunningServer = 14,  -- mehr Auftraege laufen nicht gleichzeitig: die Karte des Spiels hat nur 15 Nummern (vermutet)
    npcGuard = true         -- die Bauern arbeiten nicht auf Feldern laufender Vertraege
})

local MAX_TRIES = 60        -- so viele Sekunden wartet ein Start hoechstens
local GEAR_TRIES = 10       -- runde oder eckige Ballen wuerfelt das Spiel aus: so oft neu, bis es zum Geraetesatz passt
local DAY_END = 24 * 60 * 60 * 1000 - 1

---------------------------------------------------------------------------------------------------
-- Auftrag und Schritt
---------------------------------------------------------------------------------------------------

AK.FIELD_SECONDS = 10   -- so lange nach dem Abrechnen kann das Feld noch den alten Zustand zeigen

AK.stepByUid = {}   -- Server: uniqueId -> {c, index}

local HAS_MISSION = {running = true, finished = true}

---Vertrag und Nummer des Schritts zu einem Auftrag, sonst nil. Der Mitspieler kennt keine uniqueId: er hat das Auftrags-Objekt,
---und solange es noch unterwegs ist, Art, Feld und Hof.
function AK.getEntry(mission)
    if g_server ~= nil then
        local entry = AK.stepByUid[mission.uniqueId or ""]
        if entry ~= nil then
            return entry.c, entry.index
        end
        return nil
    end
    for _, c in pairs(AK.book.contracts) do
        for i, st in ipairs(c.steps) do
            if st.mission == mission or (HAS_MISSION[st.state] and st.mission == nil and st.farmId == mission.farmId
                and st.type == AK.getTypeName(mission) and st.fieldId == AK.getFieldId(mission)) then
                return c, i
            end
        end
    end
    return nil
end

local function bind(c, index, mission)
    local st = c.steps[index]
    st.uniqueId, st.mission = mission.uniqueId, mission
    AK.stepByUid[mission.uniqueId] = {c = c, index = index}
end

local function unbind(st)
    AK.stepByUid[st.uniqueId] = nil
    st.uniqueId, st.mission = "", nil
end

---kennt das Spiel den Auftrag noch? Einen geloeschten nie wieder anfassen.
local function exists(mission)
    return mission.uniqueId ~= nil and g_missionManager:getMissionByUniqueId(mission.uniqueId) == mission
end

---Den Auftrag eines Schritts loesen, der noch nicht gestartet ist oder dessen Hof geloescht wurde. Einen gestarteten raeumt das
---Spiel weg, ein nur angemeldeter bliebe sonst als offener Einzelauftrag liegen.
function AK.releaseMission(st)
    local mission = st.mission
    if mission == nil then
        return
    end
    unbind(st)
    if exists(mission) and not mission:getWasStarted() then
        mission:delete()
    end
end

function AK.getStepTypeTitle(typeName)
    return AK.text("ak_type_" .. typeName)
end

---Name der Arbeit fuer Meldungen, siehe AK.argText
function AK.getWorkArg(st)
    if AK.FRUIT_WORK[st.type] and (st.fruit or "") ~= "" then
        return "@akb_work_" .. st.type .. "|&" .. st.fruit      -- "Raps saeen"
    end
    return "@ak_type_" .. st.type
end

---Auftraege, die auf dem ganzen Server eine Nummer brauchen: laufende, fertige bis zum Abrechnen und Starts in der Warteschlange
function AK.countServerMissions()
    local n = 0
    for _, m in ipairs(g_missionManager.missions) do
        if m:getWasStarted() then
            n = n + 1
        end
    end
    for _, c in pairs(AK.book.contracts) do
        for _, st in ipairs(c.steps) do
            n = n + (st.state == "queued" and 1 or 0)
        end
    end
    return n
end

---------------------------------------------------------------------------------------------------
-- Fristen
---------------------------------------------------------------------------------------------------

---Frist eines Auftrags: Ende dieses Monats. Vor dem Start setzen, sonst loescht das Spiel einen abgelaufenen sofort.
function AK.setMissionDeadline(mission, monthNo)
    mission:setEndDate(AK.cal.endDay(monthNo), DAY_END)
    AK.sendDeadline(mission)
end

---Aendert jemand die Tage je Monat, passen die Endtage nicht mehr: aus den Monaten im Buch neu setzen
function AK.syncDeadlines()
    for _, entry in pairs(AK.stepByUid) do
        local st = entry.c.steps[entry.index]
        local endDate = st.mission ~= nil and st.mission.endDate or nil
        if st.state == "running" and endDate ~= nil and endDate.endDay ~= AK.cal.endDay(st.dueMonth) then
            AK.setMissionDeadline(st.mission, st.dueMonth)
        end
    end
end

---------------------------------------------------------------------------------------------------
-- Starten: eine Warteschlange fuer alle Hoefe, denn das Spiel bereitet immer nur einen Auftrag vor
--
-- Ein Start braucht zwei Sekunden: erst den Auftrag anlegen und anmelden, in der naechsten Sekunde starten. Beim Starten schickt das
-- Spiel sofort eine Nachricht ueber diesen Auftrag an alle Mitspieler; vermutlich brauchen sie ihn dann schon.
---------------------------------------------------------------------------------------------------

local queue = {}            -- {id, index, tries, isPrepared = der Auftrag ist angemeldet, fruit = Frucht der Saat}
local starting = false      -- der Start kommt aus der Warteschlange

local function isPreparing()
    for _, m in ipairs(g_missionManager.missions) do
        if m.status == MissionStatus.PREPARING then
            return true
        end
    end
    return false
end

---Schritt zum Starten anstellen. true = es sind noch andere vor ihm dran
function AK.queueStep(c, index, farmId, useLease, playerName)
    local st = c.steps[index]
    local isWaiting = #queue > 0 or isPreparing()
    st.state, st.farmId, st.useLease, st.by, st.note = "queued", farmId, useLease, playerName, ""
    table.insert(queue, {id = c.id, index = index, tries = 0})
    AK.touch(c)
    return isWaiting
end

---ein Start hat nicht geklappt: kostet nichts, der Hof kann es noch einmal versuchen
local function giveBack(c, index, note)
    local st = c.steps[index]
    AK.releaseMission(st)
    st.state, st.useLease, st.note = "ready", false, note
    AK.touch(c)
    AK.notifyFarm(st.farmId, note)
end

---Auftrag des Spiels, den noch niemand angenommen hat, vom Feld nehmen
function AK.removeOpenMission(field)
    local mission = field.currentMission
    if mission ~= nil and mission.status == MissionStatus.CREATED then
        mission:delete()
    end
end

local function generate(st, field, fruitIndex)
    for try = 1, GEAR_TRIES do
        local mission, missionType = AK.generateOnField(st.type, field, fruitIndex)
        if mission == nil or not st.useLease or try == GEAR_TRIES or (mission:getVehicleVariant() or "") == st.leaseVariant then
            return mission, missionType
        end
        mission:delete()
    end
end

---true = der Ausgabeplatz am Shop ist belegt
local function isSpaceBlocked(mission)
    if not AK.cfg("leaseCheckServer") or mission.isSpawnSpaceAvailable == nil or mission.vehiclesToLoad == nil then
        return false
    end
    local ok, free = pcall(mission.isSpawnSpaceAvailable, mission)
    return ok and free == false
end

local PREPARED, STARTED, RETRY = "prepared", "started", "retry"

---Antworten des Spiels, nach denen ein neuer Versuch mit einem neuen Auftrag lohnt
local function isRetryState(state)
    return state == MissionStartState.PENDING_MISSION or state == MissionStartState.NOT_AVAILABLE_ANYMORE
        or state == MissionStartState.CANNOT_BE_STARTED_NOW
end

---den Auftrag eines Schritts anlegen und anmelden: PREPARED und die Frucht der Saat oder der Textschluessel, warum es nicht geht
local function prepareStep(c, index)
    local st = c.steps[index]
    local field = AK.getFieldById(st.fieldId)
    if AK.countServerMissions() > AK.cfg("maxRunningServer") then
        return "akb_off_server"
    end
    local dueMonth = AK.getFinishMonth(st)
    if dueMonth < AK.cal.monthNo() then
        return "akb_err_field"      -- der Monat wechselte, waehrend der Start noch wartete
    end
    AK.removeOpenMission(field)
    local fruit = AK.getSowFruit(c, st, field)
    if st.type == "sowMission" and fruit == nil then
        return "akb_err_field"
    end
    if fruit ~= nil then
        st.fruit = fruit.name
    end
    local mission, missionType = generate(st, field, fruit ~= nil and fruit.index or nil)
    if mission == nil then
        return "akb_err_field"
    end
    if st.useLease then
        local isNewGear = AK.setLease(mission, st)
        local note = st.leaseCount == 0 and "akb_off_noGear" or isSpaceBlocked(mission) and "akb_off_space" or nil
        if note ~= nil then
            mission:delete()
            return note
        elseif isNewGear then
            AK.notifyFarm(st.farmId, "akb_gear_changed", AK.getGearArg(st), "$" .. st.leaseCost)
        end
    end
    AK.setMissionDeadline(mission, AK.getFinishMonth(st))
    AK.forcing = true
    g_missionManager:registerMission(mission, missionType)
    AK.forcing = false
    bind(c, index, mission)
    AK.touch(c)      -- der Mitspieler zeigt den Auftrag sonst kurz als offenen Einzelauftrag
    return PREPARED, fruit
end

---den angemeldeten Auftrag starten: STARTED, RETRY oder der Textschluessel, warum es nicht geht
local function startStep(c, index, fruit)
    local st = c.steps[index]
    local mission = st.mission
    starting = true
    local ok, state = pcall(g_missionManager.startMission, g_missionManager, mission, st.farmId, st.useLease)
    starting = false
    if ok and state == MissionStartState.OK then
        st.state, st.dueMonth = "running", AK.getFinishMonth(st)
        if fruit ~= nil and c.kind ~= "evening" then
            c.fruit = fruit.name
        end
        return STARTED
    end
    local noNumber = mission.activeMissionId == 0
    AK.releaseMission(st)
    if not ok then
        error(state, 0)
    elseif noNumber then
        return "akb_off_server"
    end
    return isRetryState(state) and RETRY or "akb_off_role"
end

local function onStarted(c, index)
    local st = c.steps[index]
    AK.touch(c)
    AK.startedAt[c.id .. "/" .. index] = getTimeSec ~= nil and getTimeSec() or nil
    AK.log("Vertrag %d: %s auf Feld %d gestartet (Hof %d)", c.id, st.type, st.fieldId, st.farmId)
    AK.notifyFarm(st.farmId, "akb_farm_started", st.by, AK.getWorkArg(st), st.fieldId)
    if st.dueMonth <= AK.cal.monthNo() then
        AK.notifyFarm(st.farmId, "akb_farm_thisMonth", AK.getWorkArg(st), st.fieldId)      -- Saat im letzten Monat: vorher nicht schlafen
    end
end

---einmal je Sekunde ein halber Start. Was nicht klappt, stellt sich hinten an und haelt die anderen nicht auf.
local function processQueue()
    for i = #queue, 1, -1 do
        local c = AK.getContract(queue[i].id)
        if c == nil or c.steps[queue[i].index].state ~= "queued" then
            table.remove(queue, i)
        end
    end
    if #queue == 0 then
        return
    end
    if isPreparing() then
        for i = #queue, 1, -1 do
            local entry = queue[i]
            entry.tries = entry.tries + 1
            if entry.tries >= MAX_TRIES then
                table.remove(queue, i)
                giveBack(AK.getContract(entry.id), entry.index, "akb_off_server")
            end
        end
        return
    end
    local entry = table.remove(queue, 1)
    if entry.isPrepared and AK.getContract(entry.id).steps[entry.index].mission == nil then
        -- das Spiel hat den angemeldeten Auftrag wieder geloescht: hinten anstellen, dann einen neuen anlegen
        entry.isPrepared = false
        table.insert(queue, entry)
        entry = table.remove(queue, 1)
    end
    local c = AK.getContract(entry.id)
    local ok, result, fruit = pcall(entry.isPrepared and startStep or prepareStep, c, entry.index, entry.fruit)
    if not ok then
        AK.log("Fehler beim Starten von Vertrag %d, Schritt %d: %s", c.id, entry.index, tostring(result))
        giveBack(c, entry.index, "akb_err_unknown")
    elseif result == STARTED then
        onStarted(c, entry.index)
    elseif result ~= PREPARED and result ~= RETRY then
        giveBack(c, entry.index, result)
    else
        entry.tries, entry.isPrepared, entry.fruit = entry.tries + 1, result == PREPARED, fruit
        if entry.tries >= MAX_TRIES then
            giveBack(c, entry.index, "akb_err_field")
        else
            table.insert(queue, entry.isPrepared and 1 or #queue + 1, entry)
        end
    end
end

---------------------------------------------------------------------------------------------------
-- Fertig, verpasst, abgerechnet
---------------------------------------------------------------------------------------------------

local toDismiss, toDelete = {}, {}  -- gescheiterte Auftraege: in der naechsten Sekunde aufraeumen, nicht mitten in finish

local function onMissionFinished(mission, finishState)
    local c, index = AK.getEntry(mission)
    local st = c ~= nil and c.steps[index] or nil
    if st == nil or st.state ~= "running" then
        return
    end
    if finishState == MissionFinishState.SUCCESS then
        st.state = "finished"
        AK.touch(c)
        AK.notifyFarm(st.farmId, "akb_farm_stepDone", AK.getWorkArg(st), st.fieldId)
    elseif mission.failedToLoadVehicles then
        -- ein Leihgeraet liess sich nicht laden: das Spiel berechnet keine Miete. Nur loeschen: Abrechnen macht das Feld fertig
        unbind(st)
        table.insert(toDelete, mission)
        giveBack(c, index, "akb_err_gear")
    else
        st.state = finishState == MissionFinishState.TIMED_OUT and "missed" or "failed"
        AK.touch(c)
        table.insert(toDismiss, mission)
    end
end

---den Auftrag eines Schritts abrechnen (Lohn, Miete) und entfernen
local function dismiss(mission)
    if exists(mission) then
        g_missionManager:dismissMission(mission)
    end
end

local function cleanUp()
    for _, mission in ipairs(toDelete) do
        if exists(mission) then
            mission:delete()
        end
    end
    local missions = toDismiss
    toDismiss, toDelete = {}, {}
    for _, mission in ipairs(missions) do
        local c = AK.getEntry(mission)
        dismiss(mission)
        if c ~= nil then
            AK.checkContract(c)
        end
    end
end

---Wird der Lohn dieses Schritts fuer das Fahrzeug einbehalten? Freiwillige Arbeit zaehlt nicht zur Gesamtsumme, sie wird normal bezahlt.
function AK.isHeld(c, st)
    return c.vehicle ~= nil and not st.optional
end

---Was das Abrechnen eines Schritts auf dem Konto bewegt hat: Lohn (ausser dem einbehaltenen), Miete, was das Spiel abzog oder erstattete
function AK.getBooked(c, st)
    local pay = st.state == "paid" and not AK.isHeld(c, st) and st.pay or 0
    return pay - (st.useLease and st.leaseCost or 0) + st.extra
end

---derselbe Betrag fuer mehrere Schritte zusammen als Wert fuer Meldungen, siehe AK.argText; einbehaltener Lohn steht dabei
function AK.getBookedArg(c, steps)
    local held, booked = 0, 0
    for _, st in ipairs(steps) do
        held = held + (st.state == "paid" and AK.isHeld(c, st) and st.pay or 0)
        booked = booked + AK.getBooked(c, st)
    end
    if held == 0 then
        return "$" .. booked
    elseif booked == 0 then
        return "@akb_sum_held|$" .. held
    end
    return "@akb_sum_heldMore|$" .. held .. "|$" .. booked
end

---Schritt ist bezahlt; den Lohn eines Fahrzeug-Vertrags behaelt das Buch ein (AK.isPaidAsVehicle: das Spiel zahlt ihn dann nicht)
local function setPaid(c, st)
    st.state = "paid"
    if AK.isHeld(c, st) then
        c.heldMoney = c.heldMoney + st.pay
    else
        c.heldMoney = c.heldMoney + AK.getFinalPart(c, st)      -- Schlusszahlung, sonst 0
    end
end

---fertigen Schritt abrechnen. Der Lohn kommt vom Spiel (dismissStep), ohne Auftrag zahlt das Buch.
function AK.settleStep(c, index)
    local st = c.steps[index]
    if st.mission ~= nil then
        dismiss(st.mission)
        return
    end
    setPaid(c, st)
    AK.pay(st.farmId, AK.getBooked(c, st))
    AK.onStepPaid(c, index)
end

local isAutoSettling = false

---letzter Tag des Monats, spaeter Abend: ein fertiges Feld waechst erst nach dem Abrechnen weiter
function AK.settleFinished()
    isAutoSettling = true
    for _, id in ipairs({unpack(AK.book.order)}) do
        local c = AK.getContract(id)
        for i, st in ipairs(c ~= nil and c.steps or {}) do
            if st.state == "finished" then
                AK.settleStep(c, i)
            end
        end
    end
    isAutoSettling = false
end

---laufenden Auftrag eines Schritts abbrechen: kein Lohn, die Geraete gehen zurueck, ihre Miete ist faellig
function AK.abortStep(c, index)
    local st = c.steps[index]
    local mission = st.mission
    if mission == nil or not mission:getWasStarted() then
        AK.releaseMission(st)
        st.useLease = false     -- noch nicht gestartet: keine Miete
    end
    st.state = "failed"
    if st.mission ~= nil and exists(mission) then
        g_missionManager:cancelMission(mission)
        dismiss(mission)
    end
end

---Das Spiel rechnet den Auftrag eines Schritts ab, ueber das Auftragsbuch oder ueber sein eigenes Menue. Was es ausser Lohn und Miete
---gebucht hat, merkt sich der Schritt.
local function dismissStep(mission, superFunc, c, index, ...)
    local st = c.steps[index]
    local isDone = mission.finishState == MissionFinishState.SUCCESS and st.state == "finished"
    if isDone then
        setPaid(c, st)      -- vor dem Geld: nichts doppelt
    end
    AK.touch(c)
    superFunc(mission, ...)
    st.extra = 0
    st.extra = math.floor(mission:getTotalReward() + 0.5) - AK.getBooked(c, st)
    if isDone then
        AK.notifyFarm(st.farmId, isAutoSettling and "akb_farm_autoSettled" or "akb_farm_settled", AK.getWorkArg(st), st.fieldId,
            AK.getBookedArg(c, {st}))
        AK.onStepPaid(c, index)
    end
end

local workedAt = {}     -- Feldnummer -> g_time, zu der dort ein begonnener Auftrag wegfiel

---Zeigt das Feld nach einem Auftrag evtl. noch den alten Zustand?
function AK.isFieldChanging(fieldId)
    local since = workedAt[fieldId]
    return since ~= nil and g_time - since < AK.FIELD_SECONDS * 1000
end

---Ein Auftrag ist weg. Nach dem Abrechnen ist das normal.
local function onMissionRemoved(mission)
    local fieldId = AK.getFieldId(mission)
    if fieldId ~= nil and mission:getWasStarted() then
        workedAt[fieldId] = g_time
    end
    local c, index = AK.getEntry(mission)
    if c == nil then
        return
    end
    local st = c.steps[index]
    unbind(st)
    AK.touch(c)
    if st.state == "running" then
        st.state, st.useLease = "ready", false
    elseif st.state == "finished" then
        AK.settleStep(c, index)
    end
end

---------------------------------------------------------------------------------------------------
-- Nach dem Laden: Schritte und Auftraege des Spielstands wieder verbinden
---------------------------------------------------------------------------------------------------

---Auftrag eines Schritts ohne uniqueId (Kette bis 0.4.2): Art und Feld
local function findOldMission(st)
    for _, m in ipairs(g_missionManager.missions) do
        if AK.getEntry(m) == nil and AK.getTypeName(m) == st.type and AK.getFieldId(m) == st.fieldId then
            return m
        end
    end
    return nil
end

---Umgewandelte Kette: den Lohn uebernehmen, den der Auftrag bis jetzt gezeigt hat
local function bindOldStep(c, index)
    local st = c.steps[index]
    local mission = findOldMission(st)
    if mission == nil then
        return
    end
    if st.state == "ready" and mission.status == MissionStatus.CREATED then
        st.pay = math.floor(AK.getMissionReward(mission))
    elseif mission.farmId == st.farmId and (st.state == "running" or (st.state == "paid" and mission.status == MissionStatus.FINISHED)) then
        st.pay = math.floor(AK.getMissionReward(mission))
        st.useLease = mission.spawnedVehicles == true
        st.state = "running"
        bind(c, index, mission)
    end
end

local function bindStep(c, index)
    local st = c.steps[index]
    if st.uniqueId == "" then
        bindOldStep(c, index)
    else
        st.mission = g_missionManager:getMissionByUniqueId(st.uniqueId)
    end
    local mission = st.mission
    if st.state == "queued" or (st.state == "running" and mission == nil) then
        AK.releaseMission(st)       -- angemeldet, aber noch nicht gestartet
        mission = nil
        st.state, st.useLease = "ready", false
    elseif st.state == "finished" and mission == nil then
        AK.settleStep(c, index)
    elseif mission ~= nil and mission.status == MissionStatus.FINISHED then
        if mission.finishState == MissionFinishState.SUCCESS then
            st.state = "finished"
        else
            st.state = mission.finishState == MissionFinishState.TIMED_OUT and "missed" or "failed"
            table.insert(toDismiss, mission)
        end
    end
    if mission == nil then
        AK.stepByUid[st.uniqueId] = nil
        st.uniqueId = ""
    elseif mission.vehiclesToLoad ~= nil then
        mission.vehiclesToLoad = {unpack(mission.vehiclesToLoad)}   -- eigene Liste, siehe AK.setLease
    end
end

---Schritte schon vor den Auftraegen des Spielstands anmelden: laeuft einer sofort ab, kommt er trotzdem beim Schritt an
local function indexSteps()
    AK.stepByUid = {}
    for _, c in pairs(AK.book.contracts) do
        for i, st in ipairs(c.steps) do
            if st.uniqueId ~= "" then
                AK.stepByUid[st.uniqueId] = {c = c, index = i}
            end
        end
    end
end

---einmal, wenn der Spielstand ganz da ist
function AK.bindLoaded()
    AK.convertOld()
    -- Angebote mit altem Lohn oder alter Miete verschwinden, angenommene Vertraege behalten beides. Ohne Feldarbeit (Lieferung, Los,
    -- Fabrik der Karte) aendert sich nichts. Die Regel steht im Spielstand: jeder Spielstand holt das fuer sich nach
    if (AK.book.rules or 0) < AK.OFFER_RULES then
        AK.book.rules = AK.OFFER_RULES
        for _, id in ipairs({unpack(AK.book.order)}) do
            local c = AK.getContract(id)
            if c ~= nil and c.state == "offer" and c.kind ~= "delivery" and c.kind ~= "lot" and c.kind ~= "toll" then
                AK.dropOffer(c)
            end
        end
    end
    for _, id in ipairs({unpack(AK.book.order)}) do
        local c = AK.getContract(id)
        if c.state == "active" then
            for i in ipairs(c.steps) do
                bindStep(c, i)
            end
            AK.touch(c)
        end
        AK.fillStepFruits(c)
    end
end

---------------------------------------------------------------------------------------------------
-- Lohn: Vertraege zahlen den festen Lohn des Schritts, Einzelauftraege Mindestlohn mal Zufallsfaktor
-- (Server und Mitspieler rechnen gleich)
---------------------------------------------------------------------------------------------------

---alle Auftragsarten, auch die anderer Mods
function AK.getMissionClasses()
    local classes = {AbstractMission, AbstractFieldMission}
    for _, mt in ipairs(g_missionManager ~= nil and g_missionManager.missionTypes or {}) do
        table.insert(classes, mt.classObject)
    end
    return classes
end

AK.wrappedReward = {}

local function wrapReward(cls)
    if cls == nil or AK.wrappedReward[cls] or rawget(cls, "getReward") == nil then
        return
    end
    AK.wrappedReward[cls] = true
    local orig = cls.getReward
    cls.getReward = function(self, ...)
        if AK.inReward then
            return orig(self, ...)
        end
        local c, index = AK.getEntry(self)
        if c ~= nil then
            return c.steps[index].pay
        end
        AK.inReward = true
        local ok, r = pcall(orig, self, ...)
        AK.inReward = false
        if not ok then
            error(r)
        end
        if type(r) == "number" and self.field ~= nil then
            r = math.max(r * AK.cfg("payScale"), AK.getRewardFloor(AK.getAreaHa(self), AK.getTypeName(self))) * AK.getFactor(self)
        end
        return r
    end
end

---beim Start, wenn alle Auftragsarten angemeldet sind
function AK.wrapRewards()
    for _, cls in ipairs(AK.getMissionClasses()) do
        wrapReward(cls)
    end
end

function AK.getMissionReward(mission)
    local ok, reward = pcall(mission.getReward, mission)
    return ok and reward or 0
end

---------------------------------------------------------------------------------------------------
-- Haken: MissionManager
---------------------------------------------------------------------------------------------------

local function isActive()
    return g_server ~= nil and AK.isInitialized
end

---Einzelauftrag: vor dem Start die laengere Frist, bei einer Absage die alte zurueck
local function startSingle(self, superFunc, mission, farmId, spawnVehicles, ...)
    local endDate = mission.endDate
    if endDate ~= nil and endDate.endDay < AK.cal.endDay(AK.cal.monthNo() + AK.cfg("singleMonths")) and not AK.endsInWinter(AK.getTypeName(mission)) then
        AK.setMissionDeadline(mission, AK.cal.monthNo() + AK.cfg("singleMonths"))
    end
    local state = superFunc(self, mission, farmId, spawnVehicles, ...)
    if state ~= MissionStartState.OK then
        if endDate ~= nil and exists(mission) then
            mission:setEndDate(endDate.endDay, endDate.endDayTime)
            AK.sendDeadline(mission)
        end
        return state
    end
    if AK.actor ~= nil then
        AK.notifyContract(farmId, AK.actor, mission, "taken")
    end
    if mission.field ~= nil then
        AK.dropOffersOnField(mission.field:getId())
    end
    return state
end

AK.hookOverwrite(MissionManager, "startMission", function(self, superFunc, mission, farmId, spawnVehicles, ...)
    if not isActive() or starting or mission == nil then
        return superFunc(self, mission, farmId, spawnVehicles, ...)
    elseif AK.getEntry(mission) ~= nil then
        return MissionStartState.CANNOT_BE_STARTED_NOW      -- Schritte starten nur ueber das Auftragsbuch
    elseif spawnVehicles and isSpaceBlocked(mission) then
        AK.log("Start mit Leihgeraeten abgelehnt: Ausgabeplatz belegt (%s, Hof %s)", tostring(AK.getMissionKey(mission)), tostring(farmId))
        AK.notify(farmId, "ak_notify_spaceBlocked")
        return MissionStartState.CANNOT_BE_STARTED_NOW
    end
    return startSingle(self, superFunc, mission, farmId, spawnVehicles, ...)
end, "MissionManager.startMission")

-- Server und Mitspieler: Schritte eines Vertrags zaehlen nicht zur Grenze des Spiels, sie haben eigene (maxRunningSteps)
AK.hookOverwrite(MissionManager, "hasFarmReachedMissionLimit", function(self, superFunc, farmId, ...)
    if not AK.isInitialized then
        return superFunc(self, farmId, ...)
    elseif starting then
        return false
    end
    local total = 0
    for _, m in ipairs(self.missions) do
        if m.farmId == farmId and m:getWasStarted() and AK.getEntry(m) == nil then
            total = total + 1
        end
    end
    return total >= MissionManager.MAX_MISSIONS_PER_FARM
end, "MissionManager.hasFarmReachedMissionLimit")

---neuer Einzelauftrag: Zufallslohn, Geld oder Fahrzeug, Groessen-Mix
local function onSingleRegistered(mission)
    if mission.vehiclesToLoad ~= nil then
        mission.vehiclesToLoad = {unpack(mission.vehiclesToLoad)}   -- eigene Liste, siehe AK.setLease
    end
    if AK.cfg("enabled") then
        AK.assignFactor(mission)
        AK.assignVehicle(mission)
        AK.checkQuota(mission)
        AK.markDirty()
    end
end

AK.hookAppend(MissionManager, "registerMission", function(self, mission)
    if isActive() and not AK.forcing then
        local ok, err = pcall(onSingleRegistered, mission)
        if not ok then
            AK.log("Fehler (neuer Auftrag): %s", tostring(err))
        end
    end
end, "MissionManager.registerMission")

AK.hookAppend(MissionManager, "removeMission", function(self, mission)
    if isActive() then
        local ok, err = pcall(onMissionRemoved, mission)
        if not ok then
            AK.log("Fehler (Auftrag entfernt): %s", tostring(err))
        end
    end
end, "MissionManager.removeMission")

---------------------------------------------------------------------------------------------------
-- Haken: AbstractMission
---------------------------------------------------------------------------------------------------

AK.hookAppend(AbstractMission, "finish", function(mission, finishState)
    if isActive() then
        local ok, err = pcall(onMissionFinished, mission, finishState)
        if not ok then
            AK.log("Fehler (Auftrag fertig): %s", tostring(err))
        end
    end
end, "AbstractMission.finish")

-- ein Fahrzeug ersetzt den Lohn; Miete und andere Abzuege bleiben. Auch beim Mitspieler, damit die Abrechnung stimmt.
AK.hookOverwrite(AbstractMission, "getActualReward", function(self, superFunc, ...)
    if AK.isInitialized and AK.isPaidAsVehicle(self) then
        return 0
    end
    return superFunc(self, ...)
end, "AbstractMission.getActualReward")

-- Miete, wie sie im Vertrag steht: aendert jemand die Schwierigkeit, rechnet das Spiel sonst mit einem neuen Satz.
-- Einzelauftraege auf einem Feld: derselbe Anteil am Lohn wie im Auftragsbuch. Server und Mitspieler rechnen gleich.
AK.hookOverwrite(AbstractMission, "getVehicleCosts", function(self, superFunc, ...)
    if AK.isInitialized then
        local c, index = AK.getEntry(self)
        if c ~= nil and c.steps[index].useLease then
            return c.steps[index].leaseCost
        end
        if c == nil and self.field ~= nil and self.vehiclesToLoad ~= nil and #self.vehiclesToLoad > 0 then
            return math.max(superFunc(self, ...), AK.getLeaseShareCost(AK.getMissionReward(self), AK.getSizeClass(self)))
        end
    end
    return superFunc(self, ...)
end, "AbstractMission.getVehicleCosts")

local function dismissSingle(mission, superFunc, ...)
    local key, who, farmId = AK.getMissionKey(mission), AK.actor, mission.farmId
    local vehicle = AK.vehicleRewards[key or ""]
    local money = AK.getMissionReward(mission)
    superFunc(mission, ...)
    if vehicle ~= nil and AK.vehicleRewards[key] == vehicle then    -- nur einmal, auch bei doppeltem Abrechnen
        AK.vehicleRewards[key] = nil
        AK.reward.add(farmId, vehicle, money, 0)
    end
    if who ~= nil then
        AK.notifyContract(farmId, who, mission, "collected")
    end
end

AK.hookOverwrite(AbstractMission, "dismiss", function(self, superFunc, ...)
    if not isActive() or self.status ~= MissionStatus.FINISHED then
        return superFunc(self, ...)
    end
    local c, index = AK.getEntry(self)
    if c ~= nil then
        return dismissStep(self, superFunc, c, index, ...)
    elseif self.finishState == MissionFinishState.SUCCESS then
        return dismissSingle(self, superFunc, ...)
    end
    return superFunc(self, ...)
end, "AbstractMission.dismiss")

---------------------------------------------------------------------------------------------------
-- Haken: Leihgeraete nach dem Laden eines Spielstands. Das Spiel sucht sie erst, wenn der Auftrag das erste Mal laeuft. Ein Server, der
-- ohne Spieler pausiert, kommt nicht dazu und speichert den Auftrag dann ohne Geraete. Beim naechsten Beitritt stellt das Spiel neue
-- dazu, und die alten bleiben fuer immer stehen.
---------------------------------------------------------------------------------------------------

---die gespeicherten Geraete suchen, wie AbstractMission:update
local function findSavedVehicles(mission)
    local pending = mission.pendingVehicleUniqueIds
    for i = #(pending or {}), 1, -1 do
        local vehicle = g_currentMission.vehicleSystem:getVehicleByUniqueId(pending[i])
        if vehicle ~= nil then
            table.remove(pending, i)
            table.insert(mission.vehicles, vehicle)
        end
    end
    if pending ~= nil and #pending == 0 then
        mission.pendingVehicleUniqueIds = nil
    end
end

---Leihgeraet, das zu keinem Auftrag gehoert
local function isStray(vehicle)
    if vehicle.propertyState ~= VehiclePropertyState.MISSION or vehicle:getIsBeingDeleted() then
        return false
    end
    for _, m in ipairs(g_missionManager.missions) do
        for _, v in ipairs(m.vehicles or {}) do
            if v == vehicle then
                return false
            end
        end
        for _, id in ipairs(m.pendingVehicleUniqueIds or {}) do
            if id == vehicle.uniqueId then
                return false
            end
        end
    end
    return true
end

---Fehlende Geraete aus denen nehmen, die der Hof noch hat: so ein Spielstand ist schon ohne Verbindung gespeichert
local function adoptVehicles(mission)
    for _, info in ipairs(mission.vehiclesToLoad or {}) do
        local isThere = false
        for _, v in ipairs(mission.vehicles) do
            isThere = isThere or v.configFileName == info.filename
        end
        for _, v in ipairs(isThere and {} or g_currentMission.vehicleSystem.vehicles) do
            if v.configFileName == info.filename and v:getOwnerFarmId() == mission.farmId and isStray(v) then
                table.insert(mission.vehicles, v)
                AK.log("Leihgeraet %s gehoert wieder zu seinem Auftrag (Hof %d)", info.filename, mission.farmId)
                break
            end
        end
    end
end

AK.hookOverwrite(AbstractMission, "update", function(self, superFunc, ...)
    if self.isServer and self.tryToAddMissingVehicles and AK.isInitialized then
        local ok, err = pcall(function()
            findSavedVehicles(self)
            if self.pendingVehicleUniqueIds == nil then
                adoptVehicles(self)
            end
        end)
        if not ok then
            AK.log("Fehler (Leihgeraete suchen): %s", tostring(err))
        end
    end
    return superFunc(self, ...)
end, "AbstractMission.update")

AK.hookOverwrite(AbstractMission, "saveToXMLFile", function(self, superFunc, ...)
    if self.pendingVehicleUniqueIds ~= nil then
        local ok, err = pcall(findSavedVehicles, self)
        if not ok then
            AK.log("Fehler (Leihgeraete speichern): %s", tostring(err))
        end
    end
    return superFunc(self, ...)
end, "AbstractMission.saveToXMLFile")

---------------------------------------------------------------------------------------------------
-- Haken: Felder laufender Vertraege gehoeren dem Vertrag
---------------------------------------------------------------------------------------------------

AK.hookOverwrite(FieldManager, "getFieldForMission", function(self, superFunc, ...)
    local field = superFunc(self, ...)
    if field ~= nil and AK.isInitialized and AK.isReservedField(field:getId()) then
        return nil
    end
    return field
end, "FieldManager.getFieldForMission")

---Felder laufender Vertraege von der Arbeitsliste der Bauern nehmen. Sie ernten, grubbern und saeen sonst zwischen zwei Schritten.
function AK.guardFields()
    local pending, mapping = g_fieldManager.pendingFieldUpdates, g_fieldManager.pendingFieldUpdatesMapping
    if not AK.cfg("npcGuard") or pending == nil or mapping == nil then
        return
    end
    for i = #pending, 1, -1 do
        local field = pending[i]
        if AK.isReservedField(field:getId()) then
            table.remove(pending, i)
            mapping[field] = nil
        end
    end
end

-- beim Laden der Datei: das Spiel merkt sich die Funktion, wenn es die Karte laedt
AK.hookAppend(FieldManager, "onFinishedGrowthPeriod", function()
    if isActive() then
        local ok, err = pcall(AK.guardFields)
        if not ok then
            AK.log("Fehler (Arbeit der Bauern): %s", tostring(err))
        end
    end
end, "FieldManager.onFinishedGrowthPeriod")

---------------------------------------------------------------------------------------------------

local function reset()
    queue, toDismiss, toDelete, workedAt = {}, {}, {}, {}
end

AK.registerModule("Schritte", {
    onLoaded = function()
        reset()
        indexSteps()
    end,
    onSecond = function()
        if g_server ~= nil then
            cleanUp()
            processQueue()
        end
    end,
    onDeleteMap = function()
        reset()
        AK.stepByUid = {}
    end
})

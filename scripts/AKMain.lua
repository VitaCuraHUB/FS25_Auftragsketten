-- FS25_Auftragsketten - Start, Takt, Haken ins Spiel, Konsole

local AK = Auftragsketten

AK.timers = {broadcast = 0, second = 0}

---------------------------------------------------------------------------------------------------
-- Diagnose im Server-Log: was das Spiel bietet
---------------------------------------------------------------------------------------------------

local function logDiagnosis()
    AK.log("Version %s", AK.VERSION)
    AK.log("Diagnose: MAX_MISSIONS=%s MAX_MISSIONS_PER_FARM=%s FIELD_SIZE_MEDIUM=%s FIELD_SIZE_LARGE=%s Arbeitsliste der Bauern=%s",
        tostring(MissionManager.MAX_MISSIONS), tostring(MissionManager.MAX_MISSIONS_PER_FARM), tostring(AbstractFieldMission.FIELD_SIZE_MEDIUM),
        tostring(AbstractFieldMission.FIELD_SIZE_LARGE), tostring(g_fieldManager.pendingFieldUpdatesMapping ~= nil))
    local list = {}
    for _, mt in ipairs(g_missionManager.missionTypes) do
        table.insert(list, string.format("%s(max %s)", mt.name, tostring(mt.data.maxNumInstances)))
    end
    AK.log("Diagnose: Auftragsarten %s", table.concat(list, " "))
end

---------------------------------------------------------------------------------------------------
-- Start
---------------------------------------------------------------------------------------------------

---Ordner des Spielstands, nil = noch nie gespeichert
local function getSaveDir()
    local info = g_currentMission ~= nil and g_currentMission.missionInfo or nil
    return info ~= nil and info.savegameDirectory or nil
end

---Auftragsbuch lesen. Nach einem Fehler wird es in dieser Sitzung nicht gespeichert: die alte Datei bleibt (ABSave.lua kopiert sie mit).
---Darum gibt es dann auch keine Vertraege (book.broken), sie waeren nach dem Neustart weg.
local function loadBook()
    AK.loadFailed = false
    local dir = getSaveDir()
    if dir == nil then
        return
    end
    local ok, res = pcall(AK.loadBook, dir)
    if not ok or res == false then
        AK.loadFailed = true
        AK.book = AK.newBook()
        AK.book.broken = true
        AK.log("FEHLER beim Laden des Auftragsbuchs: %s", ok and "Datei nicht lesbar" or tostring(res))
    end
end

local function saveBook()
    local dir = getSaveDir()
    if dir == nil or AK.loadFailed then
        return
    end
    local ok, err = pcall(AK.saveBook, dir)
    if not ok then
        AK.log("FEHLER beim Speichern des Auftragsbuchs: %s", tostring(err))
    end
end

-- Stunden seit dem letzten Monatswechsel, solange onMonth noch aussteht; sonst nil
local monthWait = nil
local monthTime = 0
-- so lange (echte Zeit) wird hoechstens auf das Wachstum gewartet, falls das Spiel sein Ende nie meldet
local GROWTH_MAX_MS = 10 * 60 * 1000

---Waechst es gerade? Auf dem Dedicated Server dauerte das ueber eine Minute, im Einzelspieler wenige Sekunden.
local function isGrowing()
    local growth = g_currentMission.growthSystem
    return growth ~= nil and (growth.currentGrowthPeriod ~= nil or (growth.numEngineStepsActive or 0) > 0)
end

-- Monat des Spiels, den das Auftragsbuch schon kennt. Um Mitternacht stellt das Spiel den Monat um, meldet dann die Stunde und erst
-- danach den Monatswechsel: bei der Stunde passen Kalender und Felder nicht zusammen (Wintergetreide saehe aus, als wuerde es nie reif)
local knownPeriod = nil

local function getPeriod()
    local env = g_currentMission.environment
    return env ~= nil and env.currentPeriod or nil
end

---Hat der Monat gewechselt, aber das Wachstum ist noch nicht fertig? Dann stimmt der Zustand der Felder nicht.
function AK.isMonthPending()
    return monthWait ~= nil or knownPeriod ~= nil and getPeriod() ~= knownPeriod
end

local function reportMonth()
    if monthWait ~= nil then
        monthWait = nil
        AK.callModules("onMonth", AK.cal.monthNo(), AK.cal.period())
    end
end

local function onHour()
    if not AK.savegameReady then
        return
    end
    if knownPeriod ~= nil and getPeriod() ~= knownPeriod then
        knownPeriod = nil       -- der Monatswechsel kommt gleich; bleibt er aus, geht es mit der naechsten Stunde normal weiter
        return
    end
    knownPeriod = getPeriod()
    if monthWait ~= nil then
        monthWait = monthWait + 1
        -- beim Schlafen vergehen zwei Stunden, bevor die Felder fertig gewachsen sind
        if monthWait >= 2 and (not isGrowing() or (g_time or 0) - monthTime > GROWTH_MAX_MS) then
            reportMonth()
        end
    end
    AK.callModules("onHour")
end

---Nachrichten des Spiels fuer die Module. Gezaehlt wird der Monat beim Wechsel, gemeldet erst nach dem Wachstum.
---Vermutet: ohne Wachstum meldet das Spiel das nicht, darum spaetestens bei der zweiten vollen Stunde danach (onHour).
local function subscribe()
    local function on(messageType, func)
        g_messageCenter:subscribe(messageType, function(_, ...)
            if AK.savegameReady then
                func(...)
            end
        end, AK)
    end
    on(MessageType.HOUR_CHANGED, onHour)
    on(MessageType.PERIOD_CHANGED, function()
        reportMonth()
        AK.callModules("onMonthEnd")
        AK.book.monthNo = AK.book.monthNo + 1
        monthWait, monthTime, knownPeriod = 0, g_time or 0, getPeriod()
        AK.markDirty()
    end)
    on(MessageType.FINISHED_GROWTH_PERIOD, reportMonth)
    on(MessageType.FARM_DELETED, function(farmId)
        AK.callModules("onFarmDeleted", farmId)
    end)
    g_messageCenter:subscribe(MessageType.SAVEGAME_LOADED, function()
        AK.savegameLoadedMsg = true
    end, AK)
end

function AK.onMissionLoaded()
    if AK.isInitialized then
        return
    end
    AK.isInitialized = true
    AK.wrapMissionClasses()
    AK.wrapRewards()
    if g_server ~= nil then
        AK.loadSettings()
        loadBook()
        subscribe()
        logDiagnosis()
        addConsoleCommand("akStatus", "Auftragsbuch: alle Vertraege anzeigen", "consoleStatus", AK)
        addConsoleCommand("akOffer", "Auftragsbuch: neues Angebot erzeugen (" .. table.concat(AK.KINDS, "|") .. ")", "consoleOffer", AK)
        addConsoleCommand("akVehicles", "Auftragsketten: Fahrzeug-Zaehler je Auftragsart", "consoleVehicles", AK)
    else
        AK.settings = nil
        AK.client.joinTime = g_time or 0
    end
    AK.callModules("onLoaded")
end

---------------------------------------------------------------------------------------------------
-- Konsole: die Antworten stehen nur dort, nicht im Log
---------------------------------------------------------------------------------------------------

function AK:consoleVehicles()
    return "Fahrzeug-Zaehler (Angebote/moegliche Auftraege, geliefert): " .. AK.getVehicleCounter()
end

function AK:consoleStatus()
    local lines = {string.format("Monat %d, %d Vertraege", AK.cal.monthNo(), #AK.book.order)}
    for _, id in ipairs(AK.book.order) do
        local c = AK.getContract(id)
        local steps = {}
        for _, st in ipairs(c.steps) do
            table.insert(steps, string.format("%s@%d=%s %d (bis %d) %s", st.type, st.fieldId, st.state, st.pay, st.dueMonth, st.note))
        end
        table.insert(lines, string.format("#%d %s %s %s Hof %d: %s", c.id, c.kind, c.tier, c.state, c.farmId, table.concat(steps, ", ")))
    end
    return table.concat(lines, "\n")
end

function AK:consoleOffer(kind)
    local c = AK.addTestOffer(kind or "evening")
    return c ~= nil and string.format("Neues Angebot: Vertrag %d", c.id) or "Kein passendes Feld gefunden"
end

---------------------------------------------------------------------------------------------------
-- Takt
---------------------------------------------------------------------------------------------------

local listener = {}

function listener:loadMap(name)
end

function listener:deleteMap()
    AK.callModules("onDeleteMap")
    if g_messageCenter ~= nil and g_messageCenter.unsubscribeAll ~= nil then
        pcall(g_messageCenter.unsubscribeAll, g_messageCenter, AK)
    end
    AK.book = AK.newBook()
    monthWait, knownPeriod = nil, nil
    AK.isInitialized = false
    AK.savegameReady = false
    AK.savegameLoadedMsg = false
    AK.startDelay = nil
end

---Takt fuer die Module: jedes Bild und jede echte Sekunde
local function updateModules(dt)
    AK.callModules("onUpdate", dt)
    AK.timers.second = AK.timers.second - dt
    if AK.timers.second <= 0 then
        AK.timers.second = 1000
        AK.callModules("onSecond")
    end
end

---Server: erst wenn die Auftraege des Spielstands da sind, laesst sich das Buch mit ihnen vergleichen
local function isSavegameReady(dt)
    if not AK.savegameReady then
        AK.startDelay = (AK.startDelay or 15000) - dt
        if AK.startDelay <= 0 or AK.savegameLoadedMsg then
            AK.savegameReady = true
            knownPeriod = getPeriod()       -- sonst fehlte nach einem Neustart kurz vor Mitternacht der Schutz in onHour
            AK.log("Start des Auftragsbuchs (%d Vertraege, %d Auftraege)", #AK.book.order, #g_missionManager.missions)
        end
    end
    return AK.savegameReady
end

---Mitspieler: beim Server nachfragen, wenn nach dem Beitritt kein Stand kam
local function requestState()
    local c, now = AK.client, g_time or 0
    if not c.received and c.joinTime ~= nil and now - c.joinTime > 10000 and now - c.lastRequest > 30000 then
        c.lastRequest = now
        local connection = g_client:getServerConnection()
        if connection ~= nil then
            connection:sendEvent(AKRequestStateEvent.new())
        end
    end
end

function listener:update(dt)
    if not AK.isInitialized then
        return
    end
    if g_server ~= nil then
        if not isSavegameReady(dt) then
            return
        end
        updateModules(dt)
        AK.timers.broadcast = AK.timers.broadcast - dt
        if AK.dirty and AK.timers.broadcast <= 0 then
            AK.timers.broadcast = 500
            AK.broadcastState()
        end
    elseif g_client ~= nil then
        requestState()
        updateModules(dt)
    end
end

addModEventListener(listener)

---------------------------------------------------------------------------------------------------
-- Haken ins Spiel; die fuer Auftraege und Felder stehen in ABSteps.lua
---------------------------------------------------------------------------------------------------

AK.hookAppend(Mission00, "loadMission00Finished", function(mission, ...)
    local ok, err = pcall(AK.onMissionLoaded)
    if not ok then
        AK.log("FEHLER beim Start: %s", tostring(err))
    end
end, "Mission00.loadMission00Finished")

AK.hookAppend(FSBaseMission, "onConnectionFinishedLoading", function(mission, connection, ...)
    if g_server ~= nil and connection ~= nil and AK.isInitialized then
        connection:sendEvent(AKStateEvent.new())
        AK.callModules("onPlayerJoined", connection, AK.getConnectionFarmId(connection))
    end
end, "FSBaseMission.onConnectionFinishedLoading")

AK.hookAppend(FSBaseMission, "onStartMission", function(mission, ...)
    if AK.isInitialized then
        AK.callModules("onStartMission")
    end
end, "FSBaseMission.onStartMission")

AK.hookAppend(FSCareerMissionInfo, "saveToXMLFile", function(missionInfo, ...)
    if g_server ~= nil and AK.isInitialized then
        saveBook()
    end
end, "FSCareerMissionInfo.saveToXMLFile")

---Name des Spielers hinter einer Verbindung, nil wenn nicht sicher
function AK.getPlayerName(connection)
    if connection == nil or g_currentMission == nil then
        return nil
    end
    local info = g_currentMission.missionDynamicInfo
    local users = g_currentMission.userManager
    if info == nil or not info.isMultiplayer or users == nil or users.getUserByConnection == nil then
        return nil
    end
    local ok, name = pcall(function()
        local user = users:getUserByConnection(connection)
        return user ~= nil and user:getNickname() or nil
    end)
    if ok and type(name) == "string" and name ~= "" then
        return name
    end
    return nil
end

---Server: Hof des Spielers hinter einer Verbindung, 0 = keiner. Nie dem Hof in einer Nachricht glauben.
function AK.getConnectionFarmId(connection)
    local ok, farmId = pcall(function()
        local user = g_currentMission.userManager:getUserByConnection(connection)
        local farm = user ~= nil and g_farmManager:getFarmByUserId(user:getId()) or nil
        return farm ~= nil and farm.farmId or nil
    end)
    return ok and farmId or FarmManager.SPECTATOR_FARM_ID
end

---solange das Spiel den Wunsch eines Spielers ausfuehrt, steht sein Name in AK.actor
local function hookPlayerEvent(cls, label)
    if cls == nil or cls.run == nil then
        AK.log("Warnung: %s fehlt - Meldungen ohne Spielernamen", label)
        return
    end
    local orig = cls.run
    cls.run = function(self, connection, ...)
        local before = AK.actor
        if g_server ~= nil and connection ~= nil and connection.getIsServer ~= nil and not connection:getIsServer() then
            AK.actor = AK.getPlayerName(connection)
        end
        local res = {pcall(orig, self, connection, ...)}
        AK.actor = before
        if not res[1] then
            error(res[2], 0)
        end
        return unpack(res, 2)
    end
end

hookPlayerEvent(MissionStartEvent, "MissionStartEvent")
hookPlayerEvent(MissionDismissEvent, "MissionDismissEvent")

---Einzelauftrag in Meldungen: Art und Feld, sonst (Holz, Steine, Transport) der Titel des Spiels
local function getContractArgs(mission)
    local t = AK.getTypeName(mission)
    local field = AK.getFieldId(mission)
    local key = "ak_type_" .. tostring(t)
    if field ~= nil and AK.text(key) ~= key then
        return "@" .. key, tostring(field)
    end
    local ok, title = pcall(mission.getTitle, mission)
    return (ok and title ~= nil) and tostring(title) or "@ak_contract", nil
end

function AK.notifyContract(farmId, who, mission, verb)
    local what, field = getContractArgs(mission)
    if field ~= nil then
        AK.notify(farmId, "ak_notify_" .. verb .. "Contract", who, what, field)
    else
        AK.notify(farmId, "ak_notify_" .. verb .. "Other", who, what)
    end
end

-- Mitspieler: Rueckfrage vor dem Mieten
AK.hookOverwrite(InGameMenuContractsFrame, "startContract", AK.startContractHook, "InGameMenuContractsFrame.startContract")

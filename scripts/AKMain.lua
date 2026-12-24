-- FS25_Auftragsketten - start, hooks, regular update, console commands

local AK = Auftragsketten

AK.timers = {maintain = 0, autoStart = 0, offers = 5000, broadcast = 0, second = 0}

---------------------------------------------------------------------------------------------------
-- Diagnosis (server log) - shows what the game offers, so a test can confirm the assumptions
---------------------------------------------------------------------------------------------------

function AK.logDiagnosis()
    AK.log("Version %s, Server=%s", AK.VERSION, tostring(g_server ~= nil))
    AK.log("Diagnose: MAX_MISSIONS=%s MAX_MISSIONS_PER_FARM=%s FIELD_SIZE_MEDIUM=%s FIELD_SIZE_LARGE=%s",
        tostring(MissionManager.MAX_MISSIONS), tostring(MissionManager.MAX_MISSIONS_PER_FARM),
        tostring(AbstractFieldMission ~= nil and AbstractFieldMission.FIELD_SIZE_MEDIUM),
        tostring(AbstractFieldMission ~= nil and AbstractFieldMission.FIELD_SIZE_LARGE))
    local list = {}
    for _, mt in ipairs(g_missionManager.missionTypes or {}) do
        table.insert(list, string.format("%s(max %s)", mt.name, tostring(mt.data ~= nil and mt.data.maxNumInstances)))
    end
    AK.log("Diagnose: Auftragsarten %s", table.concat(list, " "))
    local n = 0
    for _ in pairs(g_fieldManager ~= nil and g_fieldManager.fields or {}) do
        n = n + 1
    end
    AK.log("Diagnose: Felder %d, getFieldForMission=%s, getFieldById=%s, YesNoDialog.show=%s, InGameMenuContractsFrame.startContract=%s, isSpawnSpaceAvailable=%s",
        n, tostring(FieldManager ~= nil and FieldManager.getFieldForMission ~= nil),
        tostring(g_fieldManager ~= nil and g_fieldManager.getFieldById ~= nil),
        tostring(YesNoDialog ~= nil and YesNoDialog.show ~= nil),
        tostring(InGameMenuContractsFrame ~= nil and InGameMenuContractsFrame.startContract ~= nil),
        tostring(AbstractMission.isSpawnSpaceAvailable ~= nil))
    if FieldManager ~= nil then
        local npc = {}
        for k, v in pairs(FieldManager) do
            if type(v) == "function" and (string.find(k, "NPC") or string.find(k, "Npc")) then
                table.insert(npc, k)
            end
        end
        table.sort(npc)
        AK.log("Diagnose: FieldManager NPC-Funktionen: %s", table.concat(npc, " "))
    end
end

---------------------------------------------------------------------------------------------------
-- Start
---------------------------------------------------------------------------------------------------

---Ordner des Spielstands, nil = noch nie gespeichert
local function getSaveDir()
    local info = g_currentMission ~= nil and g_currentMission.missionInfo or nil
    return info ~= nil and info.savegameDirectory or nil
end

---Auftragsbuch lesen. Nach einem Fehler wird es in dieser Sitzung nicht gespeichert, die Datei bleibt, wie sie ist.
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
    if monthWait ~= nil then
        monthWait = monthWait + 1
        if monthWait >= 2 then
            reportMonth()
        end
    end
    AK.callModules("onHour")
end

---Monat und geloeschte Hoefe fuer die Module. Gezaehlt wird der Monat beim Wechsel, gemeldet erst nach dem Wachstum.
---Vermutet: ohne Wachstum meldet das Spiel das nicht, darum spaetestens bei der zweiten vollen Stunde danach (onHour).
local function subscribeModules()
    local function on(messageType, func)
        g_messageCenter:subscribe(messageType, function(_, ...)
            if AK.savegameReady then
                func(...)
            end
        end, AK)
    end
    on(MessageType.PERIOD_CHANGED, function()
        reportMonth()
        AK.book.monthNo = AK.book.monthNo + 1
        monthWait = 0
        AK.markDirty()
    end)
    on(MessageType.FINISHED_GROWTH_PERIOD, reportMonth)
    on(MessageType.FARM_DELETED, function(farmId)
        AK.callModules("onFarmDeleted", farmId)
    end)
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
        local ok, err = pcall(AK.load)
        if not ok then
            AK.log("FEHLER beim Laden der Ketten: %s", tostring(err))
        end
        loadBook()
        if g_messageCenter ~= nil and MessageType ~= nil and MessageType.HOUR_CHANGED ~= nil then
            g_messageCenter:subscribe(MessageType.HOUR_CHANGED, function()
                local okH, errH = pcall(AK.onHourChanged)
                if not okH then
                    AK.log("Fehler (Stunde): %s", tostring(errH))
                end
                onHour()
            end, AK)
        else
            AK.log("Warnung: MessageType.HOUR_CHANGED fehlt - Folge-Schritte werden nur alle paar Sekunden geprueft")
        end
        if g_messageCenter ~= nil and MessageType ~= nil and MessageType.SAVEGAME_LOADED ~= nil then
            g_messageCenter:subscribe(MessageType.SAVEGAME_LOADED, function()
                AK.savegameLoadedMsg = true
            end, AK)
        end
        subscribeModules()
        pcall(AK.logDiagnosis)
        addConsoleCommand("akStatus", "Auftragsketten: alle Ketten anzeigen", "consoleStatus", AK)
        addConsoleCommand("akOffer", "Auftragsketten: neues Angebot erzeugen (multi|prep|season|bale)", "consoleOffer", AK)
        addConsoleCommand("akVehicles", "Auftragsketten: Fahrzeug-Zaehler je Auftragsart", "consoleVehicles", AK)
    else
        AK.settings = nil
        AK.client.joinTime = g_time or 0
    end
    AK.callModules("onLoaded")
end

function AK:consoleVehicles()
    return "Fahrzeug-Zaehler (Angebote/moegliche Auftraege, geliefert): " .. AK.getVehicleCounter()
end

function AK:consoleStatus()
    local lines = {string.format("%d Ketten", #AK.chainOrder)}
    for _, id in ipairs(AK.chainOrder) do
        local c = AK.chains[id]
        if c ~= nil then
            local steps = {}
            for _, st in ipairs(c.steps) do
                table.insert(steps, string.format("%s@%s=%s", tostring(st.type or table.concat(st.types or {}, "/")), tostring(st.fieldId), st.state))
            end
            table.insert(lines, string.format("#%d %s %s Hof %d Schritt %d Warten %dh: %s", c.id, c.kind, c.status,
                c.farmId or 0, c.current or 0, c.waitHours or 0, table.concat(steps, ", ")))
        end
    end
    -- only returned: the console shows it, the log gets it with every save
    return table.concat(lines, "\n")
end

function AK:consoleOffer(kind)
    kind = kind or AK.KIND_MULTI
    local ok, c = pcall(AK.generateOffer, kind)
    if not ok then
        return "Fehler: " .. tostring(c)
    end
    if c == nil then
        return "Kein passendes Feld gefunden fuer " .. tostring(kind)
    end
    return "Neues Angebot: Kette " .. tostring(c.id)
end

---------------------------------------------------------------------------------------------------
-- Regular update
---------------------------------------------------------------------------------------------------

local listener = {}

function listener:loadMap(name)
end

function listener:deleteMap()
    AK.callModules("onDeleteMap")
    if g_messageCenter ~= nil and g_messageCenter.unsubscribeAll ~= nil then
        pcall(g_messageCenter.unsubscribeAll, g_messageCenter, AK)
    end
    AK.chains = {}
    AK.chainOrder = {}
    AK.keyIndex = {}
    AK.book = AK.newBook()
    monthWait = nil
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

function listener:update(dt)
    if not AK.isInitialized then
        return
    end
    if g_server ~= nil then
        local t = AK.timers
        -- the contracts of the savegame must be loaded before we check our chains against them
        if not AK.savegameReady then
            AK.startDelay = (AK.startDelay or 15000) - dt
            if AK.startDelay > 0 and not AK.savegameLoadedMsg then
                return
            end
            AK.savegameReady = true
            AK.log("Start der Ketten-Pruefung (%d Ketten, %d Auftraege)", #AK.chainOrder, #g_missionManager.missions)
        end
        if AK.vehicleDue then
            AK.vehicleDue = false
            local okV, errV = pcall(AK.processVehicles)
            if not okV then
                AK.log("Fehler (Fahrzeug-Belohnung): %s", tostring(errV))
            end
        end
        t.maintain = t.maintain - dt
        t.autoStart = t.autoStart - dt
        t.offers = t.offers - dt
        t.broadcast = t.broadcast - dt
        if t.maintain <= 0 then
            t.maintain = 2000
            local ok, err = pcall(AK.maintain)
            if not ok then
                AK.log("Fehler (Pruefung): %s", tostring(err))
            end
        end
        if t.autoStart <= 0 then
            t.autoStart = 1000
            local ok, err = pcall(AK.autoStartParts)
            if not ok then
                AK.log("Fehler (Teil-Start): %s", tostring(err))
            end
        end
        if t.offers <= 0 then
            t.offers = math.max(10, AK.cfg("offerIntervalSec")) * 1000
            local ok, err = pcall(AK.fillOffers)
            if not ok then
                AK.log("Fehler (Angebote): %s", tostring(err))
            end
        end
        updateModules(dt)
        if AK.dirty and t.broadcast <= 0 then
            t.broadcast = 500
            AK.broadcastState()
        end
    elseif g_client ~= nil then
        -- ask the server for the chains if nothing arrived after joining
        local c = AK.client
        if not c.received and c.joinTime ~= nil and (g_time or 0) - c.joinTime > 10000
            and (g_time or 0) - c.lastRequest > 30000 then
            c.lastRequest = g_time or 0
            if g_client.getServerConnection ~= nil and g_client:getServerConnection() ~= nil then
                g_client:getServerConnection():sendEvent(AKRequestStateEvent.new())
            end
        end
        updateModules(dt)
    end
end

addModEventListener(listener)

---------------------------------------------------------------------------------------------------
-- Hooks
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
        local ok, err = pcall(AK.save)
        if not ok then
            AK.log("FEHLER beim Speichern: %s", tostring(err))
        end
        saveBook()
    end
end, "FSCareerMissionInfo.saveToXMLFile")

---name of the player behind a connection, nil when not certain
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

---while the game handles a player's request the player's name is known (AK.actor)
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

---short contract description for messages: type and field, or the game's title
function AK.getContractArgs(mission)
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
    local what, field = AK.getContractArgs(mission)
    if field ~= nil then
        AK.notify(farmId, "ak_notify_" .. verb .. "Contract", who, what, field)
    else
        AK.notify(farmId, "ak_notify_" .. verb .. "Chain", who, what)
    end
end

function AK.notifyCollected(farmId, who, mission, chain)
    if mission.status ~= MissionStatus.DISMISSED then
        return
    end
    if chain ~= nil then
        AK.notify(farmId, "ak_notify_collectedChain", who, AK.getChainName(chain))
    else
        AK.notifyContract(farmId, who, mission, "collected")
    end
end

-- server: who may start a chain contract, the shop spawn place check, chain bookkeeping
AK.hookOverwrite(MissionManager, "startMission", function(self, superFunc, mission, farmId, spawnVehicles, ...)
    if g_server == nil or not AK.isInitialized or mission == nil then
        return superFunc(self, mission, farmId, spawnVehicles, ...)
    end
    local chain, index = AK.getEntry(mission)
    if chain ~= nil then
        if chain.farmId ~= nil and chain.farmId ~= 0 and chain.farmId ~= farmId then
            return MissionStartState.NO_PERMISSION or MissionStartState.CANNOT_BE_STARTED_NOW
        end
        if chain.status == "offer" and AK.countActiveChains(farmId) >= AK.cfg("maxActiveChainsPerFarm") then
            AK.notify(farmId, "ak_notify_limit", tostring(AK.cfg("maxActiveChainsPerFarm")))
            return MissionStartState.LIMIT_REACHED or MissionStartState.CANNOT_BE_STARTED_NOW
        end
    end
    if spawnVehicles and AK.cfg("leaseCheckServer") and mission.isSpawnSpaceAvailable ~= nil and mission.vehiclesToLoad ~= nil then
        local ok, free = pcall(mission.isSpawnSpaceAvailable, mission)
        if ok and free == false then
            AK.log("Start mit Leihgeraeten abgelehnt: Ausgabeplatz belegt (%s, Hof %s)", tostring(AK.getMissionKey(mission)), tostring(farmId))
            AK.notify(farmId, "ak_notify_spaceBlocked")
            return MissionStartState.CANNOT_BE_STARTED_NOW
        end
    end
    local state = superFunc(self, mission, farmId, spawnVehicles, ...)
    if chain == nil and state == MissionStartState.OK and AK.actor ~= nil and not AK.autoStarting then
        local ok, err = pcall(AK.notifyContract, farmId, AK.actor, mission, "taken")
        if not ok then
            AK.log("Fehler bei der Meldung zum Annehmen: %s", tostring(err))
        end
    end
    if chain ~= nil and state == MissionStartState.OK then
        local ok, err = pcall(AK.onStepStarted, chain, index, farmId)
        if not ok then
            AK.log("Fehler beim Start eines Ketten-Schritts: %s", tostring(err))
        end
    end
    return state
end, "MissionManager.startMission")

-- server and client: a multi field contract counts as one contract for the farm limit
AK.hookOverwrite(MissionManager, "hasFarmReachedMissionLimit", function(self, superFunc, farmId, ...)
    if not AK.isInitialized then
        return superFunc(self, farmId, ...)
    end
    if AK.autoStarting then
        return false
    end
    local total = 0
    local seen = {}
    for _, m in ipairs(self.missions) do
        if m.farmId == farmId and m.getWasStarted ~= nil and m:getWasStarted() then
            local chain, index = AK.getEntry(m)
            if chain ~= nil and index ~= nil then
                -- all parts of one step group (big contract, 2 fields in a row) count once
                local gk = tostring(chain.id) .. ":" .. tostring(AK.getGroup(chain, index))
                if not seen[gk] then
                    seen[gk] = true
                    total = total + 1
                end
            else
                total = total + 1
            end
        end
    end
    return total >= (MissionManager.MAX_MISSIONS_PER_FARM or 3)
end, "MissionManager.hasFarmReachedMissionLimit")

-- server: size mix of the normal offers
AK.hookOverwrite(MissionManager, "registerMission", function(self, superFunc, mission, missionType, ...)
    local r = superFunc(self, mission, missionType, ...)
    -- random reward for every new field contract (also chain steps, created while forcing)
    if g_server ~= nil and AK.isInitialized and AK.cfg("enabled") then
        local ok, err = pcall(AK.assignFactor, mission)
        if not ok then
            AK.log("Fehler (Zufallslohn): %s", tostring(err))
        else
            AK.markDirty()
        end
        -- then money or vehicle (single contracts; chain steps are generated while forcing)
        if not AK.forcing then
            local okV, errV = pcall(AK.assignVehicle, mission)
            if not okV then
                AK.log("Fehler (Fahrzeug-Belohnung): %s", tostring(errV))
            end
        end
    end
    if g_server ~= nil and AK.isInitialized and not AK.forcing and AK.cfg("enabled") then
        local ok, err = pcall(AK.checkQuota, mission)
        if not ok then
            AK.log("Fehler (Groessen-Mix): %s", tostring(err))
        end
    end
    return r
end, "MissionManager.registerMission")

-- server: a step of a chain is finished
AK.hookAppend(AbstractMission, "finish", function(mission, finishState, ...)
    if g_server ~= nil and AK.isInitialized then
        local ok, err = pcall(AK.onMissionFinished, mission, finishState)
        if not ok then
            AK.log("Fehler (Auftrag fertig): %s", tostring(err))
        end
    end
end, "AbstractMission.finish")

-- server: a single contract with a vehicle reward pays the vehicle instead of the reward
-- (lease costs and other deductions stay as in the game)
AK.hookOverwrite(AbstractMission, "getActualReward", function(self, superFunc, ...)
    if (AK.vehiclePaying ~= nil and AK.vehiclePaying == self) or self.akNoReward then
        return 0
    end
    if AK.isInitialized then
        -- also on the players' PCs, so that the collect dialog does not show money that is not paid
        local ok, asVehicle = pcall(AK.isPaidAsVehicle, self)
        if ok and asVehicle then
            return 0
        end
    end
    return superFunc(self, ...)
end, "AbstractMission.getActualReward")

local function akDismiss(self, superFunc, ...)
    local v, key = nil, nil
    if g_server ~= nil and AK.isInitialized and self.status ~= MissionStatus.DISMISSED
        and self.finishState == MissionFinishState.SUCCESS then
        local chain = AK.getEntry(self)
        if chain ~= nil then
            -- chain with a vehicle: the step money is held back; vehicle at the end, or the money if the chain stops
            if chain.vehicle ~= nil and chain.vehicle.xml ~= nil and chain.status == "active" then
                local money = AK.getMissionReward(self)
                AK.vehiclePaying = self
                local ok, err = pcall(superFunc, self, ...)
                AK.vehiclePaying = nil
                chain.heldMoney = (chain.heldMoney or 0) + money
                AK.markDirty()
                if not ok then
                    error(err)
                end
                return
            end
        else
            key = AK.getMissionKey(self)
            v = key ~= nil and AK.vehicleRewards[key] or nil
        end
    end
    if v == nil or v.xml == nil then
        return superFunc(self, ...)
    end
    local money = AK.getMissionReward(self)
    AK.vehiclePaying = self
    local ok, err = pcall(superFunc, self, ...)
    AK.vehiclePaying = nil
    AK.vehicleRewards[key] = nil
    local okG, errG = pcall(AK.giveVehicle, self.farmId, v, money)
    if not okG then
        AK.log("Fehler (Fahrzeug-Belohnung): %s", tostring(errG))
        g_currentMission:addMoney(money, self.farmId, MoneyType.MISSIONS, true, true)
    end
    if not ok then
        error(err)
    end
end

AK.hookOverwrite(AbstractMission, "dismiss", function(self, superFunc, ...)
    local chain = nil
    if g_server ~= nil and AK.isInitialized and self.status == MissionStatus.FINISHED and self.finishState == MissionFinishState.SUCCESS then
        chain = AK.getEntry(self)
    end
    local who = nil
    if g_server ~= nil and AK.isInitialized and not AK.collecting and self.status == MissionStatus.FINISHED
        and self.finishState == MissionFinishState.SUCCESS then
        who = AK.actor
    end
    local farmId = self.farmId
    local res = {akDismiss(self, superFunc, ...)}
    if who ~= nil then
        local ok, err = pcall(AK.notifyCollected, farmId, who, self, chain)
        if not ok then
            AK.log("Fehler bei der Meldung zum Abrechnen: %s", tostring(err))
        end
    end
    if chain ~= nil and chain.kind == AK.KIND_MULTI and (chain.status == "active" or chain.status == "done") then
        local ok, err = pcall(AK.collectOtherParts, chain, self)
        if not ok then
            AK.log("Fehler beim gemeinsamen Abrechnen: %s", tostring(err))
        end
    end
    return unpack(res)
end, "AbstractMission.dismiss")

-- server: fields of a running chain are not given to other contracts
if FieldManager ~= nil and FieldManager.getFieldForMission ~= nil then
    FieldManager.getFieldForMission = Utils.overwrittenFunction(FieldManager.getFieldForMission, function(self, superFunc, ...)
        local field = superFunc(self, ...)
        if field ~= nil and AK.isInitialized and not AK.forcing and field.getId ~= nil and AK.isReservedField(field:getId()) then
            return nil
        end
        return field
    end)
else
    AK.log("Warnung: FieldManager.getFieldForMission fehlt - Ketten-Felder sind nicht reserviert")
end

-- client: question before leasing vehicles
-- server: a big contract leases once; the vehicles stay for the next running field instead of vanishing
AK.hookOverwrite(AbstractMission, "removeAccess", function(self, superFunc, ...)
    if g_server ~= nil and AK.isInitialized then
        local ok, err = pcall(AK.handOverLease, self)
        if not ok then
            AK.log("Fehler bei der Uebergabe der Leihgeraete: %s", tostring(err))
        end
    end
    return superFunc(self, ...)
end, "AbstractMission.removeAccess")

-- contracts menu: a big contract is ONE entry; its other fields are left out of the list (display only)
local function filterParts(list)
    if not AK.inMenuList or type(list) ~= "table" then
        return list
    end
    local out = {}
    for _, m in ipairs(list) do
        local ok, hidden = pcall(AK.isHiddenPart, m)
        if not (ok and hidden) then
            table.insert(out, m)
        end
    end
    return out
end
for _, name in ipairs({"getMissionsList", "getMissionsByFarmId"}) do
    if MissionManager ~= nil and MissionManager[name] ~= nil then
        MissionManager[name] = Utils.overwrittenFunction(MissionManager[name], function(self, superFunc, ...)
            return filterParts(superFunc(self, ...))
        end)
    end
end
AK.hookOverwrite(InGameMenuContractsFrame, "updateList", function(self, superFunc, ...)
    local before = AK.inMenuList
    AK.inMenuList = true
    local res = {pcall(superFunc, self, ...)}
    AK.inMenuList = before
    if not res[1] then
        error(res[2])
    end
    return unpack(res, 2)
end, "InGameMenuContractsFrame.updateList")

-- contracts menu: big contracts show their whole pay (or the vehicle) in the list and the details (display only)
AK.hookOverwrite(InGameMenuContractsFrame, "populateCellForItemInSection", function(self, superFunc, ...)
    return AK.withDisplay(superFunc, self, ...)
end, "InGameMenuContractsFrame.populateCellForItemInSection")
AK.hookOverwrite(InGameMenuContractsFrame, "updateDetailContents", function(self, superFunc, ...)
    return AK.withDisplay(superFunc, self, ...)
end, "InGameMenuContractsFrame.updateDetailContents")

AK.hookOverwrite(InGameMenuContractsFrame, "startContract", AK.startContractHook, "InGameMenuContractsFrame.startContract")

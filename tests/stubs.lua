-- Minimal fakes of the FS25 game API, only what FS25_Auftragsketten uses.
-- Behaviour copied from the SDK source excerpt (MissionManager.lua, AbstractMission.lua,
-- AbstractFieldMission.lua) where available, otherwise kept simple.

T = {log = {}, money = {}, notifications = {}, broadcasts = {}, dialogs = {}}
local realPrint = print
function print(s)
    table.insert(T.log, tostring(s))
    if T.verbose then realPrint(s) end
end

g_currentModName = "FS25_Auftragsketten"
g_currentModDirectory = "/mods/FS25_Auftragsketten/"
g_time = 0

function Class(members, baseClass)
    members = members or {}
    local mt = {__index = members}
    if baseClass ~= nil then
        setmetatable(members, {__index = baseClass})
    end
    members.superClass = function() return baseClass end
    members.isa = function(self, cls)
        local c = getmetatable(self) and getmetatable(self).__index
        while c ~= nil do
            if c == cls then return true end
            c = c.superClass and c.superClass() or nil
        end
        return false
    end
    return mt
end
function InitObjectClass() end
function InitEventClass() end

Utils = {}
function Utils.overwrittenFunction(old, new)
    return function(self, ...) return new(self, old, ...) end
end
function Utils.appendedFunction(old, new)
    return function(...) old(...); new(...) end
end
function Utils.getNoNil(v, d) if v == nil then return d end return v end

-- table helpers like the game
function table.addElement(t, e) for _, v in ipairs(t) do if v == e then return end end table.insert(t, e) end
function table.removeElement(t, e) for i, v in ipairs(t) do if v == e then table.remove(t, i) return true end end return false end
function table.hasElement(t, e) for _, v in ipairs(t) do if v == e then return true end end return false end
function table.ifilter(t, f) local r = {} for _, v in ipairs(t) do if f(v) then table.insert(r, v) end end return r end

Event = {}
function Event.new(mt) return setmetatable({}, mt) end

MissionStatus = {CREATED = 0, PREPARING = 1, RUNNING = 2, FINISHED = 3, DISMISSED = 4}
MissionFinishState = {NONE = 0, SUCCESS = 1, FAILED = 2, TIMED_OUT = 3, CANCELED = 4}
MissionStartState = {OK = 0, LIMIT_REACHED = 1, ALREADY_STARTED = 2, PENDING_MISSION = 3,
    NOT_AVAILABLE_ANYMORE = 4, CANNOT_BE_STARTED_NOW = 5, NO_ACCESS = 6, NO_PERMISSION = 8}
MoneyType = {MISSIONS = "missions"}
MessageType = {HOUR_CHANGED = "hour", SAVEGAME_LOADED = "sgl", PERIOD_CHANGED = "period", FINISHED_GROWTH_PERIOD = "growth",
    FARM_DELETED = "farmDeleted"}
FarmManager = {SPECTATOR_FARM_ID = 0}
FSBaseMission = {INGAME_NOTIFICATION_OK = 1, INGAME_NOTIFICATION_CRITICAL = 2, INGAME_NOTIFICATION_INFO = 3}
FSBaseMission.onConnectionFinishedLoading = function() end
FSBaseMission.onStartMission = function() end
FSCareerMissionInfo = {saveToXMLFile = function() end}
Mission00 = {loadMission00Finished = function() end}

-- message center
g_messageCenter = {subs = {}}
function g_messageCenter:subscribe(t, cb, target) self.subs[t] = self.subs[t] or {}; table.insert(self.subs[t], {cb, target}) end
function g_messageCenter:publish(t, ...) for _, s in ipairs(self.subs[t] or {}) do if s[2] ~= nil then s[1](s[2], ...) else s[1](...) end end end
function g_messageCenter:unsubscribeAll(target)
    for _, l in pairs(self.subs) do for i = #l, 1, -1 do if l[i][2] == target then table.remove(l, i) end end end
end

-- i18n: reads the mod's German texts (filled by the runner)
g_i18n = {texts = {}}
function g_i18n:hasText(k) return self.texts[k] ~= nil end
function g_i18n:getText(k) return self.texts[k] or k end
function g_i18n:formatMoney(v) return string.format("%d EUR", math.floor(v + 0.5)) end
function g_i18n:formatArea(a, d) return string.format("%." .. d .. "f ha", a) end

---------------------------------------------------------------------------------------------------
-- Fruechte: Kalender aus den Dateien des Spiels (data/foliage), 1 = Maerz ... 12 = Februar.
-- sow: Saatmonate, grow[Monat][Stufe] = Stufe nach dem Ende dieses Monats (gemessen am 24.12.2026), gesaet = Stufe 1
---------------------------------------------------------------------------------------------------

local WINTER_GRAIN = {{3, 4, 5}, {4, 5, 6}, {5, 6, 7}, {6, 7, 8}, {7, 8}, {8, 9}, {1, 2}, {1, 2, 3}, [12] = {2, 3, 4}} -- Kette 3>4>5
local SPRING_LONG = {[2] = {1, 2}, [3] = {1, 2, 3}, [4] = {2, 3, 4}, [5] = {3, 4, 5}, [6] = {4, 5, 6}, [7] = {5, 6, 7}, [8] = {6, 7}, [9] = {7, 8}}

local function fruit(index, name, d)
    local desc = {index = index, name = name, allowsSeeding = true, useForFieldMissions = true, periods = {},
        maxHarvestingGrowthState = d.ripe, minHarvestingGrowthState = d.minRipe or d.ripe, witheredState = d.dead, cutState = d.cut,
        preparableState = d.preparable, hasWindrow = d.windrow ~= nil, windrowName = d.windrow, growthDataSeasonal = {periods = {}}}
    for _, p in ipairs(d.sow) do desc.periods[p] = true end
    for p, chain in pairs(d.grow) do
        local mapping = {}
        for i = 1, #chain - 1 do mapping[chain[i]] = chain[i + 1] end
        if d.fix ~= nil and d.fix[p] ~= nil then for from, to in pairs(d.fix[p]) do mapping[from] = to end end
        desc.growthDataSeasonal.periods[p] = {growthMapping = mapping}
    end
    -- wie das Spiel: ohne Monat immer ja
    function desc:getIsPlantableInPeriod(mode, p) return p == nil or self.periods[p] == true end
    function desc:getIsHarvestReady(state) return state >= self.minHarvestingGrowthState and state <= self.maxHarvestingGrowthState end
    function desc:getIsWithered(state) return state == self.witheredState end
    function desc:getIsCut(state) return state == self.cutState end
    function desc:getIsPreparable(state) return state == self.preparableState end
    return desc
end

FruitType = FruitType or {}
FruitType.UNKNOWN = 0
T.fruits = {
    fruit(1, "WHEAT", {ripe = 8, dead = 9, cut = 10, windrow = "STRAW", sow = {7, 8}, grow = WINTER_GRAIN}),
    fruit(2, "MAIZE", {ripe = 7, dead = 8, cut = 10, sow = {2, 3}, grow = SPRING_LONG}),
    fruit(3, "POTATO", {ripe = 9, dead = 7, cut = 8, preparable = 6, sow = {1, 2},
        grow = {{1, 2}, {1, 2, 3}, {2, 3, 4}, {3, 4, 5}, {4, 5, 6}, {5, 6}, {6, 7}}}),
    fruit(4, "GRASS", {minRipe = 3, ripe = 4, cut = 5, windrow = "GRASS_WINDROW", sow = {1, 2, 3, 4, 5, 6, 7, 8, 9}, grow = {}}),
    fruit(5, "BARLEY", {ripe = 8, dead = 9, cut = 10, windrow = "STRAW", sow = {7, 8},
        grow = {{3, 4}, {4, 6, 7}, {6, 7, 8}, {7, 8}, {8, 9}, [7] = {1, 2}, [8] = {1, 2, 3}, [12] = {2, 3, 4}}, fix = {{[4] = 6}}}),
    fruit(6, "OAT", {ripe = 5, dead = 6, cut = 7, windrow = "STRAW", sow = {1, 2},
        grow = {{1, 2}, {1, 2, 3}, {2, 3, 4}, {3, 4, 5}, {4, 5}, {5, 6}}}),
    fruit(7, "CANOLA", {ripe = 9, dead = 10, cut = 11, sow = {6, 7},
        grow = {{4, 5, 6}, {5, 6, 7}, {6, 7, 8}, {7, 8, 9}, {8, 9}, {1, 2}, {1, 2, 3}, {2, 3, 4}, [12] = {3, 4, 5}}, fix = {[6] = {[9] = 10}}}),
    fruit(8, "SORGHUM", {ripe = 5, dead = 6, cut = 7, sow = {2, 3},
        grow = {[2] = {1, 2}, [3] = {1, 2, 3}, [4] = {2, 3, 4}, [5] = {3, 4, 5}, [6] = {4, 5}, [7] = {5, 6}}}),
    fruit(9, "SOYBEAN", {ripe = 7, dead = 8, cut = 9, sow = {2, 3}, grow = SPRING_LONG}),
    fruit(10, "SUNFLOWER", {ripe = 8, dead = 9, cut = 10, sow = {1, 2},
        grow = {{1, 2}, {1, 2, 3}, {2, 3, 4}, {3, 4, 5}, {4, 5, 6}, {5, 6, 7}, {6, 7, 8}, {7, 8}, {8, 9}}})
}
g_fruitTypeManager = {getFruitTypes = function() return T.fruits end, getFruitTypeByIndex = function(self, i) return T.fruits[i] end}
function g_fruitTypeManager:getFruitTypeByName(name) for _, desc in ipairs(T.fruits) do if desc.name == name then return desc end end return nil end
function g_fruitTypeManager:getFillTypeByFruitTypeIndex(i)
    local desc = T.fruits[i]
    return desc ~= nil and g_fillTypeManager ~= nil and g_fillTypeManager.getFillTypeByName ~= nil
        and g_fillTypeManager:getFillTypeByName(desc.name) or nil
end

---------------------------------------------------------------------------------------------------
-- Felder. state: plowed (Boden offen), byPlow (vom Pflug), sown, ripe, cut, withered, grass, mowed, stones, stonesBelow (kommen beim
-- Pfluegen hoch), fertilized, weeds, fruit (Nummer), growth (Stufe; nil = ergibt sich aus ripe und cut)
---------------------------------------------------------------------------------------------------

Field = {}
local Field_mt = {__index = Field}
function Field.new(id, x, z, ha, owned)
    return setmetatable({id = id, x = x, z = z, ha = ha, owned = owned or false, currentMission = nil,
        plannedFruitTypeIndex = 0,
        state = {plowed = false, sown = false, ripe = false, grass = false, mowed = false}}, Field_mt)
end
function Field:getId() return self.id end
function Field:getName() return tostring(self.id) end
function Field:getAreaHa() return self.ha end
function Field:getHasOwner() return self.owned end
function Field:getIndicatorPosition() return self.x, self.z end
function Field:setMission(m) self.currentMission = m; self:updateState() end
-- wie im Spiel: eine Tabelle, die nur updateState neu fuellt
function Field:updateState()
    local st = self.state or {}
    self.fs = self.fs or {isValid = true}
    local bare = st.plowed and not st.sown and not st.ripe
    self.fs.fruitTypeIndex = st.grass and 4 or (bare and FruitType.UNKNOWN or st.fruit or 1)
    local desc = T.fruits[self.fs.fruitTypeIndex]
    if desc == nil then
        self.fs.growthState = 0
    elseif st.grass then
        self.fs.growthState = st.mowed and desc.cutState or desc.maxHarvestingGrowthState
    elseif st.cut then
        self.fs.growthState = desc.cutState
    else
        self.fs.growthState = st.growth or (st.ripe and desc.maxHarvestingGrowthState or (st.sown and 1 or 0))
    end
end
function Field:getFieldState() self:updateState(); return self.fs end

FieldManager = {}
function FieldManager:getFieldForMission()
    -- random free field like the game (here: first one without a mission)
    local list = {}
    for _, f in pairs(self.fields) do
        if f.currentMission == nil and not f.owned then table.insert(list, f) end
    end
    if #list == 0 then return nil end
    return list[math.random(1, #list)]
end
function FieldManager:getFieldById(id) for _, f in pairs(self.fields) do if f.id == id then return f end end return nil end
-- Feldarbeit der Bauern (nur mit T.npcWork): nach dem Wachstum auf eine Liste, danach wird sie abgearbeitet (T.sim)
function FieldManager:onFinishedGrowthPeriod()
    if not T.npcWork then return end
    for _, f in pairs(self.fields) do
        if not f.owned and (f.currentMission == nil or f.currentMission.status == MissionStatus.CREATED)
            and not self.pendingFieldUpdatesMapping[f] then
            table.insert(self.pendingFieldUpdates, f)
            self.pendingFieldUpdatesMapping[f] = true
        end
    end
end
g_fieldManager = setmetatable({fields = {}, pendingFieldUpdates = {}, pendingFieldUpdatesMapping = {}}, {__index = FieldManager})

---------------------------------------------------------------------------------------------------
-- Auftraege (Ablauf wie AbstractMission.lua, AbstractFieldMission.lua, MissionManager.lua des Spiels)
---------------------------------------------------------------------------------------------------

local DAY_MS = 24 * 60 * 60 * 1000

AbstractMission = {VEHICLE_USE_COST = 200}
local AbstractMission_mt = Class(AbstractMission)
function AbstractMission.new(isServer, isClient, title, customMt)
    local self = setmetatable({}, customMt or AbstractMission_mt)
    self.isServer = isServer
    self.title = title
    self.status = MissionStatus.CREATED
    self.finishState = MissionFinishState.NONE
    self.reward = 0
    self.completion = 0
    self.vehicles = {}
    self.spawnedVehicles = false
    g_messageCenter:subscribe(MessageType.FARM_DELETED, self.farmDestroyed, self)
    local data = g_missionManager:getMissionTypeDataByName(self:getMissionTypeName())
    data.numInstances = data.numInstances + 1
    return self
end
function AbstractMission:init()
    self.vehiclesToLoad, self.vehicleGroupIdentifier = g_missionManager:getRandomVehicleGroup(self:getMissionTypeName(), self:getVehicleSize(),
        self:getVehicleVariant())
    return true
end
function AbstractMission:getVehicleVariant() return nil end
function AbstractMission:getUniqueId() return self.uniqueId end
function AbstractMission:setUniqueId(id) self.uniqueId = id end
function AbstractMission:getFinishedDetails() return {{title = "Lohn", value = tostring(self:getActualReward())}} end
function AbstractMission:getTitle() return self.title end
function AbstractMission:getDetails() return {{title = "Lohn", value = tostring(self:getReward())}} end
function AbstractMission:getWasStarted() return self.status ~= MissionStatus.CREATED end
function AbstractMission:getIsInProgress() return self.status == MissionStatus.PREPARING or self.status == MissionStatus.RUNNING end
function AbstractMission:validate() return not self:isTimedOut() end
function AbstractMission:getReward() return self.reward end
-- der Auftrag geht erst mit dem naechsten Netz-Takt an die Mitspieler
function AbstractMission:register() self.registeredAt = g_time end
function AbstractMission:setEndDate(endDay, endDayTime) self.endDate = {endDay = endDay, endDayTime = endDayTime} end
function AbstractMission:setDefaultEndDate()
    local env = g_currentMission.environment
    if env == nil or env.currentMonotonicDay == nil then return end
    self:setEndDate(env.currentMonotonicDay + env.daysPerPeriod - env:getDayInPeriodFromDay(env.currentMonotonicDay), DAY_MS - 1)
end
function AbstractMission:getMinutesLeft()
    if self.endDate == nil then return nil end
    local env = g_currentMission.environment
    local day, dayTime, delta = env.currentMonotonicDay, env.dayTime, 0
    if self.endDate.endDayTime > dayTime then
        delta = self.endDate.endDayTime - dayTime
    elseif day < self.endDate.endDay then
        delta = dayTime + (DAY_MS - self.endDate.endDayTime)
        day = day + 1
    end
    return (delta + (self.endDate.endDay - day) * DAY_MS) / 60000
end
function AbstractMission:isTimedOut()
    local left = self:getMinutesLeft()
    return left ~= nil and left <= 0
end
-- T.earlyStarts: Starts eines Vertragsschritts, bevor die Mitspieler den Auftrag kennen (das Start-Ereignis geht sofort raus)
T.earlyStarts = 0
-- T.instantStart: laeuft sofort, ohne Vorbereitung
function AbstractMission:start(spawnVehicles)
    if self.registeredAt == g_time and Auftragsketten.getEntry(self) ~= nil then T.earlyStarts = T.earlyStarts + 1 end
    self.status = MissionStatus.PREPARING
    if spawnVehicles and self.vehiclesToLoad ~= nil then
        self.spawnedVehicles = #self.vehiclesToLoad > 0
        self.vehiclesPending = self.spawnedVehicles
    end
    if T.instantStart then
        self:loadVehicles()
        self.status = MissionStatus.RUNNING
    end
    return true
end
-- T.gearFails: das letzte Geraet laesst sich nicht laden. Wie im Spiel leert das die Liste des Auftrags.
function AbstractMission:loadVehicles()
    if not self.vehiclesPending then return end
    self.vehiclesPending = false
    for i, info in ipairs(self.vehiclesToLoad) do
        if T.gearFails and i == #self.vehiclesToLoad then
            self.failedToLoadVehicles = true
            for k = #self.vehiclesToLoad, 1, -1 do self.vehiclesToLoad[k] = nil end
            self.spawnedVehicles = false
            for _, v in ipairs(self.vehicles) do v:delete() end
            self.vehicles = {}
            return
        end
        local v = {configFileName = info.filename, deleted = false}
        function v:getIsBeingDeleted() return self.deleted end
        function v:delete() self.deleted = true end
        table.insert(self.vehicles, v)
        T.leased = T.leased or {}
        table.insert(T.leased, v)
    end
end
function AbstractMission:getIsPrepared() return not self.spawnedVehicles or #self.vehiclesToLoad == #self.vehicles end
-- wie im Spiel: gespeicherte Geraete suchen, fehlende neu dazustellen
function AbstractMission:findVehicles()
    for i = #(self.pendingVehicleUniqueIds or {}), 1, -1 do
        local v = g_currentMission.vehicleSystem:getVehicleByUniqueId(self.pendingVehicleUniqueIds[i])
        if v ~= nil then
            table.remove(self.pendingVehicleUniqueIds, i)
            table.insert(self.vehicles, v)
        end
    end
    if self.pendingVehicleUniqueIds ~= nil and #self.pendingVehicleUniqueIds == 0 then self.pendingVehicleUniqueIds = nil end
    if self.tryToAddMissingVehicles and self.pendingVehicleUniqueIds == nil then
        for _, info in ipairs(#self.vehicles ~= #self.vehiclesToLoad and self.vehiclesToLoad or {}) do
            local found = false
            for _, v in ipairs(self.vehicles) do found = found or v.configFileName == info.filename end
            if not found then self:spawnVehicle(info) end
        end
        self.tryToAddMissingVehicles = false
    end
end
function AbstractMission:spawnVehicle(info) T.spawnedAgain = (T.spawnedAgain or 0) + 1 end
function AbstractMission:saveToXMLFile(xmlFile, key)
    for _, v in ipairs(self.vehicles) do table.insert(xmlFile, v.uniqueId) end
end
-- T.preparingHangs: die Vorbereitung wird nie fertig
function AbstractMission:update(dt)
    self:findVehicles()
    if self.status == MissionStatus.PREPARING and not T.preparingHangs then
        if self:getIsPrepared() then self.status = MissionStatus.RUNNING end
        if self.failedToLoadVehicles then self:finish(MissionFinishState.FAILED) end
        self:loadVehicles()
    end
    if self.status == MissionStatus.RUNNING then
        if self:isTimedOut() then
            self:finish(MissionFinishState.TIMED_OUT)
        elseif not self:validate() then
            self:finish(MissionFinishState.FAILED)
        end
    end
end
function AbstractMission:removeAccess()
    for _, v in ipairs(self.vehicles) do if not v:getIsBeingDeleted() then v:delete() end end
    self.vehicles = {}
end
function AbstractMission:getVehicleCosts()
    if self.vehiclesToLoad == nil then return 0 end
    return #self.vehiclesToLoad * AbstractMission.VEHICLE_USE_COST * (0.7 + 0.3 * g_currentMission.missionInfo.economicDifficulty)
end
function AbstractMission:getActualVehicleCosts()
    if self.spawnedVehicles then return self:getVehicleCosts() end
    return 0
end
function AbstractMission:finish(finishState)
    self.status = MissionStatus.FINISHED
    self.finishState = finishState
    if finishState ~= MissionFinishState.SUCCESS then self:removeAccess() end
    self.stealingCost = self:calculateStealingCost()
end
-- Ware, die dem Kunden fehlt: der Test legt den Betrag mit mission.missing fest. mission.reimbursement: Wert von uebrigem Saatgut
function AbstractMission:calculateStealingCost() return self.missing or 0 end
function AbstractMission:getActualStealingCosts() return self.stealingCost or 0 end
function AbstractMission:getReimbursement() return self.reimbursement or 0 end
function AbstractMission:getActualReward()
    if self.finishState == MissionFinishState.SUCCESS then return self:getReward() end
    return 0
end
function AbstractMission:getTotalReward()
    return self:getActualReward() - self:getActualVehicleCosts() - self:getActualStealingCosts() + self:getReimbursement()
end
function AbstractMission:dismiss()
    if self.status ~= MissionStatus.DISMISSED then
        self.status = MissionStatus.DISMISSED
        if self.finishState == MissionFinishState.SUCCESS then self:removeAccess() end
        local change = self:getTotalReward()
        if change ~= 0 then g_currentMission:addMoney(change, self.farmId, MoneyType.MISSIONS, true, true) end
    end
end
function AbstractMission:farmDestroyed(farmId)
    if self.farmId == farmId then g_missionManager:markMissionForDeletion(self) end
end
function AbstractMission:delete()
    self:removeAccess()
    g_messageCenter:unsubscribeAll(self)
    g_missionManager:removeMission(self)
    local data = g_missionManager:getMissionTypeDataByName(self:getMissionTypeName())
    if data ~= nil then data.numInstances = math.max(data.numInstances - 1, 0) end
    self.isDeleted = true
end
function AbstractMission:isSpawnSpaceAvailable() return not T.spawnBlocked end
function AbstractMission:getVehicleGroupFromIdentifier(id)
    local group = g_missionManager.missionVehicles[self:getMissionTypeName()][self:getVehicleSize()][id]
    if group == nil then return nil end
    return group.vehicles, group.identifier, group.rewardScale, group
end

AbstractFieldMission = {FIELD_SIZE_MEDIUM = 1.5, FIELD_SIZE_LARGE = 4}
local AbstractFieldMission_mt = Class(AbstractFieldMission, AbstractMission)
function AbstractFieldMission.new(isServer, isClient, title, customMt)
    return AbstractMission.new(isServer, isClient, title, customMt or AbstractFieldMission_mt)
end
function AbstractFieldMission:init(field)
    self.field = field
    field:setMission(self)
    return AbstractMission.init(self)
end
-- das Feld liegt ab dem Start in der Auftragskarte, bis der Zugang endet: so lange waechst dort nichts
function AbstractFieldMission:start(spawnVehicles)
    self.isInMissionMap = true
    if self.sellingStation ~= nil then self.sellingStation.missions[self] = self end
    return AbstractMission.start(self, spawnVehicles)
end
function AbstractFieldMission:removeAccess()
    self.isInMissionMap = false
    if self.sellingStation ~= nil then self.sellingStation.missions[self] = nil end
    AbstractMission.removeAccess(self)
end
function AbstractFieldMission:finish(state) AbstractMission.finish(self, state) end
function AbstractFieldMission:delete()
    if self.field ~= nil then self.field:setMission(nil) end
    AbstractMission.delete(self)
end
function AbstractFieldMission:validate() return AbstractMission.validate(self) and not self.field:getHasOwner() end
function AbstractFieldMission:getVehicleSize()
    local a = self.field:getAreaHa()
    if a > AbstractFieldMission.FIELD_SIZE_LARGE then return "large"
    elseif a > AbstractFieldMission.FIELD_SIZE_MEDIUM then return "medium" end
    return "small"
end
function AbstractFieldMission:getReward() return math.floor(self.rewardPerHa * self.field:getAreaHa()) end

T.titles = {harvestMission = "Ernte", plowMission = "Pfluegen", cultivateMission = "Grubbern", sowMission = "Saat",
    fertilizeMission = "Duengen", herbicideMission = "Spritzen", stonePickMission = "Steine", mowMission = "Maehen",
    tedderMission = "Wenden", baleMission = "Pressen", baleWrapMission = "Wickeln", weedMission = "Striegeln", hoeMission = "Hacken"}

-- generic field mission type factory: avail(field) decides whether the game would offer it,
-- apply(field) is the field state after success, variant(mission) the kind of gear
-- T.dropOff: Verkaufsstelle, zu der die Ware von Ernte- und Ballenauftraegen muss
local BRINGS_GOODS = {harvestMission = true, baleMission = true}
local function makeType(name, rewardPerHa, avail, apply, variant)
    local cls = {}
    local mt = Class(cls, AbstractFieldMission)
    cls.NAME = name
    cls.avail, cls.apply = avail, apply
    function cls:getMissionTypeName() return name end
    function cls:getVehicleVariant() return variant ~= nil and variant(self) or nil end
    function cls.tryGenerateMission()
        local data = g_missionManager:getMissionTypeDataByName(name)
        if data.numInstances >= data.maxNumInstances then return nil end
        local field = g_fieldManager:getFieldForMission()
        if field == nil or field.currentMission ~= nil or not cls.avail(field) then return nil end
        local m = AbstractFieldMission.new(true, false, T.titles[name] or name, mt)
        m.rewardPerHa = cls.rewardPerHa or rewardPerHa
        m.fruitTypeIndex = name == "sowMission" and field.plannedFruitTypeIndex or field.fs ~= nil and field.fs.fruitTypeIndex or nil
        m.isRound = math.random() < 0.5
        if BRINGS_GOODS[name] then m.sellingStation, m.fillTypeIndex = T.dropOff, m.fruitTypeIndex end
        m:init(field)
        m:setDefaultEndDate()
        return m
    end
    function cls:finish(state)
        AbstractFieldMission.finish(self, state)
        if state == MissionFinishState.SUCCESS and cls.apply ~= nil and T.fieldDelay == nil then cls.apply(self.field, self) end
    end
    -- wie im Spiel: Abrechnen macht das Feld fertig, auch nach einem Fehlschlag. T.fieldDelay: erst so viele Millisekunden danach
    function cls:dismiss()
        local isNew = self.status ~= MissionStatus.DISMISSED
        AbstractMission.dismiss(self)
        if isNew and cls.apply ~= nil and (self.finishState ~= MissionFinishState.SUCCESS or T.fieldDelay ~= nil) then
            table.insert(T.fieldTasks, {wait = T.fieldDelay or 0, run = function() cls.apply(self.field, self) end})
        end
    end
    return cls
end

local S = function(f) return f.state end
local function bareSoil(f, byPlow)
    local s = S(f)
    s.plowed, s.byPlow, s.cut, s.withered, s.sown, s.ripe, s.growth, s.fruit, s.fertilized = true, byPlow, false, false, false, false, nil, nil, false
    if byPlow and s.stonesBelow then s.stones, s.stonesBelow = true, false end
end
local function isStubble(f) local s = S(f) return not s.plowed and (not s.sown or s.withered) and not s.ripe and not s.grass end
local function canHarvest(f, crop)
    f:updateState()
    local desc = T.fruits[f.fs.fruitTypeIndex]
    return desc ~= nil and (crop == nil or desc.windrowName == crop) and f.fs.growthState == desc.maxHarvestingGrowthState
end
local function inWinter() local env = g_currentMission.environment return env ~= nil and env.currentPeriod >= 10 end
local MAIZE_LIKE = {MAIZE = true, SUNFLOWER = true}
local function cropGear(m) return MAIZE_LIKE[T.fruits[m.fruitTypeIndex] ~= nil and T.fruits[m.fruitTypeIndex].name or ""] and "MAIZE" or "GRAIN" end
T.types = {
    harvestMission = makeType("harvestMission", 2000, function(f) return S(f).ripe and not S(f).grass end,
        function(f) S(f).ripe = false; S(f).sown = false; S(f).plowed = false; S(f).cut = true; S(f).growth = nil end, cropGear),
    plowMission = makeType("plowMission", 2800, isStubble, function(f) bareSoil(f, true) end),
    cultivateMission = makeType("cultivateMission", 2300, isStubble, function(f) bareSoil(f, false) end),
    sowMission = makeType("sowMission", 2000, function(f) return S(f).plowed and not S(f).sown and f.plannedFruitTypeIndex ~= 0 end, -- like the game: no planned fruit, no contract
        function(f, m) S(f).sown = true; S(f).growHours = 0; S(f).growth = 1; S(f).fruit = m.fruitTypeIndex end, cropGear),
    fertilizeMission = makeType("fertilizeMission", 1500, function(f) return S(f).sown and not S(f).ripe and not S(f).withered and not S(f).fertilized end,
        function(f) S(f).fertilized = true end),
    herbicideMission = makeType("herbicideMission", 1500, function(f) return S(f).sown and S(f).weeds == true and not S(f).ripe end,
        function(f) S(f).weeds = false end),
    weedMission = makeType("weedMission", 1500, function(f) return false end, nil),
    hoeMission = makeType("hoeMission", 1500, function(f) return false end, nil),
    -- wie im Spiel: nur auf frisch gepfluegtem Boden, nie im Winter
    stonePickMission = makeType("stonePickMission", 1000, function(f) return S(f).stones == true and S(f).byPlow == true and not S(f).sown and not inWinter() end,
        function(f) S(f).stones = false; S(f).byPlow = false end),
    mowMission = makeType("mowMission", 1200, function(f) return S(f).grass and not S(f).mowed end,
        function(f) S(f).mowed = true end),
    -- like the game (measured 2026-12-24): only on standing grass; the game cuts it and lays the grass out itself
    tedderMission = makeType("tedderMission", 800, function(f) return S(f).grass and f.fs ~= nil and f.fs.growthState == 4 end,
        function(f) S(f).tedded = true end),
    baleMission = makeType("baleMission", 1500, function(f) return not S(f).grass and f.fs ~= nil and T.fruits[f.fs.fruitTypeIndex] ~= nil
        and T.fruits[f.fs.fruitTypeIndex].windrowName == "STRAW" and f.fs.growthState == T.fruits[f.fs.fruitTypeIndex].maxHarvestingGrowthState end, -- straw only
        function(f) S(f).baled = true end, function(m) return m.isRound and "ROUNDBALER" or "SQUAREBALER" end),
    baleWrapMission = makeType("baleWrapMission", 900, function(f) return S(f).grass and f.fs ~= nil and f.fs.growthState == 4 end,
        function(f) S(f).wrapped = true end, function(m) return m.isRound and "ROUNDBALE" or "SQUAREBALE" end)
}

MissionManager = {MAX_MISSIONS = 30, MAX_MISSIONS_PER_FARM = 3}
local MissionManager_mt = Class(MissionManager)
g_missionManager = setmetatable({missions = {}, missionTypes = {}, nameToMissionType = {}, missionsToDelete = {}, missionByUniqueId = {},
    missionVehicles = {}}, MissionManager_mt)
function MissionManager:registerMissionType(cls, name, maxN)
    local mt = {name = name, classObject = cls, typeId = #self.missionTypes + 1, data = {numInstances = 0, maxNumInstances = maxN or 2}}
    table.insert(self.missionTypes, mt)
    self.nameToMissionType[string.upper(name)] = mt
end
function MissionManager:getMissionType(name) return self.nameToMissionType[string.upper(name)] end
function MissionManager:getMissionTypeDataByName(name) local mt = self:getMissionType(name) return mt and mt.data end
function MissionManager:addMission(m)
    if m.uniqueId == nil then
        T.uid = (T.uid or 0) + 1
        m:setUniqueId("mission" .. T.uid)
    end
    self.missionByUniqueId[m.uniqueId] = m
    table.addElement(self.missions, m)
end
function MissionManager:registerMission(mission, missionType) mission.type = missionType; mission:register(); self:addMission(mission) end
function MissionManager:removeMission(m)
    table.removeElement(self.missions, m)
    if m.uniqueId ~= nil then self.missionByUniqueId[m.uniqueId] = nil end
end
function MissionManager:getMissionByUniqueId(id) return self.missionByUniqueId[id] end
function MissionManager:cancelMission(m)
    if m ~= nil and m.status ~= MissionStatus.FINISHED then m:finish(MissionFinishState.CANCELED) return true end
    return false
end
function MissionManager:dismissMission(m) m:dismiss(); m:delete() return true end
function MissionManager:getMissionsList(farmId)
    local out = {}
    for _, m in ipairs(self.missions) do if m.farmId == nil or m.farmId == farmId then table.insert(out, m) end end
    return out
end
function MissionManager:markMissionForDeletion(m) table.addElement(self.missionsToDelete, m) end
function MissionManager:updateMissions()
    for _, m in ipairs(self.missions) do
        if m.status == MissionStatus.CREATED and not m:validate() then table.addElement(self.missionsToDelete, m) end
    end
    for i = #self.missionsToDelete, 1, -1 do local m = table.remove(self.missionsToDelete, i); m:delete() end
end
function MissionManager:hasFarmReachedMissionLimit(farmId)
    local total = 0
    for _, m in ipairs(self.missions) do if m.farmId == farmId and m:getWasStarted() then total = total + 1 end end
    return total >= MissionManager.MAX_MISSIONS_PER_FARM
end
function MissionManager:getFreeActiveMissionId()
    for id = 1, MissionManager.MAX_MISSIONS do
        local used = false
        for _, m in ipairs(self.missions) do if m.activeMissionId == id then used = true end end
        if not used then return id end
    end
    return 0
end
-- T.noFreeId: keine freie Nummer mehr, der Auftrag bleibt mit activeMissionId 0 liegen
function MissionManager:startMission(mission, farmId, spawnVehicles)
    if farmId == FarmManager.SPECTATOR_FARM_ID then return MissionStartState.NO_ACCESS end
    if self:hasFarmReachedMissionLimit(farmId) then return MissionStartState.LIMIT_REACHED end
    if mission.activeMissionId then return MissionStartState.ALREADY_STARTED end
    for _, m in ipairs(self.missions) do if m.status == MissionStatus.PREPARING then return MissionStartState.PENDING_MISSION end end
    if not mission:validate() then mission:delete() return MissionStartState.NOT_AVAILABLE_ANYMORE end
    mission.activeMissionId = T.noFreeId and 0 or self:getFreeActiveMissionId()
    if mission.activeMissionId == 0 then return MissionStartState.CANNOT_BE_STARTED_NOW end
    mission.farmId = farmId
    if not mission:start(spawnVehicles) then mission:delete() return MissionStartState.CANNOT_BE_STARTED_NOW end
    return MissionStartState.OK
end
-- the game's own generation step (one attempt over the types)
function MissionManager:generateMission()
    local list = {}
    for _, mt in ipairs(self.missionTypes) do table.insert(list, mt) end
    for _, mt in ipairs(list) do
        local m = mt.classObject.tryGenerateMission()
        if m ~= nil then self:registerMission(m, mt) return m end
    end
end
function MissionManager:getVehicleGroupFromIdentifier(typeName, size, id)
    local group = self.missionVehicles[typeName] ~= nil and (self.missionVehicles[typeName][size] or {})[id] or nil
    return group ~= nil and group.vehicles or nil
end
function MissionManager:getRandomVehicleGroup(typeName, size, variant)
    local sized = self.missionVehicles[typeName] ~= nil and self.missionVehicles[typeName][size] or {}
    local fit = table.ifilter(sized, function(group) return variant == nil or group.variant == variant end)
    if #fit == 0 then return nil, 1 end
    local group = fit[math.random(1, #fit)]
    return group.vehicles, group.identifier
end
for _, name in ipairs({"harvestMission", "plowMission", "cultivateMission", "sowMission", "fertilizeMission", "herbicideMission",
    "weedMission", "hoeMission", "stonePickMission", "mowMission", "tedderMission", "baleMission", "baleWrapMission"}) do
    g_missionManager:registerMissionType(T.types[name], name, 3)
end
HarvestMission, SowMission = T.types.harvestMission, T.types.sowMission

---Leihgeraete neu anlegen: je Art, Groesse und Variante zwei Saetze (Hacken: keine)
function T.makeGear()
    local variants = {harvestMission = {"GRAIN", "MAIZE"}, sowMission = {"GRAIN", "MAIZE"}, baleMission = {"ROUNDBALER", "SQUAREBALER"},
        baleWrapMission = {"ROUNDBALE", "SQUAREBALE"}}
    local count = {harvestMission = 5, sowMission = 3}
    g_missionManager.missionVehicles = {}
    for name in pairs(T.types) do
        if name ~= "hoeMission" then
            local groups = {}
            g_missionManager.missionVehicles[name] = groups
            for _, size in ipairs({"small", "medium", "large"}) do
                groups[size] = {}
                for _, variant in ipairs(variants[name] or {false}) do
                    for set = 1, 2 do
                        local group = {rewardScale = 1, variant = variant or nil, identifier = #groups[size] + 1, vehicles = {}}
                        for i = 1, count[name] or 2 do
                            group.vehicles[i] = {filename = string.format("%s_%s_%s%d_%d.xml", name, size, variant or "", set, i)}
                        end
                        table.insert(groups[size], group)
                    end
                end
            end
        end
    end
end
T.makeGear()

-- mission / farm
g_currentMission = {missionInfo = {savegameDirectory = "/sg", economicDifficulty = 2, growthMode = 1, timeScale = 3},
    missionDynamicInfo = {isMultiplayer = true}, farmId = 1}
function g_currentMission:addMoney(amount, farmId, moneyType) table.insert(T.money, {amount = amount, farmId = farmId, type = moneyType}) end
function g_currentMission:getFarmId() return self.farmId end
function g_currentMission:addIngameNotification(kind, text) table.insert(T.notifications, text) end

g_server = {}
function g_server:broadcastEvent(ev) table.insert(T.broadcasts, ev) end
g_client = nil
g_dedicatedServer = {}

-- player requests (names in messages): the game's events call the mission manager
T.users = {}
g_fillTypeManager = {getFillTypeIndexByName = function() return nil end}
g_currentMission.userManager = {getUsers = function() return {} end, getUserByConnection = function(_, c)
    local n = T.users[c]
    if n == nil then return nil end
    return {getNickname = function() return n end}
end}
function T.connection(name) local c = {getIsServer = function() return false end}; T.users[c] = name; return c end
MissionStartEvent = {}
function MissionStartEvent:run(connection) self.state = g_missionManager:startMission(self.mission, self.farmId, false) end
MissionDismissEvent = {}
function MissionDismissEvent:run(connection) g_missionManager:dismissMission(self.mission) end

-- XML in memory: files[path] = {values = {path = value}}
T.files = {}
local xmlHandles, nextHandle = {}, 1
function fileExists(p) return T.files[p] ~= nil end
function createFolder() end
function getUserProfileAppPath() return "/profile/" end
function createXMLFile(name, path, root) local h = nextHandle; nextHandle = nextHandle + 1; xmlHandles[h] = {path = path, values = {}}; return h end
function loadXMLFile(name, path) local f = T.files[path]; if f == nil then return 0 end local h = nextHandle; nextHandle = nextHandle + 1
    local copy = {} for k, v in pairs(f) do copy[k] = v end xmlHandles[h] = {path = path, values = copy}; return h end
local function setv(h, p, v) xmlHandles[h].values[p] = v end
setXMLString, setXMLInt, setXMLBool, setXMLFloat = setv, setv, setv, setv
local function getv(h, p) return xmlHandles[h].values[p] end
getXMLString, getXMLInt, getXMLBool, getXMLFloat = getv, getv, getv, getv
function hasXMLProperty(h, p)
    for k in pairs(xmlHandles[h].values) do if string.sub(k, 1, #p) == p and (#k == #p or string.sub(k, #p + 1, #p + 1) == "#" or string.sub(k, #p + 1, #p + 1) == ".") then return true end end
    return false
end
function saveXMLFile(h) T.files[xmlHandles[h].path] = xmlHandles[h].values end
function delete(h) xmlHandles[h] = nil end

function addModEventListener(l) T.listener = l end
function addConsoleCommand() end

-- streams: a simple queue
T.stream = {}
local function w(_, v) if v == nil then error("nil in stream") end table.insert(T.stream, v) end
local function r() return table.remove(T.stream, 1) end
streamWriteBool, streamWriteUInt8, streamWriteUInt16, streamWriteInt32, streamWriteFloat32, streamWriteString = w, w, w, w, w, w
streamReadBool, streamReadUInt8, streamReadUInt16, streamReadInt32, streamReadFloat32, streamReadString = r, r, r, r, r, r

YesNoDialog = {}
function YesNoDialog.show(cb, target, text, title, yes, no) table.insert(T.dialogs, {cb = cb, target = target, text = text, title = title}) end
InGameMenuContractsFrame = {}
function InGameMenuContractsFrame:startContract(wantsLease) T.startedWithLease = wantsLease; T.startContractCalls = (T.startContractCalls or 0) + 1 end
function InGameMenuContractsFrame:getSelectedContract() return {mission = T.selectedMission} end

-- shop and vehicle loading (vehicle reward)
StoreSpecies = {VEHICLE = "vehicle"}
StoreItemUtil = {}
function StoreItemUtil.getIsVehicle(item) return item.species == StoreSpecies.VEHICLE end
function StoreItemUtil.getDefaultPrice(item) return item.price end
T.storeItems = {}
local function addItem(xml, name, cat, price, brand) table.insert(T.storeItems, {xmlFilename = xml, name = name, categoryNames = {cat}, price = price, species = StoreSpecies.VEHICLE, showInStore = true, brandIndex = brand}) end
addItem("mower1.xml", "EasyCut 320", "MOWERS", 18000, 1)
addItem("mower2.xml", "EasyCut 960", "MOWERS", 60000, 1)
addItem("tractorS.xml", "Vario 211", "TRACTORSS", 9000, 2)
addItem("tractorM.xml", "Vario 516", "TRACTORSM", 120000, 2)
addItem("tractorL.xml", "Vario 1050", "TRACTORSL", 400000, 2)
addItem("plow.xml", "Servo 6", "PLOWS", 30000, 3)
addItem("cultivator.xml", "Terrano 6", "CULTIVATORS", 45000, 3)
addItem("seeder.xml", "Solitair", "SEEDERS", 70000, 3)
addItem("baler.xml", "Comprima", "BALERSROUND", 52000, 1)
addItem("harvester.xml", "Lexion 8900", "HARVESTERS", 700000, 4)
addItem("cutter.xml", "Vario 1380", "CUTTERS", 90000, 4)
addItem("spreader.xml", "ZA-TS", "FERTILIZERSPREADERS", 12000, 3)
addItem("stonepicker.xml", "Stonepicker", "STONEPICKERS", 40000, 3)
addItem("cutter2.xml", "Vario 770", "CUTTERS", 35000, 4)
addItem("pallet.xml", "Seed pallet", "PALLETS", 900, 0)
table.insert(T.storeItems, {xmlFilename = "hidden.xml", name = "Hidden", categoryNames = {"MOWERS"}, price = 20000, species = StoreSpecies.VEHICLE, showInStore = false})
g_storeManager = {}
function g_storeManager:getItems() return T.storeItems end
function g_storeManager:getItemByXMLFilename(x) for _, i in ipairs(T.storeItems) do if i.xmlFilename == x then return i end end return nil end
g_brandManager = {brands = {[1] = {title = "Krone"}, [2] = {title = "Fendt"}, [3] = {title = "Lemken"}, [4] = {title = "Claas"}}}
function g_brandManager:getBrandByIndex(i) return self.brands[i] end
VehiclePropertyState = {OWNED = 1, LEASED = 2, MISSION = 3}
VehicleLoadingState = {OK = 1, ERROR = 2}
T.spawned = {}
BuyVehicleData = {onBought = function() end}

VehicleLoadingData = {}
local VLD_mt = {__index = VehicleLoadingData}
function VehicleLoadingData.new() return setmetatable({isValid = false}, VLD_mt) end
function VehicleLoadingData:setStoreItem(item) self.storeItem = item; self.isValid = item ~= nil end
function VehicleLoadingData:setLoadingPlace(places, used) return not T.spawnBlocked end
function VehicleLoadingData:setPropertyState(s) self.propertyState = s end
function VehicleLoadingData:setOwnerFarmId(f) self.ownerFarmId = f end
function VehicleLoadingData:load(cb, target, args)
    local v = {xml = self.storeItem.xmlFilename, farmId = self.ownerFarmId, state = self.propertyState, delete = function() end}
    function v:setOwnerFarmId(f) self.ownerSetAgain = f end
    table.insert(T.spawned, v)
    cb(target, {v}, T.loadFails and VehicleLoadingState.ERROR or VehicleLoadingState.OK, args)
end

-- Knoten sind hier Tabellen {x, z}
function getWorldTranslation(node) return node.x, 0, node.z end

T.fieldTasks = {}
local function runFieldTasks(ms)
    for i = #T.fieldTasks, 1, -1 do
        local task = T.fieldTasks[i]
        task.wait = task.wait - ms
        if task.wait <= 0 then
            table.remove(T.fieldTasks, i)
            task.run()
        end
    end
end

---------------------------------------------------------------------------------------------------
-- Spielwelt mit Uhr, Wachstum, Hoefen und Spielern:
--   T.sim.world{period = 6, online = {1}}   leere Karte im Monat 6, Hof 1 bis 3, wer gerade spielt
--   T.sim.field{id = 5, ha = 3, ripe = true, fruit = 1, ...}    Feld mit Zustand (siehe Field)
--   T.sim.start()                           Mod laden, Spielstand ist da
--   T.sim.run(ms), T.sim.hour(n), T.sim.toHour(h), T.sim.month(n)     Zeit laeuft: Auftraege, Mod, Monatswechsel, Wachstum
--   T.sim.settle()                          die Mod hat nach einem Monatswechsel oder Abrechnen alle Felder gemessen
--   T.sim.restart()                         speichern, Server neu starten, laden
---------------------------------------------------------------------------------------------------

local HOUR_MS = 60 * 60 * 1000
T.sim = {}

function T.sim.newEnvironment(period)
    local env = {currentPeriod = period, daysPerPeriod = 1, currentDay = 1, currentMonotonicDay = 1, dayTime = 0, currentHour = 0}
    function env:getDayInPeriodFromDay(day) return (day - 1) % self.daysPerPeriod + 1 end
    return env
end

---von diesen Hoefen spielt gerade jemand
function T.sim.online(farmIds)
    T.sim.users = {}
    for i, farmId in ipairs(farmIds) do T.sim.users[i] = {getId = function() return farmId * 100 + i end} end
end

function T.sim.world(opts)
    g_currentMission.environment = T.sim.newEnvironment(opts.period)
    T.sim.farms = {}
    for farmId = 1, 3 do T.sim.farms[farmId] = {farmId = farmId} end
    g_farmManager = {
        getFarms = function() local list = {} for id = 1, 9 do table.insert(list, T.sim.farms[id]) end return list end,
        getFarmById = function(_, id) return T.sim.farms[id] end,
        getFarmByUserId = function(_, userId) return T.sim.farms[math.floor(userId / 100)] end
    }
    g_currentMission.userManager.getUsers = function() return T.sim.users end
    T.sim.online(opts.online or {1})
    g_fieldManager.fields = {}
    g_messageCenter:subscribe(MessageType.FINISHED_GROWTH_PERIOD, g_fieldManager.onFinishedGrowthPeriod, g_fieldManager)
end

function T.sim.field(d)
    local f = Field.new(d.id, d.x or d.id * 200, d.z or 0, d.ha, d.owned)
    for name, v in pairs(d) do
        if name ~= "id" and name ~= "x" and name ~= "z" and name ~= "ha" and name ~= "owned" then f.state[name] = v end
    end
    g_fieldManager.fields[d.id] = f
    f:updateState()
    return f
end

function T.sim.run(ms)
    for _ = 1, ms / 500 do
        g_time = g_time + 500
        g_missionManager:updateMissions()
        for _, m in ipairs({unpack(g_missionManager.missions)}) do if not m.isDeleted then m:update(500) end end
        T.listener:update(500)
        runFieldTasks(500)
    end
end

function T.sim.start()
    Mission00.loadMission00Finished()
    g_messageCenter:publish(MessageType.SAVEGAME_LOADED)
    T.sim.run(1500)
end

---Wachstum am Ende des Monats period: ueberall, wo kein Auftrag laeuft oder fertig auf das Abrechnen wartet.
---T.growthDelay: so viele Millisekunden lang misst das Spiel danach noch den alten Zustand der Felder
local function grow(period)
    for _, f in pairs(g_fieldManager.fields) do
        local st, m = f.state, f.currentMission
        local function apply()
            if (st.sown or st.ripe) and not st.grass and not (m ~= nil and m.isInMissionMap) then
                local desc = T.fruits[st.fruit or 1]
                local old = st.growth or (st.ripe and desc.maxHarvestingGrowthState or 1)
                local info = desc.growthDataSeasonal.periods[period]
                st.growth = info ~= nil and info.growthMapping[old] or old
                st.ripe, st.withered = desc:getIsHarvestReady(st.growth), desc:getIsWithered(st.growth)
            end
            f:updateState()
        end
        if T.growthDelay ~= nil then
            table.insert(T.fieldTasks, {wait = T.growthDelay, run = apply})
        else
            apply()
        end
    end
end

---die Bauern arbeiten ihre Liste ab: reif wird geerntet, Stoppeln werden gegrubbert, offener Boden wird mit Weizen gesaet
local function workNpcs()
    local list = g_fieldManager.pendingFieldUpdates
    for i = #list, 1, -1 do
        local f = table.remove(list, i)
        g_fieldManager.pendingFieldUpdatesMapping[f] = nil
        local st = f.state
        if st.ripe then
            T.types.harvestMission.apply(f)
        elseif st.cut or st.withered then
            bareSoil(f, false)
        elseif st.plowed and not st.sown and T.fruits[1].periods[g_currentMission.environment.currentPeriod] then
            st.sown, st.growth, st.fruit = true, 1, 1
        end
        f:updateState()
    end
end

function T.sim.hour(n)
    local env = g_currentMission.environment
    for _ = 1, n or 1 do
        local hourTold = false
        env.currentHour, env.dayTime = env.currentHour + 1, env.dayTime + HOUR_MS
        if env.currentHour == 24 then
            env.currentHour, env.dayTime = 0, 0
            env.currentDay, env.currentMonotonicDay = env.currentDay + 1, env.currentMonotonicDay + 1
            if env:getDayInPeriodFromDay(env.currentMonotonicDay) == 1 then
                local ended = env.currentPeriod
                env.currentPeriod = ended % 12 + 1
                -- wie das Spiel (gemessen 25.12.2026): die Stunde kommt vor dem Monat, der Monat vor dem Wachstum
                g_messageCenter:publish(MessageType.HOUR_CHANGED, env.currentHour)
                g_messageCenter:publish(MessageType.PERIOD_CHANGED, env.currentPeriod)
                hourTold = true
                T.sim.run(500)
                grow(ended)
                g_messageCenter:publish(MessageType.FINISHED_GROWTH_PERIOD, ended, false)
                workNpcs()
            end
        end
        if not hourTold then
            g_messageCenter:publish(MessageType.HOUR_CHANGED, env.currentHour)
        end
        T.sim.run(1500)
    end
end

function T.sim.toHour(h) while g_currentMission.environment.currentHour ~= h do T.sim.hour() end end

---n Monate weiter, zur ersten Stunde des neuen Monats
function T.sim.month(n)
    for _ = 1, n or 1 do
        local period = g_currentMission.environment.currentPeriod
        while g_currentMission.environment.currentPeriod == period do T.sim.hour() end
    end
end

---gebuchtes Geld eines Hofs
function T.sim.money(farmId)
    local sum = 0
    for _, m in ipairs(T.money) do if m.farmId == farmId then sum = sum + m.amount end end
    return sum
end

function T.sim.settle() T.sim.run(13000) end

---Ruf und Rollen (ABCustomers.lua) sollen das Ergebnis nicht aendern: jeder darf alles, kein Zuschlag
function T.sim.neutral()
    local AK = Auftragsketten
    function AK.canTakeTier() return true end
    function AK.getRepBonus() return 0 end
    function AK.roleAllows() return true end
end

---Loehne je ha aus dem Bauplan, Abschnitt 4
function T.sim.planRates()
    for name, rate in pairs({harvestMission = 2750, baleMission = 2420, cultivateMission = 2530, sowMission = 2200, plowMission = 3080,
        stonePickMission = 2420, fertilizeMission = 1650, herbicideMission = 1650}) do T.types[name].rewardPerHa = rate end
end

---Speichern und Neustart. Fertige, nicht abgerechnete Auftraege stehen danach nicht mehr in der Auftragskarte (wie im Spiel).
function T.sim.restart()
    FSCareerMissionInfo:saveToXMLFile()
    T.listener:deleteMap()
    for _, m in ipairs(g_missionManager.missions) do
        if m.status == MissionStatus.FINISHED then m.isInMissionMap = false end
    end
    T.sim.start()
end

---------------------------------------------------------------------------------------------------
-- Das Auftragsbuch bedienen wie ein Spieler
---------------------------------------------------------------------------------------------------

---nur diese Angebotsarten, jede Groesse, ein fester Lohn ohne Zufall und keine Fahrzeuge. Nach T.sim.start rufen, danach T.sim.hour() oder settle
function T.sim.only(kinds)
    local s = Auftragsketten.settings
    s.offerEvening, s.offerPrep, s.offerSeason, s.offerBale, s.offerMulti = 0, 0, 0, 0, 0
    s.tierProbSmall, s.tierProbMedium, s.tierProbLarge, s.largeMaxOffers, s.largeCooldownHours = 0, 0, 1, 99, 0
    for name, n in pairs(kinds) do s[name] = n end
    s.randomReward, s.vehicleReward = false, false
end

---Neue Spielwelt mit frischer Mod: Monat, nur diese Angebote (siehe T.sim.only), fields() legt die Felder an.
---online: Hoefe, von denen jemand spielt. Danach ist eine Stunde vergangen, die ersten Angebote stehen im Buch.
function T.sim.begin(period, offers, fields, online)
    local AK = Auftragsketten
    if AK.isInitialized then T.listener:deleteMap() end
    for _, m in ipairs({unpack(g_missionManager.missions)}) do m:delete() end
    T.files, T.money, T.fieldTasks, T.leased, g_messageCenter.subs = {}, {}, {}, {}, {}
    T.gearFails, T.preparingHangs, T.noFreeId, T.spawnBlocked = false, false, false, false
    T.makeGear()
    T.sim.world({period = period, online = online or {1}})
    AK.learnedRates, AK.factors, AK.vehicleRewards, AK.vehicleStats, AK.pendingVehicles, AK.largeCooldownUntil = {}, {}, {}, {}, {}, 0
    fields()
    T.sim.start()
    T.sim.only(offers)
    AK.book.contracts, AK.book.order = {}, {}
    T.sim.hour()
    if T.sim.notes ~= nil then T.sim.notes = {} end
end

---Meldungen an Hoefe mitschreiben: T.sim.notes = {{farmId, key, a, b, c, d}}
function T.sim.listen()
    local AK = Auftragsketten
    local notifyFarm = AK.notifyFarm
    T.sim.notes = {}
    function AK.notifyFarm(...)
        table.insert(T.sim.notes, {...})
        return notifyFarm(...)
    end
end

---Anzahl dieser Meldung an diesen Hof
function T.sim.noted(farmId, key)
    local n = 0
    for _, note in ipairs(T.sim.notes) do if note[1] == farmId and note[2] == key then n = n + 1 end end
    return n
end

---laufende oder angebotene Vertraege dieser Art in Anlage-Reihenfolge
function T.sim.contracts(kind, state)
    local list = {}
    for _, id in ipairs(Auftragsketten.book.order) do
        local c = Auftragsketten.getContract(id)
        if (kind == nil or c.kind == kind) and (state == nil or c.state == state) then table.insert(list, c) end
    end
    return list
end

---Knopf druecken: ok, Textschluessel, Werte
function T.sim.act(farmId, action, c, arg) return Auftragsketten.runBookAction(farmId, action, "c" .. c.id, "Anna", arg) end

---Knopf aus der Liste der Seite; nil = es gibt ihn nicht
function T.sim.button(c, farmId, action, arg)
    for _, a in ipairs(Auftragsketten.getActions(c, farmId)) do
        if a.id == action and (arg == nil or a.arg == arg) then return a end
    end
    return nil
end

---die Arbeit auf dem Feld ist getan
function T.sim.work(c, index) c.steps[index].mission:finish(MissionFinishState.SUCCESS) end

---Zustaende aller Schritte als Text, "paid ready pending"
function T.sim.states(c)
    local list = {}
    for i, st in ipairs(c.steps) do list[i] = st.state end
    return table.concat(list, " ")
end

function T.sim.types(c)
    local list = {}
    for i, st in ipairs(c.steps) do list[i] = string.gsub(st.type, "Mission", "") end
    return table.concat(list, " ")
end

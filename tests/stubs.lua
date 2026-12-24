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

-- fields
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
-- like the game: one cached table; growth 4 / 8 = grass / wheat standing, 5 / 10 = cut
function Field:updateState()
    local st = self.state or {}
    self.fs = self.fs or {}
    self.fs.fruitTypeIndex = st.grass and 4 or st.fruit or 1
    self.fs.growthState = st.grass and (st.mowed and 5 or 4) or (st.ripe and 8 or (st.cut and 10 or 0))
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
g_fieldManager = setmetatable({fields = {}}, {__index = FieldManager})

-- missions
AbstractMission = {VEHICLE_USE_COST = 500}
local AbstractMission_mt = Class(AbstractMission)
function AbstractMission.new(isServer, isClient, title, customMt)
    local self = setmetatable({}, customMt or AbstractMission_mt)
    self.isServer = isServer
    self.title = title
    self.status = MissionStatus.CREATED
    self.finishState = MissionFinishState.NONE
    self.reward = 0
    self.vehicles = {}
    T.uid = (T.uid or 0) + 1
    self.uniqueId = "m" .. T.uid
    local data = g_missionManager:getMissionTypeDataByName(self:getMissionTypeName())
    data.numInstances = data.numInstances + 1
    return self
end
function AbstractMission:getUniqueId() return self.uniqueId end
function AbstractMission:getFinishedDetails() return {{title = "Lohn", value = tostring(self:getActualReward())}} end
function AbstractMission:getTitle() return self.title end
function AbstractMission:getDetails() return {{title = "Lohn", value = tostring(self:getReward())}} end
function AbstractMission:getWasStarted() return self.status ~= MissionStatus.CREATED end
function AbstractMission:validate() return true end
function AbstractMission:getReward() return self.reward end
function AbstractMission:register() end
function AbstractMission:start(spawnVehicles)
    self.status = MissionStatus.RUNNING
    self.spawnedVehicles = spawnVehicles
    if spawnVehicles and self.vehiclesToLoad ~= nil then
        for _, info in ipairs(self.vehiclesToLoad) do
            local v = {configFileName = info.filename, deleted = false}
            function v:getIsBeingDeleted() return self.deleted end
            function v:delete() self.deleted = true end
            table.insert(self.vehicles, v)
            T.leased = T.leased or {}
            table.insert(T.leased, v)
        end
    end
    return true
end
function AbstractMission:removeAccess()
    for _, v in ipairs(self.vehicles) do if not v:getIsBeingDeleted() then v:delete() end end
    self.vehicles = {}
end
function AbstractMission:getVehicleCosts()
    if self.vehiclesToLoad == nil then return 0 end
    return #self.vehiclesToLoad * AbstractMission.VEHICLE_USE_COST
end
function AbstractMission:getActualVehicleCosts()
    if self.spawnedVehicles then return self:getVehicleCosts() end
    return 0
end
function AbstractMission:finish(finishState)
    self.status = MissionStatus.FINISHED
    self.finishState = finishState
    if finishState ~= MissionFinishState.SUCCESS then self:removeAccess() end
end
function AbstractMission:getActualReward()
    if self.finishState == MissionFinishState.SUCCESS then return self:getReward() end
    return 0
end
function AbstractMission:getTotalReward() return self:getActualReward() - self:getActualVehicleCosts() end
function AbstractMission:dismiss()
    if self.status ~= MissionStatus.DISMISSED then
        self.status = MissionStatus.DISMISSED
        if self.finishState == MissionFinishState.SUCCESS then self:removeAccess() end
        local change = self:getTotalReward()
        if change ~= 0 then g_currentMission:addMoney(change, self.farmId, MoneyType.MISSIONS, true, true) end
    end
end
function AbstractMission:delete()
    g_missionManager:removeMission(self)
    local data = g_missionManager:getMissionTypeDataByName(self:getMissionTypeName())
    if data ~= nil then data.numInstances = math.max(data.numInstances - 1, 0) end
end
function AbstractMission:isSpawnSpaceAvailable() return not T.spawnBlocked end

AbstractFieldMission = {FIELD_SIZE_MEDIUM = 8, FIELD_SIZE_LARGE = 20}
local AbstractFieldMission_mt = Class(AbstractFieldMission, AbstractMission)
function AbstractFieldMission.new(isServer, isClient, title, customMt)
    return AbstractMission.new(isServer, isClient, title, customMt or AbstractFieldMission_mt)
end
function AbstractFieldMission:init(field)
    self.field = field
    field:setMission(self)
    self.vehiclesToLoad = {{filename = "tractor.xml"}}
    return true
end
function AbstractFieldMission:delete()
    if self.field ~= nil then self.field:setMission(nil) end
    AbstractMission.delete(self)
end
function AbstractFieldMission:validate() return not self.field:getHasOwner() end
function AbstractFieldMission:getVehicleSize()
    local a = self.field:getAreaHa()
    if a > AbstractFieldMission.FIELD_SIZE_LARGE then return "large"
    elseif a > AbstractFieldMission.FIELD_SIZE_MEDIUM then return "medium" end
    return "small"
end
function AbstractFieldMission:getReward() return math.floor(self.rewardPerHa * self.field:getAreaHa()) end

-- generic field mission type factory: avail(field) decides whether the game would offer it,
-- apply(field) is the field state after success
local function makeType(name, rewardPerHa, avail, apply)
    local cls = {}
    local mt = Class(cls, AbstractFieldMission)
    cls.NAME = name
    function cls:getMissionTypeName() return name end
    function cls.tryGenerateMission()
        local data = g_missionManager:getMissionTypeDataByName(name)
        if data.numInstances >= data.maxNumInstances then return nil end
        local field = g_fieldManager:getFieldForMission()
        if field == nil or field.currentMission ~= nil or not avail(field) then return nil end
        local m = AbstractFieldMission.new(true, false, T.titles[name] or name, mt)
        m.rewardPerHa = rewardPerHa
        m:init(field)
        return m
    end
    function cls:finish(state)
        AbstractFieldMission.finish(self, state)
        if state == MissionFinishState.SUCCESS and apply ~= nil then apply(self.field) end
    end
    function AbstractFieldMission.finish(self, state) AbstractMission.finish(self, state) end
    cls.apply = apply
    return cls
end
FruitType = FruitType or {}
FruitType.UNKNOWN = 0
T.fruits = {
    {index = 1, name = "WHEAT", allowsSeeding = true, useForFieldMissions = true, periods = {[7] = true}},
    {index = 2, name = "MAIZE", allowsSeeding = true, useForFieldMissions = true, periods = {[2] = true, [7] = true}},
    {index = 3, name = "POTATO", allowsSeeding = true, useForFieldMissions = true, periods = {[1] = true, [7] = true}},
    {index = 4, name = "GRASS", allowsSeeding = true, useForFieldMissions = false, periods = {[7] = true}},
}
for _, ft in ipairs(T.fruits) do ft.getIsPlantableInPeriod = function(self, mode, p) return p == nil or self.periods[p] == true end end -- like the game: without a month always true
T.fruits[1].cutState, T.fruits[1].maxHarvestingGrowthState = 10, 8
T.fruits[4].cutState, T.fruits[4].maxHarvestingGrowthState = 5, 4
g_fruitTypeManager = {getFruitTypes = function() return T.fruits end, getFruitTypeByIndex = function(self, i) return T.fruits[i] end}

T.titles = {harvestMission = "Ernte", plowMission = "Pfluegen", cultivateMission = "Grubbern", sowMission = "Saat",
    fertilizeMission = "Duengen", herbicideMission = "Spritzen", stonePickMission = "Steine", mowMission = "Maehen",
    tedderMission = "Wenden", baleMission = "Pressen", baleWrapMission = "Wickeln", weedMission = "Striegeln", hoeMission = "Hacken"}

local S = function(f) return f.state end
T.types = {
    harvestMission = makeType("harvestMission", 2000, function(f) return S(f).ripe and not S(f).grass end,
        function(f) S(f).ripe = false; S(f).sown = false; S(f).plowed = false; S(f).cut = true end),
    plowMission = makeType("plowMission", 2800, function(f) return not S(f).plowed and not S(f).sown and not S(f).ripe and not S(f).grass end,
        function(f) S(f).plowed = true end),
    cultivateMission = makeType("cultivateMission", 2300, function(f) return not S(f).plowed and not S(f).sown and not S(f).ripe and not S(f).grass end,
        function(f) S(f).plowed = true end),
    sowMission = makeType("sowMission", 2000, function(f) return S(f).plowed and not S(f).sown and f.plannedFruitTypeIndex ~= 0 end, -- like the game: no planned fruit, no contract
        function(f) S(f).sown = true; S(f).growHours = 0 end),
    fertilizeMission = makeType("fertilizeMission", 1500, function(f) return S(f).sown and not S(f).ripe and not S(f).fertilized end,
        function(f) S(f).fertilized = true end),
    herbicideMission = makeType("herbicideMission", 1500, function(f) return false end, nil),
    weedMission = makeType("weedMission", 1500, function(f) return false end, nil),
    hoeMission = makeType("hoeMission", 1500, function(f) return false end, nil),
    stonePickMission = makeType("stonePickMission", 1000, function(f) return S(f).stones == true end,
        function(f) S(f).stones = false end),
    mowMission = makeType("mowMission", 1200, function(f) return S(f).grass and not S(f).mowed end,
        function(f) S(f).mowed = true end),
    -- like the game (measured 2026-12-24): only on standing grass; the game cuts it and lays the grass out itself
    tedderMission = makeType("tedderMission", 800, function(f) return S(f).grass and f.fs ~= nil and f.fs.growthState == 4 end,
        function(f) S(f).tedded = true end),
    baleMission = makeType("baleMission", 1500, function(f) return not S(f).grass and f.fs ~= nil and f.fs.fruitTypeIndex == 1 and f.fs.growthState == 8 end, -- straw only
        function(f) S(f).baled = true end),
    baleWrapMission = makeType("baleWrapMission", 900, function(f) return S(f).grass and f.fs ~= nil and f.fs.growthState == 4 end,
        function(f) S(f).wrapped = true end)
}

MissionManager = {MAX_MISSIONS = 40, MAX_MISSIONS_PER_FARM = 3}
local MissionManager_mt = Class(MissionManager)
g_missionManager = setmetatable({missions = {}, missionTypes = {}, nameToMissionType = {}, missionsToDelete = {}}, MissionManager_mt)
function MissionManager:registerMissionType(cls, name, maxN)
    local mt = {name = name, classObject = cls, typeId = #self.missionTypes + 1, data = {numInstances = 0, maxNumInstances = maxN or 2}}
    table.insert(self.missionTypes, mt)
    self.nameToMissionType[string.upper(name)] = mt
end
function MissionManager:getMissionType(name) return self.nameToMissionType[string.upper(name)] end
function MissionManager:getMissionTypeDataByName(name) local mt = self:getMissionType(name) return mt and mt.data end
function MissionManager:registerMission(mission, missionType) mission.type = missionType; mission:register(); table.addElement(self.missions, mission) end
function MissionManager:removeMission(m) table.removeElement(self.missions, m) end
function MissionManager:dismissMission(m) m:dismiss(); m:delete() end
function MissionManager:getMissionsList(farmId)
    local out = {}
    for _, m in ipairs(self.missions) do if m.farmId == nil or m.farmId == farmId then table.insert(out, m) end end
    return out
end
function MissionManager:markMissionForDeletion(m) table.addElement(self.missionsToDelete, m) end
function MissionManager:updateMissions()
    for i = #self.missionsToDelete, 1, -1 do local m = table.remove(self.missionsToDelete, i); m:delete() end
end
function MissionManager:hasFarmReachedMissionLimit(farmId)
    local total = 0
    for _, m in ipairs(self.missions) do if m.farmId == farmId and m:getWasStarted() then total = total + 1 end end
    return total >= MissionManager.MAX_MISSIONS_PER_FARM
end
function MissionManager:startMission(mission, farmId, spawnVehicles)
    if self:hasFarmReachedMissionLimit(farmId) then return MissionStartState.LIMIT_REACHED end
    if mission.status ~= MissionStatus.CREATED then return MissionStartState.ALREADY_STARTED end
    for _, m in ipairs(self.missions) do if m.status == MissionStatus.PREPARING then return MissionStartState.PENDING_MISSION end end
    if not mission:validate() then mission:delete() return MissionStartState.NOT_AVAILABLE_ANYMORE end
    mission.farmId = farmId
    mission:start(spawnVehicles)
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
for _, name in ipairs({"harvestMission", "plowMission", "cultivateMission", "sowMission", "fertilizeMission", "herbicideMission",
    "weedMission", "hoeMission", "stonePickMission", "mowMission", "tedderMission", "baleMission", "baleWrapMission"}) do
    g_missionManager:registerMissionType(T.types[name], name, 3)
end

-- mission / farm
g_currentMission = {missionInfo = {savegameDirectory = "/sg"}, missionDynamicInfo = {isMultiplayer = true}, farmId = 1}
function g_currentMission:addMoney(amount, farmId, moneyType) table.insert(T.money, {amount = amount, farmId = farmId, type = moneyType}) end
function g_currentMission:getFarmId() return self.farmId end
function g_currentMission:addIngameNotification(kind, text) table.insert(T.notifications, text) end

g_server = {}
function g_server:broadcastEvent(ev) table.insert(T.broadcasts, ev) end
g_client = nil
g_dedicatedServer = {}

-- player requests (names in messages): the game's events call the mission manager
T.users = {}
g_currentMission.userManager = {getUserByConnection = function(_, c)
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
-- like the game: the list cell and the details show mission:getReward()
function InGameMenuContractsFrame:populateCellForItemInSection(list, section, index, cell) T.cellReward = T.cellMission:getReward() end
function InGameMenuContractsFrame:updateList() T.menuList = g_missionManager:getMissionsList(T.menuFarm) end
function InGameMenuContractsFrame:updateDetailContents(section, index) T.detailReward = T.selectedMission:getReward(); T.detailList = T.selectedMission:getDetails() end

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

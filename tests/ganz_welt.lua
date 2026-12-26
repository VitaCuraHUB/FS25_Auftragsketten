-- Gemeinsame Welt ohne Attrappen (test_e_ganz, test_e_ruhe): zwei Hoefe, Shop, Felder, Verkaufsstellen, Silos, Fabriken.
local AK, sim = Auftragsketten, T.sim
sim.neutral()
sim.planRates()
AK.DEFAULTS.vehicleReward = false      -- Geld statt Fahrzeug: nur so laesst sich die Summe nachrechnen
AK.DEFAULTS.fundHours = 0.002            -- echte Stunden: hier reichen ein paar Sekunden je Ziehung
MoneyType.OTHER = "other"
MoneyType.SHOP_VEHICLE_BUY = "shopVehicleBuy"
Vehicle = {calculateSellPrice = function(_, age, ms, price, repair, paint) return price * 0.8 - repair - paint end}
Wearable = {calculateRepairPrice = function(p, d) return p * d * 0.1 end, calculateRepaintPrice = function(p, w) return p * w * 0.05 end}

---------------------------------------------------------------------------------------------------
-- Waren, Preise, Shop
---------------------------------------------------------------------------------------------------
local PRICES = {WHEAT = 0.34, BARLEY = 0.31, OAT = 0.53, CANOLA = 0.6, MAIZE = 0.38, SOYBEAN = 0.78, SUNFLOWER = 0.67, SORGHUM = 0.43,
    POTATO = 0.22, FLOUR = 0.69, BREAD = 1.2, CAKE = 2.4, CHEESE = 1.9, BUTTER = 2, EGG = 1.2, HONEY = 3, MILK = 0.8, WOOL = 1.7,
    FABRIC = 3, CLOTHES = 4, CANOLA_OIL = 1.6, SUNFLOWER_OIL = 1.7, POTATOCHIPS = 2.2, GRAPEJUICE = 1.9, APPLEJUICE = 1.7,
    GRAPE = 0.9, STRAW = 0.2, DRYGRASS_WINDROW = 0.2, MANURE = 0.1, PIGFOOD = 0.5, LETTUCE = 1.5, TOMATO = 1.6, CARROT = 0.4,
    WOOD = 1.5, WOODCHIPS = 0.4, BOARDS = 2.1, PLANKS = 2.1, FURNITURE = 3.1, STONE = 0.5, CEMENT = 0.9, ROOFPLATES = 1.4,
    FISH = 3.5, COMPOST = 0.3, FIREWOOD = 0.8}
local names = {}
for name in pairs(PRICES) do names[#names + 1] = name end
table.sort(names)
T.fillTypes = {}
for i, name in ipairs(names) do
    T.fillTypes[i] = {name = name, title = "Ware " .. name, index = i, pricePerLiter = PRICES[name],
        economy = {factors = {1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1}}}
end
for _, desc in ipairs(T.fruits) do desc.literPerSqm = 0.8 end
EconomyManager = {getPriceMultiplier = function() return 1 end}
g_fruitTypeManager.getFillTypeByFruitTypeIndex = function(_, i)
    return g_fillTypeManager.getFillTypeByName ~= nil and g_fillTypeManager:getFillTypeByName(T.fruits[i].name) or nil
end

local function item(xml, cat, price, brand)
    return {xmlFilename = xml, name = xml, categoryName = cat, categoryNames = {cat}, price = price, brandIndex = brand, specs = {},
        species = StoreSpecies.VEHICLE, showInStore = true, imageFilename = xml .. ".dds"}
end
for i = #T.storeItems, 1, -1 do T.storeItems[i] = nil end
local brand = 0
for _, cat in ipairs({"PLOWS", "SPRAYERS", "AUGERWAGONS", "MOWERS", "FORKLIFTS", "TRAILERS", "TRACTORSM", "WOODTRANSPORT"}) do
    for _, price in ipairs({6000, 22000, 45000, 60000, 220000}) do
        brand = brand + 1
        table.insert(T.storeItems, item(cat .. price .. ".xml", cat, price, brand))
    end
end
local uid = 0
local VehicleMeta = {__index = {
    getSellPrice = function(self) return self.sell end, setOperatingTime = function() end, setDamageAmount = function() end,
    addWearAmount = function() end, setOwnerFarmId = function(self, f) self.ownerFarmId = f end,
    delete = function(self) table.removeElement(g_currentMission.vehicleSystem.vehicles, self) end
}}
function VehicleLoadingData:load(cb, target, args)
    uid = uid + 1
    local v = setmetatable({configFileName = self.storeItem.xmlFilename, ownerFarmId = self.ownerFarmId, sell = self.storeItem.price,
        propertyState = self.propertyState, uniqueId = "uid" .. uid, age = 0}, VehicleMeta)
    T.registerObject(v)
    table.insert(g_currentMission.vehicleSystem.vehicles, v)
    cb(target, {v}, VehicleLoadingState.OK, args)
end

---------------------------------------------------------------------------------------------------
-- Welt
---------------------------------------------------------------------------------------------------
local FARMS = {1, 2}
sim.begin(4, {offerEvening = 2, offerPrep = 2, offerSeason = 2, offerBale = 1, offerMulti = 3}, function()
    for i = 1, 30 do
        sim.field({id = i, ha = 3 + i % 6, ripe = i % 3 == 0, cut = i % 3 == 1, plowed = i % 3 == 2, owned = i > 22, fruit = 1})
    end
end, FARMS)
T.tradeWares()
for i = 23, 30 do T.landOwner[i] = i % 2 + 1 end
for _, field in pairs(g_fieldManager.fields) do field.farmland = {id = field:getId()} end
local markets = {}
for i = 1, 3 do
    local prices = {}
    for name, p in pairs(PRICES) do prices[name] = p * (1 + i / 50) end
    markets[i] = T.addStation("ps" .. i, "Stelle " .. i, prices)
end
T.supplyWorld()
g_currentMission.vehicleSystem = {vehicles = T.vehicles, getVehicleByUniqueId = function() return nil end}
g_missionManager.missionVehicles = {}
for _, farmId in ipairs(FARMS) do
    T.addSilo(farmId, {WHEAT = 40000, BARLEY = 20000, OAT = 20000, POTATO = 30000,
        STRAW = 20000, DRYGRASS_WINDROW = 20000, STONE = 9000, WOOD = 9000,
        MANURE = 9000})
    T.addStable(farmId, 20, {"MILK"}, {"EGG", "WOOL"}, {MILK = 5000})
    T.addFactory(farmId, {{output = "FLOUR", cycles = 500, amount = 10}, {output = "BREAD", cycles = 400, amount = 10},
        {output = "CHEESE", cycles = 300, amount = 10}, {output = "BUTTER", cycles = 300, amount = 10},
        {output = "CANOLA_OIL", cycles = 300, amount = 10}, {output = "BOARDS", cycles = 300, amount = 10},
        {output = "CEMENT", cycles = 300, amount = 10}, {output = "FABRIC", cycles = 200, amount = 10},
        {output = "CAKE", cycles = 200, amount = 10}, {output = "GRAPEJUICE", cycles = 200, amount = 10}}, {})
    for _, name in ipairs({"EGG", "WOOL", "HONEY"}) do T.addPallet(farmId, name, 2000) end
    T.beeFarms[farmId] = true
end

return {farms = FARMS, markets = markets, prices = PRICES}

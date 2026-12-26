-- FS25_Auftragsketten - Auftragsbuch: was ein Hof erzeugt und wie viel davon bereitliegt
--
-- Quellen: Staelle mit Tieren, Bienen, Gewaechshaeuser, Fabriken (laufende Linien), Paletten, Ballen und Ladungen des Hofs,
-- eigene Felder mit Frucht, Lager (Holz, Steine). Nur der Server rechnet, je Hof hoechstens einmal je Spielstunde.
-- Jede Spielfunktion steht in pcall: faellt eine Quelle aus, zaehlen die anderen trotzdem.
--
--   AK.supply.getProducers(farmId)   Liste {name, index, group, perMonth, onHand, revier}
--                                    group: farm factory field wood stone; revier: acker stall wald
--   AK.supply.onHand(farmId, name)   Liter im Lager, in Produktionslagern, Staellen, auf Paletten, Ballen und Fahrzeugen
--   AK.supply.canMake(farmId, name)  der Hof hat ein Gebaeude, das die Ware ausgibt, ob es laeuft oder nicht
--   AK.supply.families(farmId)       {[Familie] = true}, Familien in AK.supply.FAMILIES

local AK = Auftragsketten
AK.supply = AK.supply or {}
local supply = AK.supply

local function set(words)
    local s = {}
    for word in string.gmatch(words, "%S+") do
        s[word] = true
    end
    return s
end

-- Warenfamilien (Kunden im Buch), revier = Marke des Angebots
supply.FAMILIES = {
    korn = {revier = "acker", wares = set("WHEAT BARLEY OAT SORGHUM RICE RICELONGGRAIN FLOUR BREAD WHOLEWHEATBREAD CREAMERY_2 CEREAL OAT_BISCUITS HM_MALT HM_FARMBEER")},
    oel = {revier = "acker", wares = set("CANOLA SUNFLOWER SOYBEAN MAIZE POTATO SUGARBEET SUGARBEET_CUT SUGARCANE CANOLA_OIL SUNFLOWER_OIL OILFACTORY_1 OILFACTORY_4 POTATOCHIPS CORNTORTILLA CRISPS_3")},
    gemuese = {revier = "acker", wares = set("CARROT PARSNIP BEETROOT PEA GREENBEAN SPINACH NAPACABBAGE ONION GARLIC SPRING_ONION CHILLI GREENPEPPER SOUPCANSBEETROOT SOUPCANSMIXED SOUPCANSPARSNIP PICKLES JARRED_GREENBEAN VEGGIEBALLS HM_FARMBASKET")},
    garten = {revier = "stall", wares = set("LETTUCE TOMATO CUCUMBER OYSTER ENOKI STRAWBERRY WATERMELON RASPBERRY_PALLET SALAD_2 SALAD_3 SALAD_4 SALAD_5 SALAD_6")},
    obst = {revier = "acker", wares = set("GRAPE OLIVE APPLE PEAR PLUM APPLEJUICE GRAPEJUICE HM_WINE HM_SPIRIT RAISINS OLIVE_OIL")},
    milch = {revier = "stall", wares = set("MILK GOATMILK BUFFALOMILK CHEESE BUTTER GOATCHEESE AGEGOATCHEESE BUFFALOMOZZARELLA GORGONZOLA HM_CELLARCHEESE HM_FRESHWHEY MILK_BOTTLED YOGHURT CREAMERY_3 CREAMERY_4 GARLICBUTTER")},
    wolle = {revier = "stall", wares = set("WOOL FABRIC HM_WOOLBLANKET CLOTHES ROPE")},
    eierhonig = {revier = "stall", wares = set("EGG HONEY HM_HONEYCAKE CAKE CREAMERY_1")},
    futter = {revier = "stall", wares = set("PIGFOOD CORNGLUTENMEAL CANOLAMEAL SOYBEANMEAL SORGHUMMEAL MINERAL_FEED FORAGE")},
    wiese = {revier = "stall", wares = set("OAT DRYGRASS_WINDROW GRASS_WINDROW SILAGE STRAW")},
    fisch = {revier = "stall", wares = set("FISH HM_SMOKEDFISH")},
    holz = {revier = "wald", wares = set("WOOD WOODCHIPS FIREWOOD BOARDS PLANKS CHARCOAL HM_CRATE HM_WOODTOY HM_PELLETS BARREL WOODBEAM FURNITURE CHARPENTE RESIN PAPERROLL")},
    stein = {revier = "wald", wares = set("STONE SAND CEMENT CEMENTBRICKS ROOFPLATES LIME GRAVEL_FINE COMPOST QUALITYCOMPOST POTSOIL PREFABWALL BATHTUB")}
}

-- Waren, die aus Stall und Garten kommen (auch wenn sie nur noch auf Paletten liegen)
local ANIMAL_WARES = set("MILK GOATMILK BUFFALOMILK EGG WOOL HONEY FISH LETTUCE TOMATO STRAWBERRY CUCUMBER OYSTER ENOKI")
-- kommt vom Feld (lose oder als Ballen)
local CROP_WARES = set("WHEAT BARLEY OAT SORGHUM RICE RICELONGGRAIN CANOLA SUNFLOWER SOYBEAN MAIZE POTATO SUGARBEET SUGARCANE "
    .. "CARROT PARSNIP BEETROOT PEA GREENBEAN SPINACH GRAPE OLIVE DRYGRASS_WINDROW GRASS_WINDROW SILAGE STRAW")
-- kommt aus dem Stall, ist aber nichts zum Liefern
local NOT_FOR_SALE = set("MANURE LIQUIDMANURE STRAW WATER DIGESTATE")
local GROUP_RANK = {farm = 1, factory = 2, field = 3, wood = 4, stone = 5}

local cache = {}        -- farmId -> Stand dieser Spielstunde

function supply.invalidate()
    cache = {}
end

---Familien einer Ware, in fester Reihenfolge; leer = die Ware gehoert zu keiner
function supply.familiesOf(name)
    local list = {}
    for id, family in pairs(supply.FAMILIES) do
        if family.wares[name] then
            table.insert(list, id)
        end
    end
    table.sort(list)
    return list
end

local function revierOf(name, group)
    if group == "farm" then
        return "stall"
    elseif group == "field" then
        return "acker"
    elseif group == "wood" or group == "stone" then
        return "wald"
    end
    local family = supply.familiesOf(name)[1]
    return family ~= nil and supply.FAMILIES[family].revier or "acker"
end

local function try(func, ...)
    local ok, a, b = pcall(func, ...)
    if ok then
        return a, b
    end
    return nil
end

local function wareName(index)
    return index ~= nil and try(g_fillTypeManager.getFillTypeNameByIndex, g_fillTypeManager, index) or nil
end

---------------------------------------------------------------------------------------------------
-- Sammeln
---------------------------------------------------------------------------------------------------

local function addAmount(data, name, liters)
    if name ~= nil and (liters or 0) > 0 then
        data.amounts[name] = (data.amounts[name] or 0) + liters
    end
end

---Ware als Erzeugnis des Hofs merken; bei mehreren Quellen gilt die erste Gruppe nach GROUP_RANK, perMonth zaehlt zusammen
local function addProducer(data, name, group, perMonth)
    if name == nil or NOT_FOR_SALE[name] and group == "farm" then
        return
    end
    local p = data.producers[name]
    if p == nil then
        p = {name = name, group = group, perMonth = 0}
        data.producers[name] = p
    elseif GROUP_RANK[group] < GROUP_RANK[p.group] then
        p.group = group
    end
    p.perMonth = p.perMonth + (perMonth or 0)
end

local function addStorage(data, storage)
    if storage == nil or storage.getFillLevels == nil or data.seen[storage] then
        return
    end
    data.seen[storage] = true
    local levels = try(storage.getFillLevels, storage)
    for index, level in pairs(levels or {}) do
        addAmount(data, wareName(index), level)
    end
end

local function listOf(spec, field, fallback)
    local list = spec ~= nil and (spec[field] or spec[fallback]) or nil
    return list or {}
end

---Stall: Milch und Paletten (Eier, Wolle). Erzeuger nur mit Tieren, koennen auch ohne
local function addStable(data, p)
    for _, spec in ipairs({p.spec_husbandryMilk or false, p.spec_husbandryPallets or false}) do
        if spec then
            for _, index in ipairs(listOf(spec, "fillTypes", "activeFillTypes")) do
                local name = wareName(index)
                if name ~= nil then
                    data.makes[name] = true
                end
            end
        end
    end
    local animals = p.getNumOfAnimals ~= nil and try(p.getNumOfAnimals, p) or 0
    if (animals or 0) < 1 then
        return
    end
    for _, spec in ipairs({p.spec_husbandryMilk or false, p.spec_husbandryPallets or false}) do
        if spec then
            for _, index in ipairs(listOf(spec, "activeFillTypes", "fillTypes")) do
                addProducer(data, wareName(index), "farm", 0)
            end
        end
    end
end

local function isGreenhouse(p)
    local file = string.lower(tostring(p.configFileName or ""))
    return string.find(file, "greenhouse", 1, true) ~= nil or string.find(file, "gewaechshaus", 1, true) ~= nil
        or string.find(file, "gewachshaus", 1, true) ~= nil
end

---Liter je Monat, die eine laufende Linie ausgibt, ohne Anteil
local function cyclesPerMonth(line)
    return line.cyclesPerMonth or (line.cyclesPerHour and line.cyclesPerHour * 24) or (line.cyclesPerMinute or 0) * 1440
end

---Fabrik oder Gewaechshaus
local function addProduction(data, p, pp)
    addStorage(data, pp.storage)
    local group = isGreenhouse(p) and "farm" or "factory"
    local active, count = {}, 0
    for _, line in pairs(pp.activeProductions or {}) do
        active[line] = true
        count = count + 1
    end
    local share = (pp.sharedThroughputCapacity ~= false and count > 1) and count or 1
    for _, line in ipairs(pp.productions or {}) do
        if not line.serverRulesDisabled then
            for _, output in ipairs(line.outputs or {}) do
                local name = wareName(output.type)
                if name ~= nil then
                    data.makes[name] = true
                    if group == "factory" then
                        data.factoryMakes[name] = true
                    end
                    if active[line] then
                        addProducer(data, name, group, cyclesPerMonth(line) * (output.amount or 0) / share)
                    end
                end
            end
        end
    end
end

local function addPlaceables(data, farmId)
    local system = g_currentMission ~= nil and g_currentMission.placeableSystem or nil
    for _, p in pairs(system ~= nil and system.placeables or {}) do
        try(function()
            if p:getOwnerFarmId() ~= farmId then
                return
            end
            local silo = p.spec_silo
            if silo ~= nil and not silo.storagePerFarm then
                for _, storage in ipairs(silo.storages or {}) do
                    addStorage(data, storage)
                end
            end
            if p.spec_siloExtension ~= nil then
                addStorage(data, p.spec_siloExtension.storage)
            end
            if p.spec_husbandry ~= nil then
                addStorage(data, p.spec_husbandry.storage)
            end
            if p.spec_husbandryMilk ~= nil or p.spec_husbandryPallets ~= nil then
                addStable(data, p)
            end
            if p.spec_productionPoint ~= nil and p.spec_productionPoint.productionPoint ~= nil then
                addProduction(data, p, p.spec_productionPoint.productionPoint)
            end
        end)
    end
end

local function addBees(data, farmId)
    local system = g_currentMission ~= nil and g_currentMission.beehiveSystem or nil
    if system ~= nil and system.getFarmHasBeehive ~= nil and try(system.getFarmHasBeehive, system, farmId) then
        data.makes.HONEY = true
        addProducer(data, "HONEY", "farm", 0)
    end
end

---Paletten, Ballen und Ladungen des Hofs: zaehlen als Bestand, und wenn die Ware sonst nirgends herkommt, als Erzeugnis
local function addCarried(data, name, liters)
    if name == nil or (liters or 0) <= 0 or #supply.familiesOf(name) == 0 then
        return
    end
    addAmount(data, name, liters)
    data.carried[name] = true
end

local function addVehicles(data, farmId)
    local system = g_currentMission ~= nil and g_currentMission.vehicleSystem or nil
    for _, v in pairs(system ~= nil and system.vehicles or {}) do
        try(function()
            local isMission = VehiclePropertyState ~= nil and v.propertyState == VehiclePropertyState.MISSION
            if isMission or v.spec_fillUnit == nil or v:getOwnerFarmId() ~= farmId then
                return
            end
            for i in pairs(v.spec_fillUnit.fillUnits or {}) do
                addCarried(data, wareName(v:getFillUnitFillType(i)), v:getFillUnitFillLevel(i))
            end
        end)
    end
end

---Ballen liegen nicht bei den Fahrzeugen (im Spiel zu pruefen: ItemSystem)
local function addBales(data, farmId)
    local system = g_currentMission ~= nil and g_currentMission.itemSystem or nil
    local items = system ~= nil and (system.itemsToSave or system.itemByUniqueId) or nil
    for _, entry in pairs(items or {}) do
        try(function()
            local bale = entry.item or entry
            if bale.fillType ~= nil and bale.fillLevel ~= nil and bale:getOwnerFarmId() == farmId then
                addCarried(data, wareName(bale.fillType), bale.fillLevel)
            end
        end)
    end
end

local function addFields(data, farmId)
    if g_fieldManager == nil or g_farmlandManager == nil then
        return
    end
    for _, field in pairs(g_fieldManager.fields or {}) do
        try(function()
            if field.farmland == nil or g_farmlandManager:getFarmlandOwner(field.farmland.id) ~= farmId then
                return
            end
            local state = field:getFieldState()
            local fillType = state.fruitTypeIndex ~= nil and g_fruitTypeManager:getFillTypeByFruitTypeIndex(state.fruitTypeIndex) or nil
            if fillType ~= nil and fillType.name ~= nil then
                data.fields[fillType.name] = true
                addProducer(data, fillType.name, "field", 0)
            end
        end)
    end
end

---Holz und Steine im Lager, und was nur noch auf Paletten liegt
local function addLeftovers(data, farmId)
    for name, group in pairs({WOOD = "wood", STONE = "stone"}) do
        if (data.amounts[name] or 0) > 0 then
            addProducer(data, name, group, 0)
        end
    end
    local sold = AK.book.sold[farmId]
    if sold ~= nil and sold.WOOD ~= nil then
        addProducer(data, "WOOD", "wood", 0)
    end
    -- Fabrik steht, aber die Ware wurde verkauft: sie bleibt Fabrikware (sonst gaelte der Deckel der Praemie nicht)
    for name in pairs(data.factoryMakes) do
        if data.producers[name] == nil and sold ~= nil and sold[name] ~= nil and not CROP_WARES[name] then
            addProducer(data, name, "factory", 0)
        end
    end
    for name in pairs(data.carried) do
        if data.producers[name] == nil then
            -- zugekaufte Verarbeitungsware ist kein Erzeugnis: die zaehlt nur, wenn der Hof sie selbst herstellen kann
            local group = data.makes[name] and "factory" or nil
            if ANIMAL_WARES[name] then
                group = "farm"
            elseif name == "WOOD" then
                group = "wood"
            elseif name == "STONE" then
                group = "stone"
            elseif CROP_WARES[name] then
                group = "field"
            end
            if group ~= nil then
                addProducer(data, name, group, 0)
            end
        end
    end
end

local function collect(farmId)
    local data = {amounts = {}, producers = {}, makes = {}, factoryMakes = {}, fields = {}, carried = {}, seen = {}}
    if g_server == nil or farmId == nil or farmId == FarmManager.SPECTATOR_FARM_ID then
        return data
    end
    for _, source in ipairs({addPlaceables, addBees, addVehicles, addBales, addFields}) do
        local ok, err = pcall(source, data, farmId)
        if not ok then
            AK.log("Warnung: Erzeuger nicht vollstaendig gelesen: %s", tostring(err))
        end
    end
    addLeftovers(data, farmId)
    return data
end

local function get(farmId)
    local data = cache[farmId]
    if data == nil then
        data = collect(farmId)
        cache[farmId] = data
    end
    return data
end

---------------------------------------------------------------------------------------------------
-- Schnittstelle
---------------------------------------------------------------------------------------------------

function supply.getProducers(farmId)
    local data, list = get(farmId), {}
    for name, p in pairs(data.producers) do
        local index = g_fillTypeManager:getFillTypeIndexByName(name)
        if index ~= nil then
            table.insert(list, {name = name, index = index, group = p.group, perMonth = p.perMonth,
                onHand = data.amounts[name] or 0, revier = revierOf(name, p.group)})
        end
    end
    table.sort(list, function(a, b) return a.name < b.name end)
    return list
end

function supply.onHand(farmId, name)
    return get(farmId).amounts[name] or 0
end

function supply.canMake(farmId, name)
    return get(farmId).makes[name] == true
end

function supply.families(farmId)
    local data, result = get(farmId), {}
    local function add(name)
        for _, id in ipairs(supply.familiesOf(name)) do
            result[id] = true
        end
    end
    for name in pairs(data.producers) do
        add(name)
    end
    for name in pairs(data.amounts) do
        add(name)
    end
    return result
end

AK.registerModule("erzeuger", {
    onLoaded = supply.invalidate,
    onHour = supply.invalidate,
    onMonth = supply.invalidate,
    onFarmDeleted = supply.invalidate,
    onDeleteMap = supply.invalidate
})

-- Nachbauten fuer Erzeuger und besondere Angebote (test_e_*.lua): Stall, Bienen, Fabrik, Palette, Ballen.
-- Beim Laden aendert sich nichts; die Waren legt T.addWares vor T.tradeWorld an.

---Waren hinten anhaengen, in dieser Reihenfolge
function T.addWares(list)
    for _, name in ipairs(list) do
        table.insert(T.fillTypes, {name = name, title = name})
    end
end

---laedt ABSupply.lua, solange sie noch nicht in modDesc.xml steht
function T.loadSupply()
    if Auftragsketten.supply == nil or Auftragsketten.supply.getProducers == nil then
        dofileFn("../scripts/ABSupply.lua")
    end
end

function T.index(name)
    for i, ft in ipairs(T.fillTypes) do
        if ft.name == name then return i end
    end
    error("Ware fehlt im Test: " .. name)
end

---{Name = Liter} -> Lager
function T.storage(levels)
    local t = {}
    for name, level in pairs(levels) do t[T.index(name)] = level end
    return {getFillLevels = function() return t end}
end

T.placed, T.vehicles, T.items = {}, {}, {}

function T.clearSupply()
    for _, list in ipairs({T.placed, T.vehicles, T.items}) do
        for i = #list, 1, -1 do list[i] = nil end
    end
    T.beeFarms = {}
    Auftragsketten.supply.invalidate()
end

---Spielwelt fuer die Erzeuger aufsetzen (nach T.tradeWorld)
function T.supplyWorld()
    T.beeFarms = {}
    g_currentMission.placeableSystem = {placeables = T.placed}
    g_currentMission.vehicleSystem = {vehicles = T.vehicles}
    g_currentMission.itemSystem = {itemsToSave = T.items}
    g_currentMission.beehiveSystem = {getFarmHasBeehive = function(_, farmId) return T.beeFarms[farmId] == true end}
end

function T.addPlaceable(farmId, specs)
    local p = {getOwnerFarmId = function() return farmId end}
    for k, v in pairs(specs) do p[k] = v end
    table.insert(T.placed, p)
    return p
end

---Stall: animals Tiere, milk und pallets = Warennamen, stored = {Name = Liter}
function T.addStable(farmId, animals, milk, pallets, stored)
    local function indices(names)
        local list = {}
        for _, name in ipairs(names or {}) do table.insert(list, T.index(name)) end
        return list
    end
    return T.addPlaceable(farmId, {
        spec_husbandry = {storage = T.storage(stored or {})},
        spec_husbandryMilk = milk ~= nil and {fillTypes = indices(milk), activeFillTypes = indices(animals > 0 and milk or {})} or nil,
        spec_husbandryPallets = pallets ~= nil and {fillTypes = indices(pallets), activeFillTypes = indices(animals > 0 and pallets or {})} or nil,
        getNumOfAnimals = function() return animals end
    })
end

---Fabrik: lines = {{output = Name, amount = Liter je Lauf, cycles = Laeufe je Monat, active = bool}}
function T.addFactory(farmId, lines, stored, file)
    local productions, active = {}, {}
    for _, l in ipairs(lines) do
        local line = {cyclesPerMonth = l.cycles or 100, outputs = {{type = T.index(l.output), amount = l.amount or 1}}, serverRulesDisabled = l.disabled}
        table.insert(productions, line)
        if l.active ~= false then table.insert(active, line) end
    end
    return T.addPlaceable(farmId, {
        configFileName = file or "placeables/production/factory.xml",
        spec_productionPoint = {productionPoint = {productions = productions, activeProductions = active, storage = T.storage(stored or {})}}
    })
end

function T.addSilo(farmId, levels)
    return T.addPlaceable(farmId, {spec_silo = {storages = {T.storage(levels)}}})
end

---Palette oder Anhaenger eines Hofs
function T.addPallet(farmId, name, liters)
    local v = {spec_fillUnit = {fillUnits = {{}}}}
    function v:getOwnerFarmId() return farmId end
    function v:getFillUnitFillType() return T.index(name) end
    function v:getFillUnitFillLevel() return liters end
    table.insert(T.vehicles, v)
    return v
end

function T.addBale(farmId, name, liters)
    local bale = {fillType = T.index(name), fillLevel = liters, getOwnerFarmId = function() return farmId end}
    table.insert(T.items, {item = bale})
    return bale
end

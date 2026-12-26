-- Regel des Betreibers: ohne Knopfdruck oder Verkauf eines Spielers bucht kein Baustein Geld und kein Fahrzeug entsteht.
-- Zwei Hoefe mit vollen Staellen, Teich, Bienen, Lager und Feldern, 24 Monate, niemand drueckt oder verkauft etwas.
local AK, sim = Auftragsketten, T.sim
local check, finish = T.suite()
math.randomseed(20261226)
local world = dofileFn("ganz_welt.lua")
AK.DEFAULTS.vehicleReward = true       -- auch Fahrzeuge duerfen nicht von selbst kommen
MoneyType.OTHER = "other"

g_currentMission.animalSystem = {getTypeByIndex = function(_, name) return {name = name} end}
local function animals(farmId, kind, count)
    return T.addPlaceable(farmId, {uniqueId = kind .. farmId, spec_husbandryAnimals = {}, spec_husbandryStraw = {inputFillType = 2},
        getNumOfAnimals = function() return count end, getAnimalTypeIndex = function() return kind end,
        getTotalFood = function() return 1000 end, getFoodCapacity = function() return 1000 end,
        getHusbandryCapacity = function() return 1000 end, getHusbandryFillLevel = function() return 1000 end})
end
for _, farmId in ipairs(world.farms) do
    animals(farmId, "COW", 30)
    animals(farmId, "SHEEP", 30)
    animals(farmId, "PIG", 30)
    T.addPlaceable(farmId, {uniqueId = "bee" .. farmId, spec_beehive = {}})
    T.addSilo(farmId, {BREAD = 5000, HONEY = 5000, FLOUR = 5000})
end

local vehicles = #T.vehicles
T.money = {}
local seen = 0
for month = 1, 24 do
    sim.hour(3)
    if month % 5 == 0 then sim.restart() end
    sim.month()
    for _, c in pairs(AK.book.contracts) do if c.state == "offer" then seen = seen + 1 end end
end
sim.run(5000)

check(seen > 0, "es gab Angebote, die haetten zahlen koennen")
for _, farmId in ipairs(world.farms) do
    check(sim.money(farmId) == 0, "Hof " .. farmId .. ": Konto auf den Euro gleich, Abweichung " .. sim.money(farmId))
end
check(#T.money == 0, "keine einzige Buchung: " .. #T.money)
check(#T.vehicles == vehicles and #AK.pendingVehicles == 0, "kein Fahrzeug entsteht: " .. #T.vehicles - vehicles)
for _, line in ipairs(T.log) do
    check(not string.find(line, "Fehler", 1, true) and not string.find(line, "attempt to", 1, true), "Log: " .. line)
end
return finish()

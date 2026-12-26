-- Spielwelt fuer die Tests von Geschichten, Gelegenheiten, Herden und Dorffest (test_e_*.lua).
-- Die Schnittstellen der anderen Bausteine (Erzeuger, Liefer-Angebote, Feldauftraege, Anbauzusage, Fund) sind hier Attrappen.
local AK = Auftragsketten
local T = T

local names = {"WHEAT", "BARLEY", "OAT", "SORGHUM", "MAIZE", "POTATO", "FLOUR", "BREAD", "WHOLEWHEATBREAD", "NOODLESOUP", "CAKE",
    "CANOLA_OIL", "SUNFLOWER_OIL", "POTATOCHIPS", "CARROT", "SOUPCANSMIXED", "HM_FARMBASKET", "LETTUCE", "TOMATO", "SALAD_2",
    "GRAPE", "GRAPEJUICE", "HM_WINE", "MILK", "GOATMILK", "CHEESE", "BUTTER", "HM_CELLARCHEESE", "WOOL", "FABRIC", "HM_WOOLBLANKET",
    "EGG", "HONEY", "HM_HONEYCAKE", "PIGFOOD", "DRYGRASS_WINDROW", "STRAW", "FISH", "HM_SMOKEDFISH", "WOOD", "WOODCHIPS", "BOARDS",
    "CHARPENTE", "STONE", "CEMENT", "ROOFPLATES", "MANURE", "HM_FARMBEER", "HM_MALT", "COMPOST", "FIREWOOD"}
T.fillTypes = {}
for i, name in ipairs(names) do
    T.fillTypes[i] = {name = name, title = "Ware " .. name}
end

local W = {}

T.tradeWorld()
T.fakeBook()

-- nur die Bausteine dieses Pakets laufen
local keep = {geschichten = true, gelegenheiten = true, stall = true, dorffest = true, Netz = true}
for i = #AK.modules, 1, -1 do
    if not keep[AK.modules[i].name] then
        table.remove(AK.modules, i)
    end
end
AK.kindHandlers.delivery, AK.kindHandlers.lot = nil, nil

---------------------------------------------------------------------------------------------------
-- Attrappen
---------------------------------------------------------------------------------------------------

W.stock, W.make = {}, {}
AK.supply = {
    onHand = function(farmId, name) return W.stock[farmId] ~= nil and W.stock[farmId][name] or 0 end,
    canMake = function(farmId, name) return W.make[farmId] ~= nil and W.make[farmId][name] == true end,
    getProducers = function() return {} end
}

---Hof hat die Ware im Lager (Liter) oder kann sie machen (nil)
function W.has(farmId, ...)
    W.stock[farmId] = W.stock[farmId] or {}
    for _, name in ipairs({...}) do
        W.stock[farmId][name] = 20000
    end
end

AK.delivery = {}
function AK.delivery.makeOffer(spec)
    local index = g_fillTypeManager:getFillTypeIndexByName(spec.fillType)
    if index == nil then
        return nil
    end
    local station = AK.trade.getStation(spec.stationId)
    return {kind = "delivery", state = "offer", shared = false, forFarmId = 0, farmId = 0, customer = "", customerName = spec.customerName,
        steps = {}, parties = {}, bonus = 0, bonusPercent = 0, bonusPaid = false, group = spec.group, chapter = spec.chapter,
        revier = spec.revier, occasion = spec.occasion, bonusFix = spec.bonusFix, ownShop = spec.ownShop, months = spec.months,
        offerUntil = AK.cal.monthNo() + 1,
        delivery = {fillType = spec.fillType, liters = spec.liters, stationId = spec.stationId, x = station ~= nil and station.x or 0, z = 0,
            price = 0.5, premium = spec.bonusFix, delivered = 0, dueMonth = AK.cal.monthNo() + spec.months}}
end

function AK.delivery.addOffer(farmId, c)
    c.forFarmId = farmId
    AK.addContract(c)
    return c
end

AK.getActions = function(c, farmId)
    if c.state == "offer" then
        return {{id = "accept", arg = 0}}
    end
    return {{id = "cancel", arg = 0}}
end
AK.calcSums = function(c)
    local pay, lease = 0, 0
    for _, st in ipairs(c.steps) do
        pay, lease = pay + st.pay, lease + (st.leaseCost or 0)
    end
    local bonus = c.delivery ~= nil and c.delivery.premium or c.bonus
    return {total = pay + bonus, bonus = bonus, fixed = pay, lease = lease, bonusPercent = 0, optional = 0, paid = 0, open = pay + bonus}
end
AK.bookActions.accept = function(farmId, c, arg, playerName)
    c.state, c.farmId, c.acceptedMonth, c.acceptedBy = "active", farmId, AK.cal.monthNo(), playerName
    AK.notifyFarm(farmId, "akb_farm_accepted", playerName)
    return true
end

W.groupDone = {}
function AK.groupDone(farmId, group)
    W.groupDone[#W.groupDone + 1] = group
    return true, 0
end

W.funds = {}
AK.fund = {
    onGroupDone = function(farmId, group, sum) table.insert(W.funds, {farmId = farmId, group = group, sum = sum}) end,
    onStage = function(farmId, value) table.insert(W.funds, {farmId = farmId, stage = value}) end
}

W.fields = {}       -- Aufrufe von makeMulti
AK.getCandidateFields = function()
    local list = {}
    for _, id in ipairs({21, 22, 23}) do
        list[#list + 1] = {getId = function() return id end}
    end
    return list
end
AK.field = {}
function AK.field.makeMulti(spec)
    table.insert(W.fields, spec)
    local c = {kind = "multi", state = "offer", shared = false, forFarmId = spec.farmId, farmId = 0, customer = "",
        customerName = spec.customerName, fruit = "", areaHa = 2, tier = "large", payFactor = 1, bonus = 0, bonusPercent = 0,
        bonusPaid = false, parties = {}, offerUntil = spec.offerUntil,
        steps = {{type = "plowMission", fieldId = spec.fields[1], pay = 3000, leaseCost = 500, state = "pending", group = 1,
            optional = false, readyMonth = 0, dueMonth = 0, leaseGroup = 0, leaseCount = 0, note = ""}}}
    AK.addContract(c)
    return c
end

W.growing = {}
AK.lots.makeGrowing = function(farmId, fieldId, fruit, quality)
    table.insert(W.growing, {farmId = farmId, fieldId = fieldId, fruit = fruit, quality = quality})
    local c = {kind = "lot", state = "offer", shared = false, forFarmId = farmId, farmId = 0, customer = "", customerName = "Hof",
        steps = {}, parties = {}, bonus = 0, bonusPercent = 0, bonusPaid = false, offerUntil = AK.cal.monthNo() + 1,
        quality = 10, lot = {fillType = fruit, liters = 8000, price = 0.5, delivered = 0, dueMonth = AK.cal.monthNo() + 12, sowFrom = 0, sowTo = 0,
            harvest = 0, topUp = 0, draw = 0}}
    AK.addContract(c)
    return c
end

W.vehicles = {}
AK.giveVehicle = function(farmId, vehicle) table.insert(W.vehicles, {farmId = farmId, vehicle = vehicle}) end
AK.getVehiclePool = function()
    local pool = {}
    for i = 1, 6 do
        pool[i] = {item = {xmlFilename = "geraet" .. i .. ".xml", name = "Geraet " .. i}, price = 12000 + i * 3000, cats = {}}
    end
    return pool
end
AK.getVehicleName = function(item) return item.name end

---------------------------------------------------------------------------------------------------
-- Welt
---------------------------------------------------------------------------------------------------

local prices = {}
for _, name in ipairs(names) do
    prices[name] = 0.5
end
W.mill = T.addStation("ps1", "Handel", prices)
W.shop = T.addStation("shop1", "Hofladen", prices)
W.shop.owningPlaceable.owner = 1

---alle Vertraege eines Hofs mit dieser Gruppenart, nach Nummer
function W.list(farmId, kind, state)
    local out = {}
    for _, id in ipairs(AK.book.order) do
        local c = AK.getContract(id)
        local g = AK.hm.parseGroup(c.group)
        if g ~= nil and g.farmId == farmId and (kind == nil or g.kind == kind) and (state == nil or c.state == state) then
            out[#out + 1] = c
        end
    end
    return out
end

---eine Gruppe erfuellen (done) oder verfallen lassen
function W.finish(contracts, state)
    for _, c in ipairs(contracts) do
        if c.delivery ~= nil then
            c.delivery.delivered = c.delivery.liters
        elseif c.lot ~= nil then
            c.lot.delivered = c.lot.liters
        end
        AK.closeContract(c, state or "done", "")
    end
end

---alles leeren: Buch, Lager und die Staende der Module
function W.reset()
    AK.book.contracts, AK.book.order, AK.book.sold, AK.book.history = {}, {}, {}, {}
    AK.hm.resetStores()
    T.paid, T.farmNews = {}, {}
    W.stock, W.make, W.funds, W.fields, W.growing, W.vehicles = {}, {}, {}, {}, {}, {}
end

T.startWorld()
W.reset()
return W

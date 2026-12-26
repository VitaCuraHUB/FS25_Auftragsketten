-- Gelegenheiten: Sperre nach dem Einbau, hoechstens eine, Abstand, Revierwechsel, 12 Monate je Vorlage, Haendlerwochen
local AK = Auftragsketten
local check, finish = T.suite()
local W = dofileFn("hm_welt.lua")
MoneyType.SHOP_VEHICLE_BUY, MoneyType.OTHER = MoneyType.SHOP_VEHICLE_BUY or "shopBuy", MoneyType.OTHER or "other"
local H = AK.hm
---gekauft, wie ihn das Spiel nach dem Laden meldet
local function buy(price, farmId, vehicle, extra)
    local data = {price = price, ownerFarmId = farmId}
    for k, v in pairs(extra or {}) do data[k] = v end
    BuyVehicleData.onBought(data, {vehicle or {typeName = "tractor"}}, VehicleLoadingState.OK)
end
for _, name in ipairs({"bookStory", "bookStall", "bookProject"}) do AK.settings[name] = false end
W.has(1, "WHEAT", "BARLEY", "FLOUR", "BREAD", "CHEESE", "BUTTER", "EGG", "HONEY", "WOOL", "WOOD", "STONE", "COMPOST", "FIREWOOD",
    "FISH", "CANOLA_OIL", "MILK", "MAIZE", "POTATO")

local function group()
    local found = nil
    for _, c in ipairs(W.list(1, "ev")) do
        found = found or H.parseGroup(c.group)
    end
    return found
end
local function dealerOpen()
    return #AK.special.collect(1, {events = true}) > 0
end
local function open()
    return group() ~= nil or dealerOpen()
end

H.resetStores()
T.hour()
check(not open(), "nach dem Einbau ein Monat Ruhe")
local months, starts, seen, used = 0, {}, {}, {}
local lastEnd, big = nil, {}
for month = 1, 48 do
    T.month()
    local g = group()
    local name = g ~= nil and g.id or dealerOpen() and "dealer" or nil
    local fields = #W.list(1, "ev")
    check(fields <= 3, "eine Gelegenheit, hoechstens drei Teile")
    if name ~= nil then
        if #starts == 0 or starts[#starts].month ~= month then
            table.insert(starts, {month = month, name = name})
        end
        if used[name] ~= nil then
            check(month - used[name] >= 12, "gleiche Vorlage erst nach zwoelf Monaten: " .. name)
        end
        used[name] = month
        if name == "big" then
            table.insert(big, month)
            local sum = 0
            for _, c in ipairs(W.list(1, "ev")) do sum = sum + c.delivery.premium end
            check(sum >= 30000 and sum <= 45000, "Sonderkunde 30 bis 45 Tausend: " .. sum)
        end
        -- erfuellen: danach beginnt die Ruhe
        for _, c in ipairs(W.list(1, "ev")) do
            c.state, c.farmId = "active", 1
        end
        W.finish(W.list(1, "ev"))
        AK.special.run(1, "s:events:dealer", "join")
        buy(100000, 1)
    end
end
check(#starts >= 8, "es passiert regelmaessig etwas: " .. #starts)
for i = 2, #starts do
    local gap = starts[i].month - starts[i - 1].month
    check(gap >= 2 and gap <= 6, "Abstand zwischen zwei Monaten Ruhe und dem fuenften Monat: " .. gap)
end
for i = 2, #big do check(big[i] - big[i - 1] >= 3, "Sonderkunde hoechstens alle drei Monate") end

-- die erste ist klein und sicher
H.resetStores()
W.reset()
W.has(1, "FLOUR", "HONEY", "EGG", "CHEESE", "CANOLA_OIL", "COMPOST", "FIREWOOD")
T.hour()
T.month()
local first = group()
check(first ~= nil and ({baker = true, inn = true, wedding = true, beekeeper = true, garden = true, cold = true, fish = true})[first.id] == true,
    "erst eine kleine: " .. tostring(first and first.id))
check(#T.takeNews(1, "ak_hm_farm_event") == 1, "Heute hat sich jemand gemeldet")
check(W.list(1, "ev")[1].occasion == first.id and W.list(1, "ev")[1].offerUntil == AK.cal.monthNo() + 1, "gilt bis Ende des Folgemonats")

-- verfallen kostet nichts und startet die Ruhe
for _, c in ipairs(W.list(1, "ev")) do AK.dropOffer(c) end
T.month()
check(group() == nil and T.sumPaid(1) == 0, "nach dem Verfallen: Ruhe, kein Geld weg")

-- Haendlerwochen: 15 %, hoechstens 20.000, einmal, nicht als Einkommen
H.resetStores()
W.reset()
T.money = {}
local spent = {}
local add = g_currentMission.addMoney
g_currentMission.addMoney = function(self, amount, farmId, moneyType) table.insert(spent, {amount = amount, type = moneyType}) end
local events = H.stores
local store
for _, s in ipairs(H.stores) do if s.name == "events" then store = s end end
store.set(1, "dealer", AK.cal.monthNo() + 1)
store.set(1, "since", AK.cal.monthNo())
check(dealerOpen(), "Haendlerwochen stehen im Buch")
buy(50000, 1)
check(#spent == 0, "ohne Mitmachen kein Geld")
local ok = AK.special.run(1, "s:events:dealer", "join")
check(ok, "mitgemacht")
-- kein Maschinenkauf: Palette, BigBag, Sammelartikel, Kleinteil, Werkstatt, gemietet, Buchung allein
buy(20000, 1, {isPallet = true})
buy(20000, 1, {spec_bigBag = {}})
buy(20000, 1, {typeName = "FS25_Mod.multipleItemPurchase"})
buy(20000, 1, {typeName = "bigBag"})
buy(4999, 1)
buy(20000, 1, nil, {leaseVehicle = true})
buy(20000, 1, nil, {isFreeOfCharge = true})
BuyVehicleData.onBought({price = 20000, ownerFarmId = 1}, {{typeName = "tractor"}}, VehicleLoadingState.ERROR)
g_currentMission:addMoney(-130000, 1, MoneyType.SHOP_VEHICLE_BUY)
table.remove(spent)
check(#spent == 0, "kein Rueckgeld ohne echten Maschinenkauf: " .. #spent)
buy(200000, 1)
buy(200000, 1)
check(#spent == 1 and spent[1].amount == 20000 and spent[1].type == MoneyType.OTHER, "einmal 20.000 als sonstiges Geld")
g_currentMission.addMoney = add

-- abschalten: offene Gelegenheiten verschwinden
H.resetStores()
W.reset()
W.has(1, "FLOUR", "HONEY", "CHEESE", "EGG")
T.hour()
T.month()
check(group() ~= nil, "eine ist offen")
AK.settings.bookEvents = false
T.hour()
check(group() == nil and not dealerOpen(), "aus: nichts mehr")

return finish()

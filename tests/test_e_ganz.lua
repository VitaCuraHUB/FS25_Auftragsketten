-- Das ganze Zusammenspiel ohne Attrappen: zwei Hoefe, 24 Monate, echte Erzeuger, Liefervertraege, Geschichten, Gelegenheiten,
-- Dorffest, Staelle und Fund. Angebote annehmen, arbeiten und liefern, jeden vierten Monat speichern und neu laden.
-- Am Ende stimmt das Konto auf den Euro mit den Buchungen des Auftragsbuchs, kein Vertrag kommt doppelt.
local AK, sim = Auftragsketten, T.sim
local check, finish = T.suite()
math.randomseed(20261226)
local world = dofileFn("ganz_welt.lua")
local FARMS, markets = world.farms, world.markets

---------------------------------------------------------------------------------------------------
-- Buchfuehrung des Tests
---------------------------------------------------------------------------------------------------
local paidByBook, closed, closedTwice, luaErrors = 0, {}, 0, {}
local prizes = 0
local pay = AK.pay
AK.pay = function(farmId, amount)
    local ok = pay(farmId, amount)
    if ok then paidByBook = paidByBook + amount end
    return ok
end
local function money(c, state)
    local sum = c.lot ~= nil and c.lot.topUp or 0
    for _, st in ipairs(c.steps) do sum = sum + AK.getBooked(c, st) end
    if c.lot == nil and c.toll == nil then
        local held = (state == "offer" or state == "active" or state == "done" and c.vehicle ~= nil) and 0 or c.heldMoney or 0    -- offen: noch nicht gezahlt
        sum = sum + (c.bonus or 0) + held
    end
    return sum
end
local closedMoney = 0
AK.registerModule("pruefer", {onContractClosed = function(c, state)
    if closed[c.id] then closedTwice = closedTwice + 1 end
    closed[c.id] = true
    closedMoney = closedMoney + money(c, state)
    if c.lot ~= nil and state == "done" and (c.groupBonus or 0) > 0 and string.sub(c.group or "", 1, 6) == "story:" then
        prizes = prizes + c.groupBonus
    end
end})
local notify = AK.notifyFarm
AK.notifyFarm = function(farmId, key, a, b, ...)
    if key == "ak_hm_farm_stage" or key == "ak_hm_farm_show" or key == "ak_hm_farm_autumn" then
        prizes = prizes + tonumber(string.sub(b, 2))
    end
    return notify(farmId, key, a, b, ...)
end

---------------------------------------------------------------------------------------------------
-- Spieler
---------------------------------------------------------------------------------------------------
local sales, cashed, months = 0, 0, {}
local maxSpecial, bigOrderMonths, withWare = 0, 0, 0
local accepted = {bundle = 0, contract = 0, provider = 0}

local function sell(c, farmId, liters)
    local d = c.delivery or c.lot
    local station = c.delivery ~= nil and AK.trade.getStation(d.stationId) or nil
    station = station ~= nil and station.station or markets[1]
    local index = g_fillTypeManager:getFillTypeIndexByName(d.fillType)
    local before = sim.money(farmId)
    station:sellFillType(farmId, liters, index)
    sales = sales + sim.money(farmId) - before
end

local function specialList(farmId)
    local list, inside = {}, false
    for _, e in ipairs(AK.getBookEntries("offers", farmId)) do
        if e.header then
            inside = e.key == "h_special"
        elseif inside then
            list[#list + 1] = e
        end
    end
    return list
end

local function visit(farmId, month)
    g_currentMission.farmId = farmId
    local special = specialList(farmId)
    local shown, hasOrder = 0, false
    for _, e in ipairs(special) do
        if e.key ~= "s:ui:fold" then shown = shown + 1 end
        hasOrder = hasOrder or string.sub(e.key, 1, 8) == "b:order:"
    end
    maxSpecial = math.max(maxSpecial, shown)
    for _, e in ipairs(special) do
        if string.sub(e.key, 1, 2) == "b:" then
            if month % 3 ~= 0 and AK.special.run(farmId, e.key, "accept", 100 + farmId, "Anna") then accepted.bundle = accepted.bundle + 1 end
        elseif string.sub(e.key, 1, 2) == "s:" and e.key ~= "s:ui:fold" then
            for _, p in ipairs(AK.special.getEntries(farmId)) do
                if p.key == e.key then
                    local ids = AK.special.buttonIds(p)
                    local id = ids[1 + (month + farmId) % math.max(1, #ids)]
                    if id == "cashOut" or id == "claim" and month % 2 == 0 then id = "cashOut" end
                    if id == "cashOut" then
                        local fund = AK.fund.farm(farmId).fund
                        local value = fund ~= nil and fund.cash or 0
                        if AK.special.run(farmId, e.key, id, 100 + farmId, "Anna") then
                            cashed = cashed + value
                            accepted.provider = accepted.provider + 1
                        end
                    elseif id ~= nil and string.sub(id, 1, 5) ~= "name:" and AK.special.run(farmId, e.key, id, 100 + farmId, "Anna") then
                        accepted.provider = accepted.provider + 1
                    end
                end
            end
        end
    end
    return hasOrder
end

local function work(farmId)
    for _, id in ipairs({unpack(AK.book.order)}) do
        local c = AK.getContract(id)
        if c ~= nil and c.state == "offer" and c.lot == nil and c.toll == nil and (c.group or "") == "" and not c.shared
            and (c.forFarmId == 0 or c.forFarmId == farmId) and math.random() < 0.4 then
            if AK.runBookAction(farmId, "accept", "c" .. id, "Anna", 0) then accepted.contract = accepted.contract + 1 end
        end
    end
    for _, id in ipairs({unpack(AK.book.order)}) do
        local c = AK.getContract(id)
        if c ~= nil and c.state == "active" and c.farmId == farmId then
            local d = c.delivery or c.lot
            if d ~= nil then
                if AK.cal.monthNo() >= (c.notBefore or 0) and math.random() < 0.85 then
                    sell(c, farmId, d.liters - d.delivered)
                    sim.run(1500)
                end
            else
                for i = 1, #c.steps do
                    local st = AK.getContract(id) ~= nil and c.steps[i] or nil
                    if st ~= nil and st.state == "ready" then sim.act(farmId, "start", c, i); sim.run(6000) end
                    if st ~= nil and st.state == "running" and st.mission ~= nil then
                        sim.work(c, i)
                        sim.act(farmId, "settle", c, i)
                        sim.run(2000)
                    end
                end
            end
        end
    end
end

---------------------------------------------------------------------------------------------------
-- 24 Monate
---------------------------------------------------------------------------------------------------
local seenOrder = {}
for month = 1, 24 do
    local ordered = {}
    for part = 0, 1 do
        sim.hour(part == 0 and 2 or 4)
        for _, farmId in ipairs(FARMS) do
            ordered[farmId] = visit(farmId, month + part) or ordered[farmId]
            work(farmId)
        end
    end
    for _, farmId in ipairs(FARMS) do
        seenOrder[farmId] = (seenOrder[farmId] or 0) + (ordered[farmId] and 1 or 0)
    end
    if month % 4 == 0 then
        local before = {}
        for id in pairs(AK.book.contracts) do before[#before + 1] = id end
        sim.restart()
        local after = 0
        for _ in pairs(AK.book.contracts) do after = after + 1 end
        check(after >= #before, "Monat " .. month .. ": nach dem Laden sind alle Vertraege da: " .. after .. " / " .. #before)
    end
    local ids, unique = {}, true
    for _, id in ipairs(AK.book.order) do
        unique = unique and not ids[id] and AK.book.contracts[id] ~= nil
        ids[id] = true
    end
    check(unique, "Monat " .. month .. ": keine doppelte Nummer")
    sim.month()
end
sim.run(5000)

---------------------------------------------------------------------------------------------------
-- Abrechnung
---------------------------------------------------------------------------------------------------
for _, c in pairs(AK.book.contracts) do closedMoney = closedMoney + money(c, c.state) end
local byType, total = {}, 0
for _, m in ipairs(T.money) do
    byType[m.type] = (byType[m.type] or 0) + m.amount
    total = total + m.amount
end
local missions = byType[MoneyType.MISSIONS] or 0
local other = byType[MoneyType.OTHER] or 0
local n = 0
for _ in pairs(closed) do n = n + 1 end
realPrintFn(string.format("  %d Vertraege zu Ende, angenommen: %d Gruppen, %d Vertraege, %d Knoepfe; Verkaeufe %d, Buch %d, Preise %d, Abloese %d",
    n, accepted.bundle, accepted.contract, accepted.provider, sales, missions, prizes, cashed))
check(n >= 40 and accepted.bundle >= 10 and accepted.contract >= 20 and accepted.provider >= 3 and cashed > 0, "es wurde wirklich gespielt, auch der Fund")
check(math.abs(total - (sales + missions + other)) < 0.01, "Konto = Verkaeufe + Auftragsgeld + Sonstiges: " .. total)
check(math.abs(other - cashed) < 0.01, "Sonstiges ist genau die Abloese: " .. other .. " / " .. cashed)
check(math.abs(missions - (closedMoney + prizes)) < 0.01, "Auftragsgeld = Vertraege + Preise: " .. missions .. " / " .. (closedMoney + prizes))
check(closedTwice == 0, "kein Vertrag zweimal geschlossen")
local funds = 0
for _, farmId in ipairs(FARMS) do funds = funds + AK.fund.farm(farmId).draws end
realPrintFn("  Fund-Ziehungen: " .. funds)
check(maxSpecial <= AK.SPECIAL_MAX + 1, "hoechstens SPECIAL_MAX plus eins unter Besonderes: " .. maxSpecial)
check(seenOrder[1] == 24 and seenOrder[2] == 24, "grosse Hofbestellung in jedem Monat: "
    .. tostring(seenOrder[1]) .. " / " .. tostring(seenOrder[2]))
for _, line in ipairs(T.log) do
    if string.find(line, "Fehler", 1, true) or string.find(line, "FEHLER", 1, true) or string.find(line, "attempt to", 1, true) then
        luaErrors[#luaErrors + 1] = line
    end
end
check(#luaErrors == 0, "keine Lua-Fehler: " .. tostring(luaErrors[1]))
return finish()

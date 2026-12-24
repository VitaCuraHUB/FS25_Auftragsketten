-- Drei Hoefe, drei Jahre, alles zufaellig: Es wird genau das gezahlt, was in den Vertraegen steht, und nichts laeuft aus dem Ruder
local AK = Auftragsketten
local check, finish = T.suite()
T.tradeWorld()
T.fakeBook()
math.randomseed(20261224)
for i = 1, 6 do T.addStation("ps" .. i, "Stelle " .. i, {WHEAT = 0.3 + i / 100, FLOUR = 0.6 + i / 100, BREAD = 1.1 + i / 100}) end
AK.buildMultiOffer = function(tier)
    local steps = {}
    for i = 1, math.random(3, 4) do steps[i] = {type = "harvestMission", fieldId = i, state = "ready", pay = math.random(800, 4000) * 10} end
    return {kind = "multi", state = "offer", customer = "npc:FARMER", customerName = "Bauer Otto", tier = tier, bonusPercent = 35, offerUntil = AK.cal.monthNo() + 1,
        steps = steps}
end
T.startWorld()
for i = 1, 4 do g_fieldManager.fields[i] = Field.new(i, 0, 0, i, true) end
T.setOnline({1, 2, 3})

local salesPrice, closed, bad = 0, {}, {}
local function report(msg) bad[msg] = (bad[msg] or 0) + 1 end
AK.registerModule("pruefer", {onContractClosed = function(c, state)
    if closed[c.id] then report("Vertrag zweimal geschlossen") end
    closed[c.id] = c
end})

---oft faehrt ein Hof dorthin, wo er einen Vertrag hat, sonst irgendwohin
local function chooseSale(farmId)
    for _, c in pairs(AK.book.contracts) do
        if c.kind == "delivery" and c.state == "active" and (c.farmId == farmId or AK.trade.getParty(c, farmId) ~= nil) and math.random() < 0.4 then
            return AK.trade.getStation(c.delivery.stationId).station, g_fillTypeManager:getFillTypeIndexByName(c.delivery.fillType)
        end
    end
    return T.stations[math.random(#T.stations)], ({1, 5, 6})[math.random(3)]
end

for _ = 1, 36 do
    for _ = 1, 24 do
        for farmId = 1, 3 do
            if math.random() < 0.6 then
                local station, ware = chooseSale(farmId)
                for _ = 1, 20 do salesPrice = salesPrice + station:sellFillType(farmId, math.random() * 300, ware) end
            end
            for _, id in ipairs({unpack(AK.book.order)}) do
                local c = AK.getContract(id)
                local actions = AK.getActions(c, farmId)
                local a = actions[math.random(math.max(1, #actions))]
                if a ~= nil and (a.id ~= "cancel" or math.random() < 0.002) and math.random() < 0.3 then
                    AK.runBookAction(farmId, a.id, "c" .. id, "Spieler" .. farmId, a.arg)
                end
            end
        end
        -- Feldarbeit im Kleinen: Felder werden fertig oder verpasst
        for _, id in ipairs({unpack(AK.book.order)}) do
            local c = AK.getContract(id)
            if c.kind == "multi" then
                local open = 0
                for _, step in ipairs(c.steps) do
                    if step.state == "queued" and math.random() < 0.05 then step.state = math.random() < 0.85 and "paid" or "missed" end
                    if step.state ~= "paid" and step.state ~= "missed" then open = open + 1 end
                end
                if open == 0 then AK.closeContract(c, "done", "") end
            end
        end
        T.hour()
        for _, c in pairs(AK.book.contracts) do
            if c.kind == "delivery" then
                local sum = 0
                for _, p in ipairs(c.parties) do sum = sum + p.amount end
                if c.delivery.delivered > c.delivery.liters then report("mehr gezaehlt als vereinbart") end
                if sum > c.delivery.delivered + 0.001 then report("Hoefe haben mehr geliefert als gezaehlt") end
            end
        end
    end
    -- jede Ware an jeder Stelle hoechstens in einem Vertrag je Hof
    local seen = {}
    for _, c in pairs(AK.book.contracts) do
        if c.kind == "delivery" then
            for farmId = 1, 3 do
                if c.shared or c.forFarmId == farmId then
                    local k = farmId .. c.delivery.stationId .. c.delivery.fillType
                    if seen[k] then report("ein Verkauf wuerde doppelt zaehlen") end
                    seen[k] = true
                end
            end
        end
    end
    T.month()
end

local expected, count, states = 0, 0, {}
for _, c in pairs(closed) do
    states[c.kind .. " " .. c.state] = (states[c.kind .. " " .. c.state] or 0) + 1
    count = count + 1
    expected = expected + c.bonus
    if c.shared then
        local sum = 0
        for _, p in ipairs(c.parties) do sum = sum + p.share end
        if math.abs(sum - c.bonus) > 0.001 then report("Anteile passen nicht zum Bonus") end
    end
end
local paid, money = 0, 0
for _, p in ipairs(T.paid) do paid = paid + p.amount end
for _, m in ipairs(T.money) do money = money + m.amount end
check(paid == expected and paid > 0, "gezahlt = Summe aller Vertraege")
check(math.abs(money - salesPrice) < 1, "das Spiel hat jeden Verkauf genau einmal bezahlt")
for msg, n in pairs(bad) do check(false, msg .. " (" .. n .. "x)") end
for _, farm in pairs(AK.book.rep) do for _, points in pairs(farm) do check(points >= 0 and points == math.floor(points), "Ruf ist eine ganze Zahl ab 0") end end
check((states["delivery done"] or 0) > 10 and (states["delivery missed"] or 0) > 0 and (states["multi done"] or 0) > 5, "alles kam vor")
local names = {}
for name, n in pairs(states) do table.insert(names, name .. " " .. n) end
table.sort(names)
realPrintFn("  " .. count .. " Vertraege: " .. table.concat(names, ", ") .. "; Praemien und Boni " .. paid)

return finish()

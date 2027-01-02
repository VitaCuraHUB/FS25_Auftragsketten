-- Zufallsspiel: zwei Hoefe, zwoelf Monate, alle Arten. Das Geld stimmt auf den Euro, Knoepfe und Server sind sich einig,
-- Neustarts dazwischen aendern nichts (Gefahren 2 und 5, Bauplan 6.2)
local AK, sim = Auftragsketten, T.sim
local check, finish = T.suite()

sim.listen()
T.npcWork, T.fieldDelay = true, 3000

local WAYS = {accept = true, start = true, settle = true, cancel = true}

---Vergleich: jeder nicht graue Knopf geht, jeder graue wird mit genau diesem Grund abgelehnt, alles andere auch
local function compare(c, farmId)
    local known = {}
    for _, a in ipairs(AK.getActions(c, farmId)) do
        known[a.id .. a.arg] = true
        if a.off ~= nil then
            local ok, key = sim.act(farmId, a.id, c, a.arg)
            check(not ok and key == a.off, "grau heisst: der Server lehnt ab, " .. a.id .. " " .. tostring(key) .. " statt " .. a.off)
        end
    end
    local rev, money = c.rev, #T.money
    for id in pairs(WAYS) do
        for _, action in ipairs({id, id .. "Lease"}) do
            for arg = 0, #c.steps do
                if AK.bookActions[action] ~= nil and not known[action .. arg] then
                    local ok, key = sim.act(farmId, action, c, arg)
                    if ok or key == nil then check(false, "ohne Knopf geht nichts: " .. action .. arg) end
                end
            end
        end
    end
    check(c.rev == rev and #T.money == money, "abgelehnte Wuensche aendern nichts")
end

---ein zufaelliger Knopf, der gerade geht. Beide Hoefe arbeiten viel und kuendigen selten.
local function press(farmId)
    local list = {}
    for _, c in ipairs(sim.contracts()) do
        for _, a in ipairs(AK.getActions(c, farmId)) do
            if a.off == nil and WAYS[string.gsub(a.id, "Lease", "")] and (a.id ~= "cancel" or math.random() < 0.01) then table.insert(list, {c, a}) end
        end
    end
    if #list == 0 then return end
    local c, a = unpack(list[math.random(1, #list)])
    local ok, key = sim.act(farmId, a.id, c, a.arg)
    check(ok, "Knopf geht: " .. a.id .. " " .. tostring(key))
end

-- manchmal fehlt dem Kunden Ware oder das Spiel erstattet Saatgut
local function finishSome()
    for _, m in ipairs({unpack(g_missionManager.missions)}) do
        if m.status == MissionStatus.RUNNING and math.random() < 0.2 then
            m.missing, m.reimbursement = math.random(0, 3000), math.random(0, 1) * 250
        end
        if m.status == MissionStatus.RUNNING and math.random() < 0.5 then m:finish(MissionFinishState.SUCCESS) end
    end
end

local extras = 0
---Geld, das ein Vertrag diesem Hof nach dem Buch gebracht haben muss
local function getEarned(c)
    local sum = 0
    for _, st in ipairs(c.steps) do
        if st.state == "paid" then sum = sum + st.pay end
        if st.useLease and (st.state == "paid" or st.state == "missed" or st.state == "failed") then sum = sum - st.leaseCost end
        sum = sum + st.extra
        extras = extras + (st.extra ~= 0 and 1 or 0)
    end
    return sum + c.bonus
end

local compared, closedStates, given = 0, {}, 0      -- ueber alle Laeufe
for seed = 1, 3 do
    math.randomseed(seed)
    sim.begin(seed * 4 - 2, {offerEvening = 2, offerPrep = 2, offerSeason = 2, offerBale = 1, offerMulti = 2}, function()
        for i = 1, 24 do
            local kind = i % 4
            sim.field({id = i, ha = 2 + i % 7, x = i * 150, ripe = kind == 0, cut = kind == 1, plowed = kind == 2, grass = kind == 3, stonesBelow = i % 3 == 0,
                weeds = i % 2 == 0, fruit = kind ~= 2 and 1 or nil})
        end
    end, {1, 2})
    AK.settings.randomReward, AK.settings.vehicleReward, AK.settings.vehicleShare = true, true, 0.2
    T.spawned = {}
    -- Verlauf ohne Grenze: jeder geschlossene Vertrag zaehlt
    local closed = {}
    for hour = 1, 12 * 24 do
        -- jede fuenfte Stunde wechselt das Wetter: Geraete klemmen, der Shop ist voll
        T.gearFails, T.spawnBlocked = math.random() < 0.05, math.random() < 0.05
        for farmId = 1, 2 do press(farmId) end
        finishSome()
        -- offene Lohn-Wahlen: mal Geld, mal Fahrzeug, mal laesst der Hof die Frist laufen
        for _, e in ipairs({unpack(AK.reward.list)}) do
            if math.random() < 0.1 then
                local ok, key = AK.special.run(e.farmId, "s:reward:" .. e.id, math.random() < 0.5 and "money" or "vehicle")
                check(ok, "Lohn-Wahl geht: " .. tostring(key))
            end
        end
        if hour % 12 == 0 then
            for _, c in ipairs(sim.contracts()) do compare(c, math.random(0, 2)); compared = compared + 1 end
        end
        if hour % 7 == 0 then sim.settle() end
        sim.hour()
        if hour == 100 or hour == 200 then
            -- Warteschlange leeren, dann eine Stunde fuer die Fristen
            T.gearFails = false
            for _ = 1, 5 do sim.settle() end
            sim.hour()
            local states = {}
            for _, c in ipairs(sim.contracts(nil, "active")) do states[c.id] = string.gsub(sim.states(c), "queued", "ready") end
            sim.restart()
            sim.only({offerEvening = 2, offerPrep = 2, offerSeason = 2, offerBale = 1, offerMulti = 2})
            AK.settings.randomReward, AK.settings.vehicleReward, AK.settings.vehicleShare = true, true, 0.2
            for id, before in pairs(states) do
                local c = AK.getContract(id)
                check(c ~= nil and sim.states(c) == before, "Neustart in Stunde " .. hour .. ": Zustaende bleiben, " .. before .. " / " .. (c ~= nil and sim.states(c) or "weg"))
            end
        end
        if hour == 12 * 24 then sim.settle() end
        for farmId = 1, 2 do
            for _, c in ipairs(AK.book.history[farmId] or {}) do closed[c.id] = c end
        end
    end
    local expected = {0, 0}
    for _, c in pairs(closed) do
        closedStates[c.state] = (closedStates[c.state] or 0) + 1
        -- nur wer das Fahrzeug genommen hat oder noch waehlt, bekam kein Geld
        local isVehicle = c.vehicle ~= nil and c.state == "done" and c.vehicle.choice ~= AK.CHOICE_MONEY
        given = given + (isVehicle and 1 or 0)
        expected[c.farmId] = expected[c.farmId] + getEarned(c) - (isVehicle and c.bonus + c.heldMoney or 0)
    end
    for _, c in ipairs(sim.contracts(nil, "active")) do expected[c.farmId] = expected[c.farmId] + getEarned(c) - c.heldMoney end
    for farmId = 1, 2 do
        check(expected[farmId] == sim.money(farmId), string.format("Lauf %d, Hof %d: Bilanz %d, gebucht %d", seed, farmId, expected[farmId], sim.money(farmId)))
        check(sim.money(farmId) > 100000, "Hof hat gearbeitet: " .. sim.money(farmId))
    end
    -- nichts haengt
    for _, m in ipairs(g_missionManager.missions) do
        local c, i = AK.getEntry(m)
        check(c ~= nil and c.steps[i].mission == m or m.farmId == nil, "jeder laufende Auftrag gehoert zu seinem Schritt")
    end
    for uid, entry in pairs(AK.stepByUid) do
        check(g_missionManager:getMissionByUniqueId(uid) ~= nil and AK.getContract(entry.c.id) == entry.c, "keine Leiche in stepByUid")
    end
end
check(compared > 200, "Knoepfe und Server verglichen: " .. compared)
check(extras > 20, "Abzuege und Erstattungen kamen vor: " .. extras)
check((closedStates.done or 0) > 20 and (closedStates.cancelled or 0) > 0, "Vertraege zu Ende gespielt: " .. (closedStates.done or 0))
realPrintFn(string.format("  verglichen %d, erfuellt %d, gekuendigt %d, verpasst %d, ohne Schuld %d, Fahrzeuge %d", compared, closedStates.done or 0,
    closedStates.cancelled or 0, closedStates.missed or 0, closedStates.ended or 0, given))

return finish()

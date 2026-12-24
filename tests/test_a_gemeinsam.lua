-- Grossauftrag fuer mehrere Hoefe: uebernehmen, abrechnen, verpassen, kuendigen, Hof geloescht (Paket A; Anteile rechnet Paket B)
local AK, sim = Auftragsketten, T.sim
local check, finish = T.suite()

-- Ohne ABShared.lua von Paket B: so wenig davon, wie Paket A braucht
if AK.getSharedBonus == nil then
    AK.trade = {getTitle = function(c) return "@akb_name_sharedMulti|" .. #c.steps end}
    local function isPaid(c, st) return st.state == "paid" and AK.isTakingPart(c, st.farmId) end
    function AK.getSharedBonus(c)
        local bonus, sum, complete = 0, 0, true
        for _, st in ipairs(c.steps) do
            sum = sum + st.pay
            if st.state == "missed" or st.state == "failed" or st.state == "skipped" or (st.state == "paid" and not isPaid(c, st)) then complete = false
            else bonus = bonus + AK.round100(st.pay * c.bonusPercent / 100) end
        end
        return complete and bonus + AK.round100(sum / 10) or bonus
    end
    function AK.splitBonus(c, pool)
        local list, rest = {}, pool
        for i = #c.parties, 1, -1 do
            local amount = 0
            for _, st in ipairs(c.steps) do if isPaid(c, st) and st.farmId == c.parties[i].farmId then amount = amount + AK.round100(st.pay * c.bonusPercent / 100) end end
            table.insert(list, {farmId = c.parties[i].farmId, amount = amount})
            rest = rest - amount
        end
        if #list > 0 then list[#list].amount = list[#list].amount + rest end
        return list
    end
    for id, useLease in pairs({take = false, takeLease = true}) do
        AK.registerAction(id, function(farmId, c, arg, playerName)
            local ok, key, args = AK.takeStep(c, arg, farmId, useLease, playerName)
            if ok and not AK.isTakingPart(c, farmId) then table.insert(c.parties, AK.fillFields({farmId = farmId, joinedBy = playerName}, "party")) end
            return ok, key, args
        end)
    end
end

sim.listen()
sim.planRates()
T.npcWork, T.fieldDelay = true, 3000

local function shared(online)
    sim.begin(6, {offerSharedMulti = 0, offerSharedDelivery = 0}, function()
        for i = 1, 3 do sim.field({id = i, ha = 5, ripe = true, fruit = 1}) end
    end, online or {1, 2})
    local c = AK.buildMultiOffer("medium", {type = "harvestMission", minFields = 3, maxFields = 4})
    check(c ~= nil and #c.steps == 3 and c.id == 0 and #sim.contracts() == 0, "Angebot gebaut, noch nicht im Buch")
    c.shared = true
    AK.addContract(c)
    return c
end

local function doField(farmId, c, i, action)
    local ok, key = sim.act(farmId, action or "take", c, i)
    check(ok, string.format("Hof %d, Feld %d: %s", farmId, i, tostring(key)))
    sim.run(3000)
    sim.work(c, i)
    check(sim.act(farmId, "settle", c, i), "abrechnen")
end

---------------------------------------------------------------------------------------------------
-- alle fertig: 3 x 5 ha, Hof 1 zwei Felder, Hof 2 eins
---------------------------------------------------------------------------------------------------
local c = shared()
check(sim.button(c, 1, "take", 1).off == nil and sim.button(c, 0, "take", 1).off == "akb_off_noFarm" and sim.button(c, 1, "accept") == nil, "jedes Feld einzeln zu uebernehmen")
check(AK.calcSums(c, 1).total == 46290 + 16200 + 4600, "Gesamtsumme mit Zuschlag")
doField(1, c, 1)
check(c.state == "active" and c.farmId == 0 and c.acceptedBy == "Anna" and c.steps[2].state == "ready", "laeuft mit dem ersten Feld: " .. sim.states(c))
check(sim.button(c, 2, "cancel") == nil and sim.button(c, 2, "take", 1) == nil and sim.button(c, 1, "cancel") ~= nil, "nur wer mitmacht, kann kuendigen")
sim.act(2, "take", c, 2)
local ok, key = sim.act(1, "take", c, 2)
check(not ok and key == "akb_off_otherFarm", "das Feld hat schon Hof 2")
ok, key = sim.act(2, "take", c, 2)
check(not ok and key == "akb_err_already", "zweiter Klick")
sim.run(3000); sim.work(c, 2); sim.act(2, "settle", c, 2)
check(AK.calcSums(c, 2).paid == 15430 and AK.calcSums(c, 1).paid == 15430, "jeder sieht seinen Lohn")
doField(1, c, 3)
check(c.state == "done" and c.bonus == 20800, "alle Felder: Bonus und Zuschlag " .. c.bonus)
check(sim.money(1) + sim.money(2) == 46290 + 20800 and sim.money(2) >= 15430 + 5400, "verteilt: " .. sim.money(1) .. " + " .. sim.money(2))
check(AK.book.history[1][1] == c and AK.book.history[2][1] == c, "im Verlauf beider Hoefe")

---------------------------------------------------------------------------------------------------
-- Hof 2 verpasst sein Feld: nur das ist weg
---------------------------------------------------------------------------------------------------
c = shared()
doField(1, c, 1); doField(1, c, 3)
sim.act(2, "take", c, 2); sim.run(3000)
sim.month(2); sim.run(3000)
check(c.state == "missed" and sim.states(c) == "paid missed paid", "verpasst: " .. sim.states(c) .. " " .. c.state)
check(c.bonus == 10800 and sim.money(1) == 2 * 15430 + 10800 and sim.money(2) == 0, "Hof 1 behaelt Lohn und Bonus, kein Zuschlag")

-- ein Feld nimmt niemand
c = shared()
doField(1, c, 1); doField(2, c, 2)
sim.month(2); sim.settle()
check(c.state == "missed" and c.steps[3].state == "skipped" and sim.money(1) == 15430 + 5400, "ein Feld blieb liegen: " .. c.state .. " " .. sim.states(c))

-- niemand uebernimmt: das Angebot verschwindet
c = shared()
sim.month(2); sim.settle()
check(AK.getContract(c.id) == nil and c.state == "offer" and AK.book.history[1] == nil, "Angebot verfallen")

---------------------------------------------------------------------------------------------------
-- Kuendigen: Fertiges bezahlt, Laufendes weg, der Rest wird wieder frei
---------------------------------------------------------------------------------------------------
c = shared()
doField(1, c, 1)
sim.act(2, "take", c, 2); sim.act(2, "take", c, 3); sim.run(6000)
check(sim.states(c) == "paid running running", "zwei Felder laufen")
local m = c.steps[2].mission
check(sim.act(2, "cancel", c, 0), "Hof 2 steigt aus")
check(c.state == "missed" and sim.states(c) == "paid failed failed" and m.isDeleted, "begonnene Felder sind verloren: " .. c.state)
check(sim.money(1) == 15430 + 5400 and sim.money(2) == 0, "Hof 1 behaelt seinen Teil")

c = shared()
T.spawnBlocked = true
sim.act(1, "takeLease", c, 1); sim.run(3000)
check(c.state == "active" and c.steps[1].state == "ready" and c.steps[1].farmId == 1 and c.steps[1].note == "akb_off_space", "Start ging nicht, das Feld bleibt bei Hof 1")
T.spawnBlocked = false
sim.act(1, "cancel", c, 0)
check(c.state == "cancelled" and #g_missionManager.missions == 0, "niemand mehr dabei: Vertrag zu Ende")

c = shared()
doField(1, c, 1)
sim.act(1, "take", c, 2); T.gearFails = true; sim.run(500)
sim.act(2, "take", c, 3); sim.run(3000)
T.gearFails = false
check(sim.act(1, "start", c, 2) or c.steps[2].state == "running", "eigenes Feld noch einmal starten")

---------------------------------------------------------------------------------------------------
-- Hof geloescht: seine Felder ohne Schuld weg oder wieder frei
---------------------------------------------------------------------------------------------------
c = shared()
doField(1, c, 1)
sim.act(2, "take", c, 2); sim.run(3000)
sim.farms[2] = nil
g_messageCenter:publish(MessageType.FARM_DELETED, 2)
sim.run(2000)
check(c.state == "active" and sim.states(c) == "paid skipped ready", "nur das Feld von Hof 2 ist weg: " .. sim.states(c))
doField(1, c, 3)
check(c.state == "ended" and c.closeReason == "akb_reason_farm" and sim.money(1) == 2 * 15430 + 10800, "Hof 1 macht zu Ende: " .. c.state .. " " .. sim.money(1))

return finish()

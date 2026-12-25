-- Monate: Fristen, Wachstum, Abrechnen von selbst, Bauern der Karte, verpasst und ohne Schuld beendet
local AK, sim = Auftragsketten, T.sim
local check, finish = T.suite()

sim.neutral()
sim.listen()
sim.planRates()
T.npcWork, T.fieldDelay = true, 3000

local DAY_END = 24 * 60 * 60 * 1000 - 1

local function evening(period, online)
    sim.begin(period, {offerEvening = 1}, function() sim.field({id = 1, ha = 5, ripe = true, fruit = 1}) end, online)
    return sim.contracts("evening", "offer")[1]
end

local function season(period, wanted, state)
    sim.begin(period, {offerSeason = 1, contractFruits = wanted}, function()
        local f = {id = 1, ha = 5, plowed = true}
        for name, v in pairs(state or {}) do f[name] = v end
        sim.field(f)
    end)
    return sim.contracts("season", "offer")[1]
end

local function run(c, i, action)
    local ok, key = sim.act(1, action or "start", c, action == "accept" and 0 or i)
    check(ok, string.format("%s Schritt %d: %s", c.kind, i, tostring(key)))
    sim.run(3000)
    check(c.steps[i].state == "running", string.format("Schritt %d laeuft: %s %s", i, sim.states(c), c.steps[i].note))
end

local function settle(c, i)
    sim.work(c, i); check(sim.act(1, "settle", c, i), "abrechnen"); sim.settle()
end

---------------------------------------------------------------------------------------------------
-- Frist (F1, Gefahr 6): vor dem Start gesetzt, Ende des naechsten Monats, dann verpasst
---------------------------------------------------------------------------------------------------
local sent = {}
function AK.sendDeadline(mission) table.insert(sent, {mission = mission, day = mission.endDate.endDay, status = mission.status}) end
local c = evening(6)
sim.toHour(22)
sent = {}
run(c, 1, "accept")
local m = c.steps[1].mission
check(#sent == 1 and sent[1].mission == m and sent[1].status == MissionStatus.CREATED, "Frist einmal gesetzt, vor dem Start, an alle geschickt")
check(m.endDate.endDay == AK.cal.endDay(1) and m.endDate.endDayTime == DAY_END and c.steps[1].dueMonth == 1, "Ernte: Ende des naechsten Monats")
sim.month(); sim.settle()
check(c.steps[1].state == "running" and m.status == MissionStatus.RUNNING, "laeuft ueber den Monatswechsel weiter")
settle(c, 1)
check(c.steps[2].state == "ready" and c.steps[2].dueMonth == 2 and c.steps[2].readyMonth == 1, "Stroh: Zeit bis Ende des Monats danach")
run(c, 2)
sim.month(); sim.settle()
check(c.steps[2].state == "running" and c.state == "active", "im letzten Monat laeuft es noch")
sim.month(); sim.run(2000)
check(c.state == "missed" and c.steps[2].state == "missed", "Frist um: verpasst, " .. sim.states(c))
check(sim.states(c) == "paid missed pending pending" and sim.money(1) == 15430 and c.bonus == 0, "bezahlte Schritte bleiben, kein Bonus")
check(sim.noted(1, "akb_farm_missed") == 1 and sim.noted(1, "akb_farm_lastDay") == 1 and #g_missionManager.missions == 0, "eine Meldung, vorher eine Erinnerung")

-- 6 Tage je Monat, dann 2: die Frist wandert mit
sim.begin(6, {offerEvening = 1}, function() sim.field({id = 1, ha = 5, ripe = true, fruit = 1}) end)
local env = g_currentMission.environment
env.daysPerPeriod = 6
c = sim.contracts("evening")[1]
run(c, 1, "accept")
m = c.steps[1].mission
check(m.endDate.endDay == 12, "6 Tage je Monat: Tag 12")
env.daysPerPeriod = 2
sim.hour()
check(m.endDate.endDay == 4 and m.status == MissionStatus.RUNNING, "auf 2 Tage gestellt: Tag 4")

-- Einzelauftrag: laenger Zeit, bei einer Absage die alte Frist
sim.begin(6, {}, function() sim.field({id = 1, ha = 5, grass = true}) end)
m = AK.generateOnField("mowMission", AK.getFieldById(1))
g_missionManager:registerMission(m, g_missionManager:getMissionType("mowMission"))
local day = m.endDate.endDay
check(g_missionManager:startMission(m, 0, false) == MissionStartState.NO_ACCESS and m.endDate.endDay == day, "Absage: Frist wie vorher")
check(g_missionManager:startMission(m, 1, false) == MissionStartState.OK and m.endDate.endDay == day + 1, "angenommen: ein Monat mehr")
sim.month(); sim.settle()
check(m.status == MissionStatus.RUNNING, "der Einzelauftrag ueberlebt den Monatswechsel")

---------------------------------------------------------------------------------------------------
-- Bauern der Karte: Vertragsfelder bleiben in Ruhe, Angebote verfallen
---------------------------------------------------------------------------------------------------
sim.begin(6, {offerPrep = 1}, function()
    sim.field({id = 1, ha = 5, cut = true, fruit = 1})
    sim.field({id = 2, ha = 5, cut = true, fruit = 1})
end)
c = sim.contracts("prep")[1]
local fieldId = c.steps[1].fieldId
run(c, 1, "accept"); settle(c, 1)
sim.month(); sim.settle()
check(AK.getFieldById(3 - fieldId).state.plowed and AK.getFieldById(3 - fieldId).state.sown ~= true, "das freie Feld hat der Bauer gegrubbert")
check(c.state == "active" and c.steps[#c.steps].state == "ready" and not AK.getFieldById(fieldId).state.sown, "auf dem Vertragsfeld saet kein Bauer")

sim.begin(6, {offerPrep = 1, npcGuard = false}, function() sim.field({id = 1, ha = 5, cut = true, fruit = 1}) end)
c = sim.contracts("prep")[1]
run(c, 1, "accept"); settle(c, 1)
sim.month(); sim.settle()
check(AK.getFieldById(1).state.sown and c.steps[#c.steps].note == "akb_err_field", "Schalter aus: der Bauer saet, der Schritt nennt den Grund")
sim.month(); sim.settle()
check(c.state == "ended" and c.closeReason == "akb_reason_field", "der Vertrag endet ohne Schuld: " .. c.state .. " " .. c.closeReason)
check(sim.money(1) == 15430 + 5400 and c.bonus == 5400, "bezahlte Arbeit bleibt, Bonus anteilig: " .. sim.money(1))
g_fieldManager.pendingFieldUpdates, g_fieldManager.pendingFieldUpdatesMapping = nil, nil
AK.settings.npcGuard = true
AK.guardFields()
check(true, "ohne die Liste des Spiels: kein Fehler")
g_fieldManager.pendingFieldUpdates, g_fieldManager.pendingFieldUpdatesMapping = {}, {}

---------------------------------------------------------------------------------------------------
-- Abrechnen von selbst um 23 Uhr, dann waechst die Saat weiter (Gefahr 7)
---------------------------------------------------------------------------------------------------
c = season(7, "WHEAT")
run(c, 1, "accept")
sim.work(c, 1)
sim.toHour(22)
check(c.steps[1].state == "finished", "bis 22 Uhr wartet das Abrechnen auf den Hof")
sim.hour()
check(c.steps[1].state == "paid" and sim.noted(1, "akb_farm_autoSettled") == 1 and sim.money(1) == 15430, "um 23 Uhr rechnet der Server ab")
sim.run(4000)
local field = AK.getFieldById(1)
sim.month(); sim.settle()
check(field.state.growth == 2 and c.steps[4].type == "harvestMission" and c.steps[4].readyMonth == 10, "die Saat waechst weiter: Stufe " .. tostring(field.state.growth))

-- die Saat verliert einen Monat, weil ein Schritt laeuft: neu gerechnet, noch zu schaffen
c = season(7, "WHEAT", {weeds = true})
run(c, 1, "accept"); settle(c, 1)
local harvest = #c.steps - 1
check(sim.types(c) == "sow fertilize herbicide harvest bale" and c.steps[harvest].readyMonth == 10 and c.steps[harvest].dueMonth == 11, "Weizen: reif in 10 Monaten")
check(c.steps[2].dueMonth == 1, "Duengen hat bis zum naechsten Monat Zeit: die Saat kann einen Monat verlieren")
run(c, 2)
sim.month(); sim.settle()
check(field ~= nil and AK.getFieldById(1).state.growth == 1, "waehrend der Arbeit waechst nichts")
settle(c, 2)
sim.month(); sim.settle()
check(c.steps[harvest].readyMonth == 10 or c.steps[harvest].readyMonth == 11, "Reife neu gerechnet: " .. c.steps[harvest].readyMonth)

-- im Oktober gesaeter Weizen darf keinen Monat verlieren
c = season(8, "WHEAT", {weeds = true})
run(c, 1, "accept"); settle(c, 1)
check(c.steps[2].state == "ready" and c.steps[2].dueMonth == 0, "Duengen nur diesen Monat: sonst wird nichts reif")
sim.month(); sim.settle()
check(c.steps[2].state == "skipped" and c.steps[4].readyMonth == 10 and c.state == "active", "nicht geduengt: ohne Folge, " .. sim.states(c) .. c.steps[4].readyMonth)

-- er verliert ihn doch (die Arbeit wurde nicht fertig): Ende ohne Schuld
c = season(8, "WHEAT", {weeds = true})
run(c, 1, "accept"); settle(c, 1)
c.steps[2].dueMonth = 1
run(c, 2)
sim.month(); sim.settle()
check(c.state == "active" and c.steps[2].state == "running", "die laufende Arbeit darf noch fertig werden")
settle(c, 2); sim.hour()
check(c.state == "ended" and c.closeReason == "akb_reason_calendar", "wird nicht mehr reif: ohne Schuld beendet, " .. c.state .. " " .. c.closeReason)
check(c.bonus == 5400 and sim.money(1) == 2 * 15430 + 5400, "Bonus nur auf die bezahlte Pflichtarbeit")

---------------------------------------------------------------------------------------------------
-- Ernte: reif, zwei Monate Zeit, sonst verpasst
---------------------------------------------------------------------------------------------------
c = season(7, "WHEAT")
run(c, 1, "accept"); settle(c, 1)
for i, st in ipairs(c.steps) do if st.type == "harvestMission" then harvest = i end end
sim.month(10); sim.settle()
check(c.steps[harvest].state == "ready" and c.steps[harvest].dueMonth == AK.cal.monthNo() + 1, "reif im Juli, bis Ende August")
check(AK.cal.period() == 5 and sim.noted(1, "akb_farm_ripe") == 1, "Meldung reif")
sim.month(); sim.settle()
check(c.steps[harvest].state == "ready", "im August noch reif")
run(c, harvest)
sim.month(); sim.settle()
check(c.steps[harvest].state == "running" and AK.getFieldById(1).state.ripe, "begonnen: das Feld verdirbt nicht")
settle(c, harvest)
check(c.steps[harvest].state == "paid" and c.state == "active" and c.steps[#c.steps].state == "ready", "Stroh ist freiwillig bereit: " .. sim.states(c))
check(c.steps[#c.steps].dueMonth == AK.cal.monthNo(), "nur noch diesen Monat")
sim.month(); sim.settle()
check(c.state == "done" and c.bonus == 10800 and sim.money(1) == 41660, "ohne Stroh erfuellt: " .. c.state)

c = season(7, "WHEAT")
run(c, 1, "accept"); settle(c, 1)
sim.month(11); sim.settle()
check(c.state == "active", "bis August ist Zeit")
sim.month(); sim.settle()
check(c.state == "missed" and sim.money(1) == 15430, "Ernte verpasst: " .. c.state)

---------------------------------------------------------------------------------------------------
-- Hof nicht da: ohne Schuld beendet
---------------------------------------------------------------------------------------------------
c = evening(6)
run(c, 1, "accept"); settle(c, 1)
sim.month(); sim.settle()
check(AK.farmWasOnline(1, 1, 1) and not AK.farmWasOnline(2, 0, 1), "gemerkt, wer da war")
sim.online({})
AK.book.farmSeen[1] = 0
c.steps[2].readyMonth = 1
sim.month(); sim.settle()
check(c.state == "ended" and c.closeReason == "akb_reason_away" and c.bonus == 7700, "nie da gewesen: " .. c.state .. " " .. c.closeReason)

---------------------------------------------------------------------------------------------------
-- Saatzeit und Winter (F3, F7)
---------------------------------------------------------------------------------------------------
for period = 1, 12 do
    sim.begin(period, {offerPrep = 2, offerSeason = 2, offerEvening = 2}, function()
        sim.field({id = 1, ha = 5, cut = true, fruit = 1})
        sim.field({id = 2, ha = 5, plowed = true})
        sim.field({id = 3, ha = 5, ripe = true, fruit = 1})
    end)
    local sowNow, sowNext = #AK.getSowFruits(period) > 0, #AK.getSowFruits(period % 12 + 1) > 0
    check((#sim.contracts("prep") > 0) == (sowNow or sowNext), "Feld herrichten im Monat " .. period .. " nur, wenn bald gesaet werden kann")
    check((#sim.contracts("season") > 0) == sowNow, "Saisonvertrag im Monat " .. period .. " nur zur Saatzeit")
    local types = sim.types(sim.contracts("evening")[1])
    check((string.find(types, "sow") ~= nil) == sowNow, "Abendkette im Monat " .. period .. ": " .. types)
end
check(#AK.getSowFruits(9) == 0 and #AK.getSowFruits(10) == 0, "November und Dezember: nichts zu saeen")

-- Pfluegen im November: Steine im Dezember nicht mehr
sim.begin(12, {offerPrep = 1}, function() sim.field({id = 1, ha = 5, cut = true, fruit = 1, stonesBelow = true}) end)
for _ = 1, 30 do
    c = sim.contracts("prep")[1]
    if c.steps[1].type == "plowMission" then break end
    AK.book.contracts, AK.book.order = {}, {}
    sim.hour()
end
run(c, 1, "accept"); settle(c, 1)
check(c.steps[2].type == "stonePickMission" and c.steps[2].state == "pending" and c.steps[2].readyMonth == 1, "Februar: Steine erst ab Maerz, " .. sim.states(c))
check(c.steps[3].state == "pending" and c.steps[3].readyMonth == 1, "Saeen auch erst im Maerz")
sim.month(); sim.settle()
check(sim.states(c) == "paid ready ready", "Maerz: beides geht, " .. sim.states(c))

---------------------------------------------------------------------------------------------------
-- War der Hof da? Gefragt wird nach dem Wachstum: wer erst waehrend des Monatswechsels beitritt, war im alten Monat nicht da
---------------------------------------------------------------------------------------------------
for _, joins in ipairs({false, true}) do
    c = season(7, "WHEAT")
    run(c, 1, "accept"); settle(c, 1)
    sim.online({})
    local harvest = c.steps[4]
    while c.state == "active" do
        if joins and AK.cal.monthNo() == harvest.dueMonth and harvest.state == "ready" and AK.cal.hour() == 23 then
            g_messageCenter:subscribe(MessageType.PERIOD_CHANGED, function() sim.online({1}); AK.timers.second = 0 end, joins)
        end
        sim.hour()
        if c.state == "active" and AK.cal.monthNo() > harvest.dueMonth then sim.settle() end
    end
    check(c.state == "ended" and c.closeReason == "akb_reason_away", "die ganze Erntezeit niemand da" .. (joins and ", Rueckkehr beim Monatswechsel: " or ": ")
        .. c.state .. " " .. c.closeReason)
end
check(AK.book.farmSeen[1] == AK.cal.monthNo(), "danach zaehlt der Besuch")

---------------------------------------------------------------------------------------------------
-- Server mit langsamem Wachstum: der ganze Monat vergeht, waehrend noch gewartet wird. Wer in der Zeit da war, war da.
---------------------------------------------------------------------------------------------------
for _, present in ipairs({true, false}) do
    c = evening(6)
    run(c, 1, "accept"); settle(c, 1)
    sim.online({1})
    sim.month(); sim.settle()
    local env, now = g_currentMission.environment, AK.cal.monthNo()
    c.steps[2].state, c.steps[2].readyMonth, c.steps[2].dueMonth = "ready", now + 1, now + 1
    local function change(secondsOnline)
        env.currentPeriod = env.currentPeriod % 12 + 1
        g_messageCenter:publish(MessageType.PERIOD_CHANGED, env.currentPeriod)
        sim.online(present and {1} or {})
        sim.run(secondsOnline * 1000)
    end
    g_currentMission.growthSystem = {numEngineStepsActive = 2}
    sim.online({})
    change(30)
    check(AK.isFieldStateOld() and AK.book.farmSeen[1] == now, "waehrend des Wartens zaehlt noch der alte Monat")
    change(30)
    check(c.state == "active", "solange es waechst, wird keine Frist geprueft")
    g_currentMission.growthSystem = nil
    g_messageCenter:publish(MessageType.FINISHED_GROWTH_PERIOD, env.currentPeriod, false)
    sim.settle()
    check(c.state == (present and "missed" or "ended") and (present or c.closeReason == "akb_reason_away"),
        "Monat ganz im Warten, Hof " .. (present and "da: verpasst, " or "nicht da: ohne Schuld, ") .. c.state .. " " .. c.closeReason)
end

---------------------------------------------------------------------------------------------------
-- Sehr schnelle Zeit (Schlafen): keine echte Sekunde je Spielstunde, abgerechnet wird trotzdem vor dem Monatswechsel
---------------------------------------------------------------------------------------------------
local runTime = sim.run
local function fast(func)
    sim.run = function(ms) runTime(ms == 1500 and 0 or ms) end
    func()
    sim.run = runTime
end
c = evening(6)
run(c, 1, "accept")
sim.work(c, 1)
fast(function() while AK.cal.hour() ~= 22 do sim.hour() end end)
check(c.steps[1].state == "finished", "bis 22 Uhr wartet der Lohn auf den Hof")
fast(sim.hour)
check(c.steps[1].state == "paid" and sim.noted(1, "akb_farm_autoSettled") == 1 and AK.cal.monthNo() == 0, "um 23 Uhr rechnet das Buch ab")
c = evening(6)
run(c, 1, "accept")
fast(function() while AK.cal.hour() ~= 23 do sim.hour() end end)
sim.work(c, 1)
local settledIn = nil
local settleStep = AK.settleStep
AK.settleStep = function(...) settledIn = settledIn or AK.cal.monthNo(); return settleStep(...) end
fast(sim.hour)
AK.settleStep = settleStep
check(c.steps[1].state == "paid" and settledIn == 0 and AK.cal.monthNo() == 1, "nach 23 Uhr fertig: abgerechnet, bevor der neue Monat zaehlt")

---------------------------------------------------------------------------------------------------
-- Wachstum im laufenden Spiel umgestellt
---------------------------------------------------------------------------------------------------
local info = g_currentMission.missionInfo
for _, mode in ipairs({3, 2}) do
    c = season(7, "WHEAT")
    run(c, 1, "accept"); settle(c, 1); sim.hour()
    info.growthMode = mode      -- 3: nichts waechst mehr, 2: es waechst ohne Jahreszeiten
    local field, growth = AK.getFieldById(1), AK.getFieldById(1).state.growth
    local months = 0
    while c.state == "active" and months < 30 and c.steps[4].state ~= "ready" do
        sim.month(); months = months + 1
        if mode == 3 then
            field.state.growth, field.state.ripe, field.state.withered = growth, false, false
            field:updateState()
        end
        sim.settle()
    end
    if mode == 3 then
        check(c.state == "ended" and c.closeReason == "akb_reason_calendar" and months == 12, "Wachstum aus: nach einem Jahr ohne Schuld beendet, "
            .. c.state .. " nach " .. months)
        check(c.bonus > 0 and not AK.isReservedField(1), "Bonus fuer die bezahlte Arbeit, das Feld ist wieder frei")
    else
        check(c.steps[4].state == "ready" and months <= 12, "ohne Jahreszeiten: die Ernte kommt, nach " .. months)
    end
    info.growthMode = 1
end

---------------------------------------------------------------------------------------------------
-- Angebote verfallen
---------------------------------------------------------------------------------------------------
c = evening(6)
sim.month(); sim.settle()
check(AK.getContract(c.id) == nil, "Abendkette gilt nur diesen Monat")
sim.begin(6, {offerEvening = 1}, function() sim.field({id = 1, ha = 5, ripe = true, fruit = 1}) end)
AK.book.contracts, AK.book.order = {}, {}
sim.toHour(20)
check(#sim.contracts("evening") == 1, "um 20 Uhr gibt es noch eine")
AK.book.contracts, AK.book.order = {}, {}
sim.hour()
check(#sim.contracts("evening") == 0, "ab 21 Uhr am letzten Tag nicht mehr")
c = season(7, "WHEAT")
sim.month(); sim.settle()
check(AK.getContract(c.id) == nil, "der Bauer hat das freie Feld gesaet: Angebot weg")
T.npcWork = false
c = season(7, "WHEAT")
sim.month(); sim.settle()
check(AK.getContract(c.id) == c and c.steps[1].readyMonth == 1, "Saisonangebot gilt einen Monat laenger")
sim.month(); sim.settle()
check(AK.getContract(c.id) == nil, "dann ist es weg")
c = evening(6)
AK.getFieldById(1).owned = true
sim.hour()
check(AK.getContract(c.id) == nil, "Feld verkauft: Angebot weg")
c = evening(6)
AK.getFieldById(1).state.ripe, AK.getFieldById(1).state.cut = false, true
sim.hour()
check(AK.getContract(c.id) == nil, "schon geerntet: Angebot weg")

-- Server startet in der letzten Stunde des Monats neu: der Saisonvertrag ueberlebt auch dann den Winter
for _, h in ipairs({22, 23}) do
    c = season(8, "WHEAT")
    run(c, 1, "accept"); settle(c, 1)
    sim.toHour(h); sim.restart()
    c = AK.getContract(c.id)
    sim.month(); sim.settle()
    local after = AK.getContract(c.id)
    check(after ~= nil and after.state == "active", "Neustart um " .. h .. " Uhr: Vertrag laeuft weiter (" .. (after or c).state .. " " .. tostring((after or c).closeReason) .. ")")
end

-- Steine sammeln bricht das Spiel im Winter ab: im November keine Frist bis Dezember versprechen (Monat 9 = November)
for _, x in ipairs({{8, 1}, {9, 0}}) do
    sim.begin(x[1], {}, function() sim.field({id = 1, ha = 5, plowed = true}) end)
    check(AK.getFinishMonth({type = "stonePickMission", dueMonth = AK.cal.monthNo() + 1}) == AK.cal.monthNo() + x[2], "Steine: Frist im Monat " .. x[1])
    check(AK.getFinishMonth({type = "plowMission", dueMonth = AK.cal.monthNo()}) == AK.cal.monthNo() + 1, "Pfluegen: weiter bis zum naechsten Monat")
end

return finish()

-- Spielstand von 0.4.2: laufende Ketten werden Vertraege (Bauplan 2.6)
local AK, sim = Auftragsketten, T.sim
local check, finish = T.suite()

sim.neutral()
sim.listen()
sim.planRates()
T.npcWork, T.fieldDelay = true, 3000

---Datei wie von 0.4.2 geschrieben
local function writeOld(chains, factors)
    local f = {["auftragsketten#version"] = 1, ["auftragsketten#nextId"] = 90, ["auftragsketten#largeCooldownUntil"] = 0}
    for i, c in ipairs(chains) do
        local k = string.format("auftragsketten.chain(%d)", i - 1)
        for name, v in pairs({id = i + 40, kind = c.kind, farmId = c.farmId or 1, fieldId = c.steps[1][2], status = c.status or "active",
            bonusPercent = c.percent or 35, tier = "medium", current = 1, waitHours = 3, bonus = 0, heldMoney = c.held or 0}) do
            f[k .. "#" .. name] = v
        end
        if c.vehicle then
            f[k .. ".vehicle#xml"], f[k .. ".vehicle#name"], f[k .. ".vehicle#price"], f[k .. ".vehicle#kind"] = "plow.xml", "Lemken Servo 6", 30000, "chain"
        end
        for j, st in ipairs(c.steps) do
            local sk = string.format("%s.step(%d)", k, j - 1)
            local types = AK.splitWords(st[1])
            f[sk .. "#type"], f[sk .. "#types"], f[sk .. "#fieldId"], f[sk .. "#group"] = st[3] ~= "pending" and types[1] or "", st[1], st[2], st.group or j
            f[sk .. "#optional"], f[sk .. "#state"], f[sk .. "#reward"] = st.optional == true, st[3], st.reward or 0
        end
    end
    local i = 0
    for key, factor in pairs(factors or {}) do
        f[string.format("auftragsketten.factor(%d)#key", i)], f[string.format("auftragsketten.factor(%d)#f", i)] = key, factor
        i = i + 1
    end
    T.files["/sg/auftragsketten.xml"] = f
end

---Neustart mit der alten Datei; ohne Paket C liest der Test die Faktoren selbst
local function loadOld()
    local old = T.files["/sg/auftragsketten.xml"]
    FSCareerMissionInfo:saveToXMLFile()
    local hasSave = T.files["/sg/auftragsbuch.xml"] ~= nil
    T.files["/sg/auftragsbuch.xml"], T.files["/sg/auftragsketten.xml"] = nil, old
    T.listener:deleteMap()
    AK.stepByUid = {}
    if not hasSave then
        function AK.loadBook(dir)
            local xml = loadXMLFile("old", dir .. "/auftragsketten.xml")
            AK.loadVehicles(xml)
            AK.factors = {}
            for i = 0, 20 do
                local key = getXMLString(xml, string.format("auftragsketten.factor(%d)#key", i))
                if key ~= nil then AK.factors[key] = getXMLFloat(xml, string.format("auftragsketten.factor(%d)#f", i)) end
            end
            T.converted = AK.loadV1(xml)
            return true
        end
    end
    -- schon beim Start keine neuen Angebote
    local settings = {["auftragsketten#settingsVersion"] = 7}
    for _, name in ipairs({"offerEvening", "offerPrep", "offerSeason", "offerBale", "offerMulti"}) do settings["auftragsketten.settings." .. name] = 0 end
    T.files["/profile/modSettings/FS25_Auftragsketten/auftragsketten.xml"] = settings
    sim.start()
    sim.only({})
    sim.settle()
end

---Auftrag, der vor dem Neustart schon da war
local function oldMission(typeName, fieldId, farmId, finished)
    local mt = g_missionManager:getMissionType(typeName)
    local m = AK.generateOnField(typeName, AK.getFieldById(fieldId), typeName == "sowMission" and 1 or nil)
    AK.forcing = true
    g_missionManager:registerMission(m, mt)
    AK.forcing = false
    if farmId ~= nil then
        check(g_missionManager:startMission(m, farmId, false) == MissionStartState.OK, typeName .. " laeuft schon")
        sim.run(1000)
        if finished then m:finish(MissionFinishState.SUCCESS) end
    end
    return m
end

---------------------------------------------------------------------------------------------------
-- je eine laufende Kette jeder Art, dazu Angebot, erledigt und kaputt
---------------------------------------------------------------------------------------------------
sim.begin(6, {}, function()
    sim.field({id = 1, ha = 5, plowed = true})                                      -- herrichten: gepfluegt, Saeen angeboten
    sim.field({id = 2, ha = 5, sown = true, growth = 1, fruit = 7})                 -- Saison: Duengen laeuft
    sim.field({id = 3, ha = 5, grass = true})                                       -- Gras: Maehen fertig, nicht abgerechnet
    sim.field({id = 4, ha = 5, ripe = true, fruit = 1})                             -- Grossauftrag: fertig, nicht abgerechnet
    sim.field({id = 5, ha = 5, ripe = true, fruit = 1})                             -- Grossauftrag: laeuft
    sim.field({id = 6, ha = 5, ripe = true, fruit = 1})
end)
T.fieldDelay = nil
local sow = oldMission("sowMission", 1)
local fertilize = oldMission("fertilizeMission", 2, 1)
local mow = oldMission("mowMission", 3, 2, true)
local done4 = oldMission("harvestMission", 4, 1, true)
local run5 = oldMission("harvestMission", 5, 1)
local offered = oldMission("harvestMission", 6)
T.fieldDelay = 3000
local factors = {["sowMission:1"] = 1.2, ["fertilizeMission:2"] = 0.9, ["harvestMission:4"] = 1.1, ["harvestMission:5"] = 1.5, ["mowMission:3"] = 1}
writeOld({
    {kind = "prep", steps = {{"stonePickMission", 1, "skipped", optional = true}, {"plowMission cultivateMission", 1, "done", reward = 15400}, {"sowMission", 1, "offered"}}},
    {kind = "season", steps = {{"sowMission", 2, "done", reward = 15000}, {"fertilizeMission", 2, "active", optional = true}, {"harvestMission", 2, "pending"}}},
    {kind = "bale", farmId = 2, vehicle = true, held = 700, steps = {{"mowMission", 3, "done", reward = 16000}, {"tedderMission", 3, "pending", optional = true}, {"baleWrapMission", 3, "pending"}}},
    {kind = "multi", percent = 40, steps = {{"harvestMission", 4, "done", reward = 16970, group = 1}, {"harvestMission", 5, "active", group = 1}}},
    {kind = "multi", status = "offer", farmId = 0, steps = {{"harvestMission", 6, "offered"}}},
    {kind = "season", status = "done", steps = {{"sowMission", 7, "done", reward = 1}}},
    {kind = "prep", steps = {{"plowMission", 6, "kaputt"}}}
}, factors)
loadOld()
check(#sim.contracts() == 4 and #sim.contracts(nil, "active") == 4, "vier laufende Vertraege, der Rest faellt weg")
if T.converted ~= nil then check(T.converted == 4, "Anzahl gemeldet") end
local prep, season, grass, multi = sim.contracts("prep")[1], sim.contracts("season")[1], sim.contracts("grass")[1], sim.contracts("multi")[1]
check(prep.farmId == 1 and grass.farmId == 2 and multi.bonusPercent == 40 and multi.tier == "medium" and prep.areaHa == 5, "Hof, Bonus, Stufe, Flaeche")
check(sim.states(prep) == "skipped paid ready" and prep.steps[2].pay == 15400, "herrichten: " .. sim.states(prep))
check(prep.steps[3].pay == math.floor(15426 * 1.2) or math.abs(prep.steps[3].pay - 15426 * 1.2) < 2, "Lohn wie der Auftrag gezeigt hat: " .. prep.steps[3].pay)
check(prep.steps[3].leaseCount == 3 and prep.steps[3].dueMonth == 1, "Leihgeraete und Frist ergaenzt")
check(season.steps[2].state == "running" and season.steps[2].mission == fertilize and fertilize:getReward() == season.steps[2].pay, "Saison: laeuft weiter, " .. sim.states(season))
check(season.steps[3].state == "pending" and season.steps[3].readyMonth == 11, "Raps: reif im Juli")
check(fertilize.endDate.endDay == AK.cal.endDay(1), "laufender Auftrag hat die neue Frist")
check(sim.states(grass) == "finished pending pending" and grass.steps[1].mission == mow and grass.vehicle.xml == "plow.xml" and grass.heldMoney == 700,
    "Gras: fertig, wartet auf das Abrechnen, " .. sim.states(grass))
check(sim.states(multi) == "finished running" and multi.steps[1].mission == done4 and multi.steps[2].mission == run5, "Grossauftrag: " .. sim.states(multi))
check(AK.getEntry(offered) == nil and not offered.isDeleted, "der Auftrag der angebotenen Kette bleibt ein Einzelauftrag")

-- Geld vorher = nachher: gezahlte und offene Loehne mit Faktor, Bonus in Prozent darauf
local expected = {
    [prep] = 15400 + 15426 * 1.2, [season] = 15000 + 15430, [multi] = 15426 * 1.1 + 15426 * 1.5
}
for c, fixed in pairs(expected) do
    local sums = AK.calcSums(c, 1)
    check(math.abs(sums.fixed - fixed) < 10 and sums.bonus == AK.calcBonus(sums.fixed, c.bonusPercent), c.kind .. ": Summe " .. sums.fixed .. " wie vorher " .. fixed)
end

-- alle laufen bis zum Ende
sim.act(1, "settle", multi, 1); sim.work(multi, 2); sim.act(1, "settle", multi, 2)
check(multi.state == "done" and sim.money(1) == AK.calcSums(multi, 1).total, "Grossauftrag bezahlt: " .. sim.money(1))
sim.act(2, "settle", grass, 1); sim.settle()
check(grass.heldMoney == 700 + grass.steps[1].pay and sim.money(2) == 0, "Fahrzeug-Kette: Lohn zurueckgehalten")
sim.act(2, "start", grass, 3); sim.run(3000); sim.work(grass, 3); sim.act(2, "settle", grass, 3); sim.run(3000)
check(grass.state == "done" and T.spawned[#T.spawned].xml == "plow.xml" and T.spawned[#T.spawned].farmId == 2, "Fahrzeug geliefert")
sim.act(1, "start", prep, 3); sim.run(3000)
check(sow.isDeleted and prep.steps[3].state == "running", "Saeen gestartet")
sim.work(prep, 3); sim.act(1, "settle", prep, 3)
check(prep.state == "done", "herrichten erfuellt")
sim.work(season, 2); sim.act(1, "settle", season, 2); sim.settle()
sim.month(11); sim.settle()
sim.act(1, "start", season, 3); sim.run(3000); sim.work(season, 3); sim.act(1, "settle", season, 3)
check(season.state == "done", "Saison erfuellt: " .. season.state .. " " .. season.closeReason)

---------------------------------------------------------------------------------------------------
-- zweimal laden aendert nichts; Kette ohne Auftrag; Saison vor der Saat
---------------------------------------------------------------------------------------------------
sim.begin(6, {}, function()
    sim.field({id = 1, ha = 5, ripe = true, fruit = 1})
    sim.field({id = 2, ha = 5, plowed = true})
end)
writeOld({
    {kind = "multi", steps = {{"harvestMission", 1, "active"}}},
    {kind = "season", steps = {{"sowMission", 2, "waiting"}, {"fertilizeMission", 2, "pending", optional = true}, {"harvestMission", 2, "pending"}}}
}, {})
loadOld()
multi, season = sim.contracts("multi")[1], sim.contracts("season")[1]
check(sim.states(multi) == "ready", "der Auftrag ist weg: noch einmal starten")
check(season.steps[1].state == "ready" and season.state == "active", "Saison: Saeen bereit, Frucht noch offen: " .. sim.states(season))
local before = {}
for _, c in ipairs(sim.contracts()) do before[c.id] = sim.states(c) .. AK.calcSums(c, 1).total end
sim.restart()
check(#sim.contracts() == 2, "beide noch da")
for _, c in ipairs(sim.contracts()) do check(before[c.id] == sim.states(c) .. AK.calcSums(c, 1).total, "zweites Laden aendert nichts") end
season = sim.contracts("season")[1]
sim.act(1, "start", season, 1); sim.run(3000)
check(season.fruit == "CANOLA" and season.steps[1].state == "running", "Raps gesaet")
sim.work(season, 1); sim.act(1, "settle", season, 1); sim.settle(); sim.hour()
check(season.steps[3].readyMonth == 11, "Ernte im Juli")

return finish()

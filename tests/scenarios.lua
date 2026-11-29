-- Offline scenarios for FS25_Auftragsketten (run with tests/run.py)
local AK = Auftragsketten
local fails, passes = 0, 0
local function check(cond, msg)
    if cond then passes = passes + 1 else fails = fails + 1; realPrintFn("  FEHLER: " .. msg) end
end
local function step(dt) g_time = g_time + dt; T.listener:update(dt); g_missionManager:updateMissions() end
local function run(ms) for _ = 1, math.floor(ms / 500) do step(500) end end
local function hour(n) for _ = 1, n or 1 do g_messageCenter:publish(MessageType.HOUR_CHANGED) end end
local function chainsOf(kind, status)
    local r = {}
    for _, id in ipairs(AK.chainOrder) do local c = AK.chains[id]; if c.kind == kind and (status == nil or c.status == status) then table.insert(r, c) end end
    return r
end
local function missionOf(st) return AK.findMission(st.type, st.fieldId) end
local function moneySum(farmId) local s = 0 for _, m in ipairs(T.money) do if m.farmId == farmId then s = s + m.amount end end return s end
local function finishAndDismiss(m, state)
    m:finish(state or MissionFinishState.SUCCESS)
    m:dismiss()
    m:delete()
end

-- map: 24 fields in a grid (300 m apart), sizes 3..34 ha; some prepared for the kinds
math.randomseed(7)
for i = 1, 24 do
    local f = Field.new(i, ((i - 1) % 6) * 300, math.floor((i - 1) / 6) * 300, 3 + (i * 7) % 32, i == 24)
    if i <= 6 then f.state.ripe = true end            -- harvest
    if i >= 7 and i <= 10 then f.state.stones = true end
    if i >= 17 and i <= 20 then f.state.grass = true end
    g_fieldManager.fields[i] = f
end

-- start
Mission00.loadMission00Finished()
check(AK.isInitialized, "Mod initialisiert")
check(AK.settings ~= nil and AK.settings.bonusPercent == 25, "Bonus 25 %")
check(T.files["/profile/modSettings/FS25_Auftragsketten/auftragsketten.xml"] ~= nil, "Einstellungsdatei geschrieben")
g_messageCenter:publish(MessageType.SAVEGAME_LOADED)

-- offers appear over time (one per interval)
run(6 * 61000)
check(#chainsOf("multi", "offer") >= 1, "Grossauftrag-Angebot vorhanden")
check(#chainsOf("prep", "offer") == 1, "Feld-herrichten-Angebot vorhanden")
check(#chainsOf("bale", "offer") == 1, "Gras-Angebot vorhanden")
-- season needs a sowable field: none yet (fields are not plowed) -> no offer is fine
realPrintFn("  Angebote: " .. AK:consoleStatus():gsub("\n", "\n    "))

-- tags and details
local multi = chainsOf("multi", "offer")[1]
local mm = missionOf(multi.steps[1])
check(string.find(mm:getTitle(), "^%[Gro..?auftrag 1/") ~= nil, "Tag Grossauftrag im Titel: " .. tostring(mm:getTitle()))
local det = mm:getDetails()
local hasBonus = false
for _, d in ipairs(det) do if string.find(d.title, "^Bonus %d+ %%") then hasBonus = true end; check(string.len(d.value) <= 24, "Detail kurz genug: " .. d.title .. " = " .. d.value) end
check(hasBonus, "Details zeigen Kettenbonus")

-- limit: multi chain counts once
local farm = 1
local okState = g_missionManager:startMission(mm, farm, false)
check(okState == MissionStartState.OK, "Grossauftrag Teil 1 angenommen")
check(multi.status == "active" and multi.farmId == farm, "Kette aktiv fuer Hof 1")
run(5000)
local started = 0
for _, st in ipairs(multi.steps) do if st.state == "active" then started = started + 1 end end
check(started == #multi.steps, "alle Teile automatisch gestartet (" .. started .. "/" .. #multi.steps .. ")")
check(not g_missionManager:hasFarmReachedMissionLimit(farm), "Grossauftrag zaehlt als 1 fuer die Hof-Grenze")
-- another farm cannot take a part
local other = AK.findMission(multi.steps[2].type, multi.steps[2].fieldId)
check(other.status ~= MissionStatus.CREATED, "Teil 2 laeuft schon")

-- finish all parts -> bonus 25 %
local before = moneySum(farm)
local rewardSum = 0
for _, st in ipairs(multi.steps) do local m = missionOf(st); rewardSum = rewardSum + m:getReward(); finishAndDismiss(m) end
local expectedBonus = AK.calcBonus(multi, rewardSum)
check(multi.status == "done", "Grossauftrag fertig")
check(math.abs(moneySum(farm) - before - rewardSum - expectedBonus) < 1, string.format("Lohn %d + Bonus %d gezahlt (bekommen %d)", rewardSum, expectedBonus, moneySum(farm) - before))
run(3000)
check(AK.chains[multi.id] == nil, "fertige Kette aufgeraeumt")

-- prep chain: (stones) -> plow/cultivate -> sow, played step by step
local prep = chainsOf("prep", "offer")[1]
local pf = g_fieldManager:getFieldById(prep.fieldId)
local total = AK.countVisibleSteps(prep)
local pm = missionOf(prep.steps[prep.current])
check(string.find(pm:getTitle(), "^%[Kette 1/" .. total .. "%]") ~= nil, "Tag Kette 1/" .. total .. ": " .. tostring(pm:getTitle()))
g_missionManager:startMission(pm, farm, false)
check(prep.status == "active", "Kette angenommen")
pm:finish(MissionFinishState.SUCCESS)
run(3000)
check(prep.fieldBusy == true, "naechster Schritt wartet auf Abrechnung")
pm:dismiss(); pm:delete()
run(3000)
local n = 2
local b2
while prep.status == "active" do
    local st = prep.steps[prep.current]
    check(st.state == "offered", "Schritt " .. n .. " angeboten nach Abrechnung (" .. tostring(st.state) .. ")")
    local m = missionOf(st)
    if m == nil then break end
    check(string.find(m:getTitle(), "Kette " .. n .. "/" .. total) ~= nil, "Tag Kette " .. n .. "/" .. total .. ": " .. m:getTitle())
    check(g_missionManager:startMission(m, 2, false) == MissionStartState.NO_PERMISSION, "fremder Hof darf Schritt nicht annehmen")
    local picked = {}
    for _ = 1, 50 do local f = g_fieldManager:getFieldForMission(); if f ~= nil then picked[f.id] = true end end
    check(not picked[pf.id], "reserviertes Feld wird nicht vergeben")
    b2 = moneySum(farm)
    g_missionManager:startMission(m, farm, false); finishAndDismiss(m)
    run(3000)
    n = n + 1
    if n > 6 then break end
end
check(prep.status == "done", "Kette Feld herrichten fertig (" .. prep.status .. ")")
local stepRewards, last = 0, 0
for _, st in ipairs(prep.steps) do if st.state == "done" then stepRewards = stepRewards + st.reward; last = st.reward end end
check(math.abs(moneySum(farm) - b2 - last - AK.calcBonus(prep, stepRewards)) < 1, "Bonus Feld herrichten")

-- season chain on the now sown? no: create a plowed field for a season offer
local sf = g_fieldManager:getFieldById(11); sf.state.plowed = true
local sc = nil
for _ = 1, 10 do sc = AK.generateSequential("season"); if sc ~= nil then break end end
check(sc ~= nil, "Saison-Angebot erzeugt")
if sc ~= nil then
    local sm = missionOf(sc.steps[sc.current])
    check(sm.type.name == "sowMission", "Saison startet mit Saeen")
    g_missionManager:startMission(sm, 3, false); finishAndDismiss(sm)
    run(3000)
    -- fertilize available right away (optional)
    local fm = missionOf(sc.steps[sc.current])
    check(fm ~= nil and fm.type.name == "fertilizeMission", "Duengen angeboten")
    g_missionManager:startMission(fm, 3, false); finishAndDismiss(fm)
    run(3000)
    hour(30)
    check(sc.status == "active", "Saison wartet auf Reife")
    local sfield = g_fieldManager:getFieldById(sc.fieldId)
    sfield.state.ripe = true
    hour(1)
    local hm = missionOf(sc.steps[sc.current])
    check(hm ~= nil and hm.type.name == "harvestMission", "Ernte angeboten nach Reife (Unkraut uebersprungen)")
    check(sc.steps[3].state == "skipped", "Unkraut-Schritt uebersprungen")
    check(string.find(hm:getTitle(), "Kette 3/3") ~= nil, "Zaehlung ohne uebersprungene Schritte: " .. hm:getTitle())
    g_missionManager:startMission(hm, 3, false); finishAndDismiss(hm)
    check(sc.status == "done", "Saison fertig")
end

-- failure: no bonus
local bale = chainsOf("bale", "offer")[1]
if bale ~= nil then
    local bm = missionOf(bale.steps[bale.current])
    g_missionManager:startMission(bm, 4, false)
    local b4 = moneySum(4)
    bm:finish(MissionFinishState.FAILED)
    check(bale.status == "failed", "Gras-Kette gescheitert")
    check(moneySum(4) == b4, "kein Bonus bei Fehlschlag")
end

-- required step never possible -> chain ends with bonus for done steps
local pf2 = g_fieldManager:getFieldById(9)
local pc = nil
for _ = 1, 20 do pc = AK.generateSequential("prep"); if pc ~= nil then break end end
if pc ~= nil then
    local m = missionOf(pc.steps[pc.current])
    g_missionManager:startMission(m, 5, false); finishAndDismiss(m)
    run(3000)
    -- make the next steps impossible: field gets grass
    local f = g_fieldManager:getFieldById(pc.fieldId)
    f.state.plowed = false; f.state.grass = true
    local sm = missionOf(pc.steps[pc.current])
    if sm ~= nil then sm:delete(); pc.steps[pc.current].state = "waiting" end
    local b5 = moneySum(5)
    hour(49)
    check(pc.status == "ended", "Kette endet, wenn Schritt nicht kommt (" .. pc.status .. ")")
    check(moneySum(5) > b5, "Bonus fuer erledigte Schritte")
end

-- size mix: flood with small contracts
local quotaBefore = #g_missionManager.missions
for i = 1, 40 do g_missionManager:generateMission(); g_missionManager:updateMissions() end
local cnt = {small = 0, medium = 0, large = 0}; local tot = 0
for _, m in ipairs(g_missionManager.missions) do
    if m.status == MissionStatus.CREATED and AK.getEntry(m) == nil then cnt[AK.getSizeClass(m)] = cnt[AK.getSizeClass(m)] + 1; tot = tot + 1 end
end
realPrintFn(string.format("  Mix normale Angebote: klein %d, mittel %d, gross %d (von %d)", cnt.small, cnt.medium, cnt.large, tot))
if tot >= 6 then
    check(cnt.small <= math.ceil(0.375 * tot) + 1, "klein begrenzt")
    check(cnt.medium <= math.ceil(0.375 * tot) + 1, "mittel begrenzt")
    check(cnt.large <= math.ceil(0.25 * tot) + 1, "gross begrenzt")
end

-- lease question
local off = nil
for _, m in ipairs(g_missionManager.missions) do if m.status == MissionStatus.CREATED then off = m break end end
T.selectedMission = off
g_client = {}; T.startContractCalls = 0
local frame = setmetatable({}, {__index = InGameMenuContractsFrame})
InGameMenuContractsFrame.startContract(frame, true)
check(#T.dialogs == 1 and T.startContractCalls == 0, "Rueckfrage vor dem Mieten")
check(string.find(T.dialogs[1].text, "frei") ~= nil, "Rueckfrage zeigt Platzpruefung")
T.dialogs[1].cb(false)
check(T.startContractCalls == 0, "Nein: nichts gestartet")
InGameMenuContractsFrame.startContract(frame, true)
T.dialogs[2].cb(true)
check(T.startContractCalls == 1 and T.startedWithLease == true, "Ja: mit Leihgeraeten gestartet")
InGameMenuContractsFrame.startContract(frame, false)
check(T.startContractCalls == 2 and #T.dialogs == 2, "ohne Leihgeraete: keine Rueckfrage")
g_client = nil
-- server refuses lease when the spawn place is blocked
T.spawnBlocked = true
local st = g_missionManager:startMission(off, 6, true)
check(st == MissionStartState.CANNOT_BE_STARTED_NOW, "Server lehnt Leihgeraete bei belegtem Platz ab")
check(off.status == MissionStatus.CREATED, "Auftrag bleibt angeboten")
T.spawnBlocked = false

-- save / load
FSCareerMissionInfo.saveToXMLFile()
local saved = T.files["/sg/auftragsketten.xml"]
check(saved ~= nil, "Ketten gespeichert")
local n1 = #AK.chainOrder
local snapshot = AK:consoleStatus()
AK.chains = {}; AK.chainOrder = {}; AK.rebuildIndex()
AK.load()
check(#AK.chainOrder == n1, "Ketten geladen (" .. #AK.chainOrder .. "/" .. n1 .. ")")
check(AK:consoleStatus() == snapshot, "geladene Ketten identisch")

-- network state roundtrip
T.stream = {}
local ev = AKStateEvent.new()
ev:writeStream(1, nil)
local ev2 = AKStateEvent.emptyNew()
local received
local orig = AK.onStateReceived
AK.onStateReceived = function(e) received = e end
ev2:readStream(1, {getIsServer = function() return true end})
g_server = nil
ev2:run({getIsServer = function() return true end})
g_server = {}; g_server.broadcastEvent = function(self, e) table.insert(T.broadcasts, e) end
AK.onStateReceived = orig
check(received ~= nil and #received.chains == n1, "Netzwerk-Paket hin und zurueck")
check(#T.stream == 0, "Netzwerk-Paket komplett gelesen")

-- notifications reach only the own farm
T.notifications = {}
g_currentMission.farmId = 1
AK.showNotification(2, "ak_notify_failed", {"X"})
AK.showNotification(1, "ak_notify_done", {"Kette", "11250"})
check(#T.notifications == 1 and string.find(T.notifications[1], "11250 EUR") ~= nil, "Meldung nur fuer eigenen Hof, Betrag formatiert: " .. tostring(T.notifications[1]))


-- restart in the middle of a running chain: nothing may be lost before the contracts are loaded
local rc = nil
for _ = 1, 20 do rc = AK.generateSequential("prep") or AK.generateSequential("bale"); if rc ~= nil then break end end
check(rc ~= nil, "Kette fuer Neustart-Test")
if rc ~= nil then
    local m = missionOf(rc.steps[rc.current])
    g_missionManager:startMission(m, 1, false)
    FSCareerMissionInfo.saveToXMLFile()
    local snap = AK:consoleStatus()
    -- simulate restart: mod state gone, contracts come back later from the savegame
    local keep = {}
    for _, mm in ipairs(g_missionManager.missions) do table.insert(keep, mm) end
    g_missionManager.missions = {}
    T.listener:deleteMap()
    Mission00.loadMission00Finished()
    run(5000)  -- savegame contracts not there yet, within the start delay
    check(AK:consoleStatus() == snap, "Ketten bleiben waehrend des Ladens erhalten")
    g_missionManager.missions = keep
    g_messageCenter:publish(MessageType.SAVEGAME_LOADED)
    run(5000)
    local line = string.match(snap, "#" .. rc.id .. " [^" .. string.char(10) .. "]*")
    check(line ~= nil and string.find(AK:consoleStatus(), line, 1, true) ~= nil, "laufende Kette nach Neustart unveraendert")
    finishAndDismiss(m)
    run(3000)
    rc = AK.chains[rc.id]
    check(rc ~= nil and rc.status ~= "failed", "Kette laeuft nach Neustart weiter")
end

-- 0.1.1: tiers, bonus per tier, limit, field size, settings migration
check(AK.getTierForSum(10000) == "small" and AK.getTierForSum(25000) == "medium" and AK.getTierForSum(50000) == "large", "Stufen nach Summe")
check(AK.getTierBonus("small") == 25 and AK.getTierBonus("medium") == 35 and AK.getTierBonus("large") == 50, "Bonus je Stufe 25/35/50")
check(AK.calcBonus({bonusPercent = 50}, 200000) == 40000, "Bonus-Deckel 40.000")
check(AK.calcBonus({bonusPercent = 35}, 30000) == 10500, "Bonus 35 % von 30.000")
local tiny = Field.new(90, 5000, 5000, 1.2, false); tiny.state.ripe = true
g_fieldManager.fields[90] = tiny
local inList = false
for _, f in ipairs(AK.getCandidateFields()) do if f == tiny then inList = true end end
check(not inList, "Feld unter 2 ha kommt nicht in Ketten")
g_fieldManager.fields[90] = nil
-- fresh offers of all kinds: tier and bonus fit the expected sum
local tierCount = {small = 0, medium = 0, large = 0}
local made = 0
for i = 1, 30 do
    local kinds = {"multi", "prep", "season", "bale"}
    local c = AK.generateOffer(kinds[(i % 4) + 1])
    if c ~= nil then
        made = made + 1
        tierCount[c.tier] = tierCount[c.tier] + 1
        check(c.estSum >= AK.cfg("chainMinSum"), "Kette hat Mindestsumme (" .. c.estSum .. ")")
        check(c.tier == AK.getTierForSum(c.estSum) and c.bonusPercent == AK.getTierBonus(c.tier), "Stufe/Bonus passen zur Summe (" .. c.tier .. ")")
        for _, st in ipairs(c.steps) do
            check(AK.getFieldAreaHa(st.fieldId) >= 2, "nur Felder ab 2 ha")
        end
        if c.kind == "multi" then check(#c.steps >= 2 and #c.steps <= 4, "Grossauftrag 2-4 Felder") end
        local m = nil
        for _, st in ipairs(c.steps) do if st.state == "offered" then m = missionOf(st) end end
        if m ~= nil then
            for _, d in ipairs(m:getDetails()) do check(string.len(d.value) <= 24, "Detail kurz genug: " .. d.title .. " = " .. d.value) end
        end
    end
end
realPrintFn(string.format("  Neue Angebote: %d (klein %d, mittel %d, gross %d)", made, tierCount.small, tierCount.medium, tierCount.large))
check(made >= 4, "genug neue Angebote")
check(tierCount.medium + tierCount.large >= 1, "auch mittlere/grosse Ketten")
-- stream keeps tier and expected sum
T.stream = {}
local evT = AKStateEvent.new(); evT:writeStream(1, nil)
local evR = AKStateEvent.emptyNew(); local got
local origR = AK.onStateReceived; AK.onStateReceived = function(e) got = e end
g_server = nil; evR:readStream(1, {getIsServer = function() return true end})
g_server = {}; g_server.broadcastEvent = function(self, e) table.insert(T.broadcasts, e) end
AK.onStateReceived = origR
local okStream = got ~= nil and #T.stream == 0 and got.bonusMax == 40000
for i, c in ipairs(got and got.chains or {}) do
    local src = evT.chains[i]
    if c.tier ~= (src.tier or "small") or c.estSum ~= math.floor(src.estSum or 0) then okStream = false end
end
check(okStream, "Netzwerk: Stufe, Summe und Deckel kommen an")
-- settings file of 0.1.0 (no version, old defaults) gets the new defaults
local sp = "/profile/modSettings/FS25_Auftragsketten/auftragsketten.xml"
T.files[sp] = {["auftragsketten.settings.multiMaxFields"] = 3, ["auftragsketten.settings.multiMaxDistance"] = 800,
    ["auftragsketten.settings.bonusPercent"] = 25}
AK.loadSettings()
check(AK.settings.multiMaxFields == 4 and AK.settings.multiMaxDistance == 1500, "alte Einstellungsdatei: neue Standardwerte")
check(T.files[sp]["auftragsketten#settingsVersion"] == 2 and T.files[sp]["auftragsketten.settings.bonusLarge"] == 50, "Einstellungsdatei ergaenzt")

local errors = 0
for _, l in ipairs(T.log) do if string.find(l, "Fehler") or string.find(l, "FEHLER") then errors = errors + 1; realPrintFn("  LOG: " .. l) end end
check(errors == 0, "keine Fehler im Log")

realPrintFn(string.format("Ergebnis: %d ok, %d Fehler", passes, fails))
return fails

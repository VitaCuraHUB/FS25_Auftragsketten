-- Offline scenarios for FS25_Auftragsketten (run with tests/run.py)
dofileFn("alte_welt.lua")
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
    if i <= 6 then f.state.ripe = true; f.state.fruit = (i % 2) + 1 end -- harvest, two crops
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
-- the stub map has mostly big fields: the first scenarios allow large chains at any time
local probSave = {AK.settings.tierProbSmall, AK.settings.tierProbMedium, AK.settings.tierProbLarge, AK.settings.largeMaxOffers, AK.settings.largeCooldownHours, AK.settings.tierLargeMaxSum, AK.settings.tierMediumMaxSum}
AK.settings.tierProbSmall, AK.settings.tierProbMedium, AK.settings.tierProbLarge = 0, 0, 1
AK.settings.largeMaxOffers, AK.settings.largeCooldownHours = 99, 0
AK.settings.tierLargeMaxSum = 1000000000
AK.settings.tierMediumMaxSum = 1000000000
-- the first scenarios check money and bonus: no vehicle rewards until the vehicle tests (loadSettings switches them on again)
AK.settings.vehicleReward = false

-- offers appear over time (one per interval)
run(6 * 61000)
for _ = 1, 8 do if #chainsOf("prep", "offer") == 1 and #chainsOf("bale", "offer") == 1 then break end; run(61000) end
check(#chainsOf("multi", "offer") >= 1, "Grossauftrag-Angebot vorhanden")
check(#chainsOf("prep", "offer") == 1, "Feld-herrichten-Angebot vorhanden")
check(#chainsOf("bale", "offer") == 1, "Gras-Angebot vorhanden")
-- season needs a sowable field: none yet (fields are not plowed) -> no offer is fine
realPrintFn("  Angebote: " .. AK:consoleStatus():gsub("\n", "\n    "))

-- tags and details
local multi = chainsOf("multi", "offer")[1]
local mm = missionOf(multi.steps[1])
check(string.find((mm:getTitle():gsub("^%[Top%] ", "")), "^%[" .. #multi.steps .. " Felder%]") ~= nil, "Tag Grossauftrag im Titel: " .. tostring(mm:getTitle()))
-- the list shows the whole pay of the big contract, the real reward stays the field's own
local frameD = setmetatable({}, {__index = InGameMenuContractsFrame})
local realR = mm:getReward()
local wantTotal = AK.round100(AK.getChainSum(multi) + AK.calcBonus(multi, AK.getChainSum(multi)))
T.cellMission = mm
frameD:populateCellForItemInSection(nil, 1, 1, nil)
T.selectedMission = mm
frameD:updateDetailContents(1, 1)
check(T.cellReward == wantTotal and T.detailReward == wantTotal and wantTotal > realR, string.format("Liste/Details zeigen Gesamtsumme %d (Feld %d)", T.cellReward or -1, realR))
check(mm:getReward() == realR, "ausserhalb des Menues: echter Feldlohn")
local fieldPay = nil
for _, d in ipairs(T.detailList) do if d.title == "Lohn dieses Felds" then fieldPay = d.value end end
check(fieldPay ~= nil and string.find(fieldPay, tostring(AK.round100(realR))) ~= nil, "Details zeigen Lohn dieses Felds: " .. tostring(fieldPay))
-- one entry per big contract in the contracts list (display only)
local function menuCount(farmId, chain)
    T.menuFarm = farmId
    setmetatable({}, {__index = InGameMenuContractsFrame}):updateList()
    local n = 0
    for _, m in ipairs(T.menuList) do if AK.getEntry(m) == chain then n = n + 1 end end
    return n
end
check(menuCount(1, multi) == 1, "Grossauftrag: ein Eintrag in der Liste")
local allParts = 0
for _, m in ipairs(g_missionManager:getMissionsList(1)) do if AK.getEntry(m) == multi then allParts = allParts + 1 end end
check(allParts == #multi.steps, "ausserhalb des Menues alle Feld-Auftraege (" .. allParts .. ")")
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

-- big contract with leased vehicles: leased once, the vehicles stay until the last field is collected
for _ = 1, 8 do if #chainsOf("multi", "offer") >= 1 then break end; run(61000) end
local lm = chainsOf("multi", "offer")[1]
check(lm ~= nil, "weiterer Grossauftrag fuer den Leih-Test")
if lm ~= nil then
    local lfarm = 2
    local first = missionOf(lm.steps[1])
    check(g_missionManager:startMission(first, lfarm, true) == MissionStartState.OK, "Grossauftrag mit Leihgeraeten angenommen")
    run(5000)
    local nLeased = #first.vehicles
    local leasedOthers = 0
    for i = 2, #lm.steps do local m = missionOf(lm.steps[i]); if m ~= nil and #m.vehicles > 0 then leasedOthers = leasedOthers + 1 end end
    check(nLeased > 0 and leasedOthers == 0, "Leihgeraete nur einmal (erstes Feld)")
    local cost = first:getVehicleCosts()
    local vs = first.vehicles
    local b = moneySum(lfarm)
    local r1 = first:getReward()
    finishAndDismiss(first)
    check(math.abs(moneySum(lfarm) - b - r1) < 1, "erstes Feld: voller Lohn, Leihkosten erst am Ende")
    local alive = true
    for _, v in ipairs(vs) do if v.deleted then alive = false end end
    check(alive, "Leihgeraete bleiben nach dem Abrechnen des ersten Felds")
    local holder = missionOf(lm.steps[2])
    check(holder ~= nil and #holder.vehicles == nLeased and holder.spawnedVehicles, "Leihgeraete gehoeren jetzt Feld 2")
    local b2 = moneySum(lfarm)
    local rest = 0
    for i = 2, #lm.steps do local m = missionOf(lm.steps[i]); rest = rest + m:getReward(); finishAndDismiss(m) end
    local gone = true
    for _, v in ipairs(vs) do if not v.deleted then gone = false end end
    check(gone, "Leihgeraete weg nach dem letzten Feld")
    local bonus = AK.calcBonus(lm, r1 + rest)
    check(math.abs(moneySum(lfarm) - b2 - rest - bonus + cost) < 1, string.format("Leihkosten genau einmal abgezogen (%d)", cost))
end
-- same work on every field of a big contract: the crop counts for harvest
local function fakeHarvest(fruit) return {type = {name = "harvestMission"}, field = {getFieldState = function() return {fruitTypeIndex = fruit} end}} end
check(AK.getWorkKey(fakeHarvest(3)) ~= AK.getWorkKey(fakeHarvest(4)) and AK.getWorkKey(fakeHarvest(3)) == AK.getWorkKey(fakeHarvest(3)), "Ernte: Fruchtart unterscheidet die Arbeit")
check(AK.cfg("multiMinFieldHa") == 0.5 and AK.cfg("offerMulti") == 4, "Grossauftraege ab 0,5 ha, 4 gleichzeitig")

-- prep chain, large: (stones) -> plow/cultivate -> sow on 2 fields in a row, played group by group
local function groupMissions(c)
    local r = {}
    for _, i in ipairs(AK.getGroupParts(c, c.current)) do
        local st = c.steps[i]
        if st.state == "offered" or st.state == "active" then local m = missionOf(st); if m ~= nil then table.insert(r, m) end end
    end
    return r
end
local prep = chainsOf("prep", "offer")[1]
local prepFields = AK.getChainFields(prep)
check(#prepFields == 2, "grosse Kette: 2 Felder nacheinander (" .. #prepFields .. ")")
check(string.find(AK.getChainName(prep), " %+ ") ~= nil, "Kettenname nennt beide Felder: " .. AK.getChainName(prep))
local total = AK.countVisibleSteps(prep)
local pms = groupMissions(prep)
check(#pms == 2, "Schritt 1 auf beiden Feldern angeboten")
local pm = pms[1]
check(string.find((pm:getTitle():gsub("^%[Top%] ", "")), "^%[Kette 1/" .. total .. "%]") ~= nil, "Tag Kette 1/" .. total .. ": " .. tostring(pm:getTitle()))
g_missionManager:startMission(pm, farm, false)
check(prep.status == "active", "Kette angenommen")
run(5000)
check(pms[2].status ~= MissionStatus.CREATED, "Partnerfeld automatisch gestartet")
local startedNow = 0
for _, m in ipairs(g_missionManager.missions) do if m.farmId == farm and m:getWasStarted() then startedNow = startedNow + 1 end end
check(startedNow == 2 and not g_missionManager:hasFarmReachedMissionLimit(farm), "beide Felder zaehlen als 1 Auftrag")
pm:finish(MissionFinishState.SUCCESS)
run(3000)
check(prep.current == prep.steps[AK.getGroupParts(prep, prep.current)[1]].group, "nach 1 Feld bleibt der Schritt offen")
pms[2]:finish(MissionFinishState.SUCCESS)
run(3000)
check(prep.fieldBusy == true, "naechster Schritt wartet auf Abrechnung")
pm:dismiss(); pm:delete(); pms[2]:dismiss(); pms[2]:delete()
run(3000)
local n = 2
local b2, lastGroup
while prep.status == "active" do
    local ms = groupMissions(prep)
    check(#ms == 2, "Schritt " .. n .. " auf beiden Feldern angeboten (" .. #ms .. ")")
    if #ms == 0 then break end
    local m = ms[1]
    check(string.find(m:getTitle(), "Kette " .. n .. "/" .. total) ~= nil, "Tag Kette " .. n .. "/" .. total .. ": " .. m:getTitle())
    check(g_missionManager:startMission(m, 2, false) == MissionStartState.NO_PERMISSION, "fremder Hof darf Schritt nicht annehmen")
    local picked = {}
    for _ = 1, 50 do local f = g_fieldManager:getFieldForMission(); if f ~= nil then picked[f.id] = true end end
    check(not picked[prepFields[1]] and not picked[prepFields[2]], "reservierte Felder werden nicht vergeben")
    b2 = moneySum(farm)
    lastGroup = prep.current
    g_missionManager:startMission(m, farm, false)
    run(5000)
    for _, mm in ipairs(ms) do finishAndDismiss(mm) end
    run(3000)
    n = n + 1
    if n > 6 then break end
end
check(prep.status == "done", "Kette Feld herrichten fertig (" .. prep.status .. ")")
local stepRewards, last = 0, 0
for i, st in ipairs(prep.steps) do
    if st.state == "done" then
        stepRewards = stepRewards + st.reward
        if AK.getGroup(prep, i) == lastGroup then last = last + st.reward end
    end
end
check(math.abs(moneySum(farm) - b2 - last - AK.calcBonus(prep, stepRewards)) < 1, "Bonus Feld herrichten")
-- season chain on the now sown? no: create a plowed field for a season offer
local sf = g_fieldManager:getFieldById(11); sf.state.plowed = true
local sc = nil
for _ = 1, 10 do sc = AK.generateSequential("season", "large", 1); if sc ~= nil then break end end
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
    check(string.find(hm:getTitle(), "Kette 3/4") ~= nil, "Zaehlung ohne uebersprungene Schritte: " .. hm:getTitle())
    g_missionManager:startMission(hm, 3, false); finishAndDismiss(hm)
    run(3000)
    local st = missionOf(sc.steps[sc.current])
    check(sc.status == "active" and st ~= nil and st.type.name == "baleMission", "Stroh pressen nach der Weizenernte")
    if st ~= nil then g_missionManager:startMission(st, 3, false); finishAndDismiss(st) end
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
for _ = 1, 20 do pc = AK.generateSequential("prep", "large", 1); if pc ~= nil then break end end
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
-- make room: the test must not depend on which fields happen to be free
for _, m in ipairs({unpack(g_missionManager.missions)}) do if m.status == MissionStatus.CREATED and AK.getEntry(m) == nil then m:delete() end end
for _, tier in ipairs({"large", "medium", "small"}) do for _ = 1, 20 do rc = rc or AK.generateSequential("prep", tier, 1) or AK.generateSequential("bale", tier, 1) end end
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
for _, id in ipairs({unpack(AK.chainOrder)}) do
    local c = AK.chains[id]
    if c.status == "offer" then
        for _, st in ipairs(c.steps) do local m = missionOf(st); if m ~= nil and st.state == "offered" then m:delete() end end
        AK.removeChain(id)
    end
end
realPrintFn("  freie Felder: " .. #AK.getCandidateFields())
-- the stub map has only big fields: here only the tier/bonus match is checked, the rank rule has its own tests
local origTierAccepted = AK.isTierAccepted
AK.isTierAccepted = function() return true end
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
        if c.kind == "multi" then
            check(#c.steps >= 2 and #c.steps <= 4, "Grossauftrag 2-4 Felder")
            local fr = nil
            local same = true
            for _, st in ipairs(c.steps) do
                local f = g_fieldManager.fields[st.fieldId]
                if fr == nil then fr = f.state.fruit elseif f.state.fruit ~= fr then same = false end
            end
            check(same, "Grossauftrag: gleiche Frucht auf allen Feldern")
        end
        local m = nil
        for _, st in ipairs(c.steps) do if st.state == "offered" then m = missionOf(st) end end
        if m ~= nil then
            for _, d in ipairs(m:getDetails()) do check(string.len(d.value) <= 24, "Detail kurz genug: " .. d.title .. " = " .. d.value) end
        end
    end
end
realPrintFn(string.format("  Neue Angebote: %d (klein %d, mittel %d, gross %d)", made, tierCount.small, tierCount.medium, tierCount.large))
check(made >= 1, "neue Angebote auf der kleinen Testkarte (Menge prueft br163)")
check(tierCount.medium + tierCount.large >= 1, "auch mittlere/grosse Ketten")
AK.isTierAccepted = origTierAccepted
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
check(T.files[sp]["auftragsketten#settingsVersion"] == AK.SETTINGS_VERSION and T.files[sp]["auftragsketten.settings.bonusLarge"] == 50, "Einstellungsdatei ergaenzt")

-- 0.2: random reward per field contract
local cls = {normal = 0, good = 0, top = 0}
local fmin, fmax = 9, 0
for _ = 1, 20000 do
    local f = AK.rollFactor()
    cls[AK.getFactorClass(f)] = cls[AK.getFactorClass(f)] + 1
    fmin = math.min(fmin, f); fmax = math.max(fmax, f)
end
realPrintFn(string.format("  Zufallslohn: normal %.1f %%, gut %.1f %%, top %.1f %%, %.2f-%.2f", cls.normal / 200, cls.good / 200, cls.top / 200, fmin, fmax))
check(math.abs(cls.normal / 20000 - 0.70) < 0.02 and math.abs(cls.good / 20000 - 0.20) < 0.02 and math.abs(cls.top / 20000 - 0.10) < 0.015, "Zufallslohn 70/20/10")
check(fmin >= 0.85 and fmax <= 1.60, "Zufallslohn 0,85-1,60")
local plain, withF = nil, 0
for _, m in ipairs(g_missionManager.missions) do
    if m.status == MissionStatus.CREATED and m.field ~= nil then
        if AK.factors[AK.getMissionKey(m)] ~= nil then withF = withF + 1 end
        if plain == nil and AK.getEntry(m) == nil then plain = m end
    end
end
check(withF >= 5, "neue Feldauftraege haben einen Zufallslohn (" .. withF .. ")")
if plain ~= nil then
    local key = AK.getMissionKey(plain)
    AK.factors[key] = 1
    local base = plain:getReward()
    check(string.find(plain:getTitle(), "Top") == nil, "ohne Top-Lohn kein [Top]")
    AK.factors[key] = 1.5
    check(math.abs(plain:getReward() - base * 1.5) < 1, string.format("Lohn mal Faktor (%d -> %d)", base, plain:getReward()))
    check(string.find(plain:getTitle(), "^%[Top%]") ~= nil, "Top-Lohn im Titel: " .. plain:getTitle())
    local rating = nil
    for _, d in ipairs(plain:getDetails()) do if d.title == "Lohn" then rating = d.value end end
    check(rating == "Top (+50 %)", "Details: Lohn Top (+50 %): " .. tostring(rating))
    AK.factors[key] = 1.2
    rating = nil
    for _, d in ipairs(plain:getDetails()) do if d.title == "Lohn" then rating = d.value end end
    check(rating == "Gut (+20 %)", "Details: Lohn Gut (+20 %): " .. tostring(rating))
end

-- 0.2: tier draw 55/35/10, at most 1 large offer, pause after a large chain was accepted
AK.settings.tierProbSmall, AK.settings.tierProbMedium, AK.settings.tierProbLarge = probSave[1], probSave[2], probSave[3]
AK.settings.largeMaxOffers, AK.settings.largeCooldownHours = probSave[4], probSave[5]
check(AK.settings.tierProbLarge == 0.10 and AK.settings.largeMaxOffers == 1 and AK.settings.largeCooldownHours == 24, "Standard: gross 10 %, 1 Angebot, 24 h Pause")
local function largeOffers() local n = 0 for _, id in ipairs(AK.chainOrder) do local c = AK.chains[id]; if c.status == "offer" and c.tier == "large" then n = n + 1 end end return n end
for _, id in ipairs({unpack(AK.chainOrder)}) do
    local c = AK.chains[id]
    if c.status == "offer" and c.tier == "large" then
        for _, st in ipairs(c.steps) do local m = missionOf(st); if m ~= nil and st.state == "offered" then m:delete() end end
        AK.removeChain(id)
    end
end
AK.largeCooldownUntil = 0
local draw = {small = 0, medium = 0, large = 0}
for _ = 1, 20000 do local tr = AK.pickTargetTier(); draw[tr] = draw[tr] + 1 end
realPrintFn(string.format("  Stufen gezogen: klein %.1f %%, mittel %.1f %%, gross %.1f %%", draw.small / 200, draw.medium / 200, draw.large / 200))
check(math.abs(draw.small / 20000 - 0.55) < 0.02 and math.abs(draw.medium / 20000 - 0.35) < 0.02 and math.abs(draw.large / 20000 - 0.10) < 0.015, "Stufen 55/35/10")
AK.chains[9999] = {id = 9999, kind = "bale", status = "offer", tier = "large", farmId = 0, steps = {}}
table.insert(AK.chainOrder, 9999)
check(not AK.isLargeAllowed(), "nur 1 grosses Angebot gleichzeitig")
local anyLarge = false
for _ = 1, 2000 do if AK.pickTargetTier() == "large" then anyLarge = true end end
check(not anyLarge, "kein grosses Ziel, solange ein grosses Angebot da ist")
local smallMade = AK.generateOffer("multi")
check(smallMade == nil or smallMade.tier ~= "large", "kein zweites grosses Angebot")
AK.chains[9999] = nil
table.remove(AK.chainOrder)
check(largeOffers() == 0 and AK.isLargeAllowed(), "grosses Angebot wieder erlaubt")
AK.largeCooldownUntil = AK.getGameHours() + 24
check(not AK.isLargeAllowed(), "24 h Pause nach angenommener grosser Kette")
AK.largeCooldownUntil = AK.getGameHours()
check(AK.isLargeAllowed(), "nach der Pause wieder erlaubt")
-- accepting a large chain starts the pause
for _, m in ipairs({unpack(g_missionManager.missions)}) do if m.status == MissionStatus.CREATED and AK.getEntry(m) == nil then m:delete() end end
AK.settings.largeCooldownHours = 24
local lc = nil
for _, kind in ipairs({"multi", "bale", "prep", "season"}) do
    if lc == nil then
        local c = (kind == "multi") and AK.generateMulti("large") or AK.generateSequential(kind, "large", 1)
        if c ~= nil and c.tier == "large" then lc = c end
    end
end
check(lc ~= nil, "grosse Kette fuer Pausen-Test")
if lc ~= nil then
    local m = nil
    for _, st in ipairs(lc.steps) do if m == nil and st.state == "offered" then m = missionOf(st) end end
    g_missionManager:startMission(m, 6, false)
    check(AK.largeCooldownUntil >= AK.getGameHours() + 24, "Annahme startet die 24-h-Pause")
end
AK.settings.tierLargeMaxSum = probSave[6]
AK.settings.tierMediumMaxSum = probSave[7]
check(AK.isTierAccepted({tier = "large", estSum = 70000}, "large") and not AK.isTierAccepted({tier = "large", estSum = 90000}, "large"), "grosse Kette nicht weit ueber 67.000")
check(not AK.isTierAccepted({tier = "large", estSum = 60000}, "medium") and not AK.isTierAccepted({tier = "medium", estSum = 30000}, "small") and AK.isTierAccepted({tier = "small", estSum = 15000}, "medium"), "nie groesser als gezogen")
check(AK.isTierAccepted({tier = "medium", estSum = 36000}, "medium") and not AK.isTierAccepted({tier = "medium", estSum = 45000}, "medium"), "mittlere Kette nicht weit ueber 35.000")
-- minimum reward: 5,000 at 1 ha and below, more with the area, big fields keep the game reward
check(math.abs(AK.getRewardFloor(0.7) - 5000) < 1 and math.abs(AK.getRewardFloor(1) - 5000) < 1 and math.abs(AK.getRewardFloor(2) - 8123) < 2 and math.abs(AK.getRewardFloor(4) - 13195) < 2, string.format("Mindestlohn 5.000 / 8.123 / 13.195 (%d)", AK.getRewardFloor(2)))
local floorOk, floorSeen, bigSeen = true, false, false
for _, m in ipairs(g_missionManager.missions) do
    if m.field ~= nil then
        AK.inReward = true
        local raw = m:getReward()
        AK.inReward = false
        local want = math.max(raw, AK.getRewardFloor(m.field:getAreaHa())) * AK.getFactor(m)
        if math.abs(m:getReward() - want) > 1 then floorOk = false end
        if AK.getRewardFloor(m.field:getAreaHa()) > raw then floorSeen = true else bigSeen = true end
    end
end
check(floorOk and floorSeen and (bigSeen or AK.getRewardFloor(10) < 2800 * 10), "Lohn = max(Spiel, Mindestlohn) x Zufall (kleine Felder angehoben, grosse unveraendert)")

-- 0.2: save / load and network keep factors, groups and the pause
local fCount = 0
for _ in pairs(AK.factors) do fCount = fCount + 1 end
local someKey, someF = next(AK.factors)
local groups = {}
for _, id in ipairs(AK.chainOrder) do for j, st in ipairs(AK.chains[id].steps) do groups[id .. ":" .. j] = st.group end end
local cool = AK.largeCooldownUntil
FSCareerMissionInfo.saveToXMLFile()
AK.chains = {}; AK.chainOrder = {}; AK.factors = {}; AK.largeCooldownUntil = 0; AK.rebuildIndex()
AK.load()
local fCount2 = 0
for _ in pairs(AK.factors) do fCount2 = fCount2 + 1 end
check(fCount > 0 and fCount2 == fCount and math.abs(AK.factors[someKey] - someF) < 0.001, "Zufallslohn gespeichert (" .. fCount2 .. "/" .. fCount .. ")")
check(AK.largeCooldownUntil == cool, "Pause gespeichert")
local gOk, gAny = true, false
for _, id in ipairs(AK.chainOrder) do for j, st in ipairs(AK.chains[id].steps) do if st.group ~= groups[id .. ":" .. j] then gOk = false end; if st.group ~= nil then gAny = true end end end
check(gOk and gAny, "Schritt-Gruppen gespeichert")
T.stream = {}
local evF = AKStateEvent.new(); evF:writeStream(1, nil)
local evG = AKStateEvent.emptyNew(); local gotF
local origF = AK.onStateReceived; AK.onStateReceived = function(e) gotF = e end
g_server = nil; evG:readStream(1, {getIsServer = function() return true end})
g_server = {}; g_server.broadcastEvent = function(self, e) table.insert(T.broadcasts, e) end
AK.onStateReceived = origF
local nOk = gotF ~= nil and #T.stream == 0 and gotF.factors[someKey] ~= nil and math.abs(gotF.factors[someKey] - someF) < 0.001
for i, c in ipairs(gotF and gotF.chains or {}) do for j, st in ipairs(c.steps) do if st.group ~= evF.chains[i].steps[j].group then nOk = false end end end
check(nOk, "Netzwerk: Zufallslohn und Gruppen kommen an")
-- old settings (0.1.1) get the new large range
T.files[sp] = {["auftragsketten#settingsVersion"] = 2, ["auftragsketten.settings.tierLargeSum"] = 40000, ["auftragsketten.settings.tierLargeMaxSum"] = 70000}
AK.loadSettings()
check(AK.settings.tierLargeSum == 50000 and AK.settings.tierLargeMaxSum == 67000 and AK.settings.tierProbLarge == 0.10, "Einstellungen 0.1.1: gross 50.000-67.000")
-- 0.3: vehicle as reward
g_currentMission.environment = {currentDay = 10, dayTime = 0}
AK.vehiclePool = nil
local pool = AK.getVehiclePool()
local hiddenIn = false
for _, v in ipairs(pool) do if v.item.xmlFilename == "hidden.xml" then hiddenIn = true end end
check(#pool == 15 and not hiddenIn, "Fahrzeug-Pool aus dem Shop, versteckte nicht (" .. #pool .. ")")
local pv = AK.pickVehicle({"mowMission"}, 20000)
check(pv ~= nil and pv.xml == "mower1.xml" and pv.name == "Krone EasyCut 320" and pv.price == 18000, "Maehen 20.000: Maehwerk 18.000 (" .. tostring(pv and pv.name) .. ")")
check(AK.pickVehicle({"mowMission"}, 5000) == nil, "nichts Passendes unter 60 % - kein Fahrzeug")
local pvh = AK.pickVehicle({"harvestMission"}, 120000)
check(pvh ~= nil and pvh.xml == "cutter.xml", "Ernten 120.000: Schneidwerk (" .. tostring(pvh and pvh.name) .. ")")
for _ = 1, 50 do local x = AK.pickVehicle({"plowMission", "sowMission"}, 80000); check(x ~= nil and x.price <= 80000 and x.price >= 48000 and (x.xml == "plow.xml" or x.xml == "seeder.xml"), "Kette Pfluegen/Saeen: passendes Geraet 60-100 %") end
check(AK.cfg("vehicleShare") == 0.20 and AK.cfg("vehicleMinValue") == 10000 and AK.cfg("vehicleMaxOffers") == 2, "Standard: 20 %, ab 10.000, hoechstens 2")
AK.vehicleRewards = {}
local hits = 0
for _ = 1, 20000 do if AK.rollVehicle(20000) then hits = hits + 1 end end
check(math.abs(hits / 20000 - 0.20) < 0.015, string.format("Wurf Geld/Fahrzeug 80/20 (%.1f %%)", hits / 200))
local low = 0
for _ = 1, 2000 do if AK.rollVehicle(9000) then low = low + 1 end end
check(low == 0, "unter 10.000 nie ein Fahrzeug")
-- even spread: kinds offered often get a smaller chance, every contract is still drawn on its own
AK.vehicleStats = {}
local savedMax = AK.settings.vehicleMaxOffers
AK.settings.vehicleMaxOffers = 1000
local feed = {mowMission = 70, harvestMission = 20, plowMission = 10}
local got = {mowMission = 0, harvestMission = 0, plowMission = 0}
local seq, maxRun, run1, last = {}, 0, 0, nil
for round = 1, 300 do
    for kind, n in pairs(feed) do
        for _ = 1, n do
            if AK.rollVehicle(20000, kind) then
                got[kind] = got[kind] + 1
                AK.getVehicleStat(kind).vehicles = AK.getVehicleStat(kind).vehicles + 1
                if kind == last then run1 = run1 + 1 else run1 = 1; last = kind end
                maxRun = math.max(maxRun, run1)
            end
        end
    end
end
local totalGot = got.mowMission + got.harvestMission + got.plowMission
realPrintFn(string.format("  Fahrzeuge je Art bei 70/20/10 %% Auftraegen: Maehen %d, Ernten %d, Pfluegen %d (gesamt %.1f %%)",
    got.mowMission, got.harvestMission, got.plowMission, totalGot / 300))
check(math.abs(got.mowMission / totalGot - 1 / 3) < 0.05 and math.abs(got.plowMission / totalGot - 1 / 3) < 0.05, "Fahrzeuge gleichmaessig ueber die Auftragsarten")
check(math.abs(totalGot / 30000 - 0.20) < 0.02, "insgesamt weiter ca. 20 %")
check(maxRun >= 3, "gleiche Art mehrmals hintereinander bleibt moeglich (laengste Folge " .. maxRun .. ")")
local counter = AK.getVehicleCounter()
check(string.find(counter, "Mähen " .. got.mowMission .. "/21000", 1, true) ~= nil, "Zaehler: " .. counter)
AK.settings.vehicleMaxOffers = savedMax
AK.vehicleStats = {}
-- new contracts get a vehicle (share 100 % for the test), at most 2 offers
AK.settings.vehicleShare = 1
-- the small test map: free the fields of offered chains (4 big contracts at a time take most of them)
AK.settings.offerMulti, AK.settings.offerPrep, AK.settings.offerSeason, AK.settings.offerBale = 0, 0, 0, 0
for _, id in ipairs({unpack(AK.chainOrder)}) do
    local c = AK.chains[id]
    if c.status == "offer" then
        for _, st in ipairs(c.steps) do local m = missionOf(st); if m ~= nil and st.state == "offered" then m:delete() end end
        AK.removeChain(id)
    end
end
for _, m in ipairs(g_missionManager.missions) do if m.status == MissionStatus.CREATED and AK.getEntry(m) == nil then m:delete() end end
local evenBefore = AK.settings.vehicleEven
AK.settings.vehicleEven = false -- share 100 %: no weighting by kind, independent of the draw order
for _ = 1, 30 do g_missionManager:generateMission(); g_missionManager:updateMissions() end
AK.settings.vehicleEven = evenBefore
local vOffers, vOk = 0, true
for _, m in ipairs(g_missionManager.missions) do
    local v = AK.vehicleRewards[AK.getMissionKey(m) or ""]
    if v ~= nil and m.status == MissionStatus.CREATED then
        vOffers = vOffers + 1
        local val = m:getReward()
        if v.price > val or v.price < 0.6 * val then vOk = false end
        local fits = false
        local item = g_storeManager:getItemByXMLFilename(v.xml)
        for _, c in ipairs(AK.splitWords(AK.VEHICLE_CATEGORIES[m.type.name])) do if item.categoryNames[1] == c then fits = true end end
        if not fits then vOk = false end
    end
end
realPrintFn("  Fahrzeug-Angebote: " .. vOffers)
check(vOffers >= 1 and vOffers <= 2, "Fahrzeug-Angebote 1-2 (" .. vOffers .. ")")
check(vOk, "Fahrzeug passt zur Auftragsart und kostet 60-100 % des Lohns")
-- single contract: vehicle instead of the reward
local vm = nil
for _, m in ipairs(g_missionManager.missions) do if m.status == MissionStatus.CREATED and AK.vehicleRewards[AK.getMissionKey(m) or ""] ~= nil then vm = m break end end
check(vm ~= nil, "Auftrag mit Fahrzeug vorhanden")
if vm ~= nil then
    local v = AK.vehicleRewards[AK.getMissionKey(vm)]
    check(string.find((vm:getTitle():gsub("^%[Top%] ", "")), "^%[Fahrzeug%]") ~= nil, "Titel zeigt [Fahrzeug]: " .. vm:getTitle())
    local dv, dw = nil, nil
    for _, d in ipairs(vm:getDetails()) do if d.title == "Belohnung" then dv = d.value end; if d.title == "Fahrzeugwert" then dw = d.value end; check(string.len(d.value) <= 24, "Detail kurz genug: " .. d.value) end
    check(dv ~= nil and dw ~= nil, "Details zeigen Fahrzeug und Wert: " .. tostring(dv) .. " / " .. tostring(dw))
    T.spawned = {}
    local m7 = moneySum(7)
    g_missionManager:startMission(vm, 7, false)
    finishAndDismiss(vm)
    check(#T.spawned == 0, "Fahrzeug nicht mitten im Abrechnen erzeugt")
    T.listener:update(1)
    check(moneySum(7) == m7, "kein Geld, wenn es ein Fahrzeug gibt")
    check(#T.spawned == 1 and T.spawned[1].ownerSetAgain == 7, "naechster Takt: Fahrzeug da, Besitzer noch einmal gesetzt")
    check(#T.spawned == 1 and T.spawned[1].xml == v.xml and T.spawned[1].farmId == 7 and T.spawned[1].state == VehiclePropertyState.OWNED, "Fahrzeug gehoert dem Hof")
    check(#AK.pendingVehicles == 0, "nichts mehr offen")
end
-- spawn place blocked: retry, after 24 h money instead
T.spawned = {}
T.spawnBlocked = true
local m8 = moneySum(8)
AK.giveVehicle(8, {xml = "plow.xml", name = "Lemken Servo 6", price = 30000}, 31000)
check(#AK.pendingVehicles == 1 and #T.spawned == 0, "Platz belegt: Fahrzeug wartet")
T.listener:update(3000)
check(#AK.pendingVehicles == 1, "wartet weiter")
-- save / load keeps a waiting vehicle
FSCareerMissionInfo.saveToXMLFile()
AK.pendingVehicles = {}
AK.load()
check(#AK.pendingVehicles == 1 and AK.pendingVehicles[1].money == 31000 and AK.pendingVehicles[1].farmId == 8, "wartendes Fahrzeug gespeichert")
g_currentMission.environment.currentDay = 12
AK.processVehicles()
check(#AK.pendingVehicles == 0 and moneySum(8) - m8 == 31000 and #T.spawned == 0, "nach 24 h Geld statt Fahrzeug")
T.spawnBlocked = false
-- chain: the vehicle replaces the whole pay (steps + bonus)
local fc = {id = 777, kind = "prep", farmId = 9, tier = "large", bonusPercent = 50, status = "done", steps = {{state = "done", reward = 40000}},
    vehicle = {xml = "plow.xml", name = "Lemken Servo 6", price = 19000}, heldMoney = 40000}
local m9 = moneySum(9)
AK.payBonus(fc, true)
T.listener:update(1)
check(moneySum(9) == m9 and #T.spawned == 1 and T.spawned[1].xml == "plow.xml", "Kette: Fahrzeug statt Lohn und Bonus")
fc.heldMoney = 40000
AK.payBonus(fc, false)
check(moneySum(9) - m9 == 60000, "Kette vorzeitig beendet: zurueckgehaltener Lohn + Bonus")
-- whole flow: a big contract with a vehicle pays no step money, the vehicle comes at the end
local function vehicleMulti(farmId)
    -- small test map: free the fields and accept any size here
    for _, m in ipairs({unpack(g_missionManager.missions)}) do if m.status == MissionStatus.CREATED and AK.getEntry(m) == nil then m:delete() end end
    local origTA = AK.isTierAccepted
    AK.isTierAccepted = function() return true end
    local c = nil
    for _ = 1, 10 do if c == nil then c = AK.generateMulti("large") end end
    AK.isTierAccepted = origTA
    if c ~= nil then
        c.vehicle = {xml = "plow.xml", name = "Lemken Servo 6", price = 19000}
        g_missionManager:startMission(missionOf(c.steps[1]), farmId, false)
        run(5000)
    end
    return c
end
-- collecting the one entry collects every finished field; paid once: all fields + bonus
do
    local gc = nil
    for _, m in ipairs({unpack(g_missionManager.missions)}) do if m.status == MissionStatus.CREATED and AK.getEntry(m) == nil then m:delete() end end
    local oTA = AK.isTierAccepted
    AK.isTierAccepted = function() return true end
    for _ = 1, 10 do if gc == nil then gc = AK.generateMulti("large") end end
    AK.isTierAccepted = oTA
    check(gc ~= nil, "Grossauftrag fuer das gemeinsame Abrechnen")
    if gc ~= nil then
        gc.vehicle = nil
        g_missionManager:startMission(missionOf(gc.steps[1]), 14, false)
        run(5000)
        check(menuCount(14, gc) == 1, "laufender Grossauftrag: ein Eintrag")
        local ms, sum = {}, 0
        for _, st in ipairs(gc.steps) do local m = missionOf(st); table.insert(ms, m); sum = sum + m:getReward() end
        T.broadcasts = {}
        ms[1]:finish(MissionFinishState.SUCCESS)
        local note = nil
        for _, ev in ipairs(T.broadcasts) do if ev.key == "ak_notify_fieldNext" then note = ev end end
        check(note ~= nil and note.farmId == 14 and note.args[2] == tostring(gc.steps[1].fieldId) and note.args[3] == tostring(gc.steps[2].fieldId),
            "Meldung: Feld fertig - weiter zu Feld " .. (note ~= nil and AK.text("ak_notify_fieldNext", note.args[1], note.args[2], note.args[3], note.args[4]) or "fehlt"))
        local prog = {}
        for _, d in ipairs(ms[1]:getDetails()) do if string.find(d.title, "^Feld %d") then table.insert(prog, d.value) end end
        check(#prog == #gc.steps and prog[1] == "fertig", "Details: Fortschritt je Feld (" .. table.concat(prog, ", ") .. ")")
        T.menuFarm = 14
        setmetatable({}, {__index = InGameMenuContractsFrame}):updateList()
        local lead = nil
        for _, m in ipairs(T.menuList) do if AK.getEntry(m) == gc then lead = m end end
        check(lead ~= nil and lead.status == MissionStatus.RUNNING, "solange ein Feld laeuft, zeigt der Eintrag das laufende Feld")
        local b14 = moneySum(14)
        for i = 2, #ms do ms[i]:finish(MissionFinishState.SUCCESS) end
        run(3000)
        check(menuCount(14, gc) == 1, "alles fertig: ein Eintrag zum Abrechnen")
        ms[1]:dismiss(); ms[1]:delete()
        local left = 0
        for i = 2, #ms do if ms[i].status ~= MissionStatus.DISMISSED then left = left + 1 end end
        check(left == 0, "ein Mal abrechnen rechnet alle Felder ab")
        run(3000)
        local bonus = AK.calcBonus(gc, sum)
        check(math.abs(moneySum(14) - b14 - sum - bonus) < 1, string.format("gezahlt: alle Felder + Bonus (%d von %d)", moneySum(14) - b14, sum + bonus))
    end
end
T.spawned = {}
local vc = vehicleMulti(11)
check(vc ~= nil, "Grossauftrag fuer den Fahrzeug-Ablauf")
if vc ~= nil then
    local vm1 = missionOf(vc.steps[1])
    T.cellMission = vm1
    setmetatable({}, {__index = InGameMenuContractsFrame}):populateCellForItemInSection(nil, 1, 1, nil)
    check(T.cellReward == 19000, "Liste zeigt bei Fahrzeug den Fahrzeugwert (" .. tostring(T.cellReward) .. ")")
    local vt = nil
    for _, d in ipairs(vm1:getDetails()) do if string.find(d.title, "^Fahrzeug f") then vt = d.title end end
    check(vt == "Fahrzeug für alle " .. #vc.steps .. " Felder", "Details: ein Fahrzeug fuer alle Felder: " .. tostring(vt))
    local b11 = moneySum(11)
    for _, st in ipairs(vc.steps) do finishAndDismiss(missionOf(st)) end
    run(3000)
    check(moneySum(11) == b11 and #T.spawned == 1, string.format("Grossauftrag: nur Fahrzeug, kein Geld (%d)", moneySum(11) - b11))
end
-- the last field finished but not yet collected when the chain is done: still no money
local vc3 = vehicleMulti(13)
check(vc3 ~= nil, "Grossauftrag 2 fuer den Fahrzeug-Ablauf")
if vc3 ~= nil then
    local b13 = moneySum(13)
    local ms = {}
    for _, st in ipairs(vc3.steps) do table.insert(ms, missionOf(st)) end
    for _, m in ipairs(ms) do m:finish(MissionFinishState.SUCCESS) end
    for _, m in ipairs(ms) do m:dismiss(); m:delete() end
    run(3000)
    check(moneySum(13) == b13, "fertig, dann abgerechnet: kein Geld neben dem Fahrzeug")
end
-- a field fails: the held step money is paid, no vehicle
T.spawned = {}
local vc2 = vehicleMulti(12)
check(vc2 ~= nil, "Grossauftrag 3 fuer den Fahrzeug-Ablauf")
if vc2 ~= nil then
    local b12 = moneySum(12)
    local m1 = missionOf(vc2.steps[1])
    local r1 = m1:getReward()
    finishAndDismiss(m1)
    check(moneySum(12) == b12, "erstes Feld: Lohn zurueckgehalten")
    finishAndDismiss(missionOf(vc2.steps[2]), MissionFinishState.FAILED)
    run(3000)
    check(math.abs(moneySum(12) - b12 - r1) < 1 and #T.spawned == 0, string.format("Feld gescheitert: zurueckgehaltener Lohn gezahlt (%d von %d)", moneySum(12) - b12, r1))
end
local cc = nil
for _, kind in ipairs({"prep", "bale", "season"}) do if cc == nil then cc = AK.generateSequential(kind, "medium", 1) end end
if cc ~= nil then
    local payEst = cc.estSum + AK.calcBonus(cc, cc.estSum)
    check(cc.vehicle == nil or (cc.vehicle.price <= payEst and cc.vehicle.price >= 0.6 * payEst), "Ketten-Fahrzeug hoechstens so viel wie Lohn + Bonus")
end
AK.settings.vehicleShare = probSave and 0.20 or 0.20
-- network and save keep the vehicle rewards
local vk, vv = next(AK.vehicleRewards)
local chainV = nil
for _, id in ipairs(AK.chainOrder) do if AK.chains[id].vehicle ~= nil then chainV = AK.chains[id] end end
if chainV == nil and #AK.chainOrder > 0 then chainV = AK.chains[AK.chainOrder[1]]; chainV.vehicle = {xml = "seeder.xml", name = "Lemken Solitair", price = 70000} end
T.stream = {}
local evV = AKStateEvent.new(); evV:writeStream(1, nil)
local evW = AKStateEvent.emptyNew(); local gotV
local origV = AK.onStateReceived; AK.onStateReceived = function(e) gotV = e end
g_server = nil; evW:readStream(1, {getIsServer = function() return true end})
g_server = {}; g_server.broadcastEvent = function(self, e) table.insert(T.broadcasts, e) end
AK.onStateReceived = origV
local gotChainV = nil
for _, c in ipairs(gotV and gotV.chains or {}) do if c.id == chainV.id then gotChainV = c.vehicle end end
check(gotV ~= nil and #T.stream == 0 and (vk == nil or gotV.vehicleRewards[vk].name == vv.name) and gotChainV ~= nil and gotChainV.price == chainV.vehicle.price, "Netzwerk: Fahrzeug-Belohnungen kommen an")
FSCareerMissionInfo.saveToXMLFile()
local nBefore = 0 for _ in pairs(AK.vehicleRewards) do nBefore = nBefore + 1 end
AK.vehicleRewards = {}; AK.chains = {}; AK.chainOrder = {}; AK.rebuildIndex()
AK.load()
local nAfter = 0 for _ in pairs(AK.vehicleRewards) do nAfter = nAfter + 1 end
local statsOk = AK.vehicleStats.mowMission == nil or AK.vehicleStats.mowMission.offers > 0
check(statsOk and nAfter == nBefore and AK.chains[chainV.id] ~= nil and AK.chains[chainV.id].vehicle ~= nil and AK.chains[chainV.id].vehicle.xml == chainV.vehicle.xml, "Fahrzeug-Belohnungen gespeichert")
AK.vehicleStats = {mowMission = {offers = 14, vehicles = 3, given = 2}, chain = {offers = 5, vehicles = 1, given = 0}}
FSCareerMissionInfo.saveToXMLFile()
AK.vehicleStats = {}
AK.load()
check(AK.vehicleStats.mowMission ~= nil and AK.vehicleStats.mowMission.offers == 14 and AK.vehicleStats.mowMission.given == 2 and AK.vehicleStats.chain.vehicles == 1, "Fahrzeug-Zaehler gespeichert")
check(AK:consoleVehicles() == "Fahrzeug-Zaehler (Angebote/moegliche Auftraege, geliefert): Kette 1/5 (0), Mähen 3/14 (2)", "Konsole akVehicles: " .. AK:consoleVehicles())

-- contracts list is only reloaded while the contracts page is open
do
    local calls = 0
    local page = {updateList = function() calls = calls + 1 end}
    g_inGameMenu = {pageContracts = page, currentPage = {}, getIsOpen = function() return true end}
    AK.refreshContractsMenu()
    check(calls == 0, "andere Menue-Seite offen: Auftragsliste nicht neu geladen")
    g_inGameMenu.currentPage = page
    AK.refreshContractsMenu()
    check(calls == 1, "Auftragsseite offen: Liste neu geladen")
    g_inGameMenu.getIsOpen = function() return false end
    AK.refreshContractsMenu()
    check(calls == 1, "Menue zu: nicht neu geladen")
    g_inGameMenu = nil
end

---------------------------------------------------------------------------------------------------
-- 0.4.0
---------------------------------------------------------------------------------------------------
local function wipe()
    AK.settings.offerMulti, AK.settings.offerPrep, AK.settings.offerSeason, AK.settings.offerBale = 0, 0, 0, 0
    AK.settings.vehicleReward = false
    AK.settings.multiMinFieldHa = 0.5
    for _, m in ipairs({unpack(g_missionManager.missions)}) do m:delete() end
    AK.chains = {}; AK.chainOrder = {}; AK.vehicleRewards = {}; AK.pendingVehicles = {}
    AK.rebuildIndex()
    g_fieldManager.fields = {}
    for i = 1, 6 do
        local f = Field.new(i, i * 100, 0, 6, false)
        f.state.plowed = false
        g_fieldManager.fields[i] = f
    end
    g_currentMission.environment.dayTime = 0
end
local function lastNote(key)
    local n = nil
    for _, ev in ipairs(T.broadcasts) do if ev.key == key then n = ev end end
    return n
end
local function shown(ev)
    T.notifications = {}
    g_currentMission.farmId = ev.farmId
    AK.showNotification(ev.farmId, ev.key, ev.args)
    g_currentMission.farmId = 1
    return T.notifications[1]
end

-- ak-1: an expired follow-up offer does not break the chain
wipe()
local c1 = AK.generateSequential("prep", "medium", 1) or AK.generateSequential("prep", "large", 1) or AK.generateSequential("prep", "small", 1)
check(c1 ~= nil, "ak-1: Kette erzeugt")
if c1 ~= nil then
    local m = missionOf(c1.steps[AK.getGroupParts(c1, c1.current)[1]])
    g_missionManager:startMission(m, 3, false)
    finishAndDismiss(m)
    run(3000); hour(1); run(3000)
    local i = AK.getGroupParts(c1, c1.current)[1]
    check(c1.steps[i].state == "offered", "ak-1: Folgeschritt angeboten (" .. c1.steps[i].state .. ")")
    hour(10)
    check((c1.waitHours or 0) >= 10, "ak-1: Wartestunden zaehlen beim offenen Angebot")
    local before = c1.waitHours
    missionOf(c1.steps[i]):delete()
    run(2500)
    check(c1.status == "active" and c1.steps[i].state == "waiting", "ak-1: verfallenes Angebot - Kette bleibt aktiv (" .. c1.status .. ")")
    hour(1); run(3000)
    check(c1.steps[i].state == "offered" and c1.waitHours >= before, "ak-1: neu angeboten, Wartezeit bleibt (" .. tostring(c1.waitHours) .. ")")
    hour(AK.cfg("waitPrepHours"))
    local m3 = moneySum(3)
    missionOf(c1.steps[i]):delete()
    run(2500)
    check(c1.status == "ended", "ak-1: nach dem Wartelimit endet die Kette mit Bonus, nicht gescheitert (" .. c1.status .. ")")
    check(moneySum(3) >= m3, "ak-1: kein Abzug")
end

-- ak-2 / zusammen-1: vehicle chain finished, not collected, server restart: no money
wipe()
local function vehicleBig(farmId)
    local oTA = AK.isTierAccepted
    AK.isTierAccepted = function() return true end
    local c = AK.generateMulti("large")
    AK.isTierAccepted = oTA
    if c ~= nil then
        c.vehicle = {xml = "plow.xml", name = "Lemken Servo 6", price = 19000}
        g_missionManager:startMission(missionOf(c.steps[1]), farmId, false)
        run(5000)
    end
    return c
end
local vb = vehicleBig(20)
check(vb ~= nil, "ak-2: Grossauftrag mit Fahrzeug")
if vb ~= nil then
    local ms = {}
    for _, st in ipairs(vb.steps) do table.insert(ms, missionOf(st)) end
    for _, m in ipairs(ms) do m:finish(MissionFinishState.SUCCESS) end
    local details = ms[1]:getFinishedDetails()
    check(details[1].title == "Lohn" and details[1].value == "als Fahrzeug", "ak-4: Abrechnung nennt das Fahrzeug")
    check(ms[1]:getActualReward() == 0, "ak-4: kein Geld angezeigt")
    FSCareerMissionInfo.saveToXMLFile()
    AK.chains = {}; AK.chainOrder = {}; AK.rebuildIndex()
    for _, m in ipairs(ms) do m.akNoReward = nil end
    AK.load()
    local b = moneySum(20)
    for _, m in ipairs(ms) do if m.status == MissionStatus.FINISHED then m:dismiss(); m:delete() end end
    check(moneySum(20) == b, "ak-2: nach Neustart kein Geld neben dem Fahrzeug (" .. (moneySum(20) - b) .. ")")
    -- a new contract on the same field pays again, even while the old chain still exists
    local c = AK.getEntry(ms[1])
    local fake = setmetatable({uniqueId = "neu", finishState = MissionFinishState.SUCCESS}, {__index = ms[1]})
    check(not AK.isPaidAsVehicle(fake), "zusammen-1: neuer Auftrag auf dem Feld bekommt Geld")
    -- akp-1: a new contract of the same type on the same field does not keep the finished chain alive
    check(c ~= nil, "akp-1: Kette noch da")
    if c ~= nil then
        local find = AK.findMission
        AK.findMission = function() return fake end
        AK.maintain()
        AK.findMission = find
        check(AK.chains[c.id] == nil, "akp-1: fertige Fahrzeug-Kette wird entfernt")
    end
end
-- 0.3.x savegame (no marks): a done vehicle chain is marked after loading
wipe()
local vo = vehicleBig(21)
if vo ~= nil then
    local ms = {}
    for _, st in ipairs(vo.steps) do table.insert(ms, missionOf(st)) end
    for _, m in ipairs(ms) do m:finish(MissionFinishState.SUCCESS) end
    vo.noRewardMarked = nil
    for i, m in ipairs(ms) do m.akNoReward = nil; vo.steps[i].noRewardId = nil end
    run(2500)
    check(ms[1].akNoReward and vo.steps[1].noRewardId == ms[1]:getUniqueId(), "ak-2: alter Spielstand wird nachgemerkt")
end

-- ak-3: only fields of the same size class share leased vehicles
local function sized(size) return {type = {name = "plowMission"}, getVehicleSize = function() return size end} end
check(AK.getWorkKey(sized("small")) ~= AK.getWorkKey(sized("large")), "ak-3: Feldgroesse unterscheidet")

-- ak-4 on a player's PC: from the chain data alone
do
    local st = {type = "plowMission", fieldId = 1, state = "done"}
    AK.chains = {[1] = {id = 1, kind = "multi", status = "done", vehicle = {name = "x", price = 1}, steps = {st}}}
    AK.chainOrder = {1}; AK.rebuildIndex()
    local m = {type = {name = "plowMission"}, field = g_fieldManager:getFieldById(1), finishState = MissionFinishState.SUCCESS}
    local srv = g_server
    g_server = nil
    check(AK.isPaidAsVehicle(m), "ak-4: Mitspieler-PC erkennt Fahrzeug-Lohn")
    AK.chains[1].status = "ended"
    check(not AK.isPaidAsVehicle(m), "ak-4: beendete Kette zahlt Geld")
    g_server = srv
    AK.chains = {}; AK.chainOrder = {}; AK.rebuildIndex()
end

-- ak-5: reward floor and factor classes reach the players
do
    local keep = {AK.settings.rewardFloor, AK.settings.rewardFloorExp, AK.settings.rndGoodMin, AK.settings.rndTopMin}
    AK.settings.rewardFloor, AK.settings.rewardFloorExp, AK.settings.rndGoodMin, AK.settings.rndTopMin = 3000, 0.6, 1.2, 1.4
    T.stream = {}
    local ev = AKStateEvent.new(); ev:writeStream(1, nil)
    local r = AKStateEvent.emptyNew()
    local srv, oldSettings = g_server, AK.settings
    g_server = nil
    r:readStream(1, {getIsServer = function() return true end})
    check(#T.stream == 0 and AK.settings.rewardFloor == 3000 and AK.settings.rewardFloorExp == 0.6 and AK.settings.rndGoodMin == 1.2 and AK.settings.rndTopMin == 1.4,
        "ak-5: Mindestlohn und Stufen beim Mitspieler")
    g_server, AK.settings = srv, oldSettings
    AK.settings.rewardFloor, AK.settings.rewardFloorExp, AK.settings.rndGoodMin, AK.settings.rndTopMin = unpack(keep)
end

-- zusammen-4: a role that forbids the vehicle gets money instead
wipe()
T.spawned = {}
local role = {}
ServerRulesRoles = {getRoleOfFarm = function(f) if f == 22 then return role end end, canBuy = function() return false end, getMode = function() return "block" end}
local b22 = moneySum(22)
AK.giveVehicle(22, {xml = "harvester.xml", name = "Claas Lexion", price = 700000}, 5000)
AK.processVehicles()
check(#T.spawned == 0 and moneySum(22) - b22 == 5000 and #AK.pendingVehicles == 0, "zusammen-4: gesperrtes Fahrzeug - Geld statt Fahrzeug")
AK.giveVehicle(23, {xml = "plow.xml", name = "Lemken Servo 6", price = 30000}, 5000)
AK.processVehicles()
check(#T.spawned == 1, "zusammen-4: ohne Rolle wird geliefert")
ServerRulesRoles = nil
-- akp-2: roles reached through the mod environment; loaded but unreadable = one warning
do
    FS25_ServerRules = {ServerRulesRoles = {getRoleOfFarm = function() return "r" end, canBuy = function() return false end, getMode = function() return "block" end}}
    check(not AK.rulesAllowVehicle(22, {}), "akp-2: Rollen ueber die Mod-Umgebung")
    FS25_ServerRules = nil
    local keep, n = g_modIsLoaded, #T.log
    g_modIsLoaded = {FS25_ServerRules = true}
    AK.rulesWarned = nil
    check(AK.rulesAllowVehicle(22, {}) and AK.rulesAllowVehicle(22, {}), "akp-2: nicht lesbar = liefern")
    local warned = 0
    for i = n + 1, #T.log do if string.find(T.log[i], "Kaufregeln sind nicht lesbar", 1, true) then warned = warned + 1 end end
    check(warned == 1, "akp-2: genau eine Warnung (" .. warned .. ")")
    g_modIsLoaded = keep
end

-- names, parallel hint, short accept message, details on top
wipe()
g_missionManager:generateMission(); g_missionManager:updateMissions()
local nm = g_missionManager.missions[1]
T.broadcasts = {}
MissionStartEvent.run({mission = nm, farmId = 5}, T.connection("Ben"))
local ev = lastNote("ak_notify_takenContract")
check(ev ~= nil and ev.farmId == 5 and shown(ev) == "Ben hat angenommen: " .. AK.text("ak_type_" .. nm.type.name) .. ", Feld " .. nm.field.id,
    "Meldung: wer hat angenommen (" .. tostring(ev and shown(ev)) .. ")")
nm:finish(MissionFinishState.SUCCESS)
MissionDismissEvent.run({mission = nm}, T.connection("Ute"))
ev = lastNote("ak_notify_collectedContract")
check(ev ~= nil and string.find(shown(ev), "^Ute hat abgerechnet: ") ~= nil, "Meldung: wer hat abgerechnet")
check(AK.actor == nil, "Name nur waehrend der Anfrage bekannt")
wipe()
local oTA = AK.isTierAccepted
AK.isTierAccepted = function() return true end
local gm = AK.generateMulti("large")
AK.isTierAccepted = oTA
check(gm ~= nil, "Grossauftrag fuer Meldungen")
if gm ~= nil then
    local first = missionOf(gm.steps[1])
    local d = first:getDetails()
    check(d[1].title == "Großauftrag" and d[2].value == "1 Feld = alle Felder" and d[3].title == "Felder" and string.find(d[4].title, "^Bonus") ~= nil,
        "Details: Kette ganz oben (" .. d[1].title .. ", " .. d[2].title .. ", " .. d[3].title .. ", " .. d[4].title .. ")")
    T.broadcasts = {}
    MissionStartEvent.run({mission = first, farmId = 6}, T.connection("Ben"))
    ev = lastNote("ak_notify_acceptedBy")
    check(ev ~= nil and shown(ev) == "Ben hat angenommen: " .. AK.getChainName(gm), "Meldung Grossauftrag ohne doppelte Schrittzahl")
    check(lastNote("ak_notify_parallel") ~= nil, "Hinweis: parallel arbeiten")
    T.broadcasts = {}
    run(5000)
    check(lastNote("ak_notify_takenContract") == nil and lastNote("ak_notify_acceptedBy") == nil, "automatisch gestartete Felder: keine weiteren Meldungen")
    local ms = {}
    for _, st in ipairs(gm.steps) do table.insert(ms, missionOf(st)) end
    ms[1]:finish(MissionFinishState.SUCCESS)
    d = ms[2]:getDetails()
    check(d[1].title == "Fortschritt" and d[1].value == "1 von " .. #ms .. " Feldern fertig", "Details: Fortschritt (" .. tostring(d[1].value) .. ")")
    for i = 2, #ms do ms[i]:finish(MissionFinishState.SUCCESS) end
    T.broadcasts = {}
    MissionDismissEvent.run({mission = ms[1]}, T.connection("Ute"))
    local count = 0
    for _, e in ipairs(T.broadcasts) do if e.key == "ak_notify_collectedChain" or e.key == "ak_notify_collectedContract" then count = count + 1 end end
    check(count == 1, "Grossauftrag abgerechnet: eine Meldung (" .. count .. ")")
end
wipe()
local c2 = AK.generateSequential("prep", "medium", 1) or AK.generateSequential("prep", "large", 1) or AK.generateSequential("prep", "small", 1)
if c2 ~= nil then
    local m = missionOf(c2.steps[AK.getGroupParts(c2, c2.current)[1]])
    g_missionManager:startMission(m, 6, false)
    local d = m:getDetails()
    check(d[1].title == "Fortschritt" and string.find(d[1].value, "^0 von %d Schritten$") ~= nil, "Details Kette: Fortschritt " .. tostring(d[1].value))
    for _, row in ipairs(d) do check(string.len(row.value) <= 24, "Detail kurz genug: " .. row.value) end
end

-- grass chain to the end; the game allows tedding and wrapping only on standing grass (seen on 2026-12-24: the
-- chain never got past mowing), and a season chain without straw pays right after the harvest
do
    AK.settings.offerMulti, AK.settings.offerPrep, AK.settings.offerSeason, AK.settings.offerBale = 0, 0, 0, 0
    local function chainOn(kind, setup)
        local f = Field.new(kind == "bale" and 9911 or 9912, 5000, 5000, 6, false)
        setup(f)
        local all = g_fieldManager.fields
        g_fieldManager.fields = {f}
        local c
        for _ = 1, 40 do if c == nil then c = AK.generateSequential(kind, "small", 1) or AK.generateSequential(kind, "medium", 1) end end
        return c, f, function() g_fieldManager.fields = all end
    end
    wipe()
    local c, f, back = chainOn("bale", function(f) f.state.grass = true end)
    check(c ~= nil and #c.steps == 3, "Graskette: 3 Schritte")
    local names = {}
    for _ = 1, 3 do
        local m = c ~= nil and missionOf(c.steps[c.current]) or nil
        if m ~= nil then
            names[#names + 1] = m.type.name
            check(g_missionManager:startMission(m, 7, false) == MissionStartState.OK, "Graskette: Schritt angenommen " .. m.type.name)
            finishAndDismiss(m); run(3000)
        end
    end
    check(table.concat(names, " ") == "mowMission tedderMission baleWrapMission", "Graskette laeuft durch: " .. table.concat(names, " "))
    check(c ~= nil and c.status == "done" and f:getFieldState().growthState == 5, "Graskette fertig, Feldzustand unveraendert")
    -- an old chain (0.4.0) with the impossible baling step goes on with wrapping
    f.state.mowed = false; f:updateState()
    local old = nil
    for _ = 1, 40 do old = old or AK.generateSequential("bale", "small", 1) or AK.generateSequential("bale", "medium", 1) end
    if old ~= nil then
        table.insert(old.steps, 3, {types = {"baleMission"}, fieldId = f.id, group = 3, optional = false, state = "pending", reward = 0})
        old.steps[4].group = 4
        for _, st in ipairs(old.steps) do AK.fixOldStep(old.kind, st) end
        for _ = 1, 3 do local m = missionOf(old.steps[old.current]); if m ~= nil then g_missionManager:startMission(m, 7, false); finishAndDismiss(m); run(3000) end end
        check(old.status == "done" and old.steps[3].state == "skipped", "alte Graskette geht weiter: " .. tostring(old.status) .. " " .. old.steps[3].state)
    end
    check(old ~= nil, "alte Graskette erzeugt")
    back()
    wipe()
    c, f, back = chainOn("season", function(f) f.state.plowed = true; f.state.fruit = 3; f.state.fertilized = true end)
    if c ~= nil then
        local m = missionOf(c.steps[c.current])
        g_missionManager:startMission(m, 7, false); finishAndDismiss(m); run(3000)
        f.state.ripe = true; f.state.fertilized = true; hour(14)
        m = missionOf(c.steps[c.current])
        for _ = 1, 3 do if m ~= nil and m.type.name ~= "harvestMission" then g_missionManager:startMission(m, 7, false); finishAndDismiss(m); run(3000); hour(14); m = missionOf(c.steps[c.current]) end end
        check(m ~= nil and m.type.name == "harvestMission", "Saison Kartoffeln: Ernte")
        if m ~= nil then g_missionManager:startMission(m, 7, false); finishAndDismiss(m); run(3000); run(31000) end
        check(c.status == "done", "Saison ohne Stroh: Bonus sofort, kein Warten")
    end
    check(c ~= nil, "Saison Kartoffeln erzeugt")
    back()

    -- season on two fields up to the straw step (review of 2026-12-24)
    local function twoFields(fruitA, fruitB)
        wipe()
        local a, b = Field.new(9921, 5000, 5000, 4, false), Field.new(9922, 5050, 5000, 4, false)
        a.state.plowed, b.state.plowed = true, true
        local all = g_fieldManager.fields
        g_fieldManager.fields = {a, b}
        local c = nil
        for _ = 1, 40 do c = c or AK.generateSequential("season", "large", 2) end -- 2 x 4 ha is always "large"
        if c == nil or #c.steps ~= 10 then g_fieldManager.fields = all; return nil end
        local same = a.plannedFruitTypeIndex == b.plannedFruitTypeIndex and a.plannedFruitTypeIndex ~= 0
        for _, i in ipairs(AK.getGroupParts(c, 1)) do local m = missionOf(c.steps[i]); if m.status == MissionStatus.CREATED then g_missionManager:startMission(m, 8, false) end; finishAndDismiss(m) end
        run(3000)
        for _, st in ipairs(c.steps) do if st.group > 1 and st.group < 4 then st.state = "skipped" end end
        c.current = 4
        for _, m in ipairs({unpack(g_missionManager.missions)}) do if m.field == a or m.field == b then m:delete() end end
        for _, i in ipairs(AK.getGroupParts(c, 4)) do c.steps[i].state = "waiting" end
        a.state.ripe, b.state.ripe, a.state.fruit, b.state.fruit = true, true, fruitA, fruitB
        a:updateState(); b:updateState()
        hour(1)
        for _, i in ipairs(AK.getGroupParts(c, 4)) do local m = missionOf(c.steps[i]); if m ~= nil then if m.status == MissionStatus.CREATED then g_missionManager:startMission(m, 8, false) end; finishAndDismiss(m) end end
        run(3000)
        return c, same, function() g_fieldManager.fields = all end
    end
    local function straw(c) local l = {}; for _, i in ipairs(AK.getGroupParts(c, 5)) do l[#l + 1] = c.steps[i] end; return l end
    local c2, same, back2 = twoFields(1, 3)
    check(c2 ~= nil, "Saison auf 2 Feldern")
    if c2 ~= nil then
        check(same, "zwei Felder bekommen dieselbe Frucht")
        local p = straw(c2)
        check(c2.status == "active" and (p[1].state == "offered") ~= (p[2].state == "offered") and (p[1].state == "skipped" or p[2].state == "skipped"), "Stroh nur auf dem Weizenfeld: " .. p[1].state .. " " .. p[2].state)
        local m = missionOf(p[1].state == "offered" and p[1] or p[2])
        g_missionManager:startMission(m, 8, false); finishAndDismiss(m)
        check(c2.status == "done", "Bonus sofort nach dem einen Strohfeld")
        back2()
    end
    c2, same, back2 = twoFields(1, 1)
    if c2 ~= nil then
        local m = missionOf(straw(c2)[1])
        g_missionManager:startMission(m, 8, false)
        local before = moneySum(8)
        m:finish(MissionFinishState.FAILED)
        for _, st in ipairs(straw(c2)) do local x = missionOf(st); if x ~= nil and st.state ~= "skipped" then if x.status == MissionStatus.CREATED then g_missionManager:startMission(x, 8, false) end; finishAndDismiss(x) end end
        check(c2.status == "done" and moneySum(8) > before, "Stroh abgebrochen: Kette bleibt gueltig, Bonus kommt")
        back2()
    end
    c2, same, back2 = twoFields(1, 1)
    if c2 ~= nil then
        hour(AK.cfg("waitOptionalHours") - 1)
        check(c2.status == "active", "Strohangebot wartet zuerst")
        hour(2)
        local left = 0
        for _, m in ipairs(g_missionManager.missions) do if m.type.name == "baleMission" and m.status == MissionStatus.CREATED then left = left + 1 end end
        check(c2.status == "done" and left == 0, "Strohangebot nicht angenommen: nach der Frist kommt der Bonus")
        back2()
    end
    local st = {types = {"baleWrapMission"}, optional = true}
    AK.fixOldStep("bale", st)
    check(st.optional == false, "alte Graskette: Wickeln ist Pflicht")
    wipe()
end

-- sowing step on a field without a planned fruit (seen in the real game on 2026-12-24: the chain waited for ever)
do
    local env = g_currentMission.environment
    local oldPeriod = env.currentPeriod
    local f = Field.new(9901, 10, 10, 3, false)
    f.state.plowed = true
    env.currentPeriod = 7
    f.getFieldState = function() return {fruitTypeIndex = 0, lastFruitTypeIndex = 1} end
    for _ = 1, 10 do f.plannedFruitTypeIndex = 0; check(AK.planFruitForSowing(f) and f.plannedFruitTypeIndex == 2, "Saeen: leichte Frucht, nicht dieselbe wie davor") end
    env.currentPeriod = 1
    f.plannedFruitTypeIndex = 0
    check(AK.planFruitForSowing(f) and f.plannedFruitTypeIndex == 3, "Saeen: sonst die Frucht, die im Monat geht")
    env.currentPeriod = 5
    f.plannedFruitTypeIndex = 0
    check(not AK.planFruitForSowing(f) and f.plannedFruitTypeIndex == 0, "Saeen: nichts saebar, Feld bleibt")
    env.currentPeriod = 7
    f.plannedFruitTypeIndex = 3
    check(not AK.planFruitForSowing(f) and f.plannedFruitTypeIndex == 3, "Saeen: vorhandene Planung bleibt")
    env.currentPeriod = 2
    check(AK.planFruitForSowing(f) and f.plannedFruitTypeIndex == 2, "Saeen: Planung fuer eine andere Jahreszeit wird ersetzt")
    f.plannedFruitTypeIndex = 3
    f.state.sown = true
    check(AK.tryGenerateOnField("sowMission", f) == nil and f.plannedFruitTypeIndex == 3, "Saeen: ohne Auftrag kommt die alte Planung zurueck")
    f.state.sown = false
    env.currentPeriod = 7
    f.plannedFruitTypeIndex = 0
    f.state.sown = true
    check(AK.tryGenerateOnField("sowMission", f) == nil and f.plannedFruitTypeIndex == 0, "Saeen: ohne Auftrag wird die Planung zurueckgenommen")
    f.state.sown = false
    local m = AK.tryGenerateOnField("sowMission", f)
    check(m ~= nil and f.plannedFruitTypeIndex == 2, "Saeen: Auftrag auf Feld ohne Planung entsteht")
    if m ~= nil then m:delete() end
    env.currentPeriod = oldPeriod
end

local errors = 0
for _, l in ipairs(T.log) do if string.find(l, "Fehler") or string.find(l, "FEHLER") then errors = errors + 1; realPrintFn("  LOG: " .. l) end end
check(errors == 0, "keine Fehler im Log")

realPrintFn(string.format("Ergebnis: %d ok, %d Fehler", passes, fails))
return fails

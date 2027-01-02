-- Einstellungen, Einzelauftraege (Zufallslohn, Mindestlohn, Fahrzeuge, Groessen-Mix, Leihgeraete, Meldungen) und Angebote des Buchs
local AK, sim = Auftragsketten, T.sim
local check, finish = T.suite()
sim.neutral()
local SETTINGS = "/profile/modSettings/FS25_Auftragsketten/auftragsketten.xml"

---------------------------------------------------------------------------------------------------
-- Einstellungen: Vorgaben, alte Dateien
---------------------------------------------------------------------------------------------------
AK.loadSettings()
local s, file = AK.settings, T.files[SETTINGS]
check(file ~= nil and file["auftragsketten#settingsVersion"] == 11, "Einstellungsdatei geschrieben, Version 11")
for name, v in pairs({tierLargeMaxSum = 150000, bonusMax = 40000, offerEvening = 2, offerPrep = 2, offerSeason = 2, offerBale = 1, offerMulti = 3,
    maxActiveChainsPerFarm = 3, maxRunningSteps = 4, maxRunningServer = 14, stepMonths = 1, singleMonths = 1, offerMonths = 1, autoSettleHour = 23,
    npcGuard = true, bookCustomers = true, bookDelivery = true, bookShared = true}) do
    check(s[name] == v and file["auftragsketten.settings." .. name] == v, "Vorgabe " .. name)
end

-- Datei von 0.1.0: keine Version, alte Vorgaben
T.files[SETTINGS] = {["auftragsketten.settings.multiMaxFields"] = 3, ["auftragsketten.settings.multiMaxDistance"] = 800, ["auftragsketten.settings.bonusPercent"] = 25}
AK.loadSettings()
check(AK.settings.multiMaxFields == 4 and AK.settings.multiMaxDistance == 1500, "0.1.0: neue Vorgaben")
check(T.files[SETTINGS]["auftragsketten#settingsVersion"] == 11 and T.files[SETTINGS]["auftragsketten.settings.bonusLarge"] == 50, "Datei ergaenzt")
-- 0.1.1
T.files[SETTINGS] = {["auftragsketten#settingsVersion"] = 2, ["auftragsketten.settings.tierLargeSum"] = 40000, ["auftragsketten.settings.tierLargeMaxSum"] = 70000}
AK.loadSettings()
check(AK.settings.tierLargeSum == 50000 and AK.settings.tierLargeMaxSum == 150000, "0.1.1: Stufe gross")
-- 0.4.2: alte Vorgaben gehen mit, eigene Werte bleiben
T.files[SETTINGS] = {["auftragsketten#settingsVersion"] = 6, ["auftragsketten.settings.tierLargeMaxSum"] = 67000, ["auftragsketten.settings.offerMulti"] = 4,
    ["auftragsketten.settings.offerPrep"] = 1, ["auftragsketten.settings.offerSeason"] = 5, ["auftragsketten.settings.maxActiveChainsPerFarm"] = 2,
    ["auftragsketten.settings.bonusMax"] = 30000, ["auftragsketten.settings.waitHours"] = 48}
AK.loadSettings()
s = AK.settings
check(s.tierLargeMaxSum == 150000 and s.offerMulti == 3 and s.offerPrep == 2 and s.maxActiveChainsPerFarm == 3, "0.4.2: neue Zahlen")
check(s.offerSeason == 5 and s.bonusMax == 30000, "eigene Werte bleiben")
-- eigene Werte aus Version 7 bleiben
T.files[SETTINGS] = {["auftragsketten#settingsVersion"] = 7, ["auftragsketten.settings.offerMulti"] = 4, ["auftragsketten.settings.npcGuard"] = false}
AK.loadSettings()
check(AK.settings.offerMulti == 4 and AK.settings.npcGuard == false, "neue Datei: Werte wie eingetragen")
-- 0.12.0: zwei laufende Lieferungen waren die alte Vorgabe; eigene Werte bleiben, auch die aus 0.1.0
for _, case in ipairs({{old = 2, new = 3}, {old = 1, new = 1}, {old = 5, new = 5}}) do
    T.files[SETTINGS] = {["auftragsketten#settingsVersion"] = 9, ["auftragsketten.settings.maxActiveDeliveries"] = case.old,
        ["auftragsketten.settings.multiMaxFields"] = 3, ["auftragsketten.settings.multiMaxDistance"] = 800}
    AK.loadSettings()
    check(AK.settings.maxActiveDeliveries == case.new and T.files[SETTINGS]["auftragsketten.settings.maxActiveDeliveries"] == case.new,
        "0.12.0: laufende Lieferungen " .. case.old .. " wird " .. case.new)
    check(AK.settings.multiMaxFields == 3 and AK.settings.multiMaxDistance == 800, "0.12.0: eigene Feldwerte bleiben")
end
T.files[SETTINGS] = {["auftragsketten#settingsVersion"] = 10, ["auftragsketten.settings.maxActiveDeliveries"] = 2}
AK.loadSettings()
check(AK.settings.maxActiveDeliveries == 2, "neue Datei: zwei bleibt zwei")
T.files[SETTINGS] = nil

---------------------------------------------------------------------------------------------------
-- Zufallslohn, Mindestlohn
---------------------------------------------------------------------------------------------------
AK.loadSettings()
local cls, low, high = {normal = 0, good = 0, top = 0}, 9, 0
for _ = 1, 20000 do
    local f = AK.rollFactor()
    cls[AK.getFactorClass(f)] = cls[AK.getFactorClass(f)] + 1
    low, high = math.min(low, f), math.max(high, f)
end
check(math.abs(cls.normal / 20000 - 0.70) < 0.02 and math.abs(cls.good / 20000 - 0.20) < 0.02 and math.abs(cls.top / 20000 - 0.10) < 0.015, "Zufallslohn 70/20/10")
check(low >= 0.85 and high <= 1.60, "Zufallslohn 0,85 bis 1,60")
for ha, floor in pairs({[0.7] = 5000, [1] = 5000, [2] = 8123, [4] = 13195}) do
    check(math.abs(AK.getRewardFloor(ha) - floor) < 2, "Mindestlohn " .. ha .. " ha: " .. AK.getRewardFloor(ha))
end

---kleine Karte ohne Vertraege; gemischte Felder fuer Einzelauftraege
local function singles()
    sim.begin(6, {}, function()
        for i = 1, 24 do
            sim.field({id = i, ha = 0.5 + (i * 7) % 12, ripe = i <= 8, cut = i > 8 and i <= 14, grass = i > 14 and i <= 20, plowed = i > 20, fruit = 1})
        end
    end)
end

local function newMission(typeName, fieldId)
    local m = AK.generateOnField(typeName, AK.getFieldById(fieldId))
    g_missionManager:registerMission(m, g_missionManager:getMissionType(typeName))
    return m
end

T.fieldDelay = 3000
singles()
AK.settings.randomReward = true
local m = newMission("mowMission", 16)          -- 0,5 + 4 ha
local key = AK.getMissionKey(m)
check(AK.factors[key] ~= nil, "neuer Einzelauftrag hat einen Faktor")
AK.factors[key] = 1
local base = m:getReward()
check(base == math.max(1200 * AK.getAreaHa(m), AK.getRewardFloor(AK.getAreaHa(m))), "Lohn: Spiel oder Mindestlohn, " .. base)
AK.factors[key] = 1.5
check(math.abs(m:getReward() - base * 1.5) < 1, "Lohn mal Faktor")
g_missionManager:startMission(m, 1, false); sim.run(1000)
m:finish(MissionFinishState.SUCCESS); g_missionManager:dismissMission(m)
check(math.abs(sim.money(1) - base * 1.5) < 1, "genau der gezeigte Lohn")
sim.hour()
check(AK.factors[key] == nil, "Faktor wieder vergessen")
AK.settings.randomReward = false
m = newMission("mowMission", 17)
check(AK.factors[AK.getMissionKey(m)] == nil and m:getReward() == math.max(1200 * AK.getAreaHa(m), AK.getRewardFloor(AK.getAreaHa(m))), "Zufall aus: Faktor 1")

---------------------------------------------------------------------------------------------------
-- Groessen-Mix der Einzelauftraege
---------------------------------------------------------------------------------------------------
singles()
for _, mt in ipairs(g_missionManager.missionTypes) do mt.data.maxNumInstances = 20 end
for _ = 1, 60 do g_missionManager:generateMission(); g_missionManager:updateMissions() end
for _, mt in ipairs(g_missionManager.missionTypes) do mt.data.maxNumInstances = 3 end
local count, total = {small = 0, medium = 0, large = 0}, 0
for _, mission in ipairs(g_missionManager.missions) do
    local size = AK.getSizeClass(mission)
    count[size], total = count[size] + 1, total + 1
end
check(total >= 6, "genug Einzelauftraege: " .. total)
-- die ersten fuenf duerfen alles sein
check(count.small <= math.max(5, math.ceil(0.375 * total) + 1) and count.medium <= math.max(5, math.ceil(0.375 * total) + 1)
    and count.large <= math.max(5, math.ceil(0.25 * total) + 1),
    string.format("Mix: klein %d, mittel %d, gross %d", count.small, count.medium, count.large))

---------------------------------------------------------------------------------------------------
-- Fahrzeuge: Auswahl, Verteilung, Einzelauftrag, Platz belegt, Rollen von FS25_ServerRules
---------------------------------------------------------------------------------------------------
singles()
local pool = AK.getVehiclePool()
check(#pool == 15, "alle sichtbaren Fahrzeuge des Shops: " .. #pool)
local v = AK.pickVehicle({"mowMission"}, 12000, 20000)
check(v.xml == "mower1.xml" and v.name == "Krone EasyCut 320" and v.price == 18000, "Maehen, 20.000: Maehwerk fuer 18.000")
check(AK.pickVehicle({"mowMission"}, 3000, 5000) == nil, "ausserhalb des Rahmens passt nichts")
for _ = 1, 50 do
    v = AK.pickVehicle({"plowMission", "sowMission"}, 48000, 80000)
    check(v.price <= 80000 and v.price >= 48000, "im Preisrahmen")
end
AK.settings.vehicleReward = true
local hits, small = 0, 0
for _ = 1, 20000 do
    hits = hits + (AK.rollVehicle(20000) and 1 or 0)
    small = small + (AK.rollVehicle(9000) and 1 or 0)
end
check(math.abs(hits / 20000 - 0.20) < 0.015 and small == 0, "20 % Fahrzeuge, unter 10.000 nie")
AK.settings.vehicleMaxOffers = 1000
local got, sum = {mowMission = 0, harvestMission = 0, plowMission = 0}, 0
for _ = 1, 300 do
    for kind, n in pairs({mowMission = 70, harvestMission = 20, plowMission = 10}) do
        for _ = 1, n do if AK.rollVehicle(20000, kind) then got[kind], sum = got[kind] + 1, sum + 1 end end
    end
end
check(math.abs(got.mowMission / sum - 1 / 3) < 0.05 and math.abs(got.plowMission / sum - 1 / 3) < 0.05, "gleichmaessig ueber die Auftragsarten")
check(math.abs(sum / 30000 - 0.20) < 0.02, "insgesamt weiter 20 %")

singles()
T.spawned = {}
AK.settings.vehicleReward, AK.settings.vehicleShare = true, 1
for fieldId = 15, 20 do newMission("mowMission", fieldId) end
check(AK.countVehicleOffers() == 2, "hoechstens zwei Fahrzeug-Angebote")
for _, mission in ipairs({unpack(g_missionManager.missions)}) do
    v = AK.getVehicleReward(mission)
    if v ~= nil and m.isVehicleTest == nil then
        m = mission
        m.isVehicleTest = true
    end
end
v = AK.getVehicleReward(m)
check(v.price <= m:getReward() and v.price >= 0.6 * m:getReward(), "passt zum Lohn")
g_missionManager:startMission(m, 1, false); sim.run(1000)
m:finish(MissionFinishState.SUCCESS)
check(m:getActualReward() == 0, "Abrechnung zeigt kein Geld")
g_missionManager:dismissMission(m)
check(#T.spawned == 0 and #AK.reward.list == 1 and sim.money(1) == 0, "nicht mitten im Abrechnen, erst waehlen")
check(AK.special.run(1, "s:reward:" .. AK.reward.list[1].id, "vehicle") == true, "Fahrzeug gewaehlt")
sim.run(1500)
check(#T.spawned == 1 and T.spawned[1].xml == v.xml and T.spawned[1].ownerSetAgain == 1 and sim.money(1) == 0, "Fahrzeug statt Geld")
check(AK.getVehicleReward(m) == nil and string.find(AK.getVehicleCounter(), "%(1%)") ~= nil, "gezaehlt: " .. AK.getVehicleCounter())

T.spawned, T.spawnBlocked = {}, true
AK.giveVehicle(2, {xml = "plow.xml", name = "Lemken Servo 6", price = 30000}, 31000)
sim.run(3000)
check(#AK.pendingVehicles == 1 and #T.spawned == 0, "Platz belegt: wartet")
sim.hour(24); sim.run(1500)
check(#AK.pendingVehicles == 0 and sim.money(2) == 31000 and #T.spawned == 0, "nach 24 Stunden Geld")
T.spawnBlocked = false
ServerRulesRoles = {getRoleOfFarm = function(f) if f == 2 then return {} end end, canBuy = function() return false end, getMode = function() return "block" end}
AK.giveVehicle(2, {xml = "harvester.xml", name = "Claas Lexion", price = 700000}, 5000)
AK.giveVehicle(3, {xml = "plow.xml", name = "Lemken Servo 6", price = 30000}, 5000)
sim.run(1500)
check(#T.spawned == 1 and T.spawned[1].farmId == 3 and sim.money(2) == 36000, "Rolle verbietet das Fahrzeug: Geld")
ServerRulesRoles = nil
FS25_ServerRules = {ServerRulesRoles = {getRoleOfFarm = function() return "r" end, canBuy = function() return false end, getMode = function() return "block" end}}
check(not AK.rulesAllowVehicle(2, {}), "Rollen ueber die Mod-Umgebung")
FS25_ServerRules = nil
g_modIsLoaded, AK.rulesWarned, T.log = {FS25_ServerRules = true}, nil, {}
check(AK.rulesAllowVehicle(2, {}) and AK.rulesAllowVehicle(2, {}) and #T.log == 1, "nicht lesbar: liefern, eine Warnung")
g_modIsLoaded = nil

---------------------------------------------------------------------------------------------------
-- Leihgeraete am Einzelauftrag, Meldungen mit Spielernamen
---------------------------------------------------------------------------------------------------
singles()
m = newMission("mowMission", 16)
T.spawnBlocked = true
check(g_missionManager:startMission(m, 1, true) == MissionStartState.CANNOT_BE_STARTED_NOW and m.status == MissionStatus.CREATED, "Platz belegt: Server lehnt ab")
check(g_missionManager:startMission(m, 1, false) == MissionStartState.OK, "ohne Leihgeraete geht es")
T.spawnBlocked = false

local notes = {}
local notify = AK.notify
function AK.notify(farmId, textKey, ...) table.insert(notes, {farmId, textKey, ...}) end
m = newMission("mowMission", 17)
sim.run(1000)
MissionStartEvent.run({mission = m, farmId = 1}, T.connection("Ben"))
check(#notes == 1 and notes[1][1] == 1 and notes[1][2] == "ak_notify_takenContract" and notes[1][3] == "Ben" and notes[1][5] == "17", "wer angenommen hat")
sim.run(1000); m:finish(MissionFinishState.SUCCESS)
MissionDismissEvent.run({mission = m}, T.connection("Ute"))
check(#notes == 2 and notes[2][2] == "ak_notify_collectedContract" and notes[2][3] == "Ute", "wer abgerechnet hat")
check(AK.actor == nil, "Name nur waehrend der Anfrage bekannt")
AK.notify = notify

---------------------------------------------------------------------------------------------------
-- Angebote des Buchs: Stufen selten gross, Pause, passende Felder, gleiche Frucht
---------------------------------------------------------------------------------------------------
sim.begin(6, {tierProbSmall = 0.55, tierProbMedium = 0.35, tierProbLarge = 0.10, largeMaxOffers = 1, largeCooldownHours = 24}, function() end)
local draw = {small = 0, medium = 0, large = 0}
for _ = 1, 20000 do local tier = AK.pickTargetTier(); draw[tier] = draw[tier] + 1 end
check(math.abs(draw.small / 20000 - 0.55) < 0.02 and math.abs(draw.large / 20000 - 0.10) < 0.015, "Stufen 55/35/10")
AK.addContract({kind = "grass", state = "offer", tier = "large"})
draw.large = 0
for _ = 1, 2000 do local tier = AK.pickTargetTier(); draw[tier] = draw[tier] + 1 end
check(draw.large == 0, "nur ein grosses Angebot gleichzeitig")
AK.book.contracts, AK.book.order = {}, {}
AK.onLargeAccepted({tier = "large"})
for _ = 1, 2000 do local tier = AK.pickTargetTier(); draw[tier] = draw[tier] + 1 end
check(draw.large == 0 and AK.largeCooldownUntil == AK.getGameHours() + 24, "Pause nach einem grossen Vertrag")
AK.onLargeAccepted({tier = "small"})
AK.largeCooldownUntil = AK.getGameHours()
for _ = 1, 2000 do local tier = AK.pickTargetTier(); draw[tier] = draw[tier] + 1 end
check(draw.large > 100, "danach wieder erlaubt")

local made, tiers = 0, {small = 0, medium = 0, large = 0}
for round = 1, 40 do
    math.randomseed(round)
    sim.begin(round % 12 + 1, {offerEvening = 2, offerPrep = 2, offerSeason = 2, offerBale = 1, offerMulti = 3, tierProbSmall = 0.55, tierProbMedium = 0.35,
        tierProbLarge = 0.10, largeMaxOffers = 1}, function()
        for i = 1, 30 do
            local kind = i % 4
            sim.field({id = i, ha = 1 + (i * 7 + round) % 14, x = i * 200, ripe = kind == 0, cut = kind == 1, plowed = kind == 2, grass = kind == 3,
                fruit = kind == 2 and nil or i % 3 + 1})
        end
    end)
    local used = {}
    for _, c in ipairs(sim.contracts()) do
        made, tiers[c.tier] = made + 1, tiers[c.tier] + 1
        local sums = AK.calcSums(c, 1)
        check(c.tier == AK.getTierForSum(sums.fixed) and c.bonusPercent == AK.getTierBonus(c.tier), "Stufe passt zur Summe")
        check(sums.fixed >= 8000 and sums.fixed <= 157500, "Summe im Rahmen: " .. sums.fixed)
        local fruit = nil
        for i, st in ipairs(c.steps) do
            local field = AK.getFieldById(st.fieldId)
            check(field.ha >= (c.kind == "multi" and 0.5 or 2), "Mindestgroesse")
            check(st.pay % 10 == 0 and st.pay > 0 and st.leaseCount > 0 and st.leaseCost == st.leaseCount * 260, "Lohn und Geraete stehen fest: " .. st.type)
            check(st.readyMonth >= 0 and st.dueMonth >= st.readyMonth and st.dueMonth < 24, "Monate geschaetzt: " .. st.type .. " " .. st.readyMonth .. "-" .. st.dueMonth)
            check(used[st.fieldId] == nil or used[st.fieldId] == c, "jedes Feld nur in einem Angebot")
            used[st.fieldId] = c
            if c.kind == "multi" then
                check(st.type == c.steps[1].type and st.group == 1, "ueberall dieselbe Arbeit")
                if st.type == "harvestMission" then
                    check(fruit == nil or fruit == field.fs.fruitTypeIndex, "gleiche Frucht auf allen Feldern")
                    fruit = field.fs.fruitTypeIndex
                end
            else
                check(st.group == i and st.fieldId == c.steps[1].fieldId, "ein Feld, Schritt fuer Schritt")
            end
        end
    end
    check(#g_missionManager.missions == 0, "Angebote legen keine Auftraege im Spiel an")
end
check(made > 200 and tiers.large < 0.2 * made and tiers.large > 0 and tiers.medium > 0 and tiers.small > 0,
    string.format("%d Angebote: klein %d, mittel %d, gross %d", made, tiers.small, tiers.medium, tiers.large))

-- abgeschaltet: keine neuen Angebote, laufende Vertraege gehen weiter
sim.begin(6, {offerEvening = 1, offerBale = 1}, function()
    sim.field({id = 1, ha = 3, ripe = true, fruit = 1}); sim.field({id = 2, ha = 3, grass = true})
end)
local c = sim.contracts("evening")[1]
sim.act(1, "accept", c, 0); sim.run(3000)
AK.settings.enabled = false
sim.hour()
check(#sim.contracts(nil, "offer") == 0 and c.state == "active" and c.steps[1].state == "running", "abgeschaltet: Angebote weg, laufende bleiben")
sim.work(c, 1)
check(sim.act(1, "settle", c, 1), "und lassen sich abrechnen")

---------------------------------------------------------------------------------------------------
-- Konsole
---------------------------------------------------------------------------------------------------
AK.settings.enabled = true
check(string.find(AK:consoleStatus(), "evening") ~= nil, "akStatus nennt den Vertrag")
check(string.find(AK:consoleOffer("grass"), "Neues Angebot") ~= nil and string.find(AK:consoleOffer("quatsch"), "Kein passendes") ~= nil, "akOffer")
check(string.find(AK:consoleVehicles(), "Zaehler") ~= nil, "akVehicles")

return finish()

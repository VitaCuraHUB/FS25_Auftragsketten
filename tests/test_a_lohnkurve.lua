-- Lohn gegen eigenen Ackerbau, mit den echten Vorgaben (run.py laedt hier und bei br163 lohn_bis_0_9_0.lua nicht).
-- Massstab: scripts/hub/auftrags-vergleich.py im Server-Repo. OWN = Gewinn je Arbeitsstunde auf dem eigenen, voll gepflegten Feld.
local AK, sim = Auftragsketten, T.sim
local check, finish = T.suite()
sim.neutral()
AK.DEFAULTS.marketReport, AK.DEFAULTS.bookLots = false, false     -- siehe test_b_lose.lua
sim.planRates()
local OWN = {[2] = 8528, [3.6] = 9728, [5] = 10232, [8] = 10770, [12] = 11094, [15] = 11212}
local HOURS = {harvestMission = 1 / 4 + 0.08, baleMission = 1 / 5, cultivateMission = 1 / 4, sowMission = 1 / 4, plowMission = 1 / 2.2, fertilizeMission = 1 / 12}
local function hours(typeName, ha) return 0.13 + (typeName == "harvestMission" and 0.05 or 0) + HOURS[typeName] * ha end

-- Abendkette ueber alle Groessen: kleine Felder sind Starthilfe, grosse lohnen sich auf dem eigenen Acker mehr
local last = 9
for _, ha in ipairs({2, 3.6, 5, 8, 12, 15}) do
    sim.begin(6, {offerEvening = 1}, function() sim.field({id = 1, ha = ha, ripe = true, fruit = 1}) end)
    local c = sim.contracts("evening", "offer")[1]
    check(c ~= nil and #c.steps == 4, ha .. " ha: Abendkette mit vier Schritten")
    if c ~= nil then
        local sums, time = AK.calcSums(c, 1), 0
        for _, st in ipairs(c.steps) do time = time + hours(st.type, ha) end
        local ratio = sums.total / time / OWN[ha]
        check(ratio > 0.65 and ratio < 1.15 and ratio <= last + 0.02, string.format("%s ha: %d EUR in %.1f h = %.2f vom eigenen Acker", ha, sums.total, time, ratio))
        last = ratio
        check(ha < 12 or ratio < 0.85, "ab 12 ha gewinnt der eigene Acker deutlich")
    end
end

-- Mindestlohn nach Arbeitszeit: schnelles Duengen zahlt nicht mehr so viel wie Ernten
check(AK.getRewardFloor(1, "harvestMission") == 3510 and AK.getRewardFloor(1, "fertilizeMission") == 1350, "Mindestlohn folgt der Arbeit")
check(AK.getRewardFloor(1, "fremdeMission") == 2700 and AK.getRewardFloor(0.3, "sowMission") == 2700, "unbekannte Arbeit zaehlt 1, unter 1 ha wie 1 ha")
for _, ha in ipairs({1, 2, 3.6}) do
    local lo, hi = 1e9, 0
    for typeName in pairs(HOURS) do
        local perHour = AK.estimateTypeReward(typeName, ha) / hours(typeName, ha)
        lo, hi = math.min(lo, perHour), math.max(hi, perHour)
    end
    check(hi / lo < 1.6, string.format("%s ha: alle Arbeiten zahlen je Stunde aehnlich (%d bis %d)", ha, lo, hi))
end

-- Teurere Ernte (Mod oder Karte): Lohn und Stufen steigen im selben Mass
local kept = g_fillTypeManager
local dear = {WHEAT = 0.337 * 1.5, MAIZE = 0.38 * 1.5}
g_fillTypeManager = {getFillTypeByName = function(_, name) return dear[name] and {pricePerLiter = dear[name]} or nil end}
AK.priceIndex = nil
check(AK.getPriceIndex() == 1.5 and AK.getRewardFloor(1, "sowMission") == 4050 and AK.cfg("tierLargeSum") == 42000, "Ernte 1,5-fach: Lohn 1,5-fach")
check(math.abs(AK.estimateTypeReward("sowMission", 30) / 30 - AK.getRate("sowMission") * 0.7 * 1.5) < 0.01, "auch der Satz je ha")
AK.settings.payFollowsPrices, AK.priceIndex = false, nil
check(AK.getRewardFloor(1, "sowMission") == 2700, "abschaltbar")
AK.settings.payFollowsPrices, AK.priceIndex = nil, nil
g_fillTypeManager = kept
check(AK.getPriceIndex() == 1 and AK.getRewardFloor(1, "sowMission") == 2700, "ohne Preise wie im Grundspiel")
AK.priceIndex = nil

-- Einzelauftraege des Spiels folgen derselben Regel
sim.begin(6, {}, function() sim.field({id = 1, ha = 10, ripe = true, fruit = 1}) sim.field({id = 2, ha = 1, ripe = true, fruit = 1}) end)
local function single(id)
    local m = AK.generateOnField("harvestMission", AK.getFieldById(id))
    g_missionManager:registerMission(m, g_missionManager:getMissionType("harvestMission"))
    AK.factors = {}
    return m:getReward()
end
local rate = T.types.harvestMission.rewardPerHa
check(math.abs(single(1) - math.max(rate * 10 * 0.7, 2700 * 1.3 * 10 ^ 0.8)) < 1 and math.abs(single(2) - 3510) < 1, "Einzelauftrag: gleicher Massstab")

-- Miete der Leihgeraete: ein Anteil am Lohn nach Groesse der Geraete, nie unter der Miete des Spiels (260 EUR je Geraet)
for _, x in ipairs({{ha = 1.4, size = "small", share = 15}, {ha = 3.6, size = "medium", share = 25}, {ha = 6.5, size = "large", share = 35}}) do
    sim.begin(6, {offerEvening = 1}, function() sim.field({id = 1, ha = x.ha, ripe = true, fruit = 1}) end)
    AK.settings.chainMinFieldHa, AK.settings.chainMinSum = 0.5, 0
    sim.hour(2)
    local c = sim.contracts("evening", "offer")[1]
    check(c ~= nil or x.ha < 2, x.ha .. " ha: Angebot da")
    for _, st in ipairs(c ~= nil and c.steps or {}) do
        local soll = st.leaseCount > 0 and math.max(260 * st.leaseCount, AK.round10(st.pay * x.share / 100)) or 0
        check(st.leaseSize == x.size and st.leaseCost == soll, string.format("%s ha %s: Miete %d von %d EUR Lohn", x.ha, st.type, st.leaseCost, st.pay))
    end
    -- Einzelauftrag im Menue des Spiels: gleicher Anteil
    sim.field({id = 2, ha = x.ha, ripe = true, fruit = 1})
    local m = AK.generateOnField("harvestMission", AK.getFieldById(2))
    g_missionManager:registerMission(m, g_missionManager:getMissionType("harvestMission"))
    AK.factors = {}
    local soll = math.max(260 * #m.vehiclesToLoad, AK.round10(m:getReward() * x.share / 100))
    check(math.abs(m:getVehicleCosts() - soll) < 0.01, string.format("%s ha Einzelauftrag: Miete %d", x.ha, m:getVehicleCosts()))
    m.vehiclesToLoad = {}
    check(m:getVehicleCosts() == 0, "ohne Leihgeraete keine Miete")
end
check(AK.getLeaseCost(2) == 520 and AK.getLeaseCost(0, 9000, "large") == 0 and AK.getLeaseCost(2, 100, "small") == 520, "ohne Lohn die Miete des Spiels")

-- Umstellung einer Datei von 0.9.0: neue Zahlen, eigene bleiben, alte Angebote verschwinden, Angenommenes behaelt seinen Lohn
sim.begin(6, {offerEvening = 1, offerMulti = 0}, function() for i = 1, 2 do sim.field({id = i, ha = 4, ripe = true, fruit = 1}) end end)
local mine = sim.contracts("evening", "offer")[1]
mine.steps[1].pay = 12345
sim.act(1, "accept", mine, 0)
AK.settings.offerEvening = 1
sim.hour(2)
check(#sim.contracts("evening", "offer") >= 1, "ein weiteres Angebot steht im Buch")
local SETTINGS = "/profile/modSettings/FS25_Auftragsketten/auftragsketten.xml"
T.files[SETTINGS] = {["auftragsketten#settingsVersion"] = 7, ["auftragsketten.settings.rewardFloor"] = 5000, ["auftragsketten.settings.bonusLarge"] = 50,
    ["auftragsketten.settings.tierLargeSum"] = 50000, ["auftragsketten.settings.bonusSmall"] = 30, ["auftragsketten.settings.offerEvening"] = 0}
AK.loadSettings()
check(AK.settings.rewardFloor == 2700 and AK.settings.bonusLarge == 20 and AK.settings.tierLargeSum == 28000 and AK.settings.payScale == 0.7, "0.9.0: neue Zahlen")
check(AK.settings.bonusSmall == 30, "eigener Wert bleibt")
check(T.files[SETTINGS]["auftragsketten.settings.payScale"] == 0.7, "Datei ergaenzt")
check(AK.newBook().rules == AK.OFFER_RULES, "ein neues Buch hat die neuen Regeln")
AK.bindLoaded()
check(#sim.contracts("evening", "offer") >= 1, "gleiche Regeln: die Angebote bleiben")
local lot = AK.getContract(AK.addContract({kind = "lot", state = "offer", steps = {}}))
AK.book.rules = 1         -- Spielstand aus 0.10.0
AK.bindLoaded()
check(AK.getContract(lot.id) == lot, "ein offenes Los bleibt")
AK.dropOffer(lot)
check(#sim.contracts("evening", "offer") == 0 and AK.book.rules == AK.OFFER_RULES, "Angebote mit altem Lohn und alter Miete sind weg")
check(AK.getContract(mine.id) == mine and mine.steps[1].pay == 12345, "der angenommene Vertrag behaelt seinen Lohn")
return finish()

-- FS25_Auftragsketten - Auftragsbuch: Angebote fuer Abendkette, Feld herrichten, Saison, Gras und Grossauftrag
--
-- Ein Angebot ist nur ein Eintrag im Buch. Der Auftrag des Spiels entsteht erst beim Start eines Schritts.

local AK = Auftragsketten

AK.registerDefaults({
    offerEvening = 2,           -- Abendketten gleichzeitig
    offerEveningLastHour = 21,  -- am letzten Tag des Monats ab dieser Stunde keine neue Abendkette
    offerMonths = 1             -- andere Angebote gelten bis zum Ende des Monats nach so vielen Monaten
})

local MAX_PROBES = 12           -- so viele Felder je Art und Runde probiert der Server hoechstens aus

---------------------------------------------------------------------------------------------------
-- Stufen: grosse Vertraege bleiben selten
---------------------------------------------------------------------------------------------------

local TIER_RANK = {small = 1, medium = 2, large = 3}
local LOWER_TIERS = {large = {"large", "medium", "small"}, medium = {"medium", "small"}, small = {"small", "medium"}}

---Lohnsumme der Pflichtschritte (ohne Bonus) von bis
local function getTierRange(tier)
    if tier == "large" then
        return AK.cfg("tierLargeSum"), AK.cfg("tierLargeMaxSum")
    elseif tier == "medium" then
        return AK.cfg("tierMediumSum"), AK.cfg("tierMediumMaxSum")
    end
    return AK.cfg("chainMinSum"), AK.cfg("tierMediumSum")
end

---Spielstunden seit Beginn des Spielstands
function AK.getGameHours()
    local env = g_currentMission ~= nil and g_currentMission.environment or nil
    if env == nil then
        return 0
    end
    return (env.currentDay or 0) * 24 + math.floor((env.dayTime or 0) / 3600000)
end

---ein grosser Feldvertrag wurde angenommen: Pause bis zum naechsten grossen Angebot
function AK.onLargeAccepted(c)
    if c.tier == "large" and AK.kindHandlers[c.kind] == nil then
        AK.largeCooldownUntil = AK.getGameHours() + AK.cfg("largeCooldownHours")
    end
end

local function isLargeAllowed()
    local n = 0
    for _, c in pairs(AK.book.contracts) do
        if c.state == "offer" and c.tier == "large" and AK.kindHandlers[c.kind] == nil then
            n = n + 1
        end
    end
    return n < AK.cfg("largeMaxOffers") and AK.getGameHours() >= (AK.largeCooldownUntil or 0)
end

---jedes neue Angebot wuerfelt seine Stufe
function AK.pickTargetTier()
    local small, medium = AK.cfg("tierProbSmall"), AK.cfg("tierProbMedium")
    local r = math.random() * (small + medium + (isLargeAllowed() and AK.cfg("tierProbLarge") or 0))
    if r < small then
        return "small"
    elseif r < small + medium then
        return "medium"
    end
    return "large"
end

---Passt die Lohnsumme zur gewuerfelten Stufe? Nie eine groessere, und nicht weit ueber dem Rahmen der grossen
local function isTierAccepted(sum, target)
    return sum >= AK.cfg("chainMinSum") and TIER_RANK[AK.getTierForSum(sum)] <= TIER_RANK[target] and sum <= AK.cfg("tierLargeMaxSum") * 1.05
end

---Felder nach ihrer Lohnsumme ordnen: erst die im Rahmen der Stufe, dann die naechsten daneben
local function sortForTier(fields, estimate, tier)
    local lo, hi = getTierRange(tier)
    local list = {}
    for i, f in ipairs(fields) do
        local e = estimate(f)
        table.insert(list, {field = f, order = i, dist = e < lo and lo - e or math.max(0, e - hi)})
    end
    table.sort(list, function(a, b)
        if a.dist ~= b.dist then
            return a.dist < b.dist
        end
        return a.order < b.order
    end)
    local out = {}
    for _, entry in ipairs(list) do
        table.insert(out, entry.field)
    end
    return out
end

-- Rueckfall in buildOffer: gerade entsteht sonst nichts, weil die Felder gross sind und niemand bekannt ist
local asStranger = false

---grosse Vertraege kommen nur von Kunden, bei denen mindestens ein Hof sie annehmen darf
local function fieldsForTier(fields, tier)
    if tier ~= "large" or asStranger then
        return fields
    end
    local out = {}
    for _, field in ipairs(fields) do
        if AK.anyFarmCanTakeLarge((AK.customerOfField(field))) then
            table.insert(out, field)
        end
    end
    return out
end

---------------------------------------------------------------------------------------------------
-- Vertrag zusammensetzen
---------------------------------------------------------------------------------------------------

local function hasType(typeName)
    return g_missionManager:getMissionType(typeName) ~= nil
end

---parts: Liste {types, field, group, optional, fruit}; fruit = Nummer der Frucht fuer die Wahl der Leihgeraete.
---nil = die Lohnsumme passt nicht zur Stufe tier oder ein Schritt geht nicht mehr
local function newContract(kind, parts, tier, fruitName, offerUntil)
    local factor = AK.cfg("randomReward") and AK.rollFactor() or 1
    local c = {kind = kind, state = "offer", fruit = fruitName, payFactor = factor, offerUntil = offerUntil, steps = {}}
    local sum = 0
    for i, part in ipairs(parts) do
        local typeName, ha = AK.splitWords(part.types)[1], AK.getAreaOfField(part.field)
        local st = {type = typeName, types = part.types, fieldId = part.field:getId(), group = part.group, optional = part.optional == true,
            state = "pending", pay = AK.round10(AK.estimateTypeReward(typeName, ha) * factor)}
        AK.pickLease(st, typeName, ha, part.fruit)
        c.steps[i] = st
        sum = sum + (st.optional and 0 or st.pay)
    end
    if not isTierAccepted(sum, tier) then
        return nil
    end
    c.tier = AK.getTierForSum(sum)
    c.areaHa = AK.sumArea(c.steps)
    c.customer, c.customerName = AK.customerOfField(parts[1].field)
    if asStranger and c.tier == "large" then
        if AK.anyFarmCanTakeLarge(c.customer) then
            return nil      -- grosse bleiben selten: an largeMaxOffers und der Pause fuehrt kein Weg vorbei
        end
        c.tier = "medium"
    end
    c.bonusPercent = AK.getTierBonus(c.tier)
    AK.fillFields(c, "contract")
    return AK.planSteps(c) and c or nil
end

local function nextMonths()
    return AK.cal.monthNo() + AK.cfg("offerMonths")
end

---------------------------------------------------------------------------------------------------
-- Die Arten. Jede Funktion bekommt ein freies Feld und gibt parts, Name der Frucht und das Ende des Angebots zurueck; nil = passt nicht
---------------------------------------------------------------------------------------------------

---die Frucht steht reif auf dem Feld und darf in Vertraegen geerntet werden
local function getRipeFruit(field)
    local state, desc = AK.getFieldCrop(field)
    if desc ~= nil and desc:getIsHarvestReady(state.growthState) and AK.getContractFruit(desc.name) ~= nil then
        return desc
    end
    return nil
end

---Alles in diesem Monat: Ernten, Stroh pressen, Grubbern, Saeen - so viele Schritte, wie gehen, mindestens zwei
local function buildEvening(field)
    local desc = getRipeFruit(field)
    if desc == nil or not AK.isWorkPossible("harvestMission", field) then
        return nil
    end
    local parts = {{types = "harvestMission", fruit = desc.index}}
    if AK.hasStraw(desc) and hasType("baleMission") then
        table.insert(parts, {types = "baleMission"})
    end
    if hasType("cultivateMission") then
        table.insert(parts, {types = "cultivateMission"})
        local sowFruit = hasType("sowMission") and AK.pickSowFruit(field, AK.cal.period(), "", "") or nil
        if sowFruit ~= nil then
            table.insert(parts, {types = "sowMission", fruit = sowFruit.index})
        end
    end
    return #parts >= 2 and parts or nil, desc.name, AK.cal.monthNo()
end

---Pfluegen oder Grubbern, dann Saeen in diesem oder im naechsten Monat. Steine kommen nur beim Pfluegen hoch.
local function buildPrep(field)
    local now = AK.cal.period()
    local sowFruit = AK.pickSowFruit(field, now, "", "") or AK.pickSowFruit(field, now % 12 + 1, "", "")
    if sowFruit == nil or not hasType("sowMission") then
        return nil
    end
    for _, typeName in ipairs(AK.shuffle({"plowMission", "cultivateMission"})) do
        if AK.isWorkPossible(typeName, field) then
            local parts = {{types = typeName}}
            if typeName == "plowMission" and hasType("stonePickMission") then
                table.insert(parts, {types = "stonePickMission", optional = true})
            end
            table.insert(parts, {types = "sowMission", fruit = sowFruit.index})
            return parts, sowFruit.name, nextMonths()
        end
    end
    return nil
end

---nur Arten, die es im Spiel gibt, als eine Zeile
local function joinTypes(types)
    local list = {}
    for _, typeName in ipairs(types) do
        if hasType(typeName) then
            table.insert(list, typeName)
        end
    end
    return table.concat(list, " ")
end

---Saeen, pflegen, ernten: laeuft ueber mehrere Monate
local function buildSeason(field)
    local desc = AK.pickSowFruit(field, AK.cal.period(), "", "")
    if desc == nil or AK.cal.ripeWindow(desc, AK.cal.period(), 1) == nil or not AK.isWorkPossible("sowMission", field, desc.index) then
        return nil
    end
    local parts = {{types = "sowMission", fruit = desc.index}}
    for _, types in ipairs({joinTypes({"fertilizeMission"}), joinTypes({"herbicideMission", "weedMission", "hoeMission"})}) do
        if types ~= "" then
            table.insert(parts, {types = types, optional = true})
        end
    end
    table.insert(parts, {types = "harvestMission", fruit = desc.index})
    if AK.hasStraw(desc) and hasType("baleMission") then
        table.insert(parts, {types = "baleMission", optional = true})
    end
    return parts, desc.name, nextMonths()
end

---Maehen, Wenden, Wickeln. Ballen legt das Spiel selbst aufs Feld, Pressen bietet es nur fuer Stroh an.
local function buildGrass(field)
    if not hasType("baleWrapMission") or not AK.isWorkPossible("mowMission", field) then
        return nil
    end
    local parts = {{types = "mowMission"}}
    if hasType("tedderMission") then
        table.insert(parts, {types = "tedderMission", optional = true})
    end
    table.insert(parts, {types = "baleWrapMission"})
    local _, desc = AK.getFieldCrop(field)
    return parts, desc ~= nil and desc.name or "", nextMonths()
end

-- estimate: Pflichtschritte fuer die Vorauswahl der Felder
local CHAINS = {
    evening = {build = buildEvening, estimate = {"harvestMission", "cultivateMission"}},
    prep = {build = buildPrep, estimate = {"plowMission", "sowMission"}},
    season = {build = buildSeason, estimate = {"sowMission", "harvestMission"}},
    grass = {build = buildGrass, estimate = {"mowMission", "baleWrapMission"}}
}

---Vertrag auf einem Feld als Daten, noch nicht im Buch; nil = gerade nichts Passendes
local function buildChainOffer(kind, tier)
    local chain = CHAINS[kind]
    local fields = sortForTier(fieldsForTier(AK.getCandidateFields(AK.cfg("chainMinFieldHa")), tier), function(field)
        local sum = 0
        for _, typeName in ipairs(chain.estimate) do
            sum = sum + AK.estimateTypeReward(typeName, AK.getAreaOfField(field))
        end
        return sum
    end, tier)
    local probes = 0
    for _, field in ipairs(fields) do
        local parts, fruitName, offerUntil = chain.build(field)
        if parts ~= nil then
            for i, part in ipairs(parts) do
                part.field, part.group = field, i
            end
            local c = newContract(kind, parts, tier, fruitName, offerUntil)
            -- noch ohne grosse Vertraege: die Abendkette kuerzen, sonst bliebe "Heute machbar" leer
            if c == nil and kind == "evening" and tier ~= "large" and not AK.anyFarmCanTakeLarge((AK.customerOfField(field))) then
                while c == nil and #parts > 2 do
                    table.remove(parts)
                    c = newContract(kind, parts, tier, fruitName, offerUntil)
                end
            end
            if c ~= nil then
                return c
            end
            probes = probes + 1
            if probes >= MAX_PROBES then
                return nil
            end
        end
    end
    return nil
end

---------------------------------------------------------------------------------------------------
-- Grossauftrag: gleiche Arbeit auf mehreren Feldern nebeneinander
---------------------------------------------------------------------------------------------------

---Frucht, mit der auf dem Feld gearbeitet wird; false = diese Arbeit geht hier nicht
local function getWorkFruit(typeName, field, wanted)
    local desc = nil
    if typeName == "harvestMission" then
        desc = getRipeFruit(field)
    elseif typeName == "sowMission" then
        desc = AK.pickSowFruit(field, AK.cal.period(), wanted ~= nil and wanted.name or "", "")
    end
    local needsFruit = typeName == "harvestMission" or typeName == "sowMission"
    if (needsFruit and desc == nil) or (wanted ~= nil and wanted ~= desc) or not AK.isWorkPossible(typeName, field, needsFruit and desc.index or nil) then
        return false
    end
    return desc
end

---freie Felder in der Naehe, die naechsten zuerst
local function getNeighbours(seed, fields)
    local sx, sz = AK.getFieldPosition(seed)
    local list = {}
    for _, f in ipairs(sx ~= nil and fields or {}) do
        local x, z = AK.getFieldPosition(f)
        local dist = x ~= nil and math.sqrt((x - sx) ^ 2 + (z - sz) ^ 2) or math.huge
        if f ~= seed and dist <= AK.cfg("multiMaxDistance") then
            table.insert(list, {field = f, dist = dist})
        end
    end
    table.sort(list, function(a, b) return a.dist < b.dist end)
    return list
end

---Felder fuer einen Grossauftrag um seed herum; nil = zu wenige
local function collectFields(typeName, seed, neighbours, tier, minFields, maxFields)
    local fruit = getWorkFruit(typeName, seed, nil)
    if fruit == false then
        return nil
    end
    local lo, hi = getTierRange(tier)
    local fields, sum = {seed}, AK.estimateTypeReward(typeName, AK.getAreaOfField(seed))
    for _, neighbour in ipairs(neighbours) do
        local guess = AK.estimateTypeReward(typeName, AK.getAreaOfField(neighbour.field))
        if #fields >= maxFields or (#fields >= minFields and sum >= lo) then
            break
        elseif (#fields < minFields or sum + guess < hi) and getWorkFruit(typeName, neighbour.field, fruit) ~= false then
            table.insert(fields, neighbour.field)
            sum = sum + guess
        end
    end
    return #fields >= minFields and fields or nil, fruit
end

---Grossauftrag als Daten, noch nicht im Buch; nil = gerade nichts Passendes.
---opts, alles freiwillig: type (sonst eine aus multiTypes), minFields, maxFields
function AK.buildMultiOffer(tier, opts)
    opts = opts or {}
    local types = opts.type ~= nil and {opts.type} or AK.shuffle(AK.splitWords(AK.cfg("multiTypes")))
    local minFields, maxFields = opts.minFields or AK.cfg("multiMinFields"), opts.maxFields or AK.cfg("multiMaxFields")
    local candidates = AK.getCandidateFields(AK.cfg("multiMinFieldHa"))
    for _, typeName in ipairs(types) do
        local probes = 0
        -- der Kunde ist der Bauer des ersten Felds
        local seeds = sortForTier(hasType(typeName) and fieldsForTier(candidates, tier) or {}, function(field)
            return AK.estimateTypeReward(typeName, AK.getAreaOfField(field)) * minFields
        end, tier)
        for _, seed in ipairs(seeds) do
            local neighbours = getNeighbours(seed, candidates)
            if #neighbours >= minFields - 1 then
                local fields, fruit = collectFields(typeName, seed, neighbours, tier, minFields, maxFields)
                probes = probes + 1
                local parts = {}
                for _, field in ipairs(fields or {}) do
                    table.insert(parts, {types = typeName, field = field, group = 1, fruit = fruit ~= nil and fruit.index or nil})
                end
                local c = fields ~= nil and newContract("multi", parts, tier, fruit ~= nil and fruit.name or "", nextMonths()) or nil
                if c ~= nil then
                    return c
                elseif probes >= MAX_PROBES then
                    break
                end
            end
        end
    end
    return nil
end

---------------------------------------------------------------------------------------------------
-- Angebote auffuellen und aufraeumen
---------------------------------------------------------------------------------------------------

---dieser Hof und seine Mitspieler sehen ein neues Angebot erst beim Blick ins Buch: keine Meldung
local function addOffer(c)
    if c.kind ~= "season" then
        AK.assignChainVehicle(c)    -- beim Saisonvertrag laege der Lohn zu lange zurueck
    end
    AK.addContract(c)
    local sums = AK.calcSums(c, FarmManager.SPECTATOR_FARM_ID)
    AK.log("Neues Angebot %d: %s, %d Schritte, %.1f ha, Stufe %s, %d EUR mit Bonus %d", c.id, c.kind, #c.steps, c.areaHa, c.tier, sums.total,
        sums.bonus)
end

---ein Angebot, das niemand angenommen hat, wieder wegnehmen
function AK.dropOffer(c)
    AK.book.contracts[c.id] = nil
    table.removeElement(AK.book.order, c.id)
    AK.markDirty()
end

---ein Einzelauftrag hat auf dem Feld begonnen: Angebote dort sind hinfaellig
function AK.dropOffersOnField(fieldId)
    for _, id in ipairs({unpack(AK.book.order)}) do
        local c = AK.getContract(id)
        for _, st in ipairs(c.state == "offer" and c.steps or {}) do
            if st.fieldId == fieldId then
                AK.dropOffer(c)
                break
            end
        end
    end
end

---Geht der erste Schritt noch, auf jedem Feld? Monate der weiteren Schritte neu rechnen
local function isOfferValid(c)
    if not AK.cfg("enabled") or c.offerUntil < AK.cal.monthNo() then
        return false
    end
    for _, st in ipairs(c.steps) do
        local field = AK.getFieldById(st.fieldId)
        if field == nil or not AK.isFieldFree(field) then
            return false
        elseif st.group == c.steps[1].group then
            local fruit = AK.getSowFruit(c, st, field)
            if (st.type == "sowMission" and fruit == nil) or not AK.isWorkPossible(st.type, field, fruit ~= nil and fruit.index or nil) then
                return false
            end
        end
    end
    if not AK.planSteps(c) then
        return false
    end
    -- Feld herrichten und Abendkette: ist die Saatzeit inzwischen vorbei, lohnt der Vertrag nicht mehr
    local last = c.steps[#c.steps]
    return last.type ~= "sowMission" or c.kind == "multi" or last.readyMonth <= AK.cal.monthNo() + 1
end

local function countOffers(kind)
    local n = 0
    for _, c in pairs(AK.book.contracts) do
        if c.kind == kind and c.state == "offer" then
            n = n + 1
        end
    end
    return n
end

local BUILD_ORDER = {"evening", "prep", "season", "grass", "multi"}
local LIMITS = {evening = "offerEvening", prep = "offerPrep", season = "offerSeason", grass = "offerBale", multi = "offerMulti"}

local function buildTier(kind, tier)
    if kind == "multi" then
        return AK.buildMultiOffer(tier)
    end
    return buildChainOffer(kind, tier)
end

---ein Angebot dieser Art; die gewuerfelte Stufe zuerst, sonst eine, die auf der Karte gerade geht.
---Gaebe es von der Art gar keins: beim unbekannten Kunden den grossen Vertrag als mittleren anbieten.
local function buildOffer(kind)
    for _, tier in ipairs(LOWER_TIERS[AK.pickTargetTier()]) do
        local c = buildTier(kind, tier)
        if c ~= nil then
            return c
        end
    end
    if countOffers(kind) > 0 then
        return nil
    end
    asStranger = true
    local ok, c = pcall(buildTier, kind, "large")
    asStranger = false
    if not ok then
        error(c, 0)
    end
    return c
end

---nach dem Laden, jede Spielstunde und nach jedem Monatswechsel
function AK.updateOffers()
    for _, id in ipairs({unpack(AK.book.order)}) do
        local c = AK.getContract(id)
        if c.state == "offer" and AK.kindHandlers[c.kind] == nil and not isOfferValid(c) then
            AK.dropOffer(c)
        end
    end
    if not AK.cfg("enabled") or AK.book.broken then
        return
    end
    AK.learnRates()
    for _, kind in ipairs(BUILD_ORDER) do
        if kind ~= "evening" or not AK.cal.isLastDayFrom(AK.cfg("offerEveningLastHour")) then
            for _ = countOffers(kind) + 1, AK.cfg(LIMITS[kind]) do
                local c = buildOffer(kind)
                if c == nil then
                    break
                end
                addOffer(c)
            end
        end
    end
end

---fuer die Konsole: ein Angebot dieser Art ohne Ruecksicht auf die Anzahl; nil = gerade kein passendes Feld
function AK.addTestOffer(kind)
    local c = LIMITS[kind] ~= nil and buildOffer(kind) or nil
    if c ~= nil then
        addOffer(c)
    end
    return c
end

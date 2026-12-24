-- FS25_Auftragsketten - Felder, Fruchtwahl, Auftrag auf einem bestimmten Feld erzeugen, Einzelauftraege aufraeumen, Ketten bis 0.4.2

local AK = Auftragsketten

AK.registerDefaults({
    -- damit wird gesaet und geerntet: Fruechte, die jede uebliche Saemaschine und jeder Drescher kann
    contractFruits = "WHEAT BARLEY OAT CANOLA SORGHUM MAIZE SOYBEAN SUNFLOWER"
})

---------------------------------------------------------------------------------------------------
-- Felder
---------------------------------------------------------------------------------------------------

function AK.getFieldById(fieldId)
    return g_fieldManager:getFieldById(fieldId)
end

function AK.getFieldPosition(field)
    if field ~= nil and field.getIndicatorPosition ~= nil then
        local ok, x, z = pcall(field.getIndicatorPosition, field)
        if ok and x ~= nil and z ~= nil then
            return x, z
        end
    end
    return nil, nil
end

function AK.getAreaOfField(field)
    if field ~= nil and field.getAreaHa ~= nil then
        local ok, a = pcall(field.getAreaHa, field)
        if ok and a ~= nil then
            return a
        end
    end
    return 0
end

function AK.isFieldOwned(field)
    return field:getHasOwner() == true
end

---Zustand des Felds frisch gemessen: Tabelle des Spiels (growthState, fruitTypeIndex) und die Frucht darauf oder nil
function AK.getFieldCrop(field)
    field:updateState()
    local state = field:getFieldState()
    return state, g_fruitTypeManager:getFruitTypeByIndex(state.fruitTypeIndex or FruitType.UNKNOWN)
end

---Flaeche aller Felder dieser Schritte, jedes Feld einmal
function AK.sumArea(steps)
    local ha, seen = 0, {}
    for _, st in ipairs(steps) do
        if not seen[st.fieldId] then
            seen[st.fieldId] = true
            ha = ha + AK.getFieldAreaHa(st.fieldId)
        end
    end
    return ha
end

local function hasField(c, fieldId)
    for _, st in ipairs(c.steps) do
        if st.fieldId == fieldId then
            return true
        end
    end
    return false
end

---Vertrag in diesem Zustand, zu dem das Feld gehoert, oder nil
local function findContract(fieldId, state)
    for _, c in pairs(AK.book.contracts) do
        if c.state == state and hasField(c, fieldId) then
            return c
        end
    end
    return nil
end

---gehoert das Feld zu einem laufenden Vertrag? Angebote reservieren nichts.
function AK.isReservedField(fieldId)
    return findContract(fieldId, "active") ~= nil
end

---Kann auf dem Feld ein Vertrag beginnen? Ein noch nicht angenommener Auftrag des Spiels stoert nicht.
function AK.isFieldFree(field)
    local mission = field.currentMission
    return (mission == nil or mission.status == MissionStatus.CREATED) and field.isMissionAllowed ~= false
        and not AK.isFieldOwned(field) and not AK.isReservedField(field:getId()) and not AK.isFieldChanging(field:getId())
end

---freie Felder ab dieser Groesse, die in keinem Angebot stehen, gemischt
function AK.getCandidateFields(minHa)
    local list = {}
    for _, f in pairs(g_fieldManager.fields) do
        if AK.getAreaOfField(f) >= minHa and AK.isFieldFree(f) and findContract(f:getId(), "offer") == nil then
            table.insert(list, f)
        end
    end
    return AK.shuffle(list)
end

---------------------------------------------------------------------------------------------------
-- Fruechte
---------------------------------------------------------------------------------------------------

---Frucht aus der Liste contractFruits, soweit es sie auf dieser Karte gibt und Bauern sie anbauen; nil = nicht dabei
function AK.getContractFruit(name)
    for _, allowed in ipairs(AK.splitWords(AK.cfg("contractFruits"))) do
        if allowed == name then
            local desc = g_fruitTypeManager:getFruitTypeByName(name)
            return desc ~= nil and desc.allowsSeeding and desc.useForFieldMissions and desc or nil
        end
    end
    return nil
end

---Fruechte, die in diesem Monat (1-12) gesaet werden koennen
function AK.getSowFruits(period)
    local list = {}
    for _, name in ipairs(AK.splitWords(AK.cfg("contractFruits"))) do
        local desc = AK.getContractFruit(name)
        if desc ~= nil and AK.cal.canSow(desc, period) then
            table.insert(list, desc)
        end
    end
    return list
end

---Frucht fuer die Saat auf diesem Feld: die gewuenschte (Name), sonst eine andere als zuletzt, am liebsten eine fuer dieselben
---Leihgeraete (variant, "" = egal); nil = in diesem Monat geht keine
function AK.pickSowFruit(field, period, wanted, variant)
    local fruits = AK.getSowFruits(period)
    local last = field:getFieldState().fruitTypeIndex
    local best, bestRank = {}, 0
    for _, desc in ipairs(fruits) do
        if desc.name == wanted then
            return desc
        end
        local rank = 1 + (desc.index ~= last and 1 or 0) + (AK.getGearVariant("sowMission", desc.index) == variant and 2 or 0)
        if rank > bestRank then
            best, bestRank = {}, rank
        end
        if rank == bestRank then
            table.insert(best, desc)
        end
    end
    return #best > 0 and best[math.random(1, #best)] or nil
end

---Bleibt beim Ernten Stroh zum Pressen liegen?
function AK.hasStraw(desc)
    return desc.hasWindrow == true and desc.windrowName == "STRAW"
end

---------------------------------------------------------------------------------------------------
-- Auftrag auf einem bestimmten Feld erzeugen: der eigene Erzeuger des Spiels bekommt nur dieses Feld vorgelegt
---------------------------------------------------------------------------------------------------

---Noch nicht angemeldeter Auftrag oder nil, wenn das Spiel ihn auf dem Feld gerade nicht anbietet.
---fruitIndex: Frucht fuer die Saat, sonst nil. Zweiter Wert ist die Auftragsart fuer registerMission.
function AK.generateOnField(typeName, field, fruitIndex)
    local missionType = g_missionManager:getMissionType(typeName)
    if missionType == nil or field.currentMission ~= nil then
        return nil
    end
    local state, desc = AK.getFieldCrop(field)
    local onCut = AK.ON_CUT_FIELD[typeName] and desc ~= nil and desc.cutState ~= nil and state.growthState == desc.cutState
    if onCut then
        state.growthState = desc.maxHarvestingGrowthState
    end
    local plan = field.plannedFruitTypeIndex
    if fruitIndex ~= nil then
        field.plannedFruitTypeIndex = fruitIndex
    end
    local data = missionType.data
    local numBefore, maxBefore = data.numInstances, data.maxNumInstances
    local getField = rawget(g_fieldManager, "getFieldForMission")
    data.maxNumInstances = math.max(maxBefore, numBefore + 1)
    g_fieldManager.getFieldForMission = function()
        return field
    end
    local ok, mission = pcall(missionType.classObject.tryGenerateMission, missionType.classObject)
    g_fieldManager.getFieldForMission = getField
    data.maxNumInstances = maxBefore
    if onCut then
        state.growthState = desc.cutState
    end
    if not ok then
        AK.log("Fehler beim Erzeugen von %s auf Feld %s: %s", typeName, tostring(field:getId()), tostring(mission))
        data.numInstances = numBefore
        field.currentMission = nil
        mission = nil
    elseif mission ~= nil and mission.field ~= field then
        mission:delete()
        mission = nil
    end
    if mission == nil then
        field.plannedFruitTypeIndex = plan
    end
    return mission, missionType
end

---Wuerde das Spiel diese Arbeit hier jetzt anbieten? Der Auftrag dafuer verschwindet noch im selben Aufruf wieder (im Spiel gemessen
---am 24.12.2026: danach ist alles wie vorher).
function AK.isWorkPossible(typeName, field, fruitIndex)
    local offered = field.currentMission
    if offered ~= nil and offered.status ~= MissionStatus.CREATED then
        return false
    end
    local plan = field.plannedFruitTypeIndex
    field.currentMission = nil
    local mission = AK.generateOnField(typeName, field, fruitIndex)
    if mission ~= nil then
        AK.learnRate(typeName, mission)
        mission:delete()
    end
    field.plannedFruitTypeIndex = plan
    field.currentMission = offered
    return mission ~= nil
end

---------------------------------------------------------------------------------------------------
-- Einzelauftraege: Groessen-Mix, alte Zufallsfaktoren
---------------------------------------------------------------------------------------------------

function AK.checkQuota(mission)
    if mission.status ~= MissionStatus.CREATED then
        return
    end
    local counts = {small = 0, medium = 0, large = 0}
    local total = 0
    for _, m in ipairs(g_missionManager.missions) do
        local size = m.status == MissionStatus.CREATED and AK.getSizeClass(m) or nil
        if size ~= nil then
            counts[size] = counts[size] + 1
            total = total + 1
        end
    end
    if total < AK.cfg("quotaMinOffers") then
        return
    end
    local shares = {small = AK.cfg("shareSmall"), medium = AK.cfg("shareMedium"), large = AK.cfg("shareLarge")}
    local size = AK.getSizeClass(mission)
    local allowed = math.ceil(shares[size] * total) + AK.cfg("quotaSlack")
    if counts[size] > allowed then
        AK.debug("Groessen-Mix: %s entfernt (%s %d von %d, erlaubt %d)", tostring(AK.getTypeName(mission)), size, counts[size], total, allowed)
        g_missionManager:markMissionForDeletion(mission)
    end
end

---Zufallsfaktoren von Auftraegen, die es nicht mehr gibt, vergessen
function AK.cleanFactors()
    local exists = {}
    for _, m in ipairs(g_missionManager.missions) do
        exists[AK.getMissionKey(m) or ""] = true
    end
    for key in pairs(AK.factors) do
        if not exists[key] then
            AK.factors[key] = nil
        end
    end
end

---------------------------------------------------------------------------------------------------
-- Ketten bis 0.4.2: jede laufende wird ein Vertrag. Datei auftragsketten.xml, Version 1
---------------------------------------------------------------------------------------------------

local KINDS = {multi = "multi", prep = "prep", season = "season", bale = "grass"}
local STEP_STATES = {pending = "pending", waiting = "pending", offered = "ready", active = "running", done = "paid",
    skipped = "skipped", released = "skipped", failed = "failed"}

---Graskette von vor 0.4.1: das Spiel bietet Pressen auf Gras nie an, Wickeln ist die Pflicht
local function isOptional(kind, types, optional)
    if kind == "bale" and types[1] == "baleMission" then
        return true
    end
    return optional and not (kind == "bale" and types[1] == "baleWrapMission")
end

---eine Kette der alten Datei nur lesen: beim Laden des Spielstands gibt es die Felder noch nicht
local function readChain(xml, key)
    local chain = {
        id = getXMLInt(xml, key .. "#id"), oldKind = getXMLString(xml, key .. "#kind"), farmId = getXMLInt(xml, key .. "#farmId"),
        tier = getXMLString(xml, key .. "#tier") or "small", bonusPercent = getXMLInt(xml, key .. "#bonusPercent"),
        heldMoney = getXMLInt(xml, key .. "#heldMoney") or 0, vehicle = AK.loadVehicleData(xml, key .. ".vehicle"), steps = {}
    }
    while hasXMLProperty(xml, string.format("%s.step(%d)", key, #chain.steps)) do
        local k = string.format("%s.step(%d)", key, #chain.steps)
        table.insert(chain.steps, {
            type = getXMLString(xml, k .. "#type"), types = AK.splitWords(getXMLString(xml, k .. "#types")), fieldId = getXMLInt(xml, k .. "#fieldId"),
            group = getXMLInt(xml, k .. "#group") or 0, optional = getXMLBool(xml, k .. "#optional") == true,
            state = getXMLString(xml, k .. "#state"), reward = getXMLFloat(xml, k .. "#reward") or 0
        })
    end
    return chain
end

local function convertStep(old, c, oldKind, index)
    local types, typeName, fieldId = old.types, old.type, old.fieldId
    if typeName == nil or typeName == "" then
        typeName = types[1]
    end
    if STEP_STATES[old.state] == nil or fieldId == nil or AK.getFieldById(fieldId) == nil then
        error(string.format("Schritt %d nicht lesbar", index), 0)
    end
    local ha = AK.getFieldAreaHa(fieldId)
    local st = {
        type = typeName, types = table.concat(types, " "), fieldId = fieldId,
        group = c.kind == "multi" and 1 or math.max(old.group, 0),
        optional = isOptional(oldKind, types, old.optional),
        state = STEP_STATES[old.state]
    }
    if st.group == 0 then
        st.group = index
    end
    if st.state == "paid" then
        st.pay = math.floor(old.reward)
    else
        st.pay = AK.round10(AK.estimateTypeReward(typeName, ha) * (AK.factors[typeName .. ":" .. tostring(fieldId)] or 1))
    end
    if st.state ~= "pending" and st.state ~= "skipped" then
        st.farmId = c.farmId
    end
    if st.state == "ready" or st.state == "running" then
        st.readyMonth, st.dueMonth = AK.cal.monthNo(), AK.cal.monthNo() + 1
    end
    if st.state == "pending" or st.state == "ready" then
        AK.pickLease(st, typeName, ha, nil)
    end
    table.insert(c.steps, st)
end

local function convertChain(old)
    local c = {
        kind = KINDS[old.oldKind], state = "active", farmId = old.farmId, tier = old.tier, payFactor = 1,
        bonusPercent = old.bonusPercent, heldMoney = old.heldMoney, vehicle = old.vehicle,
        acceptedMonth = AK.cal.monthNo(), steps = {}
    }
    for index, step in ipairs(old.steps) do
        convertStep(step, c, old.oldKind, index)
    end
    if c.kind == nil or #c.steps == 0 or (c.farmId or 0) == 0 or c.bonusPercent == nil then
        error("unvollstaendig", 0)
    end
    c.areaHa = AK.sumArea(c.steps)
    c.customer, c.customerName = AK.customerOfField(AK.getFieldById(c.steps[1].fieldId))
    AK.addContract(c)
end

---laufende Ketten einer offenen Datei von Version 1 lesen, der Rest faellt weg. Gibt die Anzahl zurueck.
---Ins Buch kommen sie erst mit AK.convertOld, wenn die Felder der Karte da sind. AK.factors muss schon gelesen sein.
function AK.loadV1(xml)
    AK.oldChains = {}
    local i = 0
    while hasXMLProperty(xml, string.format("auftragsketten.chain(%d)", i)) do
        local key = string.format("auftragsketten.chain(%d)", i)
        if getXMLString(xml, key .. "#status") == "active" then
            table.insert(AK.oldChains, readChain(xml, key))
        end
        i = i + 1
    end
    return #AK.oldChains
end

---gelesene alte Ketten ins Buch uebernehmen (einmal, wenn der Spielstand ganz da ist). Die Auftraege dazu findet danach AK.bindLoaded.
function AK.convertOld()
    local list, count = AK.oldChains, 0
    AK.oldChains = nil
    for _, old in ipairs(list or {}) do
        local ok, err = pcall(convertChain, old)
        if ok then
            count = count + 1
        else
            AK.log("Kette %s laesst sich nicht uebernehmen: %s", tostring(old.id), tostring(err))
        end
    end
    if list ~= nil then
        AK.log("Auftragsbuch: %d laufende Ketten uebernommen", count)
    end
end

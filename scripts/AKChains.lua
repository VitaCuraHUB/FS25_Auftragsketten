-- FS25_Auftragsketten - server side: create chains, follow them, pay the bonus
--
-- Chain = {
--   id, kind ("multi"/"prep"/"season"/"bale"), farmId (0 = still offered), fieldId (sequential),
--   status ("offer"/"active"/"done"/"failed"/"ended"), bonusPercent, current, waitHours, bonus,
--   steps = { {type, types = {...}, fieldId, optional, state, reward} }
-- }
-- Step states: "pending" (not generated yet), "waiting" (next, waiting for the field),
-- "offered" (contract exists, not started), "active", "done", "failed", "skipped", "released".

local AK = Auftragsketten

---------------------------------------------------------------------------------------------------
-- Fields
---------------------------------------------------------------------------------------------------

function AK.getFieldById(fieldId)
    if g_fieldManager == nil or fieldId == nil then
        return nil
    end
    if g_fieldManager.getFieldById ~= nil then
        local f = g_fieldManager:getFieldById(fieldId)
        if f ~= nil then
            return f
        end
    end
    for _, f in pairs(g_fieldManager.fields or {}) do
        if f.getId ~= nil and f:getId() == fieldId then
            return f
        end
    end
    return nil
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

---fields that are used by a running sequential chain (other contracts must not take them)
function AK.isReservedField(fieldId, exceptChain)
    if fieldId == nil then
        return false
    end
    for _, id in ipairs(AK.chainOrder) do
        local c = AK.chains[id]
        if c ~= nil and c ~= exceptChain and c.kind ~= AK.KIND_MULTI and (c.status == "offer" or c.status == "active") then
            for _, id2 in ipairs(AK.getChainFields(c)) do
                if id2 == fieldId then
                    return true
                end
            end
        end
    end
    return false
end

function AK.isFieldOwned(field)
    if field.getHasOwner ~= nil then
        local ok, owned = pcall(field.getHasOwner, field)
        if ok then
            return owned == true
        end
    end
    return false
end

function AK.isFieldFree(field, exceptChain)
    if field == nil or field.getId == nil then
        return false
    end
    if field.currentMission ~= nil then
        return false
    end
    if field.isMissionAllowed == false then
        return false
    end
    if AK.isFieldOwned(field) then
        return false
    end
    return not AK.isReservedField(field:getId(), exceptChain)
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

---free fields that are big enough for chains and big contracts (small fields stay single contracts)
function AK.getCandidateFields(minHa)
    local list = {}
    if g_fieldManager == nil then
        return list
    end
    minHa = minHa or AK.cfg("chainMinFieldHa") or 0
    for _, f in pairs(g_fieldManager.fields or {}) do
        if AK.isFieldFree(f) and AK.getAreaOfField(f) >= minHa then
            table.insert(list, f)
        end
    end
    return AK.shuffle(list)
end

---sum range (without bonus) of a tier
function AK.getTierRange(tier)
    if tier == "large" then
        return AK.cfg("tierLargeSum"), AK.cfg("tierLargeMaxSum")
    elseif tier == "medium" then
        return AK.cfg("tierMediumSum"), AK.cfg("tierMediumMaxSum")
    end
    return AK.cfg("chainMinSum"), AK.cfg("tierMediumSum")
end

---game hours since the start of the savegame (for the pause after a large chain)
function AK.getGameHours()
    local env = g_currentMission ~= nil and g_currentMission.environment or nil
    if env == nil then
        return 0
    end
    return (env.currentDay or 0) * 24 + math.floor((env.dayTime or 0) / 3600000)
end

---may a new large chain be offered now? (at most largeMaxOffers at once, pause after one was accepted)
function AK.isLargeAllowed()
    local n = 0
    for _, id in ipairs(AK.chainOrder) do
        local c = AK.chains[id]
        if c ~= nil and c.status == "offer" and c.tier == "large" then
            n = n + 1
        end
    end
    if n >= AK.cfg("largeMaxOffers") then
        return false
    end
    return AK.getGameHours() >= (AK.largeCooldownUntil or 0)
end

---every new chain offer draws its tier (large ones stay rare)
function AK.pickTargetTier()
    local p = {small = AK.cfg("tierProbSmall"), medium = AK.cfg("tierProbMedium"), large = AK.cfg("tierProbLarge")}
    if not AK.isLargeAllowed() then
        p.large = 0
    end
    local total = p.small + p.medium + p.large
    if total <= 0 then
        return "small"
    end
    local r = math.random() * total
    if r < p.small then
        return "small"
    elseif r < p.small + p.medium then
        return "medium"
    end
    return "large"
end

---large only when large was drawn (stays rare); medium and large never far above their planned range
AK.TIER_RANK = {small = 1, medium = 2, large = 3}

function AK.isTierAccepted(chain, target)
    local sum = chain.estSum or 0
    -- the drawn tier decides: never bigger than drawn (keeps the 55/35/10 mix)
    if (AK.TIER_RANK[chain.tier] or 1) > (AK.TIER_RANK[target or "large"] or 3) then
        return false
    end
    if chain.tier == "medium" then
        return sum <= AK.cfg("tierMediumMaxSum") * 1.05
    elseif chain.tier ~= "large" then
        return true
    end
    return target == "large" and sum <= AK.cfg("tierLargeMaxSum") * 1.05
end
---fields sorted for a target sum: those whose estimate fits the tier first
function AK.sortFieldsForTier(fields, estimate, tier)
    local lo, hi = AK.getTierRange(tier)
    local fit, rest = {}, {}
    for _, f in ipairs(fields) do
        local e = estimate(f)
        if e >= lo and e < hi then
            table.insert(fit, f)
        else
            table.insert(rest, {field = f, e = e})
        end
    end
    -- the rest: nearest to the tier first
    local function dist(e)
        if e < lo then
            return lo - e
        end
        return e - hi
    end
    table.sort(rest, function(a, b) return dist(a.e) < dist(b.e) end)
    for _, r in ipairs(rest) do
        table.insert(fit, r.field)
    end
    return fit
end

---------------------------------------------------------------------------------------------------
-- Create one game contract on a chosen field (same trick as other mods: the game's own generator
-- with the field we want)
---------------------------------------------------------------------------------------------------

-- fruits every common seed drill or planter can sow: preferred for our sowing step
AK.EASY_SEED = {WHEAT = true, BARLEY = true, OAT = true, CANOLA = true, SORGHUM = true, MAIZE = true, SOYBEAN = true, SUNFLOWER = true}

---the game refuses every sowing contract on a field without a planned fruit (plannedFruitTypeIndex 0). After our
-- plowing step that is the normal case, so the chain would wait until it gives up. Pick a fruit that can be sown now.
-- Returns true if the field got a fruit (the caller takes it back when no contract came out of it).
---the next sowing contracts should use the crop of this field (nil: free choice again)
function AK.preferSow(typeName, field)
    AK.sowPreferred = typeName == "sowMission" and field ~= nil and field.plannedFruitTypeIndex or nil
end

---can the crop be sown this month? (the game asks with growth mode AND month; with one value it always says yes)
function AK.canSowNow(ft)
    local mission = g_currentMission
    if ft == nil or ft.getIsPlantableInPeriod == nil or mission == nil or mission.environment == nil
        or mission.environment.currentPeriod == nil or mission.missionInfo == nil then
        return ft ~= nil
    end
    local ok, can = pcall(ft.getIsPlantableInPeriod, ft, mission.missionInfo.growthMode, mission.environment.currentPeriod)
    return ok and can == true
end

function AK.planFruitForSowing(field)
    local unknown = FruitType ~= nil and FruitType.UNKNOWN or 0
    if field == nil or type(field.plannedFruitTypeIndex) ~= "number"
        or g_fruitTypeManager == nil or g_fruitTypeManager.getFruitTypes == nil then
        return false
    end
    if field.plannedFruitTypeIndex ~= unknown then
        -- a plan that fits the month stays; one for another season would block the step for months
        for _, ft in pairs(g_fruitTypeManager:getFruitTypes() or {}) do
            if ft.index == field.plannedFruitTypeIndex and AK.canSowNow(ft) then
                return false
            end
        end
    end
    local last = nil
    if field.getFieldState ~= nil then
        local okState, state = pcall(field.getFieldState, field)
        last = okState and type(state) == "table" and state.lastFruitTypeIndex or nil
    end
    -- best group first: easy to sow and not the same fruit as before, then easy, then the rest
    local groups = {{}, {}, {}}
    for _, ft in pairs(g_fruitTypeManager:getFruitTypes() or {}) do
        if ft.allowsSeeding and ft.useForFieldMissions and ft.index ~= nil and ft.index ~= unknown then
            if AK.canSowNow(ft) then
                local g = not AK.EASY_SEED[ft.name or ""] and 3 or (ft.index == last and 2 or 1)
                table.insert(groups[g], ft.index)
            end
        end
    end
    -- fields of the same contract or step get the same crop
    for _, group in ipairs(groups) do
        for _, index in ipairs(group) do
            if index == AK.sowPreferred then
                field.plannedFruitTypeIndex = index
                return true
            end
        end
    end
    local list = #groups[1] > 0 and groups[1] or (#groups[2] > 0 and groups[2] or groups[3])
    if #list == 0 then
        return false
    end
    table.sort(list)
    field.plannedFruitTypeIndex = list[math.random(1, #list)]
    return true
end

---grass chains saved before 0.4.1 have a baling step that the game never offers on grass: pass over it
function AK.fixOldStep(kind, st)
    if kind == AK.KIND_BALE and st.types ~= nil then
        if st.types[1] == "baleMission" then
            st.optional = true
        elseif st.types[1] == "baleWrapMission" then
            st.optional = false
        end
    end
end

---follow-up step on a field that the step before has just cut (see AK.ON_CUT_FIELD)
function AK.tryGenerateFollowUp(typeName, field)
    if not AK.ON_CUT_FIELD[typeName] or field == nil or field.getFieldState == nil
        or g_fruitTypeManager == nil or g_fruitTypeManager.getFruitTypeByIndex == nil then
        return AK.tryGenerateOnField(typeName, field)
    end
    if field.updateState ~= nil then
        pcall(field.updateState, field)
    end
    local ok, state = pcall(field.getFieldState, field)
    local ft = ok and type(state) == "table" and g_fruitTypeManager:getFruitTypeByIndex(state.fruitTypeIndex or 0) or nil
    if ft == nil or ft.cutState == nil or ft.maxHarvestingGrowthState == nil or state.growthState ~= ft.cutState then
        return AK.tryGenerateOnField(typeName, field)
    end
    state.growthState = ft.maxHarvestingGrowthState
    local okGen, mission = pcall(AK.tryGenerateOnField, typeName, field)
    state.growthState = ft.cutState
    return okGen and mission or nil
end

function AK.tryGenerateOnField(typeName, field)
    local before = field ~= nil and field.plannedFruitTypeIndex or nil
    local planned = typeName == "sowMission" and field ~= nil and field.currentMission == nil and AK.planFruitForSowing(field)
    local mission = AK.tryGenerateOnFieldNow(typeName, field)
    if mission == nil and planned then
        field.plannedFruitTypeIndex = before
    end
    return mission
end

function AK.tryGenerateOnFieldNow(typeName, field)
    if g_missionManager == nil or field == nil or field.currentMission ~= nil then
        return nil
    end
    local mt = g_missionManager:getMissionType(typeName)
    if mt == nil or mt.classObject == nil or mt.classObject.tryGenerateMission == nil then
        return nil
    end
    local data = mt.data
    local oldMax = data.maxNumInstances
    data.maxNumInstances = math.max(oldMax or 0, (data.numInstances or 0) + 1)

    local fm = g_fieldManager
    local own = rawget(fm, "getFieldForMission")
    fm.getFieldForMission = function()
        return field
    end
    AK.forcing = true
    local ok, mission = pcall(mt.classObject.tryGenerateMission, mt.classObject)
    fm.getFieldForMission = own
    data.maxNumInstances = oldMax

    if not ok then
        AK.forcing = false
        AK.log("Fehler beim Erzeugen von %s auf Feld %s: %s", typeName, tostring(field:getId()), tostring(mission))
        return nil
    end
    if mission == nil then
        AK.forcing = false
        return nil
    end
    if mission.field ~= field then
        AK.forcing = false
        pcall(mission.delete, mission)
        return nil
    end
    local okReg, err = pcall(g_missionManager.registerMission, g_missionManager, mission, mt)
    AK.forcing = false
    if not okReg then
        AK.log("Fehler beim Anmelden von %s: %s", typeName, tostring(err))
        pcall(mission.delete, mission)
        return nil
    end
    if mission.validate ~= nil then
        local okVal, valid = pcall(mission.validate, mission)
        if okVal and not valid then
            pcall(mission.delete, mission)
            return nil
        end
    end
    AK.debug("Auftrag erzeugt: %s auf Feld %s", typeName, tostring(field:getId()))
    return mission
end

---------------------------------------------------------------------------------------------------
-- New offers
---------------------------------------------------------------------------------------------------

function AK.generateMulti(tier)
    tier = tier or AK.pickTargetTier()
    local types = {}
    for _, t in ipairs(AK.splitWords(AK.cfg("multiTypes"))) do
        if g_missionManager:getMissionType(t) ~= nil then
            table.insert(types, t)
        end
    end
    AK.shuffle(types)
    local minF = AK.cfg("multiMinFields")
    local maxF = AK.cfg("multiMaxFields")
    local maxDist = AK.cfg("multiMaxDistance")
    local lo, hi = AK.getTierRange(tier)
    local all = AK.getCandidateFields(AK.cfg("multiMinFieldHa"))

    for _, t in ipairs(types) do
        local tries = 0
        local rate = AK.getRate(t)
        -- seeds: for a big tier the big fields first, else fields around half the target
        local fields = AK.sortFieldsForTier(all, function(f) return AK.estimateTypeReward(t, AK.getAreaOfField(f)) * 2 end, tier)
        for _, seed in ipairs(fields) do
            if tries >= 12 then
                break
            end
            if AK.isFieldFree(seed) then
                local sx, sz = AK.getFieldPosition(seed)
                -- only try a seed that has enough free neighbours
                local neighbours = {}
                if sx ~= nil then
                    for _, f in ipairs(all) do
                        if f ~= seed and AK.isFieldFree(f) then
                            local x, z = AK.getFieldPosition(f)
                            if x ~= nil then
                                local d = math.sqrt((x - sx) ^ 2 + (z - sz) ^ 2)
                                if d <= maxDist then
                                    table.insert(neighbours, {field = f, dist = d})
                                end
                            end
                        end
                    end
                end
                if #neighbours >= minF - 1 then
                    tries = tries + 1
                    local first = AK.tryGenerateOnField(t, seed)
                    local work = first ~= nil and AK.getWorkKey(first) or nil
                    if first ~= nil then
                        table.sort(neighbours, function(a, b) return a.dist < b.dist end)
                        local parts = {first}
                        local sum = AK.getMissionReward(first)
                        for _, nb in ipairs(neighbours) do
                            if #parts >= maxF or (sum >= lo and #parts >= minF) then
                                break
                            end
                            -- do not overshoot the tier (unless we still need fields)
                            local guess = AK.estimateTypeReward(t, AK.getAreaOfField(nb.field))
                            if AK.isFieldFree(nb.field) and (#parts < minF or sum + guess < hi) then
                                AK.preferSow(t, seed)
                                local m = AK.tryGenerateOnField(t, nb.field)
                                AK.preferSow(nil)
                                -- same work on every field (same crop, same leased vehicles)
                                if m ~= nil and AK.getWorkKey(m) ~= work then
                                    pcall(m.delete, m)
                                    m = nil
                                end
                                if m ~= nil then
                                    table.insert(parts, m)
                                    sum = sum + AK.getMissionReward(m)
                                end
                            end
                        end
                        local chain = nil
                        if #parts >= minF and sum >= AK.cfg("chainMinSum") then
                            chain = {kind = AK.KIND_MULTI, farmId = 0, status = "offer",
                                bonusPercent = AK.cfg("bonusPercent"), current = 1, waitHours = 0, bonus = 0, steps = {}}
                            for _, m in ipairs(parts) do
                                table.insert(chain.steps, {type = t, types = {t}, fieldId = AK.getFieldId(m),
                                    optional = false, state = "offered", reward = 0})
                            end
                            AK.setTier(chain)
                        end
                        -- large only when large was drawn (stays rare)
                        if chain ~= nil and AK.isTierAccepted(chain, tier) then
                            AK.addChain(chain)
                            AK.assignChainVehicle(chain)
                            AK.log("Neues Angebot: Grossauftrag %s, %d Felder, ca. %d EUR, Stufe %s (Ziel %s), Bonus %d %% (Kette %d)",
                                t, #parts, chain.estSum, chain.tier, tier, chain.bonusPercent, chain.id)
                            AK.markDirty()
                            return chain
                        end
                        for _, m in ipairs(parts) do
                            pcall(m.delete, m)
                        end
                    end
                end
            end
        end
    end
    return nil
end

---what the work needs: vehicle variant of the game and crop (harvest); fields of one big contract must match
function AK.getWorkKey(m)
    local parts = {}
    if m.getVehicleVariant ~= nil then
        local ok, v = pcall(m.getVehicleVariant, m)
        if ok and v ~= nil then
            table.insert(parts, tostring(v))
        end
    end
    local fruit = m.fruitTypeIndex or m.fruitType
    if fruit == nil and AK.getTypeName(m) == "harvestMission" and m.field ~= nil and m.field.getFieldState ~= nil then
        local ok, fs = pcall(m.field.getFieldState, m.field)
        if ok and fs ~= nil then
            fruit = fs.fruitTypeIndex
        end
    end
    if fruit ~= nil then
        table.insert(parts, "f" .. tostring(fruit))
    end
    -- the game reads the leased vehicle group per size class of the field: only the same size may share vehicles
    if m.getVehicleSize ~= nil then
        local ok, size = pcall(m.getVehicleSize, m)
        if ok and size ~= nil then
            table.insert(parts, "s" .. tostring(size))
        end
    end
    return table.concat(parts, "/")
end

---leased vehicles of a big contract are leased once: when a field is collected (or fails) while another
---field of the same contract still runs, the vehicles and the lease costs move on to that field
function AK.handOverLease(m)
    if m.vehicles == nil or #m.vehicles == 0 or not m.spawnedVehicles then
        return false
    end
    local chain, index = AK.getEntry(m)
    if chain == nil or index == nil then
        return false
    end
    local group = AK.getGroup(chain, index)
    local work = AK.getWorkKey(m)
    for i, st in ipairs(chain.steps) do
        if i ~= index and (chain.kind == AK.KIND_MULTI or AK.getGroup(chain, i) == group) then
            local other = AK.findMission(st.type, st.fieldId)
            if other ~= nil and other ~= m and other.farmId == m.farmId and other.status == MissionStatus.RUNNING
                and not other.spawnedVehicles and (other.vehicles == nil or #other.vehicles == 0)
                and AK.getWorkKey(other) == work then
                other.vehicles = {}
                for _, v in ipairs(m.vehicles) do
                    table.insert(other.vehicles, v)
                end
                other.vehiclesToLoad = m.vehiclesToLoad
                other.vehicleGroupIdentifier = m.vehicleGroupIdentifier
                other.spawnedVehicles = true
                m.vehicles = {}
                m.spawnedVehicles = false
                if g_messageCenter ~= nil and MessageType ~= nil and MessageType.VEHICLE_RESET ~= nil and other.onVehicleReset ~= nil then
                    pcall(g_messageCenter.subscribe, g_messageCenter, MessageType.VEHICLE_RESET, other.onVehicleReset, other)
                end
                AK.log("Leihgeraete gehen weiter an Feld %s (Kette %d)", tostring(st.fieldId), chain.id)
                return true
            end
        end
    end
    return false
end

---big contract as ONE entry in the contracts list: the entry that stands for all fields
---(a running field first, then a finished one to collect, else the offer); nil = show all
function AK.getMultiLead(chain)
    if chain == nil or chain.kind ~= AK.KIND_MULTI or (chain.status ~= "offer" and chain.status ~= "active" and chain.status ~= "done") then
        return nil
    end
    local running, finished, created = nil, nil, nil
    for _, st in ipairs(chain.steps) do
        local m = AK.findMission(st.type, st.fieldId)
        if m ~= nil then
            if m.status == MissionStatus.RUNNING or m.status == MissionStatus.PREPARING then
                running = running or m
            elseif m.status == MissionStatus.FINISHED then
                if m.finishState ~= MissionFinishState.SUCCESS then
                    return nil
                end
                finished = finished or m
            elseif m.status == MissionStatus.CREATED then
                created = created or m
            end
        end
    end
    if running == nil and finished ~= nil and (g_missionManager == nil or g_missionManager.dismissMission == nil) then
        -- the server cannot collect the other fields together: show every field to collect
        return nil
    end
    return running or finished or created
end

---contracts menu: a field of a big contract that is hidden behind the one entry
function AK.isHiddenPart(m)
    local chain = AK.getEntry(m)
    if chain == nil or chain.kind ~= AK.KIND_MULTI then
        return false
    end
    local lead = AK.getMultiLead(chain)
    return lead ~= nil and lead ~= m
end

---server: collecting one field of a big contract collects every other finished field of it, too
function AK.collectOtherParts(chain, m)
    if g_missionManager == nil or g_missionManager.dismissMission == nil or AK.collecting then
        return
    end
    AK.collecting = true
    for _, st in ipairs(chain.steps) do
        local other = AK.findMission(st.type, st.fieldId)
        if other ~= nil and other ~= m and other.farmId == m.farmId and other.status == MissionStatus.FINISHED
            and other.finishState == MissionFinishState.SUCCESS then
            local ok, err = pcall(g_missionManager.dismissMission, g_missionManager, other)
            if not ok then
                AK.log("Fehler beim gemeinsamen Abrechnen (Feld %s): %s", tostring(st.fieldId), tostring(err))
            end
        end
    end
    AK.collecting = false
end

function AK.getMissionReward(m)
    if m ~= nil and m.getReward ~= nil then
        local ok, r = pcall(m.getReward, m)
        if ok and r ~= nil then
            return r
        end
    end
    return 0
end

---expected sum of the required steps of a template on a field
function AK.estimateTemplate(tpl, field)
    local ha = AK.getAreaOfField(field)
    local sum = 0
    for _, st in ipairs(tpl) do
        if not st.optional then
            sum = sum + AK.estimateTypeReward(st.types[1], ha)
        end
    end
    return sum
end

---first contract of a template on a field, starting at the first step that the field allows
---returns mission, type, step index
function AK.tryTemplateStart(tpl, field, onlyIndex, onlyType)
    for i = 1, #tpl do
        if onlyIndex == nil or i == onlyIndex then
            local types = {}
            if onlyType ~= nil then
                types = {onlyType}
            else
                for _, t in ipairs(tpl[i].types) do
                    if g_missionManager:getMissionType(t) ~= nil then
                        table.insert(types, t)
                    end
                end
                AK.shuffle(types)
            end
            for _, t in ipairs(types) do
                local m = AK.tryGenerateOnField(t, field)
                if m ~= nil then
                    return m, t, i
                end
            end
            if onlyIndex == nil and not tpl[i].optional then
                return nil
            end
        end
    end
    return nil
end

---a large target may use 2 neighbouring fields ("2 Felder nacheinander"): every step on both fields
function AK.findPartnerField(seed, fields)
    local sx, sz = AK.getFieldPosition(seed)
    if sx == nil then
        return {}
    end
    local list = {}
    for _, f in ipairs(fields) do
        if f ~= seed and AK.isFieldFree(f) then
            local x, z = AK.getFieldPosition(f)
            if x ~= nil then
                local d = math.sqrt((x - sx) ^ 2 + (z - sz) ^ 2)
                if d <= AK.cfg("multiMaxDistance") then
                    table.insert(list, {field = f, dist = d})
                end
            end
        end
    end
    table.sort(list, function(a, b) return a.dist < b.dist end)
    return list
end

function AK.generateSequential(kind, tier, wantFields)
    local tpl = AK.TEMPLATES[kind]
    if tpl == nil then
        return nil
    end
    tier = tier or AK.pickTargetTier()
    wantFields = wantFields or ((tier == "large") and 2 or 1)
    local all = AK.getCandidateFields()
    local fields = AK.sortFieldsForTier(all, function(f) return AK.estimateTemplate(tpl, f) * wantFields end, tier)
    local tries = 0
    for _, field in ipairs(fields) do
        if tries >= 25 then
            break
        end
        tries = tries + 1
        local made, madeType, i = AK.tryTemplateStart(tpl, field)
        if made ~= nil then
            local partsMade = {{field = field, mission = made}}
            -- second field: same step, same contract type
            if wantFields > 1 then
                for _, nb in ipairs(AK.findPartnerField(field, all)) do
                    if #partsMade >= wantFields then
                        break
                    end
                    AK.preferSow(madeType, field)
                    local m2 = AK.tryTemplateStart(tpl, nb.field, i, madeType)
                    AK.preferSow(nil)
                    if m2 ~= nil then
                        table.insert(partsMade, {field = nb.field, mission = m2})
                    end
                end
            end
            -- a chain needs at least 2 real steps left, and the wanted number of fields
            local left = 0
            for j = i, #tpl do
                if not tpl[j].optional or j == i then
                    left = left + 1
                end
            end
            local ok = left >= 2 and #partsMade >= wantFields
            local chain = nil
            if ok then
                chain = {kind = kind, farmId = 0, status = "offer", fieldId = field:getId(),
                    bonusPercent = AK.cfg("bonusPercent"), current = i, waitHours = 0, bonus = 0, steps = {}}
                for j = 1, #tpl do
                    for _, p in ipairs(partsMade) do
                        local st = {types = tpl[j].types, fieldId = p.field:getId(), group = j,
                            optional = tpl[j].optional == true, reward = 0}
                        if j < i then
                            st.state = "skipped"
                        elseif j == i then
                            st.state = "offered"
                            st.type = madeType
                        else
                            st.state = "pending"
                        end
                        table.insert(chain.steps, st)
                    end
                end
                local sum = AK.setTier(chain)
                if sum < AK.cfg("chainMinSum") or not AK.isTierAccepted(chain, tier) then
                    ok = false
                end
            end
            if ok then
                AK.addChain(chain)
                AK.assignChainVehicle(chain)
                local names = {}
                local ha = 0
                for _, p in ipairs(partsMade) do
                    table.insert(names, tostring(p.field:getId()))
                    ha = ha + AK.getAreaOfField(p.field)
                end
                AK.log("Neues Angebot: Kette %s auf Feld %s (%.1f ha), Start mit %s, ca. %d EUR, Stufe %s (Ziel %s), Bonus %d %% (Kette %d)",
                    kind, table.concat(names, "+"), ha, madeType, chain.estSum, chain.tier, tier, chain.bonusPercent, chain.id)
                AK.markDirty()
                return chain
            end
            for _, p in ipairs(partsMade) do
                pcall(p.mission.delete, p.mission)
            end
        end
    end
    -- no pair found: a single big field will do
    if wantFields > 1 then
        return AK.generateSequential(kind, tier, 1)
    end
    return nil
end

function AK.generateOffer(kind)
    local tier = AK.pickTargetTier()
    if kind == AK.KIND_MULTI then
        return AK.generateMulti(tier)
    end
    return AK.generateSequential(kind, tier)
end

function AK.getOfferTarget(kind)
    if kind == AK.KIND_MULTI then
        return AK.cfg("offerMulti")
    elseif kind == AK.KIND_PREP then
        return AK.cfg("offerPrep")
    elseif kind == AK.KIND_SEASON then
        return AK.cfg("offerSeason")
    elseif kind == AK.KIND_BALE then
        return AK.cfg("offerBale")
    end
    return 0
end

function AK.fillOffers()
    if not AK.cfg("enabled") then
        return
    end
    AK.learnRates()
    if #g_missionManager.missions >= (MissionManager.MAX_MISSIONS or 999) - 2 then
        return
    end
    -- kinds with the largest gap first; one new offer per call keeps the load small
    local best, bestGap = nil, 0
    for _, kind in ipairs(AK.shuffle({AK.KIND_MULTI, AK.KIND_PREP, AK.KIND_SEASON, AK.KIND_BALE})) do
        local n = 0
        for _, id in ipairs(AK.chainOrder) do
            local c = AK.chains[id]
            if c ~= nil and c.kind == kind and c.status == "offer" then
                n = n + 1
            end
        end
        local gap = AK.getOfferTarget(kind) - n
        if gap > bestGap then
            best, bestGap = kind, gap
        end
    end
    if best ~= nil then
        local ok, err = pcall(AK.generateOffer, best)
        if not ok then
            AK.log("Fehler beim Erzeugen eines Angebots (%s): %s", best, tostring(err))
        end
    end
end

---------------------------------------------------------------------------------------------------
-- Following the chains
---------------------------------------------------------------------------------------------------

function AK.countActiveChains(farmId)
    local n = 0
    for _, id in ipairs(AK.chainOrder) do
        local c = AK.chains[id]
        if c ~= nil and c.farmId == farmId and c.status == "active" then
            n = n + 1
        end
    end
    return n
end

function AK.onStepStarted(chain, index, farmId)
    local st = chain.steps[index]
    if st == nil then
        return
    end
    st.state = "active"
    if chain.status == "offer" then
        chain.status = "active"
        chain.farmId = farmId
        if chain.tier == "large" then
            -- large chains stay rare: a pause before the next large offer
            AK.largeCooldownUntil = AK.getGameHours() + AK.cfg("largeCooldownHours")
        end
        local who = AK.actor
        if chain.kind == AK.KIND_MULTI then
            if who ~= nil then
                AK.notify(farmId, "ak_notify_acceptedBy", who, AK.getChainName(chain))
            else
                AK.notify(farmId, "ak_notify_acceptedMulti", AK.getChainName(chain))
            end
            AK.notify(farmId, "ak_notify_parallel")
        elseif who ~= nil then
            AK.notify(farmId, "ak_notify_acceptedBy", who, AK.getChainName(chain))
        else
            AK.notify(farmId, "ak_notify_accepted", AK.getChainName(chain), tostring(AK.countVisibleSteps(chain)))
        end
        AK.log("Kette %d angenommen von Hof %d", chain.id, farmId)
    elseif AK.actor ~= nil and not AK.autoStarting then
        AK.notify(farmId, "ak_notify_takenContract", AK.actor, "@ak_type_" .. tostring(st.type), tostring(st.fieldId))
    end
    AK.markDirty()
end

---the vehicle replaces the pay of this step's contract: remember the contract itself (saved), so that
---collecting it after a restart pays no money and a later contract on the same field is not affected
function AK.markNoReward(st)
    local m = AK.findMission(st.type, st.fieldId)
    if m == nil or m.status == MissionStatus.DISMISSED or m.status == MissionStatus.CREATED then
        return
    end
    m.akNoReward = true
    if m.getUniqueId ~= nil then
        local id = m:getUniqueId()
        if id ~= nil then
            st.noRewardId = tostring(id)
        end
    end
end

---does this contract pay a vehicle instead of the money? (server: exact contract; client: from the chain data)
function AK.isPaidAsVehicle(mission)
    if mission == nil then
        return false
    end
    if mission.akNoReward then
        return true
    end
    local chain, index = AK.getEntry(mission)
    if chain == nil then
        return AK.vehicleRewards ~= nil and AK.vehicleRewards[AK.getMissionKey(mission) or ""] ~= nil
    end
    local st = chain.steps[index]
    if st == nil then
        return false
    end
    if st.noRewardId ~= nil then
        return mission.getUniqueId ~= nil and tostring(mission:getUniqueId()) == st.noRewardId
    end
    if chain.vehicle == nil then
        return false
    end
    if chain.status == "active" then
        return true
    end
    -- the client does not get the contract ids
    return g_server == nil and chain.status == "done" and st.state == "done"
end

function AK.payBonus(chain, complete)
    local sum = 0
    local done = 0
    for _, st in ipairs(chain.steps) do
        if st.state == "done" then
            sum = sum + (st.reward or 0)
            done = done + 1
        end
    end
    local bonus = AK.calcBonus(chain, sum)
    chain.bonus = bonus
    local held = chain.heldMoney or 0
    chain.heldMoney = 0
    if chain.farmId ~= nil and chain.farmId > 0 then
        if complete and chain.vehicle ~= nil and chain.vehicle.xml ~= nil then
            -- money or vehicle: the vehicle replaces the whole pay (all steps plus bonus, that is the fallback)
            for _, st in ipairs(chain.steps) do
                if st.state == "done" then
                    AK.markNoReward(st)
                end
            end
            chain.noRewardMarked = true
            AK.giveVehicle(chain.farmId, chain.vehicle, sum + bonus)
        elseif bonus + held > 0 then
            -- chain stopped early: the held step money and the bonus for the finished steps
            g_currentMission:addMoney(bonus + held, chain.farmId, MoneyType.MISSIONS, true, true)
        end
    end
    AK.log("Kette %d fertig: %d Schritte, Lohn %d, Bonus %d an Hof %d", chain.id, done, math.floor(sum), bonus, chain.farmId or 0)
    return bonus
end

function AK.releaseOpenParts(chain)
    for _, st in ipairs(chain.steps) do
        if st.state == "offered" then
            local m = AK.findMission(st.type, st.fieldId)
            if m ~= nil and m.status == MissionStatus.CREATED then
                st.state = "released"
            end
        end
    end
    AK.rebuildIndex()
end

function AK.finishChain(chain, status)
    chain.status = status
    if status == "done" or status == "ended" then
        local bonus = AK.payBonus(chain, status == "done")
        if status == "done" and chain.vehicle ~= nil and chain.vehicle.xml ~= nil then
            AK.notify(chain.farmId, "ak_notify_doneVehicle", AK.getChainName(chain), chain.vehicle.name)
        elseif status == "done" then
            AK.notify(chain.farmId, "ak_notify_done", AK.getChainName(chain), tostring(bonus))
        else
            AK.notify(chain.farmId, "ak_notify_ended", AK.getChainName(chain), tostring(bonus))
        end
    else
        -- failed: no bonus, but the step money held back for a vehicle is paid
        if (chain.heldMoney or 0) > 0 and chain.farmId ~= nil and chain.farmId > 0 then
            g_currentMission:addMoney(chain.heldMoney, chain.farmId, MoneyType.MISSIONS, true, true)
        end
        chain.heldMoney = 0
        AK.releaseOpenParts(chain)
        AK.notify(chain.farmId, "ak_notify_failed", AK.getChainName(chain))
        AK.log("Kette %d gescheitert (Hof %d)", chain.id, chain.farmId or 0)
    end
    AK.markDirty()
end

function AK.onMissionFinished(mission, finishState)
    local chain, index = AK.getEntry(mission)
    if chain == nil or chain.status ~= "active" then
        return
    end
    local st = chain.steps[index]
    if st == nil or (st.state ~= "active" and st.state ~= "offered") then
        return
    end
    if finishState == MissionFinishState.SUCCESS then
        st.state = "done"
        local ok, r = pcall(mission.getReward, mission)
        st.reward = (ok and r) or mission.reward or 0
    elseif st.optional and chain.kind ~= AK.KIND_MULTI then
        st.state = "skipped" -- an optional step that was broken off does not spoil the chain
    else
        st.state = "failed"
    end
    AK.markDirty()

    if chain.kind == AK.KIND_MULTI then
        local open = 0
        local nextField = nil
        for _, s in ipairs(chain.steps) do
            if s.state == "failed" then
                AK.finishChain(chain, "failed")
                return
            end
            if s.state == "offered" or s.state == "active" then
                open = open + 1
                nextField = nextField or s.fieldId
            end
        end
        if open == 0 then
            AK.finishChain(chain, "done")
        else
            -- "Field 12 done - go on to field 13 (2 left)"
            AK.notify(chain.farmId, "ak_notify_fieldNext", AK.getChainName(chain), tostring(st.fieldId), tostring(nextField), tostring(open))
        end
        return
    end

    if st.state == "failed" then
        AK.finishChain(chain, "failed")
        return
    end
    -- sequential: the step (group) is done when all its parts (1 or 2 fields) are done
    local g = AK.getGroup(chain, index)
    if AK.countOpenParts(chain, g) > 0 then
        AK.notify(chain.farmId, "ak_notify_partDone", AK.getChainName(chain), tostring(AK.countOpenParts(chain, g)))
        return
    end
    AK.groupFinished(chain, g, st.state == "done")
end

---parts of a group that are not finished yet
function AK.countOpenParts(chain, g)
    local n = 0
    for _, i in ipairs(AK.getGroupParts(chain, g)) do
        local s = chain.steps[i].state
        if s == "offered" or s == "active" or s == "waiting" or s == "pending" then
            n = n + 1
        end
    end
    return n
end

function AK.countWaitingParts(chain, g)
    local n = 0
    for _, i in ipairs(AK.getGroupParts(chain, g)) do
        local s = chain.steps[i].state
        if s == "waiting" or s == "pending" then
            n = n + 1
        end
    end
    return n
end

---a part of the group is (or was) a contract
function AK.isGroupStarted(chain, g)
    for _, i in ipairs(AK.getGroupParts(chain, g)) do
        local s = chain.steps[i].state
        if s == "offered" or s == "active" or s == "done" then
            return true
        end
    end
    return false
end

function AK.isGroupOptional(chain, g)
    local parts = AK.getGroupParts(chain, g)
    return parts[1] ~= nil and chain.steps[parts[1]].optional == true
end

function AK.setGroupWaiting(chain, g, state)
    for _, i in ipairs(AK.getGroupParts(chain, g)) do
        local st = chain.steps[i]
        if st.state == "pending" or st.state == "waiting" then
            st.state = state
        end
    end
end

---group g is over: next group or the end of the chain
function AK.groupFinished(chain, g, notify)
    if g >= AK.getGroupCount(chain) then
        AK.finishChain(chain, "done")
        return
    end
    chain.current = g + 1
    AK.setGroupWaiting(chain, chain.current, "waiting")
    chain.waitHours = 0
    AK.markDirty()
    if notify then
        AK.notify(chain.farmId, "ak_notify_stepDone", AK.getChainName(chain))
    end
    AK.advance(chain)
end

---try to create the next step of a sequential chain; true when a contract is waiting now
function AK.advance(chain)
    if chain.status ~= "active" or chain.kind == AK.KIND_MULTI then
        return false
    end
    for _, fid in ipairs(AK.getChainFields(chain)) do
        local field = AK.getFieldById(fid)
        if field == nil or AK.isFieldOwned(field) then
            AK.log("Kette %d: Feld %s wurde gekauft - Kette endet", chain.id, tostring(fid))
            AK.finishChain(chain, "ended")
            return false
        end
    end
    chain.fieldBusy = false
    local groups = AK.getGroupCount(chain)
    local started = AK.isGroupStarted(chain, chain.current)
    for g = chain.current, groups do
        -- a running step only gets its missing parts; later steps wait for it
        if g > chain.current and started then
            return false
        end
        local madeType = nil
        for _, i in ipairs(AK.getGroupParts(chain, g)) do
            if chain.steps[i].type ~= nil then
                madeType = chain.steps[i].type
            end
        end
        local madeAny = false
        for _, i in ipairs(AK.getGroupParts(chain, g)) do
            local st = chain.steps[i]
            if st.state == "waiting" or st.state == "pending" then
                local field = AK.getFieldById(st.fieldId)
                local busy = false
                local cm = field.currentMission
                if cm ~= nil then
                    local c2 = AK.getEntry(cm)
                    if c2 == nil and cm.status == MissionStatus.CREATED then
                        -- a normal offer on our field that nobody took is removed to make room
                        AK.debug("Kette %d: entferne fremdes Angebot auf Feld %s", chain.id, tostring(st.fieldId))
                        pcall(cm.delete, cm)
                    else
                        -- usually our own finished step that is not paid out yet: try again when the field is free
                        busy = true
                        chain.fieldBusy = true
                    end
                end
                if not busy then
                    local types = {}
                    if madeType ~= nil then
                        table.insert(types, madeType)
                    end
                    for _, t in ipairs(st.types or {}) do
                        if t ~= madeType then
                            table.insert(types, t)
                        end
                    end
                    for _, t in ipairs(types) do
                        if AK.tryGenerateFollowUp(t, field) ~= nil then
                            st.type = t
                            st.state = "offered"
                            madeType = madeType or t
                            madeAny = true
                            AK.preferSow(t, field)
                            break
                        end
                    end
                    -- straw: right after the harvest or never (other crops have none) - do not hold back the bonus
                    if st.state ~= "offered" and g == chain.current and g == groups and AK.isStrawGroup(chain, g) then
                        st.state = "skipped"
                        AK.markDirty()
                    end
                end
            end
        end
        AK.preferSow(nil)
        if madeAny then
            for gg = chain.current, g - 1 do
                AK.setGroupWaiting(chain, gg, "skipped")
            end
            local newGroup = (g ~= chain.current) or not started
            -- an expired offer of the same step keeps its waiting time, so that the limit can run out
            if g ~= chain.current then
                chain.waitHours = 0
            end
            chain.current = g
            if newGroup then
                local fields = {}
                for _, i in ipairs(AK.getGroupParts(chain, g)) do
                    if chain.steps[i].state == "offered" then
                        table.insert(fields, tostring(chain.steps[i].fieldId))
                    end
                end
                local first = AK.getGroupParts(chain, g)[1]
                AK.notify(chain.farmId, "ak_notify_nextReady", AK.getChainName(chain),
                    tostring(AK.getVisibleStepNumber(chain, first)), tostring(AK.countVisibleSteps(chain)), table.concat(fields, ", "))
                AK.log("Kette %d: naechster Schritt %s auf Feld %s", chain.id, tostring(madeType), table.concat(fields, ", "))
            end
            AK.rebuildIndex()
            AK.markDirty()
            return true
        end
        if g == chain.current and AK.isStrawGroup(chain, g) and AK.countOpenParts(chain, g) == 0 then
            AK.groupFinished(chain, g, false)
            return false
        end
        if started or chain.fieldBusy or not AK.isGroupOptional(chain, g) then
            return false
        end
    end
    return false
end

function AK.isStrawGroup(chain, g)
    local first = AK.getGroupParts(chain, g)[1]
    local types = first ~= nil and chain.steps[first].types or nil
    return types ~= nil and #types == 1 and types[1] == "baleMission"
end

function AK.getWaitLimit(chain)
    if chain.kind == AK.KIND_SEASON then
        return AK.cfg("waitSeasonHours")
    elseif chain.kind == AK.KIND_BALE then
        return AK.cfg("waitBaleHours")
    end
    return AK.cfg("waitPrepHours")
end

---the current step has offers but nothing was accepted yet
function AK.isGroupOnlyOffered(chain, g)
    local offered = false
    for _, i in ipairs(AK.getGroupParts(chain, g)) do
        local s = chain.steps[i].state
        if s == "active" or s == "done" then
            return false
        end
        if s == "offered" then
            offered = true
        end
    end
    return offered
end

---an offer of the current step expired unaccepted: wait again; only after the waiting limit the
---step is skipped (optional) or the chain ends with the bonus - never "failed"
function AK.offerExpired(chain, index)
    local g = AK.getGroup(chain, index)
    chain.steps[index].state = "waiting"
    AK.rebuildIndex()
    AK.markDirty()
    if g ~= chain.current or AK.isGroupStarted(chain, g) then
        return
    end
    local opt = AK.isGroupOptional(chain, g)
    local limit = opt and AK.cfg("waitOptionalHours") or AK.getWaitLimit(chain)
    if (chain.waitHours or 0) < limit then
        return
    end
    if opt then
        AK.setGroupWaiting(chain, g, "skipped")
        AK.groupFinished(chain, g, false)
    else
        AK.log("Kette %d: Schritt nicht angenommen (%d Std.) - Kette endet mit Bonus", chain.id, chain.waitHours)
        AK.finishChain(chain, "ended")
    end
end

---every open part of the group is only an offer (nothing running, nothing to be created)
function AK.isGroupUntaken(chain, g)
    local offered = false
    for _, i in ipairs(AK.getGroupParts(chain, g)) do
        local s = chain.steps[i].state
        if s == "active" or s == "waiting" or s == "pending" then
            return false
        end
        offered = offered or s == "offered"
    end
    return offered
end

---take back the offers of a group and go on with the next one
function AK.dropOffers(chain, g)
    local missions = {}
    for _, i in ipairs(AK.getGroupParts(chain, g)) do
        local st = chain.steps[i]
        if st.state == "offered" then
            table.insert(missions, AK.findMission(st.type, st.fieldId))
            st.state = "skipped"
        end
    end
    AK.rebuildIndex()
    for _, m in ipairs(missions) do
        if m.status == MissionStatus.CREATED then
            pcall(m.delete, m)
        end
    end
    AK.log("Kette %d: freiwilliger Schritt nicht angenommen - weiter ohne", chain.id)
    AK.groupFinished(chain, g, false)
end

function AK.onHourChanged()
    if not AK.getIsServer() or not AK.isInitialized then
        return
    end
    for _, id in ipairs(AK.chainOrder) do
        local c = AK.chains[id]
        if c ~= nil and c.status == "active" and c.kind ~= AK.KIND_MULTI then
            local g = c.current
            if AK.isGroupOptional(c, g) and AK.isGroupUntaken(c, g) then
                -- optional step that nobody wants: do not hold back the rest of the chain for ever
                c.waitHours = (c.waitHours or 0) + 1
                if c.waitHours >= AK.cfg("waitOptionalHours") then
                    AK.dropOffers(c, g)
                end
            elseif AK.countWaitingParts(c, g) == 0 and AK.isGroupOnlyOffered(c, g) then
                c.waitHours = (c.waitHours or 0) + 1
            elseif AK.countWaitingParts(c, g) > 0 and not c.fieldBusy then
                c.waitHours = (c.waitHours or 0) + 1
                if not AK.advance(c) and c.status == "active" and AK.countWaitingParts(c, g) > 0 then
                    local opt = AK.isGroupOptional(c, g)
                    local limit = opt and AK.cfg("waitOptionalHours") or AK.getWaitLimit(c)
                    if AK.isGroupStarted(c, g) then
                        -- one field of the step came, the other one does not: go on without it
                        if c.waitHours >= limit then
                            AK.log("Kette %d: Teil kam nicht zustande (%d Std.) - weiter ohne", c.id, c.waitHours)
                            AK.setGroupWaiting(c, g, "skipped")
                            AK.markDirty()
                            if AK.countOpenParts(c, g) == 0 then
                                AK.groupFinished(c, g, false)
                            end
                        end
                    elseif opt and c.waitHours >= limit then
                        AK.setGroupWaiting(c, g, "skipped")
                        AK.groupFinished(c, g, false)
                    elseif not opt and c.waitHours >= limit then
                        AK.log("Kette %d: Schritt kam nicht zustande (%d Std. gewartet) - Kette endet mit Bonus", c.id, c.waitHours)
                        AK.finishChain(c, "ended")
                    end
                end
            end
        end
    end
end

---is the contract of this step still there? With a remembered contract id only exactly that one counts,
---so a new contract on the same field does not keep the finished chain alive
function AK.hasStepContract(st)
    if st.noRewardId == nil then
        return AK.findMission(st.type, st.fieldId) ~= nil
    end
    for _, m in ipairs(g_missionManager.missions) do
        if m.getUniqueId ~= nil and tostring(m:getUniqueId()) == st.noRewardId then
            return true
        end
    end
    return false
end

---regular check (server, every few seconds)
function AK.maintain()
    local removeIds = {}
    for _, id in ipairs(AK.chainOrder) do
        local c = AK.chains[id]
        if c ~= nil and (c.status == "offer" or c.status == "active") then
            -- keep the expected sum for the players' display up to date
            local est = math.floor(AK.estimateChainSum(c))
            if math.abs(est - (c.estSum or 0)) >= 100 then
                c.estSum = est
                AK.markDirty()
            end
        end
        if c ~= nil then
            if c.status == "offer" then
                local missing = false
                for _, st in ipairs(c.steps) do
                    if st.state == "offered" and AK.findMission(st.type, st.fieldId) == nil then
                        missing = true
                    end
                end
                if missing then
                    -- expired offer: the other parts stay as normal contracts
                    AK.releaseOpenParts(c)
                    table.insert(removeIds, id)
                end
            elseif c.status == "active" then
                -- the finished step was paid out (field free again) or a part of the step is missing: try again
                if c.kind ~= AK.KIND_MULTI and AK.countWaitingParts(c, c.current) > 0 then
                    c.retryIn = (c.retryIn or 0) - 2000
                    local due = c.retryIn <= 0
                    if c.fieldBusy then
                        due = true
                        for _, i in ipairs(AK.getGroupParts(c, c.current)) do
                            local f = AK.getFieldById(c.steps[i].fieldId)
                            if f ~= nil and f.currentMission ~= nil and AK.getEntry(f.currentMission) ~= nil
                                and f.currentMission.status ~= MissionStatus.CREATED then
                                due = false
                            end
                        end
                    elseif not AK.isGroupStarted(c, c.current) then
                        due = false -- nothing running: the hourly check does it
                    end
                    if due then
                        c.retryIn = 30000
                        AK.advance(c)
                    end
                end
                for _, st in ipairs(c.steps) do
                    if c.status == "active" and (st.state == "offered" or st.state == "active") and AK.findMission(st.type, st.fieldId) == nil then
                        if c.kind == AK.KIND_MULTI then
                            st.state = "skipped"
                            AK.markDirty()
                        elseif st.state == "offered" then
                            for i, s2 in ipairs(c.steps) do
                                if s2 == st then
                                    AK.offerExpired(c, i)
                                end
                            end
                        else
                            st.state = "failed"
                            AK.finishChain(c, "failed")
                            break
                        end
                    end
                end
                if c.kind == AK.KIND_MULTI and c.status == "active" then
                    local open, done = 0, 0
                    for _, st in ipairs(c.steps) do
                        if st.state == "offered" or st.state == "active" then
                            open = open + 1
                        elseif st.state == "done" then
                            done = done + 1
                        end
                    end
                    if open == 0 then
                        AK.finishChain(c, done > 0 and "done" or "failed")
                    end
                end
            else
                -- savegames of 0.3.x: finished, not yet collected contracts of a vehicle chain
                if c.status == "done" and c.vehicle ~= nil and c.vehicle.xml ~= nil and not c.noRewardMarked then
                    c.noRewardMarked = true
                    for _, st in ipairs(c.steps) do
                        if st.state == "done" then
                            AK.markNoReward(st)
                        end
                    end
                end
                -- finished chains disappear when none of their contracts is left
                local left = false
                for _, st in ipairs(c.steps) do
                    if st.type ~= nil and st.state ~= "skipped" and st.state ~= "released" and st.state ~= "pending"
                        and AK.hasStepContract(st) then
                        left = true
                    end
                end
                if not left then
                    table.insert(removeIds, id)
                end
            end
        end
    end
    for _, id in ipairs(removeIds) do
        AK.removeChain(id)
        AK.markDirty()
    end
    AK.cleanFactors()
    AK.cleanVehicleRewards()
    AK.processVehicles()
end

---factors of contracts that are gone are not needed any more
function AK.cleanFactors()
    local exists = {}
    for _, m in ipairs(g_missionManager.missions) do
        local key = AK.getMissionKey(m)
        if key ~= nil then
            exists[key] = true
        end
    end
    for key, _ in pairs(AK.factors) do
        if not exists[key] then
            AK.factors[key] = nil
        end
    end
end

---parts that the server starts for the owner: the other fields of a multi field contract, and the
---second field of a step of a chain over 2 fields (once the first one was accepted)
function AK.getAutoStartParts(c)
    local list = {}
    if c.kind == AK.KIND_MULTI then
        for i, _ in ipairs(c.steps) do
            table.insert(list, i)
        end
        return list
    end
    local parts = AK.getGroupParts(c, c.current)
    local running = false
    for _, i in ipairs(parts) do
        if c.steps[i].state == "active" or c.steps[i].state == "done" then
            running = true
        end
    end
    if running then
        return parts
    end
    return list
end

function AK.autoStartParts()
    for _, id in ipairs(AK.chainOrder) do
        local c = AK.chains[id]
        if c ~= nil and c.status == "active" then
            for _, i in ipairs(AK.getAutoStartParts(c)) do
                local st = c.steps[i]
                if st.state == "offered" then
                    local m = AK.findMission(st.type, st.fieldId)
                    if m ~= nil and m.status == MissionStatus.CREATED then
                        for _, other in ipairs(g_missionManager.missions) do
                            if other.status == MissionStatus.PREPARING then
                                return
                            end
                        end
                        AK.autoStarting = true
                        local ok, state = pcall(g_missionManager.startMission, g_missionManager, m, c.farmId, false)
                        AK.autoStarting = false
                        if not ok then
                            AK.log("Fehler beim Starten von Teil %s/%s: %s", tostring(st.type), tostring(st.fieldId), tostring(state))
                            st.state = "skipped"
                            AK.markDirty()
                        elseif state ~= MissionStartState.OK then
                            AK.log("Teil %s auf Feld %s nicht gestartet (Status %s)", tostring(st.type), tostring(st.fieldId), tostring(state))
                            if state == MissionStartState.NOT_AVAILABLE_ANYMORE then
                                st.state = "skipped"
                                AK.markDirty()
                            end
                        end
                        return
                    end
                end
            end
        end
    end
end

---------------------------------------------------------------------------------------------------
-- Size mix of the normal offers
---------------------------------------------------------------------------------------------------

function AK.checkQuota(mission)
    if mission == nil or mission.status ~= MissionStatus.CREATED then
        return
    end
    if AK.getEntry(mission) ~= nil then
        return
    end
    local counts = {small = 0, medium = 0, large = 0}
    local total = 0
    for _, m in ipairs(g_missionManager.missions) do
        if m.status == MissionStatus.CREATED and AK.getEntry(m) == nil then
            local s = AK.getSizeClass(m)
            if s ~= nil then
                counts[s] = counts[s] + 1
                total = total + 1
            end
        end
    end
    if total < AK.cfg("quotaMinOffers") then
        return
    end
    local size = AK.getSizeClass(mission)
    local share = AK.cfg("shareSmall")
    if size == "medium" then
        share = AK.cfg("shareMedium")
    elseif size == "large" then
        share = AK.cfg("shareLarge")
    end
    local allowed = math.ceil(share * total) + AK.cfg("quotaSlack")
    if counts[size] > allowed then
        AK.debug("Groessen-Mix: %s entfernt (%s %d von %d, erlaubt %d)", tostring(AK.getTypeName(mission)), size, counts[size], total, allowed)
        g_missionManager:markMissionForDeletion(mission)
    end
end

---------------------------------------------------------------------------------------------------
-- Names
---------------------------------------------------------------------------------------------------

function AK.getStepTypeTitle(typeName)
    return AK.text("ak_type_" .. tostring(typeName))
end

function AK.getChainName(chain)
    if chain == nil then
        return ""
    end
    if chain.kind == AK.KIND_MULTI then
        local t = chain.steps[1] ~= nil and chain.steps[1].type or ""
        return AK.text("ak_name_multi", AK.getStepTypeTitle(t), #chain.steps)
    end
    local fields = AK.getChainFields(chain)
    local names = {}
    for _, id in ipairs(fields) do
        table.insert(names, tostring(id))
    end
    return AK.text("ak_name_" .. chain.kind, #names > 0 and table.concat(names, " + ") or "?")
end

---------------------------------------------------------------------------------------------------
-- Saving (server, savegame folder)
---------------------------------------------------------------------------------------------------

function AK.getSavePath()
    local info = g_currentMission ~= nil and g_currentMission.missionInfo or nil
    if info == nil or info.savegameDirectory == nil then
        return nil
    end
    return info.savegameDirectory .. "/" .. AK.SAVE_FILENAME
end

function AK.save()
    local path = AK.getSavePath()
    if path == nil then
        return
    end
    local xml = createXMLFile("AKSave", path, "auftragsketten")
    if xml == nil or xml == 0 then
        AK.log("FEHLER: kann %s nicht schreiben", path)
        return
    end
    setXMLInt(xml, "auftragsketten#version", 1)
    setXMLInt(xml, "auftragsketten#nextId", AK.nextId)
    setXMLFloat(xml, "auftragsketten#largeCooldownUntil", AK.largeCooldownUntil or 0)
    AK.saveVehicles(xml)
    local fi = 0
    for key, f in pairs(AK.factors) do
        local fk = string.format("auftragsketten.factor(%d)", fi)
        setXMLString(xml, fk .. "#key", key)
        setXMLFloat(xml, fk .. "#f", f)
        fi = fi + 1
    end
    local i = 0
    for _, id in ipairs(AK.chainOrder) do
        local c = AK.chains[id]
        if c ~= nil then
            local k = string.format("auftragsketten.chain(%d)", i)
            setXMLInt(xml, k .. "#id", c.id)
            setXMLString(xml, k .. "#kind", c.kind)
            setXMLInt(xml, k .. "#farmId", c.farmId or 0)
            setXMLInt(xml, k .. "#fieldId", c.fieldId or 0)
            setXMLString(xml, k .. "#status", c.status)
            setXMLInt(xml, k .. "#bonusPercent", c.bonusPercent or 0)
            setXMLString(xml, k .. "#tier", c.tier or "small")
            setXMLInt(xml, k .. "#current", c.current or 1)
            setXMLInt(xml, k .. "#waitHours", c.waitHours or 0)
            setXMLInt(xml, k .. "#bonus", c.bonus or 0)
        setXMLInt(xml, k .. "#heldMoney", math.floor(c.heldMoney or 0))
            if c.noRewardMarked then
                setXMLBool(xml, k .. "#noRewardMarked", true)
            end
            if c.vehicle ~= nil and c.vehicle.xml ~= nil then
                AK.saveVehicleData(xml, k .. ".vehicle", c.vehicle)
            end
            for j, st in ipairs(c.steps) do
                local sk = string.format("%s.step(%d)", k, j - 1)
                setXMLString(xml, sk .. "#type", st.type or "")
                setXMLString(xml, sk .. "#types", table.concat(st.types or {}, " "))
                setXMLInt(xml, sk .. "#fieldId", st.fieldId or 0)
                setXMLInt(xml, sk .. "#group", st.group or 0)
                setXMLBool(xml, sk .. "#optional", st.optional == true)
                setXMLString(xml, sk .. "#state", st.state)
                setXMLFloat(xml, sk .. "#reward", st.reward or 0)
                if st.noRewardId ~= nil then
                    setXMLString(xml, sk .. "#noRewardId", st.noRewardId)
                end
            end
            i = i + 1
        end
    end
    saveXMLFile(xml)
    delete(xml)
    -- no console on the dedicated server: the status goes to the log with every save
    if AK.consoleStatus ~= nil then
        AK.log("Status beim Speichern: %s", AK:consoleStatus())
    end
    if AK.getVehicleCounter ~= nil and next(AK.vehicleStats) ~= nil then
        AK.log("Fahrzeug-Zaehler (Angebote/moegliche Auftraege, geliefert): %s", AK.getVehicleCounter())
    end
end

function AK.load()
    local path = AK.getSavePath()
    if path == nil or not fileExists(path) then
        return
    end
    local xml = loadXMLFile("AKSave", path)
    if xml == nil or xml == 0 then
        return
    end
    AK.chains = {}
    AK.chainOrder = {}
    local i = 0
    while true do
        local k = string.format("auftragsketten.chain(%d)", i)
        if not hasXMLProperty(xml, k) then
            break
        end
        local c = {
            id = getXMLInt(xml, k .. "#id"),
            kind = getXMLString(xml, k .. "#kind"),
            farmId = getXMLInt(xml, k .. "#farmId") or 0,
            fieldId = getXMLInt(xml, k .. "#fieldId"),
            status = getXMLString(xml, k .. "#status") or "offer",
            bonusPercent = getXMLInt(xml, k .. "#bonusPercent") or AK.cfg("bonusPercent"),
            tier = getXMLString(xml, k .. "#tier") or "small",
            current = getXMLInt(xml, k .. "#current") or 1,
            waitHours = getXMLInt(xml, k .. "#waitHours") or 0,
            bonus = getXMLInt(xml, k .. "#bonus") or 0,
            heldMoney = getXMLInt(xml, k .. "#heldMoney") or 0,
            noRewardMarked = getXMLBool(xml, k .. "#noRewardMarked") == true,
            steps = {}
        }
        if c.fieldId == 0 then
            c.fieldId = nil
        end
        local j = 0
        while true do
            local sk = string.format("%s.step(%d)", k, j)
            if not hasXMLProperty(xml, sk) then
                break
            end
            local t = getXMLString(xml, sk .. "#type")
            if t == "" then
                t = nil
            end
            local grp = getXMLInt(xml, sk .. "#group")
            if grp == 0 then
                grp = nil
            end
            table.insert(c.steps, {
                type = t,
                group = grp,
                types = AK.splitWords(getXMLString(xml, sk .. "#types")),
                fieldId = getXMLInt(xml, sk .. "#fieldId"),
                optional = getXMLBool(xml, sk .. "#optional") == true,
                state = getXMLString(xml, sk .. "#state") or "pending",
                reward = getXMLFloat(xml, sk .. "#reward") or 0,
                noRewardId = getXMLString(xml, sk .. "#noRewardId")
            })
            AK.fixOldStep(c.kind, c.steps[#c.steps])
            j = j + 1
        end
        c.vehicle = AK.loadVehicleData(xml, k .. ".vehicle")
        if c.id ~= nil and c.kind ~= nil and #c.steps > 0 then
            AK.addChain(c)
        end
        i = i + 1
    end
    AK.nextId = math.max(AK.nextId, getXMLInt(xml, "auftragsketten#nextId") or 1)
    AK.largeCooldownUntil = getXMLFloat(xml, "auftragsketten#largeCooldownUntil") or 0
    AK.loadVehicles(xml)
    AK.factors = {}
    local fi = 0
    while true do
        local fk = string.format("auftragsketten.factor(%d)", fi)
        if not hasXMLProperty(xml, fk) then
            break
        end
        local key = getXMLString(xml, fk .. "#key")
        local f = getXMLFloat(xml, fk .. "#f")
        if key ~= nil and f ~= nil and f > 0 then
            AK.factors[key] = f
        end
        fi = fi + 1
    end
    delete(xml)
    AK.log("%d Ketten aus dem Spielstand geladen", #AK.chainOrder)
end

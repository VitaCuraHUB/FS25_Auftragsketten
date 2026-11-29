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
        if c ~= nil and c ~= exceptChain and c.kind ~= AK.KIND_MULTI and c.fieldId == fieldId
            and (c.status == "offer" or c.status == "active") then
            return true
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
function AK.getCandidateFields()
    local list = {}
    if g_fieldManager == nil then
        return list
    end
    local minHa = AK.cfg("chainMinFieldHa") or 0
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
        return AK.cfg("tierMediumSum"), AK.cfg("tierLargeSum")
    end
    return AK.cfg("chainMinSum"), AK.cfg("tierMediumSum")
end

---the tier that is missing most among the offered chains (by the wanted mix)
function AK.pickTargetTier()
    local cnt = {small = 0, medium = 0, large = 0}
    local total = 0
    for _, id in ipairs(AK.chainOrder) do
        local c = AK.chains[id]
        if c ~= nil and c.status == "offer" and cnt[c.tier or "small"] ~= nil then
            cnt[c.tier or "small"] = cnt[c.tier or "small"] + 1
            total = total + 1
        end
    end
    local shares = {small = AK.cfg("tierShareSmall"), medium = AK.cfg("tierShareMedium"), large = AK.cfg("tierShareLarge")}
    local best, bestGap = "small", -math.huge
    for _, t in ipairs(AK.shuffle({"small", "medium", "large"})) do
        local gap = shares[t] * (total + 1) - cnt[t]
        if gap > bestGap then
            best, bestGap = t, gap
        end
    end
    return best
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

function AK.tryGenerateOnField(typeName, field)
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
    local all = AK.getCandidateFields()

    for _, t in ipairs(types) do
        local tries = 0
        local rate = AK.getRate(t)
        -- seeds: for a big tier the big fields first, else fields around half the target
        local fields = AK.sortFieldsForTier(all, function(f) return AK.getAreaOfField(f) * rate * 2 end, tier)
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
                    if first ~= nil then
                        table.sort(neighbours, function(a, b) return a.dist < b.dist end)
                        local parts = {first}
                        local sum = AK.getMissionReward(first)
                        for _, nb in ipairs(neighbours) do
                            if #parts >= maxF or (sum >= lo and #parts >= minF) then
                                break
                            end
                            -- do not overshoot the tier (unless we still need fields)
                            local guess = AK.getAreaOfField(nb.field) * rate
                            if AK.isFieldFree(nb.field) and (#parts < minF or sum + guess < hi) then
                                local m = AK.tryGenerateOnField(t, nb.field)
                                if m ~= nil then
                                    table.insert(parts, m)
                                    sum = sum + AK.getMissionReward(m)
                                end
                            end
                        end
                        if #parts >= minF and sum >= AK.cfg("chainMinSum") then
                            local chain = {kind = AK.KIND_MULTI, farmId = 0, status = "offer",
                                bonusPercent = AK.cfg("bonusPercent"), current = 1, waitHours = 0, bonus = 0, steps = {}}
                            for _, m in ipairs(parts) do
                                table.insert(chain.steps, {type = t, types = {t}, fieldId = AK.getFieldId(m),
                                    optional = false, state = "offered", reward = 0})
                            end
                            AK.setTier(chain)
                            AK.addChain(chain)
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
            sum = sum + AK.getRate(st.types[1]) * ha
        end
    end
    return sum
end

function AK.generateSequential(kind, tier)
    local tpl = AK.TEMPLATES[kind]
    if tpl == nil then
        return nil
    end
    tier = tier or AK.pickTargetTier()
    local fields = AK.sortFieldsForTier(AK.getCandidateFields(), function(f) return AK.estimateTemplate(tpl, f) end, tier)
    local tries = 0
    for _, field in ipairs(fields) do
        if tries >= 25 then
            break
        end
        tries = tries + 1
        for i = 1, #tpl do
            local made, madeType = nil, nil
            local types = {}
            for _, t in ipairs(tpl[i].types) do
                if g_missionManager:getMissionType(t) ~= nil then
                    table.insert(types, t)
                end
            end
            for _, t in ipairs(AK.shuffle(types)) do
                made = AK.tryGenerateOnField(t, field)
                if made ~= nil then
                    madeType = t
                    break
                end
            end
            if made ~= nil then
                -- a chain needs at least 2 real steps left
                local left = 0
                for j = i, #tpl do
                    if not tpl[j].optional or j == i then
                        left = left + 1
                    end
                end
                if left < 2 then
                    pcall(made.delete, made)
                    break
                end
                local chain = {kind = kind, farmId = 0, status = "offer", fieldId = field:getId(),
                    bonusPercent = AK.cfg("bonusPercent"), current = i, waitHours = 0, bonus = 0, steps = {}}
                for j = 1, #tpl do
                    local st = {types = tpl[j].types, fieldId = field:getId(), optional = tpl[j].optional == true, reward = 0}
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
                local sum = AK.setTier(chain)
                if sum < AK.cfg("chainMinSum") then
                    pcall(made.delete, made)
                    break
                end
                AK.addChain(chain)
                AK.log("Neues Angebot: Kette %s auf Feld %s (%.1f ha), Start mit %s, ca. %d EUR, Stufe %s (Ziel %s), Bonus %d %% (Kette %d)",
                    kind, tostring(field:getId()), AK.getAreaOfField(field), madeType, chain.estSum, chain.tier, tier, chain.bonusPercent, chain.id)
                AK.markDirty()
                return chain
            end
            if not tpl[i].optional then
                break
            end
        end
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
        AK.notify(farmId, "ak_notify_accepted", AK.getChainName(chain), tostring(AK.countVisibleSteps(chain)))
        AK.log("Kette %d angenommen von Hof %d", chain.id, farmId)
    end
    AK.markDirty()
end

function AK.payBonus(chain)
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
    if bonus > 0 and chain.farmId ~= nil and chain.farmId > 0 then
        g_currentMission:addMoney(bonus, chain.farmId, MoneyType.MISSIONS, true, true)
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
        local bonus = AK.payBonus(chain)
        if status == "done" then
            AK.notify(chain.farmId, "ak_notify_done", AK.getChainName(chain), tostring(bonus))
        else
            AK.notify(chain.farmId, "ak_notify_ended", AK.getChainName(chain), tostring(bonus))
        end
    else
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
    else
        st.state = "failed"
    end
    AK.markDirty()

    if chain.kind == AK.KIND_MULTI then
        local open = 0
        for _, s in ipairs(chain.steps) do
            if s.state == "failed" then
                AK.finishChain(chain, "failed")
                return
            end
            if s.state == "offered" or s.state == "active" then
                open = open + 1
            end
        end
        if open == 0 then
            AK.finishChain(chain, "done")
        else
            AK.notify(chain.farmId, "ak_notify_partDone", AK.getChainName(chain), tostring(open))
        end
        return
    end

    if st.state == "failed" then
        AK.finishChain(chain, "failed")
        return
    end
    -- sequential: next step
    if index >= #chain.steps then
        AK.finishChain(chain, "done")
        return
    end
    chain.current = index + 1
    chain.steps[chain.current].state = "waiting"
    chain.waitHours = 0
    AK.notify(chain.farmId, "ak_notify_stepDone", AK.getChainName(chain))
    AK.advance(chain)
end

---try to create the next step of a sequential chain; true when a contract is waiting now
function AK.advance(chain)
    if chain.status ~= "active" or chain.kind == AK.KIND_MULTI then
        return false
    end
    local field = AK.getFieldById(chain.fieldId)
    if field == nil then
        AK.finishChain(chain, "ended")
        return false
    end
    if AK.isFieldOwned(field) then
        AK.log("Kette %d: Feld %s wurde gekauft - Kette endet", chain.id, tostring(chain.fieldId))
        AK.finishChain(chain, "ended")
        return false
    end
    -- a normal offer on our field that nobody took is removed to make room
    local cm = field.currentMission
    if cm ~= nil then
        local c2 = AK.getEntry(cm)
        if c2 == nil and cm.status == MissionStatus.CREATED then
            AK.debug("Kette %d: entferne fremdes Angebot auf Feld %s", chain.id, tostring(chain.fieldId))
            pcall(cm.delete, cm)
        else
            -- usually our own finished step that is not paid out yet: try again when the field is free
            chain.fieldBusy = true
            return false
        end
    end
    chain.fieldBusy = false

    for i = chain.current, #chain.steps do
        local st = chain.steps[i]
        if st.state == "waiting" or st.state == "pending" then
            for _, t in ipairs(st.types or {}) do
                local m = AK.tryGenerateOnField(t, field)
                if m ~= nil then
                    for j = chain.current, i - 1 do
                        chain.steps[j].state = "skipped"
                    end
                    st.type = t
                    st.state = "offered"
                    chain.current = i
                    chain.waitHours = 0
                    AK.rebuildIndex()
                    AK.markDirty()
                    AK.notify(chain.farmId, "ak_notify_nextReady", AK.getChainName(chain),
                        tostring(AK.getVisibleStepNumber(chain, i)), tostring(AK.countVisibleSteps(chain)), tostring(chain.fieldId))
                    AK.log("Kette %d: naechster Schritt %s auf Feld %s", chain.id, t, tostring(chain.fieldId))
                    return true
                end
            end
            if not st.optional then
                return false
            end
        end
    end
    return false
end

function AK.getWaitLimit(chain)
    if chain.kind == AK.KIND_SEASON then
        return AK.cfg("waitSeasonHours")
    elseif chain.kind == AK.KIND_BALE then
        return AK.cfg("waitBaleHours")
    end
    return AK.cfg("waitPrepHours")
end

function AK.onHourChanged()
    if not AK.getIsServer() or not AK.isInitialized then
        return
    end
    for _, id in ipairs(AK.chainOrder) do
        local c = AK.chains[id]
        if c ~= nil and c.status == "active" and c.kind ~= AK.KIND_MULTI then
            local st = c.steps[c.current]
            if st ~= nil and st.state == "waiting" and not c.fieldBusy then
                c.waitHours = (c.waitHours or 0) + 1
                if not AK.advance(c) and c.status == "active" then
                    if st.optional and c.waitHours >= AK.cfg("waitOptionalHours") then
                        st.state = "skipped"
                        if c.current >= #c.steps then
                            AK.finishChain(c, "done")
                        else
                            c.current = c.current + 1
                            c.steps[c.current].state = "waiting"
                            c.waitHours = 0
                            AK.markDirty()
                            AK.advance(c)
                        end
                    elseif not st.optional and c.waitHours >= AK.getWaitLimit(c) then
                        AK.log("Kette %d: Schritt kam nicht zustande (%d Std. gewartet) - Kette endet mit Bonus", c.id, c.waitHours)
                        AK.finishChain(c, "ended")
                    end
                end
            end
        end
    end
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
                -- the finished step was paid out: the field is free again, try the next step now
                if c.fieldBusy and c.kind ~= AK.KIND_MULTI then
                    local field = AK.getFieldById(c.fieldId)
                    if field ~= nil and field.currentMission == nil then
                        AK.advance(c)
                    end
                end
                for _, st in ipairs(c.steps) do
                    if (st.state == "offered" or st.state == "active") and AK.findMission(st.type, st.fieldId) == nil then
                        if c.kind == AK.KIND_MULTI then
                            st.state = "skipped"
                            AK.markDirty()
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
                -- finished chains disappear when none of their contracts is left
                local left = false
                for _, st in ipairs(c.steps) do
                    if st.type ~= nil and st.state ~= "skipped" and st.state ~= "released" and st.state ~= "pending"
                        and AK.findMission(st.type, st.fieldId) ~= nil then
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
end

---multi field contracts: start the remaining parts for the owner, one after the other
function AK.autoStartParts()
    for _, id in ipairs(AK.chainOrder) do
        local c = AK.chains[id]
        if c ~= nil and c.kind == AK.KIND_MULTI and c.status == "active" then
            for _, st in ipairs(c.steps) do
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
    return AK.text("ak_name_" .. chain.kind, tostring(chain.fieldId or "?"))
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
            for j, st in ipairs(c.steps) do
                local sk = string.format("%s.step(%d)", k, j - 1)
                setXMLString(xml, sk .. "#type", st.type or "")
                setXMLString(xml, sk .. "#types", table.concat(st.types or {}, " "))
                setXMLInt(xml, sk .. "#fieldId", st.fieldId or 0)
                setXMLBool(xml, sk .. "#optional", st.optional == true)
                setXMLString(xml, sk .. "#state", st.state)
                setXMLFloat(xml, sk .. "#reward", st.reward or 0)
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
            table.insert(c.steps, {
                type = t,
                types = AK.splitWords(getXMLString(xml, sk .. "#types")),
                fieldId = getXMLInt(xml, sk .. "#fieldId"),
                optional = getXMLBool(xml, sk .. "#optional") == true,
                state = getXMLString(xml, sk .. "#state") or "pending",
                reward = getXMLFloat(xml, sk .. "#reward") or 0
            })
            j = j + 1
        end
        if c.id ~= nil and c.kind ~= nil and #c.steps > 0 then
            AK.addChain(c)
        end
        i = i + 1
    end
    AK.nextId = math.max(AK.nextId, getXMLInt(xml, "auftragsketten#nextId") or 1)
    delete(xml)
    AK.log("%d Ketten aus dem Spielstand geladen", #AK.chainOrder)
end

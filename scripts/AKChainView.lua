-- FS25_Auftragsketten - Anzeige der alten Ketten (bis 0.4.2) im Auftragsmenue des Spiels
--
-- Nur noch da, solange AKChains.lua Ketten kennt. Faellt mit ihnen weg: diese Datei loeschen und ihre Zeile in modDesc.xml.
-- Sie haengt sich vor die Funktionen aus AKUI.lua, dort muss danach nichts geaendert werden.

local AK = Auftragsketten

---------------------------------------------------------------------------------------------------
-- Stand vom Server
---------------------------------------------------------------------------------------------------

---Netz-Format bis 0.4.2: einzelne Einstellungen statt settings
local function oldSettings(ev)
    local s = {}
    for k, v in pairs(AK.DEFAULTS) do
        s[k] = v
    end
    for _, name in ipairs({"leaseConfirm", "bonusPercent", "nonFieldMediumReward", "nonFieldLargeReward", "bonusMax"}) do
        s[name] = ev[name]
    end
    -- float32 auf dem Weg: auf die geschriebene Genauigkeit runden
    for _, name in ipairs({"rewardFloor", "rewardFloorExp", "rndGoodMin", "rndTopMin"}) do
        if ev[name] ~= nil then
            s[name] = math.floor(ev[name] * 1000 + 0.5) / 1000
        end
    end
    return s
end

local onStateReceived = AK.onStateReceived
function AK.onStateReceived(ev)
    ev.settings = ev.settings or oldSettings(ev)
    AK.chains = {}
    AK.chainOrder = {}
    for _, c in ipairs(ev.chains or {}) do
        AK.chains[c.id] = c
        table.insert(AK.chainOrder, c.id)
    end
    AK.rebuildIndex()
    onStateReceived(ev)
end

---------------------------------------------------------------------------------------------------
-- Meldungen: Farbe und Betrag der alten Ketten-Meldungen
---------------------------------------------------------------------------------------------------

local INFO = {ak_notify_nextReady = true, ak_notify_accepted = true, ak_notify_acceptedMulti = true, ak_notify_acceptedBy = true,
    ak_notify_parallel = true, ak_notify_takenChain = true, ak_notify_collectedChain = true, ak_notify_partDone = true,
    ak_notify_fieldNext = true, ak_notify_stepDone = true}

local getNotificationKind = AK.getNotificationKind
function AK.getNotificationKind(key)
    return INFO[key] and FSBaseMission.INGAME_NOTIFICATION_INFO or getNotificationKind(key)
end

local showNotification = AK.showNotification
function AK.showNotification(farmId, key, args)
    if (key == "ak_notify_done" or key == "ak_notify_ended") and tonumber(args[2]) ~= nil then
        args = {args[1], "$" .. args[2], args[3], args[4]}
    end
    showNotification(farmId, key, args)
end

---------------------------------------------------------------------------------------------------
-- Marken: "[Kette 2/3]", "[4 Felder]"
---------------------------------------------------------------------------------------------------

local getTag = AK.getTag
function AK.getTag(mission)
    local chain, index = AK.getEntry(mission)
    if chain == nil then
        return getTag(mission)
    elseif chain.kind == AK.KIND_MULTI then
        return AK.addTagMarks(mission, AK.text("ak_tag_multi", #chain.steps))
    end
    return AK.addTagMarks(mission, AK.text("ak_tag_chain", AK.getVisibleStepNumber(chain, index), AK.countVisibleSteps(chain)))
end

---------------------------------------------------------------------------------------------------
-- Details
---------------------------------------------------------------------------------------------------

---one short line per step: "Grubbern (fertig)", "Saeen (jetzt)", "Duengen (falls noetig)"
function AK.getStepLines(chain, index)
    local lines = {}
    local current = AK.getGroup(chain, index)
    for g = 1, AK.getGroupCount(chain) do
        if not AK.isGroupSkipped(chain, g) then
            local parts = AK.getGroupParts(chain, g)
            local st = chain.steps[parts[1]]
            for _, i in ipairs(parts) do
                if chain.steps[i].type ~= nil then
                    st = chain.steps[i]
                    break
                end
            end
            local allDone = true
            for _, i in ipairs(parts) do
                local s = chain.steps[i].state
                if s ~= "done" and s ~= "skipped" then
                    allDone = false
                end
            end
            local t = st.type or (st.types ~= nil and st.types[1]) or ""
            local name = AK.getStepTypeTitle(t)
            if allDone then
                name = name .. " " .. AK.text("ak_doneMark")
            elseif g == current then
                name = name .. " " .. AK.text("ak_nowMark")
            elseif st.optional and st.type == nil then
                name = name .. " " .. AK.text("ak_optional")
            end
            table.insert(lines, name)
        end
    end
    return lines
end

function AK.formatFields(fieldIds)
    local ha = 0
    local names = {}
    for _, id in ipairs(fieldIds) do
        ha = ha + AK.getFieldAreaHa(id)
        table.insert(names, tostring(id))
    end
    local v = table.concat(names, ", ")
    if ha > 0 and g_i18n ~= nil and g_i18n.formatArea ~= nil then
        v = v .. " (" .. g_i18n:formatArea(ha, 1) .. ")"
    end
    return v
end

---expected normal sum of the chain: the server sends it; fall back to our own estimate
function AK.getChainSum(chain)
    if chain.estSum ~= nil and chain.estSum > 0 then
        return chain.estSum
    end
    return AK.estimateChainSum(chain)
end

---rows of a chain or vehicle reward: they go to the top, the menu cuts the list off after 6-7 rows
local function addTopDetails(mission, chain, index, top)
    local vehicle = AK.getVehicleReward(mission)
    local function addVehicle()
        if vehicle == nil then
            return
        end
        local vTitle = AK.text("ak_details_vehicleChain")
        if chain.kind == AK.KIND_MULTI then
            vTitle = AK.text("ak_details_vehicleAll", #chain.steps)
        end
        table.insert(top, {title = vTitle, value = AK.shortText(vehicle.name, 22)})
        table.insert(top, {title = AK.text("ak_details_vehicleValue"), value = AK.text("ak_details_approx", AK.formatMoney(vehicle.price or 0))})
    end
    -- short values: the details column of the contracts menu is narrow (about 22 characters)
    local sum = AK.getChainSum(chain)
    local bonus = AK.calcBonus(chain, sum)
    local running = chain.status == "active" or chain.status == "done"
    local multi = chain.kind == AK.KIND_MULTI
    local fields = AK.getChainFields(chain)
    local function addBonus()
        -- with a vehicle there is no money bonus: the vehicle replaces the whole pay
        if vehicle ~= nil then
            addVehicle()
            return
        end
        table.insert(top, {title = AK.text("ak_details_bonusPct", chain.bonusPercent or AK.cfg("bonusPercent")),
            value = AK.text("ak_details_approx", AK.formatMoney(bonus))})
    end

    if multi then
        local t = chain.steps[1] ~= nil and chain.steps[1].type or ""
        if running then
            local done, rows = 0, {}
            for _, st in ipairs(chain.steps) do
                local pm = AK.findMission(st.type, st.fieldId)
                local v = nil
                if st.state == "done" or (pm ~= nil and pm.status == MissionStatus.FINISHED and pm.finishState == MissionFinishState.SUCCESS) then
                    v = AK.text("ak_details_partDone")
                    done = done + 1
                elseif pm ~= nil then
                    local c = pm.completion
                    if pm.getCompletion ~= nil then
                        local okC, cc = pcall(pm.getCompletion, pm)
                        if okC and type(cc) == "number" then
                            c = cc
                        end
                    end
                    v = string.format("%d %%", math.floor((tonumber(c) or 0) * 100 + 0.5))
                end
                if v ~= nil then
                    table.insert(rows, {title = AK.text("ak_details_fieldN", tostring(st.fieldId)), value = v})
                end
            end
            table.insert(top, {title = AK.text("ak_details_progress"), value = AK.text("ak_details_progressFields", done, #chain.steps)})
            for _, r in ipairs(rows) do
                table.insert(top, r)
            end
            addBonus()
        else
            table.insert(top, {title = AK.text("ak_details_kind_multi"),
                value = AK.text("ak_details_multiValue", AK.getStepTypeTitle(t), #chain.steps)})
            table.insert(top, {title = AK.text("ak_details_multiHint"), value = AK.text("ak_details_multiHintValue")})
            table.insert(top, {title = AK.text("ak_details_fields"), value = AK.formatFields(fields)})
            addBonus()
        end
        if vehicle == nil then
            -- the list shows the whole contract; the pay of this one field goes here
            table.insert(top, {title = AK.text("ak_details_fieldPay"),
                value = AK.text("ak_details_approx", AK.formatMoney(AK.round100(AK.getMissionReward(mission))))})
        end
    else
        local lines = AK.getStepLines(chain, index)
        if running then
            local done, total = 0, 0
            for g = 1, AK.getGroupCount(chain) do
                if not AK.isGroupSkipped(chain, g) then
                    total = total + 1
                    local all = true
                    for _, i in ipairs(AK.getGroupParts(chain, g)) do
                        local s = chain.steps[i].state
                        if s ~= "done" and s ~= "skipped" then
                            all = false
                        end
                    end
                    if all then
                        done = done + 1
                    end
                end
            end
            table.insert(top, {title = AK.text("ak_details_progress"), value = AK.text("ak_details_progressSteps", done, total)})
        else
            table.insert(top, {title = AK.text("ak_details_kind_chain"), value = AK.text("ak_details_kindValue_" .. chain.kind)})
            if #fields > 1 then
                table.insert(top, {title = AK.text("ak_details_multiHint"), value = AK.text("ak_details_pairHintValue")})
            end
        end
        if #fields > 1 then
            table.insert(top, {title = AK.text("ak_details_fields"), value = AK.formatFields(fields)})
        end
        addBonus()
        for n, line in ipairs(lines) do
            table.insert(top, {title = AK.text("ak_details_stepN", n), value = line})
        end
    end
    table.insert(top, {title = AK.text("ak_details_tier"),
        value = AK.text("ak_size_" .. (chain.tier or "small")) .. ", " .. AK.text("ak_details_approx", AK.formatMoney(AK.round100(sum + bonus)))})
end

local addDetails = AK.addDetails
function AK.addDetails(mission, details)
    local chain, index = AK.getEntry(mission)
    if chain == nil or type(details) ~= "table" then
        addDetails(mission, details)
        return
    end
    local top = {}
    addTopDetails(mission, chain, index, top)
    for i, row in ipairs(top) do
        table.insert(details, i, row)
    end
    AK.addRatingRow(mission, details)
end

---amount for the contracts menu: a big contract shows its whole pay (all fields + bonus), a chain or
---big contract with a vehicle shows the vehicle value; nil = the normal reward. Only for offered and
---running contracts (the tally of a finished contract stays the real pay)
function AK.getDisplayReward(mission)
    if mission.status ~= MissionStatus.CREATED and mission.status ~= MissionStatus.RUNNING then
        return nil
    end
    local chain = AK.getEntry(mission)
    if chain == nil then
        return nil
    end
    if chain.vehicle ~= nil and (chain.vehicle.price or 0) > 0 then
        return chain.vehicle.price
    end
    if chain.kind == AK.KIND_MULTI then
        local sum = AK.getChainSum(chain)
        if sum > 0 then
            return AK.round100(sum + AK.calcBonus(chain, sum))
        end
    end
    return nil
end

---menu hooks: while the list cell or the details are drawn, getReward gives the display value
function AK.withDisplay(superFunc, self, ...)
    local before = AK.displayActive
    AK.displayActive = true
    local res = {pcall(superFunc, self, ...)}
    AK.displayActive = before
    if not res[1] then
        error(res[2])
    end
    return unpack(res, 2)
end

local getLeaseQuestion = AK.getLeaseQuestion
function AK.getLeaseQuestion(mission, space)
    local text = getLeaseQuestion(mission, space)
    local chain = AK.getEntry(mission)
    if chain ~= nil and chain.kind == AK.KIND_MULTI then
        text = text .. "\n\n" .. AK.text("ak_lease_multi")
    end
    return text
end

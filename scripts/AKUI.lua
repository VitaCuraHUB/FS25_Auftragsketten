-- FS25_Auftragsketten - what the players see: tags in the contracts menu, details, the question
-- before leasing vehicles, messages

local AK = Auftragsketten

AK.client = {
    received = false,
    joinTime = nil,
    lastRequest = 0
}

---------------------------------------------------------------------------------------------------
-- State from the server
---------------------------------------------------------------------------------------------------

function AK.onStateReceived(ev)
    local s = {}
    for k, v in pairs(AK.DEFAULTS) do
        s[k] = v
    end
    s.leaseConfirm = ev.leaseConfirm
    s.bonusPercent = ev.bonusPercent
    s.nonFieldMediumReward = ev.nonFieldMediumReward
    s.nonFieldLargeReward = ev.nonFieldLargeReward
    s.bonusMax = ev.bonusMax
    AK.settings = s
    AK.chains = {}
    AK.chainOrder = {}
    for _, c in ipairs(ev.chains) do
        AK.chains[c.id] = c
        table.insert(AK.chainOrder, c.id)
    end
    AK.rebuildIndex()
    AK.client.received = true
    AK.refreshContractsMenu()
end

function AK.refreshContractsMenu()
    if g_inGameMenu ~= nil and g_inGameMenu.pageContracts ~= nil and g_inGameMenu.pageContracts.updateList ~= nil then
        pcall(g_inGameMenu.pageContracts.updateList, g_inGameMenu.pageContracts)
    end
end

---------------------------------------------------------------------------------------------------
-- Messages
---------------------------------------------------------------------------------------------------

local MONEY_ARG = {ak_notify_done = 2, ak_notify_ended = 2}

function AK.showNotification(farmId, key, args)
    if g_currentMission == nil or g_currentMission.addIngameNotification == nil then
        return
    end
    if farmId ~= nil and farmId ~= 0 and g_currentMission.getFarmId ~= nil and g_currentMission:getFarmId() ~= farmId then
        return
    end
    local a = {}
    for i = 1, 4 do
        a[i] = args[i] or ""
    end
    local mi = MONEY_ARG[key]
    if mi ~= nil and tonumber(a[mi]) ~= nil and g_i18n ~= nil then
        a[mi] = g_i18n:formatMoney(tonumber(a[mi]), 0, true, true)
    end
    local text = AK.text(key, a[1], a[2], a[3], a[4])
    local kind = FSBaseMission.INGAME_NOTIFICATION_OK
    if key == "ak_notify_failed" or key == "ak_notify_spaceBlocked" or key == "ak_notify_limit" then
        kind = FSBaseMission.INGAME_NOTIFICATION_CRITICAL
    elseif key == "ak_notify_nextReady" or key == "ak_notify_accepted" or key == "ak_notify_partDone" or key == "ak_notify_stepDone" then
        kind = FSBaseMission.INGAME_NOTIFICATION_INFO or FSBaseMission.INGAME_NOTIFICATION_OK
    end
    g_currentMission:addIngameNotification(kind, text)
end

---------------------------------------------------------------------------------------------------
-- Tags in the contracts list: "[Klein]", "[Mittel]", "[Gross]", "[Kette 2/3]", "[Grossauftrag 1/3]"
---------------------------------------------------------------------------------------------------

function AK.getTag(mission)
    local chain, index = AK.getEntry(mission)
    if chain ~= nil then
        local n = AK.getVisibleStepNumber(chain, index)
        local total = AK.countVisibleSteps(chain)
        if chain.kind == AK.KIND_MULTI then
            return AK.text("ak_tag_multi", n, total)
        end
        return AK.text("ak_tag_chain", n, total)
    end
    local size = AK.getSizeClass(mission)
    if size ~= nil then
        return AK.text("ak_tag_" .. size)
    end
    return nil
end

AK.wrappedTitle = {}
AK.wrappedDetails = {}

local function wrapTitle(cls)
    if cls == nil or AK.wrappedTitle[cls] or rawget(cls, "getTitle") == nil then
        return
    end
    AK.wrappedTitle[cls] = true
    local orig = cls.getTitle
    cls.getTitle = function(self, ...)
        if AK.inTitle then
            return orig(self, ...)
        end
        AK.inTitle = true
        local ok, title = pcall(orig, self, ...)
        AK.inTitle = false
        if not ok then
            AK.log("Fehler in getTitle: %s", tostring(title))
            return self.title
        end
        local okTag, tag = pcall(AK.getTag, self)
        if okTag and tag ~= nil and tag ~= "" and title ~= nil then
            return tag .. " " .. tostring(title)
        end
        return title
    end
end

---one short line per step: "Grubbern (fertig)", "Saeen (jetzt)", "Duengen (falls noetig)"
function AK.getStepLines(chain, index)
    local lines = {}
    for i, st in ipairs(chain.steps) do
        if st.state ~= "skipped" then
            local t = st.type or (st.types ~= nil and st.types[1]) or ""
            local name = AK.getStepTypeTitle(t)
            if st.state == "done" then
                name = name .. " " .. AK.text("ak_doneMark")
            elseif i == index then
                name = name .. " " .. AK.text("ak_nowMark")
            elseif st.optional and st.type == nil then
                name = name .. " " .. AK.text("ak_optional")
            end
            table.insert(lines, name)
        end
    end
    return lines
end

---expected normal sum of the chain: the server sends it; fall back to our own estimate
function AK.getChainSum(chain)
    if chain.estSum ~= nil and chain.estSum > 0 then
        return chain.estSum
    end
    return AK.estimateChainSum(chain)
end

function AK.formatMoney(v)
    if g_i18n ~= nil and g_i18n.formatMoney ~= nil then
        return g_i18n:formatMoney(v, 0, true, true)
    end
    return tostring(math.floor(v))
end

function AK.addDetails(mission, details)
    if type(details) ~= "table" then
        return
    end
    local size = AK.getSizeClass(mission)
    if size ~= nil then
        local v = AK.text("ak_size_" .. size)
        local ha = AK.getAreaHa(mission)
        if ha > 0 and g_i18n ~= nil and g_i18n.formatArea ~= nil then
            v = v .. " (" .. g_i18n:formatArea(ha, 1) .. ")"
        end
        table.insert(details, {title = AK.text("ak_details_size"), value = v})
    end
    local chain, index = AK.getEntry(mission)
    if chain == nil then
        return
    end
    -- short values: the details column of the contracts menu is narrow (about 22 characters)
    local sum = AK.getChainSum(chain)
    local bonus = AK.calcBonus(chain, sum)
    if chain.kind == AK.KIND_MULTI then
        local t = chain.steps[1] ~= nil and chain.steps[1].type or ""
        table.insert(details, {title = AK.text("ak_details_kind_multi"),
            value = AK.text("ak_details_multiValue", AK.getStepTypeTitle(t), #chain.steps)})
    else
        table.insert(details, {title = AK.text("ak_details_kind_chain"), value = AK.text("ak_details_kindValue_" .. chain.kind)})
    end
    table.insert(details, {title = AK.text("ak_details_tier"),
        value = AK.text("ak_size_" .. (chain.tier or "small")) .. ", " .. AK.text("ak_details_approx", AK.formatMoney(AK.round100(sum + bonus)))})
    if chain.kind == AK.KIND_MULTI then
        local ha = 0
        local fields = {}
        for _, st in ipairs(chain.steps) do
            ha = ha + AK.getFieldAreaHa(st.fieldId)
            table.insert(fields, tostring(st.fieldId))
        end
        local v = table.concat(fields, ", ")
        if ha > 0 and g_i18n ~= nil and g_i18n.formatArea ~= nil then
            v = v .. " (" .. g_i18n:formatArea(ha, 1) .. ")"
        end
        table.insert(details, {title = AK.text("ak_details_fields"), value = v})
        table.insert(details, {title = AK.text("ak_details_multiHint"), value = AK.text("ak_details_multiHintValue")})
    else
        for n, line in ipairs(AK.getStepLines(chain, index)) do
            table.insert(details, {title = AK.text("ak_details_stepN", n), value = line})
        end
    end
    table.insert(details, {title = AK.text("ak_details_bonusPct", chain.bonusPercent or AK.cfg("bonusPercent")),
        value = AK.text("ak_details_approx", AK.formatMoney(bonus))})
end

local function wrapDetails(cls)
    if cls == nil or AK.wrappedDetails[cls] or rawget(cls, "getDetails") == nil then
        return
    end
    AK.wrappedDetails[cls] = true
    local orig = cls.getDetails
    cls.getDetails = function(self, ...)
        if AK.inDetails then
            return orig(self, ...)
        end
        AK.inDetails = true
        local ok, details = pcall(orig, self, ...)
        AK.inDetails = false
        if not ok then
            error(details)
        end
        local okAdd, err = pcall(AK.addDetails, self, details)
        if not okAdd then
            AK.log("Fehler bei den Auftrags-Details: %s", tostring(err))
        end
        return details
    end
end

---after all contract types are registered (also those of other mods)
function AK.wrapMissionClasses()
    local classes = {AbstractMission, AbstractFieldMission}
    if g_missionManager ~= nil then
        for _, mt in ipairs(g_missionManager.missionTypes or {}) do
            table.insert(classes, mt.classObject)
        end
    end
    for _, cls in ipairs(classes) do
        wrapTitle(cls)
        wrapDetails(cls)
    end
end

---------------------------------------------------------------------------------------------------
-- Question before leasing vehicles
---------------------------------------------------------------------------------------------------

function AK.onLeaseDialog(yes)
    local p = AK.pendingLease
    AK.pendingLease = nil
    if yes and p ~= nil then
        AK.skipConfirm = true
        local ok, err = pcall(p.superFunc, p.frame, p.wantsLease)
        AK.skipConfirm = false
        if not ok then
            AK.log("Fehler beim Starten mit Leihgeraeten: %s", tostring(err))
        end
    end
end

function AK.startContractHook(frame, superFunc, wantsLease, ...)
    if not wantsLease or AK.skipConfirm or not AK.cfg("leaseConfirm") or YesNoDialog == nil or YesNoDialog.show == nil then
        return superFunc(frame, wantsLease, ...)
    end
    local mission = nil
    if frame.getSelectedContract ~= nil then
        local ok, contract = pcall(frame.getSelectedContract, frame)
        if ok and contract ~= nil then
            mission = contract.mission
        end
    end
    if mission == nil then
        return superFunc(frame, wantsLease, ...)
    end
    -- the farm limit and the like are checked by the game first: no question if it would fail anyway
    if g_missionManager ~= nil and g_currentMission ~= nil and g_missionManager:hasFarmReachedMissionLimit(g_currentMission:getFarmId()) then
        return superFunc(frame, wantsLease, ...)
    end

    local space = nil
    if mission.isSpawnSpaceAvailable ~= nil and mission.vehiclesToLoad ~= nil then
        local ok, free = pcall(mission.isSpawnSpaceAvailable, mission)
        if ok then
            space = free
        end
    end
    local text = AK.text("ak_lease_question")
    if space == true then
        text = text .. "\n\n" .. AK.text("ak_lease_spaceFree")
    elseif space == false then
        text = text .. "\n\n" .. AK.text("ak_lease_spaceBlocked")
    end
    local chain = AK.getEntry(mission)
    if chain ~= nil and chain.kind == AK.KIND_MULTI then
        text = text .. "\n\n" .. AK.text("ak_lease_multi")
    end
    AK.pendingLease = {frame = frame, superFunc = superFunc, wantsLease = wantsLease}
    local ok, err = pcall(YesNoDialog.show, AK.onLeaseDialog, nil, text, AK.text("ak_lease_title"),
        AK.text("ak_lease_yes"), AK.text("ak_lease_no"))
    if not ok then
        AK.log("Rueckfrage nicht moeglich (%s) - starte direkt", tostring(err))
        AK.pendingLease = nil
        return superFunc(frame, wantsLease, ...)
    end
end

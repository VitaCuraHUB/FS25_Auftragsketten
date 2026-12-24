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
    -- float32 on the way: round to the written precision
    for _, name in ipairs({"rewardFloor", "rewardFloorExp", "rndGoodMin", "rndTopMin"}) do
        if ev[name] ~= nil then
            s[name] = math.floor(ev[name] * 1000 + 0.5) / 1000
        end
    end
    AK.settings = s
    AK.factors = ev.factors or {}
    AK.vehicleRewards = ev.vehicleRewards or {}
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

---the contracts page is open right now (the game reloads it by itself when it is opened)
function AK.isContractsPageOpen()
    local menu = g_inGameMenu
    local page = menu ~= nil and menu.pageContracts or nil
    if page == nil then
        return false
    end
    if menu.getIsOpen ~= nil then
        local ok, isOpen = pcall(menu.getIsOpen, menu)
        if ok and isOpen == false then
            return false
        end
    end
    if menu.currentPage ~= nil then
        return menu.currentPage == page
    end
    if page.getIsVisible ~= nil then
        local ok, vis = pcall(page.getIsVisible, page)
        return ok and vis == true
    end
    return false
end

---new chain data: reload the contracts list only while the contracts page is open
function AK.refreshContractsMenu()
    if AK.isContractsPageOpen() and g_inGameMenu.pageContracts.updateList ~= nil then
        pcall(g_inGameMenu.pageContracts.updateList, g_inGameMenu.pageContracts)
    end
end

---------------------------------------------------------------------------------------------------
-- Messages
---------------------------------------------------------------------------------------------------

local MONEY_ARG = {ak_notify_done = 2, ak_notify_ended = 2, ak_notify_vehicleMoney = 2}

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
        -- "@key": a text of the mod, translated on this PC
        if type(a[i]) == "string" and string.sub(a[i], 1, 1) == "@" then
            a[i] = AK.text(string.sub(a[i], 2))
        end
    end
    local mi = MONEY_ARG[key]
    if mi ~= nil and tonumber(a[mi]) ~= nil and g_i18n ~= nil then
        a[mi] = g_i18n:formatMoney(tonumber(a[mi]), 0, true, true)
    end
    local text = AK.text(key, a[1], a[2], a[3], a[4])
    local kind = FSBaseMission.INGAME_NOTIFICATION_OK
    if key == "ak_notify_failed" or key == "ak_notify_spaceBlocked" or key == "ak_notify_limit" or key == "ak_notify_vehicleBlocked" then
        kind = FSBaseMission.INGAME_NOTIFICATION_CRITICAL
    elseif key == "ak_notify_nextReady" or key == "ak_notify_accepted" or key == "ak_notify_acceptedMulti" or key == "ak_notify_acceptedBy"
        or key == "ak_notify_parallel" or key == "ak_notify_takenContract" or key == "ak_notify_takenChain"
        or key == "ak_notify_collectedContract" or key == "ak_notify_collectedChain" or key == "ak_notify_partDone" or key == "ak_notify_fieldNext" or key == "ak_notify_stepDone" then
        kind = FSBaseMission.INGAME_NOTIFICATION_INFO or FSBaseMission.INGAME_NOTIFICATION_OK
    end
    g_currentMission:addIngameNotification(kind, text)
end

---------------------------------------------------------------------------------------------------
-- Tags in the contracts list: "[Klein]", "[Mittel]", "[Gross]", "[Kette 2/3]", "[Grossauftrag 1/3]"
---------------------------------------------------------------------------------------------------

function AK.getTag(mission)
    local tag = nil
    local chain, index = AK.getEntry(mission)
    if chain ~= nil then
        local n = AK.getVisibleStepNumber(chain, index)
        local total = AK.countVisibleSteps(chain)
        if chain.kind == AK.KIND_MULTI then
            tag = AK.text("ak_tag_multi", #chain.steps)
        else
            tag = AK.text("ak_tag_chain", n, total)
        end
    else
        local size = AK.getSizeClass(mission)
        if size ~= nil then
            tag = AK.text("ak_tag_" .. size)
        end
    end
    if AK.getVehicleReward(mission) ~= nil then
        tag = AK.text("ak_tag_vehicle") .. (tag ~= nil and (" " .. tag) or "")
    end
    if AK.getFactorClass(AK.getFactor(mission)) == "top" then
        tag = AK.text("ak_tag_top") .. (tag ~= nil and (" " .. tag) or "")
    end
    return tag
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

function AK.shortText(s, n)
    s = tostring(s or "")
    if string.len(s) > n then
        return string.sub(s, 1, n - 2) .. ".."
    end
    return s
end

function AK.formatMoney(v)
    if g_i18n ~= nil and g_i18n.formatMoney ~= nil then
        return g_i18n:formatMoney(v, 0, true, true)
    end
    return tostring(math.floor(v))
end

---rows of a chain or vehicle reward: they go to the top, the menu cuts the list off after 6-7 rows
local function addTopDetails(mission, top)
    local vehicle, forBonus = AK.getVehicleReward(mission)
    local chain, index = AK.getEntry(mission)
    local function addVehicle()
        if vehicle == nil then
            return
        end
        local vTitle = AK.text("ak_details_vehicle")
        if forBonus and chain ~= nil then
            if chain.kind == AK.KIND_MULTI then
                vTitle = AK.text("ak_details_vehicleAll", #chain.steps)
            else
                vTitle = AK.text("ak_details_vehicleChain")
            end
        end
        table.insert(top, {title = vTitle, value = AK.shortText(vehicle.name, 22)})
        table.insert(top, {title = AK.text("ak_details_vehicleValue"), value = AK.text("ak_details_approx", AK.formatMoney(vehicle.price or 0))})
    end
    if chain == nil then
        addVehicle()
        return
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

function AK.addDetails(mission, details)
    if type(details) ~= "table" then
        return
    end
    local top = {}
    addTopDetails(mission, top)
    for i, row in ipairs(top) do
        table.insert(details, i, row)
    end
    local size = AK.getSizeClass(mission)
    if size ~= nil and AK.getEntry(mission) == nil then
        local v = AK.text("ak_size_" .. size)
        local ha = AK.getAreaHa(mission)
        if ha > 0 and g_i18n ~= nil and g_i18n.formatArea ~= nil then
            v = v .. " (" .. g_i18n:formatArea(ha, 1) .. ")"
        end
        table.insert(details, {title = AK.text("ak_details_size"), value = v})
    end
    local f = AK.getFactor(mission)
    if f ~= 1 then
        local pct = math.floor((f - 1) * 100 + 0.5)
        local sign = pct >= 0 and "+" or ""
        table.insert(details, {title = AK.text("ak_details_rating"),
            value = AK.text("ak_rating_" .. AK.getFactorClass(f)) .. " (" .. sign .. pct .. " %)"})
    end
end

---collect dialog: say that the money is replaced by the vehicle
function AK.addFinishedDetails(mission, details)
    if type(details) ~= "table" or mission.finishState ~= MissionFinishState.SUCCESS or not AK.isPaidAsVehicle(mission) then
        return
    end
    table.insert(details, 1, {title = AK.text("ak_details_payAs"), value = AK.text("ak_details_payAsVehicle")})
end

AK.wrappedFinished = {}

local function wrapFinished(cls)
    if cls == nil or AK.wrappedFinished[cls] or rawget(cls, "getFinishedDetails") == nil then
        return
    end
    AK.wrappedFinished[cls] = true
    local orig = cls.getFinishedDetails
    cls.getFinishedDetails = function(self, ...)
        if AK.inFinished then
            return orig(self, ...)
        end
        AK.inFinished = true
        local ok, details = pcall(orig, self, ...)
        AK.inFinished = false
        if not ok then
            error(details)
        end
        local okAdd, err = pcall(AK.addFinishedDetails, self, details)
        if not okAdd then
            AK.log("Fehler bei der Abrechnungs-Anzeige: %s", tostring(err))
        end
        return details
    end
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
        local own = AK.inOwnCalc
        AK.inOwnCalc = true
        local okAdd, err = pcall(AK.addDetails, self, details)
        AK.inOwnCalc = own
        if not okAdd then
            AK.log("Fehler bei den Auftrags-Details: %s", tostring(err))
        end
        return details
    end
end

AK.wrappedReward = {}

---random reward: the outermost getReward multiplies with the contract's factor (server and clients
---use the same factor, so the menu shows what is paid)
local function wrapReward(cls)
    if cls == nil or AK.wrappedReward[cls] or rawget(cls, "getReward") == nil then
        return
    end
    AK.wrappedReward[cls] = true
    local orig = cls.getReward
    cls.getReward = function(self, ...)
        if AK.displayActive and not AK.inOwnCalc and not AK.inReward then
            AK.inOwnCalc = true
            local okD, d = pcall(AK.getDisplayReward, self)
            AK.inOwnCalc = false
            if okD and d ~= nil then
                return d
            end
        end
        if AK.inReward then
            return orig(self, ...)
        end
        AK.inReward = true
        local ok, r = pcall(orig, self, ...)
        AK.inReward = false
        if not ok then
            error(r)
        end
        if type(r) == "number" and self.field ~= nil then
            -- small fields: minimum reward (before the random factor)
            local okA, ha = pcall(AK.getAreaHa, self)
            if okA and ha ~= nil then
                r = math.max(r, AK.getRewardFloor(ha))
            end
        end
        if type(r) == "number" then
            local okF, f = pcall(AK.getFactor, self)
            if okF and f ~= nil and f ~= 1 then
                return r * f
            end
        end
        return r
    end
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
        wrapFinished(cls)
        wrapReward(cls)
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

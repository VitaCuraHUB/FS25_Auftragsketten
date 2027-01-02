-- FS25_Auftragsketten - Einzelauftraege im Auftragsmenue des Spiels: Marken, Details, Frage vor den Leihgeraeten, Meldungen
--
-- Das Auftragsbuch hat eine eigene Seite (AKBookMenu.lua). Hier steht nur der Hinweis bei einem Auftrag, der dazugehoert.

local AK = Auftragsketten

AK.client = {
    received = false,
    joinTime = nil,
    lastRequest = 0
}

---------------------------------------------------------------------------------------------------
-- Stand vom Server
---------------------------------------------------------------------------------------------------

---ev = AKStateEvent: settings, factors, vehicleRewards
function AK.onStateReceived(ev)
    AK.settings = ev.settings
    AK.priceIndex = ev.priceIndex       -- der Wert des Servers gilt, auch wenn hier andere Preise geladen waeren
    AK.factors = ev.factors
    AK.vehicleRewards = ev.vehicleRewards
    AK.client.received = true
    AK.refreshContractsMenu()
end

---die Auftragsseite ist gerade offen (beim Oeffnen laedt das Spiel sie selbst neu)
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

---neuer Stand: die offene Auftragsseite neu laden
function AK.refreshContractsMenu()
    if AK.isContractsPageOpen() and g_inGameMenu.pageContracts.updateList ~= nil then
        pcall(g_inGameMenu.pageContracts.updateList, g_inGameMenu.pageContracts)
    end
end

---------------------------------------------------------------------------------------------------
-- Meldungen
---------------------------------------------------------------------------------------------------

-- rot: hier ging etwas verloren oder schief; akb_err_* und akb_off_* sind immer rot
local CRITICAL = {ak_notify_spaceBlocked = true, ak_notify_vehicleBlocked = true, akb_farm_missed = true, akb_farm_lastDay = true}
-- blau: zur Kenntnis; alles andere ist gruen
local INFO = {ak_notify_takenContract = true, ak_notify_takenOther = true, ak_notify_collectedContract = true, ak_notify_collectedOther = true,
    akb_farm_accepted = true, akb_farm_started = true,
    akb_farm_ready = true, akb_farm_ripe = true, akb_farm_ended = true, akb_farm_cancelled = true, akb_farm_lotReturned = true, akb_farm_login = true,
    akb_farm_loginNoDue = true, akb_farm_deliveryHalf = true, akb_all_shared = true, akb_gear_changed = true}

function AK.getNotificationKind(key)
    if CRITICAL[key] or string.sub(key, 1, 8) == "akb_err_" or string.sub(key, 1, 8) == "akb_off_" then
        return FSBaseMission.INGAME_NOTIFICATION_CRITICAL
    end
    return INFO[key] and FSBaseMission.INGAME_NOTIFICATION_INFO or FSBaseMission.INGAME_NOTIFICATION_OK
end

---farmId 0 = an alle; args: bis zu vier Werte, uebersetzt wird hier (AK.argText)
function AK.showNotification(farmId, key, args)
    if farmId ~= nil and farmId ~= 0 and g_currentMission:getFarmId() ~= farmId then
        return
    end
    local a = {}
    for i = 1, 4 do
        a[i] = AK.argText(args[i] or "")
    end
    -- ohne "Unser Hof" steht der Markt im Auftragsbuch
    local textKey = key
    if (key == "akb_farm_market" or key == "akb_farm_lots") and AKMarket ~= nil and not AKMarket.hasHofPage() then
        textKey = key .. "Own"
    end
    local text = AK.text(textKey, a[1], a[2], a[3], a[4])
    local kind = AK.getNotificationKind(key)
    g_currentMission:addIngameNotification(kind, text)
    AKBookMenu.showMessage(text, kind == FSBaseMission.INGAME_NOTIFICATION_CRITICAL)
end

---------------------------------------------------------------------------------------------------
-- Marken in der Auftragsliste: "[Klein]", "[Mittel]", "[Gross]", "[Fahrzeug]", "[Top]", "[Vertrag]"
---------------------------------------------------------------------------------------------------

---[Fahrzeug] und [Top] vor die Marke setzen
function AK.addTagMarks(mission, tag)
    if AK.getVehicleReward(mission) ~= nil then
        tag = AK.text("ak_tag_vehicle") .. (tag ~= nil and (" " .. tag) or "")
    end
    if AK.getFactorClass(AK.getFactor(mission)) == "top" then
        tag = AK.text("ak_tag_top") .. (tag ~= nil and (" " .. tag) or "")
    end
    return tag
end

function AK.getTag(mission)
    if AK.getEntry(mission) ~= nil then
        return AK.text("akb_tag_contract")
    end
    local size = AK.getSizeClass(mission)
    return AK.addTagMarks(mission, size ~= nil and AK.text("ak_tag_" .. size) or nil)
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

---------------------------------------------------------------------------------------------------
-- Details in der Auftragsliste
---------------------------------------------------------------------------------------------------

function AK.shortText(s, n)
    s = tostring(s or "")
    if string.len(s) > n then
        return string.sub(s, 1, n - 2) .. ".."
    end
    return s
end

function AK.formatMoney(v)
    if g_i18n ~= nil and g_i18n.formatMoney ~= nil then
        return g_i18n:formatMoney(v, 0, true, false)
    end
    return tostring(math.floor(v))
end

---Zeilen ganz oben, das Menue schneidet nach 6 bis 7 Zeilen ab
local function getTopRows(mission)
    local c = AK.getEntry(mission)
    if c ~= nil then
        return {
            {title = AK.text("akb_details_contract"), value = AK.getContractTitle(c, 22)},
            {title = AK.text("akb_details_settle"), value = AK.text("akb_details_settleValue")}
        }
    end
    local vehicle = AK.getVehicleReward(mission)
    if vehicle == nil then
        return {}
    end
    local rows = {
        {title = AK.text("ak_details_vehicle"), value = AK.shortText(vehicle.name, 22)},
        {title = AK.text("ak_details_vehicleValue"), value = AK.text("ak_details_approx", AK.formatMoney(vehicle.price or 0))}
    }
    if mission.vehiclesToLoad ~= nil and #mission.vehiclesToLoad > 0 and mission.getVehicleCosts ~= nil then
        local ok, rent = pcall(mission.getVehicleCosts, mission)
        if ok and (rent or 0) > 0 then
            table.insert(rows, {title = AK.text("ak_details_vehicleRent"), value = AK.formatMoney(rent)})
        end
    end
    return rows
end

---Zeile "Bezahlung: Gut bezahlt (+20 %)"
function AK.addRatingRow(mission, details)
    local f = AK.getFactor(mission)
    if f ~= 1 then
        local pct = math.floor((f - 1) * 100 + 0.5)
        table.insert(details, {title = AK.text("ak_details_rating"),
            value = AK.text("ak_rating_" .. AK.getFactorClass(f)) .. string.format(" (%+d %%)", pct)})
    end
end

function AK.addDetails(mission, details)
    if type(details) ~= "table" then
        return
    end
    for i, row in ipairs(getTopRows(mission)) do
        table.insert(details, i, row)
    end
    if AK.getEntry(mission) ~= nil then
        return      -- der Lohn steht fest, Groesse und Zufall zaehlen nicht
    end
    local size = AK.getSizeClass(mission)
    if size ~= nil then
        local v = AK.text("ak_size_" .. size)
        local ha = AK.getAreaHa(mission)
        if ha > 0 then
            v = v .. " (" .. g_i18n:formatArea(ha, 1) .. ")"
        end
        table.insert(details, {title = AK.text("ak_details_size"), value = v})
    end
    AK.addRatingRow(mission, details)
end

---Abrechnung: das Fahrzeug ersetzt das Geld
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

---Titel und Details aller Auftragsarten
function AK.wrapMissionClasses()
    for _, cls in ipairs(AK.getMissionClasses()) do
        wrapTitle(cls)
        wrapDetails(cls)
        wrapFinished(cls)
    end
end

---------------------------------------------------------------------------------------------------
-- Frage vor den Leihgeraeten
---------------------------------------------------------------------------------------------------

---Text der Frage; space: true = Platz am Shop frei, false = belegt, nil = unbekannt
function AK.getLeaseQuestion(mission, space)
    local text = AK.text("ak_lease_question")
    if space == true then
        text = text .. "\n\n" .. AK.text("ak_lease_spaceFree")
    elseif space == false then
        text = text .. "\n\n" .. AK.text("ak_lease_spaceBlocked")
    end
    return text
end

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
    -- Grenze des Hofs erreicht: das Spiel lehnt selbst ab, dann nicht erst fragen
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
    AK.pendingLease = {frame = frame, superFunc = superFunc, wantsLease = wantsLease}
    local ok, err = pcall(YesNoDialog.show, AK.onLeaseDialog, nil, AK.getLeaseQuestion(mission, space), AK.text("ak_lease_title"),
        AK.text("ak_lease_yes"), AK.text("ak_lease_no"))
    if not ok then
        AK.log("Rueckfrage nicht moeglich (%s) - starte direkt", tostring(err))
        AK.pendingLease = nil
        return superFunc(frame, wantsLease, ...)
    end
end

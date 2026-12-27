-- FS25_Auftragsketten - Auftragsbuch: Meldungen an einen Hof oder an alle, Erinnerung beim Beitritt

local AK = Auftragsketten

---Server: Meldung an alle Spieler eines Hofs, a bis d wie bei AK.argText
function AK.notifyFarm(farmId, textKey, a, b, c, d)
    -- Hof 0 hiesse im Netz "an alle"
    if farmId ~= nil and farmId ~= FarmManager.SPECTATOR_FARM_ID then
        AK.notify(farmId, textKey, a, b, c, d)
    end
end

---Server: Meldung an alle Spieler
function AK.notifyAll(textKey, a, b, c, d)
    AK.notify(0, textKey, a, b, c, d)
end

---------------------------------------------------------------------------------------------------
-- Erinnerung nach dem Beitritt: jeder PC rechnet sie selbst aus dem Buch, einmal je Sitzung
---------------------------------------------------------------------------------------------------

local REMIND_AFTER = 5      -- Sekunden nach dem Ladebildschirm, vorher zeigt das Spiel eigene Meldungen
local secondsLeft = nil     -- nil: Ladebildschirm noch da oder schon erinnert

local OPEN_STEP = {ready = true, queued = true, running = true}

---laufende Vertraege, startbereite Arbeiten, die naechste Frist (monthNo oder nil) eines Hofs und der Vertrag dazu
local function countOpen(farmId)
    local contracts, ready, due, first = 0, 0, nil, nil
    local current = nil
    local function addDue(monthNo)
        if due == nil or monthNo < due then
            due, first = monthNo, current
        end
    end
    for _, id in ipairs(AK.book.order) do
        local c = AK.getContract(id)
        if c ~= nil and c.lot == nil and AK.isTakingPart(c, farmId) then     -- Festpreise stehen im Markt, nicht im Auftragsbuch
            current = c
            contracts = contracts + 1
            for _, st in ipairs(c.steps) do
                if OPEN_STEP[st.state] and (st.farmId == farmId or not c.shared) then
                    ready = ready + (st.state == "ready" and 1 or 0)
                    addDue(AK.getStepDue(st))
                end
            end
            if c.delivery ~= nil then
                addDue(c.delivery.dueMonth)
            end
            if c.toll ~= nil then
                addDue(c.toll.dueMonth)
            end
        end
    end
    return contracts, ready, due, first
end

---"Abendkette Feld 19 (Walter)"
local function nameOf(c)
    local title = AK.getContractTitle(c, 60)
    if c.customerName ~= nil and c.customerName ~= "" then
        return title .. " (" .. AK.customerName(c) .. ")"
    end
    return title
end

local function remind(farmId)
    if AK.book.broken then
        AK.showNotification(farmId, "akb_err_broken", {})
        return
    end
    -- mit der Seite "Heute" gibt es beim Beitritt nur ihre eine Meldung
    if g_currentMission.hofMenu ~= nil and g_currentMission.hofMenu.wirt ~= nil then
        return
    end
    local contracts, ready, due, first = countOpen(farmId)
    if due ~= nil then
        AK.showNotification(farmId, "akb_farm_login", {contracts, ready, "@akb_month_" .. AK.cal.periodOf(due), nameOf(first)})
    elseif contracts > 0 then
        AK.showNotification(farmId, "akb_farm_loginNoDue", {contracts})
    end
end

AK.registerModule("Meldungen", {
    onStartMission = function()
        if g_server ~= nil then
            -- ServerRules fragt: gehoert dieser Auftrag zu einem Vertrag des Buchs?
            g_currentMission.akIsContractMission = function(mission)
                return AK.getEntry(mission) ~= nil
            end
            -- Dorfbrett (Hofwirtschaft): zaehlt diese Fuhre schon fuer einen Vertrag des Buchs? Nur lesen.
            g_currentMission.hofBuchLiefert = AK.isDeliveryLoad
            -- Dorfbrett: Namen der Nachbarn als Absender der Zettel. Nur lesen.
            g_currentMission.hofNachbarn = AK.getNeighbours
        end
        if g_dedicatedServer == nil then
            secondsLeft = REMIND_AFTER
            g_currentMission.hofOffen = g_currentMission.hofOffen or {}
            g_currentMission.hofOffen.auftragsketten = AK.getMonthOpen
            local hofMenu = g_currentMission.hofMenu or {api = 1}
            g_currentMission.hofMenu = hofMenu
            hofMenu.heute, hofMenu.ziel = hofMenu.heute or {}, hofMenu.ziel or {}
            hofMenu.feld, hofMenu.hoerer = hofMenu.feld or {}, hofMenu.hoerer or {}
            hofMenu.heute.ak = AK.getHeute
            hofMenu.ziel.akAngebote = function() AKBookMenu.show(1) end
            hofMenu.ziel.akLaufende = function() AKBookMenu.show(AKBookMenu.TAB_ACTIVE) end
        end
    end,
    onSecond = function()
        if secondsLeft == nil then
            return
        end
        secondsLeft = secondsLeft - 1
        local farmId = g_currentMission:getFarmId()
        -- wer noch keinen Hof oder noch keinen Stand hat, wird erinnert, sobald beides da ist
        if secondsLeft <= 0 and farmId ~= FarmManager.SPECTATOR_FARM_ID and (g_server ~= nil or AK.bookReceived) then
            secondsLeft = nil
            remind(farmId)
        end
    end,
    onDeleteMap = function()
        secondsLeft = nil
    end
})

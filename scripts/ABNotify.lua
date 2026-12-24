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

---der Hof hat den Vertrag angenommen oder macht bei einem gemeinsamen mit
local function isTakingPart(c, farmId)
    if not c.shared then
        return c.farmId == farmId
    end
    for _, p in ipairs(c.parties) do
        if p.farmId == farmId then
            return true
        end
    end
    return false
end

---laufende Vertraege, startbereite Arbeiten und die naechste Frist (monthNo oder nil) eines Hofs
local function countOpen(farmId)
    local contracts, ready, due = 0, 0, nil
    local function addDue(monthNo)
        due = math.min(due or monthNo, monthNo)
    end
    for _, c in pairs(AK.book.contracts) do
        if c.state == "active" and isTakingPart(c, farmId) then
            contracts = contracts + 1
            for _, st in ipairs(c.steps) do
                if OPEN_STEP[st.state] and (st.farmId == farmId or not c.shared) then
                    ready = ready + (st.state == "ready" and 1 or 0)
                    addDue(st.dueMonth)
                end
            end
            if c.delivery ~= nil then
                addDue(c.delivery.dueMonth)
            end
        end
    end
    return contracts, ready, due
end

local function remind(farmId)
    local contracts, ready, due = countOpen(farmId)
    if due ~= nil then
        AK.showNotification(farmId, "akb_farm_login", {contracts, ready, "@akb_month_" .. AK.cal.periodOf(due)})
    elseif contracts > 0 then
        AK.showNotification(farmId, "akb_farm_loginNoDue", {contracts})
    end
end

AK.registerModule("Meldungen", {
    onStartMission = function()
        if g_dedicatedServer == nil then
            secondsLeft = REMIND_AFTER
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

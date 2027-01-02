-- FS25_Auftragsketten - Auftragsbuch: Vertraege (Fristen und Zustaende, Knoepfe, Summen, Bonus, Schliessen)
--
-- Schritte auf einem Feld gehen der Reihe nach, geordnet nach group. Ein freiwilliger Schritt haelt nie auf: Beginnt der naechste
-- Pflichtschritt, faellt er weg. Vertraege der Art delivery regelt ihr handler (AK.registerKind).

local AK = Auftragsketten

AK.registerDefaults({
    stepMonths = 1,         -- Arbeitsschritt: fertig bis zum Ende des Monats nach so vielen Monaten
    autoSettleHour = 23,    -- am letzten Tag des Monats rechnet der Server ab dieser Stunde fertige Schritte selbst ab
    lastDayHour = 12,       -- am letzten Tag des Monats erinnert er um diese Stunde an Arbeiten, deren Frist endet
    maxRunningSteps = 4     -- so viele Schritte je Hof gleichzeitig
})

local HISTORY_SIZE = 20
local GROWTH_SECONDS = 10   -- so lange warten nach dem Wachstum: im Spiel zeigte das Feld noch 4,5 Sekunden nach dem Monatswechsel den alten Zustand

local OVER = {paid = true, skipped = true, missed = true, failed = true}
local RUNNING = {queued = true, running = true}
local LOST = {missed = true, failed = true}

---------------------------------------------------------------------------------------------------
-- Geld und Anwesenheit
---------------------------------------------------------------------------------------------------

---Geld an einen Hof, einzige Stelle im Auftragsbuch. false = nichts gezahlt: den Hof gibt es nicht mehr oder das Buchen brach ab
---(eine andere Mod kann sich hier einhaengen). Der Vertrag geht dann trotzdem zu Ende.
function AK.pay(farmId, amount)
    if amount == 0 then
        return true
    elseif farmId == FarmManager.SPECTATOR_FARM_ID or g_farmManager:getFarmById(farmId) == nil then
        AK.log("%d EUR nicht gezahlt: Hof %d gibt es nicht mehr", amount, farmId)
        return false
    end
    local ok, err = pcall(g_currentMission.addMoney, g_currentMission, amount, farmId, MoneyType.MISSIONS, true, true)
    if not ok then
        AK.log("Fehler beim Buchen von %d EUR fuer Hof %d: %s", amount, farmId, tostring(err))
    end
    return ok
end

---Hoefe, von denen gerade jemand spielt
function AK.getOnlineFarms()
    local list = {}
    for _, user in pairs(g_currentMission.userManager:getUsers()) do
        local farm = g_farmManager:getFarmByUserId(user:getId())
        if farm ~= nil and farm.farmId ~= FarmManager.SPECTATOR_FARM_ID then
            table.addElement(list, farm.farmId)
        end
    end
    return list
end

---War in diesen Monaten (beide mitgezaehlt) jemand vom Hof da? Gefragt wird am Ende von toMonth, das Buch kennt nur den letzten Besuch.
function AK.farmWasOnline(farmId, fromMonth, toMonth)
    local seen = AK.book.farmSeen[farmId]
    return seen ~= nil and seen >= fromMonth
end

---------------------------------------------------------------------------------------------------
-- Schlusszahlung und einmalige Vertraege (Felder finalShare und once, fehlen bei allen alten Vertraegen)
---------------------------------------------------------------------------------------------------

---Anteil des Lohns, der erst beim Abschluss kommt; 0 = keiner. Ein Fahrzeug-Vertrag behaelt ohnehin alles ein.
function AK.getFinalShare(c)
    local share = (tonumber(c.finalShare) or 0) / 100
    return (c.vehicle == nil and share > 0 and share < 1) and share or 0
end

---Zurueckbehaltener Teil eines Schritts: was ueber seinen Lohn hinaus am Ende kommt
function AK.getFinalPart(c, st)
    local share = AK.getFinalShare(c)
    if share == 0 or st.optional then
        return 0
    end
    return math.max(0, AK.round10(st.pay / (1 - share)) - st.pay)
end

---Vertrag, den ein Hof nur einmal bekommt (Gesellenstueck): ohne Ruf-Sperre
function AK.isOnce(c)
    local v = c.once
    return v == true or (type(v) == "number" and v > 0) or (type(v) == "string" and v ~= "" and v ~= "false")
end

---------------------------------------------------------------------------------------------------
-- Wann ein Schritt dran ist
---------------------------------------------------------------------------------------------------

---Arbeiten, bei denen die Frucht zum Auftrag gehoert: sie steht im Schritt (st.fruit), im Fenster und in den Meldungen
AK.FRUIT_WORK = {harvestMission = true, sowMission = true}

---Frucht, die fuer diesen Saatschritt versprochen ist, oder nil
local function getPromised(st)
    return st.type == "sowMission" and (st.fruit or "") ~= "" and g_fruitTypeManager:getFruitTypeByName(st.fruit) or nil
end

---letzter Monat von from bis last, in dem die versprochene Frucht noch gesaet werden kann; andere Arbeiten: last
local function limitSow(st, from, last)
    local desc = getPromised(st)
    while desc ~= nil and last > from and not AK.cal.canSow(desc, AK.cal.periodOf(last)) do
        last = last - 1
    end
    return last
end

---Frist eines Schritts, wie sie der Spieler braucht: Raps im September heisst "bis Ende September", auch wenn andere Fruechte noch
---im Oktober gehen (dann wechselt die Frucht, siehe renewSowFruit)
function AK.getStepDue(st)
    return limitSow(st, st.readyMonth, math.max(st.dueMonth, st.readyMonth))
end

---Frucht fuer die Saat dieses Schritts im laufenden Monat; nil = kein Saatschritt oder es geht keine
function AK.getSowFruit(c, st, field)
    if st.type ~= "sowMission" then
        return nil
    end
    local period = AK.cal.period()
    if c.fruit ~= "" and (c.kind == "season" or c.kind == "multi") then
        local desc = g_fruitTypeManager:getFruitTypeByName(c.fruit)
        return desc ~= nil and AK.cal.canSow(desc, period) and desc or nil
    end
    local promised = getPromised(st)
    if promised ~= nil and AK.cal.canSow(promised, period) then
        return promised
    end
    return AK.pickSowFruit(field, period, c.kind == "prep" and c.fruit or "", st.leaseVariant)
end

---Die versprochene Frucht geht in diesem Monat nicht mehr (oder stand noch nie fest): eine andere eintragen und es dem Hof sagen
local function renewSowFruit(c, st)
    if st.type ~= "sowMission" or c.kind == "season" or c.kind == "multi" then
        return
    end
    local old = getPromised(st)
    if old ~= nil and AK.cal.canSow(old, AK.cal.period()) then
        return
    end
    local fruit = AK.getSowFruit(c, st, AK.getFieldById(st.fieldId))
    if fruit ~= nil then
        st.fruit = fruit.name
        AK.touch(c)
        if old ~= nil and c.state == "active" then
            AK.notifyFarm(st.farmId, "akb_farm_newFruit", st.fieldId, "&" .. old.name, "&" .. fruit.name)
        end
    end
end

---Vertraege von vor 0.13.1: die Fruechte der Schritte nachtragen
function AK.fillStepFruits(c)
    for _, st in ipairs(c.steps) do
        if (st.fruit or "") == "" and AK.FRUIT_WORK[st.type] then
            local index = st.mission ~= nil and st.state == "running" and st.mission.fruitTypeIndex or nil
            local desc = index ~= nil and g_fruitTypeManager:getFruitTypeByIndex(index) or nil
            if desc ~= nil then
                st.fruit = desc.name
            elseif st.type == "harvestMission" or c.kind ~= "evening" then
                st.fruit = c.fruit
            elseif c.state == "offer" or st.state == "ready" then
                renewSowFruit(c, st)
            end
            if st.type == "sowMission" and st.state == "running" then
                st.dueMonth = AK.getFinishMonth(st)
            end
        end
    end
end

---erster und letzter Monat ab from, in dem gesaet werden kann; nil = in einem ganzen Jahr nicht
local function getSowWindow(c, from)
    local function canSow(monthNo)
        local period = AK.cal.periodOf(monthNo)
        if c.fruit ~= "" and (c.kind == "season" or c.kind == "multi") then
            local desc = g_fruitTypeManager:getFruitTypeByName(c.fruit)
            return desc ~= nil and AK.cal.canSow(desc, period)
        end
        return #AK.getSowFruits(period) > 0
    end
    local first = from
    while not canSow(first) do
        first = first + 1
        if first >= from + 12 then
            return nil
        end
    end
    local last = first
    while last < first + 11 and canSow(last + 1) do
        last = last + 1
    end
    return first, last
end

---Reife der Frucht, die jetzt auf dem Feld steht: erster und letzter Erntemonat; nil und Grund = hier wird nichts mehr reif
local function getCropWindow(c, field)
    local state, desc = AK.getFieldCrop(field)
    if desc == nil or (c.fruit ~= "" and desc.name ~= c.fruit) or desc:getIsCut(state.growthState) then
        return nil, "akb_reason_field"
    end
    local after, months = AK.cal.ripeWindow(desc, AK.cal.period(), state.growthState)
    if after == nil then
        -- waechst nicht nach Jahreszeit: reif ist reif. Ist das Wachstum ganz abgeschaltet, endet das Warten nach einem Jahr
        local now = AK.cal.monthNo()
        if not AK.cal.isSeasonal() and not desc:getIsWithered(state.growthState) then
            if AK.cal.isRipe(desc, state.growthState) then
                return now, now + 12
            elseif c.state ~= "active" or now < c.acceptedMonth + 12 then
                return now + 1, now + 12
            end
        end
        return nil, "akb_reason_calendar"
    end
    local first = AK.cal.monthNo() + after
    return first, first + (months or 12) - 1
end

---erster und letzter Monat, in dem der Schritt beginnen kann, wenn das Feld ab from frei dafuer ist; nil und Grund = gar nicht mehr.
---sowMonth: Monat der Saat, wenn sie in diesem Vertrag noch aussteht
local function getWindow(c, st, from, sowMonth)
    if st.type == "sowMission" then
        local first, last = getSowWindow(c, from)
        return first, last or "akb_reason_calendar"
    elseif st.type == "stonePickMission" then
        -- das Spiel bietet Steine im Winter nie an
        local first = from
        while AK.cal.isWinter(AK.cal.periodOf(first)) do
            first = first + 1
        end
        local last = first
        while not AK.cal.isWinter(AK.cal.periodOf(last + 1)) do
            last = last + 1
        end
        return first, last
    elseif st.type == "harvestMission" and sowMonth == nil then
        return getCropWindow(c, AK.getFieldById(st.fieldId))
    elseif st.type == "harvestMission" then
        local desc = g_fruitTypeManager:getFruitTypeByName(c.fruit)
        if desc == nil then
            return sowMonth + 1, sowMonth + 12      -- Kette bis 0.4.2: was gesaet wird, zeigt sich erst dabei
        end
        local after, months = AK.cal.ripeWindow(desc, AK.cal.periodOf(sowMonth), 1)
        if after == nil then
            return nil, "akb_reason_calendar"
        end
        return sowMonth + after, sowMonth + after + (months or 12) - 1
    end
    return from, math.huge
end

---Haette die Saat noch eine Ernte, wenn sie diesen Monat nicht waechst?
local function canLoseMonth(field)
    local state, desc = AK.getFieldCrop(field)
    return desc ~= nil and AK.cal.ripeWindow(desc, AK.cal.period() % 12 + 1, state.growthState) ~= nil
end

local function hasLaterHarvest(c, index)
    for i = index + 1, #c.steps do
        if c.steps[i].type == "harvestMission" and c.steps[i].fieldId == c.steps[index].fieldId then
            return true
        end
    end
    return false
end

---Pflichtschritt, der auf diesem Feld nach index noch kommt
local function hasLaterDuty(c, index)
    for i = index + 1, #c.steps do
        if not c.steps[i].optional and c.steps[i].fieldId == c.steps[index].fieldId then
            return true
        end
    end
    return false
end

---Frist eines Schritts, der in readyMonth bereit ist und spaetestens in lastMonth beginnen muss
local function getDueMonth(c, index, readyMonth, lastMonth)
    local st = c.steps[index]
    if st.type == "harvestMission" then
        return lastMonth
    elseif st.optional and not hasLaterDuty(c, index) then
        return readyMonth       -- freiwillig und ganz am Ende: der Bonus soll nicht lange darauf warten
    elseif st.optional and hasLaterHarvest(c, index) and readyMonth == AK.cal.monthNo() and not canLoseMonth(AK.getFieldById(st.fieldId)) then
        return readyMonth       -- laeuft die Arbeit ueber das Monatsende, waechst die Saat nicht
    end
    local extra = c.farmId ~= FarmManager.SPECTATOR_FARM_ID and AK.getRepExtraMonths(c.farmId, c.customer) or 0
    return math.min(readyMonth + AK.cfg("stepMonths") + extra, lastMonth)
end

---bis wann ein Schritt fertig sein muss, der jetzt startet. Ein begonnenes Erntefeld verdirbt nicht mehr, es hat Zeit. Auch jede andere
---begonnene Arbeit darf noch in den naechsten Monat gehen: sonst verfaellt sie beim Schlafen. Nur Saeen erlaubt das Spiel danach nicht mehr.
---Bei der Saat zaehlt die Frucht: der letzte Monat, in dem sie noch gesaet werden kann (Raps im September: nur noch dieser)
function AK.getFinishMonth(st)
    if st.type == "harvestMission" then
        return AK.cal.monthNo() + AK.cfg("stepMonths")
    elseif AK.endsInWinter(st.type) then
        return AK.cal.monthNo()
    elseif st.type ~= "sowMission" then
        return math.max(st.dueMonth, AK.cal.monthNo() + 1)
    end
    return limitSow(st, AK.cal.monthNo(), st.dueMonth)
end

---Steine sammeln bricht das Spiel am 1. Dezember als gescheitert ab: im November keine Frist bis in den Winter zusagen
function AK.endsInWinter(missionType)
    return missionType == "stonePickMission" and AK.cal.isWinter(AK.cal.periodOf(AK.cal.monthNo() + 1))
end

---Ist das Feld frei fuer diesen Schritt? Alle Pflichtschritte davor sind bezahlt, kein freiwilliger laeuft noch.
local function isNext(c, index)
    local st = c.steps[index]
    for i = 1, index - 1 do
        local before = c.steps[i]
        if before.fieldId == st.fieldId and before.group < st.group then
            if RUNNING[before.state] or before.state == "finished" or (not before.optional and before.state ~= "paid") then
                return false
            end
        end
    end
    return true
end

---Monate aller wartenden Schritte neu schaetzen. nil und Grund = ein Pflichtschritt geht nicht mehr.
function AK.planSteps(c)
    local free, sowMonth = {}, {}   -- je Feld: ab wann es frei ist, Monat der Saat
    for i, st in ipairs(c.steps) do
        local from = free[st.fieldId] or AK.cal.monthNo()
        if st.state == "pending" then
            local first, last = getWindow(c, st, from, sowMonth[st.fieldId])
            if first == nil and not st.optional then
                return nil, last
            elseif first ~= nil then
                local due = getDueMonth(c, i, first, last)
                -- ist der Schritt schon an der Reihe, zaehlt der Monat, seit dem er wartet
                local isWaiting = st.readyMonth <= AK.cal.monthNo() and first <= AK.cal.monthNo() and c.state == "active" and isNext(c, i)
                if not isWaiting and (st.readyMonth ~= first or st.dueMonth ~= due) then
                    st.readyMonth, st.dueMonth = first, due
                    AK.touch(c)
                end
                from = first
            end
        end
        if not OVER[st.state] and not st.optional then
            free[st.fieldId] = from
            if st.type == "sowMission" then
                sowMonth[st.fieldId] = from
            end
        end
    end
    return true
end

---------------------------------------------------------------------------------------------------
-- Zustaende: pruefen, was bereit, verpasst oder unmoeglich ist
---------------------------------------------------------------------------------------------------

---Name des Vertrags fuer Meldungen, siehe AK.argText
function AK.getNameArg(c)
    if c.kind == "delivery" or c.shared then
        return AK.trade.getTitle(c)
    elseif c.kind == "lot" then
        return "@akb_name_lot|" .. AK.lots.getTitle(c)
    elseif c.kind == "toll" then
        return "@akb_name_toll|" .. c.toll.name
    end
    local fields = {}
    for _, st in ipairs(c.steps) do
        table.addElement(fields, st.fieldId)
    end
    if c.kind == "multi" then
        return "@akb_name_multi|" .. #fields
    end
    return "@akb_name_" .. c.kind .. "|" .. table.concat(fields, " + ")
end

local function getMonthArg(monthNo)
    return "@akb_month_" .. AK.cal.periodOf(monthNo)
end

---Schritt bereit melden
local function setReady(c, index, typeName, lastMonth)
    local st = c.steps[index]
    if st.type ~= typeName or st.leaseCount == 0 then
        local fruit = AK.getSowFruit(c, st, AK.getFieldById(st.fieldId))
        st.type = typeName
        AK.pickLease(st, typeName, AK.getFieldAreaHa(st.fieldId), fruit ~= nil and fruit.index or nil)
    end
    st.state, st.note, st.farmId = "ready", "", c.farmId
    renewSowFruit(c, st)
    st.readyMonth, st.dueMonth = AK.cal.monthNo(), getDueMonth(c, index, AK.cal.monthNo(), lastMonth)
    AK.touch(c)
    if st.type == "harvestMission" then
        AK.notifyFarm(st.farmId, "akb_farm_ripe", st.fieldId, getMonthArg(st.dueMonth))
    else
        AK.notifyFarm(st.farmId, "akb_farm_ready", AK.getNameArg(c), AK.getWorkArg(st), st.fieldId, getMonthArg(AK.getStepDue(st)))
    end
end

---erste dieser Auftragsarten (Namen mit Leerzeichen), die das Spiel fuer den Schritt gerade anbietet, oder nil
local function findWork(c, st, types)
    local field = AK.getFieldById(st.fieldId)
    local fruit = AK.getSowFruit(c, st, field)
    if st.type == "sowMission" and fruit == nil then
        return nil
    end
    for _, typeName in ipairs(AK.splitWords(types)) do
        if AK.isWorkPossible(typeName, field, fruit ~= nil and fruit.index or nil) then
            return typeName
        end
    end
    return nil
end

---wartender Pflichtschritt, der an der Reihe ist: vielleicht ist er bereit. Rueckgabe: Grund, warum der Vertrag ohne Schuld enden
---muss, sonst nil
local function checkPending(c, index)
    local st, now = c.steps[index], AK.cal.monthNo()
    local first, last = getWindow(c, st, now, nil)
    if first == nil then
        return last
    elseif st.type == "sowMission" and first > now + 1 then
        return "akb_reason_calendar"        -- die naechste Saatzeit ist zu weit weg
    elseif first > now then
        return nil
    end
    local typeName = findWork(c, st, st.types)
    if typeName ~= nil then
        setReady(c, index, typeName, last)
    elseif st.readyMonth + AK.cfg("stepMonths") < now then
        return "akb_reason_field"           -- das Feld ist frei, aber das Spiel bietet die Arbeit die ganze Frist lang nicht an
    end
    return nil
end

local function skip(c, st)
    st.state = "skipped"
    AK.touch(c)
end

---Hat auf dem Feld schon ein spaeterer Pflichtschritt begonnen?
local function hasPassed(c, index)
    for i = index + 1, #c.steps do
        local st = c.steps[i]
        if not st.optional and st.fieldId == c.steps[index].fieldId and st.state ~= "pending" and st.state ~= "ready" then
            return true
        end
    end
    return false
end

---Ein freiwilliger Schritt wartet nur, solange er noch nuetzt. canSkip = false: das Feld zeigt evtl. noch den alten Zustand
local function checkOptional(c, index, canSkip)
    local st, now = c.steps[index], AK.cal.monthNo()
    if st.state == "ready" then
        if st.dueMonth < now or findWork(c, st, st.type) == nil then
            skip(c, st)
        end
    elseif st.state == "pending" and hasPassed(c, index) then
        skip(c, st)
    elseif st.state == "pending" then
        local first, last = getWindow(c, st, now, nil)
        local typeName = first == now and findWork(c, st, st.types) or nil
        if typeName ~= nil then
            setReady(c, index, typeName, last)
        elseif canSkip and not hasLaterDuty(c, index) then
            skip(c, st)
        end
    end
end

---bereiter Pflichtschritt: geht die Arbeit noch, ist die Frist um? Rueckgabe: "missed", Grund ohne Schuld oder nil
local function checkReady(c, index)
    local st, now = c.steps[index], AK.cal.monthNo()
    if st.dueMonth < now then
        if st.note == "akb_err_field" then
            return "akb_reason_field"       -- die Arbeit ging gar nicht
        elseif st.farmId == FarmManager.SPECTATOR_FARM_ID then
            return ""                       -- Feld fuer mehrere Hoefe, das niemand uebernommen hat
        end
        return AK.farmWasOnline(st.farmId, st.readyMonth, st.dueMonth) and "missed" or "akb_reason_away"
    end
    renewSowFruit(c, st)
    local isPossible = findWork(c, st, st.type) ~= nil
    if not isPossible and st.type == "harvestMission" then
        return "akb_reason_field"           -- abgeerntet, ohne dass der Hof es war
    elseif isPossible and st.note == "akb_err_field" then
        st.note = ""
        AK.touch(c)
    elseif not isPossible and st.note == "" then
        st.note = "akb_err_field"
        AK.touch(c)
    end
    return nil
end

---Der Vertrag kann nicht mehr erfuellt werden. Laeuft oder wartet auf einem seiner Felder noch Arbeit auf das Abrechnen, bleibt
---er bis dahin offen: sie wird noch bezahlt.
local function closeLost(c, state, reason)
    for _, st in ipairs(c.steps) do
        if RUNNING[st.state] or st.state == "finished" then
            return
        end
    end
    AK.closeContract(c, state, reason)
end

---Ein Pflichtschritt geht nicht mehr. result: "missed" oder der Grund ohne Schuld. Bei mehreren Hoefen ist nur dieses Feld weg.
local function loseStep(c, index, result)
    local st = c.steps[index]
    if result == "missed" then
        st.state = "missed"
        AK.touch(c)
    elseif c.shared then
        st.state, st.note = "skipped", result
        AK.touch(c)
    else
        closeLost(c, "ended", result)
    end
end

---Schliessen, wenn nichts mehr offen ist oder ein Pflichtschritt verpasst wurde
local function closeIfOver(c)
    local allPaid, isOpen, isOptionalOpen, lost, reason = true, false, false, false, ""
    for _, st in ipairs(c.steps) do
        if not OVER[st.state] then
            isOpen = true
            isOptionalOpen = isOptionalOpen or st.optional
        end
        if not st.optional and st.state ~= "paid" then
            allPaid = false
            lost = lost or LOST[st.state]
            reason = st.state == "skipped" and st.note or reason
        end
    end
    if allPaid and not isOptionalOpen then
        AK.closeContract(c, "done", "")
    elseif c.shared and not allPaid and not isOpen then
        AK.closeContract(c, (lost or reason == "") and "missed" or "ended", lost and "" or reason)
    elseif lost and not c.shared then
        closeLost(c, "missed", "")
    end
end

---ein gekauftes Feld ist niemandes Schuld; einen laufenden Auftrag laesst das Spiel dort scheitern
local function checkOwned(c)
    for i, st in ipairs(c.steps) do
        local field = AK.getFieldById(st.fieldId)
        if not st.optional and (st.state == "failed" or not OVER[st.state] and st.state ~= "finished") and (field == nil or AK.isFieldOwned(field)) then
            loseStep(c, i, "akb_reason_owned")
        end
    end
end

---Laufenden Vertrag pruefen: was ist bereit, was verpasst, ist er fertig?
---stage: kurz nach dem Abrechnen zeigt das Feld evtl. noch den alten Zustand. "early" = ein Nein zaehlt noch nicht,
---"late" = freiwillige Schritte duerfen wegfallen, aber der Vertrag endet nicht, nil = alles zaehlt.
function AK.checkContract(c, stage)
    if c.state ~= "active" or AK.kindHandlers[c.kind] ~= nil then
        return
    end
    checkOwned(c)
    for i, st in ipairs(c.steps) do
        if AK.getContract(c.id) ~= c then
            return
        elseif isNext(c, i) then
            local result = nil
            if st.optional then
                checkOptional(c, i, stage ~= "early")
            elseif st.state == "ready" then
                result = checkReady(c, i)
            elseif st.state == "pending" then
                result = checkPending(c, i)
            end
            if result ~= nil and stage == nil then
                loseStep(c, i, result)
            end
        end
    end
    closeIfOver(c)
    if stage == nil and AK.getContract(c.id) == c then
        local ok, reason = AK.planSteps(c)
        if not ok then
            closeLost(c, "ended", reason)
        end
    end
end

local settling = {}     -- id -> Sekunden seit dem Abrechnen: dann kommt der naechste Schritt nicht erst zur vollen Stunde

AK.startedAt = {}       -- "Vertrag/Schritt" -> Startzeit in Sekunden, nur fuers Protokoll, nicht im Spielstand

---Protokollzeile zum Auswerten: Lohn, Miete und Dauer eines abgerechneten Schritts
local function logStep(c, index)
    local st = c.steps[index]
    local key = c.id .. "/" .. index
    local from = AK.startedAt[key]
    AK.startedAt[key] = nil
    local duration = from ~= nil and getTimeSec ~= nil and string.format("%d min", math.floor((getTimeSec() - from) / 60 + 0.5)) or "unbekannt"
    AK.log("Vertrag %d: %s auf Feld %d abgerechnet (Hof %d): Lohn %d, Miete %d, gebucht %d, Dauer %s", c.id, st.type, st.fieldId, st.farmId,
        st.pay or 0, st.useLease and st.leaseCost or 0, AK.getBooked(c, st), duration)
end

---ein Schritt ist bezahlt
function AK.onStepPaid(c, index)
    pcall(logStep, c, index)
    AK.touch(c)
    settling[c.id] = 0
    closeIfOver(c)
end

---------------------------------------------------------------------------------------------------
-- Summen
---------------------------------------------------------------------------------------------------

---Geldsummen eines Vertrags fuer diesen Hof, nur aus den Daten gerechnet:
---fixed Lohn der Pflichtschritte, optional der freiwilligen, total = fixed + bonus, lease Miete fuer alle Pflichtschritte,
---paid schon bezahlter Lohn, open was von total noch fehlt.
---Mehrere Hoefe: fixed, bonus und total fuer alle zusammen, lease und paid nur fuer die Felder dieses Hofs.
function AK.calcSums(c, farmId)
    local handler = AK.kindHandlers[c.kind]
    if handler ~= nil then
        local sums = handler.sums(c, farmId)
        sums.net = sums.total - (sums.lease or 0)
        return sums
    end
    local sums = {fixed = 0, optional = 0, lease = 0, paid = 0, bonusPercent = c.bonusPercent, final = 0}
    local paidDuty = 0
    for _, st in ipairs(c.steps) do
        local isOwn = not c.shared or st.farmId == farmId
        if st.optional then
            sums.optional = sums.optional + st.pay
        else
            sums.fixed = sums.fixed + st.pay
            sums.final = sums.final + AK.getFinalPart(c, st)
            sums.lease = sums.lease + (isOwn and st.leaseCost or 0)
        end
        if st.state == "paid" and isOwn then
            sums.paid = sums.paid + st.pay
            paidDuty = paidDuty + (st.optional and 0 or st.pay)
        end
    end
    if c.shared then
        sums.bonus = AK.getSharedBonus(c)
    else
        if c.state == "offer" and farmId ~= FarmManager.SPECTATOR_FARM_ID then
            sums.bonusPercent = sums.bonusPercent + AK.getRepBonus(farmId, c.customer)
        end
        sums.bonus = AK.calcBonus(sums.fixed + sums.final, sums.bonusPercent) + sums.final
        -- mit Schlusszahlung zeigt die Seite den Prozentsatz, der zur gezeigten Summe passt
        if sums.final > 0 and sums.fixed > 0 then
            sums.bonusPercent = math.floor(sums.bonus * 100 / sums.fixed + 0.5)
        end
    end
    sums.total = sums.fixed + sums.bonus
    sums.open = sums.total - paidDuty
    sums.net = sums.total - sums.lease      -- "Nach Miete bleiben etwa ..."
    return sums
end

---------------------------------------------------------------------------------------------------
-- Schliessen
---------------------------------------------------------------------------------------------------

---Lohn der bezahlten Pflichtschritte
local function getPaidDuty(c)
    local sum = 0
    for _, st in ipairs(c.steps) do
        sum = sum + (st.state == "paid" and not st.optional and st.pay or 0)
    end
    return sum
end

---Bonus, den es fuer diesen Ausgang gibt
local function getFinalBonus(c, state)
    if c.kind == "lot" or c.kind == "toll" then
        return 0        -- das Geld kam schon beim Verkauf oder Verarbeiten
    elseif c.kind == "delivery" then
        return (state == "done" or state == "ended") and AK.calcSums(c, c.farmId).bonus or 0
    elseif c.shared then
        return getPaidDuty(c) > 0 and AK.getSharedBonus(c) or 0     -- verpasst ein Hof sein Feld, behalten die anderen ihren
    elseif state == "done" or state == "ended" then
        -- mit Schlusszahlung zaehlt der volle Lohn (heldMoney ist der zurueckbehaltene Teil)
        return AK.calcBonus(getPaidDuty(c) + (AK.getFinalShare(c) > 0 and c.heldMoney or 0), c.bonusPercent)
    end
    return 0
end

---Bonus und zurueckgehaltenen Lohn zahlen. Beide Merker stehen vor dem Zahlen: nichts kommt doppelt
local function payOut(c, state)
    if c.bonusPaid then
        return
    end
    c.bonusPaid, c.heldPaid = true, true
    c.bonus = getFinalBonus(c, state)
    -- die Schlusszahlung kommt bei jedem Ausgang: kein Lohn geht verloren. Sie zaehlt zum Bonus, damit die Geschichte stimmt.
    if AK.getFinalShare(c) > 0 then
        c.bonus, c.heldMoney = c.bonus + c.heldMoney, 0
    end
    if c.shared then
        for _, share in ipairs(AK.splitBonus(c, c.bonus)) do
            AK.pay(share.farmId, share.amount)
        end
    elseif state == "done" and c.vehicle ~= nil then
        c.vehicle.choice = AK.reward.add(c.farmId, c.vehicle, c.heldMoney + c.bonus, c.id)     -- Geld oder Fahrzeug, Wahl des Hofs
    else
        AK.pay(c.farmId, c.heldMoney + c.bonus)
    end
end

local function notifyClosed(c, state)
    if c.kind == "lot" or c.kind == "toll" then
        return      -- meldet sich selbst (ABLots.lua, ABToll.lua)
    end
    if state == "done" and c.vehicle ~= nil and c.vehicle.choice == 1 then
        AK.notifyFarm(c.farmId, "akb_farm_doneVehicle", AK.getNameArg(c), c.vehicle.name)
    elseif state == "done" and (AK.getFinalShare(c) > 0 or AK.isOnce(c)) and AK.kindHandlers[c.kind] == nil and g_i18n:hasText("ak_hm_done_total") then
        local total = c.bonus
        for _, st in ipairs(c.steps) do
            total = total + (st.farmId == c.farmId and AK.getBooked(c, st) or 0)
        end
        AK.notifyFarm(c.farmId, "ak_hm_done_total", AK.getNameArg(c), "$" .. total)
    elseif state == "done" and c.kind ~= "delivery" then
        AK.notifyFarm(c.farmId, "akb_farm_done", AK.getNameArg(c), "$" .. c.bonus)
    elseif state == "missed" then
        AK.notifyFarm(c.farmId, "akb_farm_missed", AK.getNameArg(c))
    elseif state == "ended" then
        AK.notifyFarm(c.farmId, "akb_farm_ended", AK.getNameArg(c), "@" .. c.closeReason, "$" .. c.bonus)
    end
end

local function addToHistory(farmId, c)
    local list = AK.book.history[farmId] or {}
    AK.book.history[farmId] = list
    table.insert(list, 1, c)
    while #list > HISTORY_SIZE do
        table.remove(list)
    end
end

---offenen Schritt zu Ende bringen: fertige Arbeit wird bezahlt, laufende abgebrochen
local function endStep(c, index, isFarmGone)
    local st = c.steps[index]
    if isFarmGone then
        AK.releaseMission(st)
    elseif st.state == "finished" then
        AK.settleStep(c, index)
    end
    if RUNNING[st.state] or st.state == "finished" then
        AK.abortStep(c, index)
    end
end

local isClosing = {}    -- Vertraege, die gerade schliessen: das Abrechnen des letzten Schritts schliesst sie nicht noch einmal

---Einzige Stelle, die einen Vertrag schliesst und Bonus, Praemie oder Fahrzeug gibt (nur Server).
---state: done, ended (ohne Schuld), missed oder cancelled; reasonKey: Textschluessel bei ended, sonst "".
function AK.closeContract(c, state, reasonKey)
    if isClosing[c] or AK.getContract(c.id) ~= c then
        return
    end
    isClosing[c] = true
    -- was hier schiefgeht, darf den Vertrag nicht offen halten: er haette keinen Knopf mehr und bliebe fuer immer im Buch
    local function try(func, ...)
        local ok, err = pcall(func, ...)
        if not ok then
            AK.log("Fehler beim Schliessen von Vertrag %d: %s", c.id, tostring(err))
        end
    end
    local isFarmGone = not c.shared and reasonKey == "akb_reason_farm"
    for i in ipairs(c.steps) do
        try(endStep, c, i, isFarmGone)
    end
    c.state, c.closeReason, c.closedMonth = state, reasonKey, AK.cal.monthNo()
    if not isFarmGone then
        try(payOut, c, state)
    end
    AK.book.contracts[c.id] = nil
    table.removeElement(AK.book.order, c.id)
    settling[c.id] = nil
    if c.shared then
        for _, party in ipairs(c.parties) do
            addToHistory(party.farmId, c)
        end
    elseif not isFarmGone then
        addToHistory(c.farmId, c)
        notifyClosed(c, state)
    end
    AK.log("Vertrag %d (%s) zu Ende: %s %s, Bonus %d", c.id, c.kind, state, reasonKey, c.bonus)
    isClosing[c] = nil
    AK.callModules("onContractClosed", c, state)
    AK.touch(c)
end

---------------------------------------------------------------------------------------------------
-- Knoepfe: der Server prueft Wuensche mit derselben Funktion, nach der die Seite sie zeichnet
---------------------------------------------------------------------------------------------------

---Laeuft der Vertrag auf diesen Hof? Bei mehreren Hoefen: macht er mit?
function AK.isTakingPart(c, farmId)
    return c.state == "active" and farmId ~= FarmManager.SPECTATOR_FARM_ID
        and (c.farmId == farmId or AK.trade.getParty(c, farmId) ~= nil)
end

---Hat der Hof in diesem Vertrag noch Arbeit? Bei mehreren Hoefen zaehlen nur seine Felder.
local function hasOpenWork(c, farmId)
    if not c.shared then
        return true
    end
    for _, st in ipairs(c.steps) do
        if st.farmId == farmId and not OVER[st.state] then
            return true
        end
    end
    return false
end

---laufende Feldvertraege eines Hofs, auch gemeinsame
local function countContracts(farmId)
    local n = 0
    for _, c in pairs(AK.book.contracts) do
        if AK.kindHandlers[c.kind] == nil and AK.isTakingPart(c, farmId) and hasOpenWork(c, farmId) then
            n = n + 1
        end
    end
    return n
end

local function countRunningSteps(farmId)
    local n = 0
    for _, c in pairs(AK.book.contracts) do
        for _, st in ipairs(c.steps) do
            n = n + (st.farmId == farmId and RUNNING[st.state] and 1 or 0)
        end
    end
    return n
end

---warum dieser Hof die Arbeit gerade nicht starten kann: Textschluessel, Werte; nil = er kann
local function getStartOff(st, farmId)
    if not AK.roleAllows(farmId, st.type) then
        return "akb_off_role"
    end
    local running = countRunningSteps(farmId)
    if running >= AK.cfg("maxRunningSteps") then
        return "akb_off_steps", {running}
    elseif AK.countServerMissions() >= AK.cfg("maxRunningServer") then
        return "akb_off_server"
    end
    return nil
end

---warum dieser Hof den ganzen Vertrag nicht nehmen kann
local function getContractOff(c, farmId)
    if farmId == FarmManager.SPECTATOR_FARM_ID then
        return "akb_off_noFarm"
    end
    for _, st in ipairs(c.steps) do
        if not st.optional and not AK.roleAllows(farmId, st.type) then
            return "akb_off_role"
        end
    end
    if c.forFarmId ~= 0 and c.forFarmId ~= nil and c.forFarmId ~= farmId then
        return "akb_off_otherFarm"
    end
    local running = countContracts(farmId)
    if running >= AK.cfg("maxActiveChainsPerFarm") then
        return "akb_off_limit", {running}
    end
    if AK.isOnce(c) then
        return nil      -- das Gesellenstueck braucht keinen Ruf
    end
    local ok, missing = AK.canTakeTier(farmId, c.customer, c.tier)
    if not ok then
        return AK.getRepOff(c.customerName, missing)
    end
    return nil
end

local function add(list, id, arg, off, offArgs)
    table.insert(list, {id = id, arg = arg, off = off, offArgs = offArgs})
end

---zwei Knoepfe: ohne und mit Leihgeraeten
local function addPair(list, id, arg, st, off, offArgs)
    add(list, id, arg, off, offArgs)
    if off == nil and st.leaseCount == 0 then
        off = "akb_off_noGear"
    end
    add(list, id .. "Lease", arg, off, offArgs)
end

---warum der naechste Schritt noch nicht bereit ist
local function getWaitOff(st)
    if st.type == "harvestMission" and st.readyMonth > AK.cal.monthNo() then
        return "akb_off_notRipe", {getMonthArg(st.readyMonth)}
    elseif st.type == "stonePickMission" and AK.cal.isWinter(AK.cal.period()) then
        return "akb_off_winter"
    end
    return "akb_off_notReady"
end

local function isPreparing(c, farmId)
    for _, st in ipairs(c.steps) do
        if st.mission ~= nil and st.mission.status == MissionStatus.PREPARING and st.farmId == farmId then
            return true
        end
    end
    return false
end

---Knoepfe fuer bereite und fertige Schritte dieses Hofs; wartet alles, der naechste grau mit Grund
local function addStepActions(list, c, farmId)
    local waiting, isBusy = nil, false
    for i, st in ipairs(c.steps) do
        if not c.shared or st.farmId == farmId then
            if st.state == "ready" and st.dueMonth >= AK.cal.monthNo() then
                addPair(list, "start", i, st, getStartOff(st, farmId))
            elseif st.state == "finished" then
                add(list, "settle", i)
            end
            isBusy = isBusy or st.state == "ready" or RUNNING[st.state] or st.state == "finished"
            if st.state == "pending" and not st.optional and waiting == nil then
                waiting = i
            end
        end
    end
    if waiting ~= nil and not isBusy then
        addPair(list, "start", waiting, c.steps[waiting], getWaitOff(c.steps[waiting]))
    end
end

---Gemeinschaftsvertrag: freie Felder uebernehmen
local function addTakeActions(list, c, farmId)
    local contractOff, contractArgs = nil, nil
    if not AK.isTakingPart(c, farmId) then
        contractOff, contractArgs = getContractOff(c, farmId)
    end
    for i, st in ipairs(c.steps) do
        if st.farmId == FarmManager.SPECTATOR_FARM_ID and (st.state == "pending" or st.state == "ready") then
            local off, offArgs = contractOff, contractArgs
            if off == nil then
                off, offArgs = getStartOff(st, farmId)
            end
            addPair(list, "take", i, st, off, offArgs)
        end
    end
end

---Knoepfe eines Vertrags fuer diesen Hof: Liste {id, arg, off, offArgs}, arg = Nummer des Schritts oder 0, off = Textschluessel,
---warum grau. Laeuft bei Server und Mitspielern gleich.
function AK.getActions(c, farmId)
    local handler = AK.kindHandlers[c.kind]
    if handler ~= nil then
        return handler.getActions(c, farmId)
    end
    local list = {}
    if c.state == "offer" and not c.shared then
        local off, offArgs = getContractOff(c, farmId)
        if off == nil then
            off, offArgs = getStartOff(c.steps[1], farmId)
        end
        addPair(list, "accept", 0, c.steps[1], off, offArgs)
    elseif c.shared and (c.state == "offer" or c.state == "active") then
        addTakeActions(list, c, farmId)
    end
    if AK.isTakingPart(c, farmId) then
        addStepActions(list, c, farmId)
        if hasOpenWork(c, farmId) then
            add(list, "cancel", 0, isPreparing(c, farmId) and "akb_off_wait" or nil)
        end
    end
    return list
end

---------------------------------------------------------------------------------------------------
-- Aktionen
---------------------------------------------------------------------------------------------------

---Angebot wird laufender Vertrag, alle Schritte der ersten Gruppe sind bereit (eine Lieferung hat keine Schritte)
local function activate(c, farmId, playerName)
    c.state, c.acceptedMonth, c.acceptedBy = "active", AK.cal.monthNo(), playerName
    if not c.shared then
        c.farmId = farmId
        c.bonusPercent = c.bonusPercent + AK.getRepBonus(farmId, c.customer)
    end
    AK.planSteps(c)
    for _, st in ipairs(c.steps) do
        if st.group == c.steps[1].group then
            st.state, st.farmId = "ready", c.farmId
        end
        AK.removeOpenMission(AK.getFieldById(st.fieldId))
    end
    AK.guardFields()
    AK.onLargeAccepted(c)
    if AK.field ~= nil then
        AK.field.onAccepted(c, farmId)
    end
    AK.touch(c)
end

---Schritt anstellen; freiwillige davor auf demselben Feld fallen weg
local function start(c, index, farmId, useLease, playerName)
    local st = c.steps[index]
    for i = 1, index - 1 do
        local before = c.steps[i]
        if before.fieldId == st.fieldId and before.optional and (before.state == "pending" or before.state == "ready") then
            before.state = "skipped"
        end
    end
    if AK.queueStep(c, index, farmId, useLease, playerName) then
        return true, "akb_err_busy", {}
    end
    return true, "akb_ok_queued", {}
end

local function registerPair(id, func)
    AK.registerAction(id, function(farmId, c, arg, playerName)
        return func(farmId, c, arg, playerName, false)
    end)
    AK.registerAction(id .. "Lease", function(farmId, c, arg, playerName)
        return func(farmId, c, arg, playerName, true)
    end)
end

registerPair("accept", function(farmId, c, arg, playerName, useLease)
    local handler = AK.kindHandlers[c.kind]
    if handler ~= nil and handler.accept ~= nil then
        return handler.accept(c, farmId, playerName)
    end
    activate(c, farmId, playerName)
    AK.notifyFarm(farmId, "akb_farm_accepted", playerName, AK.getNameArg(c), "$" .. AK.calcSums(c, farmId).total)
    if c.kind ~= "delivery" then
        start(c, 1, farmId, useLease, playerName)
    end
    return true, "akb_ok_accepted", {}
end)

registerPair("start", function(farmId, c, index, playerName, useLease)
    return start(c, index, farmId, useLease, playerName)
end)

---naechste Pflichtarbeit, die noch kommt
local function getNextWork(c)
    for _, st in ipairs(c.steps) do
        if st.state == "pending" and not st.optional then
            return AK.getWorkArg(st)
        end
    end
    return nil
end

AK.registerAction("settle", function(farmId, c, index)
    local st = c.steps[index]
    AK.settleStep(c, index)
    local sum, nextWork = AK.getBookedArg(c, {st}), getNextWork(c)
    if c.state == "active" and nextWork ~= nil then
        return true, "akb_ok_settledNext", {sum, nextWork}
    end
    return true, "akb_ok_settled", {sum}
end)

---fertige Arbeiten dieses Hofs abrechnen; Rueckgabe: Liste der Schritte
local function settleOwn(c, farmId)
    local list = {}
    for i, st in ipairs(c.steps) do
        if st.farmId == farmId and st.state == "finished" then
            AK.settleStep(c, i)
            table.insert(list, st)
        end
    end
    return list
end

---Ein Hof gibt seinen Teil eines Gemeinschaftsvertrags ab: Begonnenes ist fuer alle weg, der Rest wird wieder frei
local function leaveShared(c, farmId)
    local isUsed, hasField, isLost = false, false, false
    for i, st in ipairs(c.steps) do
        if st.farmId == farmId and st.state == "running" then
            AK.abortStep(c, i)
        elseif st.farmId == farmId and not OVER[st.state] then
            AK.releaseMission(st)
            st.state, st.farmId, st.useLease, st.note = "ready", FarmManager.SPECTATOR_FARM_ID, false, ""
        end
        isUsed = isUsed or st.farmId ~= FarmManager.SPECTATOR_FARM_ID and not LOST[st.state]
        hasField = hasField or st.farmId == farmId
        isLost = isLost or st.farmId == farmId and LOST[st.state]
    end
    if not isLost then
        AK.trade.addResult(farmId, c, false)    -- ein verlorenes Feld zaehlt fuer den Ruf erst beim Schliessen
    end
    if not isUsed then
        AK.closeContract(c, "cancelled", "")
    elseif not hasField then
        AK.trade.removeParty(c, farmId)
    end
    closeIfOver(c)
    AK.touch(c)
end

AK.registerAction("cancel", function(farmId, c, arg, playerName)
    local handler = AK.kindHandlers[c.kind]
    if handler ~= nil then
        return handler.cancel(c, farmId, playerName)
    end
    local settled = settleOwn(c, farmId)
    if AK.getContract(c.id) ~= c then
        return true, "akb_ok_settled", {AK.getBookedArg(c, settled)}     -- damit war alles fertig: erfuellt statt gekuendigt
    end
    local running = {}
    for _, st in ipairs(c.steps) do
        if st.farmId == farmId and st.state == "running" then
            table.insert(running, st)
        end
    end
    AK.notifyFarm(farmId, "akb_farm_cancelled", playerName, AK.getNameArg(c))
    if c.shared then
        leaveShared(c, farmId)
    else
        AK.closeContract(c, "cancelled", "")
    end
    local cost = 0
    for _, st in ipairs(running) do
        cost = cost - AK.getBooked(c, st)
    end
    if cost > 0 then
        return true, "akb_ok_cancelledCost", {"$" .. cost}
    end
    return true, "akb_ok_cancelled", {}
end)

---Ein Hof uebernimmt ein Feld eines Vertrags fuer mehrere Hoefe und beginnt damit. Mit dem ersten Feld beginnt der Vertrag.
function AK.takeStep(c, index, farmId, useLease, playerName)
    local st = c.steps[index]
    if st.farmId ~= FarmManager.SPECTATOR_FARM_ID then
        return false, "akb_off_otherFarm", {}
    end
    if c.state == "offer" then
        activate(c, farmId, playerName)
    end
    return start(c, index, farmId, useLease, playerName)
end

local STARTS = {accept = true, acceptLease = true, start = true, startLease = true, take = true, takeLease = true}
local WAITS = {pending = true, ready = true}

---Antwort auf einen Wunsch, den es (nicht mehr) gibt: jemand war schneller oder der Stand ist veraltet
local function getRefusal(c, farmId, action, index)
    local st = c.steps[index]
    if action == "accept" or action == "acceptLease" then
        return c.farmId == farmId and "akb_err_already" or "akb_err_taken"
    elseif action == "join" and AK.isTakingPart(c, farmId) then
        return "akb_err_already"
    elseif st ~= nil and (action == "take" or action == "takeLease") and st.farmId ~= farmId then
        return "akb_off_otherFarm"
    elseif st ~= nil and st.farmId == farmId and ((STARTS[action] and not WAITS[st.state]) or (action == "settle" and st.state == "paid")) then
        return "akb_err_already"
    end
    return "akb_err_unknown"
end

---Einziger Eingang fuer Wuensche der Spieler (nur Server). key = "c<id>", arg = Nummer des Schritts oder 0.
---Gibt ok, textKey, args zurueck (args: Liste, Werte wie bei AK.argText).
function AK.runBookAction(farmId, action, key, playerName, arg)
    local c = AK.getContract(tonumber(string.match(key, "^c(%d+)$")) or 0)
    arg = arg or 0
    if c == nil then
        return false, "akb_err_gone", {}
    end
    for _, a in ipairs(AK.getActions(c, farmId)) do
        if a.id == action and a.arg == arg then
            if a.off ~= nil then
                return false, a.off, a.offArgs or {}
            end
            return AK.bookActions[action](farmId, c, arg, playerName)
        end
    end
    return false, getRefusal(c, farmId, action, arg), {}
end

---------------------------------------------------------------------------------------------------
-- Takt
---------------------------------------------------------------------------------------------------

local needsBind = false     -- nach dem Laden: Schritte und Auftraege verbinden
local growthWait = 0        -- Sekunden, bis die Felder nach dem Wachstum gemessen werden

local function checkAll()
    AK.syncDeadlines()
    for _, id in ipairs({unpack(AK.book.order)}) do
        local c = AK.getContract(id)
        if c ~= nil then
            AK.checkContract(c, settling[id] ~= nil and "early" or nil)
        end
    end
    AK.updateOffers()
end

---am letzten Tag eines Monats an Arbeiten erinnern, deren Frist heute endet
local function remindLastDay()
    if AK.cal.hour() ~= AK.cfg("lastDayHour") or not AK.cal.isLastDayFrom(AK.cfg("lastDayHour")) then
        return
    end
    for _, c in pairs(AK.book.contracts) do
        for _, st in ipairs(c.state == "active" and c.steps or {}) do
            if not st.optional and AK.getStepDue(st) == AK.cal.monthNo() and (st.state == "ready" or RUNNING[st.state]) then
                AK.notifyFarm(st.farmId, "akb_farm_lastDay", AK.getWorkArg(st), st.fieldId)
            end
        end
    end
end

---Zeigen die Felder nach einem Monatswechsel evtl. noch den alten Zustand?
function AK.isFieldStateOld()
    return growthWait > 0 or AK.isMonthPending()
end

---nach dem Abrechnen: das Feld braucht einen Moment, bis es den neuen Zustand zeigt
local function checkSettled()
    for id, seconds in pairs(settling) do
        local c = AK.getContract(id)
        settling[id] = c ~= nil and seconds < AK.FIELD_SECONDS and seconds + 1 or nil
        if c ~= nil and seconds >= 2 then
            AK.checkContract(c, seconds < AK.FIELD_SECONDS and "early" or "late")
        end
    end
end

local function callHandlers(name)
    for _, id in ipairs({unpack(AK.book.order)}) do
        local c = AK.getContract(id)
        local handler = c ~= nil and AK.kindHandlers[c.kind] or nil
        if handler ~= nil and handler[name] ~= nil then
            handler[name](c)
        end
    end
end

---Fertige Arbeit eines geloeschten Hofs: seine Nummer bekommt der naechste neue Hof, dem gehoert sie nicht
local function disownSteps(c, farmId)
    for _, st in ipairs(c.steps) do
        if st.farmId == farmId and OVER[st.state] then
            st.farmId = AK.GONE_FARM
        end
    end
end

-- Hoefe, die seit dem Monatswechsel da waren, solange die Fristen des alten Monats noch nicht geprueft sind: farmId -> Monat
local seenWaiting = {}

---Die Fristen sind geprueft (oder der naechste Monat beginnt schon): jetzt zaehlt, wer in der Wartezeit da war
local function takeSeenWaiting()
    for farmId, month in pairs(seenWaiting) do
        AK.book.farmSeen[farmId] = month
    end
    seenWaiting = {}
end

---ein Hof wurde geloescht: seine Auftraege loescht das Spiel
local function onFarmDeleted(farmId)
    for _, id in ipairs({unpack(AK.book.order)}) do
        local c = AK.getContract(id)
        if AK.kindHandlers[c.kind] == nil and c.farmId == farmId then
            AK.closeContract(c, "ended", "akb_reason_farm")
        elseif AK.kindHandlers[c.kind] == nil and c.shared then
            for _, st in ipairs(c.steps) do
                if st.farmId == farmId and st.state == "ready" then
                    st.farmId = FarmManager.SPECTATOR_FARM_ID
                elseif st.farmId == farmId and not OVER[st.state] then
                    AK.releaseMission(st)
                    st.state, st.note = "skipped", "akb_reason_farm"
                end
            end
            disownSteps(c, farmId)
            closeIfOver(c)
            AK.touch(c)
        end
    end
    AK.book.farmSeen[farmId], seenWaiting[farmId] = nil, nil
    AK.book.history[farmId] = nil
    for _, list in pairs(AK.book.history) do
        for _, c in ipairs(list) do
            disownSteps(c, farmId)
            for _, party in ipairs(c.parties) do
                party.farmId = party.farmId == farmId and AK.GONE_FARM or party.farmId
            end
        end
    end
end

AK.registerModule("Vertraege", {
    onLoaded = function()
        settling, isClosing, seenWaiting = {}, {}, {}
        needsBind, growthWait = true, 0
    end,
    onSecond = function()
        if g_server == nil then
            return
        end
        if needsBind then
            needsBind = false
            AK.bindLoaded()
            growthWait = 1
        end
        -- nach einem Monatswechsel erst, wenn die Fristen des alten Monats geprueft sind: wer jetzt kommt, war dort nicht da
        local seen = AK.isFieldStateOld() and seenWaiting or AK.book.farmSeen
        for _, farmId in ipairs(AK.getOnlineFarms()) do
            seen[farmId] = AK.book.monthNo
        end
        if AK.cal.isLastDayFrom(AK.cfg("autoSettleHour")) then
            AK.settleFinished()
        end
        if AK.isMonthPending() then
            return      -- es waechst noch, danach wartet growthWait von vorn
        elseif growthWait > 0 then
            growthWait = growthWait - 1
            if growthWait == 0 then
                checkAll()
                takeSeenWaiting()
            end
        elseif not AK.isFieldStateOld() then
            checkSettled()
        end
    end,
    onHour = function()
        callHandlers("onHour")
        remindLastDay()
        -- laeuft die Zeit sehr schnell, liegt zwischen zwei Stunden keine echte Sekunde
        if AK.cal.isLastDayFrom(AK.cfg("autoSettleHour")) then
            AK.settleFinished()
        end
        -- sonst prueft onSecond nach dem Warten
        if not AK.isFieldStateOld() then
            checkAll()
        end
    end,
    onMonthEnd = function()
        AK.settleFinished()
        takeSeenWaiting()
    end,
    onMonth = function()
        callHandlers("onMonth")
        growthWait = GROWTH_SECONDS
    end,
    onFarmDeleted = onFarmDeleted
})

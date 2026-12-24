-- Beispielvertraege aller Arten und Zustaende fuer die Seite "Auftragsbuch", mit den Betraegen aus dem Bauplan (Abschnitt 4.2).
--
-- Offline: dofileFn("book_demo.lua"), dann AKBookDemo.fill().
-- Im Spiel: nur in einer Probe-Welt, denn das Buch wird ersetzt. In einer Test-Kopie der Mod diese Datei nach scripts/ legen und
-- in modDesc.xml als letzte sourceFile eintragen. Dann ist das Buch beim Start gefuellt, "akDemo" in der Konsole fuellt es neu.
-- Felder, Kunden, Verkaufsstelle und Leihgeraete nimmt die Datei von der geladenen Karte.

local AK = Auftragsketten
AKBookDemo = {}

local OWN, OTHER = 1, 2

---------------------------------------------------------------------------------------------------
-- Von der Karte
---------------------------------------------------------------------------------------------------

local fields, nextField

local function loadFields()
    fields, nextField = {}, 1
    for _, field in pairs(g_fieldManager.fields) do
        table.insert(fields, field)
    end
    table.sort(fields, function(a, b) return a:getId() < b:getId() end)
end

local function takeField()
    local field = fields[nextField]
    nextField = nextField % #fields + 1
    return field
end

local function findStation()
    for _, station in pairs(g_currentMission.storageSystem:getUnloadingStations()) do
        if station.isSellingPoint and station.owningPlaceable ~= nil then
            return station.owningPlaceable:getUniqueId(), station:getName()
        end
    end
    return "", "Handelskunde"
end

---------------------------------------------------------------------------------------------------
-- Vertraege bauen
---------------------------------------------------------------------------------------------------

---s: type oder types, pay, dazu beliebige Felder eines Schritts; size = Groesse der Leihgeraete
local function step(field, group, size, s)
    s.fieldId, s.group, s.leaseSize = field:getId(), group, size
    s.state = s.state or "pending"
    s.dueMonth = s.dueMonth or 0
    local vehicles = s.type ~= nil and g_missionManager:getVehicleGroupFromIdentifier(s.type, size, 1) or nil
    if vehicles ~= nil then
        s.leaseGroup, s.leaseCount, s.leaseCost = 1, #vehicles, #vehicles * 260
    end
    return s
end

---steps: Liste von Schritten nacheinander auf einem Feld
local function fieldContract(kind, size, ha, percent, steps, more)
    local field = takeField()
    local customer, name = AK.customerOfField(field)
    local c = {kind = kind, state = "offer", customer = customer, customerName = name, areaHa = ha, tier = size, payFactor = 1,
        bonusPercent = percent, offerUntil = AK.cal.monthNo(), steps = {}}
    for i, s in ipairs(steps) do
        c.steps[i] = step(field, i, size, s)
    end
    for key, v in pairs(more or {}) do
        c[key] = v
    end
    return c
end

---gleiche Arbeit auf mehreren Feldern, alle gleichzeitig
local function multiContract(size, ha, percent, steps, more)
    local c = fieldContract("multi", size, ha, percent, {}, more)
    for i, s in ipairs(steps) do
        c.steps[i] = step(takeField(), 1, size, s)
    end
    return c
end

local function deliveryContract(fillType, liters, price, percent, more)
    local id, name = findStation()
    local now = AK.cal.monthNo()
    local c = {kind = "delivery", state = "offer", customer = "station:" .. id, customerName = name, tier = "medium", payFactor = 1,
        offerUntil = now + 1, steps = {}, delivery = {stationId = id, fillType = fillType, liters = liters, delivered = 0, price = price,
        premiumPercent = percent, premium = AK.round100(liters * price * percent / 100), dueMonth = now + 2}}
    for key, v in pairs(more or {}) do
        c[key] = v
    end
    return c
end

---Vertrag laeuft fuer den eigenen Hof
local function running(c, by)
    c.state, c.farmId = "active", c.shared and 0 or OWN
    c.acceptedMonth, c.acceptedBy = AK.cal.monthNo(), by
    if not c.shared then
        for _, st in ipairs(c.steps) do
            st.farmId = OWN
        end
    end
    return c
end

---Vertrag ist geschlossen und steht unter Erledigt
local function closed(c, state, bonus, reason)
    running(c, "Mia")
    c.state, c.bonus, c.closeReason, c.closedMonth = state, bonus, reason, AK.cal.monthNo() - 1
    c.id = AK.book.nextId
    AK.book.nextId = c.id + 1
    table.insert(AK.book.history[OWN], AK.fillFields(c, "contract"))
end

---Shop-Eintrag irgendeines Leihgeraets als Fahrzeug-Lohn
local function vehicleReward()
    local vehicles = g_missionManager:getVehicleGroupFromIdentifier("harvestMission", "medium", 1)
    local xml = vehicles ~= nil and vehicles[1].filename or ""
    local item = g_storeManager:getItemByXMLFilename(xml)
    return {xml = xml, name = item ~= nil and AK.getVehicleName(item) or "Traktor", price = 48500, kind = "chain"}
end

---------------------------------------------------------------------------------------------------
-- Die Beispiele
---------------------------------------------------------------------------------------------------

local function addOffers()
    local now = AK.cal.monthNo()
    local function all(pay, ready)
        return {type = "harvestMission", pay = pay, readyMonth = ready or now, dueMonth = now + 1}
    end
    AK.addContract(fieldContract("evening", "medium", 5, 50, {
        all(15430),
        {type = "baleMission", pay = 15430, readyMonth = now},
        {type = "cultivateMission", pay = 15430, readyMonth = now},
        {type = "sowMission", pay = 15430, readyMonth = now}
    }, {fruit = "WHEAT"}))
    AK.addContract(fieldContract("evening", "large", 15, 50, {
        all(41250),
        {type = "baleMission", pay = 36300, readyMonth = now},
        {type = "cultivateMission", pay = 37950, readyMonth = now},
        {type = "sowMission", pay = 33280, readyMonth = now}
    }, {fruit = "BARLEY", payFactor = 1.4}))
    AK.addContract(fieldContract("prep", "small", 2, 25, {
        {type = "plowMission", pay = 8120, readyMonth = now},
        {type = "sowMission", pay = 8120, readyMonth = now}
    }, {offerUntil = now + 1}))
    AK.addContract(fieldContract("season", "medium", 5, 35, {
        {type = "sowMission", pay = 15430, readyMonth = now},
        {type = "fertilizeMission", pay = 15430, readyMonth = now + 1, optional = true},
        {types = "weedMission hoeMission herbicideMission", pay = 15430, readyMonth = now + 2, optional = true},
        {type = "harvestMission", pay = 15430, readyMonth = now + 10, dueMonth = now + 11}
    }, {fruit = "CANOLA", offerUntil = now + 1, payFactor = 1.2}))
    AK.addContract(fieldContract("season", "small", 2, 25, {
        {type = "sowMission", pay = 8120, readyMonth = now},
        {type = "harvestMission", pay = 8120, readyMonth = now + 9, dueMonth = now + 10}
    }, {fruit = "WHEAT", offerUntil = now + 1, vehicle = vehicleReward()}))
    AK.addContract(fieldContract("grass", "small", 2, 25, {
        {type = "mowMission", pay = 8120, readyMonth = now + 1},
        {type = "tedderMission", pay = 8120, readyMonth = now + 1},
        {type = "baleWrapMission", pay = 8120, readyMonth = now + 1}
    }, {fruit = "GRASS", offerUntil = now + 1}))
    AK.addContract(multiContract("medium", 15, 35, {all(15430), all(15430), all(15430)}, {fruit = "WHEAT"}))
    AK.addContract(deliveryContract("FLOUR", 20000, 0.69, 10, {forFarmId = OWN}))
    AK.addContract(multiContract("medium", 15, 35, {all(15430), all(15430), all(15430)}, {fruit = "BARLEY", shared = true}))
    AK.addContract(deliveryContract("WHEAT", 90000, 0.337, 15, {shared = true}))
end

local function addRunning()
    local now = AK.cal.monthNo()
    -- zweite Arbeit laeuft mit Leihgeraeten
    AK.addContract(running(fieldContract("evening", "medium", 5, 50, {
        {type = "harvestMission", pay = 15430, state = "paid", readyMonth = now, dueMonth = now + 1, by = "Mia"},
        {type = "baleMission", pay = 15430, state = "running", readyMonth = now, dueMonth = now, by = "Noah", useLease = true,
            mission = {completion = 0.42}},
        {type = "cultivateMission", pay = 15430, readyMonth = now},
        {type = "sowMission", pay = 15430, readyMonth = now}
    }, {fruit = "WHEAT"}), "Noah"))
    -- das Feld waechst
    AK.addContract(running(fieldContract("season", "medium", 5, 37, {
        {type = "sowMission", pay = 15430, state = "paid", readyMonth = now - 1, dueMonth = now},
        {type = "fertilizeMission", pay = 15430, state = "skipped", readyMonth = now, optional = true},
        {types = "weedMission hoeMission herbicideMission", pay = 15430, readyMonth = now + 1, optional = true},
        {type = "harvestMission", pay = 15430, readyMonth = now + 9, dueMonth = now + 10}
    }, {fruit = "BARLEY"}), "Mia"))
    -- fertig, noch nicht abgerechnet
    AK.addContract(running(fieldContract("prep", "small", 2, 25, {
        {type = "plowMission", pay = 8120, state = "finished", readyMonth = now, dueMonth = now + 1, useLease = true},
        {type = "sowMission", pay = 8120, readyMonth = now}
    }), "Mia"))
    -- mehrere Felder zugleich
    AK.addContract(running(multiContract("medium", 15, 35, {
        {type = "harvestMission", pay = 15430, state = "running", readyMonth = now, dueMonth = now + 1, mission = {completion = 0.8}},
        {type = "harvestMission", pay = 15430, state = "ready", readyMonth = now, dueMonth = now + 1},
        {type = "harvestMission", pay = 15430, state = "ready", readyMonth = now, dueMonth = now + 1, note = "akb_err_gear"}
    }, {fruit = "WHEAT"}), "Noah"))
    AK.addContract(running(fieldContract("season", "small", 2, 25, {
        {type = "sowMission", pay = 8120, state = "paid", readyMonth = now - 9, dueMonth = now - 8},
        {type = "harvestMission", pay = 8120, state = "ready", readyMonth = now, dueMonth = now}
    }, {fruit = "WHEAT", vehicle = vehicleReward()}), "Noah"))
    local delivery = running(deliveryContract("WHEAT", 30000, 0.337, 15), "Mia")
    delivery.delivery.delivered = 12500
    AK.addContract(delivery)
    -- eigenes Feld, fremdes Feld, freies Feld
    AK.addContract(running(multiContract("medium", 15, 35, {
        {type = "harvestMission", pay = 15430, state = "paid", farmId = OWN, readyMonth = now, dueMonth = now + 1},
        {type = "harvestMission", pay = 15430, state = "running", farmId = OTHER, readyMonth = now, dueMonth = now + 1},
        {type = "harvestMission", pay = 15430, state = "ready", readyMonth = now, dueMonth = now + 1}
    }, {fruit = "BARLEY", shared = true, parties = {{farmId = OWN, amount = 5, pay = 15430}, {farmId = OTHER}}}), "Mia"))
    -- ein anderer Hof hat angefangen, der eigene kann noch mitmachen
    AK.addContract(running(multiContract("medium", 15, 35, {
        {type = "harvestMission", pay = 15430, state = "running", farmId = OTHER, readyMonth = now, dueMonth = now + 1},
        {type = "harvestMission", pay = 15430, state = "ready", readyMonth = now, dueMonth = now + 1},
        {type = "harvestMission", pay = 15430, state = "ready", readyMonth = now, dueMonth = now + 1}
    }, {fruit = "WHEAT", shared = true, parties = {{farmId = OTHER}}}), "Lena"))
    local shared = running(deliveryContract("FLOUR", 60000, 0.69, 15, {shared = true,
        parties = {{farmId = OWN, amount = 14000}, {farmId = OTHER, amount = 7000}}}), "Mia")
    shared.delivery.delivered = 21000
    AK.addContract(shared)
end

local function addClosed()
    local now = AK.cal.monthNo()
    local function paid(typeName, pay, more)
        local s = {type = typeName, pay = pay, state = "paid", readyMonth = now - 2, dueMonth = now - 1}
        for key, v in pairs(more or {}) do
            s[key] = v
        end
        return s
    end
    AK.book.history[OWN] = {}
    closed(fieldContract("season", "medium", 5, 35, {
        paid("sowMission", 15430), paid("fertilizeMission", 15430, {optional = true}), paid("harvestMission", 15430, {useLease = true})
    }, {fruit = "WHEAT"}), "done", 10800, "")
    closed(fieldContract("season", "small", 2, 25, {
        paid("sowMission", 8120), {type = "harvestMission", pay = 8120, state = "missed", readyMonth = now - 2, dueMonth = now - 1}
    }, {fruit = "BARLEY"}), "missed", 0, "")
    closed(fieldContract("evening", "medium", 5, 50, {
        paid("harvestMission", 15430), {type = "cultivateMission", pay = 15430}, {type = "sowMission", pay = 15430}
    }, {fruit = "WHEAT"}), "ended", 7700, "akb_reason_calendar")
    closed(fieldContract("prep", "small", 2, 25, {
        {type = "plowMission", pay = 8120, state = "failed"}, {type = "sowMission", pay = 8120}
    }), "cancelled", 0, "")
    closed(fieldContract("season", "small", 2, 25, {paid("sowMission", 8120), paid("harvestMission", 8120)},
        {fruit = "WHEAT", vehicle = vehicleReward()}), "done", 0, "")
    local delivery = deliveryContract("FLOUR", 20000, 0.69, 10)
    delivery.delivery.delivered = 20000
    closed(delivery, "done", 1400, "")
    closed(multiContract("medium", 15, 35, {
        paid("harvestMission", 15430, {farmId = OWN}), paid("harvestMission", 15430, {farmId = OWN}),
        paid("harvestMission", 15430, {farmId = OTHER})
    }, {fruit = "WHEAT", shared = true, parties = {{farmId = OWN, amount = 10, pay = 30860, share = 13900},
        {farmId = OTHER, amount = 5, pay = 15430, share = 6900}}}), "done", 20800, "")
end

---ersetzt das Buch durch die Beispiele
function AKBookDemo.fill()
    AK.book = AK.newBook()
    AK.book.monthNo = 20
    loadFields()
    addOffers()
    addRunning()
    addClosed()
    -- Ruf: je Kunde der Karte eine andere Stufe
    local points, rep = {17, 9, 4, 1, 0}, {}
    for _, c in ipairs(AK.book.history[OWN]) do
        if rep[c.customer] == nil then
            rep[c.customer] = table.remove(points, 1) or 0
        end
    end
    AK.book.rep[OWN] = rep
    AK.markDirty()
    AKBookMenu.onDataChanged()
    return "Auftragsbuch mit Beispielen gefuellt"
end

AK.registerModule("beispiele", {onStartMission = AKBookDemo.fill})
if addConsoleCommand ~= nil then
    addConsoleCommand("akDemo", "Auftragsbuch mit Beispielen fuellen", "fill", AKBookDemo)
end

-- FS25_Auftragsketten - Auftragsbuch: macht aus AK.book die Eintraege der Menueseite
--
-- Hier steht, was die Seite zeigt, aber nichts von der Oberflaeche. Ein Eintrag ist entweder eine Gruppenzeile
-- {header = true, key, title} oder ein Vertrag bzw. Kunde:
--   key, title, listTitle, customer, sum, duration, durationColor, image, status, statusColor
--   rows     Zeilen des Detailfelds, Arten siehe AKBookView.displayRows
--   actions  Knoepfe {id, text, off, offKey, options = {{arg, text, confirm}}}, off = warum der Knopf grau ist
--   reasonsOnTop  Angebot: warum ein Knopf grau ist, steht oben auf der Seite
--   blocked  Angebot, das dieser Hof gerade nicht annehmen kann; statusReason = der Grund steht schon in der Statuszeile
--   marks    was "Auf Karte zeigen" zeigen kann: {fields = {Feldnummern}, places = {Verkaufsstellen {name, stationId, x, z}}}

local AK = Auftragsketten

local T = AK.text
local tollGoods, tollRows       -- Fabriken der Karte, weiter unten

local CLOSED_COLOR = {done = "good", ended = "warn", missed = "bad", cancelled = "bad"}
local OVER = {paid = true, skipped = true, missed = true, failed = true}

---------------------------------------------------------------------------------------------------
-- Werte als Text
---------------------------------------------------------------------------------------------------

local function monthName(monthNo)
    return T("akb_month_" .. AK.cal.periodOf(monthNo))
end

local function number(v)
    return g_i18n:formatNumber(math.floor(v + 0.5), 0)
end

local function area(ha)
    return g_i18n:formatArea(ha, 1)
end

local function fillType(name)
    return g_fillTypeManager:getFillTypeByName(name)
end

local function fillTitle(name)
    local ft = fillType(name)
    return ft ~= nil and ft.title or name
end

local function fruitTitle(name)
    local desc = g_fruitTypeManager:getFruitTypeByName(name)
    return desc ~= nil and desc.fillType ~= nil and desc.fillType.title or fillTitle(name)
end

local function farmName(farmId)
    local farm = g_farmManager:getFarmById(farmId)
    return farm ~= nil and farm.name or T("akb_other_farm")
end

local function stepTitle(st)
    if AK.FRUIT_WORK[st.type] and (st.fruit or "") ~= "" then
        return T("akb_work_" .. st.type, fruitTitle(st.fruit))      -- "Weizen ernten", "Raps saeen"
    end
    if st.type ~= "" then
        return T("ak_type_" .. st.type)
    end
    local types = AK.splitWords(st.types)
    return #types == 1 and T("ak_type_" .. types[1]) or T("akb_type_weeds")
end

-- alle Felder eines Vertrags, jedes einmal
local function contractFields(c)
    local list, seen = {}, {}
    for _, st in ipairs(c.steps) do
        if not seen[st.fieldId] then
            seen[st.fieldId] = true
            table.insert(list, st.fieldId)
        end
    end
    return list
end

---Name des Vertrags und ein kuerzerer fuer die linke Liste
local function contractTitle(c)
    if c.delivery ~= nil then
        local goods = fillTitle(c.delivery.fillType)
        return T(c.shared and "akb_name_sharedDelivery" or "akb_name_delivery", goods), goods
    end
    if c.lot ~= nil then
        local goods = fillTitle(c.lot.fillType)
        return T("akb_name_lot", goods), goods
    end
    if c.toll ~= nil then
        return c.toll.name, fillTitle(c.toll.products[1].output)
    end
    local fields = contractFields(c)
    if c.kind == "multi" then
        return T(c.shared and "akb_name_sharedMulti" or "akb_name_multi", #fields), T("akb_short_multi", stepTitle(c.steps[1]), #fields)
    end
    local title = T("akb_name_" .. c.kind, fields[1])
    return title, title
end

---Name eines Vertrags; ist er laenger als maxChars, die kurze Fassung
function AK.getContractTitle(c, maxChars)
    local title, short = contractTitle(c)
    return string.len(title) <= maxChars and title or short
end

---------------------------------------------------------------------------------------------------
-- Bilder
---------------------------------------------------------------------------------------------------

local function storeItem(filename)
    return g_storeManager:getItemByXMLFilename(filename)
end

---Shop-Bild eines Leihgeraets, passend zu seiner Ausstattung
local function vehicleImage(vehicle)
    local item = storeItem(vehicle.filename)
    if item == nil then
        return nil
    end
    for name, id in pairs(vehicle.configurations or {}) do
        local config = item.configurations ~= nil and item.configurations[name] ~= nil and item.configurations[name][id] or nil
        if config ~= nil and config.vehicleIcon ~= nil and config.vehicleIcon ~= "" then
            return config.vehicleIcon
        end
    end
    return item.imageFilename
end

local function customerImage(key)
    local customer = AK.getCustomer(key)
    if customer == nil or customer.kind ~= "npc" then
        return nil
    end
    local npc = g_npcManager:getNPCByName(customer.npcName)
    return npc ~= nil and (npc.getImageFilename ~= nil and npc:getImageFilename() or npc.imageFilename) or nil
end

local function contractImage(c)
    local item = c.vehicle ~= nil and storeItem(c.vehicle.xml) or nil
    if item ~= nil then
        return item.imageFilename
    end
    local goods = c.delivery or c.lot or (c.toll ~= nil and {fillType = c.toll.products[1].input}) or nil
    local image = goods == nil and customerImage(c.customer) or nil
    if image ~= nil and image ~= "" then
        return image
    end
    local name = goods ~= nil and goods.fillType or c.fruit
    local ft = name ~= "" and fillType(name) or nil
    return ft ~= nil and ft.hudOverlayFilename or nil
end

---Leihgeraete eines Schritts: Bilder und Namen; nil = der Satz ist auf diesem PC nicht bekannt
local function gearOf(st)
    local vehicles = g_missionManager:getVehicleGroupFromIdentifier(st.type, st.leaseSize, st.leaseGroup)
    if vehicles == nil then
        return nil
    end
    local images, names = {}, {}
    for _, vehicle in ipairs(vehicles) do
        local item = storeItem(vehicle.filename)
        if item ~= nil then
            table.insert(images, vehicleImage(vehicle))
            table.insert(names, AK.getVehicleName(item))
        end
    end
    return images, table.concat(names, ", ")
end

---Namen der Leihgeraete eines Schritts, siehe AK.argText; kennt dieser PC den Satz nicht, ihre Anzahl
function AK.getGearArg(st)
    local _, names = gearOf(st)
    return names ~= nil and names ~= "" and names or "@akb_gear_count|" .. st.leaseCount
end

---------------------------------------------------------------------------------------------------
-- Schritte
---------------------------------------------------------------------------------------------------

-- die Ware dieser Arbeiten gehoert dem Kunden und muss zu ihm gebracht werden
local BRINGS_GOODS = {harvestMission = true, baleMission = true}

---Abladestelle eines laufenden Schritts, siehe trade.getDropOff
local function dropOffOf(st)
    return st.state == "running" and AK.trade.getDropOff(st.mission) or nil
end

---Fortschritt des laufenden Auftrags in Prozent, nil = das Auftrags-Objekt ist noch nicht da
local function progressOf(st)
    return st.mission ~= nil and math.floor((st.mission.completion or 0) * 100 + 0.5) or nil
end

-- Frist eines Schritts; solange er wartet, steht sie noch nicht fest und der geschaetzte Monat gilt
local function dueOf(st)
    return AK.getStepDue(st)
end

local TO_DO = {ready = true, queued = true, running = true}

---Ein Satz, was bei diesem Schritt zu tun ist
local function hintOf(st)
    if st.type == "sowMission" and (st.fruit or "") ~= "" then
        return T("akb_do_sowFruit", fruitTitle(st.fruit))
    end
    return T("akb_do_" .. st.type)
end

local function isOwn(c, st, farmId)
    return not c.shared or st.farmId == farmId
end

local function isFree(c, st)
    return c.shared and st.farmId == 0 and not OVER[st.state]
end

-- noch nicht gestartet, und dieser Hof koennte es tun
local function canStart(c, st, farmId)
    return (st.state == "pending" or st.state == "ready") and (c.state == "offer" or isOwn(c, st, farmId) or isFree(c, st))
end

---Schritte eines Hofs, bei Gemeinschaftsvertraegen nur die uebernommenen Felder
local function ownSteps(c, farmId)
    local list = {}
    for _, st in ipairs(c.steps) do
        if isOwn(c, st, farmId) then
            table.insert(list, st)
        end
    end
    return list
end

---Geldsummen fuer diesen Hof. Bei einem Vertrag fuer mehrere Hoefe zaehlen nur seine Felder, solange er keins hat die freien:
---AK.calcSums liefert dort den Bonus aller Hoefe zusammen.
local function sumsOf(c, farmId)
    if not c.shared or c.delivery ~= nil then
        return AK.calcSums(c, farmId)
    end
    local sums = {bonusPercent = c.bonusPercent, fixed = 0, bonus = 0, paid = 0, lease = 0}
    local hasOwn = #ownSteps(c, farmId) > 0
    for _, st in ipairs(c.steps) do
        local counts = isFree(c, st)
        if hasOwn then
            counts = st.farmId == farmId and st.state ~= "missed" and st.state ~= "failed"
        end
        if counts then
            sums.lease = sums.lease + (st.leaseCost or 0)
            sums.fixed = sums.fixed + st.pay
            sums.bonus = sums.bonus + AK.getSharedFieldBonus(c, st)
            sums.paid = sums.paid + (st.state == "paid" and st.pay or 0)
        end
    end
    sums.total = sums.fixed + sums.bonus
    sums.open = sums.total - sums.paid
    return sums
end

---Stand eines Schritts als Text und Farbe
local function stepState(c, st, farmId)
    local now = AK.cal.monthNo()
    if c.state == "offer" then
        if st.readyMonth > now then
            return T("akb_state_pendingMonth", monthName(st.readyMonth))
        elseif st.group == c.steps[1].group then
            return T("akb_state_now"), "good"
        end
        return T("akb_state_then")
    end
    if CLOSED_COLOR[c.state] ~= nil and not OVER[st.state] then
        return T("akb_state_dropped"), "dim"        -- der Vertrag war vorher zu Ende
    elseif isFree(c, st) then
        return T("akb_state_open"), "good"
    end
    local text, color
    if st.state == "pending" then
        text = st.readyMonth > now and T("akb_state_pendingMonth", monthName(st.readyMonth)) or T("akb_state_pending")
    elseif st.state == "ready" then
        text, color = T("akb_state_ready", monthName(AK.getStepDue(st))), "warn"
    elseif st.state == "running" then
        local progress = progressOf(st)
        text = progress ~= nil and T("akb_state_running", progress) or T("akb_state_runningPlain")
    elseif st.state == "paid" and AK.isHeld(c, st) and (c.state == "active" or c.state == "done") then
        text, color = T("akb_state_held"), "good"       -- endet der Vertrag ohne das Fahrzeug, wird auch dieser Lohn bezahlt
    else
        text = T("akb_state_" .. st.state)
        color = ({finished = "good", paid = "good", missed = "bad", failed = "bad", skipped = "dim"})[st.state]
    end
    if isOwn(c, st, farmId) then
        return text, color
    elseif OVER[st.state] or st.state == "finished" then
        return farmName(st.farmId) .. ": " .. text
    end
    return T("akb_state_other", farmName(st.farmId))
end

---------------------------------------------------------------------------------------------------
-- Zeilen des Detailfelds
---------------------------------------------------------------------------------------------------

local function add(rows, kind, c1, c2, c3, color)
    table.insert(rows, {kind = kind, c1 = c1, c2 = c2, c3 = c3, color = color})
end

---Arbeit mit Nummer, bei mehreren Feldern mit Feldnummer
local function stepLabel(c, st, n)
    if #contractFields(c) > 1 then
        return T("akb_step_field", n, stepTitle(st), st.fieldId)
    end
    return T("akb_step_line", n, stepTitle(st))
end

local function addFieldRows(rows, c)
    local fields = contractFields(c)
    if #fields == 1 then
        add(rows, "row", T("akb_row_field"), fields[1] .. ", " .. area(c.areaHa))
    elseif #fields > 1 then
        add(rows, "row", T("akb_row_fields"), T("akb_row_fieldValue", table.concat(fields, ", "), area(c.areaHa)))
    end
    -- Abendkette: geerntet wird die eine Frucht, gesaet eine andere. "Frucht: Weizen" klang nach der Saat (26.12.2026), dort steht
    -- die Frucht nur beim Schritt
    if c.fruit ~= "" and c.kind ~= "evening" then
        add(rows, "row", T("akb_row_fruit"), fruitTitle(c.fruit))
    end
end

---Dauer in Monaten bis zum letzten Pflichtschritt und der Monat, in dem alles fertig sein muss
local function contractSpan(c)
    local months, last = 0, 0
    for _, st in ipairs(c.steps) do
        if not st.optional and not OVER[st.state] then
            months = math.max(months, st.readyMonth - AK.cal.monthNo())
            last = math.max(last, dueOf(st))
        end
    end
    return months, last
end

local function durationText(months)
    if months <= 0 then
        return T("akb_duration_now")
    elseif months == 1 then
        return T("akb_duration_month1")
    end
    return T("akb_duration_months", months)
end

---Pflichtschritte mit Lohn und Abladestelle, freiwillige stehen getrennt darunter (addOptionalRows)
local function addStepRows(rows, c, farmId)
    add(rows, "head", T("akb_head_work"), nil, T("akb_head_pay"))
    local n, isExplained = 0, {}
    for _, st in ipairs(c.steps) do
        if not st.optional then
            n = n + 1
            local state, color = stepState(c, st, farmId)
            local isUnpaid = CLOSED_COLOR[c.state] ~= nil and st.state ~= "paid"     -- dafuer gab es nichts
            add(rows, "step", stepLabel(c, st, n), state, not isUnpaid and AK.formatMoney(st.pay) or nil, color)
            if c.state == "active" and TO_DO[st.state] and st.type ~= "" and isOwn(c, st, farmId) and not isExplained[st.type] then
                isExplained[st.type] = true
                add(rows, "text", hintOf(st), nil, nil, "white")
            end
            local dropOff = isOwn(c, st, farmId) and dropOffOf(st) or nil
            if dropOff ~= nil then
                add(rows, "row", T("akb_row_dropoff"), dropOff.name, nil, "warn")
            end
        end
    end
end

---Zeile mit den Leihgeraeten eines Schritts
local function addGearRow(rows, st, label)
    if st.leaseGroup == 0 then
        add(rows, "row", label, T("akb_gear_none"))
        return
    end
    local images, names = gearOf(st)
    if images == nil then
        add(rows, "step", label, T("akb_gear_count", st.leaseCount), AK.formatMoney(st.leaseCost))
    else
        table.insert(rows, {kind = "gear", c1 = label, c3 = AK.formatMoney(st.leaseCost), images = images, names = names})
    end
end

---Leihgeraete aller Pflichtschritte, die der Hof noch starten kann
local function addGearRows(rows, c, farmId)
    local total, count, n = 0, 0, 0
    for _, st in ipairs(c.steps) do
        if not st.optional then
            n = n + 1
            if canStart(c, st, farmId) then
                if count == 0 then
                    add(rows, "head", T("akb_head_gear"), nil, T("akb_head_rent"))
                end
                addGearRow(rows, st, stepLabel(c, st, n))
                count = count + 1
                total = total + st.leaseCost
            end
        end
    end
    if count > 1 and total > 0 then
        add(rows, "amount", T("akb_lease_total"), nil, AK.formatMoney(total))
    end
end

local function addOptionalRows(rows, c, farmId)
    local first = true
    for _, st in ipairs(ownSteps(c, farmId)) do
        if st.optional then
            if first then
                first = false
                add(rows, "head", T("akb_head_optional"), nil, T("akb_head_pay"))
                add(rows, "text", T("akb_optional_hint"))
            end
            local state, color = "", nil
            if c.state ~= "offer" then
                state, color = stepState(c, st, farmId)
            end
            add(rows, "step", stepTitle(st), state, AK.formatMoney(st.pay), color)
            if st.leaseGroup > 0 and canStart(c, st, farmId) then
                addGearRow(rows, st, T("akb_head_gear"))
            end
        end
    end
end

---Bonus und Gesamtsumme, bei Fahrzeug-Vertraegen der Wert des Fahrzeugs
local function addTotalRows(rows, c, farmId, sums)
    if sums.bonus > 0 then
        add(rows, "amount", T(c.shared and "akb_bonus_field" or "akb_bonus", sums.bonusPercent), nil, AK.formatMoney(sums.bonus))
    end
    if c.vehicle ~= nil then
        add(rows, "total", T("akb_total_vehicle"), nil, AK.formatMoney(c.vehicle.price), "good")
        add(rows, "text", T("akb_vehicle_instead", c.vehicle.name, AK.formatMoney(c.vehicle.price)), nil, nil, "white")
        add(rows, "text", T("akb_vehicle_hint", AK.formatMoney(sums.fixed + sums.bonus)))
        if c.state == "offer" and (sums.lease or 0) > 0 then
            add(rows, "text", T("akb_vehicle_rent", AK.formatMoney(sums.lease)), nil, nil, "white")
        end
        return
    end
    local label = "akb_total"
    if c.shared and c.state == "active" then
        label = #ownSteps(c, farmId) > 0 and "akb_total_own" or "akb_total_free"
    end
    add(rows, "total", T(label), nil, AK.formatMoney(sums.total), "good")
    if c.state == "offer" and (sums.lease or 0) > 0 then
        add(rows, "text", T("ak_hm_after_rent", AK.formatMoney(sums.total - sums.lease)), nil, nil, "white")
    end
    if c.state == "offer" and not c.shared then
        local extra = AK.getRepBonus(farmId, c.customer)
        if extra > 0 and sums.bonus > 0 then
            local level = AK.getRepLevel(AK.getRep(farmId, c.customer))
            add(rows, "text", T("akb_bonus_rep", extra, T("akb_rep_level_" .. level), AK.customerName(c)))
        end
    elseif c.state == "active" and label ~= "akb_total_free" then
        add(rows, "amount", T("akb_total_paid"), nil, AK.formatMoney(sums.paid))
        add(rows, "amount", T("akb_total_open"), nil, AK.formatMoney(sums.open))
    end
end

---wer bei einem Gemeinschaftsvertrag mitmacht
local function addPartyRows(rows, c)
    if #c.parties == 0 then
        return
    end
    local all = 0
    for _, p in ipairs(c.parties) do
        all = all + p.amount
    end
    add(rows, "head", T("akb_head_parties"))
    for _, p in ipairs(c.parties) do
        local amount = c.delivery ~= nil and T("akb_shared_liters", number(p.amount)) or area(p.amount)
        local percent = all > 0 and math.floor(p.amount / all * 100 + 0.5) or 0
        add(rows, "row", T("akb_shared_part", farmName(p.farmId)), T("akb_shared_partValue", amount, percent))
    end
end

---warum ein Start nicht geklappt hat (z. B. Platz am Shop belegt): steht ganz oben
local function addNoteRows(rows, c, farmId)
    for _, st in ipairs(c.steps) do
        if canStart(c, st, farmId) and st.state == "ready" and st.note ~= "" then
            add(rows, "text", AK.argText("@" .. st.note), nil, nil, "warn")
        end
    end
end

local function addHints(rows, c, farmId)
    local sows, harvest, isWhole, needsDropOff = false, nil, true, false
    for _, st in ipairs(c.steps) do
        sows = sows or st.type == "sowMission"
        isWhole = isWhole and (st.state == "paid" or not OVER[st.state])
        needsDropOff = needsDropOff or BRINGS_GOODS[st.type] and not OVER[st.state] and st.state ~= "finished" and dropOffOf(st) == nil
        if canStart(c, st, farmId) then
            if st.type == "harvestMission" and harvest == nil then
                harvest = st
            end
        end
    end
    if harvest ~= nil then
        add(rows, "text", T("akb_harvest_hint", monthName(dueOf(harvest))), nil, nil, "white")
        if sows and harvest.state == "pending" and c.kind == "season" then
            add(rows, "text", T("akb_season_hint"))
        end
    end
    if needsDropOff then
        add(rows, "text", T("akb_harvest_customer"))
    end
    if c.shared then
        add(rows, "text", T("akb_shared_hint"))
        if isWhole then
            add(rows, "text", T("akb_shared_bonus", AK.formatMoney(AK.getSharedExtra(c))))
        end
    end
end

local function pricePer1000(price)
    return AK.formatMoney(math.floor(price * 1000 + 0.5))
end

---bester Preis, den gerade eine Verkaufsstelle zahlt, die keinem Hof gehoert; nil = keine nimmt die Ware
local function bestPrice(name)
    local best, ft = nil, fillType(name)
    for _, s in ipairs(ft ~= nil and AK.trade.getStations() or {}) do
        if not s.owned and s.station.acceptedFillTypes ~= nil and s.station.acceptedFillTypes[ft.index] then
            best = math.max(best or 0, s.station:getEffectiveFillTypePrice(ft.index) or 0)
        end
    end
    return best
end

local function monthSpan(from, to)
    return to > from and T("akb_lot_span", monthName(from), monthName(to)) or monthName(from)
end

---Bedingungen einer Anbauzusage mit ihrem Stand; bei allen anderen Losen nichts
local function addQualityRows(rows, c)
    local q = AK.lots.getQuality(c)
    if q == nil or #q.need == 0 then
        return
    end
    add(rows, "head", T("ak_hm_q_head", q.pct))
    for _, name in ipairs(q.need) do
        local met = q.checked and q.ok[name]
        add(rows, "row", T("ak_hm_q_" .. name), T(not q.checked and "ak_hm_q_open" or met and "ak_hm_q_ok" or "ak_hm_q_missed"),
            nil, met and "good" or nil)
    end
    add(rows, "text", T("ak_hm_q_hint", q.field))
end

-- Festpreis (intern: Los). Die Eintraege stehen nur im Markt (Reiter "market") und unter Erledigte.
local function lotRows(c, farmId)
    local rows, lot = {}, c.lot
    local liters = AK.lots.getLiters(c, farmId)
    local isOpen = c.state == "offer" or c.state == "active"
    local best = isOpen and bestPrice(lot.fillType) or nil
    if isOpen then
        add(rows, "text", T("akb_lot_what", fillTitle(lot.fillType)), nil, nil, "white")
    end
    if c.state == "offer" then
        add(rows, "head", T("akb_lot_how"))
        add(rows, "text", T("akb_lot_step1", monthName(c.offerUntil)))
        add(rows, "text", T("akb_lot_step2", monthSpan(lot.sowFrom, lot.sowTo)))
        add(rows, "text", T("akb_lot_step3", monthName(lot.harvest)))
        add(rows, "text", T("akb_lot_step4", monthName(lot.dueMonth)))
        add(rows, "gap")
    else
        add(rows, "row", T("akb_delivery_progress"), T("akb_delivery_progressValue", number(lot.delivered), number(lot.liters)),
            nil, lot.delivered >= lot.liters and "good" or nil)
    end
    if c.state == "active" then
        add(rows, "row", T("akb_lot_free"), T("akb_lot_liters", number(math.max(0, lot.liters - lot.delivered))))
        add(rows, "row", T("akb_lot_until"), T("akb_monthEnd", monthName(lot.dueMonth)))
        if lot.delivered <= 0 then
            add(rows, "row", T("akb_lot_sow"), monthSpan(lot.sowFrom, lot.sowTo))
            add(rows, "row", T("akb_lot_harvest"), monthName(lot.harvest))
        end
    end
    addQualityRows(rows, c)
    add(rows, "row", T("akb_lot_price"), pricePer1000(lot.price), nil, "good")
    if best ~= nil then
        add(rows, "row", T("akb_lot_now"), pricePer1000(best))
    end
    if c.state == "offer" then
        local ha = AK.lots.getAreaFor(c, liters)
        add(rows, "row", T("akb_lot_amount"), ha ~= nil and T("akb_lot_amountArea", number(liters), area(ha)) or T("akb_lot_amountValue", number(liters)))
        add(rows, "total", T("akb_lot_total"), nil, AK.formatMoney(math.floor(liters * lot.price + 0.5)), "good")
        local more = best ~= nil and math.floor(liters * (lot.price - best)) or 0
        if more > 0 then
            add(rows, "amount", T("akb_lot_more"), nil, AK.formatMoney(more))
        end
    else
        add(rows, "amount", T("akb_lot_topUp"), nil, AK.formatMoney(lot.topUp))
    end
    if isOpen then
        add(rows, "text", T("akb_lot_hint"))
    end
    return rows
end

local function signed(percent)
    return T("akb_market_value", (percent > 0 and "+" or "") .. percent)
end

---Fruechte einer Seite des Berichts mit ihren Prozenten
local function marketRows(rows, headKey, list, color)
    if #list > 0 then
        add(rows, "head", T(headKey))
        for _, m in ipairs(list) do
            add(rows, "row", fillTitle(m.name), signed(m.percent), nil, color)
        end
    end
end

local MARKET_LIMIT = 5      -- ab so viel Prozent zaehlt eine Frucht als gefragt oder schwach
local MARKET_SHOWN = 4      -- so viele je Seite stehen im Bericht

local function titles(list, count)
    local names = {}
    for i = 1, math.min(count, #list) do
        names[i] = fillTitle(list[i].name)
    end
    return #names > 0 and table.concat(names, ", ") or "-"
end

local function movers(market, up)
    local list = AK.lots.getMovers(market, up, MARKET_LIMIT)
    while #list > MARKET_SHOWN do
        table.remove(list)
    end
    return list
end

---der kurze Marktbericht; nil = es gibt keinen
local function marketEntry()
    local market, following = AK.book.market, AK.book.marketNext
    if not AK.cfg("marketReport") or next(market) == nil then
        return nil
    end
    local good, bad = movers(market, true), movers(market, false)
    local rows = {}
    marketRows(rows, "akb_market_good", good, "good")
    marketRows(rows, "akb_market_bad", bad, "bad")
    if #good == 0 and #bad == 0 then
        add(rows, "text", T("akb_market_calm"))
    end
    if next(following) ~= nil then
        local up, down = movers(following, true), movers(following, false)
        add(rows, "head", T("akb_market_next"))
        for _, list in ipairs({{up, "good"}, {down, "bad"}}) do
            for _, m in ipairs(list[1]) do
                add(rows, "row", fillTitle(m.name), signed(m.percent), nil, list[2])
            end
        end
        if #up == 0 and #down == 0 then
            add(rows, "text", T("akb_market_nextCalm"))
        end
    end
    add(rows, "gap")
    add(rows, "text", T("akb_market_hint"))
    local title = T("akb_market_title")
    return {key = "market", title = title, listTitle = title, customer = AKBookView.firstFit("customer", T("akb_market_short", titles(good, 2))),
        short = T("akb_market_short", titles(good, 2)),        -- "Unser Hof" hat mehr Platz als die Kundenspalte
        sum = "", duration = "", status = T("akb_market_status", titles(good, 3), titles(bad, 3)), rows = rows, actions = {},
        image = contractImage({steps = {}, customer = "", fruit = #good > 0 and good[1].name or next(market)}), marks = {fields = {}, places = {}}}
end

local function deliveryRows(c)
    local rows, d = {}, c.delivery
    add(rows, "text", T("akb_delivery_what", number(d.liters), fillTitle(d.fillType), AK.customerName(c)), nil, nil, "white")
    if c.state ~= "offer" then
        add(rows, "row", T("akb_delivery_progress"), T("akb_delivery_progressValue", number(d.delivered), number(d.liters)),
            nil, d.delivered >= d.liters and "good" or nil)
    end
    if c.state ~= "offer" then      -- beim Angebot steht die Frist oben in den vier Zeilen
        add(rows, "row", T("akb_row_until"), T("akb_monthEnd", monthName(d.dueMonth)))
    end
    if (c.notBefore or 0) > AK.cal.monthNo() and (c.state == "offer" or c.state == "active") then
        add(rows, "text", T("ak_hm_not_before", monthName(c.notBefore)), nil, nil, "warn")
    end
    if d.harvest then
        add(rows, "text", T("akb_delivery_harvest"), nil, nil, "warn")
    end
    add(rows, "head", T("akb_delivery_got"))
    local wood = d.fillType == "WOOD"    -- der Erloes haengt an den Staemmen, die Praemie steht trotzdem fest
    add(rows, "amount", T(wood and "akb_delivery_valueWood" or "akb_delivery_value"), nil, AK.formatMoney(d.liters * d.price))
    -- eine feste Praemie hat keinen Prozentsatz, ein errechneter waere irrefuehrend
    local isFixed = d.special or (c.bonusFix or 0) > 0
    add(rows, "total", isFixed and T("ak_hm_delivery_premium") or T("akb_delivery_premium", d.premiumPercent), nil,
        AK.formatMoney(d.premium), "good")
    add(rows, "text", T("akb_delivery_hint"))
    add(rows, "text", T(wood and "akb_delivery_wood" or "akb_delivery_noDirect"))
    if c.shared then
        add(rows, "text", T("akb_shared_split"))
        addPartyRows(rows, c)
    end
    return rows
end

---was ein Betrieb annimmt, "Weizen, Gerste"
function tollGoods(t)
    local names, seen = {}, {}
    for _, product in ipairs(t.products) do
        if not seen[product.input] then
            seen[product.input] = true
            table.insert(names, fillTitle(product.input))
        end
    end
    return table.concat(names, ", ")
end

function tollRows(c, farmId)
    local rows, t = {}, c.toll
    local owner = c.state == "offer" and farmId or c.farmId
    local fee = AK.toll.getFee(owner, t.stationId)
    local product = t.products[1]
    if c.state == "offer" then
        add(rows, "text", T("akb_toll_offer", t.name), nil, nil, "white")
        add(rows, "row", T("akb_toll_quota"), T("akb_toll_quotaValue", number(AK.toll.getFree(t.stationId)),
            number(AK.toll.getQuota(t.stationId))))
        add(rows, "row", T("akb_toll_fee"), T("akb_toll_percent", fee))
        add(rows, "head", T("akb_toll_head"), nil, T("akb_head_pay"))
        for _, p in ipairs(t.products) do
            add(rows, "step", T("akb_toll_product", fillTitle(p.input), fillTitle(p.output)),
                T("akb_toll_direct", AK.formatMoney(AK.toll.getDirect(p, 10000))), AK.formatMoney(AK.toll.getValue(p, 10000, fee)))
        end
        add(rows, "text", T("akb_toll_hint"))
        local upgrade, total = AK.cfg("tollUpgradeLiters"), AK.book.tollTotal[t.stationId] or 0
        if upgrade > total then
            add(rows, "text", T("akb_toll_upgrade", number(upgrade - total)))
        end
        return rows
    end
    if c.state == "active" then
        add(rows, "text", T("akb_toll_what", fillTitle(product.input), t.name, fillTitle(product.output), fee), nil, nil, "white")
        add(rows, "row", T("akb_delivery_progress"), T("akb_delivery_progressValue", number(t.delivered), number(t.liters)))
        add(rows, "row", T("akb_row_until"), T("akb_monthEnd", monthName(t.dueMonth)))
        local liters = t.closing and t.delivered or t.liters
        add(rows, "total", T("akb_toll_expected"), nil, AK.formatMoney(AK.toll.getValue(product, liters, fee)), "good")
        add(rows, "amount", T("akb_toll_instead"), nil, AK.formatMoney(AK.toll.getDirect(product, liters)))
    else
        add(rows, "row", T("akb_row_goods"), T("akb_toll_product", fillTitle(product.input), fillTitle(product.output)))
        if c.closeReason ~= "" then
            add(rows, "row", T("akb_row_reason"), AK.argText("@" .. c.closeReason))
        end
    end
    if t.done > 0 then
        add(rows, "row", T("akb_toll_done"), T("akb_shared_liters", number(t.done)))
        add(rows, "amount", T("akb_total_paid"), nil, AK.formatMoney(t.paid))
    end
    if c.acceptedBy ~= "" then
        add(rows, "row", T("akb_row_acceptedBy"), c.acceptedBy)
    end
    return rows
end

local function fieldRows(c, farmId, sums)
    local rows = {}
    local _, last = contractSpan(c)
    addNoteRows(rows, c, farmId)
    add(rows, "row", T("akb_row_customer"), AK.customerName(c))
    addFieldRows(rows, c)
    if c.state == "offer" then
        local class = AK.getFactorClass(c.payFactor)
        if class == "good" or class == "top" then
            add(rows, "row", T("akb_row_rating"), T("akb_rating_" .. class), nil, "good")
        end
    else
        add(rows, "row", T(#(c.steps or {}) > 1 and "akb_row_untilAll" or "akb_row_until"), T("akb_monthEnd", monthName(last)))
    end
    addStepRows(rows, c, farmId)
    addTotalRows(rows, c, farmId, sums)
    add(rows, "gap")
    addHints(rows, c, farmId)
    addGearRows(rows, c, farmId)
    addOptionalRows(rows, c, farmId)
    addPartyRows(rows, c)
    if c.acceptedBy ~= "" then
        add(rows, "gap")
        add(rows, "row", T("akb_row_acceptedBy"), c.acceptedBy)
    end
    return rows
end

---------------------------------------------------------------------------------------------------
-- Knoepfe
---------------------------------------------------------------------------------------------------

-- Diese Aktionen teilen sich zwei Tasten: es gibt immer nur ein Paar, das erste moegliche von oben
local PAIRS = {{"settle"}, {"start", "startLease"}, {"take", "takeLease"}, {"join"}, {"accept", "acceptLease"}, {"process"}}
local LEASE = {startLease = true, takeLease = true, acceptLease = true}

---erstes Paar mit einem Knopf, der geht (onlyEnabled) oder den es ueberhaupt gibt
local function pickPair(byId, onlyEnabled)
    for _, pair in ipairs(PAIRS) do
        for _, id in ipairs(pair) do
            if byId[id] ~= nil and (#byId[id].options > 0 or not onlyEnabled) then
                return pair
            end
        end
    end
    return nil
end

---gilt fuer den Spieler an diesem PC; der Server prueft dasselbe noch einmal
local function playerOff(farmId)
    if farmId == FarmManager.SPECTATOR_FARM_ID then
        return "akb_off_noFarm"
    elseif not g_currentMission:getHasPlayerPermission("manageContracts") then
        return "akb_off_permission"
    end
    return nil
end

local function leaseConfirm(st)
    if not AK.cfg("leaseConfirm") then
        return nil
    end
    return T("akb_confirm_lease", AK.argText(AK.getGearArg(st)), AK.formatMoney(st.leaseCost))
end

---Was das Spiel jetzt fuer geerntete, noch nicht abgelieferte Ware abzieht; 0 = nichts oder nicht bekannt
local function getGoodsCost(st)
    local mission = st.mission
    if mission == nil or mission.getStealingCosts == nil then
        return 0
    end
    local ok, cost = pcall(mission.getStealingCosts, mission)
    return ok and tonumber(cost) or 0
end

local function cancelConfirm(c, farmId, sums)
    local parts = {}
    local paid, held, lease, hasGoods, goods = 0, 0, 0, false, 0
    for _, st in ipairs(ownSteps(c, farmId)) do
        if st.state == "paid" then
            paid = paid + st.pay
            held = held + (AK.isHeld(c, st) and st.pay or 0)
        elseif st.useLease and (st.state == "running" or st.state == "finished") then
            lease = lease + st.leaseCost
        end
        if st.state == "running" and BRINGS_GOODS[st.type] then
            hasGoods, goods = true, goods + getGoodsCost(st)
        end
    end
    if c.shared then
        table.insert(parts, T(c.delivery ~= nil and "akb_confirm_cancelSharedDelivery" or "akb_confirm_cancelShared"))
    elseif c.lot ~= nil then
        return T("akb_confirm_cancelLot")
    elseif c.toll ~= nil then
        return T("akb_confirm_cancelToll", number(c.toll.delivered))
    elseif c.delivery ~= nil then
        table.insert(parts, T("akb_confirm_cancelDelivery", AK.formatMoney(c.delivery.premium)))
    elseif c.vehicle ~= nil then
        table.insert(parts, T("akb_confirm_cancelVehicle", c.vehicle.name, AK.formatMoney(held)))
    else
        -- die Schlusszahlung (sums.final) kommt auch beim Kuendigen, sie ist kein Verlust
        local lost = sums.bonus - (sums.final or 0)
        table.insert(parts, lost > 0 and T("akb_confirm_cancel", AK.formatMoney(paid), AK.formatMoney(lost))
            or T("ak_hm_confirm_cancelPaid", AK.formatMoney(paid)))
    end
    if lease > 0 then
        table.insert(parts, T("akb_confirm_cancelLease", AK.formatMoney(lease)))
    end
    if goods >= 1 then
        table.insert(parts, T("akb_confirm_cancelGoodsCost", AK.formatMoney(math.floor(goods + 0.5))))
    elseif hasGoods then
        table.insert(parts, T("akb_confirm_cancelGoods"))
    elseif #c.steps > 0 then
        table.insert(parts, T("akb_confirm_cancelNoPenalty"))
    end
    if AK.cfg("bookCustomers") then
        table.insert(parts, T("akb_confirm_cancelRep", AK.customerName(c)))
    end
    return table.concat(parts, "\n")
end

---"Verarbeiten lassen": erst das Produkt waehlen, dann die Menge
local function tollOptions(c, farmId)
    local t, list = c.toll, {}
    local fee, amounts = AK.toll.getFee(farmId, t.stationId), AK.toll.getAmounts(t.stationId)
    for p, product in ipairs(t.products) do
        local choice = {text = T("akb_toll_product", fillTitle(product.input), fillTitle(product.output)), options = {}}
        for _, amount in ipairs(amounts) do
            table.insert(choice.options, {arg = AK.toll.arg(p, amount.index), text = T("akb_toll_amount", number(amount.liters),
                AK.formatMoney(AK.toll.getValue(product, amount.liters, fee)),
                AK.formatMoney(AK.toll.getDirect(product, amount.liters)))})
        end
        table.insert(list, choice)
    end
    return list
end

---Knoepfe eines Vertrags aus AK.getActions. Gleiche Aktion fuer mehrere Felder = ein Knopf mit Auswahl.
local function contractActions(c, farmId, sums)
    local byId, off = {}, playerOff(farmId)
    for _, a in ipairs(AK.getActions(c, farmId)) do
        local button = byId[a.id]
        if button == nil then
            local key = c.lot ~= nil and a.id == "cancel" and "akb_btn_lotReturn" or "akb_btn_" .. a.id
            button = {id = a.id, text = T(key), options = {}}
            byId[a.id] = button
        end
        if off ~= nil then
            button.off, button.offKey = T(off), off
        elseif a.off ~= nil then
            local args = {}
            for i, v in ipairs(a.offArgs or {}) do
                args[i] = AK.argText(v)
            end
            if button.off == nil then
                button.off, button.offKey = T(a.off, unpack(args)), a.off
            end
        elseif a.id == "process" then
            if #button.options == 0 then
                button.options = tollOptions(c, farmId)
            end
        else
            local st = c.steps[a.arg or 0]
            local option = {arg = a.arg or 0}
            if st ~= nil then
                option.text = T("akb_choice_field", st.fieldId, stepTitle(st), AK.formatMoney(st.pay))
            end
            if a.id == "cancel" then
                option.confirm = cancelConfirm(c, farmId, sums)
            elseif LEASE[a.id] then
                option.confirm = leaseConfirm(st or c.steps[1])
            end
            table.insert(button.options, option)
        end
    end
    local list = {}
    local function put(id)
        local button = byId[id]
        if button ~= nil then
            if #button.options > 0 then
                button.off, button.offKey = nil, nil    -- ein Feld ist grau, ein anderes geht
            end
            table.insert(list, button)
        end
    end
    for _, id in ipairs(pickPair(byId, true) or pickPair(byId, false) or {}) do
        put(id)
    end
    put("cancel")
    return list
end

---------------------------------------------------------------------------------------------------
-- Eintraege
---------------------------------------------------------------------------------------------------

---Abladestellen der laufenden Arbeiten dieses Hofs, jede einmal
local function dropOffs(c, farmId)
    local list, seen = {}, {}
    for _, st in ipairs(ownSteps(c, farmId)) do
        local place = dropOffOf(st)
        if place ~= nil and not seen[place.name] then
            seen[place.name] = true
            table.insert(list, place)
        end
    end
    return list
end

local function deliveryPlace(c)
    local d = c.delivery
    return {name = AK.customerName(c), stationId = d.stationId, x = d.x, z = d.z}
end

-- Felder, an denen noch etwas zu tun ist
local function openFields(c, farmId)
    local list, seen = {}, {}
    for _, st in ipairs(c.steps) do
        local mine = c.state == "offer" or isOwn(c, st, farmId) or isFree(c, st)
        if mine and not OVER[st.state] and not seen[st.fieldId] then
            seen[st.fieldId] = true
            table.insert(list, st.fieldId)
        end
    end
    return list
end

local function baseEntry(c)
    local title, short = contractTitle(c)
    return {
        key = "c" .. c.id,
        title = title,
        listTitle = AKBookView.firstFit("title", title, short),
        customer = AKBookView.firstFit("customer", AK.customerName(c)),
        image = contractImage(c),
        actions = {}
    }
end

---Betrag, der in der Liste steht: Praemie, Wert des Fahrzeugs oder Gesamtsumme
local function valueOf(c, sums)
    if c.delivery ~= nil then
        return c.delivery.premium
    elseif c.lot ~= nil or c.toll ~= nil then
        return sums.total
    end
    return c.vehicle ~= nil and c.vehicle.price or sums.total
end

---Geld zusaetzlich zum normalen Verkaufspreis: in der Liste mit Pluszeichen, damit man es vom Gesamtbetrag unterscheidet
local function extraMoney(amount)
    return amount > 0 and T("akb_sum_extra", AK.formatMoney(amount)) or AK.formatMoney(amount)
end

---Eintrag eines Angebots oder laufenden Vertrags, ohne Dauer und Stand
local function openEntry(c, farmId)
    local e, sums = baseEntry(c), sumsOf(c, farmId)
    e.actions = contractActions(c, farmId, sums)
    e.sum = c.delivery ~= nil and extraMoney(valueOf(c, sums)) or AK.formatMoney(valueOf(c, sums))
    if c.delivery ~= nil then
        e.rows = deliveryRows(c)
        e.marks = {fields = {}, places = {deliveryPlace(c)}}
    elseif c.lot ~= nil then
        e.rows = lotRows(c, farmId)
        e.marks = {fields = {}, places = {}}
        e.customer = AKBookView.firstFit("customer", T("akb_lot_short", pricePer1000(c.lot.price)))
    elseif c.toll ~= nil then
        e.rows = tollRows(c, farmId)
        e.marks = {fields = {}, places = {{name = c.toll.name, stationId = c.toll.stationId, x = c.toll.x, z = c.toll.z}}}
        if c.state == "offer" then
            e.sum = ""
        end
    else
        e.rows = fieldRows(c, farmId, sums)
        e.marks = {fields = openFields(c, farmId), places = dropOffs(c, farmId)}
    end
    return e
end

---Vier Zeilen wie auf den Foerderkarten, ganz oben im Blatt jedes Angebots
local function addCard(rows, get, todo, due, atEnd)
    local card = {{"akb_card_get", get}, {"akb_card_do", todo}, {"akb_card_until", due}, {"akb_card_end", atEnd}}
    for i, line in ipairs(card) do
        table.insert(rows, i, {kind = "row", c1 = T(line[1]), c2 = line[2]})
    end
    table.insert(rows, #card + 1, {kind = "gap"})
end

---Ware (wie beim Verkauf) und Extra, nie eine Summe
local function wareAndExtra(value, extra)
    return T("akb_money_ware", AK.formatMoney(value), AK.formatMoney(extra))
end

local function wareValue(d)
    return math.floor(d.liters * d.price + 0.5)
end

local function offerCard(e, c, farmId)
    if c.delivery ~= nil then
        local d = c.delivery
        e.extra = d.premium
        addCard(e.rows, wareAndExtra(wareValue(d), d.premium),
            T("akb_card_doDelivery", number(d.liters), fillTitle(d.fillType), AK.customerName(c)),
            T("akb_monthEnd", monthName(d.dueMonth)), T("akb_card_endDelivery"))
    elseif c.lot ~= nil then
        addCard(e.rows, T("akb_card_getLot", pricePer1000(c.lot.price)),
            T("akb_card_doLot", fillTitle(c.lot.fillType), monthName(c.lot.dueMonth)),
            T("akb_monthEnd", monthName(c.lot.dueMonth)), T("akb_card_endLot"))
    elseif c.toll ~= nil then
        addCard(e.rows, T("akb_card_getToll"), T("akb_card_doToll", tollGoods(c.toll)),
            T("akb_monthEnd", monthName(AK.cal.monthNo() + 1)), T("akb_card_endToll"))
    else
        local sums = sumsOf(c, farmId)
        local get = AK.formatMoney(sums.total)
        if c.vehicle ~= nil then
            get = T("akb_card_getChoice", AK.formatMoney(sums.total), c.vehicle.name)
        elseif sums.bonus > 0 then
            get = T("akb_card_getBonus", get, AK.formatMoney(sums.bonus))
        end
        local work, seen = {}, {}
        for _, st in ipairs(c.steps) do
            local name = not st.optional and stepTitle(st) or nil
            if name ~= nil and not seen[name] then
                seen[name] = true
                table.insert(work, name)
            end
        end
        local fields = contractFields(c)
        local _, last = contractSpan(c)
        addCard(e.rows, get, T(#fields > 1 and "akb_card_doFields" or "akb_card_doField", table.concat(work, ", "),
            table.concat(fields, ", ")), T("akb_monthEnd", monthName(last)),
            T(c.vehicle ~= nil and "akb_card_endVehicle" or sums.bonus > 0 and "akb_card_endBonus" or "akb_card_endPay"))
    end
end

---Eine Lieferung in der Liste: Ware und Extra in einer eigenen Zeile (Zellenart "money")
local function moneyEntry(e, value, extra, title, short)
    e.extra, e.moneyLine = extra, wareAndExtra(value, extra)
    e.listTitle = AKBookView.firstFit("title", title, short)
    e.short = short
end

local function plainOfferEntry(c, farmId)
    local e = openEntry(c, farmId)
    offerCard(e, c, farmId)
    if c.delivery ~= nil then
        local goods, name = fillTitle(c.delivery.fillType), AK.customerName(c)
        moneyEntry(e, wareValue(c.delivery), c.delivery.premium, T("akb_list_delivery", goods, name), goods)
    end
    if c.toll ~= nil then
        local free = number(AK.toll.getFree(c.toll.stationId))
        e.customer = AKBookView.firstFit("customer", tollGoods(c.toll))
        e.duration = T("akb_toll_free", free)
        e.status = T("akb_status_toll", free)
        return e
    end
    if c.delivery ~= nil then
        e.duration = T("akb_until", monthName(c.delivery.dueMonth))
    elseif c.lot ~= nil then
        e.duration = T("akb_until", monthName(c.lot.dueMonth))
        e.status = T("akb_status_lot", monthName(c.lot.sowTo))
        e.statusColor = c.offerUntil <= AK.cal.monthNo() and "warn" or nil
        return e
    else
        e.duration = durationText((contractSpan(c)))
    end
    if c.state == "offer" then
        e.status = T("akb_status_offer", monthName(c.offerUntil))
        e.statusColor = c.offerUntil <= AK.cal.monthNo() and "warn" or nil
    else
        e.status, e.statusColor = T("akb_status_sharedOpen"), "good"
    end
    return e
end

local REP_OFF = {akb_off_rep = true, akb_off_rep1 = true}

---Geht kein Knopf, steht der Grund oben in der Statuszeile und in der Liste statt der Dauer ein kurzes Wort.
---Passt der Satz nicht in die eine Zeile, stellt AKBookView.displayRows ihn an den Anfang der Seite.
local function offerEntry(c, farmId)
    local e = plainOfferEntry(c, farmId)
    e.reasonsOnTop = true
    local first = e.actions[1]
    for _, a in ipairs(e.actions) do
        if a.off == nil then
            return e
        end
    end
    if first == nil then
        return e
    end
    e.blocked = true
    e.duration, e.durationColor = T(REP_OFF[first.offKey] and "akb_short_known" or "akb_short_blocked"), "warn"
    if AKBookView.fits(first.off, "status") then
        e.status, e.statusReason = first.off, first.off
    else
        e.status = T("akb_status_blocked")
    end
    e.statusColor = "warn"
    return e
end

---wichtigster Schritt eines laufenden Vertrags in dieser Reihenfolge
local URGENT = {finished = 1, ready = 2, running = 3, queued = 4, pending = 5}

local function currentStep(c, farmId)
    local best = nil
    for _, st in ipairs(ownSteps(c, farmId)) do
        local rank = URGENT[st.state]
        -- ein freiwilliger Schritt, der vielleicht nie kommt, ist nicht das Naechste
        if rank ~= nil and not (st.optional and st.state == "pending") then
            if best == nil or rank < URGENT[best.state] or (rank == URGENT[best.state] and dueOf(st) < dueOf(best)) then
                best = st
            end
        end
    end
    return best
end

local function hasFreeField(c)
    for _, st in ipairs(c.steps) do
        if isFree(c, st) then
            return true
        end
    end
    return false
end

---laufender Vertrag: Eintrag, ob es etwas zu tun gibt, Monat der naechsten Frist
local function activeEntry(c, farmId)
    local e = openEntry(c, farmId)
    if c.toll ~= nil then
        local t = c.toll
        local open = math.max(0, t.liters - t.delivered)
        e.duration = T("akb_until", monthName(t.dueMonth))
        if t.closing or open < 1 then
            e.status, e.statusColor = T("akb_status_tollWait"), "good"
            return e, false, t.dueMonth
        end
        e.status = T("akb_status_tollOpen", number(open))
        return e, true, t.dueMonth
    end
    if c.lot ~= nil then
        local lot = c.lot
        e.status = T("akb_status_lotActive", number(math.max(0, lot.liters - lot.delivered)), monthName(lot.dueMonth))
        e.duration = T("akb_until", monthName(lot.dueMonth))
        if lot.dueMonth <= AK.cal.monthNo() then
            e.statusColor, e.durationColor = "warn", "warn"
        end
        return e, lot.delivered > 0 or lot.sowFrom <= AK.cal.monthNo(), lot.dueMonth
    end
    if c.delivery ~= nil then
        local d = c.delivery
        e.status = T("akb_status_delivery", number(math.max(0, d.liters - d.delivered)), monthName(d.dueMonth))
        e.duration = T("akb_until", monthName(d.dueMonth))
        if d.dueMonth <= AK.cal.monthNo() then
            e.statusColor, e.durationColor = "warn", "warn"
        end
        return e, true, d.dueMonth
    end
    local st = currentStep(c, farmId)
    if st == nil then
        local free = hasFreeField(c)
        e.status = T(free and "akb_status_free" or "akb_status_others")
        e.duration = ""
        return e, free, math.huge
    end
    local title, month = stepTitle(st), monthName(dueOf(st))
    e.duration = T("akb_until", month)
    if st.state == "finished" then
        e.status, e.statusColor = T("akb_status_finished", title), "good"
        e.duration, e.durationColor = T("akb_short_settle"), "good"
    elseif st.state == "queued" then
        e.status = T("akb_status_queued", title)
    elseif st.state == "pending" then
        e.status = T("akb_status_next", title)
        e.duration = T("akb_short_wait")
        if st.readyMonth > AK.cal.monthNo() then
            e.status = T("akb_status_waiting", title, monthName(st.readyMonth))
            e.duration = T("akb_state_pendingMonth", monthName(st.readyMonth))
        end
        return e, false, dueOf(st)
    else
        e.status = T("akb_status_" .. st.state, title, month)
        if dueOf(st) <= AK.cal.monthNo() then
            e.statusColor, e.durationColor = "warn", "warn"
        end
    end
    return e, true, dueOf(st)
end

---Was ein geschlossener Vertrag diesem Hof gebracht hat: {bonus, lease = Miete, taken und refund = was das Spiel sonst noch abzog
---oder erstattete, got = alles zusammen auf dem Konto, asVehicle, choiceOpen}. Miete kostet auch verpasste und abgebrochene Arbeit.
---Kam das Fahrzeug oder ist die Wahl noch offen, bleiben Lohn und Bonus einbehalten. held = einbehaltener Lohn; der Mitspieler
---bekommt c.heldMoney nicht geschickt und rechnet ihn aus den Schritten.
local function earnings(c, farmId)
    local got, lease, taken, refund, bonus, pay = 0, 0, 0, 0, c.bonus, 0
    local choice = c.vehicle ~= nil and c.state == "done" and c.vehicle.choice or nil
    local asVehicle, choiceOpen = choice == AK.CHOICE_VEHICLE, choice == AK.CHOICE_OPEN
    local held = asVehicle or choiceOpen
    for _, st in ipairs(ownSteps(c, farmId)) do
        if OVER[st.state] then
            got = got + AK.getBooked(c, st) + (st.state == "paid" and AK.isHeld(c, st) and not held and st.pay or 0)
            pay = pay + (held and st.state == "paid" and AK.isHeld(c, st) and st.pay or 0)
            lease = lease + (st.useLease and st.leaseCost or 0)
            taken = taken + math.max(0, -st.extra)
            refund = refund + math.max(0, st.extra)
        end
    end
    if c.shared then
        bonus = 0
        for _, p in ipairs(c.parties) do
            if p.farmId == farmId then
                bonus = p.share
            end
        end
    end
    return {bonus = bonus, lease = lease, taken = taken, refund = refund, asVehicle = asVehicle, choiceOpen = choiceOpen,
        held = math.max(c.heldMoney or 0, pay), got = got + (held and 0 or bonus)}
end

local function doneEntry(c, farmId)
    local e, rows = baseEntry(c), {}
    if c.lot ~= nil then
        e.sum = AK.formatMoney(c.lot.topUp)
        local state = c.state == "cancelled" and "returned" or c.state
        e.duration, e.durationColor = T("akb_short_" .. state), CLOSED_COLOR[c.state]
        e.status, e.statusColor = T("akb_status_" .. state, monthName(c.closedMonth)), CLOSED_COLOR[c.state]
        e.rows = lotRows(c, farmId)
        return e
    end
    if c.toll ~= nil then
        e.sum = AK.formatMoney(c.toll.paid)
        e.duration, e.durationColor = T("akb_short_" .. c.state), CLOSED_COLOR[c.state]
        e.status, e.statusColor = T("akb_status_" .. c.state, monthName(c.closedMonth)), CLOSED_COLOR[c.state]
        e.rows = tollRows(c, farmId)
        return e
    end
    local sums = earnings(c, farmId)
    local open = sums.choiceOpen and sums.held + c.bonus or 0     -- Lohn, ueber den noch zu waehlen ist
    local shown = sums.asVehicle and c.vehicle.price or sums.got + open
    e.sum = c.delivery ~= nil and extraMoney(shown) or AK.formatMoney(shown)
    e.sumColor = not sums.asVehicle and sums.got < 0 and "bad" or nil
    e.duration, e.durationColor = T("akb_short_" .. c.state), CLOSED_COLOR[c.state]
    e.status, e.statusColor = T("akb_status_" .. c.state, monthName(c.closedMonth)), CLOSED_COLOR[c.state]
    add(rows, "row", T("akb_row_customer"), AK.customerName(c))
    if c.closeReason ~= "" then
        add(rows, "row", T("akb_row_reason"), AK.argText("@" .. c.closeReason))
    end
    if c.delivery ~= nil then
        add(rows, "row", T("akb_row_goods"), fillTitle(c.delivery.fillType))
        add(rows, "row", T("akb_delivery_progress"),
            T("akb_delivery_progressValue", number(c.delivery.delivered), number(c.delivery.liters)))
    else
        addFieldRows(rows, c)
    end
    if c.acceptedBy ~= "" then
        add(rows, "row", T("akb_row_acceptedBy"), c.acceptedBy)
    end
    if #c.steps > 0 then
        addStepRows(rows, c, farmId)
        for _, st in ipairs(ownSteps(c, farmId)) do
            if st.optional and st.state == "paid" then
                add(rows, "step", stepTitle(st), stepState(c, st, farmId), AK.formatMoney(st.pay), "good")
            end
        end
    else
        add(rows, "gap")
    end
    if sums.asVehicle then
        add(rows, "total", T("akb_total_vehicle"), nil, AK.formatMoney(c.vehicle.price), "good")
        add(rows, "text", T("akb_vehicle_got", c.vehicle.name, AK.formatMoney(c.vehicle.price)), nil, nil, "white")
    elseif sums.choiceOpen then
        add(rows, "total", T("akb_reward_row_total"), nil, AK.formatMoney(open), "warn")
        add(rows, "text", T("akb_reward_row_open", c.vehicle.name), nil, nil, "warn")
    elseif sums.bonus > 0 then
        local label = c.delivery ~= nil and "akb_delivery_got" or "akb_bonus_got"
        add(rows, "amount", T(c.shared and "akb_shared_got" or label), nil, AK.formatMoney(sums.bonus))
    end
    if sums.lease > 0 then
        add(rows, "amount", T("akb_lease_paid"), nil, AK.formatMoney(-sums.lease))
    end
    if sums.taken > 0 then
        add(rows, "amount", T("akb_goods_missing"), nil, AK.formatMoney(-sums.taken))
    end
    if sums.refund > 0 then
        add(rows, "amount", T("akb_goods_refund"), nil, AK.formatMoney(sums.refund))
    end
    if not sums.asVehicle and not sums.choiceOpen then
        add(rows, "total", T("akb_total_got"), nil, AK.formatMoney(sums.got), sums.got < 0 and "bad" or "good")
    elseif sums.got ~= 0 then
        add(rows, "amount", T("akb_vehicle_account"), nil, AK.formatMoney(sums.got))
    end
    addPartyRows(rows, c)
    e.rows = rows
    return e
end

---------------------------------------------------------------------------------------------------
-- Reiter
---------------------------------------------------------------------------------------------------

---Gruppen mit ihren Eintraegen zu einer flachen Liste, leere Gruppen fallen weg
local function flatten(order, groups, titles)
    local list = {}
    for _, name in ipairs(order) do
        if groups[name] ~= nil then
            table.insert(list, {header = true, key = "h_" .. name, title = titles ~= nil and titles[name] or T("akb_group_" .. name)})
            for _, e in ipairs(groups[name]) do
                table.insert(list, e)
            end
        end
    end
    return list
end

local function addTo(groups, name, entry)
    groups[name] = groups[name] or {}
    table.insert(groups[name], entry)
end

local function sortedContracts()
    local list = {}
    for _, c in pairs(AK.book.contracts) do
        table.insert(list, c)
    end
    table.sort(list, function(a, b) return a.id < b.id end)
    return list
end

---Vertrag steht fuer diesen Hof unter Angebote
local function isOfferFor(c, farmId)
    if c.shared and not AK.cfg("bookShared") or c.delivery ~= nil and not AK.cfg("bookDelivery") then
        return false
    end
    -- eine Anbauzusage (mit Guete) hat ihren eigenen Schalter, ein Los den der Lose
    if c.lot ~= nil then
        if (c.quality or 0) > 0 then
            if AK.cfg("bookGrowing") == false then
                return false
            end
        elseif not AK.cfg("bookLots") then
            return false
        end
    end
    if c.state == "offer" then
        return c.forFarmId == 0 or c.forFarmId == farmId
    end
    return c.shared and c.state == "active" and not AK.isTakingPart(c, farmId) and (c.delivery ~= nil or hasFreeField(c))
end

local function offerGroup(c)
    if c.shared then
        return "shared"
    elseif c.toll ~= nil then
        return "toll"
    elseif c.kind == "multi" or c.kind == "delivery" then
        return c.kind
    elseif c.kind == "evening" or c.kind ~= "season" and contractSpan(c) <= 0 then
        return "evening"
    end
    return "long"
end

---Fabriken der Karte ohne laufenden Vertrag dieses Hofs stehen hinter einer Sammelzeile. Ob der Hof die Ware hat, laesst sich am
---Spieler-PC nicht sicher sagen (Ballen, Haufen, Paletten), darum zaehlt nur der Vertrag.
---AK.tollShowAll: nur fuer diese Sitzung an diesem PC, wird nicht gespeichert
AK.tollShowAll = false

local function runningStations(farmId)
    local set = {}
    for _, c in pairs(AK.book.contracts) do
        if c.toll ~= nil and c.state == "active" and c.farmId == farmId then
            set[c.toll.stationId] = true
        end
    end
    return set
end

---folded = Liste der eingeklappten Angebote {contract, entry}
local function tollSummary(folded)
    local title = T("akb_toll_more", #folded)
    local rows = {{kind = "text", c1 = T("akb_toll_moreHint")}, {kind = "head", c1 = T("akb_toll_moreHead")}}
    for _, f in ipairs(folded) do
        table.insert(rows, {kind = "row", c1 = f[1].toll.name, c2 = tollGoods(f[1].toll)})
    end
    return {key = "tollMore", title = title, listTitle = AKBookView.firstFit("title", title, T("akb_toll_moreShort", #folded)),
        sum = "", customer = T("akb_toll_moreWhat"), duration = "", status = T(AK.tollShowAll and "akb_toll_moreOpen" or "akb_toll_moreClosed"),
        rows = rows, actions = {{id = "tollFold", arg = 0, text = T(AK.tollShowAll and "akb_btn_tollHide" or "akb_btn_tollShow")}}}
end

---------------------------------------------------------------------------------------------------
-- "Besonderes": Geschichten, Bestellungen, Gelegenheiten und was die Anbieter (AK.special) melden
---------------------------------------------------------------------------------------------------

---Lieferungen mit weniger Extra stehen eingeklappt ganz unten ("Wenn ihr sowieso hinfahrt"), erzeugt werden sie weiter
local SMALL_EXTRA = 1000
---AK.smallShowAll: nur fuer diese Sitzung an diesem PC
AK.smallShowAll = false

local function isSmall(e)
    return e.moneyLine ~= nil and e.extra < SMALL_EXTRA
end

---Sammelzeile der kleinen Lieferungen
local function smallSummary(small)
    local names, seen = {}, {}
    for _, e in ipairs(small) do
        if not seen[e.short] then
            seen[e.short] = true
            table.insert(names, e.short)
        end
    end
    local all = table.concat(names, ", ")
    local label = T(AK.smallShowAll and "akb_btn_smallHide" or "akb_btn_smallShow")
    return {key = "smallMore", title = T("akb_group_small", #small), sum = "", customer = "", duration = "",
        listTitle = AKBookView.firstFit("title", all, T("akb_small_short", #small)),
        status = T(AK.smallShowAll and "akb_toll_moreOpen" or "akb_toll_moreClosed"),
        rows = {{kind = "text", c1 = T("akb_small_hint")}, {kind = "text", c1 = all}},
        actions = {{id = "smallFold", arg = 0, text = label}}, marks = {fields = {}, places = {}}}
end

AK.SPECIAL_MAX = 5          -- so viele sind sofort zu sehen (dazu eine grosse Hofbestellung), der Rest steht hinter einer Zeile
---AK.specialShowAll: nur fuer diese Sitzung an diesem PC
AK.specialShowAll = false

-- Reihenfolge: offene Lohn-Wahl und Fund zuerst, dann Gelegenheit, Geschichte, Bestellung, Paket, Hofladen, Vorhaben, alles andere
local RANK = {reward = 0, fund = 0, events = 1, ev = 1, story = 2, order = 3, first = 3, wood = 3, pack = 4, shop = 5, project = 6, proj = 6,
    mark = 6}
local OTHER_RANK, PROVIDER_RANK = 3, 7

---Angebot unter "Besonderes" statt in den gewoehnlichen Gruppen
local function isSpecial(c, farmId)
    if c.state ~= "offer" or c.shared or not (c.forFarmId == 0 or c.forFarmId == farmId) then
        return false
    end
    return (c.group or "") ~= "" or (c.revier or "") ~= "" or (c.occasion or "") ~= "" or c.once == true or c.ownShop == true
end

local function markTitle(revier, title)
    if revier == nil or revier == "" then
        return title
    end
    return T("ak_hm_title", T("ak_hm_mark_" .. revier), title)
end

---der eine Satz des Kunden zu einem Angebot
local function customerText(c, g)
    if g == nil then
        return nil
    end
    if g.kind == "story" then
        return T("ak_hm_text_" .. g.id .. "_" .. g.chapter)
    elseif g.kind == "ev" then
        return T("ak_hm_ev_text_" .. g.id)
    elseif g.kind == "order" then
        return T("ak_hm_text_order_" .. g.chapter)
    elseif g.kind == "shop" then
        return T("ak_hm_text_shop", fillTitle(c.delivery.fillType))
    end
    return T("ak_hm_text_" .. g.kind)
end

---Name der Herde, die zur Ware passt (Stall-Texte nennen sie), sonst nil
local function herdFor(farmId, contracts)
    if AK.special == nil then
        return nil
    end
    local kind = nil
    for _, c in ipairs(contracts) do
        local name = (c.delivery or c.lot or {}).fillType or ""
        kind = kind or ({MILK = "COW", GOATMILK = "GOAT", BUFFALOMILK = "COW", WOOL = "SHEEP", EGG = "CHICKEN", HONEY = "BEE",
            FISH = "FISH", PIGFOOD = "PIG"})[name]
    end
    for _, e in ipairs(kind ~= nil and AK.special.getEntries(farmId) or {}) do
        for _, herd in ipairs(e.provider == "stall" and e.herds or {}) do
            if herd.kind == kind then
                return herd.name
            end
        end
    end
    return nil
end

---Zeilen eines Teils: Was, Wohin, Wie viel, Geld
local function partRows(rows, c)
    local d = c.delivery or c.lot
    local value = math.floor(d.liters * d.price + 0.5)
    local premium = c.delivery ~= nil and d.premium or c.groupBonus or 0
    local station = c.ownShop and T("ak_hm_where_shop") or AK.customerName(c)
    if c.delivery ~= nil and not c.ownShop then
        local s = AK.trade.getStation(d.stationId)
        station = s ~= nil and s.name or AK.customerName(c)
    end
    add(rows, "row", T("ak_hm_row_what"), fillTitle(d.fillType))
    if c.delivery ~= nil then
        add(rows, "row", T("ak_hm_row_where"), station)
    end
    add(rows, "row", T("ak_hm_row_amount"), T("ak_hm_liters", number(d.liters)))
    add(rows, "row", T("ak_hm_row_money"), premium > 0 and T("ak_hm_money", AK.formatMoney(value), AK.formatMoney(premium))
        or AK.formatMoney(value))
    if c.lot ~= nil then
        addQualityRows(rows, c)
    end
    return value + premium, premium
end

---ein Eintrag fuer alle Lieferungen einer Gruppe
local function groupEntry(g, group, contracts, farmId, choice)
    local first = contracts[1]
    local rows, sum, extra, onlyDeliveries = {}, 0, 0, true
    local goods = {}
    local name = AK.customerName(first)
    local text = customerText(first, g)
    if text ~= nil then
        add(rows, "text", text, nil, nil, "white")
    end
    local herd = herdFor(farmId, contracts)
    if herd ~= nil then
        add(rows, "text", T("ak_hm_herd_line", AK.argText(herd)))
    end
    if #contracts > 1 then
        add(rows, "text", T(#contracts == 2 and "ak_hm_needBoth" or "ak_hm_needAll"), nil, nil, "white")
    end
    for i, c in ipairs(contracts) do
        if i > 1 then
            add(rows, "gap")
        end
        local all, premium = partRows(rows, c)
        sum, extra = sum + all, extra + premium
        table.insert(goods, fillTitle((c.delivery or c.lot).fillType))
        onlyDeliveries = onlyDeliveries and c.delivery ~= nil
    end
    add(rows, "total", T("ak_hm_total"), nil, AK.formatMoney(sum), "good")
    local due = first.delivery ~= nil and first.delivery.dueMonth or first.lot.dueMonth
    local n = #contracts
    addCard(rows, extra > 0 and wareAndExtra(sum - extra, extra) or AK.formatMoney(sum),
        T(n > 1 and "akb_card_doParts" or "akb_card_doPart", table.concat(goods, ", "), n),
        T("akb_monthEnd", monthName(due)), T(onlyDeliveries and "akb_card_endDelivery" or "akb_card_endLot"))
    if choice then
        add(rows, "text", T("ak_hm_or"))
    end
    if first.delivery ~= nil then
        add(rows, "text", T("ak_hm_noCost"))
    end
    local places = {}
    for _, c in ipairs(contracts) do
        if c.delivery ~= nil then
            table.insert(places, deliveryPlace(c))
        end
    end
    local off = playerOff(farmId)
    local title = markTitle(first.revier, name)
    local shortName = name
    if n > 1 then
        title, shortName = T("akb_parts", title, n), T("akb_parts", name, n)
    end
    local button = {id = "special", text = T("akb_btn_accept"), options = {{arg = 1, id = "accept", text = T("akb_btn_accept")}}}
    if off ~= nil then
        button.off, button.offKey = T(off), off
    end
    local e = {
        key = "b:" .. group, title = title, listTitle = AKBookView.firstFit("title", title, shortName, name),
        customer = AKBookView.firstFit("customer", name), image = contractImage(first),
        sum = onlyDeliveries and extra > 0 and extraMoney(extra) or AK.formatMoney(sum),      -- Anbauzusage: Gesamtbetrag
        duration = T("akb_until", monthName(due)), status = T("akb_status_offer", monthName(first.offerUntil)),
        statusColor = first.offerUntil <= AK.cal.monthNo() and "warn" or nil, rows = rows, actions = {button}, reasonsOnTop = true,
        marks = {fields = {}, places = places}
    }
    if onlyDeliveries and extra > 0 then
        moneyEntry(e, sum - extra, extra, title, shortName)
        e.listTitle = AKBookView.firstFit("title", title, shortName, name)
        e.short = table.concat(goods, ", ")
    end
    return e
end

---ein einzelnes besonderes Angebot (Feldarbeit, Anbauzusage) mit Marke und Kundensatz
local function singleEntry(c, farmId)
    local e = offerEntry(c, farmId)
    e.title = markTitle(c.revier, e.title)
    local g = AK.hm ~= nil and AK.hm.parseGroup(c.group) or nil
    local text = customerText(c, g)
    if text ~= nil then
        table.insert(e.rows, 1, {kind = "text", c1 = text, color = "white"})
    end
    return e
end

---Zeile einer Anbieter-Karte: Text, oder "\th\t..." (Kopf) und "\ts\t..." (Name, Wert, Stand)
local function providerLine(rows, line)
    if string.sub(line, 1, 1) ~= "\t" then
        add(rows, "text", AK.special.text(line))
        return
    end
    local parts = {}
    for part in string.gmatch(string.sub(line, 2) .. "\t", "([^\t]*)\t") do
        table.insert(parts, part)
    end
    local function part(i)
        return (parts[i] ~= nil and parts[i] ~= "") and AK.special.text(parts[i]) or ""
    end
    if parts[1] == "h" then
        add(rows, "head", part(2), nil, part(3))
    else
        add(rows, "stand", part(2), part(3), part(4))
    end
end

---gibt es fuer diesen Knopf etwas, das nur an diesem PC passiert (eigenes Fenster, Karte)?
function AK.localButton(entryKey, id)
    local name, raw = string.match(tostring(entryKey), "^s:([^:]+):(.+)$")
    local all = g_currentMission ~= nil and g_currentMission.hofBesonderesLokal or nil
    local fn = all ~= nil and name ~= nil and all[name] ~= nil and all[name][id] or nil
    return fn, raw
end

---Eintrag eines Anbieters
local function providerEntry(p)
    local rows = {}
    for _, line in ipairs(p.lines) do
        providerLine(rows, line)
    end
    local actions, options, buttons = {}, {}, {}
    local off = playerOff(g_currentMission:getFarmId())
    local function finish(id, label)
        local a = {id = id, text = label, options = options}
        local needsRight = false
        for _, o in ipairs(options) do
            needsRight = needsRight or AK.localButton(p.key, o.id) == nil
        end
        if off ~= nil and needsRight then
            a.off, a.offKey = T(off), off
        end
        table.insert(actions, a)
        options, buttons = {}, {}
    end
    local function take(b)
        local confirm = b.confirm ~= nil and b.confirm ~= "" and AK.special.text(b.confirm) or nil
        if b.options ~= nil and #b.options > 0 then
            for _, o in ipairs(b.options) do
                table.insert(options, {arg = #options + 1, id = o.id, text = AK.special.text(o.text), confirm = confirm})
            end
        else
            table.insert(options, {arg = #options + 1, id = b.id, text = AK.special.text(b.text), confirm = confirm})
        end
        table.insert(buttons, b)
    end
    local single = math.min(p.tasten or 0, 2)
    for i, b in ipairs(p.buttons) do
        take(b)
        if i <= single then
            finish(i == 1 and "special" or "special2", AK.special.text(b.text))
        end
    end
    if #options > 0 then
        local label = #buttons == 1 and AK.special.text(buttons[1].text) or T("ak_hm_btn_choose")
        finish(({"special", "special2", "special3"})[#actions + 1], label)
    end
    local title = markTitle(p.revier, AK.special.text(p.title))
    local sub = (p.unter ~= nil and p.unter ~= "") and AK.special.text(p.unter) or ""
    return {key = p.key, title = title, listTitle = AKBookView.firstFit("title", title, AK.special.text(p.title)),
        customer = sub ~= "" and AKBookView.firstFit("customer", sub) or "", image = AK.special.image(p.image),
        sum = "", duration = "", status = "", rows = rows, actions = actions, marks = {fields = {}, places = {}}}
end

-- die sofort sichtbaren Plaetze: je einer aus diesen Revieren, in dieser Reihenfolge
local SLOT_REVIERS = {{acker = true}, {stall = true}, {zusammen = true, wald = true}}
---Gesellenstueck, Erste Hofbestellung und Erste Fuhre gibt es nur einmal
local ONCE_KINDS = {first = true, wood = true}

---Platz in der eigenen Revierwahl, kleiner zuerst: "Eure Herden" nach den Auftraegen, Einmaliges vor dem Rest
local function slotRank(item)
    return (item.herds and 2 or 0) + (item.once and 0 or 1)
end

---Eintraege in der Reihenfolge der Liste und wie viele davon sofort zu sehen sind: Fund, je Revier einer, dann der Reihe
---nach. Die grosse Hofbestellung hat ihren eigenen Platz. list ist schon nach Rang sortiert.
local function arrange(list)
    local result, taken, order, used = {}, {}, nil, 0
    for i, item in ipairs(list) do
        if item.isOrder then
            order = order or i
        end
    end
    local function add(i)
        taken[i] = true
        table.insert(result, list[i])
    end
    local function free(i)
        return used < AK.SPECIAL_MAX and not taken[i] and i ~= order
    end
    local function take(i)
        if list[i].isOrder and not taken[order] then       -- eine zweite Bestellung steht nie vor der ersten
            add(order)
        end
        add(i)
        used = used + 1
    end
    -- die Karten des gemeinsamen Vorhabens stehen zuerst und zusammen (z. B. alle drei Maschinen)
    for i, item in ipairs(list) do
        if item.zuerst then
            take(i)
        end
    end
    -- eine offene Lohn-Wahl ist immer zu sehen, auch wenn die Plaetze voll sind
    for i, item in ipairs(list) do
        if item.always and not taken[i] then
            take(i)
        end
    end
    for i, item in ipairs(list) do
        if item.rank == RANK.fund and free(i) then
            take(i)
        end
    end
    for _, reviers in ipairs(SLOT_REVIERS) do
        local best = nil
        for i, item in ipairs(list) do
            if free(i) and reviers[item.revier] and (best == nil or slotRank(item) < slotRank(list[best])) then
                best = i
            end
        end
        if best ~= nil then
            take(best)
        end
    end
    for i in ipairs(list) do
        if free(i) then
            take(i)
        end
    end
    if order ~= nil and not taken[order] then
        add(order)
    end
    local visible = #result
    for i in ipairs(list) do
        if not taken[i] then
            add(i)
        end
    end
    return result, visible
end

---alle Eintraege unter "Besonderes" in ihrer Reihenfolge; kleine Lieferungen landen in small
local function specialEntries(farmId, contracts, small)
    local list, bundles, order = {}, {}, {}
    for _, c in ipairs(contracts) do
        local g = AK.hm ~= nil and AK.hm.parseGroup(c.group) or nil
        if g ~= nil and (c.delivery ~= nil or c.lot ~= nil) then
            if bundles[c.group] == nil then
                bundles[c.group] = {g = g, contracts = {}}
                table.insert(order, c.group)
            end
            table.insert(bundles[c.group].contracts, c)
        else
            local entry = singleEntry(c, farmId)
            if isSmall(entry) then
                table.insert(small, entry)
            else
                table.insert(list, {rank = g ~= nil and RANK[g.kind] or OTHER_RANK, n = c.id, revier = c.revier,
                    once = c.once == true or g ~= nil and ONCE_KINDS[g.kind], entry = entry})
            end
        end
    end
    local orders = 0
    for _, group in ipairs(order) do
        orders = orders + (bundles[group].g.kind == "order" and 1 or 0)
    end
    for _, group in ipairs(order) do
        local b = bundles[group]
        local entry = groupEntry(b.g, group, b.contracts, farmId, orders > 1 and b.g.kind == "order")
        if isSmall(entry) then
            table.insert(small, entry)
        else
            table.insert(list, {rank = RANK[b.g.kind] or OTHER_RANK, n = b.contracts[1].id, isOrder = b.g.kind == "order",
                revier = b.contracts[1].revier, once = ONCE_KINDS[b.g.kind], entry = entry})
        end
    end
    for i, p in ipairs(AK.special ~= nil and AK.special.getEntries(farmId) or {}) do
        table.insert(list, {rank = RANK[p.provider] or p.rang or PROVIDER_RANK, n = i, revier = p.revier, herds = p.provider == "stall",
            always = p.provider == "reward", zuerst = p.provider == "jahr" and p.raw ~= "maschinen",
            entry = providerEntry(p)})
    end
    table.sort(list, function(a, b)
        if a.rank ~= b.rank then
            return a.rank < b.rank
        end
        return a.n < b.n
    end)
    local arranged, visible = arrange(list)
    local entries, rest = {}, #arranged - visible
    for i, item in ipairs(arranged) do
        if i <= visible or AK.specialShowAll then
            table.insert(entries, item.entry)
        end
    end
    if rest > 0 then
        local title = AK.specialShowAll and T("ak_hm_btn_less") or T("ak_hm_more", rest)
        local label = T(AK.specialShowAll and "ak_hm_btn_less" or "ak_hm_btn_more")
        table.insert(entries, {key = "s:ui:fold", title = title, listTitle = title, sum = "", customer = "", duration = "",
            status = "", rows = {{kind = "text", c1 = T("ak_hm_moreHint")}},
            actions = {{id = "special", text = label, options = {{arg = 1, id = "fold", text = label}}}}, marks = {fields = {}, places = {}}})
    end
    return entries
end

local tabs = {}

function tabs.offers(farmId)
    local groups, specials = {}, {}
    local blocked, folded, small = {}, {}, {}
    local running = runningStations(farmId)
    for _, c in ipairs(sortedContracts()) do
        if isSpecial(c, farmId) and isOfferFor(c, farmId) then
            table.insert(specials, c)
        elseif c.toll ~= nil and isOfferFor(c, farmId) and not running[c.toll.stationId] then
            table.insert(folded, {c, offerEntry(c, farmId)})
        elseif c.lot == nil and isOfferFor(c, farmId) then
            local e = offerEntry(c, farmId)
            if isSmall(e) then
                table.insert(small, e)
            elseif e.blocked then
                table.insert(blocked, {offerGroup(c), e})
            else
                addTo(groups, offerGroup(c), e)
            end
        end
    end
    for _, b in ipairs(blocked) do       -- in ihrer Gruppe hinter den annehmbaren
        addTo(groups, b[1], b[2])
    end
    if #folded > 0 then     -- unter derselben Ueberschrift: erst die sichtbaren Betriebe, dann die Sammelzeile, dann der Rest
        addTo(groups, "toll", tollSummary(folded))
        if AK.tollShowAll then
            table.sort(folded, function(a, b)      -- annehmbare zuerst, wie in den anderen Gruppen
                if (a[2].blocked == true) ~= (b[2].blocked == true) then
                    return b[2].blocked == true
                end
                return a[1].id < b[1].id
            end)
            for _, f in ipairs(folded) do
                addTo(groups, "toll", f[2])
            end
        end
    end
    local special = specialEntries(farmId, specials, small)
    if #special > 0 then
        groups.special = special
    end
    local titles = {}
    if #small > 0 then
        titles.small = T("akb_group_small", #small)
        addTo(groups, "small", smallSummary(small))
        for _, e in ipairs(AK.smallShowAll and small or {}) do
            addTo(groups, "small", e)
        end
    end
    return flatten({"special", "evening", "long", "multi", "delivery", "shared", "toll", "small"}, groups, titles)
end

function tabs.active(farmId)
    local groups, dueMonths = {}, {}
    for _, c in ipairs(sortedContracts()) do
        if c.lot == nil and AK.isTakingPart(c, farmId) then
            local e, todo, due = activeEntry(c, farmId)
            dueMonths[e] = {due, c.id}
            addTo(groups, todo and "todo" or "waiting", e)
        end
    end
    for _, group in pairs(groups) do
        table.sort(group, function(a, b)
            local x, y = dueMonths[a], dueMonths[b]
            if x[1] ~= y[1] then
                return x[1] < y[1]
            end
            return x[2] < y[2]
        end)
    end
    return flatten({"todo", "waiting"}, groups)
end

---Marktbericht und Festpreise: in "Unser Hof" (AKMarket.lua), ohne diese Seite im Auftragsbuch
function tabs.market(farmId)
    local groups = {}
    local report = marketEntry()
    if report ~= nil then
        addTo(groups, "market", report)
    end
    for _, c in ipairs(sortedContracts()) do
        if c.lot ~= nil then
            if AK.isTakingPart(c, farmId) then
                addTo(groups, "fixActive", (activeEntry(c, farmId)))
            -- schon angenommen: oben steht der eigene, das Angebot faellt weg (auch ohne Vertragsrecht)
            elseif isOfferFor(c, farmId) and not AK.lots.has(farmId, c) and not isSpecial(c, farmId) then
                addTo(groups, "fixOffer", offerEntry(c, farmId))
            end
        end
    end
    return flatten({"market", "fixActive", "fixOffer"}, groups)
end

function tabs.done(farmId)
    local list = {}
    for _, c in ipairs(AK.book.history[farmId] or {}) do
        table.insert(list, doneEntry(c, farmId))
    end
    return list
end

---alle Kunden, mit denen der Hof zu tun hat oder haben koennte: Punkte, Angebote, laufende und erledigte Vertraege
local function collectCustomers(farmId)
    local byKey, order = {}, {}
    local function get(key, name)
        -- der eigentliche Name des Kunden, nicht der eines Geschichten-Vertrags an derselben Stelle
        local customer = AK.getCustomer(key)
        name = customer ~= nil and customer.name ~= "" and customer.name or name
        if byKey[key] == nil then
            byKey[key] = {key = key, name = name, offers = {}, active = {}, done = {}}
            table.insert(order, byKey[key])
        elseif byKey[key].name == "" then
            byKey[key].name = name
        end
        return byKey[key]
    end
    for _, c in ipairs(sortedContracts()) do
        if c.lot ~= nil or c.toll ~= nil then
            -- Lose und Fabriken haben keinen Kunden
        elseif AK.isTakingPart(c, farmId) then
            table.insert(get(c.customer, c.customerName).active, c)
        elseif isOfferFor(c, farmId) then
            table.insert(get(c.customer, c.customerName).offers, c)
        end
    end
    for _, c in ipairs(AK.book.history[farmId] or {}) do
        if c.lot == nil and c.toll == nil then
            table.insert(get(c.customer, c.customerName).done, c)
        end
    end
    for key in pairs(AK.book.rep[farmId] or {}) do
        local customer = AK.getCustomer(key)
        get(key, customer ~= nil and customer.name or "")
    end
    for _, k in ipairs(order) do
        k.points = AK.getRep(farmId, k.key)
        k.name = k.name ~= "" and k.name or T("akb_customer_unknown")
    end
    table.sort(order, function(a, b)
        if a.points ~= b.points then
            return a.points > b.points
        elseif a.name ~= b.name then
            return a.name < b.name
        end
        return a.key < b.key
    end)
    return order
end

local function addPerkRows(rows, farmId, k, isStation)
    local perks = {}
    local bonus = AK.getRepBonus(farmId, k.key)
    if isStation then
        -- den Satz einer Verkaufsstelle kennt nur ein Liefervertrag von ihr
        for _, c in ipairs(k.offers) do
            if c.delivery ~= nil and not c.shared and not c.delivery.special and (c.bonusFix or 0) == 0 then
                perks[1] = T("akb_rep_perk_premium", c.delivery.premiumPercent)
            end
        end
    elseif bonus > 0 then
        table.insert(perks, T("akb_rep_perk_bonus", bonus))
    end
    if AK.canTakeTier(farmId, k.key, "large") then
        table.insert(perks, T("akb_rep_perk_large"))
    end
    if AK.getRepExtraMonths(farmId, k.key) > 0 then
        table.insert(perks, T("akb_rep_perk_time"))
    end
    if #perks > 0 then
        add(rows, "head", T("akb_head_perks"))
        for _, perk in ipairs(perks) do
            add(rows, "row", perk)
        end
    end
end

---kurze Zeilen mit den Vertraegen eines Kunden
local function addContractList(rows, headKey, list, value)
    if #list == 0 then
        return
    end
    add(rows, "head", T(headKey))
    for _, c in ipairs(list) do
        local title = contractTitle(c)
        add(rows, "amount", title, nil, AK.formatMoney(value(c)))
    end
end

---Ort eines Kunden: seine Verkaufsstelle, sonst der Ort aus einem Liefervertrag; nil = unbekannt
local function customerPlace(k, customer)
    local s = AK.trade.getStation(customer.stationId)
    if s ~= nil then
        return AK.trade.getPlace(s.station)
    end
    for _, list in ipairs({k.active, k.offers, k.done}) do
        for _, c in ipairs(list) do
            if c.delivery ~= nil then
                return deliveryPlace(c)
            end
        end
    end
    return nil
end

local function customerEntry(k, farmId)
    local customer = AK.getCustomer(k.key)
    local isStation = customer ~= nil and customer.kind == "station"
    local level, toNext = AK.getRepLevel(k.points)
    local levelText, rows = T("akb_rep_level_" .. level), {}
    local nextText = T("akb_rep_max")
    if toNext == 1 then
        nextText = T("akb_rep_next1", T("akb_rep_level_" .. (level + 1)))
    elseif toNext ~= nil then
        nextText = T("akb_rep_next", toNext, T("akb_rep_level_" .. (level + 1)))
    end
    local fulfilled = 0
    for _, c in ipairs(k.done) do
        fulfilled = fulfilled + (c.state == "done" and 1 or 0)
    end
    add(rows, "row", T("akb_row_rep"), levelText, nil, "good")
    add(rows, "row", T("akb_rep_done"), tostring(fulfilled))
    addPerkRows(rows, farmId, k, isStation)
    local function openValue(c)
        return valueOf(c, sumsOf(c, farmId))
    end
    addContractList(rows, "akb_tab_offers", k.offers, openValue)
    addContractList(rows, "akb_tab_active", k.active, openValue)
    addContractList(rows, "akb_tab_done", k.done, function(c)
        local sums = earnings(c, farmId)
        return sums.asVehicle and c.vehicle.price or sums.got + (sums.choiceOpen and sums.held + c.bonus or 0)
    end)
    local place = isStation and customerPlace(k, customer) or nil
    local kind = T(isStation and "akb_customer_station" or "akb_customer_farmer")
    return {
        key = "k" .. k.key,
        title = k.name,
        listTitle = AKBookView.firstFit("title", k.name),
        customer = kind,
        sum = levelText,
        duration = "",
        image = customerImage(k.key),
        status = nextText,
        rows = rows,
        actions = {},
        marks = place ~= nil and {fields = {}, places = {place}} or nil
    }
end

---Reiter "Kunden": die Kunden, darunter die Gruppe "Erledigt". Ohne Kunden-Ruf nur das Erledigte.
function tabs.customers(farmId)
    local list = {}
    for _, k in ipairs(AK.cfg("bookCustomers") and collectCustomers(farmId) or {}) do
        table.insert(list, customerEntry(k, farmId))
    end
    local done = tabs.done(farmId)
    if #done > 0 then
        table.insert(list, {header = true, key = "h_done", title = T("akb_group_done")})
        for _, e in ipairs(done) do
            table.insert(list, e)
        end
    end
    return list
end

---Eintraege eines Reiters ("offers", "active", "customers", "done", "market") fuer diesen Hof
function AK.getBookEntries(tab, farmId)
    return tabs[tab](farmId)
end

---------------------------------------------------------------------------------------------------
-- "Vor dem Schlafen noch offen": was in diesem Monat noch zu tun ist (nur Anzeige, Schnittstelle g_currentMission.hofOffen)
---------------------------------------------------------------------------------------------------

local DUE_STEP = {ready = true, queued = true, running = true, finished = true}
local KIND_NAME = {evening = true, prep = true, season = true, grass = true, multi = true}

local function stepLine(c, st, farmId)
    local name = AK.customerName(c)
    if KIND_NAME[c.kind] then
        local kind = T(c.shared and "akb_offen_kind_shared" or "akb_offen_kind_" .. c.kind)
        name = name ~= "" and kind .. ", " .. name or kind
    end
    local folge
    if st.state == "finished" then
        folge = T("akb_offen_settle")
    elseif st.note == "akb_err_field" then
        folge = T("akb_offen_field")
    elseif st.optional then
        folge = T("akb_offen_optional", AK.formatMoney(st.pay))
    elseif c.vehicle ~= nil then
        folge = T("akb_offen_vehicle", c.vehicle.name)
    else
        folge = T(c.shared and "akb_offen_lostField" or "akb_offen_lost", AK.formatMoney(sumsOf(c, farmId).open))
    end
    return {text = T("akb_offen_step", stepTitle(st), st.fieldId, name), folge = folge, ort = T("akb_offen_ort_active")}
end

local function isStandReady()
    return AK.book ~= nil and not AK.book.broken and (g_server ~= nil or AK.bookReceived)
end

---Alles mit Frist in diesem Monat: {c, st, text, folge, ort, money, optional}
local function collectDue(farmId)
    local list = {}
    local now = AK.cal.monthNo()
    for _, id in ipairs(AK.book.order) do
        local c = AK.getContract(id)
        if c ~= nil and AK.isTakingPart(c, farmId) then
            if c.lot ~= nil then
                local open = c.lot.liters - c.lot.delivered
                if c.lot.dueMonth == now and open >= 1 then
                    local market = AKMarket ~= nil and AKMarket.hasHofPage()
                    table.insert(list, {c = c, text = T("akb_offen_lot", fillTitle(c.lot.fillType), number(open)),
                        folge = T("akb_offen_lotLost"), ort = T(market and "akb_offen_ort_hofMarket" or "akb_offen_ort_market"),
                        money = math.floor(open * c.lot.price + 0.5)})
                end
            elseif c.delivery ~= nil then
                local d = c.delivery
                local open = d.liters - d.delivered
                if d.dueMonth == now and open >= 1 then
                    table.insert(list, {c = c, text = T("akb_offen_delivery", fillTitle(d.fillType), AK.customerName(c), number(open)),
                        folge = T("akb_offen_premium", AK.formatMoney(d.premium)), ort = T("akb_offen_ort_active")})
                end
            elseif c.toll == nil then
                for _, st in ipairs(c.steps) do
                    if DUE_STEP[st.state] and st.dueMonth == now and isOwn(c, st, farmId) then
                        local line = stepLine(c, st, farmId)
                        line.c, line.st = c, st
                        table.insert(list, line)
                    end
                end
            end
        end
    end
    return list
end

---Zeilen {text, folge, ort} eines Hofs: Schritte, Lieferungen und Festpreise mit Frist in diesem Monat
function AK.getMonthOpen(farmId)
    local list = {}
    if isStandReady() then
        for _, line in ipairs(collectDue(farmId)) do
            table.insert(list, {text = line.text, folge = line.folge, ort = line.ort})
        end
        for _, choice in ipairs(AK.reward.openFor(farmId)) do
            -- Zeilen wie im Eintrag: die dritte nennt die Maschine, die vierte die Frist
            table.insert(list, {text = AK.special.text("@akb_reward_title"), folge = AK.special.text(choice.lines[4]),
                ort = T("akb_offen_ort_offers")})
        end
    end
    return list
end

---------------------------------------------------------------------------------------------------
-- "Heute" auf der Seite "Hof" (g_currentMission.hofMenu.heute.ak), Spruenge ins Auftragsbuch
---------------------------------------------------------------------------------------------------

local HEUTE_REVIER = {acker = "feld", stall = "tiere", zusammen = "beide", wald = "beide"}
local ANIMAL_WARE = {MILK = true, GOATMILK = true, BUFFALOMILK = true, WOOL = true, EGG = true, HONEY = true, PIGFOOD = true}

local function revierOf(c)
    if c.revier ~= nil and HEUTE_REVIER[c.revier] ~= nil then
        return HEUTE_REVIER[c.revier]
    end
    local goods = c.delivery or c.lot
    if goods ~= nil then
        return ANIMAL_WARE[goods.fillType] and "tiere" or "beide"
    end
    return c.toll ~= nil and "beide" or "feld"
end

---Name des Sprungziels; die Funktion dazu wird gleich mit angemeldet
local function jumpTo(name, tab, key)
    local hofMenu = g_currentMission.hofMenu
    if hofMenu ~= nil and hofMenu.ziel ~= nil then
        hofMenu.ziel[name] = function()
            AKBookMenu.show(tab, key)
        end
    end
    return name
end

---Stelle fuer "Karte"
local function positionOf(c, st)
    local place = c.delivery or c.toll
    if place ~= nil then
        if (place.x or 0) ~= 0 or (place.z or 0) ~= 0 then
            return place.x, place.z
        end
        return nil
    end
    local field = st ~= nil and AK.getFieldById(st.fieldId) or nil
    if field ~= nil then
        return field.posX, field.posZ
    end
    return nil
end

---Folge in Euro, falls die Zeile liegen bleibt
local function heuteFolge(line, farmId)
    local c, st = line.c, line.st
    if c.lot ~= nil then
        return T("akb_heute_lotLost", AK.formatMoney(line.money))
    elseif st ~= nil and st.state == "finished" then
        return T("akb_heute_settle", AK.formatMoney(st.pay))
    elseif st ~= nil and c.vehicle ~= nil and not st.optional and st.note ~= "akb_err_field" then
        return T("akb_heute_vehicleLost", c.vehicle.name, AK.formatMoney(c.vehicle.price))
    end
    return line.folge
end

local function dueLine(line, farmId)
    local c, st = line.c, line.st
    local x, z = positionOf(c, st)
    local until_ = T("akb_monthEnd", monthName(AK.cal.monthNo()))
    local folge = heuteFolge(line, farmId)
    -- freiwillig oder ohne eigene Schuld unmoeglich: kein Muss
    local block = st ~= nil and (st.optional or st.note == "akb_err_field") and "lohnt" or "muss"
    local market = c.lot ~= nil and AKMarket ~= nil and AKMarket.hasHofPage()
    local wer = st ~= nil and st.state == "running" and (st.by or "") ~= "" and st.by or nil
    local key = "c" .. c.id
    local blatt = {{T("akb_heute_what"), line.text}, {T("akb_card_until"), until_}, {T("akb_heute_else"), folge}}
    if wer ~= nil then
        table.insert(blatt, {T("akb_heute_who"), wer})
    end
    table.insert(blatt, {T("akb_heute_where"), line.ort})
    return {
        key = "hof:ak:" .. key .. (st ~= nil and ":" .. st.fieldId .. ":" .. st.type or ""),
        block = block, revier = revierOf(c), text = line.text, rechts = T("akb_heute_monthEnd"), blatt = blatt,
        ort = line.ort, ziel = jumpTo("ak:" .. key, market and AKBookMenu.TAB_MARKET or AKBookMenu.TAB_ACTIVE, key),
        x = x, z = z, wer = wer
    }
end

---laufender Vertrag ohne Frist in diesem Monat
local function runningLine(c, farmId)
    local e, _, due = activeEntry(c, farmId)
    local sums = sumsOf(c, farmId)
    local money
    if c.delivery ~= nil then
        money = c.delivery.premium
    elseif c.toll == nil and c.lot == nil then
        money = c.vehicle ~= nil and c.vehicle.price or sums.open
    end
    local until_ = due ~= nil and due ~= math.huge and T("akb_monthEnd", monthName(due)) or nil
    local x, z = positionOf(c, currentStep(c, farmId))
    local market = c.lot ~= nil and AKMarket ~= nil and AKMarket.hasHofPage()
    local ort = T(c.lot == nil and "akb_offen_ort_active" or market and "akb_offen_ort_hofMarket" or "akb_offen_ort_market")
    local blatt = {{T("akb_heute_what"), e.title}, {T("akb_heute_state"), e.status}}
    if until_ ~= nil then
        table.insert(blatt, {T("akb_card_until"), until_})
    end
    table.insert(blatt, {T("akb_heute_where"), ort})
    local key = "c" .. c.id
    return {
        key = "hof:ak:" .. key, block = "lohnt", revier = revierOf(c), text = e.title,
        rechts = money ~= nil and money > 0 and AK.formatMoney(money) or until_ or "", blatt = blatt, ort = ort,
        ziel = jumpTo("ak:" .. key, market and AKBookMenu.TAB_MARKET or AKBookMenu.TAB_ACTIVE, key), x = x, z = z
    }, due or math.huge
end

---Stallbesuch, Herbstschau, Dorffest, Geschichten: was gerade einen Knopf hat (Umbenennen zaehlt nicht)
local function providerLines(list, farmId)
    for _, p in ipairs(AK.special ~= nil and AK.special.getEntries(farmId) or {}) do
        local names = {}
        for _, b in ipairs(p.buttons or {}) do
            if b.id ~= "rename" then
                table.insert(names, AK.special.text(b.text))
            end
        end
        -- das Jahresprogramm stellt selbst eine Karte auf "Heute": nicht doppelt
        local hofMenu = g_currentMission.hofMenu
        -- nur eine Hofwirtschaft, die auch hofBesonderesLokal anmeldet, zeigt Angebot, Wahl und Warten selbst
        local lokal = g_currentMission.hofBesonderesLokal
        local own = p.provider == "jahr" and lokal ~= nil and lokal.jahr ~= nil
            and hofMenu ~= nil and hofMenu.heute ~= nil and hofMenu.heute.hwJahr ~= nil
        if #names > 0 and not p.leise and not own then
            local title = AK.special.text(p.title)
            if p.provider == "stall" then
                title = T("akb_heute_provider", title, table.concat(names, ", "))
            end
            table.insert(list, {
                key = "hof:ak:" .. p.key, block = "lohnt", revier = HEUTE_REVIER[p.revier] or "beide", text = title, rechts = "",
                blatt = {{T("akb_heute_what"), title}, {T("akb_heute_where"), T("akb_offen_ort_offers")}},
                ort = T("akb_offen_ort_offers"), ziel = jumpTo("ak:" .. p.key, 1, p.key)
            })
        end
    end
end

---Anzahl der annehmbaren Angebote und der beste Betrag (Lieferungen: nur das Extra)
local function countOffers(farmId)
    local n, best, groups = 0, 0, {}
    for _, c in ipairs(sortedContracts()) do
        if c.lot == nil and c.toll == nil and isOfferFor(c, farmId) then
            local open = false
            for _, a in ipairs(AK.getActions(c, farmId)) do
                open = open or a.off == nil
            end
            if open then
                local value
                if c.delivery ~= nil then
                    value = c.delivery.premium
                elseif c.vehicle ~= nil then
                    value = c.vehicle.price
                else
                    value = sumsOf(c, farmId).total
                end
                if (c.group or "") ~= "" and c.delivery ~= nil then
                    if groups[c.group] == nil then
                        groups[c.group], n = 0, n + 1
                    end
                    groups[c.group] = groups[c.group] + value
                    value = groups[c.group]
                else
                    n = n + 1
                end
                best = math.max(best, value)
            end
        end
    end
    return n, best
end

---Zeilen fuer "Heute". nil = der Stand des Servers fehlt noch, {} = nichts zu melden
function AK.getHeute(farmId)
    if not isStandReady() then
        return nil
    end
    local list = {}
    if farmId == nil or farmId == FarmManager.SPECTATOR_FARM_ID then
        return list
    end
    local listed = {}
    for _, line in ipairs(collectDue(farmId)) do
        listed[line.c.id] = true
        table.insert(list, dueLine(line, farmId))
    end
    local running = {}
    for _, c in ipairs(sortedContracts()) do
        if not listed[c.id] and AK.isTakingPart(c, farmId) then
            local row, due = runningLine(c, farmId)
            table.insert(running, {row = row, due = due, id = c.id})
        end
    end
    table.sort(running, function(a, b)
        if a.due ~= b.due then
            return a.due < b.due
        end
        return a.id < b.id
    end)
    for _, item in ipairs(running) do
        table.insert(list, item.row)
    end
    providerLines(list, farmId)
    local n, best = countOffers(farmId)
    if n > 0 then
        local money = AK.formatMoney(best)
        local text = n == 1 and T("akb_heute_offer1", money) or T("akb_heute_offers", n, money)
        table.insert(list, {
            key = "hof:ak:angebote", block = "lohnt", revier = "beide", text = text, rechts = "",
            blatt = {{T("akb_heute_what"), text}, {T("akb_heute_where"), T("akb_offen_ort_offers")}},
            ort = T("akb_offen_ort_offers"), ziel = jumpTo("akAngebote", 1)
        })
    end
    return list
end

-- FS25_Auftragsketten - Auftragsbuch: Fabriken der Karte. Gebaeude ohne Besitzer verarbeiten die Ware der Hoefe gegen Lohn
--
-- Betrieb = jede Produktion ohne Besitzer (auch spaeter aufgestellt) und zwei Verkaufsstellen mit fester Rezept-Tabelle.
-- Der Hof bestellt Produkt und Menge, kippt am Gebaeude ab (kein Verkauf, kein Geld) und wird beim naechsten Monatswechsel
-- bezahlt: Produktmenge mal Grundpreis mit Saison, abzueglich Lohn und fehlender Nebenzutaten. Der Rest laeuft noch einen Monat.
--
-- Gelddrucker: je Liter Hauptzutat gibt es hoechstens tollCap mal ihren besten Monatspreis. FS25_ServerRules verkauft Ware
-- erst ab dem 1,1-fachen davon, gekaufte Ware bringt also nie Gewinn.
--
-- Je Betrieb steht ein Vertrag "offer" im Buch (kommt nie zu Ende), je Auftrag ein eigener Vertrag "active" wie bei den Losen.

local AK = Auftragsketten
local trade = AK.trade
AK.toll = {}
local toll = AK.toll

AK.registerDefaults({
    bookToll = true,                -- Fabriken der Karte an oder aus
    tollQuota = 30000,              -- Liter je Betrieb und Monat, fuer alle Hoefe zusammen
    tollMin = 5000,                 -- kleinster Auftrag
    tollFee = 20,                   -- Prozent Lohn des Betriebs
    tollFeeLoyal = 15,              -- ... fuer Stammkunden
    tollLoyalLiters = 100000,       -- ab so viel Litern eines Hofs bei diesem Betrieb
    tollUpgradeLiters = 200000,     -- so viel von allen Hoefen: Kontingent verdoppelt sich dauerhaft, 0 = nie
    tollCap = 1.09,                 -- hoechster Lohn je Liter Hauptzutat, mal ihr bester Monatspreis (unter 1,1 bleiben)
    tollMinGain = 1.08              -- Muehle und Molkerei der Karte: so viel bringt jedes Produkt mindestens gegenueber dem Verkauf
})
AK.FLOAT_KEYS.tollCap, AK.FLOAT_KEYS.tollMinGain = true, true

toll.AMOUNTS = {5000, 10000, 20000, 30000}
local MAX_PER_INPUT = 3         -- Produkte je Betrieb und Zutat
local BLOCK_MS = 10000          -- so lange nach dem vollen Auftrag nimmt die Station dem Hof nichts davon ab
local FULL = 0.5                -- Liter, die wegen Rundung fehlen duerfen
local RESCAN = 10               -- Sekunden zwischen zwei Suchlaeufen nach Betrieben
local SETTLE_SECONDS = 5        -- so lange nach dem Laden gilt ein fehlendes Gebaeude noch nicht als weg

-- Verkaufsstellen mit fester Tabelle: {Zutat, Produkt, Liter Produkt je Liter Zutat}, Ausbeuten wie die Fabriken des Spiels
toll.TEMPLATES = {
    {file = "sellingpoints/grainmill/grainmill.xml", recipes = {
        {"WHEAT", "FLOUR", 4 / 5}, {"BARLEY", "FLOUR", 22 / 30}, {"OAT", "FLOUR", 1}, {"OAT", "CEREAL", 8 / 30},
        {"SORGHUM", "FLOUR", 13 / 15}}},
    {file = "mapeu/dairy/dairy.xml", recipes = {
        {"MILK", "BUTTER", 13 / 15}, {"MILK", "CHEESE", 2 / 3}, {"MILK", "MILK_BOTTLED", 2}, {"GOATMILK", "GOATCHEESE", 2},
        {"GOATMILK", "BUTTER", 10 / 3}, {"BUFFALOMILK", "BUFFALOMOZZARELLA", 2 / 3}, {"BUFFALOMILK", "BUTTER", 15}}}
}

---------------------------------------------------------------------------------------------------
-- Preise und Rechnung (Server und Mitspieler rechnen gleich)
---------------------------------------------------------------------------------------------------

local function fillType(name)
    return g_fillTypeManager:getFillTypeByName(name)
end

local function basePrice(name)
    local ft = fillType(name)
    if ft == nil or (ft.pricePerLiter or 0) <= 0 then
        return nil
    end
    local index = g_fillTypeManager:getFillTypeIndexByName(name)
    return ft.pricePerLiter * EconomyManager.getPriceMultiplier(index)
end

local function seasonFactors(name)
    local ft = fillType(name)
    return ft ~= nil and type(ft.economy) == "table" and type(ft.economy.factors) == "table" and ft.economy.factors or {}
end

---Grundpreis je Liter mit der Saison dieses Monats
function toll.getPrice(name)
    return (basePrice(name) or 0) * (seasonFactors(name)[AK.cal.period()] or 1)
end

---bester Monatspreis des Jahres
local function peakPrice(name)
    local peak = nil
    for _, f in ipairs(seasonFactors(name)) do
        peak = math.max(peak or f, f)
    end
    return (basePrice(name) or 0) * (peak or 1)
end

-- Diese Ware nimmt keine Verkaufsstelle, darum schuetzt FS25_ServerRules ihren Einkaufspreis nicht: es gibt sie zum 0,4-fachen Grundpreis
local NEVER_SOLD = {MANURE = true, LIQUIDMANURE = true, DIGESTATE = true}

---Euro je Liter Hauptzutat: Produkte nach Abzug des Lohns, weniger die gestellten Nebenzutaten, gedeckelt
local function perLiter(product, fee, price)
    local made, sides = 0, 0
    for _, part in ipairs(product.parts) do
        if part.ratio > 0 then
            made = made + part.ratio * price(part.fillType)
        else
            sides = sides - part.ratio * price(part.fillType)
        end
    end
    local value = made * (1 - fee / 100) - sides
    local cap = AK.cfg("tollCap") * peakPrice(product.input)
    if NEVER_SOLD[product.input] then
        cap = math.min(cap, AK.cfg("tollCap") * 0.4 * (basePrice(product.input) or 0))
    end
    return math.max(0, math.min(value, cap))
end

---Lohn des Hofs fuer so viele Liter, zum Preis dieses Monats, auf den Euro
function toll.getValue(product, liters, fee)
    return math.floor(liters * perLiter(product, fee, toll.getPrice) + 0.5)
end

---Wert beim direkten Verkauf zum Grundpreis dieses Monats
function toll.getDirect(product, liters)
    return math.floor(liters * toll.getPrice(product.input) + 0.5)
end

function toll.getFee(farmId, stationId)
    local farm = AK.book.tollFarm[farmId]
    local done = farm ~= nil and farm[stationId] or 0
    return AK.cfg(done >= AK.cfg("tollLoyalLiters") and "tollFeeLoyal" or "tollFee")
end

function toll.getQuota(stationId)
    local upgrade = AK.cfg("tollUpgradeLiters")
    local doubled = upgrade > 0 and (AK.book.tollTotal[stationId] or 0) >= upgrade
    return AK.cfg("tollQuota") * (doubled and 2 or 1)
end

---noch freies Kontingent dieses Monats: was in offenen Auftraegen aller Hoefe steckt, ist vergeben
function toll.getFree(stationId)
    if AK.cal.isLastDayFrom(AK.cfg("autoSettleHour")) then
        return 0        -- die Abrechnung dieses Monats laeuft schon
    end
    local used = 0
    for _, c in pairs(AK.book.contracts) do
        if c.kind == "toll" and c.state == "active" and c.toll.stationId == stationId then
            used = used + c.toll.liters
        end
    end
    return math.max(0, toll.getQuota(stationId) - used)
end

---waehlbare Mengen: {{index = Nummer in toll.AMOUNTS, liters = Liter}}, die groesste auf das freie Kontingent gekuerzt
function toll.getAmounts(stationId)
    local free, min, list, last = toll.getFree(stationId), AK.cfg("tollMin"), {}, 0
    for i, amount in ipairs(toll.AMOUNTS) do
        local liters = math.min(amount, math.floor(free))
        if liters > last and liters >= min then
            table.insert(list, {index = i, liters = liters})
            last = liters
        end
    end
    return list
end

local function title(name)
    local ft = fillType(name)
    return ft ~= nil and ft.title or name
end
toll.fillTitle = title

---------------------------------------------------------------------------------------------------
-- Betriebe und ihre Produkte
---------------------------------------------------------------------------------------------------

local function newProduct(input, parts)
    local output, best = nil, 0
    for _, part in ipairs(parts) do
        local worth = part.ratio * (basePrice(part.fillType) or 0)
        if worth > best then
            output, best = part.fillType, worth
        end
    end
    return output ~= nil and {input = input, output = output, parts = parts} or nil
end

---je Zutat die MAX_PER_INPUT Produkte, die dem Hof mehr bringen als der direkte Verkauf (Grundpreise ohne Saison)
local function pickProducts(candidates, accepted)
    local byInput, inputs = {}, {}
    for _, p in ipairs(candidates) do
        local price = basePrice(p.input)
        local index = g_fillTypeManager:getFillTypeIndexByName(p.input)
        if price ~= nil and (accepted == nil or accepted[index]) then
            p.gain = perLiter(p, AK.cfg("tollFee"), function(name) return basePrice(name) or 0 end) / price
            if p.gain > 1.005 then
                if byInput[p.input] == nil then
                    byInput[p.input] = {}
                    table.insert(inputs, p.input)
                end
                local list, same = byInput[p.input], false
                -- dasselbe Produkt aus zwei Rezepten: das bessere zaehlt
                for i, other in ipairs(list) do
                    if other.output == p.output then
                        same = true
                        list[i] = p.gain > other.gain and p or other
                    end
                end
                if not same then
                    table.insert(list, p)
                end
            end
        end
    end
    table.sort(inputs)
    local out = {}
    for _, input in ipairs(inputs) do
        local list = byInput[input]
        table.sort(list, function(a, b)
            if a.gain ~= b.gain then
                return a.gain > b.gain
            end
            return a.output < b.output
        end)
        for i = 1, math.min(#list, MAX_PER_INPUT) do
            list[i].gain = nil
            table.insert(out, list[i])
        end
    end
    return out
end

---Rezepte einer Produktion, wie sie gerade sind (auch von anderen Mods geaendert). Hauptzutat = die wertvollste.
local function productionCandidates(point)
    local list = {}
    for _, recipe in ipairs(point.productions or {}) do
        if not recipe.serverRulesDisabled and recipe.cyclesPerHour ~= 0 then
            local main, best, valid = nil, -1, true
            local inputs, outputs = {}, {}
            for _, side in ipairs({{recipe.inputs or {}, inputs}, {recipe.outputs or {}, outputs}}) do
                for _, item in ipairs(side[1]) do
                    local name = g_fillTypeManager:getFillTypeNameByIndex(item.type)
                    if name == nil or basePrice(name) == nil or (item.amount or 0) <= 0 then
                        valid = false       -- eine Ware ohne Preis (Strom, Wasser): das Rezept laesst sich nicht rechnen
                    else
                        table.insert(side[2], {fillType = name, amount = item.amount})
                    end
                end
            end
            for _, item in ipairs(inputs) do
                local worth = item.amount * basePrice(item.fillType)
                if worth > best then
                    main, best = item, worth
                end
            end
            if valid and main ~= nil and #outputs > 0 then
                local parts = {}
                for _, item in ipairs(outputs) do
                    table.insert(parts, {fillType = item.fillType, ratio = item.amount / main.amount})
                end
                for _, item in ipairs(inputs) do
                    if item ~= main then
                        table.insert(parts, {fillType = item.fillType, ratio = -item.amount / main.amount})
                    end
                end
                local product = newProduct(main.fillType, parts)
                if product ~= nil then
                    table.insert(list, product)
                end
            end
        end
    end
    return list
end

local function templateCandidates(template)
    local list = {}
    for _, r in ipairs(template.recipes) do
        -- Waren, die es im Spiel nicht gibt, fallen still weg
        if basePrice(r[1]) ~= nil and basePrice(r[2]) ~= nil then
            local product = newProduct(r[1], {{fillType = r[2], ratio = r[3]}})
            if product ~= nil then
                -- teure Ernte (Mod oder Karte): die Ausbeute waechst mit, sonst haette die Muehle nichts anzubieten
                local gain = r[3] * basePrice(r[2]) * (1 - AK.cfg("tollFee") / 100) / basePrice(r[1])
                if gain < AK.cfg("tollMinGain") then
                    product.parts[1].ratio = math.ceil(r[3] * AK.cfg("tollMinGain") / gain * 100) / 100
                end
                table.insert(list, product)
            end
        end
    end
    return list
end

local function templateOf(placeable)
    local name = string.lower((string.gsub(placeable.configFileName or "", "\\", "/")))
    for _, template in ipairs(toll.TEMPLATES) do
        if string.sub(name, -#template.file) == template.file then
            return template
        end
    end
    return nil
end

---Station und Produkte eines Gebaeudes ohne Besitzer; nil = kein Betrieb
local function businessOf(placeable)
    if placeable.getOwnerFarmId == nil or placeable:getOwnerFarmId() ~= FarmManager.SPECTATOR_FARM_ID then
        return nil
    end
    local spec, station, candidates = placeable.spec_productionPoint, nil, nil
    if spec ~= nil and spec.productionPoint ~= nil and spec.isFinalized ~= false then
        station = spec.productionPoint.unloadingStation
        candidates = productionCandidates(spec.productionPoint)
    elseif placeable.spec_sellingStation ~= nil then
        local template = templateOf(placeable)
        if template ~= nil then
            station = placeable.spec_sellingStation.sellingStation
            candidates = templateCandidates(template)
        end
    end
    if station == nil then
        return nil
    end
    local products = pickProducts(candidates, station.acceptedFillTypes)
    if #products == 0 then
        return nil
    end
    local x, z = 0, 0
    if placeable.rootNode ~= nil then
        x, _, z = getWorldTranslation(placeable.rootNode)
    end
    return {id = placeable:getUniqueId(), name = placeable:getName(), x = x, z = z, station = station, placeable = placeable,
        products = products}
end

---Alle Betriebe der Karte, nach Name sortiert
function toll.getBusinesses()
    local list = {}
    local system = g_currentMission.placeableSystem
    for _, placeable in pairs(system ~= nil and system.placeables or {}) do
        local business = businessOf(placeable)
        if business ~= nil and business.id ~= nil then
            table.insert(list, business)
        end
    end
    table.sort(list, function(a, b)
        if a.name ~= b.name then
            return a.name < b.name
        end
        return tostring(a.id) < tostring(b.id)
    end)
    return list
end

---------------------------------------------------------------------------------------------------
-- Abkippen (nur Server): Haken an der einzelnen Station
---------------------------------------------------------------------------------------------------

local hooked = setmetatable({}, {__mode = "k"})     -- Station -> true
local stations = {}             -- Gebaeude-Kennung -> Station
local blocked = {}              -- "Hof:Kennung:Ware" -> g_time des letzten Versuchs
local delivered = {}            -- id -> true, seit der letzten Sekunde etwas dazugekommen

---laeuft ein Ernteauftrag des Hofs mit dieser Ware zu dieser Station? Der hat Vorrang.
local function hasMission(station, fillTypeIndex, farmId)
    for _, mission in pairs(station.missions or {}) do
        if type(mission) == "table" and mission.fillTypeIndex == fillTypeIndex and mission.farmId == farmId then
            return true
        end
    end
    return false
end

---Auftraege des Hofs, die diese Ware an dieser Station erwarten, aelteste zuerst; nil = keine
local function ordersFor(station, farmId, fillTypeIndex)
    if not AK.isInitialized or farmId == nil or farmId == FarmManager.SPECTATOR_FARM_ID or hasMission(station, fillTypeIndex, farmId) then
        return nil
    end
    local placeable, list, name = station.owningPlaceable, nil, nil
    for _, id in ipairs(AK.book.order) do
        local c = AK.getContract(id)
        if c.kind == "toll" and c.state == "active" and c.farmId == farmId and not c.toll.closing
            and stations[c.toll.stationId] == station then
            name = name or g_fillTypeManager:getFillTypeNameByIndex(fillTypeIndex)
            if c.toll.products[1].input == name then
                list = list or {}
                table.insert(list, c)
            end
        end
    end
    if list ~= nil and placeable ~= nil and placeable:getOwnerFarmId() ~= FarmManager.SPECTATOR_FARM_ID then
        return nil      -- gerade gekauft
    end
    return list
end

local function openLiters(list)
    local open = 0
    for _, c in ipairs(list) do
        open = open + math.max(0, c.toll.liters - c.toll.delivered)
    end
    return open
end

---voller Auftrag: solange weiter abgekippt wird, bleibt der Rest im Anhaenger statt verkauft zu werden
local function isBlocked(list, farmId, fillTypeIndex)
    local key = farmId .. ":" .. list[1].toll.stationId .. ":" .. fillTypeIndex
    if blocked[key] ~= nil and g_time - blocked[key] < BLOCK_MS and g_time >= blocked[key] then
        blocked[key] = g_time
        return true
    end
    return false
end

local function touchBlock(list, farmId, fillTypeIndex)
    blocked[farmId .. ":" .. list[1].toll.stationId .. ":" .. fillTypeIndex] = g_time
end

function toll.hook(station)
    local add, capacity = station.addFillLevelFromTool, station.getFreeCapacity
    if hooked[station] or add == nil then
        return
    end
    hooked[station] = true
    station.addFillLevelFromTool = function(self, farmId, delta, fillTypeIndex, ...)
        local list = g_server ~= nil and (delta or 0) > 0 and ordersFor(self, farmId, fillTypeIndex) or nil
        if list == nil then
            return add(self, farmId, delta, fillTypeIndex, ...)
        end
        if openLiters(list) < FULL then
            if isBlocked(list, farmId, fillTypeIndex) then
                return 0
            end
            return add(self, farmId, delta, fillTypeIndex, ...)
        end
        local left = delta
        for _, c in ipairs(list) do
            local take = math.max(0, math.min(left, c.toll.liters - c.toll.delivered))
            if take > 0 then
                c.toll.delivered = c.toll.delivered + take
                delivered[c.id] = true
                left = left - take
            end
        end
        touchBlock(list, farmId, fillTypeIndex)
        return delta - left
    end
    if capacity ~= nil then
        station.getFreeCapacity = function(self, fillTypeIndex, farmId, ...)
            local list = g_server ~= nil and ordersFor(self, farmId, fillTypeIndex) or nil
            if list ~= nil then
                local open = openLiters(list)
                if open >= FULL then
                    return open
                elseif isBlocked(list, farmId, fillTypeIndex) then
                    return 0
                end
            end
            return capacity(self, fillTypeIndex, farmId, ...)
        end
    end
end

---------------------------------------------------------------------------------------------------
-- Angebote: ein Vertrag je Betrieb
---------------------------------------------------------------------------------------------------

local function signature(t)
    local parts = {t.name, t.x, t.z}
    for _, p in ipairs(t.products) do
        table.insert(parts, p.input)
        for _, part in ipairs(p.parts) do
            table.insert(parts, part.fillType)
            table.insert(parts, string.format("%.4f", part.ratio))
        end
    end
    return table.concat(parts, "|")
end

---nur die Stationen anschliessen und die Angebote nachfuehren
function toll.refresh()
    -- "enabled" aus: keine neuen Angebote, laufende Auftraege gehen weiter, darum bleiben die Stationen angeschlossen
    local businesses = AK.cfg("bookToll") and toll.getBusinesses() or {}
    local offering = AK.cfg("enabled")
    local offers = {}
    for _, id in ipairs({unpack(AK.book.order)}) do
        local c = AK.getContract(id)
        if c.kind == "toll" and c.state == "offer" then
            if offers[c.toll.stationId] ~= nil then
                AK.dropOffer(c)
            else
                offers[c.toll.stationId] = c
            end
        end
    end
    stations = {}
    for _, b in ipairs(businesses) do
        stations[b.id] = b.station
        toll.hook(b.station)
        local record = {stationId = b.id, name = b.name, x = b.x, z = b.z, products = b.products}
        local c = nil
        if offering then
            c, offers[b.id] = offers[b.id], nil
        end
        if not offering then
            -- kein Angebot
        elseif c == nil then
            AK.addContract({kind = "toll", state = "offer", customer = "", customerName = b.name, fruit = "", payFactor = 1,
                tier = "small", offerUntil = 65535, toll = record})
        elseif signature(c.toll) ~= signature(AK.fillFields(record, "toll")) then
            c.toll, c.customerName = record, b.name
            AK.touch(c)
        end
    end
    for _, c in pairs(offers) do
        AK.dropOffer(c)
    end
end

---------------------------------------------------------------------------------------------------
-- Verarbeiten und abschliessen (nur Server)
---------------------------------------------------------------------------------------------------

local function notifyAll(key, ...)
    for _, farm in pairs(g_farmManager:getFarms()) do
        if farm.farmId ~= FarmManager.SPECTATOR_FARM_ID then
            AK.notifyFarm(farm.farmId, key, ...)
        end
    end
end

---alles Gelieferte verarbeiten und bezahlen
local function process(c)
    local t, book = c.toll, AK.book
    local liters = math.min(t.delivered, t.liters)
    t.delivered = 0
    delivered[c.id] = nil
    if liters < FULL then
        return
    end
    local product, id = t.products[1], t.stationId
    local money = toll.getValue(product, liters, toll.getFee(c.farmId, id))
    local whole = math.floor(liters + 0.5)
    t.liters = math.max(0, t.liters - whole)
    t.done = t.done + whole
    t.paid = t.paid + money
    book.tollFarm[c.farmId] = book.tollFarm[c.farmId] or {}
    book.tollFarm[c.farmId][id] = (book.tollFarm[c.farmId][id] or 0) + whole
    local before, upgrade = book.tollTotal[id] or 0, AK.cfg("tollUpgradeLiters")
    book.tollTotal[id] = before + whole
    if money > 0 then
        AK.pay(c.farmId, money)
    end
    AK.notifyFarm(c.farmId, "akb_farm_tollPaid", t.name, tostring(whole), title(product.output), "$" .. money)
    if upgrade > 0 and before < upgrade and book.tollTotal[id] >= upgrade then
        notifyAll("akb_farm_tollUpgrade", t.name, tostring(toll.getQuota(id)))
    end
    AK.touch(c)
    AK.markDirty()
end

---so viel steht am Ende im Auftrag: die verarbeitete Menge
local function close(c, state, reasonKey)
    delivered[c.id] = nil
    c.toll.liters, c.toll.delivered = 0, 0
    AK.closeContract(c, state, reasonKey)
end

---bezahlen und beenden
local function finish(c, state, reasonKey)
    process(c)
    close(c, state, reasonKey)
end

---Gebaeude gekauft oder weg, oder abgeschaltet: auszahlen und beenden
local function checkOrder(c)
    if c.state ~= "active" then
        return
    end
    if not AK.cfg("bookToll") then
        finish(c, "ended", "akb_reason_tollOff")
        return
    end
    local system = g_currentMission.placeableSystem
    if system == nil then
        return
    end
    local placeable = system:getPlaceableByUniqueId(c.toll.stationId)
    if placeable == nil then
        finish(c, "ended", "akb_reason_tollGone")
    elseif placeable:getOwnerFarmId() ~= FarmManager.SPECTATOR_FARM_ID then
        finish(c, "ended", "akb_reason_tollSold")
    end
end

---letzte Stunde des Monats: auszahlen, bevor die Bank beim Monatswechsel ihre Raten holt. Spaeter Geliefertes kommt mit monthEnd
local function onHour(c)
    checkOrder(c)
    if c.state == "active" and AK.cal.isLastDayFrom(AK.cfg("autoSettleHour")) then
        process(c)
        if c.toll.liters < 1 then
            close(c, c.toll.closing and "cancelled" or "done", "")      -- alles geliefert und bezahlt: nichts mehr offen
        end
    end
end

local function monthEnd(c)
    if c.state ~= "active" then
        return
    end
    process(c)
    if c.toll.closing then
        close(c, "cancelled", "")
    elseif c.toll.liters < 1 then
        close(c, "done", "")
    elseif AK.cal.monthNo() >= c.acceptedMonth + 2 then
        close(c, "ended", "akb_reason_tollOver")
    end
end

---------------------------------------------------------------------------------------------------
-- Anmeldung im Buch
---------------------------------------------------------------------------------------------------

---Knopf-Wert: Nummer des Produkts mal 10 plus Nummer der Menge
function toll.arg(productIndex, amountIndex)
    return productIndex * 10 + amountIndex
end

AK.registerKind("toll", {
    getActions = function(c, farmId)
        if farmId == FarmManager.SPECTATOR_FARM_ID then
            return {}
        elseif c.state == "active" then
            return c.farmId == farmId and not c.toll.closing and {{id = "cancel", arg = 0}} or {}
        elseif c.state ~= "offer" then
            return {}
        end
        local list, amounts = {}, toll.getAmounts(c.toll.stationId)
        for p in ipairs(c.toll.products) do
            for _, amount in ipairs(amounts) do
                table.insert(list, {id = "process", arg = toll.arg(p, amount.index)})
            end
        end
        if #amounts == 0 then
            list[1] = {id = "process", arg = 0, off = "akb_off_tollFull"}
        end
        return list
    end,

    ---total: beim Angebot nichts, beim Auftrag der erwartete Lohn zum Preis dieses Monats samt dem schon gezahlten
    sums = function(c, farmId)
        local t, total = c.toll, c.toll.paid
        if c.state == "active" then
            local liters = t.closing and t.delivered or t.liters
            total = total + toll.getValue(t.products[1], liters, toll.getFee(c.farmId, t.stationId))
        end
        return {fixed = 0, optional = 0, bonus = 0, bonusPercent = 0, total = total, lease = 0, paid = t.paid, open = total - t.paid}
    end,

    ---Geliefertes wird trotzdem verarbeitet: der Auftrag bleibt dafuer bis zum Monatsende
    cancel = function(c, farmId, playerName)
        local t = c.toll
        AK.notifyFarm(farmId, "akb_farm_cancelled", playerName, "@akb_name_toll|" .. t.name)
        if t.delivered < FULL then
            close(c, "cancelled", "")
            return true, "akb_ok_cancelled", {}
        end
        t.closing = true
        t.liters = math.floor(t.delivered + 0.5)    -- nur das bleibt im Kontingent
        AK.touch(c)
        return true, "akb_ok_tollCancel", {}
    end,

    onHour = onHour,
    onMonth = monthEnd
})

---Wunsch "Verarbeiten lassen", arg wie toll.arg. AK.runBookAction hat vorher gegen getActions geprueft.
AK.registerAction("process", function(farmId, c, arg, playerName)
    local t = c.toll
    local product = t.products[math.floor(arg / 10)]
    local liters = nil
    for _, amount in ipairs(toll.getAmounts(t.stationId)) do
        if amount.index == arg % 10 then
            liters = amount.liters
        end
    end
    if product == nil or liters == nil then
        return false, "akb_err_unknown", {}
    end
    local month = AK.cal.monthNo()
    AK.addContract({kind = "toll", state = "active", farmId = farmId, forFarmId = farmId, customer = "", customerName = t.name,
        payFactor = 1, tier = "small", fruit = "", acceptedMonth = month, acceptedBy = playerName,
        toll = {stationId = t.stationId, name = t.name, x = t.x, z = t.z, products = {product}, liters = liters, dueMonth = month + 1}})
    AK.notifyFarm(farmId, "akb_farm_tollTaken", playerName, t.name, tostring(liters), title(product.input))
    return true, "akb_ok_tollTaken", {title(product.input), t.name}
end)

local seconds, sinceScan = 0, 0

AK.registerModule("Fabriken", {
    onLoaded = function()
        seconds, sinceScan = 0, 0
        stations, blocked, delivered = {}, {}, {}
    end,
    onSecond = function()
        if g_server == nil or AK.book.broken then
            return
        end
        if sinceScan <= 0 then
            toll.refresh()
            sinceScan = RESCAN
        end
        sinceScan = sinceScan - 1
        seconds = seconds + 1
        for _, id in ipairs({unpack(AK.book.order)}) do
            local c = AK.getContract(id)
            if c ~= nil and c.kind == "toll" then
                if seconds > SETTLE_SECONDS then
                    checkOrder(c)
                end
                if delivered[id] and AK.getContract(id) == c then
                    delivered[id] = nil
                    AK.touchProgress(c)
                end
            end
        end
    end,
    onFarmDeleted = function(farmId)
        for _, id in ipairs({unpack(AK.book.order)}) do
            local c = AK.getContract(id)
            if c.kind == "toll" and c.state == "active" and c.farmId == farmId then
                delivered[id] = nil
                AK.dropOffer(c)
            end
        end
        AK.book.tollFarm[farmId] = nil
        AK.markDirty()
    end
})

-- FS25_Auftragsketten - Auftragsbuch: Liefervertraege (Angebote, Verkaeufe zaehlen, Praemie)
--
-- "20.000 Liter Mehl an die Baeckerei": Jeder Verkauf der Ware an dieser Stelle zaehlt, das Geld dafuer zahlt das Spiel wie immer.
-- Ist die Menge erreicht, kommt die Praemie dazu. Einen Auftrag des Spiels gibt es dahinter nicht.
--
-- Der Verkauf selbst zaehlt nur (AK.onSold). Gemeldet, bezahlt und geschlossen wird einmal je Sekunde.

local AK = Auftragsketten
local trade = AK.trade

AK.registerDefaults({
    offerDelivery = 2,              -- Angebote je Hof
    maxActiveDeliveries = 2,        -- laufende Liefervertraege je Hof
    deliveryOfferMonths = 1,        -- Angebot gilt bis Ende des naechsten Monats
    deliveryMonthsSmall = 1,        -- Frist nach dem Annehmen: kleine Vertraege, alle anderen
    deliveryMonths = 2,
    deliverySmallLiters = 15000,    -- bis hier klein, bis zur naechsten Zahl mittel, darueber gross
    deliveryMediumLiters = 50000,
    deliveryMinLiters = 5000,
    deliveryMaxLiters = 150000,
    deliveryMinSold = 2000,         -- so viel in 3 Monaten verkauft: der Hof stellt die Ware her
    deliveryLitersPerHa = 6000,     -- grobe Ernte je ha, solange nichts verkauft wurde
    deliveryPremium1 = 10, deliveryPremium2 = 15, deliveryPremium3 = 20, deliveryPremium4 = 25,  -- Praemie in % je Ruf-Stufe
    deliveryScale3 = 1.5, deliveryScale4 = 2,                                                    -- Menge je Ruf-Stufe
    winterWoodLiters = 8000,        -- Holzlieferung November bis April: eine Motorsaege und ein Anhaenger, 0 = keine
    woodPricePer1000 = 800,         -- Holz: Erloes je 1.000 Liter fuer die Praemie (gemessen: saubere Stuecke 6 bis 10 m rund 1.280, unentastet 130 bis 350)
    winterExtraOffers = 1           -- Dezember bis Februar so viele Lieferangebote mehr je Hof
})
AK.FLOAT_KEYS.deliveryScale4 = true

local TOLERANCE = 1     -- Liter, die am Ende fehlen duerfen (Rundung beim Abladen)
local WOOD = "WOOD"
local NOT_FROM_STABLE = {STRAW = true, WATER = true}    -- liegt im Stall zum Verbrauch, nicht zum Abholen

local progress = {}     -- id -> "changed" oder "half": seit der letzten Sekunde geliefert, dabei die Haelfte geschafft
local fillDue = false   -- in der naechsten Sekunde Angebote auffuellen

---------------------------------------------------------------------------------------------------
-- Verkaeufe zaehlen
---------------------------------------------------------------------------------------------------

---Bucht die Liter beim Vertrag, hoechstens bis zur vereinbarten Menge
local function count(c, farmId, liters)
    local party = nil
    if c.shared then
        party = trade.getParty(c, farmId)
    end
    if party == nil and c.farmId ~= farmId then
        return
    end
    local d = c.delivery
    local before = d.delivered
    d.delivered = math.min(d.liters, before + liters)
    if party ~= nil then
        party.amount = party.amount + d.delivered - before
    end
    if before < d.liters / 2 and d.delivered >= d.liters / 2 then
        progress[c.id] = "half"
    else
        progress[c.id] = progress[c.id] or "changed"
    end
end

---Server, bei jedem Verkauf an einer Verkaufsstelle, beim Abladen also in jedem Bild
function AK.onSold(station, farmId, fillTypeIndex, liters, pricePerLiter)
    if g_server == nil or not AK.isInitialized or not ((liters or 0) > 0) or not trade.farmExists(farmId) then
        return
    end
    local fillType = g_fillTypeManager:getFillTypeNameByIndex(fillTypeIndex)
    local sold = AK.book.sold
    sold[farmId] = sold[farmId] or {}
    sold[farmId][fillType] = sold[farmId][fillType] or AK.fillFields({}, "sold")
    sold[farmId][fillType].month0 = sold[farmId][fillType].month0 + liters

    AK.lots.onSold(farmId, fillTypeIndex, liters, pricePerLiter)
    local stationId = trade.getStationId(station)
    for _, c in pairs(AK.book.contracts) do
        if c.kind == "delivery" and c.state == "active" and c.delivery.fillType == fillType and c.delivery.stationId == stationId then
            count(c, farmId, liters)
        end
    end
end

local hookFailed = false

---Alles nach dem Verkauf des Spiels. "..." ist, was das Spiel zurueckgegeben hat, und geht unveraendert weiter.
local function afterSale(station, farmId, fillTypeIndex, liters, pricePerLiter, ...)
    local ok, err = pcall(AK.onSold, station, farmId, fillTypeIndex, liters, pricePerLiter)
    if not ok and not hookFailed then
        hookFailed = true
        AK.log("Fehler beim Zaehlen eines Verkaufs: %s", tostring(err))
    end
    return ...
end

-- GEFAHR: Bekommt das Spiel hier keinen Preis zurueck oder bricht der Haken ab, gilt die Ladung als nicht verkauft.
-- Dann verkauft und bezahlt es sie in jedem Bild noch einmal. Darum erst das Spiel, dann zaehlen, und immer den Preis des Spiels zurueckgeben.
AK.hookOverwrite(SellingStation, "sellFillType", function(station, superFunc, farmId, liters, fillTypeIndex, ...)
    -- vor dem Verkauf fragen: danach sinkt der Preis schon
    local ok, pricePerLiter = pcall(station.getEffectiveFillTypePrice, station, fillTypeIndex)
    return afterSale(station, farmId, fillTypeIndex, liters, ok and pricePerLiter or nil, superFunc(station, farmId, liters, fillTypeIndex, ...))
end, "SellingStation.sellFillType")

---------------------------------------------------------------------------------------------------
-- Welche Ware passt zu welchem Hof
---------------------------------------------------------------------------------------------------

---Frucht, die auf einem eigenen Feld reif steht oder gerade geerntet wurde: Name der Ware, sonst nil
local function getOwnCrop(field, farmId)
    if field.farmland == nil or g_farmlandManager == nil or g_farmlandManager:getFarmlandOwner(field.farmland.id) ~= farmId then
        return nil
    end
    local state = field:getFieldState()
    local desc = g_fruitTypeManager:getFruitTypeByIndex(state.fruitTypeIndex)
    if desc == nil or not (desc:getIsHarvestReady(state.growthState) or desc:getIsCut(state.growthState)) then
        return nil
    end
    local fillType = g_fruitTypeManager:getFillTypeByFruitTypeIndex(state.fruitTypeIndex)
    return fillType ~= nil and fillType.name or nil
end

local function addLevels(sums, storage, skip)
    if storage == nil or storage.getFillLevels == nil then
        return
    end
    for index, level in pairs(storage:getFillLevels()) do
        local name = g_fillTypeManager:getFillTypeNameByIndex(index)
        if name ~= nil and not (skip ~= nil and skip[name]) then
            sums[name] = (sums[name] or 0) + level
        end
    end
end

---Was in den eigenen Lagern liegt: {Name der Ware = Liter}. Silos, Anbauten und Staelle des Hofs; keine Mietlager
---(ein Silo mit einem Lager je Hof) und nichts aus Fabriken. Nur beim Anlegen von Angeboten gefragt.
local function getStored(farmId)
    local sums = {}
    local system = g_currentMission ~= nil and g_currentMission.placeableSystem or nil
    for _, p in pairs(system ~= nil and system.placeables or {}) do
        local silo, extension, husbandry = p.spec_silo, p.spec_siloExtension, p.spec_husbandry
        if (silo ~= nil or extension ~= nil or husbandry ~= nil) and p.spec_productionPoint == nil and p.spec_factory == nil
            and p:getOwnerFarmId() == farmId then
            if silo ~= nil and not silo.storagePerFarm then
                for _, storage in ipairs(silo.storages or {}) do
                    addLevels(sums, storage)
                end
            end
            if extension ~= nil then
                addLevels(sums, extension.storage)
            end
            if husbandry ~= nil then
                addLevels(sums, husbandry.storage, NOT_FROM_STABLE)
            end
        end
    end
    return sums
end

---November bis April (Monat des Spiels, 1 = Maerz)
local function isWoodSeason()
    local period = AK.cal.period()
    return period >= 9 or period <= 2
end

---Waren, die der Hof liefern kann und verkaufen darf: Liste {name, index, liters, stock}, liters = Menge, die zu ihm passt,
---stock = mehr liegt nicht im Lager (nur bei Ware, die allein aus dem Lager kommt).
---forShared: fuer mehrere Hoefe; das Winterholz bekommt jeder Hof fuer sich
function trade.getWares(farmId, forShared)
    local amounts = {}
    for _, field in pairs(g_fieldManager.fields) do
        local name = getOwnCrop(field, farmId)
        if name ~= nil then
            amounts[name] = (amounts[name] or 0) + AK.getAreaOfField(field) * AK.cfg("deliveryLitersPerHa")
        end
    end
    local minLiters = AK.cfg("deliveryMinLiters")
    for name, liters in pairs(amounts) do
        if liters < minLiters then
            amounts[name] = nil     -- so viel waechst dort nicht
        end
    end
    for name, sold in pairs(AK.book.sold[farmId] or {}) do
        local liters = sold.month0 + sold.month1 + sold.month2
        if liters >= AK.cfg("deliveryMinSold") then
            amounts[name] = math.max(minLiters, liters * (0.5 + 0.5 * math.random()))
        end
    end
    local stocks = {}
    for name, level in pairs(getStored(farmId)) do
        local stock = math.floor(level / 1000) * 1000
        if amounts[name] == nil and level >= minLiters and stock > 0 then
            stocks[name] = stock
            amounts[name] = math.min(stock, math.max(minLiters, level * (0.5 + 0.5 * math.random())))
        end
    end
    if isWoodSeason() and AK.cfg("winterWoodLiters") > 0 then
        stocks[WOOD] = nil
        amounts[WOOD] = nil
        if not forShared then
            amounts[WOOD] = AK.cfg("winterWoodLiters")
        end
    end
    local list = {}
    for name, liters in pairs(amounts) do
        local index = g_fillTypeManager:getFillTypeIndexByName(name)
        if index ~= nil and trade.roleAllowsSale(farmId, index) then
            table.insert(list, {name = name, index = index, liters = math.min(liters, AK.cfg("deliveryMaxLiters")), stock = stocks[name]})
        end
    end
    return list
end

---------------------------------------------------------------------------------------------------
-- Angebote
---------------------------------------------------------------------------------------------------

---Name des Vertrags fuer Meldungen, siehe AK.argText
function trade.getTitle(c)
    if c.kind ~= "delivery" then
        return "@akb_name_sharedMulti|" .. #c.steps
    end
    return (c.shared and "@akb_name_sharedDelivery|" or "@akb_name_delivery|") .. trade.getWareTitle(c)
end

function trade.getWareTitle(c)
    local index = g_fillTypeManager:getFillTypeIndexByName(c.delivery.fillType)
    return index ~= nil and g_fillTypeManager:getFillTypeTitleByIndex(index) or c.delivery.fillType
end

---Preis je Liter, 0 = die Stelle nimmt diese Ware nicht
local function getPrice(station, fillTypeIndex)
    if station.acceptedFillTypes == nil or not station.acceptedFillTypes[fillTypeIndex] then
        return 0
    end
    return station:getEffectiveFillTypePrice(fillTypeIndex) or 0
end

---Laeuft ein Ernteauftrag mit dieser Ware an dieser Stelle? Dann bucht das Spiel jede Ladung dort auf den Auftrag, nicht als Verkauf.
---farmId = nil: irgendein Hof
local function hasHarvest(station, fillTypeIndex, farmId)
    for _, mission in pairs(station.missions or {}) do
        if mission.fillTypeIndex == fillTypeIndex and mission.farmId ~= nil and (farmId == nil or mission.farmId == farmId) then
            return true
        end
    end
    return false
end

---Steht die Ware schon in einem Vertrag? Ein Hof bekommt jede Ware nur einmal, und kein Verkauf zaehlt fuer zwei Vertraege.
---farmId = nil: Angebot fuer mehrere Hoefe. Das geht vor: Angebote einzelner Hoefe stoeren es nicht (dropSameOffers).
local function isTaken(farmId, stationId, fillType)
    for _, c in pairs(AK.book.contracts) do
        if c.kind == "delivery" and c.delivery.fillType == fillType then
            local sameStation = c.delivery.stationId == stationId
            if farmId == nil then
                if sameStation and (c.shared or c.state == "active") then
                    return true
                end
            elseif c.forFarmId == farmId or (c.shared and sameStation) then
                return true
            end
        end
    end
    return false
end

---Angebote einzelner Hoefe fuer dieselbe Ware an derselben Stelle wie der neue gemeinsame Vertrag
local function dropSameOffers(new)
    for _, id in ipairs({unpack(AK.book.order)}) do
        local c = AK.getContract(id)
        if c.kind == "delivery" and not c.shared and c.state == "offer" and c.customer == new.customer
            and c.delivery.fillType == new.delivery.fillType then
            AK.dropOffer(c)
        end
    end
end

---Praemie in % und Monate Frist, wenn jetzt angenommen wird
local function getTerms(c)
    local months = AK.cfg(c.tier == "small" and "deliveryMonthsSmall" or "deliveryMonths")
    if c.shared then
        return AK.cfg("sharedDeliveryPremium"), months
    end
    return AK.cfg("deliveryPremium" .. trade.getLevel(c.forFarmId, c.customer)), months + AK.getRepExtraMonths(c.forFarmId, c.customer)
end

---Solange der Vertrag nur ein Angebot ist, folgen Praemie und Frist dem Ruf und dem Monat. So gilt beim Annehmen genau, was da steht.
---Gibt zurueck, ob sich etwas geaendert hat.
local function updateTerms(c)
    local d = c.delivery
    local percent, months = getTerms(c)
    -- Holz: das Spiel nennt einen Nennpreis, zahlt aber je nach Stamm weniger. Die Praemie rechnet darum mit einem
    -- vorsichtigen festen Wert.
    if d.fillType == WOOD then
        d.price = AK.cfg("woodPricePer1000") / 1000
    end
    -- erst auf ganze Euro: der Preis hat nach Speichern und Laden winzige Abweichungen
    local premium = AK.round100(math.floor(d.liters * d.price * percent / 100 + 0.5))
    local dueMonth = AK.cal.monthNo() + months
    if d.premiumPercent == percent and d.premium == premium and d.dueMonth == dueMonth then
        return false
    end
    d.premiumPercent, d.premium, d.dueMonth = percent, premium, dueMonth
    return true
end

---Menge fuer einen einzelnen Hof: der Ruf macht sie groesser, wer noch Neukunde ist, bekommt keine grosse
local function getLitersForFarm(ware, farmId, customer)
    local level = trade.getLevel(farmId, customer)
    local liters, max = ware.liters, AK.cfg("deliveryMaxLiters")
    if level >= 3 then
        liters = liters * AK.cfg("deliveryScale" .. level)
    end
    if not AK.canTakeTier(farmId, customer, "large") then
        max = AK.cfg("deliveryMediumLiters")
    end
    max = math.min(max, ware.stock or max)
    return math.min(liters, max)
end

local function getTier(liters)
    if liters <= AK.cfg("deliverySmallLiters") then
        return "small"
    end
    return liters <= AK.cfg("deliveryMediumLiters") and "medium" or "large"
end

local function buildOffer(stationInfo, price, ware, farmId)
    local customer = "station:" .. stationInfo.id
    local liters = farmId ~= nil and getLitersForFarm(ware, farmId, customer) or ware.liters
    liters = math.floor(liters / 1000 + 0.5) * 1000
    local c = {
        kind = "delivery", state = "offer", shared = farmId == nil, forFarmId = farmId or 0,
        customer = customer, customerName = stationInfo.name, tier = getTier(liters), payFactor = 1,
        offerUntil = AK.cal.monthNo() + AK.cfg("deliveryOfferMonths"),
        delivery = {stationId = stationInfo.id, x = stationInfo.x, z = stationInfo.z, fillType = ware.name, liters = liters, price = price}
    }
    updateTerms(c)
    return c
end

---Ein Angebot fuer eine dieser Waren anlegen, farmId = nil: fuer mehrere Hoefe. Gibt den Vertrag zurueck, nil = nichts Passendes
function trade.addOffer(wares, farmId)
    local stations = trade.getStations()
    for _, ware in ipairs(AK.shuffle(wares)) do
        local bestPrice, offers = 0, {}
        for _, s in ipairs(stations) do
            local price = s.owned and 0 or getPrice(s.station, ware.index)
            bestPrice = math.max(bestPrice, price)
            if price > 0 and not isTaken(farmId, s.id, ware.name) and not hasHarvest(s.station, ware.index, farmId) then
                -- verglichen wird der Preis der Stelle, im Vertrag steht bei Holz ein anderer (updateTerms)
                table.insert(offers, {c = buildOffer(s, price, ware, farmId), price = price})
            end
        end
        for _, offer in ipairs(AK.shuffle(offers)) do
            local c = offer.c
            -- nur Stellen, bei denen der Hof mit der Praemie nicht schlechter faehrt als mit dem besten Preis der Karte
            local d = c.delivery
            if d.premium > 0 and offer.price * (1 + d.premiumPercent / 100) >= bestPrice then
                AK.addContract(c)
                if c.shared then
                    dropSameOffers(c)
                end
                return c
            end
        end
    end
    return nil
end

---alle Hoefe, die es gibt
local function getFarmIds()
    local list = {}
    if g_farmManager ~= nil and g_farmManager.getFarms ~= nil then
        for _, farm in pairs(g_farmManager:getFarms()) do
            if farm.farmId ~= FarmManager.SPECTATOR_FARM_ID then
                table.insert(list, farm.farmId)
            end
        end
    end
    return list
end

local function countContracts(farmId, state)
    local n = 0
    for _, c in pairs(AK.book.contracts) do
        if c.kind == "delivery" and not c.shared and c.state == state and c.forFarmId == farmId then
            n = n + 1
        end
    end
    return n
end

---Hat der Hof schon ein Holzangebot oder einen laufenden Holzvertrag?
local function hasWood(farmId)
    for _, c in pairs(AK.book.contracts) do
        if c.kind == "delivery" and c.delivery.fillType == WOOD and c.forFarmId == farmId then
            return true
        end
    end
    return false
end

---Im Winterhalbjahr zuerst das Holz. Gibt zurueck, ob ein Angebot dazukam.
local function addWoodOffer(farmId)
    if not isWoodSeason() or hasWood(farmId) then
        return false
    end
    for _, ware in ipairs(trade.getWares(farmId)) do
        if ware.name == WOOD then
            return trade.addOffer({ware}, farmId) ~= nil
        end
    end
    return false
end

local function fillOffers()
    if not AK.cfg("enabled") or AK.book.broken or not AK.cfg("bookDelivery") then
        return
    end
    for _, farmId in ipairs(getFarmIds()) do
        local wanted = AK.cfg("offerDelivery")
        if wanted > 0 and AK.cal.isWinter(AK.cal.period()) then
            wanted = wanted + AK.cfg("winterExtraOffers")
        end
        local free = wanted - countContracts(farmId, "offer")
        -- auch wenn noch alle Plaetze mit Angeboten vom Vormonat belegt sind: sonst kaeme das Holz erst einen Monat spaeter
        if wanted > 0 and addWoodOffer(farmId) then
            free = free - 1
        end
        for _ = 1, free do
            if trade.addOffer(trade.getWares(farmId), farmId) == nil then
                break
            end
        end
    end
end

---------------------------------------------------------------------------------------------------
-- Ablauf
---------------------------------------------------------------------------------------------------

---Ende ohne Schuld des Hofs: die Praemie gibt es fuer den Teil, der schon geliefert ist
local function endEarly(c, reasonKey)
    local d = c.delivery
    d.premium = AK.round100(d.premium * d.delivered / d.liters)
    AK.closeContract(c, "ended", reasonKey)
end

---Ist die Menge erreicht? Dann mit Praemie abschliessen.
local function finishIfFull(c)
    local d = c.delivery
    if d.delivered < d.liters - TOLERANCE then
        return false
    end
    d.delivered = d.liters
    AK.closeContract(c, "done", "")
    return true
end

---War seit dem Monat nach dem Annehmen jemand von den beteiligten Hoefen da?
local function wasSomeoneOnline(c)
    local from, to = c.acceptedMonth + 1, c.delivery.dueMonth
    if not c.shared then
        return AK.farmWasOnline(c.farmId, from, to)
    end
    for _, party in ipairs(c.parties) do
        if AK.farmWasOnline(party.farmId, from, to) then
            return true
        end
    end
    return false
end

local function isOfferValid(c, stationInfo)
    if not AK.cfg("enabled") or not AK.cfg("bookDelivery") or (c.shared and not AK.cfg("bookShared")) then
        return false
    elseif c.offerUntil < AK.cal.monthNo() or stationInfo == nil or stationInfo.owned then
        return false
    end
    local index = g_fillTypeManager:getFillTypeIndexByName(c.delivery.fillType)
    local farmId = not c.shared and c.forFarmId or nil
    return index ~= nil and getPrice(stationInfo.station, index) > 0 and not hasHarvest(stationInfo.station, index, farmId)
        and (farmId == nil or trade.roleAllowsSale(farmId, index))
end

---jede Spielstunde und nach jedem Monatswechsel
local function check(c)
    local d = c.delivery
    local stationInfo = trade.getStation(d.stationId)
    if c.state == "offer" then
        if not isOfferValid(c, stationInfo) then
            AK.dropOffer(c)
        end
    elseif c.state == "active" then
        if finishIfFull(c) then
            return
        elseif stationInfo == nil then
            endEarly(c, "akb_reason_station")
        elseif stationInfo.owned then
            endEarly(c, "akb_reason_stationOwned")
        elseif d.dueMonth < AK.cal.monthNo() then
            if wasSomeoneOnline(c) then
                AK.closeContract(c, "missed", "")
            else
                endEarly(c, "akb_reason_away")
            end
        end
    end
end

---Bringt ein Hof dieses Vertrags die Ware hier gerade fuer einen Ernteauftrag? Die Seite warnt dann.
local function isHarvestRunning(c)
    local stationInfo = trade.getStation(c.delivery.stationId)
    local index = g_fillTypeManager:getFillTypeIndexByName(c.delivery.fillType)
    if stationInfo == nil or index == nil then
        return false
    end
    for _, farm in ipairs(c.shared and c.parties or {c}) do
        if hasHarvest(stationInfo.station, index, farm.farmId) then
            return true
        end
    end
    return false
end

---jede Sekunde: was seit der letzten Sekunde verkauft wurde
local function updateProgress(c)
    local d, news = c.delivery, progress[c.id]
    progress[c.id] = nil
    if finishIfFull(c) then
        return
    end
    local harvest = isHarvestRunning(c)
    if news ~= nil or d.harvest ~= harvest then
        d.harvest = harvest
        AK.touchProgress(c)
        if news == "half" then
            trade.notifyParties(c, "akb_farm_deliveryHalf", c.customerName)
        end
    end
end

---Meldung an alle beteiligten Hoefe
function trade.notifyParties(c, textKey, ...)
    if not c.shared then
        AK.notifyFarm(c.farmId, textKey, ...)
        return
    end
    for _, party in ipairs(c.parties) do
        AK.notifyFarm(party.farmId, textKey, ...)
    end
end

AK.registerModule("lieferungen", {
    onLoaded = function()
        progress = {}
        fillDue = true
    end,
    onHour = function()
        fillDue = true
    end,
    onSecond = function()
        if g_server == nil then
            return
        end
        if fillDue and not AK.isFieldStateOld() then
            fillDue = false
            trade.fillSharedOffers()
            fillOffers()
        end
        for _, id in ipairs({unpack(AK.book.order)}) do
            local c = AK.getContract(id)
            if c ~= nil and c.kind == "delivery" then
                if c.state == "offer" then
                    if updateTerms(c) then
                        AK.touch(c)
                    end
                elseif c.state == "active" then
                    updateProgress(c)
                end
            end
        end
    end,
    onMonth = function()
        for _, wares in pairs(AK.book.sold) do
            for name, s in pairs(wares) do
                s.month0, s.month1, s.month2 = 0, s.month0, s.month1
                if s.month1 + s.month2 == 0 then
                    wares[name] = nil
                end
            end
        end
    end,
    onContractClosed = function(c, state)
        if c.kind == "delivery" and not c.shared and state == "done" then
            AK.notifyFarm(c.farmId, "akb_farm_delivered", g_i18n:formatNumber(c.delivery.liters, 0), trade.getWareTitle(c),
                c.customerName, "$" .. c.bonus)
        end
    end,
    onFarmDeleted = function(farmId)
        AK.book.sold[farmId] = nil
        for _, id in ipairs({unpack(AK.book.order)}) do
            local c = AK.getContract(id)
            if c ~= nil and c.kind == "delivery" and not c.shared and c.forFarmId == farmId then
                if c.state == "offer" then
                    AK.dropOffer(c)
                else
                    endEarly(c, "akb_reason_farm")
                end
            end
        end
    end
})

---------------------------------------------------------------------------------------------------
-- Knoepfe und Summen
---------------------------------------------------------------------------------------------------

local function getAcceptButton(c, farmId)
    local index = g_fillTypeManager:getFillTypeIndexByName(c.delivery.fillType)
    local running = countContracts(farmId, "active")
    local allowed, missing = AK.canTakeTier(farmId, c.customer, c.tier)
    if index == nil or not trade.roleAllowsSale(farmId, index) then
        return {id = "accept", arg = 0, off = "akb_off_role"}
    elseif not allowed then
        local off, offArgs = AK.getRepOff(c.customerName, missing)
        return {id = "accept", arg = 0, off = off, offArgs = offArgs}
    elseif running >= AK.cfg("maxActiveDeliveries") then
        return {id = "accept", arg = 0, off = "akb_off_limit", offArgs = {running}}
    end
    return {id = "accept", arg = 0}
end

local function getJoinButton(c, farmId)
    local index = g_fillTypeManager:getFillTypeIndexByName(c.delivery.fillType)
    if index == nil or not trade.roleAllowsSale(farmId, index) then
        return {id = "join", arg = 0, off = "akb_off_role"}
    end
    return {id = "join", arg = 0}
end

AK.registerKind("delivery", {
    getActions = function(c, farmId)
        local open = c.state == "offer" or c.state == "active"
        if not open or farmId == FarmManager.SPECTATOR_FARM_ID then
            return {}
        elseif c.shared and trade.getParty(c, farmId) == nil then
            return {getJoinButton(c, farmId)}
        elseif c.forFarmId == farmId and c.state == "offer" then
            return {getAcceptButton(c, farmId)}
        elseif c.shared or c.farmId == farmId then
            return {{id = "cancel", arg = 0}}
        end
        return {}
    end,

    ---bonus ist die Praemie, bei mehreren Hoefen die ganze (AK.splitBonus teilt sie auf)
    sums = function(c, farmId)
        local d = c.delivery
        local open = c.state == "offer" or c.state == "active"
        return {fixed = 0, optional = 0, bonus = d.premium, bonusPercent = d.premiumPercent, total = d.premium, lease = 0,
            paid = c.bonus, open = open and d.premium or 0}
    end,

    ---Der Hof kuendigt. Bei mehreren Hoefen geht nur er: seine Liter bleiben gezaehlt, sein Anteil der Praemie faellt den anderen zu.
    cancel = function(c, farmId, playerName)
        -- alles geliefert, nur noch nicht gemeldet: erfuellt statt gekuendigt
        if finishIfFull(c) then
            return true, "akb_ok_settled", {"$" .. (c.shared and trade.getParty(c, farmId).share or c.bonus)}
        end
        AK.notifyFarm(farmId, "akb_farm_cancelled", playerName, trade.getTitle(c))
        if c.shared and #c.parties > 1 then
            trade.removeParty(c, farmId)
            trade.addResult(farmId, c, false)
        else
            AK.closeContract(c, "cancelled", "")
        end
        return true, "akb_ok_cancelled", {}
    end,

    onHour = check,
    onMonth = check
})

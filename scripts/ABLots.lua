-- FS25_Auftragsketten - Auftragsbuch: das Anbaujahr. Marktbericht (Jahreswert je Frucht) und Lose (Festpreis fuer ausgeloste Fruechte)
--
-- Im Januar bekommt jede Feldfrucht ihren Jahreswert zwischen -marketSpread und +marketSpread Prozent. Er wirkt auf jeden Verkauf.
-- Fuer Fruechte, die im Herbst gesaet werden, steht der Wert des naechsten Jahres schon im Juli fest: so weiss man es vor der Aussaat.
-- Dazu werden im Januar (Fruehjahrssaat) und im Juli (Herbstsaat) Fruechte ausgelost. Ein Hof nimmt eins der Lose, baut die Frucht an und
-- bekommt an jeder Verkaufsstelle den Festpreis. Zahlt der Handel mehr, bekommt er mehr. Strafen gibt es nicht.
--
-- Gezogen wird blind: Konto, Verkaeufe und Felder der Hoefe spielen keine Rolle. Bei den Losen zaehlt nur, welche Frucht zuletzt dran war.
--
-- Die Anbauzusage (Feld quality) ist eine Spielart des Loses fuer ein bestimmtes eigenes Feld: fester Preis, dazu ein Guetezuschlag, wenn
-- das Feld bis zur Ernte so bestellt war wie verlangt. Der Winterkunde ist ein Liefervertrag, der erst ab Dezember zaehlt (ABDelivery.lua).
-- Je Ernte gibt es nur eine Zusage.

local AK = Auftragsketten
local trade = AK.trade
AK.lots = {}
local lots = AK.lots

AK.registerDefaults({
    marketReport = true,        -- Jahreswerte an oder aus
    marketSpread = 15,          -- Prozent nach oben und unten
    marketPeakMax = 1.25,       -- hoechster Saisonfaktor des Spiels (Soja hat 1,59, Mais 1,33): sonst lohnt mit einem grossen Silo immer dasselbe
    bookLots = true,            -- Lose an oder aus
    lotOffers = 3,              -- Lose je Ziehung, aber immer weniger als Fruechte zur Wahl stehen
    lotPerFarm = 1,             -- so viele nimmt ein Hof je Ziehung
    lotSecondHa = 15,           -- ab so viel eigenem Acker eins mehr
    lotHa = 3,                  -- Menge: Ernte von so viel Flaeche ...
    lotOwnShare = 0.3,          -- ... oder von diesem Anteil des eigenen Ackers, wenn das mehr ist
    lotPriceMin = 1.10,         -- Festpreis, gemessen am besten Monat des Jahres
    lotPriceMax = 1.2,
    lotMonthsAfter = 6,         -- so viele Monate nach der Erntezeit darf noch verkauft werden
    lotSpecialWeight = 0.34,    -- Kartoffeln, Rueben und Gemuese brauchen eigene Maschinen: seltener
    bookGrowing = true,         -- Anbauzusagen mit Guete
    growingBonusMin = 8,        -- Guetezuschlag in %, wenn alle Bedingungen erfuellt sind
    growingBonusMax = 12,
    bookWinter = true,          -- Winterkunde
    winterPremiumMin = 10,      -- Zuschlag des Winterkunden in %
    winterPremiumMax = 15,
    winterMaxLiters = 100000    -- hoechstens eine Silofuellung
})
for _, name in ipairs({"marketPeakMax", "lotOwnShare", "lotPriceMin", "lotPriceMax", "lotSpecialWeight"}) do
    AK.FLOAT_KEYS[name] = true
end

local JANUARY, JULY = 11, 5             -- Monate des Spiels: 1 = Maerz
local SPRING_MONTHS, AUTUMN_MONTHS = 6, 5   -- so weit vor der Ziehung aus zaehlt eine Saatzeit
local CARE = 1.6                        -- Ertrag eines ordentlich gepflegten Felds gegen den Grundwert des Spiels
local TOLERANCE = 1                     -- Liter, die am Ende fehlen duerfen (Rundung beim Abladen)
local NO_LOTS = {GRASS = true, MEADOW = true, OILSEEDRADISH = true, POPLAR = true, GRAPE = true, OLIVE = true, RICE = true,
    RICELONGGRAIN = true, SUGARCANE = true, COTTON = true}
local SIMPLE = {WHEAT = true, BARLEY = true, OAT = true, CANOLA = true, SORGHUM = true, MAIZE = true, SOYBEAN = true, SUNFLOWER = true}

---------------------------------------------------------------------------------------------------
-- Fruechte
---------------------------------------------------------------------------------------------------

---Kauft eine Verkaufsstelle, die keinem Hof gehoert, diese Ware?
local function isSellable(index)
    for _, s in ipairs(trade.getStations()) do
        if not s.owned and s.station.acceptedFillTypes ~= nil and s.station.acceptedFillTypes[index] then
            return true
        end
    end
    return false
end

---Feldfruechte dieser Karte mit Preis und Verkaufsstelle: Liste {name, desc, fillType, index}, nach Name sortiert
function lots.getCrops()
    local list = {}
    for _, desc in ipairs(g_fruitTypeManager:getFruitTypes()) do
        local ft = not NO_LOTS[desc.name] and g_fruitTypeManager:getFillTypeByFruitTypeIndex(desc.index) or nil
        if ft ~= nil and (ft.pricePerLiter or 0) > 0 and (desc.literPerSqm or 0) > 0 and isSellable(ft.index) then
            table.insert(list, {name = ft.name, desc = desc, fillType = ft, index = ft.index})
        end
    end
    table.sort(list, function(a, b) return a.name < b.name end)
    return list
end

---erster und letzter Monat (wie weit weg, 0 = jetzt) einer Saatzeit in den naechsten count Monaten; nil = keine
local function getSowSpan(desc, period, count)
    local first, last = nil, nil
    for i = 0, count - 1 do
        if AK.cal.canSow(desc, (period - 1 + i) % 12 + 1) then
            first, last = first or i, i
        elseif first ~= nil then
            break
        end
    end
    return first, last
end

---------------------------------------------------------------------------------------------------
-- Marktbericht
---------------------------------------------------------------------------------------------------

local factors = nil     -- Server: Nummer der Ware -> Faktor, nil = neu aus dem Buch bilden

local function roll()
    local spread = AK.cfg("marketSpread")
    return math.random(-spread, spread)
end

local function buildFactors()
    factors = {}
    if AK.cfg("marketReport") then
        for name, percent in pairs(AK.book.market) do
            local index = g_fillTypeManager:getFillTypeIndexByName(name)
            if index ~= nil and percent ~= 0 then
                factors[index] = 1 + percent / 100
            end
        end
    end
end

---Wird diese Frucht im Herbst gesaet, also nach dem Juli und vor dem Januar?
local function isAutumnCrop(crop)
    return getSowSpan(crop.desc, JULY, AUTUMN_MONTHS) ~= nil and getSowSpan(crop.desc, JANUARY, SPRING_MONTHS) == nil
end

---Januar: neue Werte. Was im Juli schon angekuendigt war, gilt jetzt.
local function startYear()
    local book = AK.book
    local market = {}
    for _, crop in ipairs(lots.getCrops()) do
        market[crop.name] = book.marketNext[crop.name] or roll()
    end
    book.market, book.marketNext = market, {}
    book.marketSince = AK.cal.monthNo() + 1
    factors = nil
end

---Juli: Werte des naechsten Jahres fuer die Herbstsaat
local function announceAutumn()
    for _, crop in ipairs(lots.getCrops()) do
        if isAutumnCrop(crop) then
            AK.book.marketNext[crop.name] = AK.book.marketNext[crop.name] or roll()
        end
    end
end

---Prozent einer Ware in diesem (next = im naechsten) Jahr; nil = nicht im Bericht
function lots.getPercent(name, next)
    if not AK.cfg("marketReport") then
        return nil
    end
    return (next and AK.book.marketNext or AK.book.market)[name]
end

-- Den Preis rechnet der Server, die Mitspieler bekommen ihn vom Spiel (alle 30 Sekunden, gemessen am 24.12.2026).
AK.hookOverwrite(SellingStation, "getEffectiveFillTypePrice", function(station, superFunc, fillTypeIndex, ...)
    local price = superFunc(station, fillTypeIndex, ...)
    if g_server == nil or not AK.isInitialized or type(price) ~= "number" then
        return price
    end
    if factors == nil then
        buildFactors()
    end
    return price * (factors[fillTypeIndex] or 1)
end, "SellingStation.getEffectiveFillTypePrice")

---Preisspitzen des Spiels kappen, bei Server und Mitspielern gleich. Die Werte des Spiels bleiben gemerkt.
local original = {}     -- Ware -> Faktoren, wie das Spiel sie geladen hat

local function capSeason()
    if not AK.cfg("marketReport") and next(original) == nil then
        return
    end
    local max = AK.cfg("marketPeakMax")
    for _, crop in ipairs(lots.getCrops()) do
        local economy = crop.fillType.economy
        if type(economy) == "table" and type(economy.factors) == "table" then
            original[crop.fillType] = original[crop.fillType] or {unpack(economy.factors)}
            for i, f in ipairs(original[crop.fillType]) do
                economy.factors[i] = AK.cfg("marketReport") and math.min(f, max) or f
            end
        end
    end
end

---hoechster Saisonfaktor einer Ware
local function getPeak(fillType)
    local peak = 1
    for _, f in ipairs(type(fillType.economy) == "table" and fillType.economy.factors or {}) do
        peak = math.max(peak, f)
    end
    return peak
end

---------------------------------------------------------------------------------------------------
-- Ziehung
---------------------------------------------------------------------------------------------------

---Festpreis je Liter: ueber dem besten Monat des Jahres, unabhaengig vom Marktbericht
local function rollPrice(crop)
    local lo, hi = AK.cfg("lotPriceMin"), AK.cfg("lotPriceMax")
    local factor = lo + math.random() * (hi - lo)
    local price = crop.fillType.pricePerLiter * EconomyManager.getPriceMultiplier(crop.index) * getPeak(crop.fillType) * factor
    return math.floor(price * 1000 / 5 + 0.5) * 5 / 1000, math.floor((factor - 1) * 100 + 0.5)
end

---Die am laengsten nicht gezogenen zuerst, bei Gleichstand entscheidet der Zufall. Seltene zaehlen je Ziehung mehrfach.
local function sortByLuck(crops)
    local rank = {}
    for _, crop in ipairs(crops) do
        local weight = SIMPLE[crop.name] and 1 or AK.cfg("lotSpecialWeight")
        rank[crop] = ((AK.book.lotDrawn[crop.name] or 0) + math.random()) / math.max(weight, 0.01)
    end
    table.sort(crops, function(a, b) return rank[a] < rank[b] end)
    return crops
end

local function dropLots()
    for _, id in ipairs({unpack(AK.book.order)}) do
        local c = AK.getContract(id)
        if c.kind == "lot" and c.state == "offer" and lots.getQuality(c) == nil then
            AK.dropOffer(c)
        end
    end
end

---Neue Lose fuer alle Saatzeiten der naechsten count Monate. Gibt die Vertraege zurueck.
local function draw(count)
    local month, period = AK.cal.monthNo(), AK.cal.period()
    local crops = {}
    for _, crop in ipairs(lots.getCrops()) do
        crop.first, crop.last = getSowSpan(crop.desc, period, count)
        if crop.first ~= nil then
            table.insert(crops, crop)
        end
    end
    dropLots()
    local list = {}
    -- eine Frucht bleibt immer draussen, sonst waere es keine Auslosung
    for i = 1, math.min(AK.cfg("lotOffers"), math.max(1, #crops - 1), #crops) do
        local crop = sortByLuck(crops)[1]
        table.remove(crops, 1)
        AK.book.lotDrawn[crop.name] = (AK.book.lotDrawn[crop.name] or 0) + 1
        local price, percent = rollPrice(crop)
        local sowPeriod = (period - 1 + crop.last) % 12 + 1
        local ripe, open = AK.cal.ripeWindow(crop.desc, sowPeriod)
        local harvest = month + crop.last + (ripe or 6)
        list[i] = {
            kind = "lot", state = "offer", customer = "", customerName = "", payFactor = 1, tier = "small", fruit = crop.desc.name,
            offerUntil = month + crop.last,
            lot = {fillType = crop.name, price = price, percent = percent, draw = month, sowFrom = month + crop.first, sowTo = month + crop.last,
                harvest = harvest, dueMonth = harvest + math.min(open or 1, 3) - 1 + AK.cfg("lotMonthsAfter")}
        }
        AK.addContract(list[i])
    end
    return list
end

---------------------------------------------------------------------------------------------------
-- Menge und Regeln je Hof (bei Server und Mitspielern gleich)
---------------------------------------------------------------------------------------------------

local ownArea = {}      -- farmId -> {time, ha}

---eigener Acker eines Hofs in Hektar
function lots.getOwnArea(farmId)
    local e = ownArea[farmId]
    if e == nil or g_time - e.time > 5000 or g_time < e.time then
        local ha = 0
        for _, field in pairs(g_fieldManager.fields) do
            if field.farmland ~= nil and g_farmlandManager:getFarmlandOwner(field.farmland.id) == farmId then
                ha = ha + AK.getAreaOfField(field)
            end
        end
        e = {time = g_time, ha = ha}
        ownArea[farmId] = e
    end
    return e.ha
end

---So viel darf der Hof zum Festpreis verkaufen
function lots.getLiters(c, farmId)
    if c.state ~= "offer" or c.lot.liters > 0 then      -- Anbauzusage: die Menge steht fest
        return c.lot.liters
    end
    local desc = g_fruitTypeManager:getFruitTypeByName(c.fruit)
    local ha = math.max(AK.cfg("lotHa"), lots.getOwnArea(farmId) * AK.cfg("lotOwnShare"))
    return math.max(1, math.floor(ha * 10000 * (desc ~= nil and desc.literPerSqm or 0) * CARE / 1000 + 0.5)) * 1000
end

---Anbauflaeche in Hektar, die man fuer so viele Liter etwa braucht; nil = unbekannt
function lots.getAreaFor(c, liters)
    local desc = g_fruitTypeManager:getFruitTypeByName(c.fruit)
    local perHa = desc ~= nil and (desc.literPerSqm or 0) * 10000 * CARE or 0
    return perHa > 0 and liters / perHa or nil
end

---Lose dieser Ziehung, die der Hof schon hat. Ein zurueckgegebenes zaehlt nicht, solange nichts verkauft war.
local function countTaken(farmId, drawMonth)
    local n = 0
    for _, c in pairs(AK.book.contracts) do
        if c.kind == "lot" and c.state == "active" and c.farmId == farmId and c.lot.draw == drawMonth and lots.getQuality(c) == nil then
            n = n + 1
        end
    end
    for _, c in ipairs(AK.book.history[farmId] or {}) do
        if c.kind == "lot" and c.lot.draw == drawMonth and c.lot.delivered > 0 and lots.getQuality(c) == nil then
            n = n + 1
        end
    end
    return n
end

function lots.getLimit(farmId)
    return AK.cfg("lotPerFarm") + (lots.getOwnArea(farmId) >= AK.cfg("lotSecondHa") and 1 or 0)
end

function lots.has(farmId, offer)
    for _, c in pairs(AK.book.contracts) do
        if c.kind == "lot" and c.state == "active" and c.farmId == farmId and c.lot.draw == offer.lot.draw and c.lot.fillType == offer.lot.fillType
            and lots.getQuality(c) == nil then   -- die Anbauzusage hat in draw ihr Feld, keine Ziehung
            return true
        end
    end
    return false
end

---------------------------------------------------------------------------------------------------
-- Anbauzusage mit Guete
---------------------------------------------------------------------------------------------------

local CONDITIONS = {"limed", "weedfree", "fertilized"}
local FULL_SPRAY = 2            -- sprayLevel des Spiels bei voll geduengt

---Guete einer Anbauzusage: {field, need = {..}, pct, ok = {name = true}, checked, seen}; nil = normales Los.
---Im Vertrag steht sie als eine Zahl: quality = pct + 32 * Bedingungen + 256 * erfuellt + 2048 * gemessen + 4096 * gewachsen gesehen,
---das Feld steht in lot.draw (eine Ziehung hat die Anbauzusage nicht).
function lots.getQuality(c)
    local code = math.floor(tonumber(c.quality) or 0)
    if c.kind ~= "lot" or code <= 0 then
        return nil
    end
    local q = {need = {}, ok = {}, checked = math.floor(code / 2048) % 2 == 1, seen = math.floor(code / 4096) % 2 == 1,
        field = c.lot.draw, pct = code % 32}
    for i, name in ipairs(CONDITIONS) do
        local bit = 2 ^ (i - 1)
        if math.floor(code / 32 / bit) % 2 == 1 then
            table.insert(q.need, name)
        end
        if math.floor(code / 256 / bit) % 2 == 1 then
            q.ok[name] = true
        end
    end
    return q
end

---Bitmaske der genannten Bedingungen
local function maskOf(names)
    local mask = 0
    for i, name in ipairs(CONDITIONS) do
        for _, wanted in ipairs(names) do
            if wanted == name then
                mask = mask + 2 ^ (i - 1)
                break
            end
        end
    end
    return mask
end

---Zustand eines Felds fuer die Guete: {limed, weedfree, fertilized}, alles false = nicht lesbar
function lots.checkQuality(field)
    local result = {limed = false, weedfree = false, fertilized = false}
    local ok, state = pcall(AK.getFieldCrop, field)
    if ok and state ~= nil then
        result.limed = (tonumber(state.limeLevel) or 0) > 0
        result.weedfree = tonumber(state.weedState) == 0
        result.fertilized = (tonumber(state.sprayLevel) or 0) >= FULL_SPRAY
    end
    return result
end

local function isOwnField(field, farmId)
    return field.farmland ~= nil and g_farmlandManager ~= nil and g_farmlandManager:getFarmlandOwner(field.farmland.id) == farmId
end

---Server: die Bedingungen einmal messen, sobald die Frucht reif ist. Abgeerntet zaehlt, wenn sie vorher wachsend gesehen wurde
---(sonst koennten es die Stoppeln vom Vorjahr sein) oder die Erntezeit da ist.
local function measure(c)
    local q = lots.getQuality(c)
    if q == nil or q.checked then
        return q
    end
    local field = AK.getFieldById(q.field)
    if field == nil or not isOwnField(field, c.farmId) then
        return q
    end
    local state, desc = AK.getFieldCrop(field)
    if desc == nil or desc.name ~= c.fruit then
        return q
    end
    local isCut = desc:getIsCut(state.growthState)
    if not AK.cal.isRipe(desc, state.growthState) and not (isCut and (q.seen or AK.cal.monthNo() >= c.lot.harvest)) then
        if not q.seen and not isCut and (state.growthState or 0) > 0 then
            c.quality = math.floor(c.quality) + 4096
            AK.touch(c)
        end
        return lots.getQuality(c)
    end
    local found, met = lots.checkQuality(field), {}
    for _, name in ipairs(q.need) do
        if found[name] then
            table.insert(met, name)
        end
    end
    c.quality = math.floor(c.quality) + 256 * maskOf(met) + 2048
    AK.touch(c)
    return lots.getQuality(c)
end

---Zaehlt ein Verkauf jetzt? Die Anbauzusage gilt der Ernte dieses Felds: Lagerware davor zaehlt nicht (sonst waere der Zuschlag weg).
---Ab der geschaetzten Erntezeit zaehlt sie auch ohne Messung, dann ohne Zuschlag.
local function isHarvested(c)
    local q = measure(c)
    return q == nil or q.checked or AK.cal.monthNo() >= c.lot.harvest
end

---Guetezuschlag in Euro je Liter: jede erfuellte Bedingung zaehlt ihren Teil
local function qualityPerLiter(c)
    local q = lots.getQuality(c)
    if q == nil or not q.checked or #q.need == 0 then
        return 0
    end
    local met = 0
    for _, name in ipairs(q.need) do
        met = met + (q.ok[name] and 1 or 0)
    end
    return c.lot.price * q.pct / 100 * met / #q.need
end

---Los, Anbauzusage oder Winterkunde auf diese Ware
local function isZusage(c, fillTypeName)
    return c.kind == "lot" and c.lot.fillType == fillTypeName
        or c.kind == "delivery" and c.delivery.fillType == fillTypeName and (tonumber(c.notBefore) or 0) > 0
end

---Hat der Hof fuer diese Ware schon eine Zusage? Je Ernte gibt es nur eine. activeOnly: nur angenommene, sonst auch offene Angebote
function lots.hasZusage(farmId, fillTypeName, activeOnly)
    for _, c in pairs(AK.book.contracts) do
        local own = c.state == "active" and c.farmId == farmId or not activeOnly and c.state == "offer" and c.forFarmId == farmId
        if own and isZusage(c, fillTypeName) then
            return true
        end
    end
    return false
end

---Eine Zusage ist angenommen: die anderen Angebote dieses Hofs auf dieselbe Ware fallen weg
local function dropOtherZusagen(farmId, fillTypeName)
    for _, id in ipairs({unpack(AK.book.order)}) do
        local c = AK.getContract(id)
        if c.state == "offer" and c.forFarmId == farmId and isZusage(c, fillTypeName) then
            AK.dropOffer(c)
        end
    end
end

---laufende und angebotene Anbauzusagen eines Hofs
local function countGrowing(farmId)
    local n = 0
    for _, c in pairs(AK.book.contracts) do
        if c.kind == "lot" and lots.getQuality(c) ~= nil
            and (c.state == "active" and c.farmId == farmId or c.state == "offer" and c.forFarmId == farmId) then
            n = n + 1
        end
    end
    return n
end

---Frucht, die jung auf dem Feld steht; nil = keine
local function getYoungFruit(field)
    local state, desc = AK.getFieldCrop(field)
    if desc == nil or (state.growthState or 0) <= 0 or desc:getIsHarvestReady(state.growthState) or desc:getIsCut(state.growthState)
        or desc:getIsWithered(state.growthState) then
        return nil, false
    end
    return desc, true
end

---Fruechte, die hier zugesagt werden koennen: die junge auf dem Feld, sonst alle, die bald gesaet werden
local function getGrowingCrops(field)
    local young = getYoungFruit(field)
    local state, desc = AK.getFieldCrop(field)
    if desc ~= nil and desc:getIsHarvestReady(state.growthState) then
        return {}, false
    end
    local list, period = {}, AK.cal.period()
    for _, crop in ipairs(lots.getCrops()) do
        if young ~= nil then
            if crop.desc == young then
                table.insert(list, crop)
            end
        else
            crop.first, crop.last = getSowSpan(crop.desc, period, 3)
            if crop.first ~= nil then
                table.insert(list, crop)
            end
        end
    end
    return list, young ~= nil
end

---Guete der Zusage: die verlangten Zustaende, sonst zwei zufaellige
local function pickConditions(quality)
    local need = {}
    if type(quality) == "string" then
        for name in quality:gmatch("%a+") do
            table.insert(need, name)
        end
    elseif type(quality) == "table" then
        need = quality
    end
    if #need == 0 then
        need = AK.shuffle({unpack(CONDITIONS)})
        need[3] = nil
    end
    return need
end

---Server: Anbauzusage fuer ein eigenes Feld anbieten. fruit = Name der Frucht oder nil; nil = geht gerade nicht
function lots.makeGrowing(farmId, fieldId, fruit, quality)
    if g_server == nil or not AK.cfg("bookGrowing") then
        return nil
    end
    local field = AK.getFieldById(fieldId)
    if field == nil or not isOwnField(field, farmId) then
        return nil
    end
    local crops, young = getGrowingCrops(field)
    local choice = nil
    for _, crop in ipairs(crops) do
        if (fruit == nil or crop.name == fruit) and not lots.hasZusage(farmId, crop.name) then
            local used = AK.book.lotDrawn["akfeld.zf." .. crop.name] or 0
            if choice == nil or used < choice.used or used == choice.used and math.random() < 0.5 then
                choice = {crop = crop, used = used}
            end
        end
    end
    if choice == nil then
        return nil
    end
    local crop, month, period = choice.crop, AK.cal.monthNo(), AK.cal.period()
    local sowFrom, sowTo, after, open = month, month, nil, nil
    if young then
        local state = AK.getFieldCrop(field)
        after, open = AK.cal.ripeWindow(crop.desc, period, state.growthState)
    else
        sowFrom, sowTo = month + crop.first, month + crop.last
        after, open = AK.cal.ripeWindow(crop.desc, (period - 1 + crop.last) % 12 + 1)
    end
    local harvest = (young and month or sowTo) + (after or 6)
    local price, percent = rollPrice(crop)
    local liters = math.max(1, math.floor(AK.getAreaOfField(field) * 10000 * crop.desc.literPerSqm * CARE / 1000 + 0.5)) * 1000
    local family = AK.getFamily(crop.name)
    local customer = crop.name == "OAT" and "pferd" or family ~= nil and family.id or "korn"
    local c = {
        kind = "lot", state = "offer", forFarmId = farmId, customer = "", customerName = AK.getFamilyCustomerName(customer),
        payFactor = 1, tier = "small", fruit = crop.desc.name, revier = "acker", offerUntil = math.max(sowTo, month + 1),
        quality = math.random(AK.cfg("growingBonusMin"), AK.cfg("growingBonusMax")) + 32 * maskOf(pickConditions(quality)),
        lot = {fillType = crop.name, price = price, percent = percent, draw = fieldId, sowFrom = sowFrom, sowTo = sowTo,
            harvest = harvest, dueMonth = harvest + math.min(open or 1, 3) - 1 + AK.cfg("lotMonthsAfter"), liters = liters,
            delivered = 0, topUp = 0}
    }
    if young then
        c.quality = c.quality + 4096
    end
    AK.book.lotDrawn["akfeld.zf." .. crop.name] = choice.used + 1
    AK.addContract(c)
    return c
end

---jeden Monat je Hof hoechstens ein neues Angebot, mehr als eins (bei viel Acker zwei) gleichzeitig nie
function lots.updateGrowing()
    if not AK.cfg("bookGrowing") then
        return
    end
    for _, farm in pairs(g_farmManager:getFarms()) do
        local farmId = farm.farmId
        local key = "akfeld.z." .. farmId
        local limit = farmId ~= FarmManager.SPECTATOR_FARM_ID and AK.book.lotDrawn[key] ~= AK.cal.monthNo() + 1
            and 1 + (lots.getOwnArea(farmId) >= AK.cfg("lotSecondHa") and 1 or 0) or 0
        if countGrowing(farmId) < limit then
            local own = {}
            for _, field in pairs(g_fieldManager.fields) do
                if isOwnField(field, farmId) then
                    table.insert(own, field:getId())
                end
            end
            table.sort(own)
            for _, fieldId in ipairs(AK.shuffle(own)) do
                if lots.makeGrowing(farmId, fieldId) ~= nil then
                    AK.book.lotDrawn[key] = AK.cal.monthNo() + 1
                    break
                end
            end
        end
    end
end

---------------------------------------------------------------------------------------------------
-- Winterkunde: Ware erst im Winter liefern, mit Zuschlag (Liefervertrag aus ABDelivery.lua)
---------------------------------------------------------------------------------------------------

local DECEMBER = 10                 -- Monat des Spiels
local WINTER_FROM, WINTER_TO = 5, 9 -- angeboten wird von Juli bis November

local function getStationFor(fillTypeIndex)
    local best, bestPrice = nil, 0
    for _, s in ipairs(trade.getStations()) do
        if not s.owned and s.station.acceptedFillTypes ~= nil and s.station.acceptedFillTypes[fillTypeIndex] then
            local price = s.station:getEffectiveFillTypePrice(fillTypeIndex) or 0
            if price > bestPrice then
                best, bestPrice = s, price
            end
        end
    end
    return best, bestPrice
end

---Angebot bauen und ins Buch nehmen; false = geht fuer diese Ware nicht
local function offerWinter(farmId, ware)
    local station, price = getStationFor(ware.index)
    local liters = math.floor(math.min(ware.liters, AK.cfg("winterMaxLiters")) / 1000) * 1000
    if station == nil or liters <= 0 then
        return false
    end
    local notBefore = AK.cal.monthNo() + 1
    while AK.cal.periodOf(notBefore) ~= DECEMBER do
        notBefore = notBefore + 1
    end
    local pct = math.random(AK.cfg("winterPremiumMin"), AK.cfg("winterPremiumMax"))
    local family = AK.getFamily(ware.name)
    local offer = AK.delivery.makeOffer({
        fillType = ware.name, liters = liters, stationId = station.id, bonus = AK.round100(liters * price * pct / 100),
        customerName = AK.getFamilyCustomerName(family ~= nil and family.id or "korn"), months = 1,
        revier = "acker", notBefore = notBefore, farmId = farmId})
    if offer == nil then
        return false
    end
    return AK.delivery.addOffer(farmId, offer) ~= nil
end

---je Hof und Jahr ein Winterkunde, fuer eine Ware, die der Hof hat
function lots.updateWinter()
    local period = AK.cal.period()
    if not AK.cfg("bookWinter") or period < WINTER_FROM or period > WINTER_TO or AK.delivery == nil or AK.delivery.makeOffer == nil
        or AK.delivery.addOffer == nil then
        return
    end
    local crops = {}
    for _, crop in ipairs(lots.getCrops()) do
        crops[crop.name] = true
    end
    for _, farm in pairs(g_farmManager:getFarms()) do
        local farmId = farm.farmId
        local key = "akfeld.w." .. farmId
        local last = AK.book.lotDrawn[key]
        if farmId ~= FarmManager.SPECTATOR_FARM_ID and (last == nil or AK.cal.monthNo() + 1 - last >= 8) then
            local wares = trade.getWares(farmId)
            table.sort(wares, function(a, b) return a.name < b.name end)
            for _, ware in ipairs(AK.shuffle(wares)) do
                if crops[ware.name] and not lots.hasZusage(farmId, ware.name) then
                    local ok, done = pcall(offerWinter, farmId, ware)
                    if not ok then
                        AK.log("Fehler beim Winterkunden: %s", tostring(done))
                    elseif done then
                        AK.book.lotDrawn[key] = AK.cal.monthNo() + 1
                        break
                    end
                end
            end
        end
    end
end

---------------------------------------------------------------------------------------------------
-- Verkauf: der Aufschlag bis zum Festpreis
---------------------------------------------------------------------------------------------------

local topUps = {}       -- id -> Euro, seit der letzten Sekunde dazugekommen

---Server, vor AK.onSold: price = was der Handel fuer den Liter zahlt
function lots.onSold(farmId, fillTypeIndex, liters, price)
    local name = nil
    for _, c in pairs(AK.book.contracts) do
        if c.kind == "lot" and c.state == "active" and c.farmId == farmId then
            name = name or g_fillTypeManager:getFillTypeNameByIndex(fillTypeIndex)
            local left = c.lot.liters - c.lot.delivered
            if c.lot.fillType == name and left > 0 and isHarvested(c) then
                local counted = math.min(left, liters)
                c.lot.delivered = c.lot.delivered + counted
                topUps[c.id] = (topUps[c.id] or 0) + counted * (math.max(0, c.lot.price - (price or 0)) + qualityPerLiter(c))
                liters = liters - counted
                if liters <= 0 then
                    return
                end
            end
        end
    end
end

---gesammelten Aufschlag buchen; der Rest unter einem Euro bleibt stehen
local function payTopUp(c)
    local amount = topUps[c.id] or 0
    local euros = math.floor(amount)
    topUps[c.id] = amount - euros
    if euros > 0 then
        c.lot.topUp = c.lot.topUp + euros
        AK.pay(c.farmId, euros)
    end
end

local function close(c, state, reasonKey)
    payTopUp(c)
    topUps[c.id] = nil
    AK.closeContract(c, state, reasonKey)
end

local function check(c)
    local lot, now = c.lot, AK.cal.monthNo()
    if c.state == "offer" then
        local q = lots.getQuality(c)
        local field = q ~= nil and AK.getFieldById(q.field) or nil
        if not AK.cfg("enabled") or not AK.cfg(q ~= nil and "bookGrowing" or "bookLots") or c.offerUntil < now
            or q ~= nil and (field == nil or not isOwnField(field, c.forFarmId)) then
            AK.dropOffer(c)
        end
    elseif c.state == "active" then
        measure(c)
        if lot.delivered >= lot.liters - TOLERANCE then
            lot.delivered = lot.liters
            close(c, "done", "")
        elseif lot.dueMonth < now then
            close(c, "ended", "akb_reason_lotOver")
        end
    end
end

---------------------------------------------------------------------------------------------------
-- Anmeldung im Buch
---------------------------------------------------------------------------------------------------

AK.registerKind("lot", {
    getActions = function(c, farmId)
        if farmId == FarmManager.SPECTATOR_FARM_ID then
            return {}
        elseif c.state == "active" and c.farmId == farmId then
            return {{id = "cancel", arg = 0}}
        elseif c.state ~= "offer" then
            return {}
        elseif lots.getQuality(c) ~= nil then
            if c.forFarmId ~= farmId then
                return {}
            end
            return {{id = "accept", arg = 0, off = lots.hasZusage(farmId, c.lot.fillType, true) and "akb_off_lotHave" or nil}}
        elseif lots.has(farmId, c) or lots.hasZusage(farmId, c.lot.fillType, true) then
            return {{id = "accept", arg = 0, off = "akb_off_lotHave"}}
        elseif countTaken(farmId, c.lot.draw) >= lots.getLimit(farmId) then
            return {{id = "accept", arg = 0, off = "akb_off_lotLimit", offArgs = {lots.getLimit(farmId)}}}
        end
        return {{id = "accept", arg = 0}}
    end,

    ---bonus ist der Aufschlag, den es schon gab. Gezahlt wird er beim Verkauf, nicht beim Schliessen.
    sums = function(c, farmId)
        local total = math.floor(lots.getLiters(c, farmId) * c.lot.price + 0.5)
        local q = lots.getQuality(c)
        return {fixed = 0, optional = 0, bonus = 0, bonusPercent = 0, total = total, lease = 0, paid = c.lot.topUp, open = 0,
            quality = q ~= nil and math.floor(total * q.pct / 100 + 0.5) or 0}
    end,

    ---Das Angebot bleibt fuer die anderen Hoefe stehen, dieser Hof bekommt seinen eigenen Vertrag
    accept = function(c, farmId, playerName)
        if lots.getQuality(c) ~= nil then
            -- die Zusage gehoert schon diesem Hof: sie wird selbst zum Vertrag
            c.state, c.farmId, c.acceptedMonth, c.acceptedBy = "active", farmId, AK.cal.monthNo(), playerName
            AK.touch(c)
            dropOtherZusagen(farmId, c.lot.fillType)
            AK.notifyFarm(farmId, "akb_farm_lotTaken", playerName, lots.getTitle(c))
            return true, "akb_ok_lotTaken", {lots.getTitle(c)}
        end
        local lot = {}
        for k, v in pairs(c.lot) do
            lot[k] = v
        end
        lot.liters, lot.delivered, lot.topUp = lots.getLiters(c, farmId), 0, 0
        AK.addContract({kind = "lot", state = "active", farmId = farmId, forFarmId = farmId, customer = "", customerName = "", payFactor = 1,
            tier = "small", fruit = c.fruit, acceptedMonth = AK.cal.monthNo(), acceptedBy = playerName, lot = lot})
        dropOtherZusagen(farmId, lot.fillType)
        AK.notifyFarm(farmId, "akb_farm_lotTaken", playerName, lots.getTitle(c))
        return true, "akb_ok_lotTaken", {lots.getTitle(c)}
    end,

    cancel = function(c, farmId, playerName)
        AK.notifyFarm(farmId, "akb_farm_lotReturned", playerName, lots.getTitle(c))
        close(c, "cancelled", "")
        return true, "akb_ok_lotReturned", {}
    end,

    onHour = check,
    onMonth = check
})

function lots.getTitle(c)
    local index = g_fillTypeManager:getFillTypeIndexByName(c.lot.fillType)
    return index ~= nil and g_fillTypeManager:getFillTypeTitleByIndex(index) or c.lot.fillType
end

---Fruechte des Berichts ab limit Prozent (up) oder darunter, die staerksten zuerst: Liste {name, percent}
function lots.getMovers(market, up, limit)
    local list = {}
    for name, percent in pairs(market) do
        if up and percent >= limit or not up and percent <= -limit then
            table.insert(list, {name = name, percent = percent})
        end
    end
    table.sort(list, function(a, b)
        if a.percent ~= b.percent then
            return (a.percent > b.percent) == up
        end
        return a.name < b.name
    end)
    return list
end

local function joinTitles(list, count)
    local names = {}
    for i = 1, math.min(count, #list) do
        local index = g_fillTypeManager:getFillTypeIndexByName(list[i].name)
        names[i] = index ~= nil and g_fillTypeManager:getFillTypeTitleByIndex(index) or list[i].name
    end
    return #names > 0 and table.concat(names, ", ") or g_i18n:getText("akb_nothing")
end

local function notifyAll(key, ...)
    for _, farm in pairs(g_farmManager:getFarms()) do
        if farm.farmId ~= FarmManager.SPECTATOR_FARM_ID then
            AK.notifyFarm(farm.farmId, key, ...)
        end
    end
end

---eine Meldung fuer Bericht und Lose zusammen
local function announce(list, market)
    local names = {}
    for i, c in ipairs(list) do
        names[i] = lots.getTitle(c)
    end
    local drawn = #names > 0 and table.concat(names, ", ") or g_i18n:getText("akb_nothing")
    if AK.cfg("marketReport") then
        notifyAll(market == AK.book.marketNext and "akb_farm_marketNext" or "akb_farm_market", joinTitles(lots.getMovers(market, true, 5), 3),
            joinTitles(lots.getMovers(market, false, 5), 3), drawn)
    elseif #names > 0 then
        notifyAll("akb_farm_lots", drawn)
    end
end

local function isOn()
    return AK.cfg("enabled") and not AK.book.broken and (AK.cfg("marketReport") or AK.cfg("bookLots"))
end

local function drawIfOn(count)
    return AK.cfg("bookLots") and draw(count) or {}
end

---neues Buch, neuer Spielstand oder zum ersten Mal mit dieser Fassung
local function begin()
    startYear()
    local period = AK.cal.period()
    local isAutumn = period >= JULY and period < JANUARY
    if isAutumn then
        announceAutumn()
    end
    -- bis zur naechsten Ziehung; ist bis dahin keine Saatzeit mehr, die folgende
    local list = drawIfOn(isAutumn and JANUARY - period or SPRING_MONTHS - (period - JANUARY) % 12)
    if #list == 0 then
        list = drawIfOn(AUTUMN_MONTHS)
    end
    announce(list, AK.book.market)
    AK.markDirty()
end

local sinceProgress, wasSold = 0, {}

AK.registerModule("Anbaujahr", {
    onLoaded = function()
        factors, topUps, ownArea, wasSold, sinceProgress = nil, {}, {}, {}, 0
    end,
    onStartMission = capSeason,
    onSecond = function()
        if g_server == nil then
            return
        end
        if AK.book.marketSince == 0 and isOn() then
            capSeason()
            begin()
        end
        for id in pairs(topUps) do
            local c = AK.getContract(id)
            if c == nil then
                topUps[id] = nil
            elseif topUps[id] >= 1 or c.lot.delivered >= c.lot.liters - TOLERANCE then
                payTopUp(c)
                wasSold[id] = true
                check(c)
            end
        end
        sinceProgress = sinceProgress + 1
        if sinceProgress >= 3 then
            sinceProgress = 0
            for id in pairs(wasSold) do
                local c = AK.getContract(id)
                if c ~= nil then
                    AK.touchProgress(c)
                end
            end
            wasSold = {}
        end
    end,
    onMonth = function(_, period)
        if not isOn() then
            return
        elseif period == JANUARY then
            startYear()
            announce(drawIfOn(SPRING_MONTHS), AK.book.market)
        elseif period == JULY then
            announceAutumn()
            announce(drawIfOn(AUTUMN_MONTHS), AK.book.marketNext)
        end
        AK.markDirty()
    end,
    onContractClosed = function(c, state)
        if c.kind == "lot" and state ~= "cancelled" then
            AK.notifyFarm(c.farmId, state == "done" and "akb_farm_lotDone" or "akb_farm_lotOver", lots.getTitle(c), "$" .. c.lot.topUp)
        end
    end,
    onFarmDeleted = function(farmId)
        AK.book.lotDrawn["akfeld.z." .. farmId], AK.book.lotDrawn["akfeld.w." .. farmId] = nil, nil
        for _, id in ipairs({unpack(AK.book.order)}) do
            local c = AK.getContract(id)
            if c.kind == "lot" and (c.farmId == farmId or c.state == "offer" and c.forFarmId == farmId) then
                topUps[id] = nil
                AK.dropOffer(c)
            end
        end
    end
})

---fuer den Pruefstand und die Konsole
lots.test = {draw = draw, startYear = startYear, announceAutumn = announceAutumn, begin = begin, capSeason = capSeason}

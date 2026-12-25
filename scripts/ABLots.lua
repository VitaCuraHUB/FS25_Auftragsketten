-- FS25_Auftragsketten - Auftragsbuch: das Anbaujahr. Marktbericht (Jahreswert je Frucht) und Lose (Festpreis fuer ausgeloste Fruechte)
--
-- Im Januar bekommt jede Feldfrucht ihren Jahreswert zwischen -marketSpread und +marketSpread Prozent. Er wirkt auf jeden Verkauf.
-- Fuer Fruechte, die im Herbst gesaet werden, steht der Wert des naechsten Jahres schon im Juli fest: so weiss man es vor der Aussaat.
-- Dazu werden im Januar (Fruehjahrssaat) und im Juli (Herbstsaat) Fruechte ausgelost. Ein Hof nimmt eins der Lose, baut die Frucht an und
-- bekommt an jeder Verkaufsstelle den Festpreis. Zahlt der Handel mehr, bekommt er mehr. Strafen gibt es nicht.
--
-- Gezogen wird blind: Konto, Verkaeufe und Felder der Hoefe spielen keine Rolle. Bei den Losen zaehlt nur, welche Frucht zuletzt dran war.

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
    lotSpecialWeight = 0.34     -- Kartoffeln, Rueben und Gemuese brauchen eigene Maschinen: seltener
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
        if c.kind == "lot" and c.state == "offer" then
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
    if c.state ~= "offer" then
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
        if c.kind == "lot" and c.state == "active" and c.farmId == farmId and c.lot.draw == drawMonth then
            n = n + 1
        end
    end
    for _, c in ipairs(AK.book.history[farmId] or {}) do
        if c.kind == "lot" and c.lot.draw == drawMonth and c.lot.delivered > 0 then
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
        if c.kind == "lot" and c.state == "active" and c.farmId == farmId and c.lot.draw == offer.lot.draw and c.lot.fillType == offer.lot.fillType then
            return true
        end
    end
    return false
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
            if c.lot.fillType == name and left > 0 then
                local counted = math.min(left, liters)
                c.lot.delivered = c.lot.delivered + counted
                topUps[c.id] = (topUps[c.id] or 0) + counted * math.max(0, c.lot.price - (price or 0))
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
        if not AK.cfg("enabled") or not AK.cfg("bookLots") or c.offerUntil < now then
            AK.dropOffer(c)
        end
    elseif c.state == "active" then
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
        elseif lots.has(farmId, c) then
            return {{id = "accept", arg = 0, off = "akb_off_lotHave"}}
        elseif countTaken(farmId, c.lot.draw) >= lots.getLimit(farmId) then
            return {{id = "accept", arg = 0, off = "akb_off_lotLimit", offArgs = {lots.getLimit(farmId)}}}
        end
        return {{id = "accept", arg = 0}}
    end,

    ---bonus ist der Aufschlag, den es schon gab. Gezahlt wird er beim Verkauf, nicht beim Schliessen.
    sums = function(c, farmId)
        local total = math.floor(lots.getLiters(c, farmId) * c.lot.price + 0.5)
        return {fixed = 0, optional = 0, bonus = 0, bonusPercent = 0, total = total, lease = 0, paid = c.lot.topUp, open = 0}
    end,

    ---Das Angebot bleibt fuer die anderen Hoefe stehen, dieser Hof bekommt seinen eigenen Vertrag
    accept = function(c, farmId, playerName)
        local lot = {}
        for k, v in pairs(c.lot) do
            lot[k] = v
        end
        lot.liters, lot.delivered, lot.topUp = lots.getLiters(c, farmId), 0, 0
        AK.addContract({kind = "lot", state = "active", farmId = farmId, forFarmId = farmId, customer = "", customerName = "", payFactor = 1,
            tier = "small", fruit = c.fruit, acceptedMonth = AK.cal.monthNo(), acceptedBy = playerName, lot = lot})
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
        for _, id in ipairs({unpack(AK.book.order)}) do
            local c = AK.getContract(id)
            if c.kind == "lot" and c.farmId == farmId then
                topUps[id] = nil
                AK.dropOffer(c)
            end
        end
    end
})

---fuer den Pruefstand und die Konsole
lots.test = {draw = draw, startYear = startYear, announceAutumn = announceAutumn, begin = begin, capSeason = capSeason}

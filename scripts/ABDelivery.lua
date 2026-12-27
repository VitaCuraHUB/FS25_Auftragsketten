-- FS25_Auftragsketten - Auftragsbuch: Liefervertraege (Angebote, Verkaeufe zaehlen, Praemie)
--
-- "20.000 Liter Mehl an die Baeckerei": Jeder Verkauf der Ware an dieser Stelle zaehlt, das Geld dafuer zahlt das Spiel wie immer.
-- Ist die Menge erreicht, kommt die Praemie dazu. Einen Auftrag des Spiels gibt es dahinter nicht.
--
-- Der Verkauf selbst zaehlt nur (AK.onSold). Gemeldet, bezahlt und geschlossen wird einmal je Sekunde.
--
-- Warengruppen (delivery.wareGroup): field wie immer, farm (Stall und Garten, eigener Platz), factory (Praemie gedeckelt),
-- wood (ganzjaehrig) und stone (Gemeinde). Was der Hof erzeugt, sagt AK.supply; ohne sie ist alles field.
-- AK.delivery.makeOffer / addOffer legen Angebote fuer Geschichten, Pakete und Gelegenheiten an (delivery.special).

local AK = Auftragsketten
local trade = AK.trade
AK.delivery = AK.delivery or {}

AK.registerDefaults({
    offerDelivery = 2,              -- Angebote je Hof
    maxActiveDeliveries = 3,        -- laufende Liefervertraege je Hof, besondere zaehlen nicht mit
    offerFarm = 1,                  -- eigene Plaetze fuer Stall- und Gartenware, 0 = wie andere Ware
    deliveryLockMonths = 1,         -- so viele Monate nach einem Abschluss kein neues Angebot derselben Ware, 0 = aus
    factoryPremiumMax = 4000,       -- hoechste Praemie eines Vertrags mit Fabrikware in Euro, 0 = kein Deckel
    farmMinLiters = 100,            -- kleinste Menge Stall-, Garten- und Fabrikware
    farmMinPremium = 400,           -- Stallware: Zuschlag mindestens so viel ...
    farmMinPremiumShare = 30,       -- ... aber hoechstens so viel Prozent des Warenwerts
    woodLiters = 4000,              -- Holzlieferung Mai bis Oktober, 0 = keine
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
local FACTORY_LOCK = "group:factory"
local STONE_WARES = {"STONE", "SAND", "CEMENT", "GRAVEL", "GRAVEL_FINE"}
local WINTER_STONE_WARE = "ROADSALT"
local STONE_MIN = 2000          -- so viel muss im Lager liegen, damit die Gemeinde fragt
local FACTORY_SHARE = 0.5       -- Fabrikware: so viel einer Monatserzeugung
local LOCK_KEEP = 3             -- aeltere Sperren fallen weg
local NOT_FROM_STABLE = {STRAW = true, WATER = true}    -- liegt im Stall zum Verbrauch, nicht zum Abholen

local progress = {}     -- id -> "changed" oder "half": seit der letzten Sekunde geliefert, dabei die Haelfte geschafft
local fillDue = false   -- in der naechsten Sekunde Angebote auffuellen

---------------------------------------------------------------------------------------------------
-- Verkaeufe zaehlen
---------------------------------------------------------------------------------------------------

---Verkaufsstelle gehoert dem Hof
local function ownedBy(station, farmId)
    local placeable = station ~= nil and station.owningPlaceable or nil
    return placeable ~= nil and placeable:getOwnerFarmId() == farmId
end

---Bucht die Liter beim Vertrag, hoechstens bis zur vereinbarten Menge. Gibt die gebuchten Liter zurueck.
local function count(c, farmId, liters)
    local party = nil
    if c.shared then
        party = trade.getParty(c, farmId)
    end
    if party == nil and c.farmId ~= farmId then
        return 0
    end
    local d = c.delivery
    local before = d.delivered
    d.delivered = math.min(d.liters, before + liters)
    if party ~= nil then
        party.amount = party.amount + d.delivered - before
    end
    if d.delivered > before then
        if before < d.liters / 2 and d.delivered >= d.liters / 2 then
            progress[c.id] = "half"
        else
            progress[c.id] = progress[c.id] or "changed"
        end
    end
    return d.delivered - before
end

---Zaehlt dieser Verkauf fuer den laufenden Vertrag?
local function matches(c, station, stationId, farmId, fillType)
    if c.kind ~= "delivery" or c.state ~= "active" or c.delivery.fillType ~= fillType or AK.cal.monthNo() < c.notBefore then
        return false
    end
    if c.ownShop then
        return c.farmId == farmId and ownedBy(station, farmId)
    end
    return c.delivery.stationId == stationId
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
    -- gewoehnliche Vertraege zaehlen wie immer, besondere bekommen nur, was davon uebrig ist: nie zwei fuer denselben Liter
    local rest, special = liters, {}
    for _, id in ipairs(AK.book.order) do
        local c = AK.getContract(id)
        if matches(c, station, stationId, farmId, fillType) then
            if c.delivery.special then
                table.insert(special, c)
            else
                rest = math.min(rest, liters - count(c, farmId, liters))
            end
        end
    end
    for _, c in ipairs(special) do
        if rest <= 0 then
            break
        end
        rest = rest - count(c, farmId, rest)
    end
end

---Server, nur lesen (g_currentMission.hofBuchLiefert): zaehlt ein Verkauf dieser Ware an dieser Stelle fuer einen laufenden
---Liefervertrag, Festpreis oder Verarbeitungsauftrag des Hofs? stelle = Verkaufsstelle, ihre Gebaeude-Kennung oder nil (= irgendwo)
function AK.isDeliveryLoad(farmId, fillTypeIndex, stelle)
    local fillType = g_fillTypeManager:getFillTypeNameByIndex(fillTypeIndex)
    if not AK.isInitialized or AK.book.broken or fillType == nil then
        return false
    end
    local station = type(stelle) == "table" and stelle or nil
    local stationId = station ~= nil and trade.getStationId(station) or type(stelle) == "string" and stelle or nil
    for _, id in ipairs(AK.book.order) do
        local c = AK.getContract(id)
        if c ~= nil and c.state == "active" and AK.isTakingPart(c, farmId) then
            if c.delivery ~= nil and c.delivery.fillType == fillType and AK.cal.monthNo() >= c.notBefore then
                if stelle == nil or (c.ownShop and ownedBy(station, farmId)) or (not c.ownShop and c.delivery.stationId == stationId) then
                    return true
                end
            elseif c.lot ~= nil and c.lot.fillType == fillType and c.lot.delivered < c.lot.liters then
                return true
            elseif c.toll ~= nil and (stationId == nil or c.toll.stationId == stationId) then
                for _, product in ipairs(c.toll.products) do
                    if product.input == fillType then
                        return true
                    end
                end
            end
        end
    end
    return false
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

---Ein Liefervertrag dieser Ware ist in den letzten Monaten zu Ende gegangen
local function isLocked(farmId, key)
    local lock = AK.cfg("deliveryLockMonths")
    local month = (AK.book.done[farmId] or {})[key]
    return lock > 0 and month ~= nil and AK.cal.monthNo() - month < lock
end

---auf 100 Liter, ab 5.000 auf 1.000
local function roundWare(liters)
    local step = liters < 5000 and 100 or 1000
    return math.floor(liters / step + 0.5) * step
end

---Was der Hof erzeugt: Stallware, Fabrikware und Steine bekommen ihre Menge aus der eigenen Erzeugung
local function addProduced(farmId, amounts, stocks, groups, stored)
    if AK.supply == nil then
        return
    end
    local ok, producers = pcall(AK.supply.getProducers, farmId)
    if not ok or producers == nil then
        return
    end
    local factory = {}
    for _, p in ipairs(producers) do
        local sold = (AK.book.sold[farmId] or {})[p.name]
        local lastMonth = sold ~= nil and sold.month1 or 0
        local liters = nil
        if p.group == "farm" and AK.cfg("offerFarm") > 0 then
            liters = math.max(p.onHand, lastMonth) * (0.75 + 0.25 * math.random())
        elseif p.group == "factory" then
            factory[p.name] = true
            liters = (p.perMonth > 0 and p.perMonth or lastMonth) * FACTORY_SHARE
        end
        if liters ~= nil then
            liters = roundWare(liters)
            stocks[p.name], amounts[p.name], groups[p.name] = nil, nil, nil
            if liters >= AK.cfg("farmMinLiters") then
                amounts[p.name], groups[p.name] = liters, p.group
            end
        end
    end
    local wares = {unpack(STONE_WARES)}
    if AK.cal.isWinter(AK.cal.period()) then
        table.insert(wares, WINTER_STONE_WARE)
    end
    for _, name in ipairs(wares) do
        local level = stored[name] or 0     -- nur Lager: was in einer Fabrik liegt, ist deren Zutat
        if level >= STONE_MIN and not factory[name] then
            amounts[name] = math.floor(level * (0.5 + 0.5 * math.random()) / 1000) * 1000
            amounts[name] = math.max(amounts[name], STONE_MIN)
            stocks[name], groups[name] = math.floor(level / 1000) * 1000, "stone"
        end
    end
end

---Waren, die der Hof liefern kann und verkaufen darf: Liste {name, index, liters, stock, group}, liters = Menge, die zu ihm passt,
---stock = mehr liegt nicht im Lager (nur bei Ware, die allein aus dem Lager kommt), group = Warengruppe.
---forShared: fuer mehrere Hoefe, ohne Gruppen aus der Erzeugung; das Holz bekommt jeder Hof fuer sich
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
    local stocks, stored = {}, getStored(farmId)
    for name, level in pairs(stored) do
        local stock = math.floor(level / 1000) * 1000
        if amounts[name] == nil and level >= minLiters and stock > 0 then
            stocks[name] = stock
            amounts[name] = math.min(stock, math.max(minLiters, level * (0.5 + 0.5 * math.random())))
        end
    end
    local groups = {}
    if not forShared then
        addProduced(farmId, amounts, stocks, groups, stored)
    end
    local woodLiters = AK.cfg(isWoodSeason() and "winterWoodLiters" or "woodLiters")
    if woodLiters > 0 then
        stocks[WOOD], amounts[WOOD], groups[WOOD] = nil, nil, nil
        if not forShared then
            amounts[WOOD], groups[WOOD] = woodLiters, "wood"
        end
    end
    local list = {}
    for name, liters in pairs(amounts) do
        local index = g_fillTypeManager:getFillTypeIndexByName(name)
        local locked = isLocked(farmId, name) or (groups[name] == "factory" and isLocked(farmId, FACTORY_LOCK))
        if index ~= nil and not locked and trade.roleAllowsSale(farmId, index) then
            table.insert(list, {name = name, index = index, liters = math.min(liters, AK.cfg("deliveryMaxLiters")),
                stock = stocks[name], group = groups[name] or (name == WOOD and "wood") or "field"})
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
        if c.kind == "delivery" and not c.shared and not c.delivery.special and c.state == "offer" and c.customer == new.customer
            and c.delivery.fillType == new.delivery.fillType then
            AK.dropOffer(c)
        end
    end
end

---Praemie in % und Monate Frist, wenn jetzt angenommen wird
local function getTerms(c)
    local months = AK.cfg(c.tier == "small" and "deliveryMonthsSmall" or "deliveryMonths")
    if c.delivery.wareGroup == "farm" then
        months = AK.cfg("deliveryMonths")
    end
    if c.shared then
        return AK.cfg("sharedDeliveryPremium"), months
    end
    local percent = AK.cfg("deliveryPremium" .. trade.getLevel(c.forFarmId, c.customer))
    if c.months > 0 then
        return percent, c.months
    end
    return percent, months + AK.getRepExtraMonths(c.forFarmId, c.customer)
end

---Praemie in Euro und was davon in Prozent des Warenwerts herauskommt
local function getPremium(c, percent)
    local d = c.delivery
    -- erst auf ganze Euro: der Preis hat nach Speichern und Laden winzige Abweichungen
    local value = math.floor(d.liters * d.price + 0.5)
    local base = AK.round100(math.floor(d.liters * d.price * percent / 100 + 0.5))
    local premium = base
    if c.bonusFix > 0 then
        premium = c.bonusFix
    elseif d.wareGroup == "farm" and not d.special then
        premium = math.max(premium, AK.round100(math.min(AK.cfg("farmMinPremium"), value * AK.cfg("farmMinPremiumShare") / 100)))
    end
    if d.wareGroup == "factory" and c.bonusFix == 0 and AK.cfg("factoryPremiumMax") > 0 then
        premium = math.min(premium, AK.cfg("factoryPremiumMax"))
    end
    if c.bonusCapShare > 0 then
        premium = math.min(premium, AK.round100(value * c.bonusCapShare / 100))
    end
    if premium ~= base and value > 0 then
        percent = math.min(255, math.floor(premium * 100 / value + 0.5))
    end
    return premium, percent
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
    local premium, shown = getPremium(c, percent)
    local dueMonth = math.max(AK.cal.monthNo(), c.notBefore) + months
    if d.premiumPercent == shown and d.premium == premium and d.dueMonth == dueMonth then
        return false
    end
    d.premiumPercent, d.premium, d.dueMonth = shown, premium, dueMonth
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
    local liters
    if ware.group == "farm" or ware.group == "factory" then
        liters = ware.liters        -- haengt an der Erzeugung, nicht am Ruf
    else
        liters = farmId ~= nil and getLitersForFarm(ware, farmId, customer) or ware.liters
        liters = math.floor(liters / 1000 + 0.5) * 1000
    end
    -- Neukunden nehmen keine grossen an: sonst stuende ein Angebot da, das niemand annehmen kann
    if farmId ~= nil and not AK.canTakeTier(farmId, customer, "large") then
        liters = math.min(liters, AK.cfg("deliveryMediumLiters"))
    end
    local c = {
        kind = "delivery", state = "offer", shared = farmId == nil, forFarmId = farmId or 0,
        customer = customer, customerName = stationInfo.name, tier = getTier(liters), payFactor = 1,
        offerUntil = AK.cal.monthNo() + AK.cfg("deliveryOfferMonths"), bonusFix = 0, bonusCapShare = 0, notBefore = 0, months = 0,
        delivery = {stationId = stationInfo.id, x = stationInfo.x, z = stationInfo.z, fillType = ware.name, liters = liters, price = price,
            wareGroup = ware.factory and "factory" or ware.group or "field"}
    }
    -- Steine fragt die Gemeinde an, nicht die Verkaufsstelle
    if ware.group == "stone" and g_i18n:hasText("akb_hm_customer_road") then
        c.customerName = AK.text("akb_hm_customer_road")
    end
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
            local enough = offer.price * (1 + d.premiumPercent / 100) >= bestPrice
            if d.wareGroup == "farm" or d.wareGroup == "factory" then
                enough = offer.price * d.liters + d.premium >= bestPrice * d.liters
            end
            if d.premium > 0 and enough then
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

---Gewoehnliche Liefervertraege eines Hofs; filter(c) zaehlt nur die passenden
local function countContracts(farmId, state, filter)
    local n = 0
    for _, c in pairs(AK.book.contracts) do
        if c.kind == "delivery" and not c.shared and not c.delivery.special and c.state == state and c.forFarmId == farmId
            and (filter == nil or filter(c)) then
            n = n + 1
        end
    end
    return n
end

local function isFarmWare(c)
    return c.delivery.wareGroup == "farm"
end

---Plaetze fuer Feld, Fabrik und Steine; Holz liegt zusaetzlich
local function isNormalWare(c)
    return c.delivery.wareGroup ~= "farm" and c.delivery.fillType ~= WOOD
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

---Hoechstens ein Vertrag mit Fabrikware je Hof
local function hasFactory(farmId)
    return countContracts(farmId, "offer", function(c) return c.delivery.wareGroup == "factory" end)
        + countContracts(farmId, "active", function(c) return c.delivery.wareGroup == "factory" end) > 0
end

local function waresOf(wares, filter)
    local list = {}
    for _, ware in ipairs(wares) do
        if filter(ware) then
            table.insert(list, ware)
        end
    end
    return list
end

---Holz extra, Stall- und Gartenware auf eigenem Platz, der Rest wie immer; hat der Hof Fabrikware, ist einer davon dafuer
local function fillFarmOffers(farmId)
    local wares = trade.getWares(farmId)
    if AK.cfg("offerDelivery") > 0 and not hasWood(farmId) then
        local wood = waresOf(wares, function(w) return w.name == WOOD end)
        if #wood > 0 then
            trade.addOffer(wood, farmId)
        end
    end
    for _ = 1, AK.cfg("offerFarm") - countContracts(farmId, "offer", isFarmWare) do
        if trade.addOffer(waresOf(trade.getWares(farmId), function(w) return w.group == "farm" end), farmId) == nil then
            break
        end
    end
    local wanted = AK.cfg("offerDelivery")
    if wanted > 0 and AK.cal.isWinter(AK.cal.period()) then
        wanted = wanted + AK.cfg("winterExtraOffers")
    end
    local free = wanted - countContracts(farmId, "offer", isNormalWare)
    if free > 0 and not hasFactory(farmId) then
        local factory = waresOf(wares, function(w) return w.group == "factory" end)
        if #factory > 0 and trade.addOffer(factory, farmId) ~= nil then
            free = free - 1
        end
    end
    for _ = 1, free do
        local rest = waresOf(trade.getWares(farmId), function(w)
            return w.group ~= "farm" and w.group ~= "factory" and w.name ~= WOOD
        end)
        if trade.addOffer(rest, farmId) == nil then
            break
        end
    end
end

local function fillOffers()
    if not AK.cfg("enabled") or AK.book.broken or not AK.cfg("bookDelivery") then
        return
    end
    for _, farmId in ipairs(getFarmIds()) do
        fillFarmOffers(farmId)
    end
end

---------------------------------------------------------------------------------------------------
-- Besondere Angebote (Geschichten, Pakete, Gelegenheiten, Hofladen)
---------------------------------------------------------------------------------------------------

---Eigene Verkaufsstelle des Hofs, die die Ware nimmt, sonst irgendeine eigene (farmId nil); want bevorzugt
local function findShop(fillTypeIndex, farmId, want)
    local found = nil
    for _, s in ipairs(trade.getStations()) do
        if s.owned and getPrice(s.station, fillTypeIndex) > 0 and (farmId == nil or ownedBy(s.station, farmId)) then
            if s.id == want then
                return s
            end
            found = found or s
        end
    end
    return found
end

---Verkaufsstelle, die die Ware nimmt: die gewuenschte, sonst die mit dem besten Preis
local function findStation(fillTypeIndex, want)
    local best, bestPrice = nil, 0
    for _, s in ipairs(trade.getStations()) do
        local price = s.owned and 0 or getPrice(s.station, fillTypeIndex)
        if price > 0 and s.id == want then
            return s
        elseif price > bestPrice then
            best, bestPrice = s, price
        end
    end
    return best
end

local function setStation(c, s, fillTypeIndex)
    local d = c.delivery
    d.stationId, d.x, d.z, d.price = s.id, s.x, s.z, getPrice(s.station, fillTypeIndex)
    c.customer = "station:" .. s.id
    -- beim Hofladen steht erst mit dem Hof fest, welcher Laden es ist
    if c.customerName == "" and not (c.ownShop and c.forFarmId == 0) then
        c.customerName = s.name
    end
end

---Angebot nach spec bauen, noch nicht im Buch (AK.delivery.addOffer). nil = Ware oder Verkaufsstelle fehlt.
---spec = {fillType, liters, stationId, ownShop, bonus, customerName, months, group, chapter, revier, groupBonus, occasion,
---bonusFix, bonusCapShare, notBefore, once}; bonus und bonusFix = feste Praemie, sonst nach Ruf
function AK.delivery.makeOffer(spec)
    local index = spec.fillType ~= nil and g_fillTypeManager:getFillTypeIndexByName(spec.fillType) or nil
    local liters = math.floor((spec.liters or 0) + 0.5)
    if index == nil or liters < 1 then
        return nil
    end
    local s
    if spec.ownShop then
        s = findShop(index, nil, spec.stationId)
    else
        s = findStation(index, spec.stationId)
    end
    if s == nil then
        return nil
    end
    local c = {
        kind = "delivery", state = "offer", shared = false, forFarmId = 0, customerName = spec.customerName or "",
        tier = getTier(liters), payFactor = 1, offerUntil = AK.cal.monthNo() + AK.cfg("deliveryOfferMonths"),
        group = spec.group, chapter = spec.chapter, revier = spec.revier, groupBonus = spec.groupBonus, occasion = spec.occasion,
        bonusFix = math.floor((spec.bonusFix or spec.bonus or 0) + 0.5), bonusCapShare = spec.bonusCapShare,
        notBefore = spec.notBefore, once = spec.once and true or false, months = spec.months, ownShop = spec.ownShop and true or false,
        delivery = {fillType = spec.fillType, liters = liters, special = true, wareGroup = spec.fillType == WOOD and "wood" or "field"}
    }
    setStation(c, s, index)
    AK.fillFields(c, "contract")
    c.id, c.createdMonth = nil, nil       -- vergibt erst das Buch
    updateTerms(c)
    return c
end

---Angebot aus makeOffer fuer den Hof ins Buch. Gibt den Vertrag zurueck, nil = geht fuer diesen Hof nicht
function AK.delivery.addOffer(farmId, c)
    if c == nil or c.id ~= nil or not AK.cfg("enabled") or AK.book.broken or not AK.cfg("bookDelivery") or not trade.farmExists(farmId) then
        return nil
    end
    local index = g_fillTypeManager:getFillTypeIndexByName(c.delivery.fillType)
    if index == nil or not trade.roleAllowsSale(farmId, index) then
        return nil
    end
    c.forFarmId = farmId
    if c.ownShop then
        local s = findShop(index, farmId, c.delivery.stationId)
        if s == nil then
            return nil
        end
        setStation(c, s, index)
    end
    -- solange dort ein Ernteauftrag des Hofs laeuft, naehme check() das Angebot gleich wieder weg
    local info = trade.getStation(c.delivery.stationId)
    if info == nil or hasHarvest(info.station, index, farmId) then
        return nil
    end
    if AK.supply ~= nil then
        local ok, producers = pcall(AK.supply.getProducers, farmId)
        for _, p in ipairs(ok and producers or {}) do
            if p.name == c.delivery.fillType then
                c.delivery.wareGroup = p.group
            end
        end
    end
    updateTerms(c)
    AK.addContract(c)
    AK.setGroupPart(farmId, c, -1)
    return c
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
    if d.liters <= 0 or d.delivered < d.liters - TOLERANCE then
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

---Passt der Besitzer der Verkaufsstelle noch? Ein Hofladen gehoert dem Hof, jede andere Stelle keinem.
local function isStationRight(c, stationInfo, farmId)
    if c.ownShop then
        return ownedBy(stationInfo.station, farmId)
    end
    return not stationInfo.owned
end

local function isOfferValid(c, stationInfo)
    if not AK.cfg("enabled") or not AK.cfg("bookDelivery") or (c.shared and not AK.cfg("bookShared")) then
        return false
    elseif c.offerUntil < AK.cal.monthNo() or stationInfo == nil or not isStationRight(c, stationInfo, c.forFarmId) then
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
        elseif g_fillTypeManager:getFillTypeIndexByName(d.fillType) == nil then
            endEarly(c, "akb_hm_reason_ware")     -- die Ware gibt es nicht mehr (Mod entfernt)
        elseif stationInfo == nil then
            endEarly(c, "akb_reason_station")
        elseif not isStationRight(c, stationInfo, c.farmId) then
            endEarly(c, c.ownShop and "akb_reason_station" or "akb_reason_stationOwned")
        elseif d.dueMonth < AK.cal.monthNo() then
            if d.special or d.wareGroup == "farm" then
                endEarly(c, "akb_hm_reason_lapsed")   -- Liegenlassen kostet nichts
            elseif wasSomeoneOnline(c) then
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
            trade.notifyParties(c, "akb_farm_deliveryHalf", AK.customerArg(c))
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

---Nach jedem Ende eines angenommenen Vertrags: diese Ware erst im naechsten Monat wieder
local function lockWare(c)
    local farms = {}
    if c.shared then
        for _, party in ipairs(c.parties) do
            if party.amount > 0 then
                table.insert(farms, party.farmId)
            end
        end
    elseif c.farmId ~= FarmManager.SPECTATOR_FARM_ID then
        table.insert(farms, c.farmId)
    end
    for _, farmId in ipairs(farms) do
        local locks = AK.book.done[farmId] or {}
        AK.book.done[farmId] = locks
        locks[c.delivery.fillType] = AK.cal.monthNo()
        if c.delivery.wareGroup == "factory" then
            locks[FACTORY_LOCK] = AK.cal.monthNo()
        end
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
        local keep = math.max(LOCK_KEEP, AK.cfg("deliveryLockMonths"))
        for _, locks in pairs(AK.book.done) do
            for name, month in pairs(locks) do
                if AK.cal.monthNo() - month >= keep then
                    locks[name] = nil
                end
            end
        end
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
        if c.kind == "delivery" then
            lockWare(c)
        end
        if c.kind == "delivery" and not c.shared and state == "done" then
            AK.notifyFarm(c.farmId, "akb_farm_delivered", g_i18n:formatNumber(c.delivery.liters, 0), trade.getWareTitle(c),
                AK.customerArg(c), "$" .. c.bonus)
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
        AK.book.done[farmId] = nil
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
    elseif c.delivery.special then
        return {id = "accept", arg = 0}     -- eigene Plaetze, ohne Ruf-Grenze
    elseif not allowed then
        local off, offArgs = AK.getRepOff(AK.customerName(c), missing)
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

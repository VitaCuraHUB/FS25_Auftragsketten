-- FS25_Auftragsketten - Auftragsbuch: Vertraege fuer mehrere Hoefe (Beteiligte, Anteile)
--
-- Gemeinschafts-Ernte: Grossauftrag, jeder Hof uebernimmt einzelne Felder. Lohn und Bonus eines Felds gehoeren dem Hof, der es
-- macht; sind alle Felder fertig, kommt ein Zuschlag dazu, verteilt nach Hektar.
-- Gemeinschafts-Lieferung: jeder Hof macht mit, die Praemie wird nach gelieferten Litern geteilt.

local AK = Auftragsketten
local trade = AK.trade

AK.registerDefaults({
    offerSharedMulti = 1,           -- Gemeinschafts-Ernten gleichzeitig, Angebote und laufende zusammen
    sharedMinFields = 3,
    sharedMaxFields = 4,
    sharedBonusPercent = 10,        -- Zuschlag auf den Lohn, wenn alle Felder fertig sind
    offerSharedDelivery = 1,        -- Gemeinschafts-Lieferungen gleichzeitig, Angebote und laufende zusammen
    sharedDeliveryPremium = 15,     -- Praemie in %, der Ruf zaehlt hier nicht
    sharedDeliveryScale = 1.5       -- Menge = Summe der Mengen der einzelnen Hoefe mal so viel
})

local MIN_FARMS = 2

---------------------------------------------------------------------------------------------------
-- Beteiligte Hoefe
---------------------------------------------------------------------------------------------------

function trade.getParty(c, farmId)
    for _, party in ipairs(c.parties) do
        if party.farmId == farmId then
            return party
        end
    end
    return nil
end

function trade.removeParty(c, farmId)
    table.removeElement(c.parties, trade.getParty(c, farmId))
    AK.touch(c)
end

---Der Hof macht mit. Mit dem ersten Hof beginnt der Vertrag.
local function addParty(c, farmId, playerName)
    if c.state == "offer" then
        c.state = "active"
        c.acceptedMonth = AK.cal.monthNo()
        c.acceptedBy = playerName
    end
    if trade.getParty(c, farmId) == nil then
        table.insert(c.parties, AK.fillFields({farmId = farmId, joinedBy = playerName}, "party"))
        AK.notifyFarm(farmId, "akb_farm_accepted", playerName, trade.getTitle(c), "$" .. AK.calcSums(c, farmId).total)
    end
    AK.touch(c)
end

---Hat der Hof seinen Teil erfuellt (true), verpasst oder gekuendigt (false)? nil = weder noch
function trade.getPartyResult(c, party, state)
    if c.kind == "delivery" then
        if state == "done" and party.amount > 0 then
            return true
        elseif state == "cancelled" then
            return false
        elseif state == "missed" and party.amount == 0 and AK.farmWasOnline(party.farmId, c.acceptedMonth + 1, c.delivery.dueMonth) then
            return false    -- wer geliefert hat, kann nichts dafuer
        end
        return nil
    end
    local paid, lost = false, false
    for _, step in ipairs(c.steps) do
        if step.farmId == party.farmId then
            paid = paid or step.state == "paid"
            lost = lost or step.state == "missed" or step.state == "failed"
        end
    end
    if lost then
        return false
    end
    return paid or nil
end

---------------------------------------------------------------------------------------------------
-- Bonus der Gemeinschafts-Ernte
---------------------------------------------------------------------------------------------------

---Bonus eines Felds: Satz der Stufe auf den Lohn. Waeren alle Felder zusammen ueber bonusMax, bekommt jedes entsprechend weniger.
function AK.getSharedFieldBonus(c, step)
    local sum = 0
    for _, s in ipairs(c.steps) do
        sum = sum + AK.round100(s.pay * c.bonusPercent / 100)
    end
    local bonus = AK.round100(step.pay * c.bonusPercent / 100)
    if sum > AK.cfg("bonusMax") then
        bonus = math.floor(bonus * AK.cfg("bonusMax") / sum / 100) * 100
    end
    return bonus
end

---Zuschlag, wenn alle Felder fertig werden
function AK.getSharedExtra(c)
    local sum = 0
    for _, step in ipairs(c.steps) do
        sum = sum + step.pay
    end
    return AK.round100(sum * AK.cfg("sharedBonusPercent") / 100)
end

local LOST = {missed = true, failed = true, skipped = true}

---Bonus einer Gemeinschafts-Ernte fuer alle Hoefe zusammen: jedes Feld, das nicht verloren ist, und der Zuschlag, solange keins fehlt.
---Beim Schliessen ist das genau der Betrag, den AK.splitBonus verteilt.
function AK.getSharedBonus(c)
    local bonus, complete = 0, true
    for _, step in ipairs(c.steps) do
        -- ein fertiges Feld ohne Beteiligten: der Hof wurde geloescht, sein Bonus geht nicht an die anderen
        if LOST[step.state] or (step.state == "paid" and trade.getParty(c, step.farmId) == nil) then
            complete = false
        else
            bonus = bonus + AK.getSharedFieldBonus(c, step)
        end
    end
    return complete and bonus + AK.getSharedExtra(c) or bonus
end

---------------------------------------------------------------------------------------------------
-- Aufteilen
---------------------------------------------------------------------------------------------------

---pool nach Gewicht in vollen 100 Euro verteilen, der Rest geht an den groessten Anteil. weights: Liste {farmId, weight}
local function splitByWeight(pool, weights)
    local sum, biggest = 0, nil
    for _, w in ipairs(weights) do
        sum = sum + w.weight
        if biggest == nil or w.weight > biggest.weight then
            biggest = w
        end
    end
    local shares, rest = {}, pool
    for _, w in ipairs(weights) do
        shares[w.farmId] = sum > 0 and math.floor(pool * w.weight / sum / 100) * 100 or 0
        rest = rest - shares[w.farmId]
    end
    if biggest ~= nil then
        shares[biggest.farmId] = shares[biggest.farmId] + rest
    end
    return shares
end

---Fertige Felder je Hof: Hektar, Lohn und Bonus
local function sumFields(c)
    local byFarm = {}
    for _, step in ipairs(c.steps) do
        if step.state == "paid" then
            local sum = byFarm[step.farmId] or {ha = 0, pay = 0, bonus = 0}
            byFarm[step.farmId] = sum
            sum.ha = sum.ha + AK.getFieldAreaHa(step.fieldId)
            sum.pay = sum.pay + step.pay
            sum.bonus = sum.bonus + AK.getSharedFieldBonus(c, step)
        end
    end
    return byFarm
end

---pool (Bonus oder Praemie) auf die Beteiligten verteilen: Liste {farmId, amount}, zusammen genau pool. Rechnet nur.
---Lieferung: nach Litern. Ernte: der Bonus der eigenen Felder steht fest, der Rest ist der Zuschlag und geht nach Hektar.
function AK.splitBonus(c, pool)
    local weights, own, fixed = {}, {}, 0
    if c.kind == "delivery" then
        for _, party in ipairs(c.parties) do
            table.insert(weights, {farmId = party.farmId, weight = party.amount})
        end
    else
        local fields = sumFields(c)
        for _, party in ipairs(c.parties) do
            local sum = fields[party.farmId]
            if sum ~= nil then
                table.insert(weights, {farmId = party.farmId, weight = sum.ha})
                own[party.farmId] = sum.bonus
                fixed = fixed + sum.bonus
            end
        end
    end
    if pool < fixed then
        own, fixed = {}, 0      -- weniger Geld als vereinbart (gekuendigt: 0): alles nach Hektar
    end
    local shares = splitByWeight(pool - fixed, weights)
    local list = {}
    for _, w in ipairs(weights) do
        table.insert(list, {farmId = w.farmId, amount = (own[w.farmId] or 0) + shares[w.farmId]})
    end
    return list
end

---------------------------------------------------------------------------------------------------
-- Aktionen
---------------------------------------------------------------------------------------------------

AK.registerAction("join", function(farmId, c, arg, playerName)
    addParty(c, farmId, playerName)
    return true, "akb_ok_joined", {}
end)

local function takeField(farmId, c, index, playerName, useLease)
    local ok, textKey, args = AK.takeStep(c, index, farmId, useLease, playerName)
    if ok then
        addParty(c, farmId, playerName)
    end
    return ok, textKey, args
end

AK.registerAction("take", function(farmId, c, arg, playerName)
    return takeField(farmId, c, arg, playerName, false)
end)

AK.registerAction("takeLease", function(farmId, c, arg, playerName)
    return takeField(farmId, c, arg, playerName, true)
end)

---------------------------------------------------------------------------------------------------
-- Angebote
---------------------------------------------------------------------------------------------------

---Angebote und laufende Vertraege fuer mehrere Hoefe
local function countShared(isDelivery)
    local n = 0
    for _, c in pairs(AK.book.contracts) do
        if c.shared and (c.kind == "delivery") == isDelivery then
            n = n + 1
        end
    end
    return n
end

---Waren, die ein Hof in seinen Fabriken herstellt: {Name = true}
local function factoryWares(farmId)
    local result = {}
    local ok, producers = pcall(function() return AK.supply.getProducers(farmId) end)
    for _, p in ipairs(ok and producers or {}) do
        if p.group == "factory" then
            result[p.name] = true
        end
    end
    return result
end

---Waren, die mindestens zwei dieser Hoefe liefern koennen, mit der gemeinsamen Menge.
---factory: ein Hof stellt sie in seiner Fabrik her, dann gilt der Deckel der Praemie auch hier
local function getCommonWares(farmIds)
    local byName = {}
    for _, farmId in ipairs(farmIds) do
        local made = factoryWares(farmId)
        for _, ware in ipairs(trade.getWares(farmId, true)) do
            local common = byName[ware.name] or {name = ware.name, index = ware.index, liters = 0, farms = 0}
            byName[ware.name] = common
            -- was ein Hof nur im Lager hat, traegt er hoechstens mit seinem Vorrat bei
            common.liters = common.liters + math.min(ware.liters * AK.cfg("sharedDeliveryScale"), ware.stock or math.huge)
            common.farms = common.farms + 1
            common.factory = common.factory or made[ware.name]
        end
    end
    local list = {}
    for _, common in pairs(byName) do
        if common.farms >= MIN_FARMS then
            table.insert(list, common)
        end
    end
    return list
end

local function announce(c)
    AK.notifyAll("akb_all_shared", trade.getTitle(c))
end

---Gemeinschafts-Ernte aus einem Grossauftrag
local function addMultiOffer()
    -- mittel zuerst: grosse Vertraege duerfen Neukunden nicht annehmen
    for _, tier in ipairs({"medium", "small", "large"}) do
        local c = AK.buildMultiOffer(tier, {type = "harvestMission", minFields = AK.cfg("sharedMinFields"),
            maxFields = AK.cfg("sharedMaxFields")})
        if c ~= nil then
            c.shared = true
            AK.addContract(c)
            announce(c)
            return
        end
    end
end

---abgeschaltet: offene Gemeinschafts-Ernten verschwinden, laufende gehen zu Ende (Lieferungen prueft ABDelivery.lua)
local function dropMultiOffers()
    for _, id in ipairs({unpack(AK.book.order)}) do
        local c = AK.getContract(id)
        if c.shared and c.kind ~= "delivery" and c.state == "offer" then
            AK.dropOffer(c)
        end
    end
end

---nach dem Laden und jede Spielstunde, vor den Angeboten fuer einzelne Hoefe
function trade.fillSharedOffers()
    if not AK.cfg("bookShared") then
        dropMultiOffers()
        return
    elseif not AK.cfg("enabled") or AK.book.broken then
        return
    end
    local farmIds = AK.getOnlineFarms()
    if #farmIds < MIN_FARMS then
        return
    end
    if countShared(false) < AK.cfg("offerSharedMulti") then
        addMultiOffer()
    end
    if AK.cfg("bookDelivery") and countShared(true) < AK.cfg("offerSharedDelivery") then
        local c = trade.addOffer(getCommonWares(farmIds), nil)
        if c ~= nil then
            announce(c)
        end
    end
end

---------------------------------------------------------------------------------------------------
-- Ablauf
---------------------------------------------------------------------------------------------------

---Hektar und Lohn der fertigen Felder bei den Beteiligten eintragen
local function updateFields(c)
    local fields, changed = sumFields(c), false
    for _, party in ipairs(c.parties) do
        local sum = fields[party.farmId]
        if sum ~= nil and (party.amount ~= sum.ha or party.pay ~= sum.pay) then
            party.amount, party.pay = sum.ha, sum.pay
            changed = true
        end
    end
    if changed then
        AK.touch(c)
    end
end

local function removeFarm(c, farmId)
    if trade.getParty(c, farmId) == nil then
        return
    end
    trade.removeParty(c, farmId)
    if c.kind == "delivery" and #c.parties == 0 then
        AK.closeContract(c, "ended", "akb_reason_farm")
    end
end

AK.registerModule("gemeinschaft", {
    onSecond = function()
        if g_server == nil then
            return
        end
        for _, c in pairs(AK.book.contracts) do
            if c.shared and c.kind ~= "delivery" then
                updateFields(c)
            end
        end
    end,
    onContractClosed = function(c, state)
        if not c.shared then
            return
        end
        if c.kind ~= "delivery" then
            updateFields(c)
        end
        for _, share in ipairs(AK.splitBonus(c, c.bonus)) do
            trade.getParty(c, share.farmId).share = share.amount
        end
        for _, party in ipairs(c.parties) do
            if state == "ended" then
                AK.notifyFarm(party.farmId, "akb_farm_ended", trade.getTitle(c), "@" .. c.closeReason, "$" .. party.share)
            elseif state == "done" or party.share > 0 then
                AK.notifyFarm(party.farmId, "akb_farm_sharedDone", trade.getTitle(c), "$" .. party.share)
            elseif state == "missed" then
                AK.notifyFarm(party.farmId, "akb_farm_missed", trade.getTitle(c))
            end
        end
    end,
    onFarmDeleted = function(farmId)
        for _, id in ipairs({unpack(AK.book.order)}) do
            local c = AK.getContract(id)
            if c ~= nil and c.shared then
                removeFarm(c, farmId)
            end
        end
    end
})

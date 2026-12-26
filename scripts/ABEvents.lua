-- FS25_Auftragsketten - Auftragsbuch: Gelegenheiten (nur gute Ueberraschungen)
--
-- Hoechstens eine offen. Danach zwei Monate Ruhe, dann je Monat 50 %, spaetestens im fuenften. Nach dem Einbau ein Monat
-- Sperre, dann zuerst eine kleine. Die Reviere wechseln sich ab, dieselbe Vorlage kommt fruehestens nach 12 Monaten.
-- Sie gilt bis zum Ende des Folgemonats; verfallen kostet nichts. Keine Tiere als Geschenk.

local AK = Auftragsketten
local H = AK.hm

AK.registerDefaults({
    bookEvents = true       -- Gelegenheiten
})

local QUIET = 2             -- so viele Monate Ruhe nach einer Gelegenheit
local LATEST = 5            -- spaetestens im fuenften Monat danach
local SAME = 12             -- gleiche Vorlage fruehestens nach so vielen Monaten
local BIG_GAP = 3           -- Sonderkunde hoechstens alle drei Monate
local BIG_VALUE = 15000     -- so viel Warenwert braucht der Sonderkunde
local DEALER_SHARE = 0.15
local DEALER_MAX = 20000
local DEALER_MIN = 5000        -- darunter ist es kein Maschinenkauf (Kleinteile)
local REVIERS = {"acker", "stall", "wald"}

local store = H.store("events")

-- Lagerware fuer die Lkw-Panne und den Sonderkunden
local STOCK = {"WHEAT", "BARLEY", "OAT", "CANOLA", "SOYBEAN", "SUNFLOWER", "MAIZE", "POTATO", "SUGARBEET", "FLOUR", "BREAD",
    "CANOLA_OIL", "CHEESE", "BUTTER", "EGG", "WOOL", "FABRIC", "HONEY", "STONE", "WOOD", "WOODCHIPS", "STRAW",
    "DRYGRASS_WINDROW", "PIGFOOD", "POTATOCHIPS", "GRAPEJUICE"}

local function money(farmId, tpl, lo, hi)
    return lo + H.hash(farmId, AK.cal.monthNo(), tpl) % ((hi - lo) / 100 + 1) * 100
end

local function wareOfferOf(farmId, names, max)
    return H.pickWare(farmId, names, max, nil, "event", AK.cal.monthNo())
end

---eine Lieferung aus einer Liste von Waren; bonus = Zahl oder fn(Warenwert)
local function single(names, max, bonus)
    return function(farmId, tpl)
        local ware = wareOfferOf(farmId, names, max)
        if ware == nil then
            return nil
        end
        local value = ware.liters * ware.price
        ware.bonus = type(bonus) == "function" and AK.round100(bonus(value, farmId, tpl)) or bonus
        return {ware}
    end
end

local function weddingWares(farmId)
    local wares = H.pickWares(farmId, {"EGG", "MILK", "CHEESE", "BUTTER", "HONEY"}, 2, 800, "wedding", AK.cal.monthNo())
    if #wares < 2 then
        return nil
    end
    H.splitBonus(wares, 6000)
    return wares
end

---Sonderkunde: bis zu drei Waren aus dem Lager, 30.000 bis 45.000
local function bigWares(farmId)
    local wares = H.pickWares(farmId, STOCK, 3, 30000, "big", AK.cal.monthNo())
    local value = 0
    for _, w in ipairs(wares) do
        value = value + w.liters * w.price
    end
    if #wares < 3 or value < BIG_VALUE then
        return nil
    end
    H.splitBonus(wares, math.max(30000, math.min(45000, AK.round100(30000 + (value - BIG_VALUE) * 0.3))))
    return wares
end

-- Feldauftraege (A6): pay = Lohn verdoppeln, freeLease = Leihgeraet ohne Miete
local TEMPLATES = {
    {id = "lkw", revier = "acker", wares = single(STOCK, 15000, function(value) return math.min(12000, value * 0.6) end), capShare = 60},
    {id = "harvest", revier = "acker", field = {pay = 2, type = "harvestMission"}},
    {id = "baker", revier = "acker", small = true, wares = single({"FLOUR", "BREAD"}, 2000, 5000)},
    {id = "inn", revier = "acker", small = true, wares = single({"CANOLA_OIL", "SUNFLOWER_OIL", "BUTTER", "CHEESE", "FLOUR",
        "SOUPCANSMIXED", "SOUPCANSPARSNIP"}, 2000, 6000)},
    {id = "testdrive", revier = "acker", field = {freeLease = true}},
    {id = "dealer", revier = "acker", dealer = true},
    {id = "wool", revier = "stall", wares = single({"WOOL"}, 4000, function(value) return math.min(6000, value * 0.25) end)},
    {id = "wedding", revier = "stall", small = true, wares = weddingWares},
    {id = "beekeeper", revier = "stall", small = true, wares = single({"HONEY"}, 1000, 4000)},
    {id = "fish", revier = "stall", small = true, wares = single({"FISH", "HM_SMOKEDFISH"}, 1000, 5000)},
    {id = "storm", revier = "wald", wares = single({"WOOD", "WOODCHIPS"}, 15000, function(_, farmId, tpl) return money(farmId, tpl, 8000, 14000) end)},
    {id = "garden", revier = "wald", small = true, wares = single({"COMPOST", "QUALITYCOMPOST", "POTSOIL"}, 5000, 5000)},
    {id = "site", revier = "wald", wares = single({"STONE", "CEMENT", "BOARDS", "PLANKS"}, 8000, 8000)},
    {id = "cold", revier = "wald", small = true, wares = single({"FIREWOOD", "HM_PELLETS", "CHARCOAL"}, 3000, 6000)}
}
local BY_ID = {}
for _, t in ipairs(TEMPLATES) do
    BY_ID[t.id] = t
end
BY_ID.big = {id = "big", revier = "acker", wares = bigWares}

---------------------------------------------------------------------------------------------------
-- Offen?
---------------------------------------------------------------------------------------------------

local function isOpen(farmId)
    return H.hasGroup(farmId, "ev") or store.get(farmId, "dealer", 0) > 0
end

---Gelegenheit ist zu Ende: die Ruhe beginnt
local function close(farmId)
    if store.get(farmId, "open") then
        store.set(farmId, "open", nil)
        store.set(farmId, "end", AK.cal.monthNo())
    end
end

---Feldauftrag (A6): doppelter Lohn oder Leihgeraete ohne Miete
local function makeField(farmId, t, group)
    local c = H.fieldContract(farmId, {group = group, revier = t.revier, type = t.field.type,
        customerName = AK.text("ak_hm_ev_title_" .. t.id)}, group)
    if c == nil then
        return false
    end
    c.occasion = t.id
    local leased = false
    for _, st in ipairs(c.steps) do
        leased = leased or (st.leaseCount or 0) > 0
        st.pay = st.pay * (t.field.pay or 1)
        if t.field.freeLease then
            st.leaseCost = 0
        end
    end
    if t.field.freeLease and not leased then
        AK.dropOffer(c)     -- ohne Leihgeraet gaebe es nichts auszuprobieren
        return false
    end
    AK.touch(c)
    return true
end

---Vorlage fuer diesen Hof anbieten; false = gerade nicht moeglich
local function offer(farmId, t)
    local now = AK.cal.monthNo()
    local group = H.makeGroup("ev", t.id, now, farmId)
    if t.dealer then
        if BuyVehicleData == nil then
            return false
        end
        store.set(farmId, "dealer", now + 1)
        return true
    elseif t.field ~= nil then
        return makeField(farmId, t, group)
    end
    local wares = t.wares(farmId, t.id)
    if wares == nil then
        return false
    end
    return H.offer(farmId, group, wares, {revier = t.revier, occasion = t.id, offerUntil = now + 1, capShare = t.capShare,
        customerName = AK.text("ak_hm_ev_title_" .. t.id)})
end

local function free(farmId, t)
    local used = store.get(farmId, "used:" .. t.id)
    return used == nil or AK.cal.monthNo() >= used + SAME
end

local function begin(farmId, t)
    store.set(farmId, "open", true)
    store.set(farmId, "used:" .. t.id, AK.cal.monthNo())
    store.set(farmId, "count", store.get(farmId, "count", 0) + 1)
    for i, r in ipairs(REVIERS) do
        if r == t.revier then
            store.set(farmId, "revier", i)
        end
    end
    H.news(farmId, "ak_hm_farm_event")
end

---eine neue Gelegenheit suchen: erst der Sonderkunde, dann die Reviere der Reihe nach
local function pick(farmId)
    local now, count = AK.cal.monthNo(), store.get(farmId, "count", 0)
    if count > 0 and now >= store.get(farmId, "big", -BIG_GAP) + BIG_GAP and H.hash(farmId, now, "big?") % 3 == 0
        and free(farmId, BY_ID.big) and offer(farmId, BY_ID.big) then
        store.set(farmId, "big", now)
        begin(farmId, BY_ID.big)
        return
    end
    local last = store.get(farmId, "revier", 0)
    for step = 1, #REVIERS do
        local revier = REVIERS[(last + step - 1) % #REVIERS + 1]
        for _, t in ipairs(H.order(TEMPLATES, farmId, now, "event", revier)) do
            if t.revier == revier and (count > 0 or t.small) and free(farmId, t) and offer(farmId, t) then
                begin(farmId, t)
                return
            end
        end
    end
end

---ist diesen Monat eine dran?
local function isDue(farmId)
    local now = AK.cal.monthNo()
    local since = store.get(farmId, "since")
    if since == nil then
        store.set(farmId, "since", now)
        return false
    end
    if now < since + 1 then
        return false
    end
    local ended = store.get(farmId, "end")
    if ended == nil then
        return true
    elseif now < ended + QUIET then
        return false
    end
    return now >= ended + LATEST or H.hash(farmId, now, "chance") % 2 == 0
end

local function fill()
    if not AK.cfg("enabled") or AK.book.broken then
        return
    end
    if not AK.cfg("bookEvents") then
        H.dropOffers({ev = true})
        return
    end
    if not H.canOffer() then
        return
    end
    local now = AK.cal.monthNo()
    for _, farmId in ipairs(H.farms()) do
        if store.get(farmId, "dealer", 0) > 0 and store.get(farmId, "dealer") < now then
            store.set(farmId, "dealer", nil)
            store.set(farmId, "dealerOn", nil)
        end
        if not isOpen(farmId) then
            close(farmId)
            if store.get(farmId, "tried", -1) ~= now and isDue(farmId) then
                store.set(farmId, "tried", now)
                pick(farmId)
            end
        end
    end
end

---------------------------------------------------------------------------------------------------
-- Haendlerwochen
---------------------------------------------------------------------------------------------------

-- im Laden laufen auch Paletten, BigBags und Sammelartikel ueber denselben Kauf (wie in FS25_Hofwirtschaft unterschieden)
local GOODS_TYPES = {pallet = true, bigbag = true, treesaplingpallet = true, multipleitempurchase = true}

local function isMachine(v)
    if type(v) ~= "table" or v.isPallet == true or v.spec_pallet ~= nil or v.spec_bigBag ~= nil
        or v.spec_multipleItemPurchase ~= nil then
        return false
    end
    local typ = type(v.typeName) == "string" and string.lower(v.typeName) or ""
    return not GOODS_TYPES[string.match(typ, "([^%.]*)$")]
end

---Server: nach einem gelungenen Maschinenkauf im Laden 15 % Rueckgeld, einmal; zaehlt nicht als Einkommen (MoneyType.OTHER).
---Haengt an BuyVehicleData.onBought, darum zaehlen Werkstatt-Umbauten und Mieten nicht.
function AK.onVehicleBought(data, vehicles, state)
    if g_server == nil or type(data) ~= "table" or data.leaseVehicle == true or data.isFreeOfCharge == true
        or state ~= (VehicleLoadingState ~= nil and VehicleLoadingState.OK or 1) then
        return
    end
    local farmId, price = data.ownerFarmId, tonumber(data.price) or 0
    if farmId == nil or price < DEALER_MIN or not store.get(farmId, "dealerOn") then
        return
    end
    local machine = false
    for _, v in pairs(type(vehicles) == "table" and vehicles or {}) do
        machine = machine or isMachine(v)
    end
    if not machine then
        return
    end
    local back = math.min(DEALER_MAX, math.floor(price * DEALER_SHARE))
    store.set(farmId, "dealerOn", nil)
    store.set(farmId, "dealer", nil)
    close(farmId)
    g_currentMission:addMoney(back, farmId, MoneyType.OTHER, true, true)
    AK.notifyFarm(farmId, "ak_hm_farm_dealer", "$" .. back)
end

AK.hookAppend(BuyVehicleData, "onBought", function(data, vehicles, state)
    local ok, err = pcall(AK.onVehicleBought, data, vehicles, state)
    if not ok then
        AK.log("Fehler beim Haendlerrabatt: %s", tostring(err))
    end
end, "BuyVehicleData.onBought")

local function entries(farmId)
    local untilMonth = store.get(farmId, "dealer", 0)
    if not AK.cfg("bookEvents") or untilMonth <= 0 or untilMonth < AK.cal.monthNo() then
        return {}
    end
    local month = "@akb_month_" .. AK.cal.periodOf(untilMonth)
    if store.get(farmId, "dealerOn") then
        return {{key = "dealer", revier = "acker", title = "@ak_hm_ev_title_dealer", lines = {"@ak_hm_ev_dealer_on|" .. month}, buttons = {}}}
    end
    return {{key = "dealer", revier = "acker", title = "@ak_hm_ev_title_dealer",
        lines = {"@ak_hm_ev_dealer", "@ak_hm_ev_dealer_until|" .. month},
        buttons = {{id = "join", text = "@ak_hm_btn_dealer"}}}}
end

local function action(farmId, key, id)
    if id ~= "join" or store.get(farmId, "dealer", -1) < AK.cal.monthNo() then
        return false, "akb_err_gone"
    end
    store.set(farmId, "dealerOn", true)
    return true, "ak_hm_ok_dealer"
end

if AK.special ~= nil then
    AK.special.register("events", {entries = entries, action = action})
end

---------------------------------------------------------------------------------------------------

-- fertige Gelegenheit: keine "Geschafft"-Meldung je Gruppe, die Lieferung meldet sich selbst
H.groupHooks.ev = function(c, group, g, ok, sum)
    close(g.farmId)
    if ok then
        AK.notifyFarm(g.farmId, "ak_hm_farm_done", "@ak_hm_ev_title_" .. g.id, "$" .. math.floor(sum + 0.5))
    end
end

local due = false

AK.registerModule("gelegenheiten", {
    onLoaded = function()
        due = true
    end,
    onHour = function()
        due = true
    end,
    onSecond = function()
        if g_server == nil or not due or AK.isFieldStateOld() then
            return
        end
        due = false
        fill()
    end,
    onFarmDeleted = function(farmId)
        store.clear(farmId)
    end,
    onDeleteMap = function()
        due = false
    end
})

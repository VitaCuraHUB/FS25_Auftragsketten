-- FS25_Auftragsketten - Auftragsbuch: gemeinsames Vorhaben "Das Dorffest am alten Speicher" und "Unsere Hofmarke"
--
-- Vier Etappen ohne Frist. Jede Etappe hat zwei Haelften, jede zahlt fuer sich, sind beide voll kommt ein gemeinsamer Bonus.
-- Je Haelfte reicht eine von drei Waren: der Hof waehlt im Buch. Danach nimmt ein Grosshaendler je Monat einen Posten mit
-- 5 % Zuschlag (hoechstens 2.000 Euro). Keine Fristen, die etwas kosten.

local AK = Auftragsketten
local H = AK.hm

AK.registerDefaults({
    bookProject = true      -- Dorffest und Unsere Hofmarke
})

local MONTHS = 12           -- so lange laeuft eine Haelfte; verpasst sie doch, ist sie wieder frei
local MARK_SHARE, MARK_MAX = 0.05, 2000
local GIFT_SHARE = 0.3      -- so viel gibt es, falls ein Geraet nicht kommen kann

local KITCHEN = {"FLOUR", "BREAD", "CHEESE", "BUTTER", "CANOLA_OIL", "SUNFLOWER_OIL", "HM_FARMSNACK", "HM_HONEYCAKE"}

-- Haelfte: wares = eine davon reicht; pair = zusaetzlicher Weg mit zwei verschiedenen Waren
H.STAGES = {
    {a = {money = 4000, wares = {"BOARDS", "WOOD", "STONE"}}, b = {money = 4000, wares = {"EGG", "HONEY", "MILK"}}, joint = 2000},
    {a = {money = 6000, wares = {"ROOFPLATES", "CEMENT", "STRAW"}}, b = {money = 6000, wares = {"WOOL", "MANURE", "DRYGRASS_WINDROW"}},
        joint = 3000},
    {a = {money = 8000, wares = {"FLOUR", "CANOLA_OIL", "POTATO"}}, b = {money = 8000, wares = {"CHEESE", "BUTTER", "TOMATO"}},
        joint = 4000},
    {a = {money = 10000, wares = {"HM_FARMBEER"}, pair = KITCHEN}, b = {money = 10000, wares = {"HM_FARMBASKET"}}, joint = 6000,
        gift = true}
}
local MARK_WARES = {"HM_FARMBASKET", "HM_CELLARCHEESE", "HM_WINE", "HM_FARMBEER", "HM_HONEYCAKE", "HM_FARMSNACK", "CHEESE", "BREAD",
    "FLOUR", "HONEY", "FABRIC"}

local store = H.store("project")

local function stageOf(farmId)
    return store.get(farmId, "stage", 1)
end

local function maxLiters(name, stage)
    local bulk = name == "STRAW" or name == "WOOD" or name == "STONE" or name == "POTATO" or name == "MANURE" or name == "DRYGRASS_WINDROW"
    return (bulk and 3000 or 500) * stage
end

---Ware fuer eine Haelfte: {name, liters, station, price} oder nil
local function wareOf(farmId, name, stage)
    if H.isBusy(farmId, name) then
        return nil
    end
    local liters = H.quantity(farmId, name, maxLiters(name, stage))
    local station = liters ~= nil and H.station(farmId, name, false) or nil
    return station ~= nil and {name = name, liters = liters, station = station.id, price = station.price} or nil
end

---Wahlmoeglichkeiten einer Haelfte: {id, wares}
local function choices(farmId, side, spec, stage)
    local list = {}
    for _, name in ipairs(H.substitute(spec.wares, spec.pair ~= nil)) do
        local ware = wareOf(farmId, name, stage)
        if ware ~= nil then
            table.insert(list, {id = "half:" .. side .. ":" .. name, wares = {ware}})
        end
    end
    if spec.pair ~= nil then
        local wares, used = {}, {}
        for _, name in ipairs(H.order(spec.pair, farmId, "pair", stage)) do
            local ware = #wares < 2 and not used[name] and wareOf(farmId, name, stage) or nil
            if ware ~= nil then
                used[name] = true
                table.insert(wares, ware)
            end
        end
        if #wares == 2 then
            table.insert(list, {id = "half:" .. side .. ":pair", wares = wares})
        end
    end
    return list
end

---was diese Haelfte noch zahlt (nach einer halb erfuellten weniger)
local function halfMoney(farmId, stage, side, spec, parts)
    return H.restBonus(store, farmId, stage .. "." .. side .. ".paid", spec.money, parts or 1)
end

local function isRunning(farmId, side)
    for _, c in pairs(AK.book.contracts) do
        local g = H.parseGroup(c.group)
        if g ~= nil and g.kind == "proj" and g.farmId == farmId and g.id == side then
            return true
        end
    end
    return false
end

---"Bretter und Staemme": Namen der Waren einer Wahl als Textwert
local function namesOf(wares)
    local parts = {}
    for _, w in ipairs(wares) do
        table.insert(parts, "~" .. w.name)
    end
    return parts
end

local function choiceText(choice)
    if #choice.wares == 2 then
        return "@ak_hm_proj_pair|" .. table.concat(namesOf(choice.wares), "|")
    end
    return "@ak_hm_proj_bring|" .. namesOf(choice.wares)[1] .. "|#" .. choice.wares[1].liters
end

---------------------------------------------------------------------------------------------------
-- Anzeige und Wahl
---------------------------------------------------------------------------------------------------

local function stageEntry(farmId)
    local stage = stageOf(farmId)
    local spec = H.STAGES[stage]
    if spec == nil then
        return nil
    end
    local lines, options, open = {"@ak_hm_proj_" .. stage}, {}, false
    for _, side in ipairs({"a", "b"}) do
        local label = "@ak_hm_proj_half_" .. side
        local half = spec[side]
        if store.get(farmId, stage .. "." .. side) then
            table.insert(lines, "@ak_hm_proj_done|" .. label)
            open = true
        elseif isRunning(farmId, side) then
            table.insert(lines, "@ak_hm_proj_running|" .. label .. "|$" .. halfMoney(farmId, stage, side, half))
            open = true
        else
            local list = choices(farmId, side, half, stage)
            local wares = {}
            for i, name in ipairs(H.substitute(half.wares, half.pair ~= nil)) do
                wares[i] = "~" .. name
            end
            local want = half.pair ~= nil and "pair" or #wares
            table.insert(lines, "@ak_hm_proj_want_" .. want .. "|" .. label .. "|" .. table.concat(wares, "|") .. "|$"
                .. halfMoney(farmId, stage, side, half))
            for _, choice in ipairs(list) do
                table.insert(options, {id = choice.id, text = choiceText(choice)})
            end
            open = open or #list > 0
        end
    end
    if not open then
        return nil
    end
    table.insert(lines, "@ak_hm_proj_joint|$" .. spec.joint)
    local buttons = {}
    if #options > 0 then
        buttons[1] = {id = "half", text = "@ak_hm_btn_proj", options = options}
    end
    return {key = "stage", revier = "zusammen", title = "@ak_hm_proj_title|" .. stage, lines = lines, buttons = buttons}
end

local function giftEntry(farmId)
    local options = {}
    for i = 1, 2 do
        local name = store.get(farmId, "gift" .. i .. ".name")
        if name ~= nil then
            table.insert(options, {id = "gift:" .. i, text = name})
        end
    end
    if #options == 0 then
        return nil
    end
    return {key = "gift", revier = "zusammen", title = "@ak_hm_gift_title", lines = {"@ak_hm_gift_text"},
        buttons = {{id = "gift", text = "@ak_hm_btn_gift", options = options}}}
end

local function entries(farmId)
    if not AK.cfg("bookProject") or not H.canOffer() then
        return {}
    end
    local list = {}
    local gift = giftEntry(farmId)
    if gift ~= nil then
        table.insert(list, gift)
    end
    local stage = stageEntry(farmId)
    if stage ~= nil then
        table.insert(list, stage)
    end
    return list
end

local function chooseHalf(farmId, id)
    local side, ware = string.match(id, "^half:([ab]):(.+)$")
    local stage = stageOf(farmId)
    local spec = H.STAGES[stage]
    if side == nil or spec == nil or store.get(farmId, stage .. "." .. side) or isRunning(farmId, side) then
        return false, "akb_err_gone"
    end
    for _, choice in ipairs(choices(farmId, side, spec[side], stage)) do
        if choice.id == id then
            H.splitBonus(choice.wares, halfMoney(farmId, stage, side, spec[side], #choice.wares))
            local group = H.makeGroup("proj", side, stage, farmId)
            if not H.offer(farmId, group, choice.wares, {revier = "zusammen", chapter = stage, months = MONTHS,
                customerName = AK.text("ak_hm_who_proj")}) then
                return false, "akb_err_unknown"
            end
            local ok, textKey, args = H.accept(farmId, group, "")
            if not ok then
                H.dropGroup(group)      -- die Haelfte bleibt zur Wahl
            end
            return ok, textKey, args
        end
    end
    return false, "akb_err_gone"
end

local function chooseGift(farmId, id)
    local i = tonumber(string.match(id, "^gift:(%d)$"))
    local name = i ~= nil and store.get(farmId, "gift" .. i .. ".name") or nil
    if name == nil then
        return false, "akb_err_gone"
    end
    local price = store.get(farmId, "gift" .. i .. ".price", 0)
    AK.giveVehicle(farmId, {xml = store.get(farmId, "gift" .. i .. ".xml"), name = name, price = price, kind = ""},
        math.floor(price * GIFT_SHARE))
    for n = 1, 2 do
        store.set(farmId, "gift" .. n .. ".name", nil)
        store.set(farmId, "gift" .. n .. ".xml", nil)
        store.set(farmId, "gift" .. n .. ".price", nil)
    end
    return true, "ak_hm_ok_gift"
end

local function action(farmId, key, id)
    if key == "gift" then
        return chooseGift(farmId, id)
    end
    return chooseHalf(farmId, id)
end

if AK.special ~= nil then
    AK.special.register("project", {entries = entries, action = action})
end

---------------------------------------------------------------------------------------------------
-- Etappe fertig
---------------------------------------------------------------------------------------------------

local function finishStage(farmId, stage)
    local spec = H.STAGES[stage]
    store.set(farmId, "stage", stage + 1)
    store.set(farmId, stage .. ".a", nil)
    store.set(farmId, stage .. ".b", nil)
    store.set(farmId, stage .. ".a.paid", nil)
    store.set(farmId, stage .. ".b.paid", nil)
    AK.pay(farmId, spec.joint)
    AK.notifyFarm(farmId, "ak_hm_farm_stage", tostring(stage), "$" .. spec.joint)
    if spec.gift then
        for i, v in ipairs(H.pickGift(farmId, 2, 50000, "stage" .. stage)) do
            store.set(farmId, "gift" .. i .. ".name", v.name)
            store.set(farmId, "gift" .. i .. ".xml", v.xml)
            store.set(farmId, "gift" .. i .. ".price", v.price)
        end
    end
    if AK.fund ~= nil and AK.fund.onStage ~= nil then
        AK.fund.onStage(farmId, spec.a.money + spec.b.money + spec.joint)
    end
end

H.groupHooks.proj = function(c, group, g, ok, sum, paid)
    local farmId, side, stage = g.farmId, g.id, g.chapter
    if stage ~= stageOf(farmId) or H.STAGES[stage] == nil then
        return
    elseif not ok then
        if paid > 0 then
            local key = stage .. "." .. side .. ".paid"
            store.set(farmId, key, store.get(farmId, key, 0) + paid)
        end
        return
    end
    store.set(farmId, stage .. "." .. side, true)
    AK.notifyFarm(farmId, "ak_hm_farm_done", "@ak_hm_who_proj", "$" .. math.floor(sum + 0.5))
    if store.get(farmId, stage .. ".a") and store.get(farmId, stage .. ".b") then
        finishStage(farmId, stage)
    end
end

H.groupHooks.mark = function(c, group, g, ok, sum)
    if ok then
        AK.notifyFarm(g.farmId, "ak_hm_farm_done", "@ak_hm_who_mark", "$" .. math.floor(sum + 0.5))
    end
end

---------------------------------------------------------------------------------------------------
-- Unsere Hofmarke: nach der vierten Etappe je Monat ein Posten Hofware
---------------------------------------------------------------------------------------------------

local function offerMark(farmId)
    local now = AK.cal.monthNo()
    if stageOf(farmId) <= #H.STAGES or store.get(farmId, "mark.month", -1) >= now or H.hasGroup(farmId, "mark")
        or H.openOffers(farmId) >= H.MAX_OFFERS then
        return
    end
    local ware = H.pickWare(farmId, MARK_WARES, 8000, nil, "mark", now)
    if ware == nil then
        return
    end
    ware.bonus = math.max(100, math.min(MARK_MAX, AK.round100(ware.liters * ware.price * MARK_SHARE)))
    if H.offer(farmId, H.makeGroup("mark", "posten", now, farmId), {ware}, {revier = "zusammen",
        customerName = AK.text("ak_hm_who_mark")}) then
        store.set(farmId, "mark.month", now)
        H.news(farmId)
    end
end

local due = false

AK.registerModule("dorffest", {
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
        if not AK.cfg("bookProject") then
            H.dropOffers({mark = true})
            return
        end
        if H.canOffer() then
            for _, farmId in ipairs(H.farms()) do
                offerMark(farmId)
            end
        end
    end,
    onFarmDeleted = function(farmId)
        store.clear(farmId)
    end,
    onDeleteMap = function()
        due = false
    end
})

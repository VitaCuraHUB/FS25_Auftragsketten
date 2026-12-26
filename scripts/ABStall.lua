-- FS25_Auftragsketten - Auftragsbuch: Vorzeigen, Herdennamen, Herbstschau
--
-- Vorzeigen: beim Monatswechsel sind Futter, Wasser und Stroh eines Stalls voll, dann kommt jemand vorbei (hoechstens ein
-- Stall je Monat, jede Tierart gleich). Herbstschau: einmal im Jahr. Herdennamen stehen auch in Kundentexten.
-- Keine Strafen: wer nichts vorzeigt, bekommt nichts und verliert nichts.

local AK = Auftragsketten
local H = AK.hm

AK.registerDefaults({
    bookStall = true        -- Vorzeigen, Herbstschau, Herdennamen, Kundenpaket des Monats
})

local FULL = 0.9            -- ab hier gelten Futter, Wasser und Stroh als voll
local CARED = 0.5           -- ab hier gilt eine Herde fuer die Herbstschau als versorgt
local SHOW_PERIOD = 8       -- Oktober (1 = Maerz)
local SHOW_MAX = 3          -- so viele Preise je Herbstschau
local NAME_COUNT = 16
local NAME_MAX = 24         -- Zeichen

local store = H.store("stall")

local function ownerOf(p)
    return p.getOwnerFarmId ~= nil and p:getOwnerFarmId() or nil
end

local function uidOf(p)
    local id = p.getUniqueId ~= nil and p:getUniqueId() or p.uniqueId
    return id ~= nil and tostring(id) or nil
end

---Tierart eines Stalls als Name, sonst "ANIMAL"
local function typeName(p)
    local ok, name = pcall(function()
        return g_currentMission.animalSystem:getTypeByIndex(p:getAnimalTypeIndex()).name
    end)
    return ok and name or "ANIMAL"
end

local function isPond(p)
    local spec = p.spec_productionPoint
    local point = spec ~= nil and spec.productionPoint or nil
    local fish = g_fillTypeManager:getFillTypeIndexByName("FISH")
    if point == nil or fish == nil then
        return false
    end
    for _, production in ipairs(point.productions or {}) do
        for _, output in ipairs(production.outputs or {}) do
            if output.type == fish then
                return true
            end
        end
    end
    return false
end

---alle Staelle, Bienen und Teiche eines Hofs: {placeable, uid, kind (Tierart, "BEE", "FISH")}
local function herdsOf(farmId)
    local list = {}
    local system = g_currentMission ~= nil and g_currentMission.placeableSystem or nil
    for _, p in pairs(system ~= nil and system.placeables or {}) do
        local kind = nil
        if p.spec_husbandryAnimals ~= nil then
            if ownerOf(p) == farmId and (p:getNumOfAnimals() or 0) > 0 then
                kind = typeName(p)
            end
        elseif p.spec_beehive ~= nil then
            if ownerOf(p) == farmId then
                kind = "BEE"
            end
        elseif ownerOf(p) == farmId and isPond(p) then
            kind = "FISH"
        end
        local uid = kind ~= nil and uidOf(p) or nil
        if uid ~= nil then
            table.insert(list, {placeable = p, uid = uid, kind = kind})
        end
    end
    table.sort(list, function(a, b) return a.uid < b.uid end)
    return list
end

local NAME_KIND = {BEE = "ak_hm_herd_kind_bee", FISH = "ak_hm_herd_kind_pond"}

local function herdName(farmId, herd)
    local own = store.get(farmId, "name:" .. herd.uid)
    if own ~= nil then
        return own
    end
    local word = AK.text("ak_hm_herd_name_" .. (H.hash(farmId, herd.uid) % NAME_COUNT + 1))
    return AK.text(NAME_KIND[herd.kind] or "ak_hm_herd_kind_stall", word)
end

---Namen der Herden eines Hofs fuer die Seite und Kundentexte: {name, kind, uid}
local function namesOf(farmId)
    local list = {}
    for _, herd in ipairs(herdsOf(farmId)) do
        table.insert(list, {name = herdName(farmId, herd), kind = herd.kind, uid = herd.uid})
    end
    return list
end

---Fuellstand 0..1; nil = der Stall braucht das nicht
local function level(p, ft)
    local capacity = p.getHusbandryCapacity ~= nil and p:getHusbandryCapacity(ft) or 0
    if capacity == nil or capacity <= 0 then
        return nil
    end
    return (p:getHusbandryFillLevel(ft) or 0) / capacity
end

---Futter, Wasser, Stroh eines Stalls: kleinster Fuellstand (0..1), nil = nicht messbar
local function supplyOf(p)
    local ok, result = pcall(function()
        if p.getTotalFood == nil or p.getFoodCapacity == nil then
            return nil
        end
        local min = p:getTotalFood() / math.max(1, p:getFoodCapacity())
        local water = p.spec_husbandryWater
        if water ~= nil and not water.automaticWaterSupply then
            min = math.min(min, level(p, water.fillType or FillType.WATER) or 1)
        end
        local straw = p.spec_husbandryStraw
        if straw ~= nil then
            min = math.min(min, level(p, straw.inputFillType or FillType.STRAW) or 1)
        end
        return min
    end)
    return ok and result or nil
end

local function prize(...)
    return 2000 + H.hash(...) % 11 * 100
end

---Vorzeigen: ein voller Stall je Monat bekommt 2.000 bis 3.000 Euro
local function showStalls(farmId, monthNo)
    if store.get(farmId, "show.month", -1) >= monthNo then
        return
    end
    local full = {}
    for _, herd in ipairs(herdsOf(farmId)) do
        if herd.placeable.spec_husbandryAnimals ~= nil then
            local supply = supplyOf(herd.placeable)
            if supply ~= nil and supply >= FULL then
                table.insert(full, herd)
            end
        end
    end
    local herd = H.order(full, farmId, monthNo, "show")[1]
    if herd == nil then
        return
    end
    store.set(farmId, "show.month", monthNo)
    local money = prize(farmId, monthNo, "money")
    AK.pay(farmId, money)
    AK.notifyFarm(farmId, "ak_hm_farm_show", herdName(farmId, herd), "$" .. money)
end

---Herbstschau: je versorgter Tierart eine Kategorie und der Schaukorb, hoechstens drei
local function autumnShow(farmId, monthNo, period)
    if period ~= SHOW_PERIOD or store.get(farmId, "schau.month", -1) >= monthNo then
        return
    end
    local categories, seen = {}, {}
    for _, herd in ipairs(herdsOf(farmId)) do
        if herd.placeable.spec_husbandryAnimals ~= nil and not seen[herd.kind] then
            local supply = supplyOf(herd.placeable)
            if supply ~= nil and supply >= CARED then
                seen[herd.kind] = true
                table.insert(categories, herd.kind)
            end
        end
    end
    if AK.supply ~= nil and AK.supply.onHand ~= nil and (AK.supply.onHand(farmId, "HM_FARMBASKET") or 0) >= 100 then
        table.insert(categories, 1, "basket")
    end
    if #categories == 0 then
        return
    end
    store.set(farmId, "schau.month", monthNo)
    local sum, count = 0, math.min(SHOW_MAX, #categories)
    for i = 1, count do
        sum = sum + prize(farmId, monthNo, categories[i])
    end
    AK.pay(farmId, sum)
    AK.notifyFarm(farmId, "ak_hm_farm_autumn", tostring(count), "$" .. sum)
end

---------------------------------------------------------------------------------------------------
-- Anzeige unter "Besonderes"
---------------------------------------------------------------------------------------------------

local function entries(farmId)
    if not AK.cfg("bookStall") or not AK.cfg("enabled") then
        return {}
    end
    local names = namesOf(farmId)
    if #names == 0 then
        return {}
    end
    local lines, options = {"@ak_hm_show_text"}, {}
    for _, herd in ipairs(names) do
        table.insert(lines, herd.name)
        table.insert(options, {id = "name:" .. herd.uid, text = herd.name})
    end
    return {{key = "herds", revier = "stall", title = "@ak_hm_title_herds", lines = lines,
        buttons = {{id = "rename", text = "@ak_hm_btn_rename", options = options}}, herds = names}}
end

---neuen Namen setzen; ohne Text kommt der naechste aus der Liste
local function action(farmId, key, id)
    local uid, text = string.match(id, "^name:([^:]+):?(.*)$")
    for _, herd in ipairs(uid ~= nil and herdsOf(farmId) or {}) do
        if herd.uid == uid then
            text = string.gsub(text, "[%c|@~#%$]", "")
            text = string.match(text, "^%s*(.-)%s*$") or ""
            local n = 0
            for first in string.gmatch(text, "[%z\1-\127\194-\244][\128-\191]*") do
                n = n + 1
                if n > NAME_MAX then
                    return false, "ak_hm_err_name"
                end
            end
            if n == 0 then
                local pick = (store.get(farmId, "pick:" .. uid, H.hash(farmId, uid) % NAME_COUNT + 1) % NAME_COUNT) + 1
                store.set(farmId, "pick:" .. uid, pick)
                text = AK.text(NAME_KIND[herd.kind] or "ak_hm_herd_kind_stall", AK.text("ak_hm_herd_name_" .. pick))
            end
            store.set(farmId, "name:" .. uid, text)
            return true, "ak_hm_ok_named"
        end
    end
    return false, "akb_err_gone"
end

if AK.special ~= nil then
    AK.special.register("stall", {entries = entries, action = action})
end

AK.registerModule("stall", {
    onSecond = function()
        if g_server ~= nil and not AK.cfg("bookStall") then
            H.dropOffers({pack = true})
        end
    end,
    onMonth = function(monthNo, period)
        if not AK.cfg("bookStall") or not AK.cfg("enabled") or AK.book.broken then
            return
        end
        for _, farmId in ipairs(H.farms()) do
            showStalls(farmId, monthNo)
            autumnShow(farmId, monthNo, period)
        end
    end,
    onFarmDeleted = function(farmId)
        store.clear(farmId)
    end
})

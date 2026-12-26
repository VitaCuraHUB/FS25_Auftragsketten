-- FS25_Auftragsketten - Auftragsbuch: Vorzeigen auf Einladung, Herdennamen, Herbstschau auf Anmeldung
--
-- Geld gibt es nur nach einem Knopfdruck: Besuch einladen (ein Stall je Monat, er kommt beim Monatswechsel) oder im September
-- und Oktober zur Herbstschau anmelden (ausgezahlt beim Wechsel in den November). Herdennamen stehen auch in Kundentexten.
-- Keine Strafen: wer nichts tut oder nicht ganz fertig ist, bekommt nichts und verliert nichts.

local AK = Auftragsketten
local H = AK.hm

AK.registerDefaults({
    bookStall = true        -- Vorzeigen, Herbstschau, Herdennamen, Kundenpaket des Monats
})

local FULL = 0.9            -- ab hier gelten Futter, Wasser und Stroh als voll
local CARED = 0.5           -- ab hier gilt eine Herde fuer die Herbstschau als versorgt
local VISIT_BASE, VISIT_PER_ANIMAL, VISIT_MAX = 500, 60, 2500
local VISIT_GAP = 3         -- derselbe Stall wird fruehestens so viele Monate spaeter wieder besucht
local SHOW_FROM, SHOW_TO = 7, 8         -- Anmeldung September und Oktober (1 = Maerz)
local SHOW_PAY = 9          -- ausgezahlt beim Wechsel in den November
local SHOW_BASE, SHOW_PER_ANIMAL, SHOW_PRIZE_MAX = 800, 50, 2000
local SHOW_MAX = 3          -- so viele Preise je Herbstschau
local BASKET_PRIZE, BASKET_LITERS = 1500, 100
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

---------------------------------------------------------------------------------------------------
-- Besuch auf Einladung
---------------------------------------------------------------------------------------------------

---Staelle mit Tieren eines Hofs
local function stallsOf(farmId)
    local list = {}
    for _, herd in ipairs(herdsOf(farmId)) do
        if herd.placeable.spec_husbandryAnimals ~= nil then
            table.insert(list, herd)
        end
    end
    return list
end

local function findStall(farmId, uid)
    for _, herd in ipairs(stallsOf(farmId)) do
        if herd.uid == uid then
            return herd
        end
    end
    return nil
end

---der eingeladene Stall, solange er noch da ist und Tiere hat
local function invitedStall(farmId)
    local uid = store.get(farmId, "invite")
    return uid ~= nil and findStall(farmId, uid) or nil
end

---Staelle, die sich jetzt einladen lassen: messbar und nicht erst vor kurzem besucht
local function inviteChoices(farmId)
    local list = {}
    if invitedStall(farmId) ~= nil then
        return list
    end
    local due = AK.cal.monthNo() + 1       -- dann kaeme der Besuch
    for _, herd in ipairs(stallsOf(farmId)) do
        if due - store.get(farmId, "visit:" .. herd.uid, -VISIT_GAP) >= VISIT_GAP and supplyOf(herd.placeable) ~= nil then
            table.insert(list, herd)
        end
    end
    return list
end

local function invite(farmId, uid)
    for _, herd in ipairs(inviteChoices(farmId)) do
        if herd.uid == uid then
            store.set(farmId, "invite", uid)
            store.set(farmId, "invite.month", AK.cal.monthNo())
            return true, "ak_hm_ok_invited"
        end
    end
    return false, "akb_err_gone"
end

---Monatswechsel: der eingeladene Besuch kommt, auch nach uebersprungenen Monaten nur einmal
local function visit(farmId, monthNo)
    local uid = store.get(farmId, "invite")
    if uid == nil or monthNo <= store.get(farmId, "invite.month", 0) then
        return
    end
    store.set(farmId, "invite", nil)
    store.set(farmId, "invite.month", nil)
    local herd = findStall(farmId, uid)
    if herd == nil then
        return      -- verkauft oder leer: die Einladung verfaellt
    end
    local supply = supplyOf(herd.placeable)
    if supply == nil or supply < FULL then
        AK.notifyFarm(farmId, "ak_hm_farm_visit_miss", herdName(farmId, herd))
        return
    end
    local money = math.min(VISIT_MAX, AK.round100(VISIT_BASE + VISIT_PER_ANIMAL * herd.placeable:getNumOfAnimals()))
    store.set(farmId, "visit:" .. uid, monthNo)
    AK.pay(farmId, money)
    AK.notifyFarm(farmId, "ak_hm_farm_show", herdName(farmId, herd), "$" .. money)
end

---------------------------------------------------------------------------------------------------
-- Herbstschau auf Anmeldung
---------------------------------------------------------------------------------------------------

---monthNo der naechsten Auszahlung im November; nil = gerade keine Anmeldung moeglich
local function showMonth()
    local period = AK.cal.period()
    if period < SHOW_FROM or period > SHOW_TO then
        return nil
    end
    return AK.cal.monthNo() + SHOW_PAY - period
end

local function canRegister(farmId)
    local due = showMonth()
    return due ~= nil and store.get(farmId, "show.last", -1) < due and #stallsOf(farmId) > 0
end

local function registerShow(farmId)
    if not canRegister(farmId) then
        return false, "akb_err_gone"
    end
    local due = showMonth()
    store.set(farmId, "show.due", due)
    store.set(farmId, "show.last", due)
    return true, "ak_hm_ok_registered"
end

---Preise: je Tierart mit versorgten Tieren einer und der Schaukorb, die hoechsten zuerst, hoechstens drei
local function prizes(farmId)
    local animals = {}
    for _, herd in ipairs(stallsOf(farmId)) do
        local supply = supplyOf(herd.placeable)
        if supply ~= nil and supply >= CARED then
            animals[herd.kind] = (animals[herd.kind] or 0) + herd.placeable:getNumOfAnimals()
        end
    end
    local list = {}
    for _, count in pairs(animals) do
        table.insert(list, math.min(SHOW_PRIZE_MAX, SHOW_BASE + SHOW_PER_ANIMAL * count))
    end
    if #list > 0 and AK.supply ~= nil and AK.supply.onHand ~= nil
        and (AK.supply.onHand(farmId, "HM_FARMBASKET") or 0) >= BASKET_LITERS then
        table.insert(list, BASKET_PRIZE)
    end
    table.sort(list, function(a, b) return a > b end)
    return list
end

local function autumnShow(farmId, monthNo)
    local due = store.get(farmId, "show.due")
    if due == nil or monthNo < due then
        return
    end
    store.set(farmId, "show.due", nil)
    local list = prizes(farmId)
    if #list == 0 then
        AK.notifyFarm(farmId, "ak_hm_farm_autumn_miss")
        return
    end
    local sum, count = 0, math.min(SHOW_MAX, #list)
    for i = 1, count do
        sum = sum + list[i]
    end
    AK.pay(farmId, sum)
    AK.notifyFarm(farmId, "ak_hm_farm_autumn", tostring(count), "$" .. sum)
end

---------------------------------------------------------------------------------------------------
-- Anzeige unter "Besonderes"
---------------------------------------------------------------------------------------------------

---Zeilen und Knoepfe fuer Besuch und Herbstschau
local function addInvitations(farmId, lines, buttons)
    local invited = invitedStall(farmId)
    if invited ~= nil then
        table.insert(lines, "@ak_hm_invite_wait|" .. herdName(farmId, invited))
    else
        local options = {}
        for _, herd in ipairs(inviteChoices(farmId)) do
            table.insert(options, {id = "visit:" .. herd.uid, text = "@ak_hm_invite_opt|" .. herdName(farmId, herd)})
        end
        if #options > 0 then
            table.insert(lines, "@ak_hm_invite_text")
            table.insert(buttons, {id = "invite", text = "@ak_hm_btn_invite", options = options})
        end
    end
    if store.get(farmId, "show.due") ~= nil then
        table.insert(lines, "@ak_hm_autumn_wait")
    elseif canRegister(farmId) then
        table.insert(lines, "@ak_hm_autumn_text")
        table.insert(buttons, {id = "show", text = "@ak_hm_btn_show"})
    end
end

local function entries(farmId)
    if not AK.cfg("bookStall") or not AK.cfg("enabled") then
        return {}
    end
    local names = namesOf(farmId)
    if #names == 0 then
        return {}
    end
    local lines, buttons, rename = {}, {}, {}
    addInvitations(farmId, lines, buttons)
    for _, herd in ipairs(names) do
        table.insert(lines, herd.name)
        table.insert(rename, {id = "name:" .. herd.uid, text = "@ak_hm_rename_opt|" .. herd.name})
    end
    table.insert(buttons, {id = "rename", text = "@ak_hm_btn_rename", options = rename})
    return {{key = "herds", revier = "stall", title = "@ak_hm_title_herds", lines = lines, buttons = buttons, herds = names}}
end

---neuen Namen setzen; ohne Text kommt der naechste aus der Liste
local function rename(farmId, id)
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

local function action(farmId, key, id)
    if id == "show" then
        return registerShow(farmId)
    end
    local uid = string.match(id, "^visit:(.+)$")
    if uid ~= nil then
        return invite(farmId, uid)
    end
    return rename(farmId, id)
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
    onMonth = function(monthNo)
        if not AK.cfg("bookStall") or not AK.cfg("enabled") or AK.book.broken then
            return
        end
        for _, farmId in ipairs(H.farms()) do
            visit(farmId, monthNo)
            autumnShow(farmId, monthNo)
        end
    end,
    onFarmDeleted = function(farmId)
        store.clear(farmId)
    end
})

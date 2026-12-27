-- FS25_Auftragsketten - Auftragsbuch: Kunden (Bauern der Karte, Verkaufsstellen), Ruf, Hof-Rollen
--
-- Schluessel eines Kunden: "npc:" und Name des Bauern, "station:" und uniqueId des Gebaeudes der Verkaufsstelle.

local AK = Auftragsketten

-- gemeinsame Helfer von ABCustomers.lua, ABDelivery.lua und ABShared.lua
AK.trade = {}
local trade = AK.trade

AK.registerDefaults({
    -- Ruf: Stufe 1 Neukunde, 2 Bekannt, 3 Stammkunde, 4 Vertrauter
    repLevel2 = 3, repLevel3 = 8, repLevel4 = 16,   -- ab so vielen Punkten
    repBonus2 = 2, repBonus3 = 5, repBonus4 = 8,    -- Zuschlag auf den Bonus in Prozentpunkten
    repExtraMonths = 1,                             -- Stufe 4: so viele Monate laengere Fristen
    repDone = 1, repDoneBig = 2, repLost = 1        -- Punkte: erfuellt / gross oder gemeinsam erfuellt / gekuendigt oder verpasst
})

local MAX_LEVEL = 4
local LARGE_FROM_LEVEL = 2  -- grosse Vertraege erst ab dieser Stufe

---------------------------------------------------------------------------------------------------
-- Verkaufsstellen
---------------------------------------------------------------------------------------------------

local function getStationName(station, placeable)
    for _, object in ipairs({station, placeable}) do
        local ok, name = pcall(object.getName, object)
        if ok and name ~= nil and name ~= "" then
            return name
        end
    end
    return AK.text("akb_customer_station")
end

---Schluessel einer Verkaufsstelle, nil = keine (ein gerade gebautes, noch nie gespeichertes Gebaeude hat evtl. noch keinen)
function trade.getStationId(station)
    local placeable = station.owningPlaceable
    local id = placeable ~= nil and placeable:getUniqueId() or nil
    return id ~= "" and id or nil
end

---Wo steht die Verkaufsstelle? 0, 0 = unbekannt
local function getPosition(station)
    local rootNode = station.owningPlaceable ~= nil and station.owningPlaceable.rootNode or nil
    if rootNode == nil then
        return 0, 0
    end
    local x, _, z = getWorldTranslation(rootNode)
    return x, z
end

---Ort fuer "Auf Karte zeigen", siehe AKBookMenu.showOnMap
function trade.getPlace(station)
    local x, z = getPosition(station)
    return {name = getStationName(station, station.owningPlaceable), stationId = trade.getStationId(station) or "", x = x, z = z}
end

---Wohin muss die Ware eines laufenden Ernte- oder Ballenauftrags? nil = nirgends hin oder auf diesem PC noch nicht bekannt
function trade.getDropOff(mission)
    if mission == nil then
        return nil
    end
    -- beim Mitspieler sucht der Auftrag seine Stelle erst, wenn jemand sie braucht
    if mission.sellingStation == nil and mission.tryToResolveSellingStation ~= nil then
        pcall(mission.tryToResolveSellingStation, mission)
    end
    return mission.sellingStation ~= nil and trade.getPlace(mission.sellingStation) or nil
end

---alle Verkaufsstellen der Karte: Liste {id, name, station, owned, x, z}
function trade.getStations()
    local list = {}
    local system = g_currentMission ~= nil and g_currentMission.storageSystem or nil
    if system == nil then
        return list
    end
    for _, station in pairs(system:getUnloadingStations()) do
        -- auch Silos und Staelle stehen in dieser Liste
        if station.isSellingPoint and not station.hideFromPricesMenu and station.getEffectiveFillTypePrice ~= nil then
            local id = trade.getStationId(station)
            if id ~= nil then
                local owner = station.owningPlaceable:getOwnerFarmId()
                local x, z = getPosition(station)
                table.insert(list, {id = id, name = getStationName(station, station.owningPlaceable), station = station,
                    owned = owner ~= nil and owner ~= FarmManager.SPECTATOR_FARM_ID, x = x, z = z})
            end
        end
    end
    return list
end

---nil = gibt es nicht (mehr)
function trade.getStation(id)
    for _, s in ipairs(trade.getStations()) do
        if s.id == id then
            return s
        end
    end
    return nil
end

---------------------------------------------------------------------------------------------------
-- Kunden
---------------------------------------------------------------------------------------------------

local function getNpcTitle(npc)
    return npc.title or npc.name
end

---Kunde eines Felds: key, Anzeigename. Nur der Server fragt: fehlt in der Karte der Name, wuerfelt das Spiel an jedem PC anders.
function AK.customerOfField(field)
    local farmland = field ~= nil and field.farmland or nil
    local npc = farmland ~= nil and farmland.getNPC ~= nil and farmland:getNPC() or nil
    if npc == nil or npc.name == nil then
        return "npc:UNKNOWN", AK.text("akb_customer_unknown")
    end
    return "npc:" .. npc.name, getNpcTitle(npc)
end

---Server, nur lesen (g_currentMission.hofNachbarn, fuer das Dorfbrett): die Bauern der Karte, die auch Kunden sind,
---als Liste { name = Schluessel, title = Anzeigename }, fest nach Schluessel sortiert
function AK.getNeighbours()
    local out, seen = {}, {}
    for _, farmland in pairs(g_farmlandManager ~= nil and g_farmlandManager.farmlands or {}) do
        local npc = farmland.getNPC ~= nil and farmland:getNPC() or nil
        if npc ~= nil and npc.name ~= nil and not seen[npc.name] then
            seen[npc.name] = true
            out[#out + 1] = {name = npc.name, title = getNpcTitle(npc)}
        end
    end
    table.sort(out, function(a, b) return a.name < b.name end)
    return out
end

---Name, den der Server in einem Vertrag mit diesem Kunden festgehalten hat
local function getNameFromBook(key)
    for _, c in pairs(AK.book.contracts) do
        if c.customer == key then
            return c.customerName
        end
    end
    for _, list in pairs(AK.book.history) do
        for _, c in ipairs(list) do
            if c.customer == key then
                return c.customerName
            end
        end
    end
    return nil
end

---Angaben zu einem Kunden, auch beim Mitspieler. kind = "npc" oder "station"
function AK.getCustomer(key)
    local kind, id = string.match(key, "^(%a+):(.*)$")
    local customer = {key = key, kind = kind, npcName = "", stationId = ""}
    if kind == "station" then
        customer.stationId = id
        -- der Mitspieler kennt nur von Gebaeuden der Karte die uniqueId
        local s = trade.getStation(id)
        customer.name = s ~= nil and s.name or getNameFromBook(key) or AK.text("akb_customer_station")
    else
        customer.npcName = id
        local npc = g_npcManager ~= nil and g_npcManager:getNPCByName(id) or nil
        customer.name = npc ~= nil and getNpcTitle(npc) or getNameFromBook(key) or AK.text("akb_customer_unknown")
    end
    return customer
end

---------------------------------------------------------------------------------------------------
-- Ruf
---------------------------------------------------------------------------------------------------

function AK.getRep(farmId, key)
    local farm = AK.book.rep[farmId]
    return farm ~= nil and farm[key] or 0
end

---Stufe 1-4, Punkte bis zur naechsten Stufe (nil = hoechste Stufe)
function AK.getRepLevel(points)
    for level = 2, MAX_LEVEL do
        local need = AK.cfg("repLevel" .. level)
        if points < need then
            return level - 1, need - points
        end
    end
    return MAX_LEVEL, nil
end

---Stufe, die fuer Vorteile zaehlt. Sind die Kunden abgeschaltet, ist jeder Neukunde.
function trade.getLevel(farmId, key)
    if not AK.cfg("bookCustomers") then
        return 1
    end
    return (AK.getRepLevel(AK.getRep(farmId, key)))
end

---Zuschlag auf den Bonus in Prozentpunkten
function AK.getRepBonus(farmId, key)
    local level = trade.getLevel(farmId, key)
    return level > 1 and AK.cfg("repBonus" .. level) or 0
end

---zusaetzliche Monate Frist
function AK.getRepExtraMonths(farmId, key)
    return trade.getLevel(farmId, key) == MAX_LEVEL and AK.cfg("repExtraMonths") or 0
end

---Darf der Hof Vertraege dieser Groesse annehmen? Sonst false und die fehlenden Punkte
function AK.canTakeTier(farmId, key, tier)
    if tier ~= "large" or not AK.cfg("bookCustomers") then
        return true, nil
    end
    local missing = AK.cfg("repLevel" .. LARGE_FROM_LEVEL) - AK.getRep(farmId, key)
    if missing > 0 then
        return false, missing
    end
    return true, nil
end

---Textschluessel und Werte, warum der Kunde dem Hof noch keinen grossen Vertrag gibt
function AK.getRepOff(name, missing)
    return missing == 1 and "akb_off_rep1" or "akb_off_rep", {name, missing}
end

---Kennt dieser Kunde irgendeinen Hof des Servers gut genug fuer grosse Vertraege?
function AK.anyFarmCanTakeLarge(key)
    if not AK.cfg("bookCustomers") then
        return true
    end
    for _, farm in pairs(g_farmManager:getFarms()) do
        if farm.farmId ~= FarmManager.SPECTATOR_FARM_ID and AK.canTakeTier(farm.farmId, key, "large") then
            return true
        end
    end
    return false
end

---gibt es den Hof noch?
function trade.farmExists(farmId)
    if farmId == nil or farmId == FarmManager.SPECTATOR_FARM_ID then
        return false
    end
    return g_farmManager == nil or g_farmManager.getFarmById == nil or g_farmManager:getFarmById(farmId) ~= nil
end

---Server: Ergebnis eines Vertrags fuer einen Hof. fulfilled: true = erfuellt, false = verpasst oder gekuendigt, nil = keine Schuld
function trade.addResult(farmId, c, fulfilled)
    if fulfilled == nil or not AK.cfg("bookCustomers") or not trade.farmExists(farmId) then
        return
    end
    local change = -AK.cfg("repLost")
    if fulfilled then
        change = AK.cfg((c.shared or c.tier == "large") and "repDoneBig" or "repDone")
    end
    local before = AK.getRep(farmId, c.customer)
    local after = math.max(0, before + change)
    if after == before then
        return
    end
    local rep = AK.book.rep
    rep[farmId] = rep[farmId] or {}
    rep[farmId][c.customer] = after
    AK.markDirty()
    local level = AK.getRepLevel(after)
    if level ~= AK.getRepLevel(before) then
        AK.notifyFarm(farmId, "akb_farm_rep", AK.customerArg(c), "@akb_rep_level_" .. level)
    end
end

local RESULTS = {done = true, missed = false, cancelled = false}  -- ended: keine Schuld

AK.registerModule("kunden", {
    onContractClosed = function(c, state)
        if c.kind == "lot" or c.kind == "toll" then
            return      -- Lose und Fabriken haben keinen Kunden
        elseif c.shared then
            for _, party in ipairs(c.parties) do
                trade.addResult(party.farmId, c, trade.getPartyResult(c, party, state))
            end
        else
            trade.addResult(c.farmId, c, RESULTS[state])
        end
    end,
    onFarmDeleted = function(farmId)
        AK.book.rep[farmId] = nil
        AK.markDirty()
    end
})

---------------------------------------------------------------------------------------------------
-- Hof-Rollen aus FS25_ServerRules
---------------------------------------------------------------------------------------------------

---Fragt ServerRulesRoles[fnName](Rolle des Hofs, value). Ohne die Mod, ohne Rolle und wenn die Mod nur warnt: erlaubt
local function askRole(farmId, fnName, value)
    local ok, allowed = pcall(function()
        local env = _G["FS25_ServerRules"] or getfenv(0)["FS25_ServerRules"]
        local roles = env ~= nil and env.ServerRulesRoles or nil
        if roles == nil then
            return true
        end
        local role = roles.getRoleOfFarm(farmId)
        return role == nil or roles.getMode() ~= "block" or roles[fnName](role, value)
    end)
    if not ok and not trade.roleWarned then
        trade.roleWarned = true
        AK.log("Warnung: Hof-Rollen nicht lesbar, alles gilt als erlaubt: %s", tostring(allowed))
    end
    return not ok or allowed == true
end

---Erlaubt die Hof-Rolle diese Auftragsart?
function AK.roleAllows(farmId, typeName)
    -- die Mod fragt einen Auftrag nach seiner Art, dieser hier hat nur das
    return askRole(farmId, "canTakeMission", {type = {name = typeName}})
end

---Erlaubt die Hof-Rolle, diese Ware zu verkaufen?
function trade.roleAllowsSale(farmId, fillTypeIndex)
    return askRole(farmId, "canSell", fillTypeIndex)
end

---------------------------------------------------------------------------------------------------
-- Kundenfamilien: dreizehn Kunden fuer alle Warenarten, keine bevorzugt. Geschichten, Zusagen und Bestellungen nehmen ihre Namen
-- von hier. Eine Familie gibt es fuer einen Hof nur, wenn er eine ihrer Waren hat oder machen kann (AK.supply).
---------------------------------------------------------------------------------------------------

local function family(id, revier, goods)
    local list = {}
    for name in goods:gmatch("%S+") do
        list[name] = true
    end
    return {id = id, revier = revier, goods = list}
end

AK.FAMILIES = {
    family("korn", "acker", "WHEAT BARLEY OAT SORGHUM FLOUR BREAD WHOLEWHEATBREAD NOODLESOUP HM_FARMSNACK HM_MALT"),
    family("oel", "acker", "CANOLA SUNFLOWER SOYBEAN MAIZE POTATO SUGARBEET CANOLA_OIL SUNFLOWER_OIL OLIVE_OIL POTATOCHIPS CORNTORTILLA"),
    family("gemuese", "acker", "CARROT PARSNIP BEETROOT PEA GREENBEAN SPINACH ONION SOUPCANSMIXED SOUPCANSPARSNIP SOUPCANSBEETROOT JARRED_GREENBEAN PICKLES"),
    family("garten", "stall", "LETTUCE TOMATO CUCUMBER GREENPEPPER CHILLI GARLIC SPRING_ONION NAPACABBAGE OYSTER ENOKI STRAWBERRY WATERMELON"),
    family("obst", "acker", "GRAPE OLIVE APPLE PEAR PLUM GRAPEJUICE APPLEJUICE HM_WINE HM_SPIRIT RAISINS"),
    family("milch", "stall", "MILK GOATMILK BUFFALOMILK CHEESE BUTTER GOATCHEESE AGEGOATCHEESE GORGONZOLA BUFFALOMOZZARELLA MOZZARELLA YOGHURT MILK_BOTTLED HM_CELLARCHEESE HM_FRESHWHEY"),
    family("wolle", "stall", "WOOL FABRIC CLOTHES ROPE HM_WOOLBLANKET"),
    family("eier", "stall", "EGG HONEY CAKE HM_HONEYCAKE HM_FARMBASKET"),
    family("schwein", "stall", "PIGFOOD MINERAL_FEED FORAGE CANOLAMEAL CORNGLUTENMEAL SILAGE"),
    family("pferd", "stall", "OAT DRYGRASS_WINDROW STRAW"),
    family("fisch", "stall", "FISH HM_SMOKEDFISH"),
    family("holz", "wald", "WOOD WOODCHIPS FIREWOOD PLANKS BOARDS CHARCOAL FURNITURE HM_CRATE HM_WOODTOY HM_PELLETS"),
    family("stein", "wald", "STONE CEMENT CEMENTBRICKS ROOFPLATES GRAVEL_FINE SAND LIME COMPOST QUALITYCOMPOST POTSOIL ROADSALT")
}

---Familie einer Ware (Name der Sorte), bei zwei Familien die erste; nil = keine
function AK.getFamily(fillTypeName)
    for _, f in ipairs(AK.FAMILIES) do
        if f.goods[fillTypeName] then
            return f
        end
    end
    return nil
end

---Kundenname einer Familie fuer customerName. Ohne Text (Sprache der Mod fehlt) der allgemeine "Kunde"
function AK.getFamilyCustomerName(id)
    local key = "ak_hm_customer_" .. id
    return g_i18n:hasText(key) and AK.text(key) or AK.text("akb_customer_unknown")
end

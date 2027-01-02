-- FS25_Auftragsketten - Auftragsbuch: Kundengeschichten, Hofbestellungen, Erste Fuhre, Kundenpaket, Hofladen-Wunsch
--
-- Alles sind gewoehnliche Liefervertraege. Zusammen gehoeren sie ueber c.group = "art:kennung:kapitel:hof":
--   story  Kundengeschichten (ein Kapitel nach dem anderen)     order  Grosse Hofbestellung
--   first  Erste Hofbestellung                                  wood   Erste Fuhre
--   pack   Kundenpaket des Monats                               shop   Hofladen-Wunsch
--   ev     Gelegenheiten (ABEvents.lua)                         proj   Dorffest (ABProject.lua)    mark  Hofmarke
-- Die Bausteine hier (Zufall, Stand je Hof, Mengen, Angebote) nutzen auch ABEvents, ABProject und ABStall.
-- Server entscheidet; nichts ist Pflicht, Liegenlassen kostet nichts.

local AK = Auftragsketten
AK.hm = {}
local H = AK.hm
local trade = AK.trade

AK.registerDefaults({
    bookStory = true        -- Kundengeschichten, Hofbestellungen, Erste Fuhre, Hofladen-Wunsch
})

H.MAX_OFFERS = 3            -- so viele noch nicht angenommene Angebote je Hof stehen gleichzeitig unter "Besonderes"
H.GAP_MONTHS = 2            -- naechstes Kapitel fruehestens so viele Monate nach dem Annehmen
H.MONTHS = 2                -- Frist ab Annahme
H.REVIERS = {"acker", "stall", "wald", "zusammen"}

---------------------------------------------------------------------------------------------------
-- Fester Zufall und Stand je Hof
---------------------------------------------------------------------------------------------------

---feste Zahl aus den Werten: gleicher Stand = gleiches Ergebnis, Neuladen aendert nichts
function H.hash(...)
    local info = g_currentMission ~= nil and g_currentMission.missionInfo or nil
    local parts = {tostring(info ~= nil and info.mapId or ""), tostring(info ~= nil and info.creationDate or "")}
    for i = 1, select("#", ...) do
        table.insert(parts, tostring((select(i, ...))))
    end
    local text, h = table.concat(parts, "|"), 5381
    for i = 1, #text do
        h = (h * 33 + string.byte(text, i)) % 2147483647
    end
    return h
end

---Liste in fester, zufaellig wirkender Reihenfolge (Kopie)
function H.order(list, ...)
    local keyed = {}
    for i, v in ipairs(list) do
        keyed[i] = {v = v, k = H.hash(i, ...), i = i}
    end
    table.sort(keyed, function(a, b) return a.k < b.k or (a.k == b.k and a.i < b.i) end)
    local out = {}
    for i, e in ipairs(keyed) do
        out[i] = e.v
    end
    return out
end

local stores = {}       -- alle Speicherknoten der Module
H.stores = stores

---Stand eines Moduls: data[farmId][name] = Zahl, Text oder true/false. Wird als eigener Knoten gespeichert.
function H.store(name)
    local s = {name = name, data = {}}
    stores[#stores + 1] = s

    function s.get(farmId, key, default)
        local farm = s.data[farmId]
        local v = farm ~= nil and farm[key] or nil
        if v == nil then
            return default
        end
        return v
    end

    function s.set(farmId, key, value)
        s.data[farmId] = s.data[farmId] or {}
        s.data[farmId][key] = value
    end

    function s.save(xml, path)
        local n = 0
        local farms = {}
        for farmId in pairs(s.data) do
            table.insert(farms, farmId)
        end
        table.sort(farms)
        for _, farmId in ipairs(farms) do
            local keys = {}
            for key in pairs(s.data[farmId]) do
                table.insert(keys, key)
            end
            table.sort(keys)
            for _, key in ipairs(keys) do
                local v = s.data[farmId][key]
                local element = string.format("%s.e(%d)", path, n)
                setXMLInt(xml, element .. "#farm", farmId)
                setXMLString(xml, element .. "#k", key)
                setXMLString(xml, element .. "#t", type(v))
                setXMLString(xml, element .. "#v", tostring(v))
                n = n + 1
            end
        end
    end

    function s.load(xml, path)
        s.data = {}
        local i = 0
        while hasXMLProperty(xml, string.format("%s.e(%d)", path, i)) do
            local element = string.format("%s.e(%d)", path, i)
            local farmId, key = getXMLInt(xml, element .. "#farm"), getXMLString(xml, element .. "#k")
            local typ, v = getXMLString(xml, element .. "#t"), getXMLString(xml, element .. "#v")
            if farmId ~= nil and key ~= nil and v ~= nil then
                if typ == "number" then
                    s.set(farmId, key, tonumber(v))
                elseif typ == "boolean" then
                    s.set(farmId, key, v == "true")
                else
                    s.set(farmId, key, v)
                end
            end
            i = i + 1
        end
    end

    function s.clear(farmId)
        if farmId == nil then
            s.data = {}     -- vor dem Laden und beim Kartenwechsel
        else
            s.data[farmId] = nil
        end
    end

    if AK.registerSaveNode ~= nil then
        AK.registerSaveNode(name, {save = s.save, load = s.load, clear = s.clear})
    end
    return s
end

---alle Staende leeren (Kartenwechsel)
function H.resetStores()
    for _, s in ipairs(stores) do
        s.data = {}
    end
end

---------------------------------------------------------------------------------------------------
-- Offene Gruppen und was schon bezahlt ist
---------------------------------------------------------------------------------------------------

local tally = H.store("groups")     -- je Gruppe: Zahl der Teile, Summe, Fehlschlag, schon gezahlte Praemien

---Was von einem einmaligen Bonus noch offen ist: nach einer halb erfuellten Gruppe gibt es den gezahlten Teil nicht noch
---einmal. Mindestens 100 je Lieferung, bei 0 rechnete der Liefervertrag die Praemie nach Ruf.
function H.restBonus(store, farmId, key, bonus, parts)
    return math.max(100 * parts, bonus - store.get(farmId, key, 0))
end

---------------------------------------------------------------------------------------------------
-- Woher die Ware kommt
---------------------------------------------------------------------------------------------------

-- Schuettgut: groessere Mengen, in 500er-Schritten
local BULK = {WHEAT = true, BARLEY = true, OAT = true, SORGHUM = true, MAIZE = true, CANOLA = true, SOYBEAN = true, SUNFLOWER = true,
    POTATO = true, SUGARBEET = true, CARROT = true, PARSNIP = true, BEETROOT = true, STRAW = true, DRYGRASS_WINDROW = true,
    GRASS_WINDROW = true, SILAGE = true, WOOD = true, WOODCHIPS = true, STONE = true, MANURE = true, COMPOST = true, GRAPE = true, OLIVE = true}

local function fillIndex(name)
    return g_fillTypeManager:getFillTypeIndexByName(name)
end

local function monthlyProduction(farmId, name)
    local sum = 0
    if AK.supply.getProducers ~= nil then
        for _, p in ipairs(AK.supply.getProducers(farmId) or {}) do
            if p.name == name then
                sum = sum + (p.perMonth or 0)
            end
        end
    end
    return sum
end

---Menge, die zur eigenen Erzeugung passt (hoechstens Bestand, Vormonatsverkauf oder halbe Monatserzeugung, hoechstens max);
---nil = der Hof hat die Ware nicht und kann sie nicht machen
function H.quantity(farmId, name, max)
    if AK.supply == nil or fillIndex(name) == nil then
        return nil
    end
    local step = BULK[name] and 500 or 100
    local min = BULK[name] and 1000 or 200
    local stock = AK.supply.onHand ~= nil and AK.supply.onHand(farmId, name) or 0
    local sold = AK.book.sold[farmId] ~= nil and AK.book.sold[farmId][name] or nil
    local cap = math.max(stock or 0, sold ~= nil and sold.month1 or 0, monthlyProduction(farmId, name) / 2)
    if cap >= min then
        return math.max(min, math.floor(math.min(cap, max) / step) * step)
    elseif AK.supply.canMake ~= nil and AK.supply.canMake(farmId, name) then
        return math.min(min, max)
    end
    return nil
end

---beste Verkaufsstelle fuer die Ware: {id, price}; ownShop = nur der eigene Laden
function H.station(farmId, name, ownShop)
    local index = fillIndex(name)
    if index == nil or not trade.roleAllowsSale(farmId, index) then
        return nil
    end
    local best = nil
    for _, s in ipairs(trade.getStations()) do
        local isOwnShop = s.owned and s.station.owningPlaceable ~= nil and s.station.owningPlaceable:getOwnerFarmId() == farmId
        if (ownShop and isOwnShop) or (not ownShop and not s.owned) then
            local price = s.station.acceptedFillTypes ~= nil and s.station.acceptedFillTypes[index]
                and s.station:getEffectiveFillTypePrice(index) or 0
            if price > 0 and (best == nil or price > best.price or (price == best.price and s.id < best.id)) then
                best = {id = s.id, price = price}
            end
        end
    end
    return best
end

---Wartet die Ware schon auf diesen Hof: in einem laufenden Liefervertrag oder einem Angebot unter "Besonderes"?
---Gewoehnliche Angebote zaehlen nicht (sonst kaemen die Kunden kaum dran); denselben Liter zaehlt ohnehin nur einer.
---Eine offene grosse Hofbestellung belegt keine Ware (sie hat ihren eigenen Platz und darf nichts verdraengen).
---H.ignoreOffers: nur laufende Vertraege zaehlen (die grosse Hofbestellung laesst sich von offenen Angeboten nicht verdraengen)
function H.isBusy(farmId, name)
    for _, c in pairs(AK.book.contracts) do
        local g = c.state == "offer" and H.parseGroup(c.group) or nil
        if c.delivery ~= nil and c.delivery.fillType == name
            and (c.state ~= "offer" or not H.ignoreOffers and (c.group or "") ~= "" and (g == nil or g.kind ~= "order")) then
            if c.forFarmId == farmId or c.farmId == farmId or (c.shared and trade.getParty(c, farmId) ~= nil) then
                return true
            end
        end
    end
    return false
end

-- Ersatz, wenn die Sorte der Mod FS25_Hofmarke fehlt: der erste gibt den Namen, alle sind gleich gut
local FALLBACK = {
    HM_FARMBASKET = {"CAKE", "CHEESE", "BREAD"}, HM_CELLARCHEESE = {"CHEESE", "BUTTER"}, HM_WINE = {"GRAPEJUICE", "APPLEJUICE"},
    HM_SPIRIT = {"GRAPEJUICE", "APPLEJUICE"}, HM_FARMBEER = {"GRAPEJUICE", "APPLEJUICE", "BREAD"},
    HM_FARMSNACK = {"POTATOCHIPS", "BREAD"}, HM_HONEYCAKE = {"CAKE", "HONEY"}, HM_WOOLBLANKET = {"CLOTHES", "FABRIC"},
    HM_SMOKEDFISH = {"FISH"}, HM_WOODTOY = {"FURNITURE", "BOARDS"}, HM_CRATE = {"BOARDS", "PLANKS"},
    HM_PELLETS = {"FIREWOOD", "WOODCHIPS"}, HM_MALT = {"BARLEY"}
}

---Waren der Liste, die es in diesem Spiel gibt; fehlt eine Sorte der Hofmarke, stehen ihre Ersatzwaren dafuer.
---one = je fehlender Sorte nur die erste Ersatzware
function H.substitute(names, one)
    local list, seen = {}, {}
    local function put(name)
        if not seen[name] and fillIndex(name) ~= nil then
            seen[name] = true
            table.insert(list, name)
            return true
        end
        return false
    end
    for _, name in ipairs(names) do
        if not put(name) and fillIndex(name) == nil then
            for _, other in ipairs(FALLBACK[name] or {}) do
                if put(other) and one then
                    break
                end
            end
        end
    end
    return list
end

---Ware aus parts (Liste gleichwertiger Waren), die der Hof liefern kann: {name, liters, station, price}; used = schon verplant
function H.pickWare(farmId, alternatives, max, used, ...)
    for _, name in ipairs(H.order(H.substitute(alternatives), farmId, ...)) do
        if not (used ~= nil and used[name]) and not H.isBusy(farmId, name) then
            local liters = H.quantity(farmId, name, max)
            local station = liters ~= nil and H.station(farmId, name, false) or nil
            if station ~= nil then
                return {name = name, liters = liters, station = station.id, price = station.price}
            end
        end
    end
    return nil
end

---bis zu count verschiedene Waren aus der Liste
function H.pickWares(farmId, names, count, max, ...)
    local wares, used = {}, {}
    while #wares < count do
        local ware = H.pickWare(farmId, names, max, used, ...)
        if ware == nil then
            break
        end
        used[ware.name] = true
        table.insert(wares, ware)
    end
    return wares
end

---------------------------------------------------------------------------------------------------
-- Gruppen: Angebote anlegen, ansehen, annehmen
---------------------------------------------------------------------------------------------------

function H.parseGroup(group)
    local kind, id, chapter, farm = string.match(group or "", "^(%a+):([^:]*):([^:]*):(%d+)$")
    if kind == nil then
        return nil
    end
    return {kind = kind, id = id, chapter = tonumber(chapter) or chapter, farmId = tonumber(farm)}
end

function H.makeGroup(kind, id, chapter, farmId)
    return string.format("%s:%s:%s:%d", kind, tostring(id), tostring(chapter), farmId)
end

function H.farmOf(c)
    return c.farmId ~= nil and c.farmId ~= FarmManager.SPECTATOR_FARM_ID and c.farmId or c.forFarmId
end

---Steht eine grosse Hofbestellung offen (noch nicht angenommen)? Laufende zaehlen nicht: jeden Monat soll eine neue kommen koennen
local function hasOpenOrder(farmId)
    for _, c in pairs(AK.book.contracts) do
        local g = H.parseGroup(c.group)
        if g ~= nil and g.kind == "order" and g.farmId == farmId and c.state == "offer" then
            return true
        end
    end
    return false
end

---offene und laufende Vertraege einer Gruppe, nach Nummer
function H.groupContracts(group)
    local list = {}
    for _, c in pairs(AK.book.contracts) do
        if c.group == group then
            table.insert(list, c)
        end
    end
    table.sort(list, function(a, b) return a.id < b.id end)
    return list
end

---Gibt es fuer diesen Hof schon ein Angebot oder einen Vertrag dieser Art (und Kennung)?
function H.hasGroup(farmId, kind, id)
    for _, c in pairs(AK.book.contracts) do
        local g = H.parseGroup(c.group)
        if g ~= nil and g.farmId == farmId and g.kind == kind and (id == nil or g.id == tostring(id)) then
            return true
        end
    end
    return false
end

---offene Gruppen eines Hofs (noch nicht angenommen), jede einmal. Die grosse Hofbestellung hat ihren eigenen Platz und zaehlt nicht
function H.openOffers(farmId)
    local seen, n = {}, 0
    for _, c in pairs(AK.book.contracts) do
        local g = H.parseGroup(c.group)
        if c.state == "offer" and c.forFarmId == farmId and g ~= nil and g.kind ~= "order" and not seen[c.group] then
            seen[c.group] = true
            n = n + 1
        end
    end
    return n
end

function H.canOffer()
    return AK.cfg("enabled") and not AK.book.broken and AK.cfg("bookDelivery") and AK.supply ~= nil
        and AK.delivery ~= nil and AK.delivery.makeOffer ~= nil and AK.delivery.addOffer ~= nil
end

---Angebote einer Gruppe anlegen: items = {{name, liters, station, bonus, ownShop}}, meta = {revier, chapter, occasion,
---customerName, months, offerUntil, capShare}. Alles oder nichts.
function H.offer(farmId, group, items, meta)
    local made = {}
    for _, item in ipairs(items) do
        local spec = {fillType = item.name, liters = item.liters, stationId = item.station, ownShop = item.ownShop == true,
            bonus = item.bonus, bonusFix = item.bonus, customerName = meta.customerName, months = meta.months or H.MONTHS,
            group = group, chapter = meta.chapter or 0, revier = meta.revier, occasion = meta.occasion,
            bonusCapShare = meta.capShare}
        local c = AK.delivery.makeOffer(spec)
        if c == nil then
            break
        end
        c.forFarmId, c.shared = farmId, false
        c.group, c.revier, c.chapter, c.ownShop = group, meta.revier, meta.chapter or 0, item.ownShop == true
        c.occasion = meta.occasion or c.occasion
        c.offerUntil = meta.offerUntil or (AK.cal.monthNo() + 1)
        if AK.delivery.addOffer(farmId, c) == nil then
            break       -- z. B. Ernteauftrag an dieser Stelle: spaeter noch einmal
        end
        table.insert(made, c)
    end
    if #made < #items then
        for _, c in ipairs(made) do
            AK.dropOffer(c)
        end
        return false
    end
    tally.set(farmId, group .. ".n", #items)
    AK.markDirty()
    return true
end

---alle offenen Angebote einer Gruppe wegnehmen
function H.dropGroup(group)
    for _, c in ipairs(H.groupContracts(group)) do
        if c.state == "offer" then
            AK.dropOffer(c)
        end
    end
end

---Fehlt einer noch nicht angenommenen Gruppe eine Lieferung (Stelle weg, Ernteauftrag dort)?
local function isBroken(farmId, group)
    local list = H.groupContracts(group)
    for _, c in ipairs(list) do
        if c.state ~= "offer" then
            return false
        end
    end
    return #list < tally.get(farmId, group .. ".n", 0)
end

---Unvollstaendige Angebote fallen ganz weg und werden neu gestellt: sonst gaebe es nur einen Teil des Bonus
local function dropBroken()
    local broken = {}
    for _, c in pairs(AK.book.contracts) do
        if c.state == "offer" and (c.group or "") ~= "" and isBroken(c.forFarmId, c.group) then
            broken[c.group] = true
        end
    end
    for group in pairs(broken) do
        H.dropGroup(group)
    end
end

---Boni gleichmaessig auf die Lieferungen verteilen (volle 100), der Rest geht auf die erste
function H.splitBonus(items, total)
    local each = math.floor(total / #items / 100) * 100
    for _, item in ipairs(items) do
        item.bonus = each
    end
    items[1].bonus = total - each * (#items - 1)
end

---alle Liefer- und Anbauangebote der Gruppe annehmen; eine Meldung statt je Lieferung eine.
---Feldvertraege (Opa) nimmt man wie jeden Vertrag an, mit oder ohne Leihgeraete.
function H.accept(farmId, group, playerName)
    if isBroken(farmId, group) then
        H.dropGroup(group)
        return false, "akb_err_gone"
    end
    local offers = {}
    for _, c in ipairs(H.groupContracts(group)) do
        if c.state == "offer" and c.forFarmId == farmId and (c.delivery ~= nil or c.lot ~= nil) then
            local index = fillIndex((c.delivery or c.lot).fillType)
            if index == nil or not trade.roleAllowsSale(farmId, index) then
                return false, "akb_off_role"
            end
            table.insert(offers, c)
        end
    end
    if #offers == 0 then
        return false, "akb_err_gone"
    end
    -- dieselbe Pruefung wie beim Knopf eines einzelnen Vertrags (z. B. schon eine Zusage fuer diese Ware)
    for _, c in ipairs(offers) do
        for _, a in ipairs(AK.getActions(c, farmId)) do
            if a.id == "accept" and a.off ~= nil then
                return false, a.off, a.offArgs
            end
        end
    end
    local refused = nil
    local notify = AK.notifyFarm
    AK.notifyFarm = function(f, key, ...)
        if key ~= "akb_farm_accepted" then
            notify(f, key, ...)
        end
    end
    local ok, err = pcall(function()
        for _, c in ipairs(offers) do
            local first = AK.book.nextId
            local done, textKey, args = AK.bookActions.accept(farmId, c, 0, playerName or "")
            if done == false then
                refused = {textKey, args}
                break
            end
            if c.lot ~= nil and c.state == "offer" then
                -- das Los legt einen eigenen Vertrag an, das Angebot bliebe sonst stehen
                for _, id in ipairs(AK.book.order) do
                    local new = id >= first and AK.getContract(id) or nil
                    if new ~= nil and new.kind == "lot" and new.farmId == farmId then
                        new.group, new.revier, new.chapter = c.group, c.revier, c.chapter
                        AK.touch(new)
                    end
                end
                AK.dropOffer(c)
            end
        end
    end)
    AK.notifyFarm = notify
    if not ok then
        error(err, 0)
    end
    if refused ~= nil then
        return false, refused[1], refused[2]
    end
    H.onAccepted(farmId, H.parseGroup(group))
    return true, "ak_hm_ok_accepted"
end

---------------------------------------------------------------------------------------------------
-- Meldungen
---------------------------------------------------------------------------------------------------


---------------------------------------------------------------------------------------------------
-- Kundengeschichten
---------------------------------------------------------------------------------------------------

-- eine Ware je Teil, die erste Gruppe reicht; "min" = so viele Teile reichen (sonst alle), bonus in Euro je Kapitel
local GRAIN = {"WHEAT", "BARLEY", "OAT", "SORGHUM"}
local OILS = {"CANOLA_OIL", "SUNFLOWER_OIL", "OLIVE_OIL"}
local BREADS = {"BREAD", "WHOLEWHEATBREAD", "NOODLESOUP", "CAKE"}
local ROOTS = {"CARROT", "PARSNIP", "BEETROOT"}
local CHIPS = {"POTATOCHIPS", "CRISPS_3", "CORNTORTILLA"}
local SOUPS = {"SOUPCANSMIXED", "SOUPCANSPARSNIP", "SOUPCANSBEETROOT", "READYMEAL_2"}
local FRESH = {"LETTUCE", "TOMATO", "CUCUMBER", "STRAWBERRY", "GREENPEPPER", "OYSTER", "ENOKI", "WATERMELON"}
local DISHES = {"SALAD_2", "SALAD_3", "SALAD_4", "SALAD_5", "SALAD_6", "READYMEAL_4", "VEGGIEBALLS"}
local FRUIT = {"GRAPE", "OLIVE", "APPLE", "PEAR", "PLUM"}
local JUICE = {"GRAPEJUICE", "APPLEJUICE"}
local MILKS = {"MILK", "GOATMILK", "BUFFALOMILK"}
local CHEESES = {"CHEESE", "BUFFALOMOZZARELLA", "GOATCHEESE", "BUTTER"}
local AGED = {"HM_CELLARCHEESE", "AGEGOATCHEESE", "GORGONZOLA"}
local HONEYEGG = {"EGG", "HONEY"}
local FODDER = {"BARLEY", "WHEAT", "SORGHUM", "OAT", "MAIZE"}
local HAY = {"DRYGRASS_WINDROW", "STRAW"}
local MEADOW = {"DRYGRASS_WINDROW", "GRASS_WINDROW", "SILAGE"}

local function chapter(bonus, parts, min)
    return {bonus = bonus, parts = parts, min = min or #parts}
end

H.STORIES = {
    {id = "baker", revier = "acker", chapters = {chapter(2000, {GRAIN}), chapter(4000, {{"FLOUR"}}), chapter(6000, {BREADS}),
        chapter(12000, {GRAIN, {"FLOUR"}, BREADS}, 2)}},
    {id = "inn", revier = "acker", chapters = {chapter(2000, {{"POTATO", "MAIZE"}}), chapter(4000, {OILS}), chapter(6000, {CHIPS}),
        chapter(10000, {OILS, CHIPS, {"POTATO", "MAIZE"}}, 2)}},
    {id = "school", revier = "acker", chapters = {chapter(2000, {ROOTS}), chapter(5000, {SOUPS}),
        chapter(10000, {{"HM_FARMBASKET"}, SOUPS}, 1)}},
    {id = "market", revier = "stall", chapters = {chapter(2000, {FRESH}), chapter(5000, {DISHES}),
        chapter(10000, {{"HM_FARMBASKET", "SALAD_2", "SALAD_3", "SALAD_4"}, FRESH}, 1)}},
    {id = "vintner", revier = "acker", chapters = {chapter(2000, {FRUIT}), chapter(5000, {JUICE}), chapter(12000, {{"HM_WINE", "HM_SPIRIT"}})}},
    {id = "dairy", revier = "stall", chapters = {chapter(2000, {MILKS}), chapter(5000, {CHEESES}), chapter(12000, {AGED})}},
    {id = "weaver", revier = "stall", chapters = {chapter(2000, {{"WOOL"}}), chapter(5000, {{"FABRIC"}}),
        chapter(12000, {{"HM_WOOLBLANKET", "CLOTHES"}})}},
    {id = "confect", revier = "stall", chapters = {chapter(2000, {HONEYEGG}), chapter(5000, {{"HM_HONEYCAKE", "MAYONNAISE", "CAKE"}}),
        chapter(10000, {{"HM_FARMBASKET"}})}},
    {id = "pigman", revier = "stall", chapters = {chapter(2000, {FODDER}), chapter(5000, {{"PIGFOOD"}}), chapter(10000, {{"PIGFOOD"}, FODDER}, 1)}},
    {id = "horses", revier = "stall", chapters = {chapter(2000, {{"OAT"}}), chapter(4000, {HAY, {"STRAW"}}, 1),
        {bonus = 8000, grow = "OAT", parts = {{"OAT"}}, min = 1}}},
    {id = "fisher", revier = "stall", chapters = {chapter(2000, {{"FISH"}}), chapter(5000, {{"HM_SMOKEDFISH"}}),
        chapter(10000, {{"HM_FARMBASKET", "HM_SMOKEDFISH"}, {"FISH"}}, 1)}},
    {id = "joiner", revier = "wald", chapters = {chapter(2000, {{"WOOD"}}), chapter(8000, {{"BOARDS", "PLANKS", "HM_CRATE"}}),
        chapter(16000, {{"CHARPENTE", "WOODBEAM", "HM_WOODTOY", "FURNITURE"}})}},
    {id = "mason", revier = "wald", chapters = {chapter(2000, {{"STONE"}}), chapter(6000, {{"CEMENT", "CEMENTBRICKS"}}),
        chapter(12000, {{"PREFABWALL", "ROOFPLATES"}})}},
    {id = "barn", revier = "zusammen", chapters = {chapter(2000, {MEADOW}), chapter(3000, {{"STRAW"}}),
        chapter(4000, {{"EGG", "MILK", "CHEESE"}}), chapter(3000, {{"WHEAT", "BARLEY", "OAT", "FLOUR"}}),
        chapter(15000, {{"STRAW", "DRYGRASS_WINDROW"}, {"EGG", "MILK", "CHEESE"}, {"WHEAT", "BREAD"}}, 2)}},
    -- Opa: fuenf Feldschritte (A6), am Ende sein altes Geraet
    {id = "grandpa", revier = "acker", field = true, chapters = {{}, {}, {}, {}, {}}},
    -- Braumeister: nur mit Brauerei
    {id = "brewer", revier = "acker", needs = {"HM_MALT", "HM_FARMBEER"}, chapters = {
        {bonus = 2000, grow = "BARLEY", parts = {{"BARLEY"}}, min = 1}, chapter(10000, {{"HM_MALT"}}), chapter(18000, {{"HM_FARMBEER"}})}}
}

H.STORY_BY_ID = {}
for _, story in ipairs(H.STORIES) do
    H.STORY_BY_ID[story.id] = story
end

local story = H.store("story")
H.storyStore = story

local order = H.store("orders")
H.orderStore = order

---Neues unter "Besonderes": hoechstens eine Meldung je Hof und Monat
function H.news(farmId, textKey)
    local now = AK.cal.monthNo()
    if order.get(farmId, "news", -1) < now then
        order.set(farmId, "news", now)
        AK.notifyFarm(farmId, textKey or "ak_hm_farm_news")
    end
end

local function hasNeeds(farmId, s)
    if s.needs == nil then
        return true
    end
    for _, name in ipairs(s.needs) do
        if AK.supply.canMake ~= nil and AK.supply.canMake(farmId, name) then
            return true
        end
    end
    return false
end

---Ist in diesem Revier schon eine Geschichte offen oder laeuft?
local function revierBusy(farmId, revier)
    for _, c in pairs(AK.book.contracts) do
        local g = H.parseGroup(c.group)
        if g ~= nil and g.kind == "story" and g.farmId == farmId and H.STORY_BY_ID[g.id] ~= nil and H.STORY_BY_ID[g.id].revier == revier then
            return true
        end
    end
    return false
end

---Waren eines Kapitels: eine je Teil, mindestens ch.min Teile; nil = der Hof kann es noch nicht
function H.chapterWares(farmId, s, number)
    local ch = s.chapters[number]
    local max = {{5000, 1000}, {10000, 2000}, {15000, 4000}}
    local size = max[math.min(3, number)]
    local wares, used = {}, {}
    for i, alternatives in ipairs(ch.parts) do
        local bulk = BULK[alternatives[1]]
        local ware = H.pickWare(farmId, alternatives, size[bulk and 1 or 2], used, s.id, number, i)
        if ware ~= nil then
            used[ware.name] = true
            table.insert(wares, ware)
        end
    end
    if #wares < ch.min then
        return nil
    end
    return wares
end

---Anbauzusage als Kapitel (A6): ein eigenes Feld, Gueteprimie ueber das Los, der Bonus kommt hier dazu
local function offerGrowing(farmId, s, number, group, bonus)
    if AK.lots == nil or AK.lots.makeGrowing == nil or g_fieldManager == nil then
        return false
    end
    local fields = {}
    for _, field in pairs(g_fieldManager.fields) do
        if field.farmland ~= nil and g_farmlandManager ~= nil and g_farmlandManager:getFarmlandOwner(field.farmland.id) == farmId then
            table.insert(fields, field:getId())
        end
    end
    table.sort(fields)
    for _, fieldId in ipairs(H.order(fields, farmId, s.id, number, AK.cal.monthNo())) do
        local ok, c = pcall(AK.lots.makeGrowing, farmId, fieldId, s.chapters[number].grow, {"limed", "weedfree"})
        if ok and c ~= nil then
            c.group, c.revier, c.chapter = group, s.revier, number
            c.groupBonus = bonus        -- steht im Angebot und wird beim Abschluss gezahlt
            c.offerUntil = AK.cal.monthNo() + 1
            AK.touch(c)
            return true
        end
    end
    return false
end

---Feldvertrag von A6 auf einem Feld, das gerade passt; type = Auftragsart des Spiels oder nil. nil = keins passt
function H.fieldContract(farmId, spec, salt)
    if AK.field == nil or AK.field.makeMulti == nil or AK.getCandidateFields == nil then
        return nil
    end
    local ids = {}
    for _, field in ipairs(AK.getCandidateFields(0)) do
        table.insert(ids, field:getId())
    end
    table.sort(ids)
    for i, fieldId in ipairs(H.order(ids, farmId, salt, AK.cal.monthNo())) do
        if i > 12 then
            break
        end
        local ok, c = pcall(AK.field.makeMulti, {farmId = farmId, fields = {fieldId}, type = spec.type, revier = spec.revier,
            customerName = spec.customerName, offerUntil = AK.cal.monthNo() + 1, noVehicle = true})
        if ok and c ~= nil then
            c.kind, c.tier, c.forFarmId = "prep", "small", farmId      -- ohne Ruf-Huerde
            c.group, c.revier = spec.group, spec.revier
            AK.touch(c)
            return c
        end
    end
    return nil
end

---Opas Feldschritte; die letzte Stufe bringt sein altes Geraet statt Geld
local function offerField(farmId, s, number, group)
    local c = H.fieldContract(farmId, {group = group, revier = s.revier, customerName = AK.text("ak_hm_who_" .. s.id)}, group)
    if c == nil then
        return false
    end
    c.chapter = number
    if number == #s.chapters and AK.getVehiclePay ~= nil then
        local lo, hi = AK.getVehicleRange(AK.getVehiclePay(c))
        local vehicle = H.pickGift(farmId, 1, hi, group, lo)
        if vehicle[1] ~= nil then
            c.vehicle = vehicle[1]
        end
    end
    AK.touch(c)
    return true
end

---count verschiedene nuetzliche Maschinen aus dem Shop, hoechstens maxPrice, mindestens minPrice (Vorgabe 10.000), fest je Anlass
function H.pickGift(farmId, count, maxPrice, salt, minPrice)
    if AK.getVehiclePool == nil then
        return {}
    end
    local list = {}
    for _, v in ipairs(AK.getVehiclePool()) do
        local price = math.floor(v.price)
        if price >= (minPrice or 10000) and price <= maxPrice then
            table.insert(list, v)
        end
    end
    local out = {}
    for _, v in ipairs(H.order(list, farmId, salt)) do
        if AK.isUseful == nil or AK.isUseful(farmId, v.item) then
            table.insert(out, {xml = v.item.xmlFilename, name = AK.getVehicleName(v.item), price = math.floor(v.price), kind = ""})
        end
        if #out == count then
            break
        end
    end
    return out
end

---ein Kapitel anbieten, wenn der Hof es schaffen kann
local function offerChapter(farmId, s, number)
    local group = H.makeGroup("story", s.id, number, farmId)
    if s.field then
        return offerField(farmId, s, number, group)
    end
    local ch = s.chapters[number]
    local paid = s.id .. ".paid"
    if ch.grow ~= nil and offerGrowing(farmId, s, number, group, math.max(0, ch.bonus - story.get(farmId, paid, 0))) then
        return true
    end
    local wares = H.chapterWares(farmId, s, number)
    if wares == nil then
        return false
    end
    H.splitBonus(wares, H.restBonus(story, farmId, paid, ch.bonus, #wares))
    return H.offer(farmId, group, wares, {revier = s.revier, chapter = number, customerName = AK.text("ak_hm_who_" .. s.id)})
end

---je Revier hoechstens eine Geschichte; welche zuerst kommt, entscheidet der feste Zufall
local function offerStories(farmId)
    for _, revier in ipairs(H.order(H.REVIERS, farmId, AK.cal.monthNo(), "revier")) do
        if H.openOffers(farmId) >= H.MAX_OFFERS then
            return
        end
        if not revierBusy(farmId, revier) then
            for _, s in ipairs(H.order(H.STORIES, farmId, AK.cal.monthNo(), revier)) do
                local number = story.get(farmId, s.id .. ".ch", 1)
                local acc = story.get(farmId, s.id .. ".acc")
                if s.revier == revier and number <= #s.chapters and hasNeeds(farmId, s)
                    and (acc == nil or AK.cal.monthNo() >= acc + H.GAP_MONTHS) and offerChapter(farmId, s, number) then
                    H.news(farmId)
                    break
                end
            end
        end
    end
end

---------------------------------------------------------------------------------------------------
-- Einmalig: Erste Hofbestellung und Erste Fuhre
---------------------------------------------------------------------------------------------------

local STALL_WARES = {"MILK", "GOATMILK", "EGG", "WOOL", "HONEY", "CHEESE", "BUTTER", "BREAD", "FLOUR", "CAKE", "FABRIC", "CANOLA_OIL",
    "LETTUCE", "TOMATO", "STRAWBERRY", "OYSTER"}
local WOOD_WARES = {"WOOD", "WOODCHIPS", "STONE"}
local WOOD_BONUS = {4000, 4000, 6000}

local function offerFirstOrder(farmId)
    if order.get(farmId, "first.done") or H.hasGroup(farmId, "first") then
        return
    end
    local wares = H.pickWares(farmId, STALL_WARES, 3, 800, "first")
    if #wares < 2 then
        return
    end
    H.splitBonus(wares, H.restBonus(order, farmId, "first.paid", 14000, #wares))
    if H.offer(farmId, H.makeGroup("first", "hof", 1, farmId), wares, {revier = "stall", customerName = AK.text("ak_hm_who_first")}) then
        H.news(farmId)
    end
end

---drei Fuhren nacheinander: Staemme, Hackschnitzel oder Steine
local function offerFirstWood(farmId)
    local number = order.get(farmId, "wood.ch", 1)
    if number > #WOOD_BONUS or H.hasGroup(farmId, "wood") then
        return
    end
    local ware = H.pickWare(farmId, WOOD_WARES, 8000, nil, "wood", number)
    if ware == nil then
        return
    end
    ware.bonus = H.restBonus(order, farmId, "wood.paid", WOOD_BONUS[number], 1)
    if H.offer(farmId, H.makeGroup("wood", "fuhre", number, farmId), {ware}, {revier = "wald", chapter = number,
        customerName = AK.text("ak_hm_who_wood")}) then
        H.news(farmId)
    end
end

---------------------------------------------------------------------------------------------------
-- Monatlich: Grosse Hofbestellung, Kundenpaket, Hofladen-Wunsch
---------------------------------------------------------------------------------------------------

local ORDER_WARES = {"FLOUR", "BREAD", "CAKE", "CHEESE", "BUTTER", "EGG", "HONEY", "CANOLA_OIL", "SUNFLOWER_OIL", "POTATOCHIPS",
    "GRAPEJUICE", "APPLEJUICE", "HM_WINE", "HM_FARMBEER", "HM_FARMSNACK", "HM_HONEYCAKE", "HM_CELLARCHEESE", "HM_FARMBASKET",
    "SOUPCANSMIXED", "PIGFOOD", "FABRIC", "CLOTHES", "BOARDS", "FURNITURE"}
H.OCCASIONS = 4     -- Fest, Wirtshaus, Hochzeit, Markt

local PACK_WARES = {"MILK", "GOATMILK", "EGG", "WOOL", "HONEY", "CHEESE", "BUTTER", "LETTUCE", "TOMATO", "STRAWBERRY", "OYSTER", "FISH"}
local SHOP_WARES = {"EGG", "HONEY", "CHEESE", "BUTTER", "BREAD", "CAKE", "FLOUR", "CANOLA_OIL", "LETTUCE", "TOMATO", "STRAWBERRY",
    "HM_CELLARCHEESE", "HM_HONEYCAKE", "HM_FARMSNACK", "HM_FARMBASKET", "HM_WINE", "HM_FARMBEER", "HM_WOOLBLANKET", "HM_SMOKEDFISH",
    "FIREWOOD", "FISH"}

local function worth(wares)
    local sum = 0
    for _, w in ipairs(wares) do
        sum = sum + w.liters * w.price
    end
    return sum
end

local function clamp(v, lo, hi)
    return math.max(lo, math.min(hi, AK.round100(v)))
end

---Zuschlag der grossen Hofbestellung: waechst mit dem Warenwert, damit ein paar Liter nicht so viel bringen wie eine volle Fuhre
local function orderBonus(wares)
    return clamp(worth(wares) * 0.6 + 3000, 3000, 24000)
end

---Grosse Hofbestellung: 2 bis 4 verschiedene Waren, manchmal stehen zwei zur Wahl (beide wollen dieselbe Ware).
---Eigener Platz neben den drei Angeboten: jeden Monat eine, wenn der Hof Ware dafuer hat
local function offerBigOrder(farmId)
    local now = AK.cal.monthNo()
    if order.get(farmId, "order.month", -1) >= now or hasOpenOrder(farmId) then
        return
    end
    local count = 2 + H.hash(farmId, now, "count") % 3
    local wares = H.pickWares(farmId, ORDER_WARES, count, 4000, "order", now)
    if #wares < 2 then      -- offene Angebote belegen die Ware: dann trotzdem, jeder Liter zaehlt ohnehin nur einmal
        H.ignoreOffers = true
        wares = H.pickWares(farmId, ORDER_WARES, count, 4000, "order", now)
        H.ignoreOffers = false
    end
    if #wares < 2 then
        return
    end
    local occasion = 1 + H.hash(farmId, now, "occasion") % H.OCCASIONS
    local bonus = orderBonus(wares)
    H.splitBonus(wares, bonus)
    local choose = H.hash(farmId, now, "two") % 4 == 0
    local revier = "stall"
    for _, w in ipairs(wares) do
        if w.name == "BOARDS" or w.name == "FURNITURE" then
            revier = "zusammen"
        end
    end
    if not H.offer(farmId, H.makeGroup("order", "A" .. now, occasion, farmId), wares, {revier = revier, chapter = occasion,
        customerName = AK.text("ak_hm_who_order_" .. occasion)}) then
        return
    end
    order.set(farmId, "order.month", now)
    H.news(farmId)
    if choose then
        local first = wares[1]
        local rest = H.pickWares(farmId, ORDER_WARES, 1, 4000, "rival", now)
        if rest[1] ~= nil and rest[1].name ~= first.name then
            -- dieselbe erste Ware: angenommen wird nur eine der beiden
            local second = {{name = first.name, liters = first.liters, station = first.station, price = first.price}, rest[1]}
            H.splitBonus(second, orderBonus(second))
            local other = occasion % H.OCCASIONS + 1
            H.offer(farmId, H.makeGroup("order", "B" .. now, other, farmId), second, {revier = revier, chapter = other,
                customerName = AK.text("ak_hm_who_order_" .. other)})
        end
    end
end

local function offerPack(farmId)
    local now = AK.cal.monthNo()
    if order.get(farmId, "pack.month", -1) >= now or H.hasGroup(farmId, "pack") then
        return
    end
    local wares = H.pickWares(farmId, PACK_WARES, 2 + H.hash(farmId, now, "pack") % 2, 2000, "pack", now)
    if #wares < 2 then
        return
    end
    H.splitBonus(wares, clamp(worth(wares) * 0.5 + 3000, 3000, 8000))
    if H.offer(farmId, H.makeGroup("pack", "korb", now, farmId), wares, {revier = "stall", customerName = AK.text("ak_hm_who_pack")}) then
        order.set(farmId, "pack.month", now)
        H.news(farmId)
    end
end

---eine Ware, die der Hof herstellen kann und sein Laden nimmt
local function offerShopWish(farmId)
    local now = AK.cal.monthNo()
    if order.get(farmId, "shop.month", -1) >= now or H.hasGroup(farmId, "shop") then
        return
    end
    for _, name in ipairs(H.order(SHOP_WARES, farmId, now, "shop")) do
        local liters = not H.isBusy(farmId, name) and H.quantity(farmId, name, 1500) or nil
        local station = liters ~= nil and H.station(farmId, name, true) or nil
        if station ~= nil then
            local ware = {name = name, liters = liters, station = station.id, price = station.price, ownShop = true,
                bonus = clamp(liters * station.price * 0.5, 1000, 3000)}
            if H.offer(farmId, H.makeGroup("shop", "wunsch", now, farmId), {ware}, {revier = "zusammen",
                customerName = AK.text("ak_hm_who_shop")}) then
                order.set(farmId, "shop.month", now)
                H.news(farmId)
            end
            return
        end
    end
end

---------------------------------------------------------------------------------------------------
-- Ablauf
---------------------------------------------------------------------------------------------------

H.farms = function()
    local list = {}
    if g_farmManager ~= nil and g_farmManager.getFarms ~= nil then
        for _, farm in pairs(g_farmManager:getFarms()) do
            if farm.farmId ~= FarmManager.SPECTATOR_FARM_ID then
                table.insert(list, farm.farmId)
            end
        end
    end
    table.sort(list)
    return list
end

-- Arten, die der Schalter bookStory abschaltet (Kundenpaket gehoert zu bookStall)
local STORY_KINDS = {story = true, order = true, first = true, wood = true, shop = true}

---abgeschaltet: offene Angebote verschwinden, laufende gehen zu Ende
function H.dropOffers(kinds)
    for _, id in ipairs({unpack(AK.book.order)}) do
        local c = AK.getContract(id)
        local g = c ~= nil and c.state == "offer" and H.parseGroup(c.group) or nil
        if g ~= nil and kinds[g.kind] then
            AK.dropOffer(c)
        end
    end
end

---Angebote, die dieser Baustein anlegt, fuer alle Hoefe
function H.fill()
    if not AK.cfg("bookStory") then
        H.dropOffers(STORY_KINDS)
    end
    local pack = AK.cfg("bookStall") ~= false
    if not H.canOffer() then
        return
    end
    dropBroken()
    for _, farmId in ipairs(H.farms()) do
        local open = function() return H.openOffers(farmId) < H.MAX_OFFERS end
        if AK.cfg("bookStory") then
            offerBigOrder(farmId)       -- zuerst: Geschichten und andere Angebote verdraengen sie nicht
            if open() then offerFirstOrder(farmId) end
            if open() then offerFirstWood(farmId) end
            offerStories(farmId)
            if open() then offerShopWish(farmId) end
        end
        if pack and open() then offerPack(farmId) end
    end
end

---Angebote einer Gruppe sind angenommen
function H.onAccepted(farmId, g)
    if g.kind == "order" then
        -- die andere Bestellung derselben Wahl faellt weg
        for _, c in ipairs({unpack(AK.book.order)}) do
            local other = AK.getContract(c)
            local og = other ~= nil and other.state == "offer" and H.parseGroup(other.group) or nil
            if og ~= nil and og.kind == "order" and og.farmId == farmId then
                AK.dropOffer(other)
            end
        end
    end
end

---Gruppe fertig: Stand weiterfuehren, Gesamtsumme melden, Fund anstossen
local PAID = {story = true, wood = true, first = true}    -- einmalige Boni: gezahlte Teile merken

local function finishGroup(c, group, g, ok, sum, paid)
    local farmId = g.farmId
    tally.set(farmId, group .. ".n", nil)
    local hook = H.groupHooks[g.kind]
    if hook ~= nil then
        hook(c, group, g, ok, sum, paid)
        return
    end
    if PAID[g.kind] then
        local store = g.kind == "story" and story or order
        local key = (g.kind == "story" and g.id or g.kind) .. ".paid"
        local total = not ok and store.get(farmId, key, 0) + paid or 0
        store.set(farmId, key, total > 0 and total or nil)
    end
    if not ok then
        return      -- Liegenlassen oder Verpassen kostet nichts, das Kapitel kommt spaeter noch einmal
    end
    local last = false
    if g.kind == "story" then
        local s = H.STORY_BY_ID[g.id]
        story.set(farmId, g.id .. ".ch", (g.chapter or 1) + 1)
        story.set(farmId, g.id .. ".acc", c.acceptedMonth)
        story.set(farmId, g.id .. ".sum", story.get(farmId, g.id .. ".sum", 0) + sum)
        last = s ~= nil and g.chapter >= #s.chapters
        if last then
            sum = story.get(farmId, g.id .. ".sum", sum)
        end
        if c.lot ~= nil and (c.groupBonus or 0) > 0 then
            AK.pay(farmId, c.groupBonus)
            sum = sum + c.groupBonus
        end
    elseif g.kind == "wood" then
        order.set(farmId, "wood.ch", g.chapter + 1)
        last = g.chapter >= #WOOD_BONUS
    elseif g.kind == "first" then
        order.set(farmId, "first.done", true)
        last = true
    elseif g.kind == "order" then
        last = true
    end
    if AK.groupDone ~= nil then
        local _, total = AK.groupDone(farmId, group)
        if total ~= nil and total > sum then
            sum = total
        end
    end
    AK.notifyFarm(farmId, "ak_hm_farm_done", "@" .. H.titleKey(g), "$" .. math.floor(sum + 0.5))
    if last and AK.fund ~= nil and AK.fund.onGroupDone ~= nil then
        AK.fund.onGroupDone(farmId, group, sum)
    end
end

---Textschluessel fuer den Namen einer Gruppe
function H.titleKey(g)
    if g.kind == "story" then
        return "ak_hm_who_" .. g.id
    elseif g.kind == "order" then
        return "ak_hm_who_order_" .. g.chapter
    elseif g.kind == "ev" then
        return "ak_hm_ev_title_" .. g.id
    end
    return "ak_hm_who_" .. g.kind
end

local NAMED = {story = true, order = true, ev = true, first = true, wood = true, shop = true, pack = true, proj = true,
    mark = true}

---Kundenname als Textargument: bei unseren Gruppen der Schluessel, den jeder PC selbst uebersetzt
function AK.customerArg(c)
    local g = H.parseGroup(c.group)
    return g ~= nil and NAMED[g.kind] and "@" .. H.titleKey(g) or c.customerName
end

function AK.customerName(c)
    return AK.argText(AK.customerArg(c))
end

H.groupHooks = {}      -- Art -> fn(c, group, g, ok, sum): eigene Abrechnung statt der Meldung hier (ABEvents, ABProject)

local function earned(c)
    if c.lot ~= nil then
        return math.floor(c.lot.delivered * c.lot.price + 0.5)
    end
    local d = c.delivery
    if d == nil then
        local sum = c.bonus
        for _, st in ipairs(c.steps) do
            sum = sum + (st.state == "paid" and st.pay or 0)
        end
        return sum
    end
    return c.bonus + math.floor(d.delivered * d.price + 0.5)
end

function H.onClosed(c, state)
    local g = H.parseGroup(c.group)
    if g == nil or c.shared then
        return
    end
    local key = c.group
    local sum = tally.get(g.farmId, key .. ".sum", 0) + (state == "done" and earned(c) or 0)
    local failed = tally.get(g.farmId, key .. ".failed", false) or state ~= "done"
    local paid = tally.get(g.farmId, key .. ".paid", 0) + (c.delivery ~= nil and c.bonus or 0)
    for _, other in pairs(AK.book.contracts) do
        if other.group == key and other.id ~= c.id then
            tally.set(g.farmId, key .. ".sum", sum)
            tally.set(g.farmId, key .. ".failed", failed)
            tally.set(g.farmId, key .. ".paid", paid)
            return
        end
    end
    tally.set(g.farmId, key .. ".sum", nil)
    tally.set(g.farmId, key .. ".failed", nil)
    tally.set(g.farmId, key .. ".paid", nil)
    finishGroup(c, key, g, not failed, sum, paid)
end

local due = false

AK.registerModule("geschichten", {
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
        H.fill()
    end,
    onContractClosed = function(c, state)
        H.onClosed(c, state)
    end,
    onFarmDeleted = function(farmId)
        story.clear(farmId)
        order.clear(farmId)
        tally.clear(farmId)
    end,
    onDeleteMap = function()
        due = false
        H.resetStores()
    end
})

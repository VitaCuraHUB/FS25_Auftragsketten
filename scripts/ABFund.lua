-- FS25_Auftragsketten - der Fund: nach einem grossen Abschluss kommt manchmal eine gebrauchte Maschine als Dank,
-- sehr selten eine grosse. Zusaetzlich zum vollen Lohn, fuer die Bank zaehlt sie nicht. Der Hof holt sie ab oder
-- laesst sie sich ausbezahlen. Alles entscheidet der Server; der Zufall ist fest (Hash), Neuladen aendert nichts.
--
-- Schnittstellen: AK.fund.onClosed / onGroupDone / onStage (Anlaesse), AK.registerSaveNode("fund") (Spielstand),
-- AK.special.register("fund") (Auftragsbuch, "Besonderes"). Der Reihe nach nach ABSave.lua laden.

local AK = Auftragsketten

AK.fund = AK.fund or {}
local F = AK.fund

AK.registerDefaults({
    bookFund = true,        -- aus: keine neuen Funde, ein liegender bleibt
    fundHours = 2.5,        -- echte Spielstunden eines Hofs je Ziehung
    fundMinValue = 10000,   -- kleinster Abschluss, der eine Ziehung verbraucht
    fundRareValue = 25000,  -- ab diesem Abschluss gibt es seltene und grosse Funde
    fundLegendMin = 20,     -- grosser Fund: Ziehung letzte + Min + 0 .. Span - 1
    fundLegendSpan = 21,
    fundCashShare = 0.3,    -- Abloese: Anteil am Gebrauchtwert, auch Verkaufsgrenze im ersten Jahr
    fundCapMonths = 12
})

F.farms = {}    -- farmId -> Zustand (Server: alles; Mitspieler: nur Fund und Merker aus dem Netz)
local pending = {}          -- Server: Anlaesse bis zur naechsten Sekunde, farmId -> {value, maxTier, name}
local handled = setmetatable({}, {__mode = "k"})    -- schon gezaehlte Vertraege
local dirty = false

local TIERS = {
    {name = "useful", lo = 2000, hi = 8000, ratio = 0.5},
    {name = "nice", lo = 8000, hi = 25000, ratio = 1},
    {name = "rare", lo = 25000, hi = 70000, ratio = 2},
    {name = "legend", lo = 100000, hi = 300000}
}
local RANK = {useful = 1, nice = 2, rare = 3, legend = 4}
local YOUNG_MONTHS, YOUNG_HI, LEGEND_NEW_MAX = 24, 150000, 600000

-- acht Faecher, im Beutel ohne Zuruecklegen; Acker und Stall wechseln sich ab
local FACH = {
    {name = "soil", side = "acker", cats = "PLOWS SUBSOILERS CULTIVATORS DISCHARROWS POWERHARROWS ROLLERS SEEDERS PLANTERS STONEPICKERS SPADERS"},
    {name = "care", side = "acker", cats = "SPRAYERS WEEDERS FERTILIZERSPREADERS MANURESPREADERS SLURRYTANKS MULCHERS SEEDTANKS"},
    {name = "harvest", side = "acker", cats = "HARVESTERS CUTTERS CORNHEADERS SPECIALHEADERS AUGERWAGONS BEETHARVESTERS BEETHARVESTERCUTTERS " ..
        "BEETLOADING POTATOHARVESTING FORAGEHARVESTERS FORAGEHARVESTERCUTTERS VEGETABLEHARVESTERS SPINACHHARVESTERS " ..
        "GREENBEANHARVESTERS PEAHARVESTERS COTTONHARVESTERS RICEHARVESTERS"},
    {name = "grass", side = "stall", cats = "MOWERS TEDDERS WINDROWERS BALERSSQUARE BALERSROUND BALELOADERS BALEWRAPPERS LOADERWAGONS " ..
        "FORAGEMIXERS ANIMALTRANSPORT STRAWBLOWERS"},
    {name = "yard", side = "stall", cats = "FRONTLOADERVEHICLES FRONTLOADERS FRONTLOADERTOOLS TELELOADERVEHICLES TELELOADERTOOLS " ..
        "WHEELLOADERVEHICLES WHEELLOADERTOOLS SKIDSTEERVEHICLES SKIDSTEERTOOLS FORKLIFTS"},
    {name = "transport", side = "zusammen", cats = "TRAILERS TRAILERSSEMI TRAILERSCHANGINGSYSTEM TRAILERSFLATBED TRUCKS LOWLOADERS CARS"},
    {name = "tractor", side = "zusammen", cats = "TRACTORSS TRACTORSM TRACTORSL"},
    {name = "forest", side = "wald", cats = "FORESTRYHARVESTERS FORESTRYFORWARDERS FORESTRYEXCAVATORS FORESTRYEXCAVATORTOOLS " ..
        "WOODTRANSPORT WOODCHIPPERS FORESTRYMULCHERS FORESTRYWINCHES FORESTRYPLANTERS FORESTRYSTUMPCUTTERS"}
}
local FACH_BY_NAME = {}
for _, f in ipairs(FACH) do
    f.set = {}
    for _, c in ipairs(AK.splitWords(f.cats)) do
        f.set[c] = true
    end
    FACH_BY_NAME[f.name] = f
end

-- Werkzeug und Auflieger nuetzen nur, wenn der Hof das Fahrzeug dazu hat
local CARRIERS = {FRONTLOADERTOOLS = "FRONTLOADERS FRONTLOADERVEHICLES", TELELOADERTOOLS = "TELELOADERVEHICLES",
    WHEELLOADERTOOLS = "WHEELLOADERVEHICLES", SKIDSTEERTOOLS = "SKIDSTEERVEHICLES", FORESTRYEXCAVATORTOOLS = "FORESTRYEXCAVATORS",
    TRAILERSSEMI = "TRUCKS"}
local SELF = {HARVESTERS = true, FORAGEHARVESTERS = true}       -- ohne Vorsatz nutzlos
local HEADER = {CUTTERS = true, CORNHEADERS = true, SPECIALHEADERS = true, FORAGEHARVESTERCUTTERS = true, BEETHARVESTERCUTTERS = true}

---------------------------------------------------------------------------------------------------
-- Zustand und Zufall
---------------------------------------------------------------------------------------------------

---Zahl in [0, 1), gleiche Eingabe gleiche Zahl; dieselbe Rechnung wie die Bank in Hofwirtschaft (BankBonitaet.lua)
function AK.fundRoll(farmId, draw, salt)
    local saat = ""
    pcall(function()
        local mi = g_currentMission.missionInfo
        saat = tostring(mi.creationDate) .. "|" .. tostring(mi.mapId)
    end)
    local text = saat .. "|" .. tostring(farmId) .. "|" .. tostring(draw) .. "|" .. tostring(salt)
    local h = 7
    for i = 1, #text do
        h = (h * 31 + string.byte(text, i)) % 2147483647
    end
    for _ = 1, 3 do
        local lo, hi = h % 65536, math.floor(h / 65536)
        h = (lo * hi + lo * 40503 + hi * 25173 + 12345) % 2147483647
        h = (h * 48271) % 2147483647
    end
    return h / 2147483647
end

local function pickIndex(farmId, draw, salt, n)
    return math.floor(AK.fundRoll(farmId, draw, salt) * n) + 1
end

---Ziehungsnummer des naechsten grossen Funds nach dem letzten (0 = noch keiner)
function F.nextLegendAfter(farmId, last)
    return last + AK.cfg("fundLegendMin") + math.floor(AK.fundRoll(farmId, last, "legende") * AK.cfg("fundLegendSpan"))
end

function F.farm(farmId)
    local st = F.farms[farmId]
    if st == nil then
        st = {draws = 0, seconds = 0, ready = false, born = AK.cal.monthNo(), nextLegend = F.nextLegendAfter(farmId, 0),
            lastSide = "", bag = {}, brands = {}, used = {}, marks = {}}
        F.farms[farmId] = st
    end
    return st
end

---------------------------------------------------------------------------------------------------
-- Was der Hof hat
---------------------------------------------------------------------------------------------------

local function loadSpecs(item)
    if item.specs == nil and StoreItemUtil ~= nil and StoreItemUtil.loadSpecsFromXML ~= nil then
        pcall(StoreItemUtil.loadSpecsFromXML, item)
    end
    return item.specs or {}
end

---Zahl aus einer Angabe des Shops (Zahl, Text oder Tabelle), sonst nil
local function number(x)
    if type(x) == "table" then
        x = x.base or x[1]
    end
    return tonumber(x)
end

local function mainCategory(item)
    return string.upper(tostring(item.categoryName or (item.categoryNames or {})[1] or ""))
end

local function brandCategory(item)
    return tostring(item.brandIndex) .. "|" .. mainCategory(item)
end

---eigene Fahrzeuge (nicht gemietet): XML, Marke je Kategorie, Kategorien, staerkster Antrieb, Shop-Eintraege
local function owned(farmId)
    local own = {xml = {}, brandCat = {}, cats = {}, power = 0, items = {}}
    for _, v in pairs(g_currentMission.vehicleSystem.vehicles) do
        local leased = v.propertyState ~= nil and v.propertyState ~= VehiclePropertyState.OWNED
        if v.ownerFarmId == farmId and not leased and v.configFileName ~= nil then
            own.xml[v.configFileName] = true
            local item = g_storeManager:getItemByXMLFilename(v.configFileName)
            if item ~= nil then
                own.brandCat[brandCategory(item)] = true
                for _, c in ipairs(item.categoryNames or {}) do
                    own.cats[string.upper(c)] = true
                end
                own.power = math.max(own.power, number(loadSpecs(item).power) or 0)
                table.insert(own.items, item)
            end
        end
    end
    return own
end

---------------------------------------------------------------------------------------------------
-- Vorsaetze: Saetze des Spiels (Leihgeraete der Auftraege) und die Kombinationen des Shops
---------------------------------------------------------------------------------------------------

local function isHeader(item)
    return item ~= nil and HEADER[mainCategory(item)] == true
end

---alle Vorsatz-Eintraege, die zu dieser Maschine passen, Menge xml -> true
local function headersOf(item)
    local set = {}
    for _, sizes in pairs(g_missionManager ~= nil and g_missionManager.missionVehicles or {}) do
        for _, groups in pairs(sizes) do
            for _, group in ipairs(groups) do
                local contains = false
                for _, v in ipairs(group.vehicles or {}) do
                    contains = contains or v.filename == item.xmlFilename
                end
                for _, v in ipairs(contains and group.vehicles or {}) do
                    if isHeader(g_storeManager:getItemByXMLFilename(v.filename)) then
                        set[v.filename] = true
                    end
                end
            end
        end
    end
    for _, combination in ipairs(loadSpecs(item).combinations or {}) do
        pcall(function()
            for _, hit in ipairs(g_storeManager:getItemsByCombinationData(combination) or {}) do
                if isHeader(hit.storeItem) then
                    set[hit.storeItem.xmlFilename] = true
                end
            end
        end)
    end
    return set
end

---guenstigster passender Vorsatz aus dem Angebot, nil = keiner
local function pickHeader(farmId, item, own, st, pool)
    local fits, best = headersOf(item), nil
    for _, v in ipairs(pool) do
        local xml = v.item.xmlFilename
        if fits[xml] and not st.used[xml] and not own.xml[xml] and AK.rulesAllowVehicle(farmId, v.item)
            and (best == nil or v.price < best.price or v.price == best.price and xml < best.item.xmlFilename) then
            best = v
        end
    end
    return best
end

-- fuer die Maschinenziele (ABGoal.lua): dieselben Regeln wie der Fund
F.FACH_BY_NAME, F.CARRIERS, F.SELF, F.HEADER = FACH_BY_NAME, CARRIERS, SELF, HEADER
F.owned, F.loadSpecs, F.number, F.headersOf = owned, loadSpecs, number, headersOf
F.mainCategory, F.brandCategory = mainCategory, brandCategory

---------------------------------------------------------------------------------------------------
-- Gebraucht: Alter, Stunden, Schaden je Ziehung; Wert wie ihn das Spiel rechnet
---------------------------------------------------------------------------------------------------

function F.condition(farmId, draw)
    local age = 12 + math.floor(AK.fundRoll(farmId, draw, "alter") * 85)
    local perYear = 5 + AK.fundRoll(farmId, draw, "stunden") * 55
    return {age = age, hours = math.floor(perYear * age / 12 + 0.5),
        damage = 0.05 + AK.fundRoll(farmId, draw, "schaden") * 0.15,
        wear = 0.05 + AK.fundRoll(farmId, draw, "lack") * 0.2}
end

---Gebrauchtwert; nil, wenn das Spiel die Rechnung nicht hergibt (dann gilt der Neupreis und die Maschine kommt neu)
function F.usedValue(item, price, cond)
    local value = nil
    pcall(function()
        local repair, paint = 0, 0
        if Wearable ~= nil and Wearable.calculateRepairPrice ~= nil then
            repair = Wearable.calculateRepairPrice(price, cond.damage) or 0
        end
        if Wearable ~= nil and Wearable.calculateRepaintPrice ~= nil then
            paint = Wearable.calculateRepaintPrice(price, cond.wear) or 0
        end
        local v = Vehicle.calculateSellPrice(item, cond.age, cond.hours * 3600000, price, repair, paint)
        if type(v) == "number" and v == v and v > 0 and v < math.huge then
            value = math.floor(math.min(v, price))
        end
    end)
    return value
end

---------------------------------------------------------------------------------------------------
-- Auswahl der Maschine
---------------------------------------------------------------------------------------------------

---hat der Hof ein Fahrzeug, an das dieses Werkzeug passt? Ohne Werkzeug-Kategorie immer ja
local function hasCarrier(item, own)
    local needed, found = false, false
    for _, c in ipairs(item.categoryNames or {}) do
        for _, carrier in ipairs(AK.splitWords(CARRIERS[string.upper(c)])) do
            needed, found = true, found or own.cats[carrier] == true
        end
    end
    return found or not needed
end

---passt diese Maschine zum Hof? Gibt den Vorsatz (oder false ohne Vorsatz) zurueck, nil = nein
local function fits(farmId, v, own, st, recent, pool)
    local item, xml = v.item, v.item.xmlFilename
    if st.used[xml] or own.xml[xml] or own.brandCat[brandCategory(item)] or recent[item.brandIndex or false]
        or not AK.rulesAllowVehicle(farmId, item) or not hasCarrier(item, own) then
        return nil
    end
    local category = mainCategory(item)
    local specs = loadSpecs(item)
    local need = number(specs.neededPower) or 0
    if specs.power == nil and need > own.power then
        return nil      -- Anbaugeraet ohne Schlepper, der es zieht
    elseif HEADER[category] then
        for _, harvester in ipairs(own.items) do
            if headersOf(harvester)[xml] then
                return false
            end
        end
        return nil
    elseif SELF[category] then
        return pickHeader(farmId, item, own, st, pool)
    end
    return false
end

F.fits = fits
---Nuetzt diese Maschine dem Hof? Wein- und Olivengeraete nur mit Weinberg oder Hain, Werkzeug nur mit passendem Traeger, Anbaugeraet nur
---mit genug PS, Vorsatz nur mit eigener Erntemaschine, Erntemaschine nur mit eigenem Vorsatz. along = Eintraege, die mitkommen und wie eigene
---zaehlen. farmId = nil: Hof noch unbekannt, dann nur, was jeder Hof brauchen kann. Marken, Dopplungen und Rolle prueft das nicht.
function AK.isUseful(farmId, item, along)
    if item == nil or AK.isVineItem(item.categoryNames) and not AK.hasVineyard(farmId) then
        return false
    end
    local ok, useful = pcall(function()
        local category = mainCategory(item)
        if farmId == nil or farmId <= 0 then
            return not HEADER[category] and not SELF[category] and hasCarrier(item, {cats = {}})
        end
        local own = owned(farmId)
        for _, other in ipairs(along or {}) do
            for _, c in ipairs(other.categoryNames or {}) do
                own.cats[string.upper(c)] = true
            end
            own.power = math.max(own.power, number(loadSpecs(other).power) or 0)
            table.insert(own.items, other)
        end
        local specs = loadSpecs(item)
        if not hasCarrier(item, own) or specs.power == nil and (number(specs.neededPower) or 0) > own.power then
            return false
        elseif HEADER[category] then
            for _, harvester in ipairs(own.items) do
                if headersOf(harvester)[item.xmlFilename] then
                    return true
                end
            end
            return false
        elseif SELF[category] then
            local fitting = headersOf(item)
            for _, header in ipairs(own.items) do
                if fitting[header.xmlFilename] then
                    return true
                end
            end
            return false
        end
        return true
    end)
    if not ok then
        AK.log("Maschine nicht pruefbar (%s): %s", tostring(item.xmlFilename), tostring(useful))
        return true
    end
    return useful == true
end

---Fahrzeuge eines Fachs, deren Preis ueberhaupt in den Rahmen passen kann (ohne eine Fahrzeugdatei zu lesen), und die
---volle Pruefung dazu: liefert den Fund oder nil
local function prepare(farmId, tierName, fachName, value, cond)
    local tier, st = TIERS[RANK[tierName]], F.farm(farmId)
    local set = FACH_BY_NAME[fachName].set
    local hi = tier.ratio ~= nil and math.min(tier.hi, tier.ratio * value) or tier.hi
    if tierName == "legend" and AK.cal.monthNo() - st.born < YOUNG_MONTHS then
        hi = YOUNG_HI
    end
    local own, recent, pool = owned(farmId), {}, AK.getVehiclePool()
    for _, brand in ipairs(st.brands) do
        recent[brand] = true
    end
    local function worthOf(part)
        local worth = F.usedValue(part.item, part.price, cond)
        return worth or math.floor(part.price), worth ~= nil
    end
    local list = {}
    for _, v in ipairs(pool) do
        local inFach = false
        for c in pairs(v.cats) do
            inFach = inFach or set[c] == true
        end
        if inFach and (tierName ~= "legend" or v.price <= LEGEND_NEW_MAX) then
            local worth = worthOf(v)
            -- ein Vorsatz (nur bei SELF) hebt den Wert noch: nach unten erst dann pruefen
            if worth <= hi and (worth >= tier.lo or SELF[mainCategory(v.item)]) then
                table.insert(list, v)
            end
        end
    end
    table.sort(list, function(a, b) return a.item.xmlFilename < b.item.xmlFilename end)
    local function check(v)
        local header = fits(farmId, v, own, st, recent, pool)
        if header == nil then
            return nil
        end
        local parts = {v, header or nil}
        local total, new, used, values = 0, 0, true, {}
        for i, part in ipairs(parts) do
            local worth, known = worthOf(part)
            used, values[i] = used and known, worth
            total, new = total + worth, new + part.price
        end
        if total >= tier.lo and total <= hi and (tierName ~= "legend" or new <= LEGEND_NEW_MAX) then
            return {parts = parts, values = values, value = total, used = used}
        end
        return nil
    end
    return list, check
end

---alle passenden Funde eines Fachs in dieser Stufe fuer einen Abschluss dieses Werts
function F.candidates(farmId, tierName, fachName, value, cond)
    local list, check = prepare(farmId, tierName, fachName, value, cond)
    local out = {}
    for _, v in ipairs(list) do
        table.insert(out, check(v))
    end
    return out
end

---Reihenfolge der Faecher: aus dem Beutel zuerst die andere Seite als zuletzt, dann der Rest, dann die schon gezogenen
local function fachOrder(farmId, draw, st)
    if #st.bag == 0 then
        for _, f in ipairs(FACH) do
            table.insert(st.bag, f.name)
        end
    end
    local groups, inBag = {{}, {}, {}}, {}
    for _, name in ipairs(st.bag) do
        inBag[name] = true
        local side = FACH_BY_NAME[name].side
        table.insert(groups[(side == st.lastSide and (side == "acker" or side == "stall")) and 2 or 1], name)
    end
    for _, f in ipairs(FACH) do
        if not inBag[f.name] then
            table.insert(groups[3], f.name)
        end
    end
    local order = {}
    for g, group in ipairs(groups) do
        while #group > 0 do
            table.insert(order, table.remove(group, pickIndex(farmId, draw, "fach" .. g .. "_" .. #group, #group)))
        end
    end
    return order
end

local function takeFund(farmId, draw, st, fachName, tierName, c, cond)
    local files, values, names = {}, {}, {}
    for i, part in ipairs(c.parts) do
        files[i], values[i] = part.item.xmlFilename, c.values[i]
        names[i] = AK.getVehicleName(part.item)
        st.used[files[i]] = true
    end
    table.insert(st.brands, c.parts[1].item.brandIndex)
    while #st.brands > 2 do
        table.remove(st.brands, 1)
    end
    table.removeElement(st.bag, fachName)
    local side = FACH_BY_NAME[fachName].side
    if side == "acker" or side == "stall" then
        st.lastSide = side
    end
    if tierName == "legend" then
        st.nextLegend = F.nextLegendAfter(farmId, draw)
        st.lastLegend = AK.cal.monthNo()
    end
    local share = AK.cfg("fundCashShare")
    return {files = files, values = values, name = table.concat(names, " + "), value = c.value, used = c.used, tier = tierName,
        cash = math.floor(c.value * share), age = cond.age, hours = cond.hours, damage = cond.damage, wear = cond.wear,
        side = side, from = "", loading = false}
end

---ein zufaelliger passender Fund: in fester Zufallsfolge pruefen, der erste passende zaehlt. Alle passenden sind gleich
---wahrscheinlich, gelesen werden nur wenige Fahrzeugdateien
local function pickOne(farmId, draw, tierName, fachName, value, cond)
    local list, check = prepare(farmId, tierName, fachName, value, cond)
    for n = #list, 1, -1 do
        local i = pickIndex(farmId, draw, "geraet" .. tierName .. fachName .. n, n)
        local found = check(list[i])
        if found ~= nil then
            return found
        end
        list[i] = list[n]
    end
    return nil
end

---erster Fund in dieser Faecher-Folge, die Stufen von oben nach unten; nil = in keinem Fach
local function pickFrom(farmId, draw, order, topRank, bottomRank, value, cond)
    for _, fachName in ipairs(order) do
        for rank = topRank, bottomRank, -1 do
            local found = pickOne(farmId, draw, TIERS[rank].name, fachName, value, cond)
            if found ~= nil then
                return fachName, TIERS[rank].name, found
            end
        end
    end
    return nil
end

---Fund fuer diese Ziehung festlegen (noch nicht am Hof gespeichert), nil = nichts Passendes. Passt die Stufe nicht,
---geht es im selben Fach eine Stufe tiefer, ein leeres Fach gibt an das naechste weiter. Ein grosser Fund wird zuerst
---in allen Faechern gesucht.
function F.pick(farmId, draw, tierName, value)
    local st, cond = F.farm(farmId), F.condition(farmId, draw)
    local order, rank = fachOrder(farmId, draw, st), RANK[tierName]
    local fachName, got, c = nil, nil, nil
    if rank == RANK.legend then
        fachName, got, c = pickFrom(farmId, draw, order, rank, rank, value, cond)
        rank = rank - 1
    end
    if c == nil then
        fachName, got, c = pickFrom(farmId, draw, order, rank, 1, value, cond)
    end
    return c ~= nil and takeFund(farmId, draw, st, fachName, got, c, cond) or nil
end

---Haelt eine andere Mod den grossen Fund gerade zurueck (g_currentMission.hofJahr)? Fehlt sie oder scheitert die Frage: nein
function F.isPaused(farmId)
    local ok, paused = pcall(function() return g_currentMission.hofJahr.fundPause(farmId) end)
    return ok and paused == true
end

---Monate seit dem letzten grossen Fund dieses Hofs, nil = nie
function F.monthsSinceLegend(farmId)
    local st = F.farms[farmId]
    if st == nil or st.lastLegend == nil then
        return nil
    end
    return math.max(0, AK.cal.monthNo() - st.lastLegend)
end

---Stufe einer Ziehung: ein faelliger grosser Fund geht vor, sonst gewuerfelt; nil = diesmal nichts
function F.drawTier(farmId, draw, value, maxTier)
    local st, rareOk = F.farm(farmId), value >= AK.cfg("fundRareValue")
    -- waehrend einer Pause wird ganz normal gelost, der grosse bleibt faellig und kommt danach
    if maxTier == "legend" and rareOk and draw >= st.nextLegend and not F.isPaused(farmId) then
        return "legend"
    end
    local z = AK.fundRoll(farmId, draw, "stufe")
    if z < 0.53 then
        return nil
    elseif z < 0.83 then
        return "useful"
    elseif z < 0.95 or not rareOk then
        return "nice"
    end
    return "rare"
end

---------------------------------------------------------------------------------------------------
-- Anlaesse (Server)
---------------------------------------------------------------------------------------------------

local function occasion(farmId, value, name, maxTier)
    if g_server == nil or not AK.cfg("bookFund") or farmId == nil or farmId == FarmManager.SPECTATOR_FARM_ID
        or g_farmManager:getFarmById(farmId) == nil or (value or 0) < AK.cfg("fundMinValue") then
        return
    end
    local p = pending[farmId]
    if p == nil then
        pending[farmId] = {value = value, name = name or "", maxTier = maxTier}
    else
        -- mehrere Anlaesse in derselben Sekunde (Vertrag und seine Gruppe): der groesste zaehlt
        if value > p.value then
            p.value = value
        end
        p.name = p.name ~= "" and p.name or name or ""
        p.maxTier = RANK[maxTier] > RANK[p.maxTier] and maxTier or p.maxTier
    end
end

---Wert eines fertigen Vertrags: bei Lieferungen Ware und Praemie
function F.contractValue(c)
    if c.kind == "delivery" and c.delivery ~= nil then
        return math.floor(c.delivery.liters * c.delivery.price + c.delivery.premium + 0.5)
    end
    return AK.calcSums(c, c.farmId).total
end

---fertiger Vertrag: nicht geteilt, ohne Fahrzeug als Lohn, keine Verarbeitung in einer Fabrik
function F.onClosed(c, state)
    if state ~= "done" or c.shared or c.vehicle ~= nil or c.kind == "toll" or handled[c] then
        return
    end
    handled[c] = true
    occasion(c.farmId, F.contractValue(c), AK.customerArg(c), "legend")
end

function F.onGroupDone(farmId, group, sum)
    occasion(farmId, sum, "", "legend")
end

---Etappe des gemeinsamen Vorhabens: hoechstens ein seltener Fund
function F.onStage(farmId, value)
    occasion(farmId, value, "", "rare")
end

---Name fuer eine Meldung, hoechstens max Zeichen (Meldungen sind auf 90 begrenzt): erst ohne Vorsatz, dann abgeschnitten
local function shortName(name, max)
    local function chars(s)
        local list = {}
        for char in string.gmatch(s, "[%z\1-\127\194-\244][\128-\191]*") do
            table.insert(list, char)
        end
        return list
    end
    if #chars(name) <= max then
        return name
    end
    local first = string.match(name, "^(.-) %+ ") or name
    local list = chars(first)
    if #list <= max then
        return first
    end
    return table.concat(list, "", 1, max - 1) .. "\226\128\166"
end

---Ziehung verbrauchen; das Ergebnis steht sofort fest
local function draw(farmId, p)
    local st = F.farm(farmId)
    if not st.ready or st.fund ~= nil then
        return
    end
    st.ready = false
    st.draws = st.draws + 1
    local tierName = F.drawTier(farmId, st.draws, p.value, p.maxTier)
    local fund = tierName ~= nil and F.pick(farmId, st.draws, tierName, p.value) or nil
    if fund ~= nil then
        fund.from = p.name
        st.fund = fund
        dirty = true
        AK.notify(farmId, "ak_hm_notify_fund", shortName(fund.name, 28))
        AK.log("Fund fuer Hof %d: %s (%s, Wert %d EUR)", farmId, fund.name, fund.tier, fund.value)
    end
end

---------------------------------------------------------------------------------------------------
-- Verkaufsgrenze im ersten Jahr: getSellPrice der einen Maschine
---------------------------------------------------------------------------------------------------

local function capVehicle(v, cap)
    if v.akFundCap ~= nil or v.getSellPrice == nil then
        return
    end
    local original = v.getSellPrice
    v.akFundRaw, v.akFundCap = rawget(v, "getSellPrice"), cap
    v.getSellPrice = function(self, ...)
        return math.min(original(self, ...), cap)
    end
end

local function uncapVehicle(v)
    if v ~= nil and v.akFundCap ~= nil then
        v.getSellPrice, v.akFundRaw, v.akFundCap = v.akFundRaw, nil, nil
    end
end

local function uniqueIdOf(v)
    local ok, uid = pcall(function()
        return v.uniqueId or v.getUniqueId ~= nil and v:getUniqueId() or nil
    end)
    return ok and uid ~= nil and tostring(uid) or nil
end

F.uniqueIdOf = uniqueIdOf

local function findVehicle(mark)
    if mark.objectId ~= nil then
        return NetworkUtil.getObject(mark.objectId)
    end
    for _, v in pairs(g_currentMission.vehicleSystem.vehicles) do
        if uniqueIdOf(v) == mark.uid then
            return v
        end
    end
    return nil
end

---Grenzen setzen und abgelaufene entfernen, auf Server und beim Mitspieler
function F.updateMarks()
    local month = AK.cal.monthNo()
    for _, st in pairs(F.farms) do
        for i = #st.marks, 1, -1 do
            local mark = st.marks[i]
            local v = findVehicle(mark)
            if month >= mark.till then
                uncapVehicle(v)
                table.remove(st.marks, i)
                dirty = true
            elseif v ~= nil then
                capVehicle(v, mark.cap)
                if g_server ~= nil then
                    -- neu gebaut (Werkstatt, Laden): neue Netz-Nummer, die Mitspieler brauchen sie
                    local id = NetworkUtil.getObjectId(v)
                    if id ~= mark.sent then
                        mark.sent, dirty = id, true
                    end
                end
            end
        end
    end
end

---Server: Verkaufsgrenze fuer eine Maschine, die nicht aus dem Fund kommt. cap in Euro, Dauer in Monaten.
---Speichern, Netz, Ablauf und Aufheben laufen wie bei den Marken des Funds.
function F.addMark(farmId, uid, cap, months)
    table.insert(F.farm(farmId).marks,
        {uid = tostring(uid), cap = math.max(0, math.floor(cap)), till = AK.cal.monthNo() + math.floor(months)})
    dirty = true
    F.updateMarks()
end

---------------------------------------------------------------------------------------------------
-- Abholen und Abloesen (Server)
---------------------------------------------------------------------------------------------------

local function applyCondition(v, fund)
    if not fund.used then
        return
    end
    v.age = fund.age
    pcall(function() v:setOperatingTime(fund.hours * 3600000) end)
    pcall(function() v:setDamageAmount(fund.damage, true) end)
    pcall(function() v:addWearAmount(fund.wear, true) end)
end

F.applyCondition = applyCondition

---Von einer Lieferung, die beim Speichern erst halb da war, stehen nach dem Neustart Teile herum: sie gehen wieder,
---der Fund ist ja noch offen
local function removeStale(st)
    local fund = st.fund
    if fund == nil or fund.loading or fund.parts == nil then
        return
    end
    local stale = {}
    for _, uid in ipairs(fund.parts) do
        stale[uid] = true
    end
    for _, v in ipairs({unpack(g_currentMission.vehicleSystem.vehicles)}) do
        if stale[uniqueIdOf(v)] then
            AK.log("Halbe Lieferung von vor dem Neustart entfernt: %s", tostring(v.configFileName))
            pcall(v.delete, v)
        end
    end
    fund.parts, dirty = nil, true
end

local function onDelivered(farmId, fund, success, vehicles)
    local st = F.farms[farmId]
    if st == nil or st.fund ~= fund then
        for _, v in ipairs(vehicles or {}) do
            pcall(v.delete, v)      -- der Hof wurde waehrend des Ladens geloescht
        end
        return
    end
    fund.loading, fund.parts, dirty = false, nil, true
    if not success then
        AK.notify(farmId, "ak_hm_fund_err_load")
        return
    end
    local till = AK.cal.monthNo() + AK.cfg("fundCapMonths")
    for _, v in ipairs(vehicles) do
        local value = fund.value
        for i, file in ipairs(fund.files) do
            if v.configFileName == file then
                value = fund.values[i]
            end
        end
        applyCondition(v, fund)
        local uid = uniqueIdOf(v)
        if uid ~= nil then
            table.insert(st.marks, {uid = uid, cap = math.floor(value * AK.cfg("fundCashShare")), till = till})
            AK.callBank("geschenk", farmId, uid)
        else
            AK.log("Fund an Hof %d ohne Kennung: keine Verkaufsgrenze", farmId)
        end
    end
    st.fund = nil
    F.updateMarks()
    AK.notify(farmId, "ak_notify_vehicleReady", fund.name)
    AK.log("Fund geliefert: %s an Hof %d", fund.name, farmId)
end

local ERRORS = {missing = "ak_hm_fund_err_missing", role = "ak_hm_fund_err_role", blocked = "ak_hm_fund_err_blocked"}

function F.claim(farmId)
    local st = F.farms[farmId]
    local fund = st ~= nil and st.fund or nil
    if fund == nil then
        return false, "akb_err_gone"
    elseif fund.loading then
        return false, "akb_err_already"
    end
    removeStale(st)
    fund.loading, fund.parts, dirty = true, {}, true
    local called, ok, why = pcall(AK.loadVehicleSet, farmId, fund.files, function(success, vehicles)
        onDelivered(farmId, fund, success, vehicles)
    end, function(vehicles)
        for _, v in ipairs(vehicles) do
            table.insert(fund.parts or {}, uniqueIdOf(v))
        end
    end)
    if not called or not ok then
        fund.loading, fund.parts = false, nil
        if not called then
            AK.log("Fehler beim Holen des Funds fuer Hof %d: %s", farmId, tostring(ok))
            return false, "ak_hm_fund_err_load"
        end
        return false, ERRORS[why]
    end
    return true
end

---Abloese als sonstige Einnahme: sie zaehlt weder fuer die Bank noch fuers Amt
function F.cashOut(farmId)
    local st = F.farms[farmId]
    local fund = st ~= nil and st.fund or nil
    if fund == nil then
        return false, "akb_err_gone"
    elseif fund.loading then
        return false, "akb_err_already"
    end
    removeStale(st)
    local ok, err = pcall(g_currentMission.addMoney, g_currentMission, fund.cash, farmId, MoneyType.OTHER, true, true)
    if not ok then
        AK.log("Fehler beim Buchen von %d EUR fuer Hof %d: %s", fund.cash, farmId, tostring(err))
        return false, "akb_err_unknown"
    end
    st.fund, dirty = nil, true
    AK.notify(farmId, "ak_hm_notify_fundCash", shortName(fund.name, 36), "$" .. fund.cash)
    AK.log("Fund abgeloest: %s, Hof %d, %d EUR", fund.name, farmId, fund.cash)
    return true
end

---------------------------------------------------------------------------------------------------
-- "Besonderes" im Auftragsbuch (auf Server und Mitspieler)
---------------------------------------------------------------------------------------------------

function F.entries(farmId)
    local st = F.farms[farmId]
    local fund = st ~= nil and st.fund or nil
    if fund == nil then
        return {}
    end
    local from = fund.from ~= "" and AK.argText(fund.from) or AK.text("ak_hm_fund_neighbor")
    -- Name aus dem eigenen Shop (Sprache dieses PCs), sonst der gespeicherte
    local names = {}
    for _, file in ipairs(fund.files) do
        local part = g_storeManager ~= nil and g_storeManager:getItemByXMLFilename(file) or nil
        table.insert(names, part ~= nil and AK.getVehicleName(part) or nil)
    end
    local name = #names == #fund.files and table.concat(names, " + ") or fund.name
    local lines = {}
    if fund.tier == "legend" then
        table.insert(lines, AK.text("ak_hm_fund_textLegend", from))
    else
        table.insert(lines, AK.text("ak_hm_fund_text", from, name))
    end
    table.insert(lines, fund.used and AK.text("ak_hm_fund_used", tostring(fund.age), tostring(fund.hours)) or AK.text("ak_hm_fund_new"))
    table.insert(lines, AK.text("ak_hm_fund_gift", AK.formatMoney(fund.cash)))
    table.insert(lines, AK.text("ak_hm_fund_upkeep"))
    local buttons = {}
    if fund.loading then
        table.insert(lines, AK.text("ak_hm_fund_waiting"))
    else
        table.insert(lines, AK.text("ak_hm_fund_pickup"))
        buttons = {{id = "claim", text = AK.text("ak_hm_fund_claim")},
            {id = "cashOut", text = AK.text("ak_hm_fund_cashOut", AK.formatMoney(fund.cash)),
                confirm = AK.text("ak_hm_fund_confirm", AK.formatMoney(fund.cash))}}
    end
    local item = g_storeManager ~= nil and g_storeManager:getItemByXMLFilename(fund.files[1]) or nil
    return {{key = "fund", revier = fund.side, title = AK.text("ak_hm_fund_title", name), lines = lines, buttons = buttons,
        image = item ~= nil and item.imageFilename or nil}}
end

---Knopf aus "Besonderes"; das Recht dazu hat der Aufrufer schon geprueft
function F.action(farmId, key, id)
    if key ~= "fund" then
        return false, "akb_err_unknown"
    elseif id == "claim" then
        return F.claim(farmId)
    elseif id == "cashOut" then
        return F.cashOut(farmId)
    end
    return false, "akb_err_unknown"
end

---------------------------------------------------------------------------------------------------
-- Spielstand (eigener Knoten; ein laufendes Laden steht als offen darin)
---------------------------------------------------------------------------------------------------

function F.clear(farmId)
    if farmId == nil then
        F.farms, pending = {}, {}
    else
        F.farms[farmId], pending[farmId] = nil, nil
    end
end

local function join(list)
    return table.concat(list, "|")
end

local function split(text)
    local list = {}
    for part in string.gmatch(text or "", "[^|]+") do
        table.insert(list, part)
    end
    return list
end

local function each(xml, path, func)
    local i = 0
    while hasXMLProperty(xml, string.format("%s(%d)", path, i)) do
        func(string.format("%s(%d)", path, i))
        i = i + 1
    end
end

local function saveFund(xml, k, fund)
    setXMLString(xml, k .. "#files", join(fund.files))
    setXMLString(xml, k .. "#values", join(fund.values))
    setXMLString(xml, k .. "#name", fund.name)
    setXMLString(xml, k .. "#from", fund.from)
    setXMLString(xml, k .. "#tier", fund.tier)
    setXMLString(xml, k .. "#side", fund.side)
    setXMLBool(xml, k .. "#used", fund.used)
    for _, name in ipairs({"value", "cash", "age", "hours"}) do
        setXMLInt(xml, k .. "#" .. name, fund[name])
    end
    setXMLFloat(xml, k .. "#damage", fund.damage)
    setXMLFloat(xml, k .. "#wear", fund.wear)
    if fund.parts ~= nil and #fund.parts > 0 then
        setXMLString(xml, k .. "#parts", join(fund.parts))
    end
end

local function loadFund(xml, k)
    local files, values = split(getXMLString(xml, k .. "#files")), {}
    for i, v in ipairs(split(getXMLString(xml, k .. "#values"))) do
        values[i] = tonumber(v) or 0
    end
    if #files == 0 then
        return nil
    end
    local fund = {files = files, values = values, loading = false, used = getXMLBool(xml, k .. "#used") == true}
    for _, name in ipairs({"name", "from", "tier", "side"}) do
        fund[name] = getXMLString(xml, k .. "#" .. name) or ""
    end
    for _, name in ipairs({"value", "cash", "age", "hours"}) do
        fund[name] = getXMLInt(xml, k .. "#" .. name) or 0
    end
    fund.damage, fund.wear = getXMLFloat(xml, k .. "#damage") or 0, getXMLFloat(xml, k .. "#wear") or 0
    local parts = split(getXMLString(xml, k .. "#parts"))
    fund.parts = #parts > 0 and parts or nil
    return fund
end

function F.save(xml, key)
    local ids = {}
    for farmId in pairs(F.farms) do
        table.insert(ids, farmId)
    end
    table.sort(ids)
    for n, farmId in ipairs(ids) do
        local st, k = F.farms[farmId], string.format("%s.farm(%d)", key, n - 1)
        setXMLInt(xml, k .. "#id", farmId)
        for _, name in ipairs({"draws", "seconds", "born", "nextLegend"}) do
            setXMLInt(xml, k .. "#" .. name, st[name])
        end
        setXMLBool(xml, k .. "#ready", st.ready)
        if st.lastLegend ~= nil then
            setXMLInt(xml, k .. "#lastLegend", st.lastLegend)
        end
        setXMLString(xml, k .. "#lastSide", st.lastSide)
        setXMLString(xml, k .. "#bag", join(st.bag))
        setXMLString(xml, k .. "#brands", join(st.brands))
        local used = {}
        for file in pairs(st.used) do
            table.insert(used, file)
        end
        table.sort(used)
        for i, file in ipairs(used) do
            setXMLString(xml, string.format("%s.used(%d)#file", k, i - 1), file)
        end
        for i, mark in ipairs(st.marks) do
            local m = string.format("%s.mark(%d)", k, i - 1)
            setXMLString(xml, m .. "#uid", mark.uid)
            setXMLInt(xml, m .. "#cap", mark.cap)
            setXMLInt(xml, m .. "#till", mark.till)
        end
        if st.fund ~= nil then
            saveFund(xml, k .. ".offer", st.fund)
        end
    end
end

function F.load(xml, key)
    F.clear()
    each(xml, key .. ".farm", function(k)
        local farmId = getXMLInt(xml, k .. "#id")
        if farmId == nil then
            return
        end
        local st = F.farm(farmId)
        for _, name in ipairs({"draws", "seconds", "born", "nextLegend"}) do
            st[name] = getXMLInt(xml, k .. "#" .. name) or st[name]
        end
        st.ready = getXMLBool(xml, k .. "#ready") == true
        st.lastLegend = getXMLInt(xml, k .. "#lastLegend")
        st.lastSide = getXMLString(xml, k .. "#lastSide") or ""
        st.bag = {}
        for _, name in ipairs(split(getXMLString(xml, k .. "#bag"))) do
            if FACH_BY_NAME[name] ~= nil then
                table.insert(st.bag, name)
            end
        end
        for i, brand in ipairs(split(getXMLString(xml, k .. "#brands"))) do
            st.brands[i] = tonumber(brand)
        end
        each(xml, k .. ".used", function(u)
            st.used[getXMLString(xml, u .. "#file") or ""] = true
        end)
        each(xml, k .. ".mark", function(m)
            local uid = getXMLString(xml, m .. "#uid")
            if uid ~= nil then
                table.insert(st.marks, {uid = uid, cap = getXMLInt(xml, m .. "#cap") or 0, till = getXMLInt(xml, m .. "#till") or 0})
            end
        end)
        st.fund = hasXMLProperty(xml, k .. ".offer") and loadFund(xml, k .. ".offer") or nil
        -- aelterer Spielstand mit liegendem grossem Fund: der zaehlt ab jetzt
        if st.lastLegend == nil and st.fund ~= nil and st.fund.tier == "legend" then
            st.lastLegend = AK.cal.monthNo()
        end
    end)
end

if AK.registerSaveNode ~= nil then
    AK.registerSaveNode("fund", {save = F.save, load = F.load, clear = F.clear})
else
    AK.log("Warnung: der Fund wird nicht gespeichert (ABFund.lua muss nach ABSave.lua geladen werden)")
end

---------------------------------------------------------------------------------------------------
-- Netz: Server -> Mitspieler, liegende Funde und Verkaufsgrenzen
---------------------------------------------------------------------------------------------------

local function refreshPage()
    if AKBookMenu ~= nil and AKBookMenu.onDataChanged ~= nil and g_dedicatedServer == nil then
        AKBookMenu.onDataChanged()
    end
end

ABFundEvent = {}
local ABFundEvent_mt = Class(ABFundEvent, Event)
InitEventClass(ABFundEvent, "ABFundEvent")

function ABFundEvent.emptyNew()
    return Event.new(ABFundEvent_mt)
end

function ABFundEvent.new()
    return ABFundEvent.emptyNew()
end

---Grenzen, deren Maschine eine Netz-Nummer hat
local function sendableMarks(st)
    local list = {}
    for _, mark in ipairs(st.marks) do
        local v = findVehicle(mark)
        local id = v ~= nil and NetworkUtil.getObjectId(v) or nil
        if id ~= nil then
            table.insert(list, {id = id, cap = mark.cap, till = mark.till})
        end
    end
    return list
end

---Mod-Fahrzeuge liegen auf jedem PC in einem anderen Ordner; das Spiel hat dafuer eine eigene Schreibweise
local function convertName(fnName, file)
    local result = file
    pcall(function()
        result = NetworkUtil[fnName](file) or file
    end)
    return result
end

local FUND_STRINGS = {"name", "from", "tier", "side"}
local FUND_NUMBERS = {"value", "cash", "age", "hours"}

function ABFundEvent:writeStream(streamId, connection)
    local ids = {}
    for farmId, st in pairs(F.farms) do
        if st.fund ~= nil or #st.marks > 0 then
            table.insert(ids, farmId)
        end
    end
    table.sort(ids)
    streamWriteUInt8(streamId, #ids)
    for _, farmId in ipairs(ids) do
        local st = F.farms[farmId]
        streamWriteUInt8(streamId, farmId)
        local fund = st.fund
        streamWriteBool(streamId, fund ~= nil)
        if fund ~= nil then
            streamWriteUInt8(streamId, #fund.files)
            for _, file in ipairs(fund.files) do
                streamWriteString(streamId, convertName("convertToNetworkFilename", file))
            end
            for _, name in ipairs(FUND_STRINGS) do
                streamWriteString(streamId, fund[name])
            end
            for _, name in ipairs(FUND_NUMBERS) do
                streamWriteInt32(streamId, fund[name])
            end
            streamWriteBool(streamId, fund.used)
            streamWriteBool(streamId, fund.loading)
        end
        local marks = sendableMarks(st)
        streamWriteUInt8(streamId, math.min(#marks, 255))
        for i = 1, math.min(#marks, 255) do
            NetworkUtil.writeNodeObjectId(streamId, marks[i].id)
            streamWriteInt32(streamId, marks[i].cap)
            streamWriteUInt16(streamId, marks[i].till)
        end
    end
end

function ABFundEvent:readStream(streamId, connection)
    if not connection:getIsServer() then
        return
    end
    local farms = {}
    for _ = 1, streamReadUInt8(streamId) do
        local farmId = streamReadUInt8(streamId)
        local st = {marks = {}}
        if streamReadBool(streamId) then
            local fund = {files = {}}
            for i = 1, streamReadUInt8(streamId) do
                fund.files[i] = convertName("convertFromNetworkFilename", streamReadString(streamId))
            end
            for _, name in ipairs(FUND_STRINGS) do
                fund[name] = streamReadString(streamId)
            end
            for _, name in ipairs(FUND_NUMBERS) do
                fund[name] = streamReadInt32(streamId)
            end
            fund.used = streamReadBool(streamId)
            fund.loading = streamReadBool(streamId)
            st.fund = fund
        end
        for i = 1, streamReadUInt8(streamId) do
            local id = NetworkUtil.readNodeObjectId(streamId)
            local cap = streamReadInt32(streamId)
            st.marks[i] = {objectId = id, cap = cap, till = streamReadUInt16(streamId)}
        end
        farms[farmId] = st
    end
    if g_server ~= nil then
        return
    end
    for _, st in pairs(F.farms) do
        for _, mark in ipairs(st.marks) do
            uncapVehicle(findVehicle(mark))     -- abgelaufene Grenzen stehen nicht mehr im neuen Stand
        end
    end
    F.farms = farms
    F.updateMarks()
    refreshPage()
end

---------------------------------------------------------------------------------------------------
-- Takt
---------------------------------------------------------------------------------------------------

---Spielzeit der Hoefe mit Spielern zaehlen; hoechstens eine Ziehung liegt bereit
local function collectTime()
    if not AK.cfg("bookFund") then
        return
    end
    for _, farmId in ipairs(AK.getOnlineFarms()) do
        local st = F.farm(farmId)
        if not st.ready then
            st.seconds = st.seconds + 1
            if st.seconds >= AK.cfg("fundHours") * 3600 then
                st.ready, st.seconds = true, 0
            end
        end
    end
end

local function onSecond()
    if g_server == nil then
        F.updateMarks()
        return
    end
    for _, st in pairs(F.farms) do
        removeStale(st)
    end
    collectTime()
    for farmId, p in pairs(pending) do
        pending[farmId] = nil
        draw(farmId, p)
    end
    F.updateMarks()
    if dirty then
        dirty = false
        AK.broadcast(ABFundEvent.new())
        refreshPage()       -- Gastgeber
    end
end

local registeredAt = nil

AK.registerModule("Fund", {
    onLoaded = function()
        if AK.special ~= nil and AK.special.register ~= nil and registeredAt ~= AK.special then
            registeredAt = AK.special
            AK.special.register("fund", {entries = F.entries, action = F.action})
        end
    end,
    onSecond = onSecond,
    onContractClosed = F.onClosed,
    onFarmDeleted = function(farmId)
        F.clear(farmId)
        dirty = true
    end,
    onPlayerJoined = function(connection)
        for _, st in pairs(F.farms) do
            if st.fund ~= nil or #st.marks > 0 then
                connection:sendEvent(ABFundEvent.new())
                return
            end
        end
    end,
    onDeleteMap = function()
        F.clear()
    end
})

-- FS25_Auftragsketten - Maschinen fuer Vorhaben anderer Mods: Auswahl (Feld, Stall, beides), Lieferung zum Haendler und
-- die Karten fremder Anbieter unter "Besonderes". Alles ueber g_currentMission, weil jede Mod eine eigene Lua-Umgebung hat:
--
--   g_currentMission.hofMaschine.kandidaten(farmId, w)            -> Liste (hoechstens ein Eintrag je Seite), ohne Wirkung
--   g_currentMission.hofMaschine.liefern(farmId, m, o, fertig)    -> true oder false, "missing"|"role"|"blocked"|"busy"
--   g_currentMission.hofMaschine.letzterGrosserFund(farmId)       -> Monate seither, nil = nie
--   g_currentMission.hofBesonderes(name, anbieter)                -> meldet Karten an (AK.special)
--
-- Nach ABFund.lua laden.

local AK = Auftragsketten

AK.goal = AK.goal or {}
local G = AK.goal
local F = AK.fund

G.pending = {}      -- Server: farmId -> laufende Lieferung {loading, parts = {uniqueId, ...}}

local SIDES = {"feld", "tiere", "beide"}
local DEFAULT_FACH = {feld = {"tractor", "soil"}, tiere = {"grass", "yard"}, beide = {"transport", "tractor"}}
local FRAMES = {{0.85, 1.15}, {0.7, 1.3}}
local MAIN_MIN, MAIN_MAX = 0.5, 0.85      -- Anteil von Zugmaschine oder Traeger am Gespann
local TRACTORS = {TRACTORSS = true, TRACTORSM = true, TRACTORSL = true}
local LOADERS = {FRONTLOADERVEHICLES = true, TELELOADERVEHICLES = true, WHEELLOADERVEHICLES = true, SKIDSTEERVEHICLES = true,
    FORESTRYEXCAVATORS = true}

---------------------------------------------------------------------------------------------------
-- Auswahl
---------------------------------------------------------------------------------------------------

---Ist das Werkzeug an dieser Zugmaschine oder diesem Traeger zu gebrauchen (nur nach den Kategorien)?
local function couples(mainCat, cat)
    if mainCat == "TRUCKS" then
        return cat == "TRAILERSSEMI"
    elseif TRACTORS[mainCat] then
        return not (TRACTORS[cat] or LOADERS[cat] or cat == "TRUCKS" or cat == "CARS" or F.CARRIERS[cat]
            or F.SELF[cat] or F.HEADER[cat])
    end
    for _, carrier in ipairs(AK.splitWords(F.CARRIERS[cat])) do
        if carrier == mainCat then
            return true
        end
    end
    return false
end

local function condition(farmId, nr, side, zustand)
    local function roll(name)
        return AK.fundRoll(farmId, nr, "ziel:" .. side .. ":" .. name)
    end
    local age, perYear, damage, wear = 0, 0, 0, 0
    if zustand == "gebraucht" or zustand == nil then
        age = 48 + math.floor(roll("alter") * 49)
        perYear = 14 + roll("stunden") * 22         -- Spielstunden: nach 600 ist eine Maschine im Spiel am Ende
        damage, wear = 0.02 + roll("schaden") * 0.06, 0.1 + roll("lack") * 0.2
    elseif zustand == "vorfuehr" then
        age = 12 + math.floor(roll("alter") * 13)
        perYear = 5 + roll("stunden") * 7
        damage, wear = roll("schaden") * 0.01, roll("lack") * 0.03
    end
    local function round(x)
        return math.floor(x * 1000 + 0.5) / 1000
    end
    return {age = age, hours = math.floor(perYear * age / 12 + 0.5), damage = round(damage), wear = round(wear), used = age > 0}
end

---Alles, was eine Suche braucht. Liest nur, aendert nichts am Zustand.
local function prepare(farmId, w)
    local pool = {}
    for i, v in ipairs(AK.getVehiclePool()) do
        pool[i] = v
    end
    table.sort(pool, function(a, b) return a.item.xmlFilename < b.item.xmlFilename end)
    local ctx = {farmId = farmId, nr = tonumber(w.nr) or 0, pool = pool, own = F.owned(farmId), meiden = w.meiden or {},
        role = {}}
    return ctx
end

local function allowed(ctx, v)
    local xml = v.item.xmlFilename
    local ok = ctx.role[xml]
    if ok == nil then
        ok = AK.rulesAllowVehicle(ctx.farmId, v.item) == true
        if ok and AK.isVineItem ~= nil then     -- Wein- und Olivengeraete nie
            local called, vine = pcall(AK.isVineItem, v.cats)
            ok = not (called and vine == true)
        end
        ctx.role[xml] = ok
    end
    return ok
end

---nicht gemieden, nicht schon in einem anderen Eintrag, erlaubt
local function usable(ctx, v, excluded)
    local xml = v.item.xmlFilename
    return not ctx.meiden[xml] and not excluded.files[xml] and allowed(ctx, v)
end

---nutzt der Hof diese Maschine allein (Regel der Mod, falls vorhanden)?
local function useful(ctx, v)
    if AK.isUseful == nil then
        return true
    end
    local called, ok = pcall(AK.isUseful, ctx.farmId, v.item)
    return not called or ok ~= false
end

---Passt sie zum Hof (wie beim Fund: Dopplung, Rolle, Traeger, Zugkraft, Vorsatz)?
local function fitsFarm(ctx, v, recent)
    return F.fits(ctx.farmId, v, ctx.own, {used = {}, brands = {}}, recent, ctx.pool) ~= nil
end

---erster Treffer in fester Zufallsfolge, ohne Zuruecklegen; test(x) -> Ergebnis oder nil
local function drawFirst(ctx, list, salt, test)
    local copy = {}
    for i, x in ipairs(list) do
        copy[i] = x
    end
    for n = #copy, 1, -1 do
        local i = math.floor(AK.fundRoll(ctx.farmId, ctx.nr, "ziel:" .. salt .. ":" .. n) * n) + 1
        local result = test(copy[i])
        if result ~= nil then
            return result
        end
        copy[i] = copy[n]
    end
    return nil
end

local function inFach(v, set)
    for c in pairs(v.cats) do
        if set[c] then
            return true
        end
    end
    return false
end

local function fachSet(names)
    local set = {}
    for _, name in ipairs(names or {}) do
        local fach = F.FACH_BY_NAME[name]
        for c in pairs(fach ~= nil and fach.set or {}) do
            set[c] = true
        end
    end
    return set
end

---1. einzelne Maschine
local function single(ctx, side, set, lo, hi, recent, excluded, salt)
    local list = {}
    for _, v in ipairs(ctx.pool) do
        if v.price >= lo and v.price <= hi and inFach(v, set) and not F.SELF[F.mainCategory(v.item)] and usable(ctx, v, excluded) then
            table.insert(list, v)
        end
    end
    return drawFirst(ctx, list, salt .. ":einzeln", function(v)
        if fitsFarm(ctx, v, recent) and useful(ctx, v) then
            return {v}
        end
        return nil
    end)
end

---2. Erntemaschine mit passendem Vorsatz
local function harvester(ctx, side, set, lo, hi, recent, excluded, salt)
    local list = {}
    for _, v in ipairs(ctx.pool) do
        if v.price < hi and inFach(v, set) and F.SELF[F.mainCategory(v.item)] and usable(ctx, v, excluded) then
            table.insert(list, v)
        end
    end
    return drawFirst(ctx, list, salt .. ":ernte", function(v)
        if not fitsFarm(ctx, v, recent) then
            return nil
        end
        local fit, headers = F.headersOf(v.item), {}
        for _, h in ipairs(ctx.pool) do
            local xml = h.item.xmlFilename
            if fit[xml] and v.price + h.price >= lo and v.price + h.price <= hi and not ctx.own.xml[xml] and usable(ctx, h, excluded) then
                table.insert(headers, h)
            end
        end
        return drawFirst(ctx, headers, salt .. ":vorsatz:" .. v.item.xmlFilename, function(h) return {v, h} end)
    end)
end

---3. Zugmaschine oder Traeger mit passendem Geraet. toolSet = Faecher des Geraets
local function coupled(ctx, side, mainSet, toolSet, lo, hi, recent, excluded, salt)
    local mains, tools = {}, {}
    for _, v in ipairs(ctx.pool) do
        local cat = F.mainCategory(v.item)
        if v.price < hi and (TRACTORS[cat] or LOADERS[cat] or cat == "TRUCKS") and inFach(v, mainSet) and usable(ctx, v, excluded) then
            table.insert(mains, v)
        end
        if inFach(v, toolSet) then
            table.insert(tools, v)
        end
    end
    return drawFirst(ctx, mains, salt .. ":zug", function(main)
        local mainCat, list = F.mainCategory(main.item), {}
        for _, t in ipairs(tools) do
            local sum = main.price + t.price
            local share = main.price / sum
            local xml = t.item.xmlFilename
            if sum >= lo and sum <= hi and share >= MAIN_MIN and share <= MAIN_MAX and xml ~= main.item.xmlFilename
                and couples(mainCat, F.mainCategory(t.item)) and not ctx.own.xml[xml]
                and not ctx.own.brandCat[F.brandCategory(t.item)] and usable(ctx, t, excluded) then
                table.insert(list, t)
            end
        end
        if #list == 0 or not fitsFarm(ctx, main, recent) then
            return nil
        end
        local power = F.number(F.loadSpecs(main.item).power) or 0
        return drawFirst(ctx, list, salt .. ":geraet:" .. main.item.xmlFilename, function(t)
            local specs = F.loadSpecs(t.item)
            if specs.power == nil and (F.number(specs.neededPower) or 0) <= power then
                return {main, t}
            end
            return nil
        end)
    end)
end

---die drei Stufen in einem Preisrahmen, nil = nichts
local function inFrame(ctx, side, faecher, gespann, lo, hi, recent, excluded, salt)
    local own = fachSet(faecher[side])
    local parts = single(ctx, side, own, lo, hi, recent, excluded, salt)
        or harvester(ctx, side, own, lo, hi, recent, excluded, salt)
    if parts ~= nil or not gespann then
        return parts
    end
    local all = fachSet(faecher[side])
    for c in pairs(fachSet(faecher.beide)) do
        all[c] = true
    end
    -- zuerst ein Geraet aus den eigenen Faechern, sonst eins von "beide"
    return coupled(ctx, side, all, own, lo, hi, recent, excluded, salt .. ":eigen")
        or (side ~= "beide" and coupled(ctx, side, all, all, lo, hi, recent, excluded, salt .. ":alle")) or nil
end

local function sameFiles(entries, parts)
    for _, e in ipairs(entries) do
        local same = #e.files == #parts
        for i, p in ipairs(parts) do
            same = same and e.files[i] == p.item.xmlFilename
        end
        if same then
            return true
        end
    end
    return false
end

---Gebrauchtwert der Teile zusammen
local function valueOf(parts, cond)
    local value = 0
    for _, p in ipairs(parts) do
        local worth = cond.used and F.usedValue(p.item, p.price, cond) or nil
        value = value + (worth or math.floor(p.price))
    end
    return value
end

---Vorschlaege fuer einen Hof: {seite, files, name, neu, wert, age, hours, damage, wear}. Rein rechnend, gleiche Eingabe
---gleiches Ergebnis. w = {n, nr, zustand, gespann, faecher, meiden}
function G.candidates(farmId, w)
    local entries = {}
    local n = w ~= nil and tonumber(w.n) or nil
    if n == nil or n <= 0 then
        return entries
    end
    local faecher = {}
    for _, side in ipairs(SIDES) do
        faecher[side] = w.faecher ~= nil and w.faecher[side] or DEFAULT_FACH[side]
    end
    local ctx = prepare(farmId, w)
    local brands, files = {}, {}
    for _, side in ipairs(SIDES) do
        -- erst andere Marken und Maschinen als die schon vorgeschlagenen, dann gleiche Marken, erst ganz zuletzt auch
        -- gleiche Teile (nur bei sehr kleinem Shop); jeweils zuerst im engen, dann im weiten Rahmen
        local rounds = {{{brands, {files = files}}, {{}, {files = files}}}, {{{}, {files = {}}}}}
        local parts = nil
        for r, passes in ipairs(rounds) do
            for f, frame in ipairs(FRAMES) do
                for p, pass in ipairs(passes) do
                    local found = inFrame(ctx, side, faecher, w.gespann == true, n * frame[1], n * frame[2], pass[1], pass[2],
                        side .. f .. ":" .. r .. p)
                    if found ~= nil and not sameFiles(entries, found) then
                        parts = found
                        break
                    end
                end
                if parts ~= nil then
                    break
                end
            end
            if parts ~= nil then
                break
            end
        end
        if parts ~= nil then
            local cond = condition(farmId, ctx.nr, side, w.zustand)
            local list, names, new = {}, {}, 0
            for i, p in ipairs(parts) do
                list[i], names[i] = p.item.xmlFilename, AK.getVehicleName(p.item)
                new = new + p.price
                files[list[i]] = true
            end
            if parts[1].item.brandIndex ~= nil then
                brands[parts[1].item.brandIndex] = true
            end
            table.insert(entries, {seite = side, files = list, name = table.concat(names, " + "), neu = math.floor(new),
                wert = valueOf(parts, cond), age = cond.age, hours = cond.hours, damage = cond.damage, wear = cond.wear})
        end
    end
    return entries
end

---------------------------------------------------------------------------------------------------
-- Lieferung
---------------------------------------------------------------------------------------------------

---Alle Verbraucher (Diesel, Strom, Gas, AdBlue) ganz voll
local function fillTank(farmId, v)
    local spec = v.spec_motorized
    if spec == nil or v.addFillUnitFillLevel == nil then
        return
    end
    for _, c in pairs(spec.consumers or {}) do
        if c.fillUnitIndex ~= nil and c.fillType ~= nil then
            local capacity = v.getFillUnitCapacity ~= nil and v:getFillUnitCapacity(c.fillUnitIndex) or nil
            if capacity ~= nil and capacity > 0 and capacity < math.huge then
                v:addFillUnitFillLevel(farmId, c.fillUnitIndex, capacity, c.fillType,
                    ToolType ~= nil and ToolType.UNDEFINED or nil, nil)
            end
        end
    end
end

---Uebergabe herrichten: gewaschen und vollgetankt. Schaden und Lack bleiben, wie sie zum Zustand gehoeren.
local function handOver(farmId, v)
    pcall(function()
        if v.setDirtAmount ~= nil then
            v:setDirtAmount(0)
        elseif v.cleanVehicle ~= nil then
            v:cleanVehicle(1)
        end
    end)
    local ok, err = pcall(fillTank, farmId, v)
    if not ok then
        AK.log("Tanken vor der Uebergabe an Hof %d: %s", farmId, tostring(err))
    end
end

---Von einer Lieferung, die beim Speichern erst halb da war, stehen nach dem Neustart Teile herum: sie gehen wieder
local function removeStale(farmId)
    local p = G.pending[farmId]
    if p == nil or p.loading then
        return
    end
    local stale = {}
    for _, uid in ipairs(p.parts or {}) do
        stale[uid] = true
    end
    for _, v in ipairs({unpack(g_currentMission.vehicleSystem.vehicles)}) do
        local uid = F.uniqueIdOf(v)
        if uid ~= nil and stale[uid] then
            AK.log("Halbe Lieferung von vor dem Neustart entfernt: %s", tostring(v.configFileName))
            pcall(v.delete, v)
        end
    end
    G.pending[farmId] = nil
end

---Deckel nach Neupreis auf die Fahrzeuge verteilen, die Summe stimmt auf den Euro
local function splitCap(vehicles, cap)
    local weights, sum = {}, 0
    for i, v in ipairs(vehicles) do
        local item = g_storeManager:getItemByXMLFilename(v.configFileName)
        local price = item ~= nil and item.price or 0
        if item ~= nil and StoreItemUtil.getDefaultPrice ~= nil then
            local ok, p = pcall(StoreItemUtil.getDefaultPrice, item)
            price = ok and p or price
        end
        weights[i] = math.max(0, price or 0)
        sum = sum + weights[i]
    end
    local shares, used = {}, 0
    for i in ipairs(vehicles) do
        shares[i] = math.floor(cap * (sum > 0 and weights[i] / sum or 1 / #vehicles))
        used = used + shares[i]
    end
    if #shares > 0 then
        shares[1] = shares[1] + math.floor(cap) - used
    end
    return shares
end

local function finishDelivery(farmId, m, o, vehicles)
    local cond = {used = (m.age or 0) > 0, age = m.age or 0, hours = m.hours or 0, damage = m.damage or 0, wear = m.wear or 0}
    local uids = {}
    for _, v in ipairs(vehicles) do
        F.applyCondition(v, cond)
        handOver(farmId, v)
        local uid = F.uniqueIdOf(v)
        if uid ~= nil then
            table.insert(uids, uid)
        end
    end
    m.uids = uids
    local cap = tonumber(o.deckel)
    local shares = cap ~= nil and splitCap(vehicles, cap) or nil
    for i, v in ipairs(vehicles) do
        local uid = F.uniqueIdOf(v)
        if uid == nil then
            AK.log("Maschine an Hof %d ohne Kennung: keine Verkaufsgrenze", farmId)
        else
            if shares ~= nil then
                F.addMark(farmId, uid, shares[i], o.monate or 24)
            end
            AK.callBank("geschenk", farmId, uid)
        end
    end
    AK.log("Maschine geliefert: %s an Hof %d", tostring(m.name), farmId)
end

---Server: Lieferung zum Haendler starten. fertig(ok, uids) kommt genau einmal, vielleicht schon waehrend dieses Aufrufs
---(den eigenen Zustand also vorher setzen); bei einem false von hier kommt es nie. o = {deckel = EUR, monate = 24}
function G.deliver(farmId, m, o, fertig)
    if g_server == nil or m == nil or type(m.files) ~= "table" or #m.files == 0
        or g_farmManager:getFarmById(farmId) == nil then
        return false, "missing"
    end
    local running = G.pending[farmId]
    if running ~= nil and running.loading then
        return false, "busy"
    end
    removeStale(farmId)
    o = o or {}
    local p = {loading = true, parts = {}}
    G.pending[farmId] = p
    local told = false
    local function tell(ok)
        told = true
        if fertig ~= nil then
            local called, err = pcall(fertig, ok, ok and m.uids or nil)
            if not called then
                AK.log("Fehler nach der Lieferung an Hof %d: %s", farmId, tostring(err))
            end
        end
    end
    local function done(success, vehicles)
        if G.pending[farmId] ~= p then      -- Hof waehrend des Ladens geloescht
            for _, v in ipairs(vehicles or {}) do
                pcall(v.delete, v)
            end
            tell(false)
            return
        end
        G.pending[farmId] = nil
        if success then
            local called, err = pcall(finishDelivery, farmId, m, o, vehicles)
            if not called then
                AK.log("Fehler beim Herrichten der Maschine fuer Hof %d: %s", farmId, tostring(err))
            end
        end
        tell(success == true)
    end
    local called, ok, why = pcall(AK.loadVehicleSet, farmId, m.files, done, function(vehicles)
        for _, v in ipairs(vehicles) do
            table.insert(p.parts, F.uniqueIdOf(v))
        end
    end)
    if told then
        return true
    end
    if not called or not ok then
        if G.pending[farmId] == p then
            G.pending[farmId] = nil
        end
        if not called then
            AK.log("Fehler beim Holen der Maschine fuer Hof %d: %s", farmId, tostring(ok))
            return false, "missing"
        end
        return false, why
    end
    return true
end

---------------------------------------------------------------------------------------------------
-- Spielstand: nur eine halbe Lieferung (die Marken stehen beim Fund)
---------------------------------------------------------------------------------------------------

function G.clear(farmId)
    if farmId == nil then
        G.pending = {}
    else
        G.pending[farmId] = nil
    end
end

function G.save(xml, key)
    local ids = {}
    for farmId, p in pairs(G.pending) do
        if #(p.parts or {}) > 0 then
            table.insert(ids, farmId)
        end
    end
    table.sort(ids)
    for n, farmId in ipairs(ids) do
        local k = string.format("%s.farm(%d)", key, n - 1)
        setXMLInt(xml, k .. "#id", farmId)
        setXMLString(xml, k .. "#parts", table.concat(G.pending[farmId].parts, "|"))
    end
end

function G.load(xml, key)
    G.clear()
    local i = 0
    while hasXMLProperty(xml, string.format("%s.farm(%d)", key, i)) do
        local k = string.format("%s.farm(%d)", key, i)
        local farmId = getXMLInt(xml, k .. "#id")
        local parts = {}
        for uid in string.gmatch(getXMLString(xml, k .. "#parts") or "", "[^|]+") do
            table.insert(parts, uid)
        end
        if farmId ~= nil and #parts > 0 then
            G.pending[farmId] = {loading = false, parts = parts}
        end
        i = i + 1
    end
end

if AK.registerSaveNode ~= nil then
    AK.registerSaveNode("ziel", {save = G.save, load = G.load, clear = G.clear})
end

---------------------------------------------------------------------------------------------------
-- Oeffnungen fuer andere Mods
---------------------------------------------------------------------------------------------------

---Karten einer fremden Mod unter "Besonderes"; derselbe Name ersetzt den Anbieter
function G.registerSpecial(name, provider)
    if type(name) ~= "string" or name == "" or string.find(name, ":", 1, true) ~= nil
        or type(provider) ~= "table" or type(provider.entries) ~= "function" then
        AK.log("Anbieter fuer Besonderes abgelehnt: %s", tostring(name))
        return false
    end
    AK.special.register(name, provider)
    if g_server ~= nil and AK.markDirty ~= nil then
        AK.markDirty()
    end
    return true
end

function G.publish()
    local mission = g_currentMission
    if mission == nil then
        return
    end
    mission.hofMaschine = mission.hofMaschine or {}
    mission.hofMaschine.api = 1
    mission.hofMaschine.kandidaten = G.candidates
    mission.hofMaschine.liefern = G.deliver
    mission.hofMaschine.letzterGrosserFund = F.monthsSinceLegend
    mission.hofBesonderes = G.registerSpecial
    -- 2: Karten duerfen Kopf- und Standzeilen ("\th\t..", "\ts\t..") schicken, eigene Tasten (tasten) und eine zweite
    -- Zeile in der Liste (unter); Knoepfe, die nur an diesem PC etwas tun, stehen in hofBesonderesLokal[anbieter][id]
    mission.hofBesonderesKann = 2
end

AK.registerModule("Ziel", {
    onLoaded = G.publish,
    onSecond = function()
        if g_server == nil then
            return
        end
        local ids = {}
        for farmId in pairs(G.pending) do
            table.insert(ids, farmId)
        end
        for _, farmId in ipairs(ids) do
            removeStale(farmId)
        end
    end,
    onFarmDeleted = function(farmId)
        G.clear(farmId)
    end
})

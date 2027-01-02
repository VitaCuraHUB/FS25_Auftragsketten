---------------------------------------------------------------------------------------------------
-- Vehicle as reward (0.3)
-- 1. the euro value of a contract is set (game reward x random factor)
-- 2. a roll decides money (80 %) or a vehicle (20 %)
-- 3. the vehicle comes from the shop of the server (= the active mod package), fits the kind of
--    work, is useful and costs 100-130 % of the pay
-- single contracts: the reward; book contracts: the pay of all steps and the bonus. At the end the farm chooses
-- money or this vehicle (ABReward.lua).
-- The server spawns it at the shop spawn place when the farm chose it; is the place full,
-- it tries again, after vehicleFallbackHours the money is paid instead.
---------------------------------------------------------------------------------------------------

local AK = Auftragsketten

AK.vehicleRewards = {}  -- mission key -> {xml, name, price} (single contracts)
AK.pendingVehicles = {} -- server: rewards waiting for the shop spawn place

-- shop categories per contract type (category names as in the store, upper case)
AK.VEHICLE_CATEGORIES = {
    harvestMission = "HARVESTERS CUTTERS CORNHEADERS AUGERWAGONS TRAILERS TRACTORSL",
    plowMission = "PLOWS SUBSOILERS TRACTORSM TRACTORSL",
    cultivateMission = "CULTIVATORS DISCHARROWS POWERHARROWS ROLLERS TRACTORSM TRACTORSL",
    sowMission = "SEEDERS PLANTERS ROLLERS TRACTORSS TRACTORSM",
    fertilizeMission = "FERTILIZERSPREADERS SLURRYTANKS MANURESPREADERS TRACTORSS TRACTORSM",
    herbicideMission = "SPRAYERS TRACTORSS TRACTORSM",
    weedMission = "WEEDERS TRACTORSS",
    hoeMission = "WEEDERS TRACTORSS",
    stonePickMission = "STONEPICKERS TRACTORSS TRACTORSM",
    mowMission = "MOWERS TRACTORSS TRACTORSM",
    tedderMission = "TEDDERS WINDROWERS TRACTORSS",
    baleMission = "BALERSROUND BALERSSQUARE BALELOADERS TRACTORSM",
    baleWrapMission = "BALEWRAPPERS TRACTORSS"
}

---brand + name of a store item, e.g. "Fendt 724 Vario"
function AK.getVehicleName(item)
    local name = item.name or "?"
    if g_brandManager ~= nil and item.brandIndex ~= nil then
        local brand = g_brandManager:getBrandByIndex(item.brandIndex)
        if brand ~= nil and brand.title ~= nil and brand.title ~= "" and string.find(name, brand.title, 1, true) ~= 1 then
            name = brand.title .. " " .. name
        end
    end
    return name
end

---all buyable vehicles of the shop with price and categories (built once)
function AK.getVehiclePool()
    if AK.vehiclePool ~= nil then
        return AK.vehiclePool
    end
    local pool = {}
    if g_storeManager ~= nil then
        for _, item in ipairs(g_storeManager:getItems() or {}) do
            local isVehicle = StoreItemUtil ~= nil and StoreItemUtil.getIsVehicle ~= nil and StoreItemUtil.getIsVehicle(item)
            if isVehicle and item.showInStore ~= false and item.xmlFilename ~= nil then
                local price = item.price or 0
                if StoreItemUtil.getDefaultPrice ~= nil then
                    local ok, p = pcall(StoreItemUtil.getDefaultPrice, item)
                    if ok and p ~= nil then
                        price = p
                    end
                end
                local cats = {}
                for _, c in ipairs(item.categoryNames or {}) do
                    cats[string.upper(c)] = true
                end
                if price > 0 then
                    table.insert(pool, {item = item, price = price, cats = cats})
                end
            end
        end
    end
    AK.vehiclePool = pool
    AK.log("Fahrzeug-Belohnung: %d Fahrzeuge im Shop", #pool)
    return pool
end

-- Geraete nur fuer Weinberg und Hain; ein Geraet mit einer dieser Kategorien gibt es sonst nie
AK.VINE_CATEGORIES = {GRAPETOOLS = true, GRAPEHARVESTERS = true, GRAPETRAILERS = true, OLIVEHARVESTERS = true}

---cats: Liste der Kategorien (item.categoryNames) oder Menge {KATEGORIE = true}
function AK.isVineItem(cats)
    for k, v in pairs(cats or {}) do
        local name = type(k) == "number" and v or (v and k or nil)
        if name ~= nil and AK.VINE_CATEGORIES[string.upper(tostring(name))] then
            return true
        end
    end
    return false
end

---hat der Hof einen Weinberg oder einen Olivenhain?
function AK.hasVineyard(farmId)
    if farmId == nil or farmId <= 0 then
        return false
    end
    local ok, found = pcall(function()
        for _, p in pairs(g_currentMission.placeableSystem.placeables) do
            if p.spec_vine ~= nil and p:getOwnerFarmId() == farmId then
                return true
            end
        end
        return false
    end)
    return ok and found == true
end

---Hof, fuer den ein Angebot geprueft wird: der genannte, sonst der einzige Spielerhof, sonst nil
function AK.farmForOffer(farmId)
    if farmId ~= nil and farmId > 0 then
        return farmId
    end
    local farms = AK.hm ~= nil and AK.hm.farms() or {}
    return #farms == 1 and farms[1] or nil
end

---Preisrahmen einer Maschine: Neupreis mindestens lohnMax (Lohn mit dem besten Ruf-Bonus), hoechstens 130 % von lohn
function AK.getVehicleRange(lohn, lohnMax)
    local hiShare = AK.cfg("vehicleMaxPriceShare")
    local loShare = math.min(AK.cfg("vehicleMinPriceShare"), hiShare)
    return (lohnMax or lohn) * loShare, lohn * hiShare
end

---a random useful vehicle that fits one of the contract types and costs lo..hi; farmId = nil: the farm is not known yet
function AK.pickVehicle(types, lo, hi, farmId)
    local wanted = {}
    for _, t in ipairs(types) do
        for _, c in ipairs(AK.splitWords(AK.VEHICLE_CATEGORIES[t])) do
            wanted[c] = true
        end
    end
    local list = {}
    for _, v in ipairs(AK.getVehiclePool()) do
        local price = math.floor(v.price)       -- so steht er im Angebot
        if price <= hi + 1e-6 and price >= lo - 1e-6 then
            for c, _ in pairs(v.cats) do
                if wanted[c] then
                    table.insert(list, v)
                    break
                end
            end
        end
    end
    -- die Fahrzeugdateien werden erst fuer die gezogenen gelesen
    while #list > 0 do
        local v = table.remove(list, math.random(1, #list))
        if AK.isUseful == nil and not AK.isVineItem(v.cats) or AK.isUseful ~= nil and AK.isUseful(farmId, v.item) then
            return {xml = v.item.xmlFilename, name = AK.getVehicleName(v.item), price = math.floor(v.price)}
        end
    end
    return nil
end

---vehicle offers at the moment (single contracts not yet accepted + offers of the book)
function AK.countVehicleOffers()
    local n = 0
    for _, m in ipairs(g_missionManager.missions) do
        if m.status == MissionStatus.CREATED and AK.vehicleRewards[AK.getMissionKey(m) or ""] ~= nil then
            n = n + 1
        end
    end
    for _, c in pairs(AK.book.contracts) do
        if c.state == "offer" and c.vehicle ~= nil then
            n = n + 1
        end
    end
    return n
end

-- counter per kind of work: contracts that could pay a vehicle / vehicle offers / vehicles delivered
AK.vehicleStats = {}

function AK.getVehicleStat(kind)
    local s = AK.vehicleStats[kind]
    if s == nil then
        s = {offers = 0, vehicles = 0, given = 0}
        AK.vehicleStats[kind] = s
    end
    return s
end

---chance for one contract: every contract is drawn on its own (no forced change), but kinds the
---game offers often get a smaller chance and rare kinds a bigger one, so that on average the
---vehicles spread evenly over all kinds of work; the total stays at vehicleShare
function AK.getVehicleChance(kind)
    local share = AK.cfg("vehicleShare")
    if kind == nil or kind == "chain" or AK.cfg("vehicleEven") == false then
        return share
    end
    local total, kinds = 0, 0
    for k, s in pairs(AK.vehicleStats) do
        if k ~= "chain" and s.offers > 0 then
            total = total + s.offers
            kinds = kinds + 1
        end
    end
    local own = AK.getVehicleStat(kind).offers
    if kinds == 0 or own == 0 then
        return share
    end
    return math.min(1, share * (total / kinds) / own)
end

function AK.rollVehicle(value, kind)
    if not AK.cfg("vehicleReward") or value < AK.cfg("vehicleMinValue") then
        return false
    end
    if kind ~= nil then
        AK.getVehicleStat(kind).offers = AK.getVehicleStat(kind).offers + 1
    end
    if AK.countVehicleOffers() >= AK.cfg("vehicleMaxOffers") then
        return false
    end
    return math.random() < AK.getVehicleChance(kind)
end

---"Maehen 2/14 (1), ..." : vehicle offers / contracts that could pay one (delivered)
function AK.getVehicleCounter()
    local kinds = {}
    for k, _ in pairs(AK.vehicleStats) do
        table.insert(kinds, k)
    end
    table.sort(kinds)
    local parts = {}
    for _, k in ipairs(kinds) do
        local s = AK.vehicleStats[k]
        local name = (k == "chain") and "Vertrag" or AK.getStepTypeTitle(k)
        table.insert(parts, string.format("%s %d/%d (%d)", name, s.vehicles, s.offers, s.given))
    end
    return table.concat(parts, ", ")
end

---server: new single field contract (not a chain step)
function AK.assignVehicle(mission)
    local key = AK.getMissionKey(mission)
    local t = AK.getTypeName(mission)
    if key == nil or t == nil or AK.VEHICLE_CATEGORIES[t] == nil then
        return
    end
    AK.vehicleRewards[key] = nil
    local value = AK.getMissionReward(mission)
    if not AK.rollVehicle(value, t) then
        return
    end
    local lo, hi = AK.getVehicleRange(value)
    local v = AK.pickVehicle({t}, lo, hi, AK.farmForOffer(mission.farmId))
    if v ~= nil then
        v.kind = t
        AK.vehicleRewards[key] = v
        AK.getVehicleStat(t).vehicles = AK.getVehicleStat(t).vehicles + 1
        AK.log("Fahrzeug-Belohnung: %s, Lohn %d EUR oder %s (Wert %d EUR)", key, math.floor(value), v.name, v.price)
        AK.log("Fahrzeug-Zaehler (Angebote/moegliche Auftraege, geliefert): %s", AK.getVehicleCounter())
    end
end

---Lohn und Bonus eines Angebots: ohne Ruf und mit dem hoechsten Ruf-Bonus, den ein Hof bekommen kann
function AK.getVehiclePay(c)
    local sums = AK.calcSums(c, FarmManager.SPECTATOR_FARM_ID)
    local rep = 0
    for level = 2, 4 do
        rep = math.max(rep, AK.cfg("repBonus" .. level) or 0)
    end
    local base = (sums.fixed or 0) + (sums.final or 0)
    local extra = AK.calcBonus(base, (c.bonusPercent or 0) + rep) - AK.calcBonus(base, c.bonusPercent or 0)
    return sums.total, sums.total + math.max(0, extra)
end

---server: new offer of the book for one farm; at the end the farm chooses the pay of the mandatory steps and the bonus or the vehicle
function AK.assignChainVehicle(c)
    local value, most = AK.getVehiclePay(c)
    if not AK.rollVehicle(value, "chain") then
        return
    end
    local types = {}
    for _, st in ipairs(c.steps) do
        table.addElement(types, st.type)
    end
    local lo, hi = AK.getVehicleRange(value, most)
    local v = AK.pickVehicle(types, lo, hi, AK.farmForOffer(c.forFarmId))
    if v ~= nil then
        v.kind = "chain"
        c.vehicle = v
        AK.getVehicleStat("chain").vehicles = AK.getVehicleStat("chain").vehicles + 1
        AK.log("Fahrzeug-Belohnung: Vertrag bekommt %s zur Wahl, Lohn %d EUR (Wert %d EUR)", v.name, value, v.price)
        AK.log("Fahrzeug-Zaehler (Angebote/moegliche Auftraege, geliefert): %s", AK.getVehicleCounter())
    end
end

---vehicle reward of a contract; second value: it belongs to the book contract
function AK.getVehicleReward(mission)
    local c = AK.getEntry(mission)
    if c ~= nil then
        return c.vehicle, true
    end
    return AK.vehicleRewards[AK.getMissionKey(mission) or ""], false
end

---does the vehicle replace the money of this mission? For a book contract the pay of the mandatory steps is held back (heldMoney)
function AK.isPaidAsVehicle(mission)
    local c, index = AK.getEntry(mission)
    if c ~= nil then
        return AK.isHeld(c, c.steps[index])
    end
    return AK.getVehicleReward(mission) ~= nil
end

---server: forget rewards of contracts that no longer exist
function AK.cleanVehicleRewards()
    local exists = {}
    for _, m in ipairs(g_missionManager.missions) do
        local key = AK.getMissionKey(m)
        if key ~= nil and m.status ~= MissionStatus.DISMISSED then
            exists[key] = true
        end
    end
    for key, _ in pairs(AK.vehicleRewards) do
        if not exists[key] then
            AK.vehicleRewards[key] = nil
        end
    end
end

---------------------------------------------------------------------------------------------------
-- Delivery (server)
---------------------------------------------------------------------------------------------------

function AK.giveVehicle(farmId, v, money)
    if farmId == nil or farmId <= 0 then
        return
    end
    table.insert(AK.pendingVehicles, {farmId = farmId, xml = v.xml, name = v.name, price = v.price, kind = v.kind,
        money = math.floor(money or 0), since = AK.getGameHours(), noteAt = 0})
    AK.log("Fahrzeug-Belohnung faellig: %s fuer Hof %d (Ersatz %d EUR)", v.name, farmId, math.floor(money or 0))
    -- the module below spawns it, not the player's collect event (inside it, other mods broke the
    -- vehicle on the clients: no map symbol, not clickable until a restart)
    AK.markDirty()
end

local function payInstead(p, reason)
    AK.pay(p.farmId, p.money)
    AK.notify(p.farmId, "ak_notify_vehicleMoney", p.name, "$" .. p.money)
    AK.log("Fahrzeug-Belohnung %s fuer Hof %d: %s - %d EUR ausgezahlt", p.name, p.farmId, reason, p.money)
end

local function deleteVehicles(vehicles)
    for _, v in ipairs(vehicles or {}) do
        pcall(v.delete, v)
    end
end

function AK.onVehicleLoaded(_, vehicles, state, p)
    p.loading = false
    if not table.hasElement(AK.pendingVehicles, p) then
        deleteVehicles(vehicles)    -- the farm was deleted while the vehicle was loading
        return
    end
    table.removeElement(AK.pendingVehicles, p)
    if state == VehicleLoadingState.OK then
        -- owner once more after loading: sends the farm to all clients, the map symbol gets the right farm
        for _, v in ipairs(vehicles or {}) do
            if v.setOwnerFarmId ~= nil then
                pcall(v.setOwnerFarmId, v, p.farmId)
            end
        end
        AK.notify(p.farmId, "ak_notify_vehicleReady", p.name)
        if p.kind ~= nil and p.kind ~= "" then
            AK.getVehicleStat(p.kind).given = AK.getVehicleStat(p.kind).given + 1
        end
        AK.log("Fahrzeug-Belohnung geliefert: %s an Hof %d", p.name, p.farmId)
        AK.log("Fahrzeug-Zaehler (Angebote/moegliche Auftraege, geliefert): %s", AK.getVehicleCounter())
        AK.tellBankVehiclePay(p.farmId, p.money)
    else
        deleteVehicles(vehicles)
        payInstead(p, "Laden fehlgeschlagen")
    end
    AK.markDirty()
end

---The bank of Hofwirtschaft, nil if that mod is not loaded. Errors are only logged.
function AK.callBank(fnName, ...)
    local args = {...}
    local ok, err = pcall(function()
        local env = _G["FS25_Hofwirtschaft"]
        if type(env) ~= "table" and getfenv ~= nil then
            env = getfenv(0)["FS25_Hofwirtschaft"]
        end
        local bank = type(env) == "table" and env.HWBank or nil
        if type(bank) == "table" and type(bank[fnName]) == "function" then
            bank[fnName](unpack(args))
        end
    end)
    if not ok then
        AK.log("Bank (Hofwirtschaft) nicht erreichbar: %s", tostring(err))
    end
end

---Hofwirtschaft (if installed): the pay came as a vehicle. The bank counts its money value like income from a mission.
---Nothing is booked here; in the money fallback (payInstead) the money itself is what the bank sees.
function AK.tellBankVehiclePay(farmId, money)
    if (money or 0) > 0 then
        AK.callBank("sachEinnahme", farmId, money)
    end
end

---FS25_ServerRules roles: a vehicle the farm may not buy is not given either (money instead).
---Read only through that mod's own functions; not readable or not loaded = allowed.
function AK.rulesAllowVehicle(farmId, item)
    local ok, allowed = pcall(function()
        local env = _G["FS25_ServerRules"]
        if type(env) ~= "table" and getfenv ~= nil then
            env = getfenv(0)["FS25_ServerRules"]
        end
        local roles = type(env) == "table" and env.ServerRulesRoles or rawget(_G, "ServerRulesRoles")
        if type(roles) ~= "table" or type(roles.getRoleOfFarm) ~= "function" or type(roles.canBuy) ~= "function" then
            if not AK.rulesWarned and g_modIsLoaded ~= nil and g_modIsLoaded["FS25_ServerRules"] then
                AK.rulesWarned = true
                AK.log("Warnung: ServerRules ist geladen, aber die Kaufregeln sind nicht lesbar - Fahrzeug wird ohne Pruefung geliefert")
            end
            return true
        end
        local role = roles.getRoleOfFarm(farmId)
        if role == nil or roles.canBuy(role, item) then
            return true
        end
        return type(roles.getMode) == "function" and roles.getMode() ~= "block"
    end)
    if not ok then
        AK.log("Kaufregel nicht pruefbar: %s", tostring(allowed))
        return true
    end
    return allowed == true
end

---server: several shop vehicles for one farm, all or nothing (gifts, ABFund.lua). Every place is checked first; if one
---vehicle fails to load, the loaded ones are removed again. done(true, vehicles) or done(false) comes after the loading,
---part(vehicles) after each vehicle that arrived.
---Returns false, "missing" | "role" | "blocked" if nothing was started.
function AK.loadVehicleSet(farmId, files, done, part)
    local used = {}
    for k, v in pairs(g_currentMission.usedStorePlaces or {}) do
        used[k] = v
    end
    local datas = {}
    for i, file in ipairs(files) do
        local item = g_storeManager ~= nil and g_storeManager:getItemByXMLFilename(file) or nil
        if item == nil then
            return false, "missing"
        elseif not AK.rulesAllowVehicle(farmId, item) then
            return false, "role"
        end
        local data = VehicleLoadingData.new()
        data:setStoreItem(item)
        if not data.isValid then
            return false, "missing"
        elseif not data:setLoadingPlace(g_currentMission.storeSpawnPlaces, used) then
            return false, "blocked"
        end
        data:setPropertyState(VehiclePropertyState.OWNED)
        data:setOwnerFarmId(farmId)
        datas[i] = data
    end
    for k, v in pairs(used) do
        if g_currentMission.usedStorePlaces ~= nil then
            g_currentMission.usedStorePlaces[k] = v
        end
    end
    local open, failed, loaded = #datas, false, {}
    local function onLoaded(_, vehicles, state)
        open = open - 1
        failed = failed or state ~= VehicleLoadingState.OK or #(vehicles or {}) == 0
        for _, v in ipairs(vehicles or {}) do
            table.insert(loaded, v)
        end
        if part ~= nil and state == VehicleLoadingState.OK then
            part(vehicles or {})
        end
        if open > 0 then
            return
        elseif failed then
            deleteVehicles(loaded)
            done(false)
            return
        end
        for _, v in ipairs(loaded) do
            if v.setOwnerFarmId ~= nil then
                pcall(v.setOwnerFarmId, v, farmId)
            end
        end
        done(true, loaded)
    end
    for _, data in ipairs(datas) do
        local ok, err = pcall(data.load, data, onLoaded, AK)
        if not ok then
            AK.log("Fahrzeug laesst sich nicht laden: %s", tostring(err))
            onLoaded(AK, {}, VehicleLoadingState.ERROR)
        end
    end
    return true
end

function AK.processVehicles()
    if g_currentMission == nil or #AK.pendingVehicles == 0 then
        return
    end
    for _, p in ipairs({unpack(AK.pendingVehicles)}) do
        if not p.loading then
            local item = g_storeManager ~= nil and g_storeManager:getItemByXMLFilename(p.xml) or nil
            if item == nil then
                table.removeElement(AK.pendingVehicles, p)
                payInstead(p, "nicht im Shop")
            elseif not AK.rulesAllowVehicle(p.farmId, item) then
                table.removeElement(AK.pendingVehicles, p)
                payInstead(p, "fuer die Rolle des Hofs gesperrt")
            elseif AK.getGameHours() >= p.since + AK.cfg("vehicleFallbackHours") then
                table.removeElement(AK.pendingVehicles, p)
                payInstead(p, "Ausgabeplatz zu lange belegt")
            else
                local data = VehicleLoadingData.new()
                data:setStoreItem(item)
                local placed = data.isValid and data:setLoadingPlace(g_currentMission.storeSpawnPlaces, g_currentMission.usedStorePlaces)
                if not data.isValid then
                    table.removeElement(AK.pendingVehicles, p)
                    payInstead(p, "Fahrzeug ungueltig")
                elseif not placed then
                    if (g_time or 0) >= p.noteAt then
                        p.noteAt = (g_time or 0) + 300000
                        AK.notify(p.farmId, "ak_notify_vehicleBlocked", p.name)
                        AK.log("Fahrzeug-Belohnung %s: Ausgabeplatz belegt, neuer Versuch", p.name)
                    end
                else
                    data:setPropertyState(VehiclePropertyState.OWNED)
                    data:setOwnerFarmId(p.farmId)
                    p.loading = true
                    data:load(AK.onVehicleLoaded, AK, p)
                end
            end
        end
    end
end

---------------------------------------------------------------------------------------------------
-- Save / load (server) and stream helpers
---------------------------------------------------------------------------------------------------

local function saveV(xml, k, v)
    setXMLString(xml, k .. "#xml", v.xml or "")
    setXMLString(xml, k .. "#name", v.name or "")
    setXMLInt(xml, k .. "#price", v.price or 0)
    setXMLString(xml, k .. "#kind", v.kind or "")
end

local function loadV(xml, k)
    local file = getXMLString(xml, k .. "#xml")
    if file == nil or file == "" then
        return nil
    end
    local kind = getXMLString(xml, k .. "#kind")
    if kind == "" then
        kind = nil
    end
    return {xml = file, name = getXMLString(xml, k .. "#name") or "?", price = getXMLInt(xml, k .. "#price") or 0, kind = kind}
end

AK.loadVehicleData = loadV

function AK.saveVehicles(xml)
    local i = 0
    for key, v in pairs(AK.vehicleRewards) do
        local k = string.format("auftragsketten.vehicleReward(%d)", i)
        setXMLString(xml, k .. "#key", key)
        saveV(xml, k, v)
        i = i + 1
    end
    local si = 0
    for kind, s in pairs(AK.vehicleStats) do
        local k = string.format("auftragsketten.vehicleStat(%d)", si)
        setXMLString(xml, k .. "#kind", kind)
        setXMLInt(xml, k .. "#offers", s.offers)
        setXMLInt(xml, k .. "#vehicles", s.vehicles)
        setXMLInt(xml, k .. "#given", s.given)
        si = si + 1
    end
    for j, p in ipairs(AK.pendingVehicles) do
        local k = string.format("auftragsketten.pendingVehicle(%d)", j - 1)
        saveV(xml, k, p)
        setXMLInt(xml, k .. "#farmId", p.farmId)
        setXMLInt(xml, k .. "#money", p.money)
        setXMLFloat(xml, k .. "#since", p.since)
    end
end

function AK.loadVehicles(xml)
    AK.vehicleRewards = {}
    AK.pendingVehicles = {}
    AK.vehicleStats = {}
    local i = 0
    while true do
        local k = string.format("auftragsketten.vehicleStat(%d)", i)
        if not hasXMLProperty(xml, k) then
            break
        end
        local kind = getXMLString(xml, k .. "#kind")
        if kind ~= nil and kind ~= "" then
            AK.vehicleStats[kind] = {offers = getXMLInt(xml, k .. "#offers") or 0,
                vehicles = getXMLInt(xml, k .. "#vehicles") or 0, given = getXMLInt(xml, k .. "#given") or 0}
        end
        i = i + 1
    end
    i = 0
    while true do
        local k = string.format("auftragsketten.vehicleReward(%d)", i)
        if not hasXMLProperty(xml, k) then
            break
        end
        local key = getXMLString(xml, k .. "#key")
        local v = loadV(xml, k)
        if key ~= nil and v ~= nil then
            AK.vehicleRewards[key] = v
        end
        i = i + 1
    end
    i = 0
    while true do
        local k = string.format("auftragsketten.pendingVehicle(%d)", i)
        if not hasXMLProperty(xml, k) then
            break
        end
        local p = loadV(xml, k)
        if p ~= nil then
            p.farmId = getXMLInt(xml, k .. "#farmId") or 0
            p.money = getXMLInt(xml, k .. "#money") or 0
            p.since = getXMLFloat(xml, k .. "#since") or AK.getGameHours()
            p.noteAt = 0
            table.insert(AK.pendingVehicles, p)
        end
        i = i + 1
    end
end

-- network: clients only need name and value
function AK.writeVehicleStream(streamId, v)
    streamWriteBool(streamId, v ~= nil)
    if v ~= nil then
        streamWriteString(streamId, v.name or "")
        streamWriteInt32(streamId, math.floor(v.price or 0))
    end
end

function AK.readVehicleStream(streamId)
    if not streamReadBool(streamId) then
        return nil
    end
    local v = {}
    v.name = streamReadString(streamId)
    v.price = streamReadInt32(streamId)
    return v
end

AK.registerModule("Fahrzeuge", {
    onSecond = function()
        if g_server ~= nil then
            AK.processVehicles()
        end
    end,
    onHour = function()
        AK.cleanFactors()
        AK.cleanVehicleRewards()
    end,
    -- the next new farm gets the same number
    onFarmDeleted = function(farmId)
        for i = #AK.pendingVehicles, 1, -1 do
            if AK.pendingVehicles[i].farmId == farmId then
                table.remove(AK.pendingVehicles, i)
            end
        end
    end
})

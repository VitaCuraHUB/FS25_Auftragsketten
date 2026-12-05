---------------------------------------------------------------------------------------------------
-- Vehicle as reward (0.3)
-- 1. the euro value of a contract is set (game reward x random factor)
-- 2. a roll decides money (80 %) or a vehicle (20 %)
-- 3. the vehicle comes from the shop of the server (= the active mod package), fits the kind of
--    work and costs 60-100 % of the value
-- single contracts: the vehicle replaces the reward; chains: the vehicle replaces the chain bonus.
-- The server spawns it at the shop spawn place when the reward is collected; is the place full,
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

---a random vehicle that fits one of the contract types and costs minShare..100 % of value
function AK.pickVehicle(types, value)
    local wanted = {}
    for _, t in ipairs(types) do
        for _, c in ipairs(AK.splitWords(AK.VEHICLE_CATEGORIES[t])) do
            wanted[c] = true
        end
    end
    local lo = value * AK.cfg("vehicleMinPriceShare")
    local list = {}
    for _, v in ipairs(AK.getVehiclePool()) do
        if v.price <= value and v.price >= lo then
            for c, _ in pairs(v.cats) do
                if wanted[c] then
                    table.insert(list, v)
                    break
                end
            end
        end
    end
    if #list == 0 then
        return nil
    end
    local v = list[math.random(1, #list)]
    return {xml = v.item.xmlFilename, name = AK.getVehicleName(v.item), price = math.floor(v.price)}
end

---vehicle offers at the moment (single contracts not yet accepted + chain offers)
function AK.countVehicleOffers()
    local n = 0
    for _, m in ipairs(g_missionManager.missions) do
        if m.status == MissionStatus.CREATED and AK.vehicleRewards[AK.getMissionKey(m) or ""] ~= nil then
            n = n + 1
        end
    end
    for _, id in ipairs(AK.chainOrder) do
        local c = AK.chains[id]
        if c ~= nil and c.status == "offer" and c.vehicle ~= nil then
            n = n + 1
        end
    end
    return n
end

function AK.rollVehicle(value)
    if not AK.cfg("vehicleReward") or value < AK.cfg("vehicleMinValue") then
        return false
    end
    if AK.countVehicleOffers() >= AK.cfg("vehicleMaxOffers") then
        return false
    end
    return math.random() < AK.cfg("vehicleShare")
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
    if not AK.rollVehicle(value) then
        return
    end
    local v = AK.pickVehicle({t}, value)
    if v ~= nil then
        AK.vehicleRewards[key] = v
        AK.log("Fahrzeug-Belohnung: %s statt %d EUR (%s, Wert %d EUR)", key, math.floor(value), v.name, v.price)
    end
end

---server: new chain offer; the vehicle replaces the chain bonus
function AK.assignChainVehicle(chain)
    for _, st in ipairs(chain.steps) do
        if st.type ~= nil then
            AK.vehicleRewards[st.type .. ":" .. tostring(st.fieldId)] = nil
        end
    end
    local sum = chain.estSum or AK.estimateChainSum(chain)
    local value = AK.calcBonus(chain, sum)
    if not AK.rollVehicle(value) then
        return
    end
    local types, seen = {}, {}
    for _, st in ipairs(chain.steps) do
        for _, t in ipairs(st.types or {}) do
            if not seen[t] then
                seen[t] = true
                table.insert(types, t)
            end
        end
    end
    local v = AK.pickVehicle(types, value)
    if v ~= nil then
        chain.vehicle = v
        AK.log("Fahrzeug-Belohnung: Kette %d bekommt %s statt Bonus ca. %d EUR (Wert %d EUR)", chain.id, v.name, value, v.price)
    end
end

---vehicle reward of a contract (single contract or the chain it belongs to)
function AK.getVehicleReward(mission)
    local chain = AK.getEntry(mission)
    if chain ~= nil then
        return chain.vehicle, true
    end
    return AK.vehicleRewards[AK.getMissionKey(mission) or ""], false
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
    table.insert(AK.pendingVehicles, {farmId = farmId, xml = v.xml, name = v.name, price = v.price,
        money = math.floor(money or 0), since = AK.getGameHours(), noteAt = 0})
    AK.log("Fahrzeug-Belohnung faellig: %s fuer Hof %d (Ersatz %d EUR)", v.name, farmId, math.floor(money or 0))
    AK.processVehicles()
    AK.markDirty()
end

local function payInstead(p, reason)
    if p.money > 0 then
        g_currentMission:addMoney(p.money, p.farmId, MoneyType.MISSIONS, true, true)
    end
    AK.notify(p.farmId, "ak_notify_vehicleMoney", p.name, tostring(p.money))
    AK.log("Fahrzeug-Belohnung %s fuer Hof %d: %s - %d EUR ausgezahlt", p.name, p.farmId, reason, p.money)
end

function AK.onVehicleLoaded(_, vehicles, state, p)
    p.loading = false
    table.removeElement(AK.pendingVehicles, p)
    if state == VehicleLoadingState.OK then
        AK.notify(p.farmId, "ak_notify_vehicleReady", p.name)
        AK.log("Fahrzeug-Belohnung geliefert: %s an Hof %d", p.name, p.farmId)
    else
        for _, v in ipairs(vehicles or {}) do
            pcall(v.delete, v)
        end
        payInstead(p, "Laden fehlgeschlagen")
    end
    AK.markDirty()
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
end

local function loadV(xml, k)
    local file = getXMLString(xml, k .. "#xml")
    if file == nil or file == "" then
        return nil
    end
    return {xml = file, name = getXMLString(xml, k .. "#name") or "?", price = getXMLInt(xml, k .. "#price") or 0}
end

AK.saveVehicleData = saveV
AK.loadVehicleData = loadV

function AK.saveVehicles(xml)
    local i = 0
    for key, v in pairs(AK.vehicleRewards) do
        local k = string.format("auftragsketten.vehicleReward(%d)", i)
        setXMLString(xml, k .. "#key", key)
        saveV(xml, k, v)
        i = i + 1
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
    local i = 0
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

-- FS25_Auftragsketten - Grundlage: Einstellungen, Lohnsaetze, Zufallslohn, Helfer fuer die Auftraege des Spiels
--
-- Vertraege (das Auftragsbuch, AB*.lua) sind eine Schicht ueber den Auftraegen des Spiels: Jeder Schritt ist ein normaler Auftrag
-- mit dessen Fortschritt, Speichern und Netz. Nur der Server entscheidet, die Mitspieler zeigen an.

Auftragsketten = {}
local AK = Auftragsketten

AK.MOD_NAME = g_currentModName
AK.MOD_DIR = g_currentModDirectory
AK.VERSION = "0.18.0"
AK.SETTINGS_FILENAME = "auftragsketten.xml"
AK.SAVE_FILENAME = "auftragsketten.xml"     -- Spielstand bis 0.4.2, das Buch steht in auftragsbuch.xml (ABSave.lua)

-- the game offers these only on a standing crop, although it cuts the crop and puts the grass, straw or
-- bales on the field itself: as a follow-up step on a field that was just cut they must be allowed too
AK.ON_CUT_FIELD = {tedderMission = true, baleMission = true, baleWrapMission = true}

-- defaults; the server writes them to modSettings/FS25_Auftragsketten/auftragsketten.xml once
AK.DEFAULTS = {
    enabled = true,
    -- contracts on one field only on fields of at least this size
    chainMinFieldHa = 2,
    -- big contracts (several fields, same work) also on small fields
    multiMinFieldHa = 0.5,
    -- tiers by the expected sum of the normal step rewards (without bonus), in euro
    chainMinSum = 4500,             -- below: no contract
    tierMediumSum = 11000,          -- from here "medium"
    tierMediumMaxSum = 20000,       -- planning target for "medium"
    tierLargeSum = 28000,           -- from here "large"
    tierLargeMaxSum = 105000,       -- planning target for "large": 15 ha with all steps of one evening
    bonusSmall = 10,                -- bonus in % per tier
    bonusMedium = 15,
    bonusLarge = 20,
    bonusMax = 20000,               -- upper limit of the bonus of one contract in euro
    -- every new offer of the book draws its tier: large ones stay rare
    tierProbSmall = 0.55,
    tierProbMedium = 0.35,
    tierProbLarge = 0.10,
    largeMaxOffers = 1,             -- large offers at the same time
    largeCooldownHours = 24,        -- after a large contract was accepted: game hours until the next large offer
    -- random reward per field contract: drawn once, the same for everybody
    randomReward = true,
    -- Pay follows the working time and is measured against farming an own field (per hour of work): about 1.3 times of it on
    -- 1 ha (help for the start), the same on 3-4 ha, less on big fields. Calculated with scripts/hub/auftrags-vergleich.py of the
    -- server repository.
    payFollowsPrices = true,        -- pay and size limits follow the crop prices of the running game (AK.getPriceIndex)
    payScale = 0.7,                 -- share of the game's reward per ha
    -- minimum reward of a field contract (before the random factor): rewardFloor x AK.WORK_WEIGHT x ha^rewardFloorExp,
    -- at least the one of 1 ha; for the way to the field and hitching, so it matters on small fields
    rewardFloor = 2700,
    rewardFloorExp = 0.8,
    rndNormalShare = 0.70, rndNormalMin = 0.85, rndNormalMax = 1.15,
    rndGoodShare = 0.20, rndGoodMin = 1.15, rndGoodMax = 1.35,
    rndTopMin = 1.35, rndTopMax = 1.60, -- the rest (10 %): "[Top]"
    -- vehicle as reward: after the euro value is set, a roll decides money or vehicle
    vehicleReward = true,
    vehicleShare = 0.20,            -- share of the contracts that pay a vehicle
    vehicleMinValue = 7000,         -- no vehicle below this value (euro)
    vehicleMinPriceShare = 1.0,     -- the new price is at least the pay (with the best reputation bonus) ...
    vehicleMaxPriceShare = 1.3,     -- ... and at most 130 % of it
    vehicleMaxOffers = 2,           -- vehicle offers at the same time
    vehicleFallbackHours = 24,      -- spawn place full this long: money instead
    vehicleEven = true,             -- spread vehicles evenly over the kinds of work (each contract still drawn on its own)
    -- rent of leased gear in % of the pay of that work, by the size of the gear; never less than the rent of the game. The game asks
    -- 260 euro per vehicle whatever it is: a 15 m drill does the work of a small one in a third of the time for the same rent.
    leaseShareSmall = 15,
    leaseShareMedium = 25,
    leaseShareLarge = 35,
    leaseConfirm = true,            -- ask before leasing vehicles
    leaseCheckServer = true,        -- server refuses a lease start when the shop spawn place is full
    -- offers of the book at the same time, per kind
    offerMulti = 3,                 -- one of them for several farms (offerSharedMulti)
    offerPrep = 2,
    offerSeason = 2,
    offerBale = 1,
    maxActiveChainsPerFarm = 3,
    -- multi field contracts
    multiMinFields = 2,
    multiMaxFields = 4,
    multiMaxDistance = 1500,        -- m between the field markers
    multiTypes = "harvestMission plowMission cultivateMission sowMission fertilizeMission herbicideMission mowMission baleMission",
    -- size mix of the normal offers (shares of the normal offers; the book comes on top)
    shareSmall = 0.375,
    shareMedium = 0.375,
    shareLarge = 0.25,
    quotaMinOffers = 6,
    quotaSlack = 1,
    -- size of contracts without a field (trees, rocks, transport) by reward in euro
    nonFieldMediumReward = 8000,
    nonFieldLargeReward = 20000,
    debug = false
}

AK.settings = nil
AK.forcing = false      -- server: we are generating a contract on a chosen field
AK.dirty = false
AK.isInitialized = false

---Kommazahl aus Netz oder Datei. Das Spiel rechnet dort mit 32 Bit: 0.7 kommt als 0.69999998 an und wird wieder 0.7
function AK.cleanFloat(v)
    return v == math.floor(v) and v or tonumber(string.format("%.7g", v))
end

function AK.log(fmt, ...)
    local ok, text = pcall(string.format, fmt, ...)
    if not ok then
        text = tostring(fmt)
    end
    print("[Auftragsketten] " .. text)
end

function AK.debug(fmt, ...)
    if AK.settings ~= nil and AK.settings.debug then
        AK.log(fmt, ...)
    end
end

---Wert, wie er in der Datei steht, ohne die Erntepreise. So geht er auch an die Mitspieler
function AK.rawCfg(name)
    local v = (AK.settings or AK.DEFAULTS)[name]
    if v == nil then
        v = AK.DEFAULTS[name]
    end
    return v
end

function AK.cfg(name)
    local v = AK.rawCfg(name)
    if AK.PRICE_KEYS[name] and type(v) == "number" then
        return v * AK.getPriceIndex()
    end
    return v
end

-- Pay is measured against farming an own field, so it follows the crop prices of the running game: a mod or a map that pays
-- 1.5 times for grain also lifts the pay of the contracts 1.5 times. These are the prices of the game itself (euro per litre).
AK.BASE_PRICES = {WHEAT = 0.337, BARLEY = 0.313, OAT = 0.532, CANOLA = 0.603, SORGHUM = 0.43, MAIZE = 0.38, SOYBEAN = 0.778,
    SUNFLOWER = 0.673}
AK.PRICE_KEYS = {payScale = true, rewardFloor = true, chainMinSum = true, tierMediumSum = true, tierMediumMaxSum = true,
    tierLargeSum = true, tierLargeMaxSum = true, bonusMax = true}
AK.priceIndex = nil

---crop prices of this game compared with the ones of the plain game, 0.5 to 3; 1 before the game knows its goods
function AK.getPriceIndex()
    if AK.priceIndex == nil then
        local s = AK.settings or AK.DEFAULTS
        if g_fillTypeManager == nil or g_fillTypeManager.getFillTypeByName == nil then
            return 1
        end
        local sum, n = 0, 0
        for name, base in pairs(AK.BASE_PRICES) do
            local fillType = g_fillTypeManager:getFillTypeByName(name)
            local price = fillType ~= nil and tonumber(fillType.pricePerLiter) or 0
            if price > 0 then
                sum, n = sum + price / base, n + 1
            end
        end
        if n == 0 or s.payFollowsPrices == false then
            return 1
        end
        AK.priceIndex = math.floor(math.max(0.5, math.min(3, sum / n)) * 100 + 0.5) / 100
    end
    return AK.priceIndex
end

function AK.text(key, ...)
    local t = key
    if g_i18n ~= nil and g_i18n.hasText ~= nil and g_i18n:hasText(key) then
        t = g_i18n:getText(key)
    elseif g_i18n ~= nil and g_i18n.texts ~= nil and g_i18n.texts[key] ~= nil then
        t = g_i18n.texts[key]
    end
    if select("#", ...) > 0 then
        local ok, s = pcall(string.format, t, ...)
        if ok then
            return s
        end
    end
    return t
end

function AK.round100(v)
    return math.floor((v or 0) / 100 + 0.5) * 100
end

function AK.round10(v)
    return math.floor(v / 10 + 0.5) * 10
end

function AK.splitWords(s)
    local list = {}
    for w in string.gmatch(s or "", "%S+") do
        table.insert(list, w)
    end
    return list
end

function AK.shuffle(list)
    for i = #list, 2, -1 do
        local j = math.random(1, i)
        list[i], list[j] = list[j], list[i]
    end
    return list
end

---------------------------------------------------------------------------------------------------
-- Settings (server only)
---------------------------------------------------------------------------------------------------

function AK.getSettingsDir()
    return getUserProfileAppPath() .. "modSettings/" .. AK.MOD_NAME .. "/"
end

-- reward per ha of the game contracts (before the difficulty factor); only used to plan contracts of the book
-- before the contracts exist. Real values from existing contracts replace them (AK.learnRates).
AK.RATE_DEFAULTS = {
    plowMission = 2800, cultivateMission = 2300, sowMission = 2000, harvestMission = 2500,
    fertilizeMission = 1500, herbicideMission = 1500, weedMission = 1500, hoeMission = 1500,
    stonePickMission = 2200, mowMission = 2000, tedderMission = 1200, baleMission = 2200,
    baleWrapMission = 1500
}
AK.RATE_FACTOR = 1.1  -- difficulty "normal"

-- working time of a contract type compared with cultivating the same field; other types (also of other mods) count 1
AK.WORK_WEIGHT = {
    harvestMission = 1.3, plowMission = 1.5, cultivateMission = 1, sowMission = 1, baleMission = 0.85, baleWrapMission = 0.8,
    stonePickMission = 1.1, mowMission = 0.7, tedderMission = 0.5, fertilizeMission = 0.5, herbicideMission = 0.5,
    weedMission = 0.6, hoeMission = 0.6
}
AK.learnedRates = {}

AK.SETTINGS_VERSION = 11

-- names of all settings by type; AK.registerDefaults (ABCore.lua) adds more
AK.NUMBER_KEYS = {"offerMulti", "offerPrep", "offerSeason", "offerBale",
    "chainMinFieldHa", "chainMinSum", "tierMediumSum", "tierMediumMaxSum", "tierLargeSum", "tierLargeMaxSum",
    "bonusSmall", "bonusMedium", "bonusLarge", "bonusMax", "tierProbSmall", "tierProbMedium", "tierProbLarge",
    "largeMaxOffers", "largeCooldownHours", "rndNormalShare", "rndNormalMin", "rndNormalMax", "rndGoodShare",
    "rndGoodMin", "rndGoodMax", "rndTopMin", "rndTopMax",
    "payScale", "rewardFloor", "rewardFloorExp", "leaseShareSmall", "leaseShareMedium", "leaseShareLarge", "vehicleShare", "vehicleMinValue", "vehicleMinPriceShare", "vehicleMaxPriceShare", "vehicleMaxOffers", "vehicleFallbackHours",
    "maxActiveChainsPerFarm", "multiMinFieldHa", "multiMinFields", "multiMaxFields", "multiMaxDistance",
    "shareSmall", "shareMedium", "shareLarge", "quotaMinOffers", "quotaSlack",
    "nonFieldMediumReward", "nonFieldLargeReward"}
AK.BOOL_KEYS = {"enabled", "payFollowsPrices", "leaseConfirm", "leaseCheckServer", "randomReward", "vehicleReward", "vehicleEven", "debug"}
AK.STRING_KEYS = {"multiTypes"}

AK.FLOAT_KEYS = {shareSmall = true, shareMedium = true, shareLarge = true, chainMinFieldHa = true, multiMinFieldHa = true,
    tierProbSmall = true, tierProbMedium = true, tierProbLarge = true, rndNormalShare = true, rndNormalMin = true,
    rndNormalMax = true, rndGoodShare = true, rndGoodMin = true, rndGoodMax = true, rndTopMin = true, rndTopMax = true,
    vehicleShare = true, vehicleMinPriceShare = true, vehicleMaxPriceShare = true, rewardFloorExp = true, payScale = true}

function AK.writeSettings(filename, s)
    local xml = createXMLFile("AKSettings", filename, "auftragsketten")
    if xml == nil or xml == 0 then
        return
    end
    setXMLInt(xml, "auftragsketten#settingsVersion", AK.SETTINGS_VERSION)
    for _, k in ipairs(AK.NUMBER_KEYS) do
        setXMLFloat(xml, "auftragsketten.settings." .. k, s[k])
    end
    for _, k in ipairs(AK.BOOL_KEYS) do
        setXMLBool(xml, "auftragsketten.settings." .. k, s[k])
    end
    for _, k in ipairs(AK.STRING_KEYS) do
        setXMLString(xml, "auftragsketten.settings." .. k, s[k])
    end
    saveXMLFile(xml)
    delete(xml)
end

function AK.loadSettings()
    local s = {}
    for k, v in pairs(AK.DEFAULTS) do
        s[k] = v
    end
    local dir = AK.getSettingsDir()
    local filename = dir .. AK.SETTINGS_FILENAME
    if fileExists(filename) then
        local xml = loadXMLFile("AKSettings", filename)
        if xml ~= nil and xml ~= 0 then
            for _, k in ipairs(AK.NUMBER_KEYS) do
                local v = getXMLFloat(xml, "auftragsketten.settings." .. k)
                if v ~= nil then
                    s[k] = AK.cleanFloat(v)
                end
            end
            for _, k in ipairs(AK.BOOL_KEYS) do
                local v = getXMLBool(xml, "auftragsketten.settings." .. k)
                if v ~= nil then
                    s[k] = v
                end
            end
            for _, k in ipairs(AK.STRING_KEYS) do
                local v = getXMLString(xml, "auftragsketten.settings." .. k)
                if v ~= nil then
                    s[k] = v
                end
            end
            local version = getXMLInt(xml, "auftragsketten#settingsVersion") or 1
            delete(xml)
            AK.log("Einstellungen geladen: %s", filename)
            if version < AK.SETTINGS_VERSION then
                -- file from 0.1.0: take the new defaults where the old defaults were still set
                if version < 2 and s.multiMaxFields == 3 then
                    s.multiMaxFields = AK.DEFAULTS.multiMaxFields
                end
                if version < 2 and s.multiMaxDistance == 800 then
                    s.multiMaxDistance = AK.DEFAULTS.multiMaxDistance
                end
                -- file from 0.1.1: new tier limits where the old defaults were still set
                if version < 3 and s.tierLargeSum == 40000 then
                    s.tierLargeSum = AK.DEFAULTS.tierLargeSum
                end
                if version < 3 and s.tierLargeMaxSum == 70000 then
                    s.tierLargeMaxSum = AK.DEFAULTS.tierLargeMaxSum
                end
                -- file up to 0.3.1: more big contracts where the old default was still set
                if version < 6 and s.offerMulti == 2 then
                    s.offerMulti = AK.DEFAULTS.offerMulti
                end
                -- bis 0.4.2: Zahlen des Auftragsbuchs, wo noch die alte Vorgabe steht
                if version < 7 then
                    for name, old in pairs({tierLargeMaxSum = 67000, offerMulti = 4, offerPrep = 1, offerSeason = 1, maxActiveChainsPerFarm = 2}) do
                        if s[name] == old then
                            s[name] = AK.DEFAULTS[name]
                        end
                    end
                end
                -- bis 0.9.0: der Lohn war je Arbeitsstunde etwa doppelt so hoch wie ein eigener Acker
                if version < 8 then
                    for name, old in pairs({chainMinSum = 8000, tierMediumSum = 19000, tierMediumMaxSum = 35000, tierLargeSum = 50000,
                        tierLargeMaxSum = 150000, bonusSmall = 25, bonusMedium = 35, bonusLarge = 50, bonusMax = 40000, rewardFloor = 5000,
                        rewardFloorExp = 0.7, vehicleMinValue = 10000}) do
                        if s[name] == old then
                            s[name] = AK.DEFAULTS[name]
                        end
                    end
                end
                -- bis 0.12.0: nur zwei laufende Lieferungen je Hof
                if version < 10 and s.maxActiveDeliveries == 2 then
                    s.maxActiveDeliveries = AK.DEFAULTS.maxActiveDeliveries
                end
                -- bis 0.15.0: eine Maschine durfte weniger wert sein als der Lohn (60 %). Float aus der Datei: mit Toleranz
                if version < 11 and math.abs(s.vehicleMinPriceShare - 0.6) < 0.001 then
                    s.vehicleMinPriceShare = AK.DEFAULTS.vehicleMinPriceShare
                end
                AK.writeSettings(filename, s)
                AK.log("Einstellungen auf Version %d ergaenzt", AK.SETTINGS_VERSION)
            end
        end
    else
        createFolder(getUserProfileAppPath() .. "modSettings/")
        createFolder(dir)
        AK.writeSettings(filename, s)
        AK.log("Standard-Einstellungen geschrieben: %s", filename)
    end
    -- whole numbers (the XML reader returns floats)
    for _, k in ipairs(AK.NUMBER_KEYS) do
        if AK.FLOAT_KEYS[k] == nil and type(s[k]) == "number" then
            s[k] = math.floor(s[k] + 0.5)
        end
    end
    s.multiMinFields = math.max(2, math.floor(s.multiMinFields))
    s.multiMaxFields = math.max(s.multiMinFields, math.floor(s.multiMaxFields))
    AK.settings = s
    AK.priceIndex = nil
    AK.log("Erntepreise dieses Spiels: %.2f-fach, Loehne folgen", AK.getPriceIndex())
end

---------------------------------------------------------------------------------------------------
-- Contracts (missions) helpers - work on server and client
---------------------------------------------------------------------------------------------------

function AK.getTypeName(mission)
    if mission ~= nil and mission.type ~= nil then
        return mission.type.name
    end
    return nil
end

function AK.getFieldId(mission)
    if mission ~= nil and mission.field ~= nil and mission.field.getId ~= nil then
        return mission.field:getId()
    end
    return nil
end

---Key that is the same on server and clients (the mission's unique id is not sent to clients)
function AK.getMissionKey(mission)
    local t = AK.getTypeName(mission)
    local f = AK.getFieldId(mission)
    if t == nil or f == nil then
        return nil
    end
    return t .. ":" .. tostring(f)
end

---"small" / "medium" / "large" - for field contracts the game's own field size classes
function AK.getSizeClass(mission)
    if mission == nil then
        return nil
    end
    if mission.field ~= nil and mission.getVehicleSize ~= nil then
        local ok, size = pcall(mission.getVehicleSize, mission)
        if ok and (size == "small" or size == "medium" or size == "large") then
            return size
        end
    end
    local ok, reward = pcall(mission.getReward, mission)
    if not ok or reward == nil then
        reward = mission.reward or 0
    end
    if reward >= AK.cfg("nonFieldLargeReward") then
        return "large"
    elseif reward >= AK.cfg("nonFieldMediumReward") then
        return "medium"
    end
    return "small"
end

function AK.getAreaHa(mission)
    if mission ~= nil and mission.field ~= nil and mission.field.getAreaHa ~= nil then
        local ok, a = pcall(mission.field.getAreaHa, mission.field)
        if ok and a ~= nil then
            return a
        end
    end
    return 0
end

---------------------------------------------------------------------------------------------------
-- Money: reward per ha, tiers, bonus
---------------------------------------------------------------------------------------------------

---minimum reward of a field contract of this type with this area (0 = off)
function AK.getRewardFloor(ha, typeName)
    local base = AK.cfg("rewardFloor") or 0
    if base <= 0 or ha == nil or ha <= 0 then
        return 0
    end
    return base * (AK.WORK_WEIGHT[typeName or ""] or 1) * math.max(1, ha) ^ (AK.cfg("rewardFloorExp") or 0.8)
end

---expected reward (without random factor) of a contract type on a field of this area
function AK.estimateTypeReward(typeName, ha)
    return math.max(AK.getRate(typeName) * AK.cfg("payScale") * ha, AK.getRewardFloor(ha, typeName))
end

---euro per ha of a contract type (learned from existing contracts, else the default)
function AK.getRate(typeName)
    if typeName == nil then
        return 0
    end
    local r = AK.learnedRates[typeName]
    if r ~= nil then
        return r
    end
    return (AK.RATE_DEFAULTS[typeName] or 1500) * AK.RATE_FACTOR
end

---Lohn je ha eines echten Auftrags merken: ohne Mindestlohn und Zufall
function AK.learnRate(typeName, mission)
    local ha = AK.getAreaHa(mission)
    if ha < 0.5 then
        return
    end
    local was = AK.inReward
    AK.inReward = true
    local ok, reward = pcall(mission.getReward, mission)
    AK.inReward = was
    if ok and reward ~= nil and reward > 0 then
        if AK.learnedRates[typeName] == nil then
            AK.log("Lohn je ha: %s = %d (Feld %s, %.1f ha)", typeName, math.floor(reward / ha), tostring(AK.getFieldId(mission)), ha)
        end
        AK.learnedRates[typeName] = reward / ha
    end
end

function AK.learnRates()
    for _, m in ipairs(g_missionManager.missions) do
        if m.field ~= nil then
            AK.learnRate(AK.getTypeName(m), m)
        end
    end
end

function AK.getFieldAreaHa(fieldId)
    local f = AK.getFieldById ~= nil and AK.getFieldById(fieldId) or nil
    if f ~= nil and f.getAreaHa ~= nil then
        local ok, a = pcall(f.getAreaHa, f)
        if ok and a ~= nil then
            return a
        end
    end
    return 0
end

function AK.getTierForSum(sum)
    if sum >= AK.cfg("tierLargeSum") then
        return "large"
    elseif sum >= AK.cfg("tierMediumSum") then
        return "medium"
    end
    return "small"
end

function AK.getTierBonus(tier)
    if tier == "large" then
        return AK.cfg("bonusLarge")
    elseif tier == "medium" then
        return AK.cfg("bonusMedium")
    end
    return AK.cfg("bonusSmall")
end

---Bonus in Euro auf eine Lohnsumme, auf 100 gerundet, hoechstens bonusMax
function AK.calcBonus(sum, percent)
    return math.min(AK.round100(sum * percent / 100), AK.cfg("bonusMax"))
end

---------------------------------------------------------------------------------------------------
-- Random reward per field contract (drawn once by the server, sent to everybody, saved)
---------------------------------------------------------------------------------------------------

AK.factors = {}  -- "type:field" -> factor

function AK.rollFactor()
    local r = math.random()
    local lo, hi
    if r < AK.cfg("rndNormalShare") then
        lo, hi = AK.cfg("rndNormalMin"), AK.cfg("rndNormalMax")
    elseif r < AK.cfg("rndNormalShare") + AK.cfg("rndGoodShare") then
        lo, hi = AK.cfg("rndGoodMin"), AK.cfg("rndGoodMax")
    else
        lo, hi = AK.cfg("rndTopMin"), AK.cfg("rndTopMax")
    end
    -- two decimals are enough and keep save file and network small
    return math.floor((lo + math.random() * (hi - lo)) * 100 + 0.5) / 100
end

function AK.getFactor(mission)
    if mission == nil or mission.field == nil then
        return 1
    end
    local key = AK.getMissionKey(mission)
    return (key ~= nil and AK.factors[key]) or 1
end

---server: a new field contract gets its factor
function AK.assignFactor(mission)
    if not AK.cfg("randomReward") or mission == nil or mission.field == nil then
        return
    end
    local key = AK.getMissionKey(mission)
    if key ~= nil then
        AK.factors[key] = AK.rollFactor()
    end
end

---"normal" / "good" / "top"
function AK.getFactorClass(f)
    if f >= AK.cfg("rndTopMin") then
        return "top"
    elseif f >= AK.cfg("rndGoodMin") then
        return "good"
    end
    return "normal"
end

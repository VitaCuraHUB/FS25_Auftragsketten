-- FS25_Auftragsketten - core namespace, settings and helpers
--
-- Idea: chains are a thin layer on top of the game's own contracts (missions). Every step of a
-- chain is a normal game contract (same reward per ha, same progress, same saving and network
-- code). The mod only links them, shows tags in the contracts menu, starts follow-up steps and
-- pays a chain bonus when the whole chain is done. Only the server decides; clients display.

Auftragsketten = {}
local AK = Auftragsketten

AK.MOD_NAME = g_currentModName
AK.MOD_DIR = g_currentModDirectory
AK.VERSION = "0.4.2"
AK.SETTINGS_FILENAME = "auftragsketten.xml"
AK.SAVE_FILENAME = "auftragsketten.xml"

AK.KIND_MULTI = "multi"     -- one big contract over several neighbouring fields
AK.KIND_PREP = "prep"       -- prepare a field: (stones) -> plow/cultivate -> sow
AK.KIND_SEASON = "season"   -- one season on a field: sow -> fertilize -> weeds -> harvest
AK.KIND_BALE = "bale"       -- grass: mow -> ted -> bale -> wrap (no storing / loading)
AK.KINDS = {AK.KIND_MULTI, AK.KIND_PREP, AK.KIND_SEASON, AK.KIND_BALE}

-- step templates of the sequential chains; every step lists the game contract types that fit
AK.TEMPLATES = {
    prep = {
        {types = {"stonePickMission"}, optional = true},
        {types = {"plowMission", "cultivateMission"}},
        {types = {"sowMission"}}
    },
    season = {
        {types = {"sowMission"}},
        {types = {"fertilizeMission"}, optional = true},
        {types = {"herbicideMission", "weedMission", "hoeMission"}, optional = true},
        {types = {"harvestMission"}},
        {types = {"baleMission"}, optional = true} -- straw of wheat, barley and oats
    },
    bale = {
        {types = {"mowMission"}},
        {types = {"tedderMission"}, optional = true},
        {types = {"baleWrapMission"}} -- the game puts the bales on the field; its baling contract is for straw only
    }
}

-- the game offers these only on a standing crop, although it cuts the crop and puts the grass, straw or
-- bales on the field itself: as a follow-up step on a field that was just cut they must be allowed too
AK.ON_CUT_FIELD = {tedderMission = true, baleMission = true, baleWrapMission = true}

-- defaults; the server writes them to modSettings/FS25_Auftragsketten/auftragsketten.xml once
AK.DEFAULTS = {
    enabled = true,
    bonusPercent = 25,              -- chain bonus in % for chains saved by 0.1.0 (no tier)
    -- chains and big contracts only on fields of at least this size (smaller fields stay single)
    chainMinFieldHa = 2,
    -- big contracts (several fields, same work) also on small fields
    multiMinFieldHa = 0.5,
    -- tiers by the expected sum of the normal step rewards (without bonus), in euro
    chainMinSum = 8000,             -- below: no chain
    tierMediumSum = 19000,          -- from here "medium"
    tierMediumMaxSum = 35000,       -- planning target for "medium"
    tierLargeSum = 50000,           -- from here "large" (with 50 % bonus: 75,000 and more)
    tierLargeMaxSum = 67000,        -- planning target for "large" (about 100,000 with bonus)
    bonusSmall = 25,                -- chain bonus in % per tier
    bonusMedium = 35,
    bonusLarge = 50,
    bonusMax = 40000,               -- upper limit of one chain bonus in euro
    -- every new chain offer draws its tier: large ones stay rare
    tierProbSmall = 0.55,
    tierProbMedium = 0.35,
    tierProbLarge = 0.10,
    largeMaxOffers = 1,             -- large chain offers at the same time
    largeCooldownHours = 24,        -- after a large chain was accepted: game hours until the next large offer
    -- random reward per field contract: drawn once, the same for everybody
    randomReward = true,
    -- minimum reward of a field contract (before the random factor): rewardFloor x ha^rewardFloorExp,
    -- at least rewardFloor; small fields pay more, big fields keep the game reward
    rewardFloor = 5000,
    rewardFloorExp = 0.7,
    rndNormalShare = 0.70, rndNormalMin = 0.85, rndNormalMax = 1.15,
    rndGoodShare = 0.20, rndGoodMin = 1.15, rndGoodMax = 1.35,
    rndTopMin = 1.35, rndTopMax = 1.60, -- the rest (10 %): "[Top]"
    -- vehicle as reward: after the euro value is set, a roll decides money or vehicle
    vehicleReward = true,
    vehicleShare = 0.20,            -- share of the contracts that pay a vehicle
    vehicleMinValue = 10000,        -- no vehicle below this value (euro)
    vehicleMinPriceShare = 0.60,    -- vehicle costs 60-100 % of the value
    vehicleMaxOffers = 2,           -- vehicle offers at the same time
    vehicleFallbackHours = 24,      -- spawn place full this long: money instead
    vehicleEven = true,             -- spread vehicles evenly over the kinds of work (each contract still drawn on its own)
    leaseConfirm = true,            -- ask before leasing vehicles
    leaseCheckServer = true,        -- server refuses a lease start when the shop spawn place is full
    -- offered chains at the same time, per kind
    offerMulti = 4,
    offerPrep = 1,
    offerSeason = 1,
    offerBale = 1,
    maxActiveChainsPerFarm = 2,
    -- multi field contracts
    multiMinFields = 2,
    multiMaxFields = 4,
    multiMaxDistance = 1500,        -- m between the field markers
    multiTypes = "harvestMission plowMission cultivateMission sowMission fertilizeMission herbicideMission mowMission baleMission",
    -- waiting for the next step (game hours)
    waitOptionalHours = 12,
    waitPrepHours = 48,
    waitBaleHours = 48,
    waitSeasonHours = 240,
    -- size mix of the normal offers (shares of the normal offers; chains come on top)
    shareSmall = 0.375,
    shareMedium = 0.375,
    shareLarge = 0.25,
    quotaMinOffers = 6,
    quotaSlack = 1,
    -- size of contracts without a field (trees, rocks, transport) by reward in euro
    nonFieldMediumReward = 8000,
    nonFieldLargeReward = 20000,
    -- seconds (real time) between attempts to fill up the chain offers
    offerIntervalSec = 60,
    debug = false
}

AK.settings = nil
AK.chains = {}          -- id -> chain (server: the truth; client: copy from the server)
AK.chainOrder = {}      -- ids in creation order
AK.nextId = 1
AK.forcing = false      -- server: we are generating a contract on a chosen field
AK.autoStarting = false -- server: we start a part of a multi field contract ourselves
AK.dirty = false
AK.isInitialized = false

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

function AK.getIsServer()
    return g_server ~= nil
end

function AK.cfg(name)
    local s = AK.settings or AK.DEFAULTS
    local v = s[name]
    if v == nil then
        v = AK.DEFAULTS[name]
    end
    return v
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

-- reward per ha of the game contracts (before the difficulty factor); only used to plan chains
-- before the contracts exist. Real values from existing contracts replace them (AK.learnRates).
AK.RATE_DEFAULTS = {
    plowMission = 2800, cultivateMission = 2300, sowMission = 2000, harvestMission = 2500,
    fertilizeMission = 1500, herbicideMission = 1500, weedMission = 1500, hoeMission = 1500,
    stonePickMission = 2200, mowMission = 2000, tedderMission = 1200, baleMission = 2200,
    baleWrapMission = 1500
}
AK.RATE_FACTOR = 1.1  -- difficulty "normal"
AK.learnedRates = {}

AK.SETTINGS_VERSION = 6

-- names of all settings by type; AK.registerDefaults (ABCore.lua) adds more
AK.NUMBER_KEYS = {"bonusPercent", "offerMulti", "offerPrep", "offerSeason", "offerBale",
    "chainMinFieldHa", "chainMinSum", "tierMediumSum", "tierMediumMaxSum", "tierLargeSum", "tierLargeMaxSum",
    "bonusSmall", "bonusMedium", "bonusLarge", "bonusMax", "tierProbSmall", "tierProbMedium", "tierProbLarge",
    "largeMaxOffers", "largeCooldownHours", "rndNormalShare", "rndNormalMin", "rndNormalMax", "rndGoodShare",
    "rndGoodMin", "rndGoodMax", "rndTopMin", "rndTopMax",
    "rewardFloor", "rewardFloorExp", "vehicleShare", "vehicleMinValue", "vehicleMinPriceShare", "vehicleMaxOffers", "vehicleFallbackHours",
    "maxActiveChainsPerFarm", "multiMinFieldHa", "multiMinFields", "multiMaxFields", "multiMaxDistance",
    "waitOptionalHours", "waitPrepHours", "waitBaleHours", "waitSeasonHours",
    "shareSmall", "shareMedium", "shareLarge", "quotaMinOffers", "quotaSlack",
    "nonFieldMediumReward", "nonFieldLargeReward", "offerIntervalSec"}
AK.BOOL_KEYS = {"enabled", "leaseConfirm", "leaseCheckServer", "randomReward", "vehicleReward", "vehicleEven", "debug"}
AK.STRING_KEYS = {"multiTypes"}

AK.FLOAT_KEYS = {shareSmall = true, shareMedium = true, shareLarge = true, chainMinFieldHa = true, multiMinFieldHa = true,
    tierProbSmall = true, tierProbMedium = true, tierProbLarge = true, rndNormalShare = true, rndNormalMin = true,
    rndNormalMax = true, rndGoodShare = true, rndGoodMin = true, rndGoodMax = true, rndTopMin = true, rndTopMax = true,
    vehicleShare = true, vehicleMinPriceShare = true, rewardFloorExp = true}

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
                    s[k] = v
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
                if s.multiMaxFields == 3 then
                    s.multiMaxFields = AK.DEFAULTS.multiMaxFields
                end
                if s.multiMaxDistance == 800 then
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

function AK.findMission(typeName, fieldId)
    if g_missionManager == nil or typeName == nil or fieldId == nil then
        return nil
    end
    for _, m in ipairs(g_missionManager.missions) do
        if AK.getTypeName(m) == typeName and AK.getFieldId(m) == fieldId
            and m.status ~= MissionStatus.DISMISSED then
            return m
        end
    end
    return nil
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
-- Money: reward per ha, expected chain sum, tiers, bonus
---------------------------------------------------------------------------------------------------

---minimum reward of a field contract with this area (0 = off)
function AK.getRewardFloor(ha)
    local base = AK.cfg("rewardFloor") or 0
    if base <= 0 or ha == nil or ha <= 0 then
        return 0
    end
    return base * math.max(1, ha) ^ (AK.cfg("rewardFloorExp") or 0.7)
end

---expected reward (without random factor) of a contract type on a field of this area
function AK.estimateTypeReward(typeName, ha)
    return math.max(AK.getRate(typeName) * ha, AK.getRewardFloor(ha))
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

---look at the existing field contracts and note their real reward per ha (logged once per type)
function AK.learnRates()
    if g_missionManager == nil then
        return
    end
    for _, m in ipairs(g_missionManager.missions) do
        local t = AK.getTypeName(m)
        local ha = AK.getAreaHa(m)
        if t ~= nil and ha >= 0.5 and m.getReward ~= nil then
            -- the game reward itself: without minimum and random factor
            local was = AK.inReward
            AK.inReward = true
            local ok, r = pcall(m.getReward, m)
            AK.inReward = was
            if ok and r ~= nil and r > 0 then
                local rate = r / ha
                if AK.learnedRates[t] == nil then
                    AK.log("Lohn je ha: %s = %d (Feld %s, %.1f ha)", t, math.floor(rate), tostring(AK.getFieldId(m)), ha)
                end
                AK.learnedRates[t] = rate
            end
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

---expected normal reward of one step (done: paid; existing contract: its reward; later step: rate x ha)
function AK.estimateStep(st)
    if st.state == "done" then
        return st.reward or 0
    elseif st.state == "offered" or st.state == "active" then
        local m = AK.findMission(st.type, st.fieldId)
        if m ~= nil then
            local ok, r = pcall(m.getReward, m)
            if ok and r ~= nil then
                return r
            end
        end
        return 0
    elseif (st.state == "pending" or st.state == "waiting") and not st.optional then
        local t = st.type or (st.types ~= nil and st.types[1]) or nil
        return AK.estimateTypeReward(t, AK.getFieldAreaHa(st.fieldId))
    end
    return 0
end

function AK.estimateChainSum(chain)
    local sum = 0
    for _, st in ipairs(chain.steps) do
        sum = sum + AK.estimateStep(st)
    end
    return sum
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

---bonus in euro for a reward sum (rounded to 100, limited by bonusMax)
function AK.calcBonus(chain, sum)
    local pct = chain.bonusPercent or AK.cfg("bonusPercent")
    local b = AK.round100((sum or 0) * pct / 100)
    local max = AK.cfg("bonusMax")
    if max ~= nil and max > 0 and b > max then
        b = max
    end
    return b
end

---fix tier and bonus of a new chain from its expected sum
function AK.setTier(chain)
    local sum = AK.estimateChainSum(chain)
    chain.tier = AK.getTierForSum(sum)
    chain.bonusPercent = AK.getTierBonus(chain.tier)
    chain.estSum = math.floor(sum)
    return sum
end

---------------------------------------------------------------------------------------------------
-- Chain lookup
---------------------------------------------------------------------------------------------------

AK.keyIndex = {}  -- "type:field" -> {chain = chain, index = i}

function AK.rebuildIndex()
    AK.keyIndex = {}
    for _, id in ipairs(AK.chainOrder) do
        local c = AK.chains[id]
        if c ~= nil then
            for i, st in ipairs(c.steps) do
                if st.type ~= nil and st.fieldId ~= nil and (st.state == "offered" or st.state == "active" or st.state == "done" or st.state == "failed") then
                    AK.keyIndex[st.type .. ":" .. tostring(st.fieldId)] = {chain = c, index = i}
                end
            end
        end
    end
end

---chain, stepIndex of a contract or nil
function AK.getEntry(mission)
    local key = AK.getMissionKey(mission)
    if key == nil then
        return nil, nil
    end
    local e = AK.keyIndex[key]
    if e == nil then
        return nil, nil
    end
    return e.chain, e.index
end

---step group of a step: sequential chains over 2 fields have one part per field in each group;
---a multi field contract counts its parts (each part its own number)
function AK.getGroup(chain, i)
    local st = chain.steps[i]
    if chain.kind == AK.KIND_MULTI or st == nil then
        return i
    end
    return st.group or i
end

---indices of the steps (parts) of a group
function AK.getGroupParts(chain, g)
    local list = {}
    for i, _ in ipairs(chain.steps) do
        if AK.getGroup(chain, i) == g then
            table.insert(list, i)
        end
    end
    return list
end

function AK.getGroupCount(chain)
    local n = 0
    for i, _ in ipairs(chain.steps) do
        n = math.max(n, AK.getGroup(chain, i))
    end
    return n
end

function AK.isGroupSkipped(chain, g)
    for _, i in ipairs(AK.getGroupParts(chain, g)) do
        if chain.steps[i].state ~= "skipped" then
            return false
        end
    end
    return true
end

---the fields of a chain (sequential: 1 or 2; multi: all parts)
function AK.getChainFields(chain)
    local list, seen = {}, {}
    for _, st in ipairs(chain.steps) do
        if st.fieldId ~= nil and not seen[st.fieldId] then
            seen[st.fieldId] = true
            table.insert(list, st.fieldId)
        end
    end
    if #list == 0 and chain.fieldId ~= nil then
        table.insert(list, chain.fieldId)
    end
    return list
end

function AK.countVisibleSteps(chain)
    local n = 0
    for g = 1, AK.getGroupCount(chain) do
        if not AK.isGroupSkipped(chain, g) then
            n = n + 1
        end
    end
    return n
end

function AK.getVisibleStepNumber(chain, index)
    local target = AK.getGroup(chain, index)
    local n = 0
    for g = 1, AK.getGroupCount(chain) do
        if not AK.isGroupSkipped(chain, g) then
            n = n + 1
        end
        if g == target then
            return n
        end
    end
    return n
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

function AK.removeChain(id)
    AK.chains[id] = nil
    for i = #AK.chainOrder, 1, -1 do
        if AK.chainOrder[i] == id then
            table.remove(AK.chainOrder, i)
        end
    end
    AK.rebuildIndex()
end

function AK.addChain(chain)
    if chain.id == nil then
        chain.id = AK.nextId
        AK.nextId = AK.nextId + 1
    elseif chain.id >= AK.nextId then
        AK.nextId = chain.id + 1
    end
    AK.chains[chain.id] = chain
    table.insert(AK.chainOrder, chain.id)
    AK.rebuildIndex()
    return chain
end

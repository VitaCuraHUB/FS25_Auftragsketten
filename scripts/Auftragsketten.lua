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
AK.VERSION = "0.1.0"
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
        {types = {"harvestMission"}}
    },
    bale = {
        {types = {"mowMission"}},
        {types = {"tedderMission"}, optional = true},
        {types = {"baleMission"}},
        {types = {"baleWrapMission"}, optional = true}
    }
}

-- defaults; the server writes them to modSettings/FS25_Auftragsketten/auftragsketten.xml once
AK.DEFAULTS = {
    enabled = true,
    bonusPercent = 25,              -- chain bonus in % of the sum of the step rewards
    leaseConfirm = true,            -- ask before leasing vehicles
    leaseCheckServer = true,        -- server refuses a lease start when the shop spawn place is full
    -- offered chains at the same time, per kind
    offerMulti = 2,
    offerPrep = 1,
    offerSeason = 1,
    offerBale = 1,
    maxActiveChainsPerFarm = 2,
    -- multi field contracts
    multiMinFields = 2,
    multiMaxFields = 3,
    multiMaxDistance = 800,         -- m between the field markers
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

local NUMBER_KEYS = {"bonusPercent", "offerMulti", "offerPrep", "offerSeason", "offerBale",
    "maxActiveChainsPerFarm", "multiMinFields", "multiMaxFields", "multiMaxDistance",
    "waitOptionalHours", "waitPrepHours", "waitBaleHours", "waitSeasonHours",
    "shareSmall", "shareMedium", "shareLarge", "quotaMinOffers", "quotaSlack",
    "nonFieldMediumReward", "nonFieldLargeReward", "offerIntervalSec"}
local BOOL_KEYS = {"enabled", "leaseConfirm", "leaseCheckServer", "debug"}
local STRING_KEYS = {"multiTypes"}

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
            for _, k in ipairs(NUMBER_KEYS) do
                local v = getXMLFloat(xml, "auftragsketten.settings." .. k)
                if v ~= nil then
                    s[k] = v
                end
            end
            for _, k in ipairs(BOOL_KEYS) do
                local v = getXMLBool(xml, "auftragsketten.settings." .. k)
                if v ~= nil then
                    s[k] = v
                end
            end
            for _, k in ipairs(STRING_KEYS) do
                local v = getXMLString(xml, "auftragsketten.settings." .. k)
                if v ~= nil then
                    s[k] = v
                end
            end
            delete(xml)
            AK.log("Einstellungen geladen: %s", filename)
        end
    else
        createFolder(getUserProfileAppPath() .. "modSettings/")
        createFolder(dir)
        local xml = createXMLFile("AKSettings", filename, "auftragsketten")
        if xml ~= nil and xml ~= 0 then
            for _, k in ipairs(NUMBER_KEYS) do
                setXMLFloat(xml, "auftragsketten.settings." .. k, s[k])
            end
            for _, k in ipairs(BOOL_KEYS) do
                setXMLBool(xml, "auftragsketten.settings." .. k, s[k])
            end
            for _, k in ipairs(STRING_KEYS) do
                setXMLString(xml, "auftragsketten.settings." .. k, s[k])
            end
            saveXMLFile(xml)
            delete(xml)
            AK.log("Standard-Einstellungen geschrieben: %s", filename)
        end
    end
    -- whole numbers (the XML reader returns floats)
    for _, k in ipairs(NUMBER_KEYS) do
        if string.sub(k, 1, 5) ~= "share" and type(s[k]) == "number" then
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

function AK.countVisibleSteps(chain)
    local n = 0
    for _, st in ipairs(chain.steps) do
        if st.state ~= "skipped" then
            n = n + 1
        end
    end
    return n
end

function AK.getVisibleStepNumber(chain, index)
    local n = 0
    for i, st in ipairs(chain.steps) do
        if st.state ~= "skipped" then
            n = n + 1
        end
        if i == index then
            return n
        end
    end
    return n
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

-- FS25_Auftragsketten - Netz-Ereignisse fuer Einstellungen und Einzelauftraege. Das Auftragsbuch selbst: ABNet.lua
--
-- AKStateEvent         Server -> Mitspieler   Einstellungen, Zufallsfaktoren und Fahrzeug-Belohnungen der Einzelauftraege
-- AKNotifyEvent        Server -> Mitspieler   Meldung an die Spieler eines Hofs (Hof 0 = an alle)
-- AKRequestStateEvent  Mitspieler -> Server   "bitte den ganzen Stand schicken" (ohne Inhalt)

local AK = Auftragsketten

---Server: an alle Mitspieler; im Einzelspiel gibt es keine
function AK.broadcast(event)
    if g_currentMission.missionDynamicInfo.isMultiplayer then
        g_server:broadcastEvent(event)
    end
end

---------------------------------------------------------------------------------------------------
-- Ketten von 0.4.2: faellt weg, sobald AK.chains und die Ketten-Anzeige in AKUI.lua weg sind
---------------------------------------------------------------------------------------------------

-- AKUI.lua liest diese Werte einzeln aus dem Ereignis
local OLD_SETTINGS = {"leaseConfirm", "bonusPercent", "nonFieldMediumReward", "nonFieldLargeReward", "bonusMax",
    "rewardFloor", "rewardFloorExp", "rndGoodMin", "rndTopMin"}

local function getChains()
    local chains = {}
    for _, id in ipairs(AK.chainOrder or {}) do
        table.insert(chains, AK.chains[id])
    end
    return chains
end

local function writeChains(streamId, chains)
    streamWriteUInt16(streamId, #chains)
    for _, c in ipairs(chains) do
        streamWriteUInt16(streamId, c.id)
        streamWriteString(streamId, c.kind)
        streamWriteUInt8(streamId, c.farmId or 0)
        streamWriteInt32(streamId, c.fieldId or 0)
        streamWriteString(streamId, c.status)
        streamWriteUInt8(streamId, c.bonusPercent or 0)
        streamWriteString(streamId, c.tier or "small")
        streamWriteInt32(streamId, math.floor(c.estSum or 0))
        streamWriteUInt8(streamId, c.current or 1)
        streamWriteInt32(streamId, c.bonus or 0)
        AK.writeVehicleStream(streamId, c.vehicle)
        streamWriteUInt8(streamId, #c.steps)
        for _, st in ipairs(c.steps) do
            streamWriteString(streamId, st.type or "")
            streamWriteString(streamId, table.concat(st.types or {}, " "))
            streamWriteInt32(streamId, st.fieldId or 0)
            streamWriteBool(streamId, st.optional == true)
            streamWriteString(streamId, st.state)
            streamWriteFloat32(streamId, st.reward or 0)
            streamWriteUInt8(streamId, math.max(0, math.min(255, st.group or 0)))
        end
    end
end

local function readChains(streamId)
    local chains = {}
    local n = streamReadUInt16(streamId)
    for _ = 1, n do
        local c = {steps = {}}
        c.id = streamReadUInt16(streamId)
        c.kind = streamReadString(streamId)
        c.farmId = streamReadUInt8(streamId)
        c.fieldId = streamReadInt32(streamId)
        if c.fieldId == 0 then
            c.fieldId = nil
        end
        c.status = streamReadString(streamId)
        c.bonusPercent = streamReadUInt8(streamId)
        c.tier = streamReadString(streamId)
        c.estSum = streamReadInt32(streamId)
        c.current = streamReadUInt8(streamId)
        c.bonus = streamReadInt32(streamId)
        c.vehicle = AK.readVehicleStream(streamId)
        local ns = streamReadUInt8(streamId)
        for _ = 1, ns do
            local st = {}
            st.type = streamReadString(streamId)
            if st.type == "" then
                st.type = nil
            end
            st.types = AK.splitWords(streamReadString(streamId))
            st.fieldId = streamReadInt32(streamId)
            st.optional = streamReadBool(streamId)
            st.state = streamReadString(streamId)
            st.reward = streamReadFloat32(streamId)
            st.group = streamReadUInt8(streamId)
            if st.group == 0 then
                st.group = nil
            end
            table.insert(c.steps, st)
        end
        table.insert(chains, c)
    end
    return chains
end

---------------------------------------------------------------------------------------------------
AKStateEvent = {}
local AKStateEvent_mt = Class(AKStateEvent, Event)
InitEventClass(AKStateEvent, "AKStateEvent")

function AKStateEvent.emptyNew()
    return Event.new(AKStateEvent_mt)
end

function AKStateEvent.new()
    local self = AKStateEvent.emptyNew()
    self.chains = getChains()
    return self
end

---Eintraege {Schluessel = Wert} mit Anzahl davor
local function writeMap(streamId, map, writeValue)
    local n = 0
    for _ in pairs(map) do
        n = n + 1
    end
    streamWriteUInt16(streamId, n)
    for key, v in pairs(map) do
        streamWriteString(streamId, key)
        writeValue(streamId, v)
    end
end

local function readMap(streamId, readValue)
    local map = {}
    for _ = 1, streamReadUInt16(streamId) do
        local key = streamReadString(streamId)
        map[key] = readValue(streamId)
    end
    return map
end

---32-Bit-Zahl auf dem Weg: 0.7 kommt als 0.69999998 an und wird wieder 0.7
local function readNumber(streamId)
    local v = streamReadFloat32(streamId)
    return v == math.floor(v) and v or tonumber(string.format("%.7g", v))
end

---alle Einstellungen, damit Knoepfe und Summen beim Mitspieler gleich gerechnet werden (auch die aus AK.registerDefaults)
function AKStateEvent:writeStream(streamId, connection)
    for _, name in ipairs(AK.NUMBER_KEYS) do
        streamWriteFloat32(streamId, AK.cfg(name))
    end
    for _, name in ipairs(AK.BOOL_KEYS) do
        streamWriteBool(streamId, AK.cfg(name))
    end
    for _, name in ipairs(AK.STRING_KEYS) do
        streamWriteString(streamId, AK.cfg(name))
    end
    writeMap(streamId, AK.factors, function(s, v) streamWriteFloat32(s, v) end)
    writeMap(streamId, AK.vehicleRewards, AK.writeVehicleStream)
    writeChains(streamId, self.chains)
end

function AKStateEvent:readStream(streamId, connection)
    if not connection:getIsServer() then
        return
    end
    self.settings = {}
    for _, name in ipairs(AK.NUMBER_KEYS) do
        self.settings[name] = readNumber(streamId)
    end
    for _, name in ipairs(AK.BOOL_KEYS) do
        self.settings[name] = streamReadBool(streamId)
    end
    for _, name in ipairs(AK.STRING_KEYS) do
        self.settings[name] = streamReadString(streamId)
    end
    self.factors = readMap(streamId, readNumber)
    self.vehicleRewards = readMap(streamId, AK.readVehicleStream)
    for _, name in ipairs(OLD_SETTINGS) do
        self[name] = self.settings[name]
    end
    self.chains = readChains(streamId)
    self:run(connection)
end

function AKStateEvent:run(connection)
    if connection:getIsServer() and g_server == nil then
        AK.onStateReceived(self)
        AK.settings = self.settings
    end
end

---------------------------------------------------------------------------------------------------
AKNotifyEvent = {}
local AKNotifyEvent_mt = Class(AKNotifyEvent, Event)
InitEventClass(AKNotifyEvent, "AKNotifyEvent")

function AKNotifyEvent.emptyNew()
    return Event.new(AKNotifyEvent_mt)
end

function AKNotifyEvent.new(farmId, key, a, b, c, d)
    local self = AKNotifyEvent.emptyNew()
    self.farmId = farmId or 0
    self.key = key
    self.args = {a or "", b or "", c or "", d or ""}
    return self
end

function AKNotifyEvent:writeStream(streamId, connection)
    streamWriteUInt8(streamId, self.farmId)
    streamWriteString(streamId, self.key)
    for i = 1, 4 do
        streamWriteString(streamId, tostring(self.args[i] or ""))
    end
end

function AKNotifyEvent:readStream(streamId, connection)
    self.farmId = streamReadUInt8(streamId)
    self.key = streamReadString(streamId)
    self.args = {}
    for i = 1, 4 do
        self.args[i] = streamReadString(streamId)
    end
    self:run(connection)
end

function AKNotifyEvent:run(connection)
    if connection ~= nil and connection:getIsServer() then
        AK.showNotification(self.farmId, self.key, self.args)
    end
end

---------------------------------------------------------------------------------------------------
AKRequestStateEvent = {}
local AKRequestStateEvent_mt = Class(AKRequestStateEvent, Event)
InitEventClass(AKRequestStateEvent, "AKRequestStateEvent")

function AKRequestStateEvent.emptyNew()
    return Event.new(AKRequestStateEvent_mt)
end

function AKRequestStateEvent.new()
    return AKRequestStateEvent.emptyNew()
end

function AKRequestStateEvent:writeStream(streamId, connection)
end

function AKRequestStateEvent:readStream(streamId, connection)
    self:run(connection)
end

function AKRequestStateEvent:run(connection)
    if connection ~= nil and not connection:getIsServer() and g_server ~= nil then
        AK.lastRequest = AK.lastRequest or setmetatable({}, {__mode = "k"})
        local now = g_time or 0
        if AK.lastRequest[connection] ~= nil and now - AK.lastRequest[connection] < 5000 then
            return
        end
        AK.lastRequest[connection] = now
        connection:sendEvent(AKStateEvent.new())
        connection:sendEvent(ABStateEvent.new())
    end
end

---------------------------------------------------------------------------------------------------

---Server: Meldung an alle Spieler eines Hofs (Hof 0 = alle), auch auf dem Bildschirm des Gastgebers
function AK.notify(farmId, key, a, b, c, d)
    if g_server == nil then
        return
    end
    AK.broadcast(AKNotifyEvent.new(farmId, key, a, b, c, d))
    if g_client ~= nil and g_dedicatedServer == nil then
        AK.showNotification(farmId, key, {a, b, c, d})
    end
end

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
AKStateEvent = {}
local AKStateEvent_mt = Class(AKStateEvent, Event)
InitEventClass(AKStateEvent, "AKStateEvent")

function AKStateEvent.emptyNew()
    return Event.new(AKStateEvent_mt)
end

function AKStateEvent.new()
    return AKStateEvent.emptyNew()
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

local function readNumber(streamId)
    return AK.cleanFloat(streamReadFloat32(streamId))
end

---alle Einstellungen, damit Knoepfe und Summen beim Mitspieler gleich gerechnet werden (auch die aus AK.registerDefaults)
function AKStateEvent:writeStream(streamId, connection)
    for _, name in ipairs(AK.NUMBER_KEYS) do
        streamWriteFloat32(streamId, AK.rawCfg(name))     -- ohne Erntepreise, sonst rechnet der Mitspieler sie doppelt
    end
    for _, name in ipairs(AK.BOOL_KEYS) do
        streamWriteBool(streamId, AK.rawCfg(name))
    end
    for _, name in ipairs(AK.STRING_KEYS) do
        streamWriteString(streamId, AK.rawCfg(name))
    end
    streamWriteFloat32(streamId, AK.getPriceIndex())
    writeMap(streamId, AK.factors, function(s, v) streamWriteFloat32(s, v) end)
    writeMap(streamId, AK.vehicleRewards, AK.writeVehicleStream)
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
    self.priceIndex = readNumber(streamId)
    self.factors = readMap(streamId, readNumber)
    self.vehicleRewards = readMap(streamId, AK.readVehicleStream)
    self:run(connection)
end

function AKStateEvent:run(connection)
    if connection:getIsServer() and g_server == nil then
        AK.onStateReceived(self)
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

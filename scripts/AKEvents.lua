-- FS25_Auftragsketten - network events
--
-- AKStateEvent         server -> client   all chains (small: a few chains with up to 4 steps)
-- AKNotifyEvent        server -> client   a message for the players of one farm
-- AKRequestStateEvent  client -> server   "please send me the chains" (no payload)
--
-- Nothing a client sends changes a chain. Clients only display.

local AK = Auftragsketten

---------------------------------------------------------------------------------------------------
AKStateEvent = {}
local AKStateEvent_mt = Class(AKStateEvent, Event)
InitEventClass(AKStateEvent, "AKStateEvent")

function AKStateEvent.emptyNew()
    return Event.new(AKStateEvent_mt)
end

function AKStateEvent.new()
    local self = AKStateEvent.emptyNew()
    self.chains = {}
    for _, id in ipairs(AK.chainOrder) do
        local c = AK.chains[id]
        if c ~= nil then
            table.insert(self.chains, c)
        end
    end
    self.leaseConfirm = AK.cfg("leaseConfirm")
    self.bonusPercent = AK.cfg("bonusPercent")
    self.nonFieldMediumReward = AK.cfg("nonFieldMediumReward")
    self.nonFieldLargeReward = AK.cfg("nonFieldLargeReward")
    self.bonusMax = AK.cfg("bonusMax")
    self.rewardFloor = AK.cfg("rewardFloor")
    self.rewardFloorExp = AK.cfg("rewardFloorExp")
    self.rndGoodMin = AK.cfg("rndGoodMin")
    self.rndTopMin = AK.cfg("rndTopMin")
    self.factors = AK.factors
    self.vehicleRewards = AK.vehicleRewards
    return self
end

function AKStateEvent:writeStream(streamId, connection)
    streamWriteBool(streamId, self.leaseConfirm == true)
    streamWriteUInt8(streamId, math.max(0, math.min(255, math.floor(self.bonusPercent or 0))))
    streamWriteInt32(streamId, math.floor(self.nonFieldMediumReward or 0))
    streamWriteInt32(streamId, math.floor(self.nonFieldLargeReward or 0))
    streamWriteInt32(streamId, math.floor(self.bonusMax or 0))
    streamWriteFloat32(streamId, self.rewardFloor or 0)
    streamWriteFloat32(streamId, self.rewardFloorExp or 0)
    streamWriteFloat32(streamId, self.rndGoodMin or 0)
    streamWriteFloat32(streamId, self.rndTopMin or 0)
    streamWriteUInt16(streamId, #self.chains)
    for _, c in ipairs(self.chains) do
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
    local keys = {}
    for key, _ in pairs(self.factors or {}) do
        table.insert(keys, key)
    end
    streamWriteUInt16(streamId, #keys)
    for _, key in ipairs(keys) do
        streamWriteString(streamId, key)
        streamWriteFloat32(streamId, self.factors[key])
    end
    local vkeys = {}
    for key, _ in pairs(self.vehicleRewards or {}) do
        table.insert(vkeys, key)
    end
    streamWriteUInt16(streamId, #vkeys)
    for _, key in ipairs(vkeys) do
        streamWriteString(streamId, key)
        AK.writeVehicleStream(streamId, self.vehicleRewards[key])
    end
end

function AKStateEvent:readStream(streamId, connection)
    self.leaseConfirm = streamReadBool(streamId)
    self.bonusPercent = streamReadUInt8(streamId)
    self.nonFieldMediumReward = streamReadInt32(streamId)
    self.nonFieldLargeReward = streamReadInt32(streamId)
    self.bonusMax = streamReadInt32(streamId)
    self.rewardFloor = streamReadFloat32(streamId)
    self.rewardFloorExp = streamReadFloat32(streamId)
    self.rndGoodMin = streamReadFloat32(streamId)
    self.rndTopMin = streamReadFloat32(streamId)
    self.chains = {}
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
        table.insert(self.chains, c)
    end
    self.factors = {}
    local nf = streamReadUInt16(streamId)
    for _ = 1, nf do
        local key = streamReadString(streamId)
        self.factors[key] = streamReadFloat32(streamId)
    end
    self.vehicleRewards = {}
    local nv = streamReadUInt16(streamId)
    for _ = 1, nv do
        local key = streamReadString(streamId)
        self.vehicleRewards[key] = AK.readVehicleStream(streamId)
    end
    self:run(connection)
end

function AKStateEvent:run(connection)
    if connection ~= nil and connection:getIsServer() and g_server == nil then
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
    end
end

---------------------------------------------------------------------------------------------------
-- server helpers

function AK.markDirty()
    AK.dirty = true
end

function AK.broadcastState()
    AK.dirty = false
    if g_server ~= nil and g_currentMission ~= nil and g_currentMission.missionDynamicInfo ~= nil
        and g_currentMission.missionDynamicInfo.isMultiplayer then
        g_server:broadcastEvent(AKStateEvent.new())
    end
end

---message for the players of a farm (shown on every member's screen; on a listen server also local)
function AK.notify(farmId, key, a, b, c, d)
    if g_server == nil then
        return
    end
    if g_currentMission ~= nil and g_currentMission.missionDynamicInfo ~= nil
        and g_currentMission.missionDynamicInfo.isMultiplayer then
        g_server:broadcastEvent(AKNotifyEvent.new(farmId, key, a, b, c, d))
    end
    if g_client ~= nil and g_dedicatedServerInfo == nil then
        AK.showNotification(farmId, key, {a, b, c, d})
    end
end

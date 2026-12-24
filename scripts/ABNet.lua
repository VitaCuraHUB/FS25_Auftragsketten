-- FS25_Auftragsketten - Auftragsbuch: Stand, Wuensche, Antworten und Fristen zwischen Server und Mitspielern
--
-- ABStateEvent     Server -> Mitspieler   der ganze Stand (AK.book)
-- ABProgressEvent  Server -> Mitspieler   nur gelieferte Mengen, hoechstens einmal je Sekunde
-- ABActionEvent    Mitspieler -> Server   ein Wunsch; Hof und Recht bestimmt der Server aus der Verbindung
-- ABResultEvent    Server -> ein Spieler  die Antwort darauf, genau eine je Wunsch
-- ABDeadlineEvent  Server -> Mitspieler   neue Frist eines Spiel-Auftrags
--
-- Schreiben und Lesen laufen nur ueber AK.SCHEMA, damit die Reihenfolge auf beiden Seiten gleich ist.

local AK = Auftragsketten

AK.bookReceived = false     -- Mitspieler: der Stand des Servers ist da

---------------------------------------------------------------------------------------------------
-- Eintraege von Feldern mit Schluesseln (auch fuer ABSave.lua)
---------------------------------------------------------------------------------------------------

local function collect(map, depth, keys, out)
    local sorted = {}
    for key in pairs(map) do
        table.insert(sorted, key)
    end
    table.sort(sorted)
    for _, key in ipairs(sorted) do
        local path = {unpack(keys)}
        table.insert(path, key)
        if #path == depth then
            table.insert(out, {keys = path, value = map[key]})
        else
            collect(map[key], depth, path, out)
        end
    end
end

---alle Eintraege eines Felds mit keys als Liste {keys = {farmId, name}, value = ...}, nach Schluessel sortiert
function AK.listEntries(field, map)
    local out = {}
    collect(map or {}, #field.keys, {}, out)
    return out
end

---Gegenstueck zu AK.listEntries: einen Eintrag in die Tabelle setzen
function AK.putEntry(map, keys, value)
    for i = 1, #keys - 1 do
        map[keys[i]] = map[keys[i]] or {}
        map = map[keys[i]]
    end
    map[keys[#keys]] = value
end

---book.order steht weder im Netz noch in der Datei: ids werden aufsteigend vergeben, das ist die Anlage-Reihenfolge
function AK.rebuildOrder(book)
    book.order = {}
    for id in pairs(book.contracts) do
        table.insert(book.order, id)
    end
    table.sort(book.order)
end

local RANGES = {u8 = {0, 255}, u16 = {0, 65535}, i32 = {-2147483648, 2147483647}}

---ganze Zahl in den Grenzen ihres Typs; ein Wert ausserhalb wuerde sonst still zu einer anderen Zahl
function AK.toRange(typ, v)
    local range = RANGES[typ]
    return math.max(range[1], math.min(range[2], math.floor((v or 0) + 0.5)))
end

---------------------------------------------------------------------------------------------------
-- Felder schreiben und lesen
---------------------------------------------------------------------------------------------------

local WRITE = {
    u8 = function(streamId, v) streamWriteUInt8(streamId, AK.toRange("u8", v)) end,
    u16 = function(streamId, v) streamWriteUInt16(streamId, AK.toRange("u16", v)) end,
    i32 = function(streamId, v) streamWriteInt32(streamId, AK.toRange("i32", v)) end,
    f32 = function(streamId, v) streamWriteFloat32(streamId, v or 0) end,
    bool = function(streamId, v) streamWriteBool(streamId, v == true) end,
    str = function(streamId, v) streamWriteString(streamId, tostring(v or "")) end
}

local READ = {
    u8 = function(streamId) return streamReadUInt8(streamId) end,
    u16 = function(streamId) return streamReadUInt16(streamId) end,
    i32 = function(streamId) return streamReadInt32(streamId) end,
    f32 = function(streamId) return AK.cleanFloat(streamReadFloat32(streamId)) end,
    bool = function(streamId) return streamReadBool(streamId) end,
    str = function(streamId) return streamReadString(streamId) end
}

local writeFields, readFields

---ein Objekt des Spiels als Netz-Nummer; ohne Nummer (schon geloescht oder noch nicht angemeldet) wie nil
local function writeNode(streamId, object)
    local id = object ~= nil and NetworkUtil.getObjectId(object) or nil
    streamWriteBool(streamId, id ~= nil)
    if id ~= nil then
        NetworkUtil.writeNodeObjectId(streamId, id)
    end
end

local function readNodeId(streamId)
    return streamReadBool(streamId) and NetworkUtil.readNodeObjectId(streamId) or nil
end

local function writeValue(streamId, field, v)
    if field.typ == "node" then
        writeNode(streamId, v)
    elseif field.typ == "record" then
        streamWriteBool(streamId, v ~= nil)
        if v ~= nil then
            writeFields(streamId, v, AK.SCHEMA[field.of])
        end
    elseif field.typ == "list" then
        streamWriteUInt16(streamId, #(v or {}))
        for _, item in ipairs(v or {}) do
            writeFields(streamId, item, AK.SCHEMA[field.of])
        end
    else
        WRITE[field.typ](streamId, v)
    end
end

local function readRecord(streamId, schemaName)
    return AK.fillFields(readFields(streamId, AK.SCHEMA[schemaName]), schemaName)
end

local function readValue(streamId, field)
    if field.typ == "record" then
        return streamReadBool(streamId) and readRecord(streamId, field.of) or nil
    elseif field.typ == "list" then
        local list = {}
        for i = 1, streamReadUInt16(streamId) do
            list[i] = readRecord(streamId, field.of)
        end
        return list
    end
    return READ[field.typ](streamId)
end

---alle Felder der Liste, die ins Netz gehoeren
function writeFields(streamId, t, fields)
    for _, field in ipairs(fields) do
        if field.net and field.keys ~= nil then
            local entries = AK.listEntries(field, t[field.name])
            streamWriteUInt16(streamId, #entries)
            for _, entry in ipairs(entries) do
                for i, typ in ipairs(field.keys) do
                    WRITE[typ](streamId, entry.keys[i])
                end
                writeValue(streamId, field, entry.value)
            end
        elseif field.net then
            writeValue(streamId, field, t[field.name])
        end
    end
end

function readFields(streamId, fields)
    local t = {}
    for _, field in ipairs(fields) do
        if field.net and field.keys ~= nil then
            t[field.name] = {}
            for _ = 1, streamReadUInt16(streamId) do
                local keys = {}
                for i, typ in ipairs(field.keys) do
                    keys[i] = READ[typ](streamId)
                end
                AK.putEntry(t[field.name], keys, readValue(streamId, field))
            end
        elseif field.net and field.typ == "node" then
            -- der Auftrag kommt auf einem anderen Weg und evtl. spaeter: Nummer merken, resolveMissions holt ihn nach
            local id = readNodeId(streamId)
            t[field.name .. "Id"] = id
            t[field.name] = id ~= nil and NetworkUtil.getObject(id) or nil
        elseif field.net then
            t[field.name] = readValue(streamId, field)
        end
    end
    return t
end

---------------------------------------------------------------------------------------------------
-- Der ganze Stand
---------------------------------------------------------------------------------------------------

ABStateEvent = {}
local ABStateEvent_mt = Class(ABStateEvent, Event)
InitEventClass(ABStateEvent, "ABStateEvent")

function ABStateEvent.emptyNew()
    return Event.new(ABStateEvent_mt)
end

function ABStateEvent.new()
    return ABStateEvent.emptyNew()
end

function ABStateEvent:writeStream(streamId, connection)
    writeFields(streamId, AK.book, AK.SCHEMA.book)
end

function ABStateEvent:readStream(streamId, connection)
    if connection:getIsServer() then
        self.book = readRecord(streamId, "book")
        self:run(connection)
    end
end

function ABStateEvent:run(connection)
    if connection:getIsServer() and g_server == nil then
        AK.rebuildOrder(self.book)
        AK.book = self.book
        AK.bookReceived = true
        AKBookMenu.onDataChanged()
    end
end

---Mitspieler: Auftraege nachholen, die beim Empfang des Stands noch nicht da waren
local function resolveMissions()
    local found = false
    for _, c in pairs(AK.book.contracts) do
        for _, st in ipairs(c.steps) do
            if st.mission == nil and st.missionId ~= nil then
                st.mission = NetworkUtil.getObject(st.missionId)
                found = found or st.mission ~= nil
            end
        end
    end
    if found then
        AKBookMenu.onDataChanged()
    end
end

---------------------------------------------------------------------------------------------------
-- Gelieferte Mengen
---------------------------------------------------------------------------------------------------

local progress = {}     -- Server: id -> true, Menge seit dem letzten Versand geaendert

-- diese Felder eines Vertrags gehen mit, alles Weitere kommt mit dem ganzen Stand
local PROGRESS_FIELDS = {}
for _, field in ipairs(AK.SCHEMA.contract) do
    if field.name == "id" or field.name == "rev" or field.name == "delivery" or field.name == "parties" or field.name == "lot" or field.name == "toll" then
        table.insert(PROGRESS_FIELDS, field)
    end
end

ABProgressEvent = {}
local ABProgressEvent_mt = Class(ABProgressEvent, Event)
InitEventClass(ABProgressEvent, "ABProgressEvent")

function ABProgressEvent.emptyNew()
    return Event.new(ABProgressEvent_mt)
end

function ABProgressEvent.new(contracts)
    local self = ABProgressEvent.emptyNew()
    self.contracts = contracts
    return self
end

function ABProgressEvent:writeStream(streamId, connection)
    streamWriteUInt16(streamId, #self.contracts)
    for _, c in ipairs(self.contracts) do
        writeFields(streamId, c, PROGRESS_FIELDS)
    end
end

function ABProgressEvent:readStream(streamId, connection)
    if connection:getIsServer() then
        self.contracts = {}
        for i = 1, streamReadUInt16(streamId) do
            self.contracts[i] = readFields(streamId, PROGRESS_FIELDS)
        end
        self:run(connection)
    end
end

function ABProgressEvent:run(connection)
    if connection:getIsServer() and g_server == nil then
        for _, new in ipairs(self.contracts) do
            local c = AK.getContract(new.id)
            if c ~= nil then
                c.rev, c.delivery, c.parties, c.lot, c.toll = new.rev, new.delivery, new.parties, new.lot, new.toll
            end
        end
        AKBookMenu.onDataChanged()
    end
end

---Server: nur die gelieferte Menge hat sich geaendert (hoechstens einmal je Sekunde verschickt)
function AK.touchProgress(c)
    c.rev = (c.rev or 0) % 65535 + 1
    progress[c.id] = true
end

local function sendProgress()
    local contracts = {}
    for id in pairs(progress) do
        local c = AK.getContract(id)
        if c ~= nil then    -- inzwischen geschlossene stehen nicht mehr im Buch
            table.insert(contracts, c)
        end
    end
    progress = {}
    if #contracts > 0 then
        AK.broadcast(ABProgressEvent.new(contracts))
        if g_dedicatedServer == nil then
            AKBookMenu.onDataChanged()
        end
    end
end

---------------------------------------------------------------------------------------------------
-- Versand des Stands
---------------------------------------------------------------------------------------------------

local results = {}      -- Server: Antworten, die auf den naechsten Stand warten: {connection, event}

---Server: der Stand geht beim naechsten Takt an alle, hoechstens alle 0,5 s (AKMain.lua)
function AK.markDirty()
    AK.dirty = true
end

---Erst der Stand, dann die Antworten: wer "Angenommen" liest, hat den Vertrag schon unter Laufende
function AK.broadcastState()
    AK.dirty = false
    progress = {}
    AK.broadcast(AKStateEvent.new())
    AK.broadcast(ABStateEvent.new())
    local answers = results
    results = {}
    for _, r in ipairs(answers) do
        r.connection:sendEvent(r.event)
    end
    if g_dedicatedServer == nil then
        AKBookMenu.onDataChanged()
    end
end

---------------------------------------------------------------------------------------------------
-- Wuensche und Antworten
---------------------------------------------------------------------------------------------------

local function contractIdOf(key)
    return AK.toRange("i32", tonumber(string.match(key, "^c(%d+)$")))
end

---Server: connection = nil ist der Spieler an diesem PC. Gibt ok, textKey, args zurueck.
local function handleRequest(connection, farmId, playerName, action, key, arg)
    if not AK.savegameReady then
        return false, "akb_err_unknown"
    elseif farmId == nil or farmId == FarmManager.SPECTATOR_FARM_ID then
        return false, "akb_off_noFarm"
    elseif not g_currentMission:getHasPlayerPermission("manageContracts", connection, farmId) then
        return false, "akb_off_permission"
    end
    return AK.runBookAction(farmId, action, key, playerName, arg)
end

---wie handleRequest, ein Fehler im Ablauf wird zur Absage. Danach und nach jeder Zusage geht der Stand an alle.
local function answerRequest(...)
    local called, ok, textKey, args = pcall(handleRequest, ...)
    if not called then
        AK.log("Fehler beim Wunsch eines Spielers: %s", tostring(ok))
        ok, textKey, args = false, "akb_err_unknown", nil
    end
    if ok == true or not called then
        AK.markDirty()
    end
    return ok == true, textKey or (ok ~= true and "akb_err_unknown" or ""), args or {}
end

---Antwort an diesem PC zeigen
local function showResult(ok, textKey, args, contractId)
    local values = {}
    for i, v in ipairs(args) do
        values[i] = AK.argText(v)
    end
    AKBookMenu.onResult(ok, AK.text(textKey, unpack(values)), contractId)
end

ABResultEvent = {}
local ABResultEvent_mt = Class(ABResultEvent, Event)
InitEventClass(ABResultEvent, "ABResultEvent")

function ABResultEvent.emptyNew()
    return Event.new(ABResultEvent_mt)
end

function ABResultEvent.new(ok, textKey, args, contractId)
    local self = ABResultEvent.emptyNew()
    self.ok, self.textKey, self.args, self.contractId = ok, textKey, args, contractId
    return self
end

function ABResultEvent:writeStream(streamId, connection)
    streamWriteBool(streamId, self.ok)
    streamWriteString(streamId, self.textKey)
    streamWriteInt32(streamId, self.contractId)
    streamWriteUInt8(streamId, #self.args)
    for _, v in ipairs(self.args) do
        streamWriteString(streamId, tostring(v))
    end
end

function ABResultEvent:readStream(streamId, connection)
    if connection:getIsServer() then
        self.ok = streamReadBool(streamId)
        self.textKey = streamReadString(streamId)
        self.contractId = streamReadInt32(streamId)
        self.args = {}
        for i = 1, streamReadUInt8(streamId) do
            self.args[i] = streamReadString(streamId)
        end
        self:run(connection)
    end
end

function ABResultEvent:run(connection)
    if connection:getIsServer() and g_server == nil then
        showResult(self.ok, self.textKey, self.args, self.contractId)
    end
end

ABActionEvent = {}
local ABActionEvent_mt = Class(ABActionEvent, Event)
InitEventClass(ABActionEvent, "ABActionEvent")

function ABActionEvent.emptyNew()
    return Event.new(ABActionEvent_mt)
end

function ABActionEvent.new(action, key, arg)
    local self = ABActionEvent.emptyNew()
    self.action, self.key, self.arg = action, key, arg
    return self
end

function ABActionEvent:writeStream(streamId, connection)
    streamWriteString(streamId, self.action)
    streamWriteString(streamId, self.key)
    streamWriteUInt16(streamId, self.arg)
end

function ABActionEvent:readStream(streamId, connection)
    self.action = streamReadString(streamId)
    self.key = streamReadString(streamId)
    self.arg = streamReadUInt16(streamId)
    self:run(connection)
end

local REFUSAL_MS = 2000     -- so oft bekommt ein Spieler nach Absagen hoechstens den Stand

local refusedAt = setmetatable({}, {__mode = "k"})   -- Verbindung -> g_time des letzten Stands nach einer Absage

---Absage: wer abgelehnt wird, hatte wohl einen alten Stand. Nur er bekommt den neuen.
local function sendRefusal(connection, event)
    if refusedAt[connection] == nil or g_time - refusedAt[connection] >= REFUSAL_MS then
        refusedAt[connection] = g_time
        connection:sendEvent(ABStateEvent.new())
    end
    connection:sendEvent(event)
end

function ABActionEvent:run(connection)
    if g_server == nil or connection:getIsServer() then
        return
    end
    local ok, textKey, args = answerRequest(connection, AK.getConnectionFarmId(connection), AK.getPlayerName(connection) or "",
        self.action, self.key, self.arg)
    local event = ABResultEvent.new(ok, textKey, args, contractIdOf(self.key))
    if AK.dirty then
        table.insert(results, {connection = connection, event = event})     -- der Stand geht ohnehin gleich an alle
    else
        sendRefusal(connection, event)
    end
end

---Wunsch des Spielers an diesem PC. key = "c<id>", arg = Nummer des Schritts oder nil. Die Antwort kommt immer ueber AKBookMenu.onResult.
function AK.sendBookAction(action, key, arg)
    arg = AK.toRange("u16", arg)
    if g_server ~= nil then
        local ok, textKey, args = answerRequest(nil, g_currentMission:getFarmId(), g_currentMission.playerNickname or "", action, key, arg)
        AKBookMenu.onDataChanged()
        showResult(ok, textKey, args, contractIdOf(key))
    else
        g_client:getServerConnection():sendEvent(ABActionEvent.new(action, key, arg))
    end
end

---------------------------------------------------------------------------------------------------
-- Fristen
---------------------------------------------------------------------------------------------------

ABDeadlineEvent = {}
local ABDeadlineEvent_mt = Class(ABDeadlineEvent, Event)
InitEventClass(ABDeadlineEvent, "ABDeadlineEvent")

function ABDeadlineEvent.emptyNew()
    return Event.new(ABDeadlineEvent_mt)
end

function ABDeadlineEvent.new(mission)
    local self = ABDeadlineEvent.emptyNew()
    self.mission = mission
    self.endDay, self.endDayTime = mission.endDate.endDay, mission.endDate.endDayTime
    return self
end

function ABDeadlineEvent:writeStream(streamId, connection)
    writeNode(streamId, self.mission)
    streamWriteInt32(streamId, self.endDay)
    streamWriteInt32(streamId, self.endDayTime)
end

function ABDeadlineEvent:readStream(streamId, connection)
    if connection:getIsServer() then
        local id = readNodeId(streamId)
        self.mission = id ~= nil and NetworkUtil.getObject(id) or nil
        self.endDay = streamReadInt32(streamId)
        self.endDayTime = streamReadInt32(streamId)
        self:run(connection)
    end
end

function ABDeadlineEvent:run(connection)
    -- fehlt der Auftrag hier noch, bringt er seine Frist selbst mit
    if connection:getIsServer() and g_server == nil and self.mission ~= nil then
        self.mission:setEndDate(self.endDay, self.endDayTime)
    end
end

---Server: Frist eines Spiel-Auftrags an alle Mitspieler. Das Spiel schickt sie nur mit, wenn es den Auftrag dort anlegt.
function AK.sendDeadline(mission)
    if mission.endDate ~= nil and NetworkUtil.getObjectId(mission) ~= nil then
        AK.broadcast(ABDeadlineEvent.new(mission))
    end
end

---------------------------------------------------------------------------------------------------

AK.registerModule("Netz", {
    onPlayerJoined = function(connection)
        connection:sendEvent(ABStateEvent.new())
    end,
    onSecond = function()
        if g_server ~= nil then
            sendProgress()
        else
            resolveMissions()
        end
    end,
    onDeleteMap = function()
        progress, results = {}, {}
        AK.bookReceived = false
    end
})

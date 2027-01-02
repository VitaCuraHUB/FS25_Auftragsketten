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
    AK.special.sync()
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
-- "Besonderes": Eintraege, die kein Vertrag sind (Bauplan S8), und ihre Knoepfe
---------------------------------------------------------------------------------------------------
--
-- Jeder Anbieter meldet sich mit AK.special.register(name, {entries = function(farmId) -> {{key, revier, title, lines = {...},
-- buttons = {{id, text, confirm, options = {{id, text}}}}, image, leise}}, action = function(farmId, key, id, userId) -> ok, textKey}).
-- image: Dateipfad oder "xml:<xmlFilename>" (Bild der Maschine aus dem Shop dieses PCs). leise = keine Zeile auf "Heute".
-- tasten = n: die ersten n Knoepfe bekommen je eine eigene Taste, alle weiteren teilen sich eine. unter = zweite Zeile links.
-- Zeilen "\th\t<Kopf>\t<rechts>" und "\ts\t<Name>\t<Wert>\t<Stand>" werden Kopf- und Standzeilen, jeder Teil wird uebersetzt.
-- provider.rang: Platz in der Reihenfolge, kleiner zuerst. "!schluessel|Wert" = Text einer anderen Mod (AK.modText).
-- entries laeuft nur am Server (die Mitspieler bekommen das Ergebnis), Texte sind sprachneutral: "@schluessel|Wert",
-- "~WARE" = Name der Ware, "#1000" = Zahl, "$1000" = Geld, sonst wie es ist.

AK.special = {providers = {}, order = {}, cache = {}}
local S = AK.special

function S.register(name, provider)
    if S.providers[name] == nil then
        table.insert(S.order, name)
    end
    S.providers[name] = provider
end

---Bild eines Eintrags auf diesem PC; "xml:<xmlFilename>" kommt aus dem Shop. nil = kein Bild
function S.image(image)
    -- "bild:<kuerzel>:<name>": ein Bild der Mod, die den Eintrag anbietet (g_currentMission.hofBild[kuerzel])
    local kuerzel, name = string.match(image or "", "^bild:(%w+):([%w_]+)$")
    if kuerzel ~= nil then
        local anbieter = g_currentMission ~= nil and g_currentMission.hofBild or nil
        local fn = anbieter ~= nil and anbieter[kuerzel] or nil
        local ok, datei = pcall(function() return fn ~= nil and fn(name) or nil end)
        return ok and datei or nil
    end
    local xml = string.match(image or "", "^xml:(.+)$")
    if xml == nil then
        return image ~= nil and image ~= "" and image or nil
    end
    local item = g_storeManager ~= nil and g_storeManager:getItemByXMLFilename(xml) or nil
    return item ~= nil and item.imageFilename or nil
end

---uebersetzt einen sprachneutralen Wert beim Spieler
function S.text(v)
    v = tostring(v)
    local first, rest = string.sub(v, 1, 1), string.sub(v, 2)
    if first == "~" then
        local index = g_fillTypeManager:getFillTypeIndexByName(rest)
        return index ~= nil and g_fillTypeManager:getFillTypeTitleByIndex(index) or rest
    elseif first == "#" and tonumber(rest) ~= nil then
        return g_i18n:formatNumber(tonumber(rest), 0)
    elseif first == "@" then
        local key, values = nil, {}
        for part in string.gmatch(rest, "[^|]+") do
            if key == nil then
                key = part
            else
                table.insert(values, S.text(part))
            end
        end
        return AK.text(key or "", unpack(values))
    elseif AK.isModText(v) then
        return AK.modText(rest, S.text)
    end
    return AK.argText(v)
end

local broken = {}

---Eintraege der Anbieter fuer einen Hof; only = nur diese (nil = alle)
function S.collect(farmId, only, without)
    local list = {}
    for _, name in ipairs(S.order) do
        local skip = only ~= nil and not only[name] or without ~= nil and without[name]
        local ok, entries = true, nil
        if not skip then
            ok, entries = pcall(S.providers[name].entries, farmId)
        end
        if not ok then
            if not broken[name] then
                broken[name] = true
                AK.log("Fehler in den Eintraegen %s: %s", name, tostring(entries))
            end
            entries = nil
        end
        for _, e in ipairs(entries or {}) do
            table.insert(list, {provider = name, raw = tostring(e.key), key = "s:" .. name .. ":" .. tostring(e.key),
                revier = e.revier or "", title = e.title or "", image = e.image or "", lines = e.lines or {},
                buttons = e.buttons or {}, herds = e.herds or {}, leise = e.leise == true,
                rang = S.providers[name].rang, tasten = e.tasten or 0, unter = e.unter or ""})
        end
    end
    return list
end

-- Anbieter, deren Stand jeder PC selbst kennt (der Fund hat sein eigenes Netz-Ereignis)
local LOCAL = {fund = true}

---Eintraege fuer die Seite: am Server frisch, beim Mitspieler der letzte Stand, dazu die, die er selbst rechnet
function S.getEntries(farmId)
    if g_server ~= nil then
        return S.collect(farmId)
    end
    local list = S.collect(farmId, LOCAL)
    for _, e in ipairs(S.cache[farmId] or {}) do
        table.insert(list, e)
    end
    return list
end

---alle Knopf-Kennungen eines Eintrags in der Reihenfolge der Auswahl
function S.buttonIds(entry)
    local ids = {}
    for _, b in ipairs(entry.buttons or {}) do
        if b.options ~= nil and #b.options > 0 then
            for _, o in ipairs(b.options) do
                table.insert(ids, o.id)
            end
        else
            table.insert(ids, b.id)
        end
    end
    return ids
end

---Server: Knopf eines Eintrags. key "b:<Gruppe>" (Angebote) oder "s:<Anbieter>:<Schluessel>". Die Kennung muss zum Eintrag
---passen, wie er jetzt am Server steht.
function S.run(farmId, key, id, userId, playerName)
    local group = string.match(key, "^b:(.+)$")
    if group ~= nil then
        if id ~= "accept" or AK.hm == nil then
            return false, "akb_err_unknown"
        end
        return AK.hm.accept(farmId, group, playerName)
    end
    local name, raw = string.match(key, "^s:([^:]+):(.+)$")
    local provider = name ~= nil and S.providers[name] or nil
    if provider == nil then
        return false, "akb_err_gone"
    end
    for _, e in ipairs(S.collect(farmId)) do
        if e.provider == name and e.raw == raw then
            for _, allowed in ipairs(S.buttonIds(e)) do
                if id == allowed or (string.sub(allowed, 1, 5) == "name:" and string.sub(id, 1, #allowed + 1) == allowed .. ":") then
                    local ok, textKey = provider.action(farmId, raw, id, userId)
                    return ok == true, textKey or (ok == true and "ak_hm_ok" or "akb_err_unknown")
                end
            end
        end
    end
    return false, "akb_err_gone"
end

local function writeList(streamId, list, write)
    streamWriteUInt8(streamId, math.min(255, #list))
    for i = 1, math.min(255, #list) do
        write(list[i])
    end
end

local function readList(streamId, read)
    local list = {}
    for i = 1, streamReadUInt8(streamId) do
        list[i] = read()
    end
    return list
end

local function str(streamId, v)
    streamWriteString(streamId, tostring(v or ""))
end

---Mod-Dateien liegen auf jedem PC in einem anderen Ordner
local function convertImage(image, fnName)
    local xml = string.match(image, "^xml:(.+)$")
    if xml == nil then
        return image
    end
    local result = xml
    pcall(function()
        result = NetworkUtil[fnName](xml) or xml
    end)
    return "xml:" .. result
end

local function writeEntry(streamId, e)
    str(streamId, e.provider)
    str(streamId, e.raw)
    str(streamId, e.revier)
    str(streamId, e.title)
    str(streamId, convertImage(tostring(e.image or ""), "convertToNetworkFilename"))
    streamWriteBool(streamId, e.leise == true)
    streamWriteUInt8(streamId, e.rang ~= nil and math.max(0, math.min(254, math.floor(e.rang))) + 1 or 0)
    streamWriteUInt8(streamId, math.max(0, math.min(255, math.floor(e.tasten or 0))))
    str(streamId, e.unter)
    writeList(streamId, e.lines, function(line) str(streamId, line) end)
    writeList(streamId, e.buttons, function(b)
        str(streamId, b.id)
        str(streamId, b.text)
        str(streamId, b.confirm)
        writeList(streamId, b.options or {}, function(o)
            str(streamId, o.id)
            str(streamId, o.text)
        end)
    end)
    writeList(streamId, e.herds, function(h)
        str(streamId, h.name)
        str(streamId, h.kind)
    end)
end

local function readEntry(streamId)
    local function s() return streamReadString(streamId) end
    local e = {provider = s(), raw = s(), revier = s(), title = s(), image = s()}
    e.key = "s:" .. e.provider .. ":" .. e.raw
    e.image = convertImage(e.image, "convertFromNetworkFilename")
    e.leise = streamReadBool(streamId)
    local rang = streamReadUInt8(streamId)
    e.rang = rang > 0 and rang - 1 or nil
    e.tasten = streamReadUInt8(streamId)
    e.unter = s()
    e.lines = readList(streamId, s)
    e.buttons = readList(streamId, function()
        local b = {id = s(), text = s(), confirm = s()}
        b.confirm = b.confirm ~= "" and b.confirm or nil
        b.options = readList(streamId, function() return {id = s(), text = s()} end)
        return b
    end)
    e.herds = readList(streamId, function() return {name = s(), kind = s()} end)
    return e
end

ABSpecialStateEvent = {}
local ABSpecialStateEvent_mt = Class(ABSpecialStateEvent, Event)
InitEventClass(ABSpecialStateEvent, "ABSpecialStateEvent")

function ABSpecialStateEvent.emptyNew()
    return Event.new(ABSpecialStateEvent_mt)
end

---farms[farmId] = Eintraege
function ABSpecialStateEvent.new(farms)
    local self = ABSpecialStateEvent.emptyNew()
    self.farms = farms
    return self
end

function ABSpecialStateEvent:writeStream(streamId, connection)
    local ids = {}
    for farmId in pairs(self.farms) do
        table.insert(ids, farmId)
    end
    table.sort(ids)
    writeList(streamId, ids, function(farmId)
        streamWriteUInt8(streamId, farmId)
        writeList(streamId, self.farms[farmId], function(e) writeEntry(streamId, e) end)
    end)
end

function ABSpecialStateEvent:readStream(streamId, connection)
    if connection:getIsServer() then
        self.farms = {}
        for _ = 1, streamReadUInt8(streamId) do
            local farmId = streamReadUInt8(streamId)
            self.farms[farmId] = readList(streamId, function() return readEntry(streamId) end)
        end
        self:run(connection)
    end
end

function ABSpecialStateEvent:run(connection)
    if connection:getIsServer() and g_server == nil then
        S.cache = self.farms
        AKBookMenu.onDataChanged()
    end
end

local lastSignature = ""

local function signatureOf(farms)
    local parts = {}
    local ids = {}
    for farmId in pairs(farms) do
        table.insert(ids, farmId)
    end
    table.sort(ids)
    for _, farmId in ipairs(ids) do
        table.insert(parts, farmId)
        for _, e in ipairs(farms[farmId]) do
            table.insert(parts, table.concat({e.key, tostring(e.revier), tostring(e.title), tostring(e.image),
                tostring(e.leise), tostring(e.rang), tostring(e.tasten), tostring(e.unter)}, "\1"))
            table.insert(parts, table.concat(e.lines, "\1"))
            for _, b in ipairs(e.buttons) do
                table.insert(parts, table.concat({"b", tostring(b.id), tostring(b.text), tostring(b.confirm)}, "\1"))
                for _, o in ipairs(b.options or {}) do
                    table.insert(parts, table.concat({"o", tostring(o.id), tostring(o.text)}, "\1"))
                end
            end
            for _, h in ipairs(e.herds) do
                table.insert(parts, table.concat({"h", tostring(h.name), tostring(h.kind)}, "\1"))
            end
        end
    end
    return table.concat(parts, "\2")
end

---Server: hat sich etwas geaendert, geht der neue Stand an alle
function S.sync()
    if g_server == nil or AK.hm == nil then
        return
    end
    local farms = {}
    for _, farmId in ipairs(AK.hm.farms()) do
        local list = S.collect(farmId, nil, LOCAL)
        if #list > 0 then
            farms[farmId] = list
        end
    end
    local signature = signatureOf(farms)
    if signature ~= lastSignature then
        lastSignature = signature
        S.cache = farms
        AK.broadcast(ABSpecialStateEvent.new(farms))
        if g_dedicatedServer == nil then
            AKBookMenu.onDataChanged()
        end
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

---wie handleRequest, fuer einen Knopf unter "Besonderes"
local function handleSpecial(connection, farmId, playerName, key, id)
    if not AK.savegameReady then
        return false, "akb_err_unknown"
    elseif farmId == nil or farmId == FarmManager.SPECTATOR_FARM_ID then
        return false, "akb_off_noFarm"
    elseif not g_currentMission:getHasPlayerPermission("manageContracts", connection, farmId) then
        return false, "akb_off_permission"
    end
    local userId = g_currentMission.playerUserId
    if connection ~= nil then
        local ok, user = pcall(function() return g_currentMission.userManager:getUserByConnection(connection):getId() end)
        userId = ok and user or nil
    end
    return S.run(farmId, key, id, userId, playerName)
end

---wie handleRequest, ein Fehler im Ablauf wird zur Absage. Danach und nach jeder Zusage geht der Stand an alle.
local function answerRequest(handler, ...)
    local called, ok, textKey, args = pcall(handler, ...)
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
    -- "!..." = Text einer anderen Mod, mit den Werten schon im Schluessel
    local text = AK.isModText(textKey) and AK.special.text(textKey) or AK.text(textKey, unpack(values))
    AKBookMenu.onResult(ok, text, contractId)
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
    local ok, textKey, args = answerRequest(handleRequest, connection, AK.getConnectionFarmId(connection),
        AK.getPlayerName(connection) or "", self.action, self.key, self.arg)
    local event = ABResultEvent.new(ok, textKey, args, contractIdOf(self.key))
    if AK.dirty then
        table.insert(results, {connection = connection, event = event})     -- der Stand geht ohnehin gleich an alle
    else
        sendRefusal(connection, event)
    end
end

ABSpecialActionEvent = {}
local ABSpecialActionEvent_mt = Class(ABSpecialActionEvent, Event)
InitEventClass(ABSpecialActionEvent, "ABSpecialActionEvent")

function ABSpecialActionEvent.emptyNew()
    return Event.new(ABSpecialActionEvent_mt)
end

function ABSpecialActionEvent.new(key, id)
    local self = ABSpecialActionEvent.emptyNew()
    self.key, self.id = key, id
    return self
end

function ABSpecialActionEvent:writeStream(streamId, connection)
    streamWriteString(streamId, self.key)
    streamWriteString(streamId, self.id)
end

function ABSpecialActionEvent:readStream(streamId, connection)
    self.key = streamReadString(streamId)
    self.id = streamReadString(streamId)
    self:run(connection)
end

function ABSpecialActionEvent:run(connection)
    if g_server == nil or connection:getIsServer() then
        return
    end
    local ok, textKey, args = answerRequest(handleSpecial, connection, AK.getConnectionFarmId(connection),
        AK.getPlayerName(connection) or "", self.key, self.id)
    local event = ABResultEvent.new(ok, textKey, args, 0)
    if AK.dirty then
        table.insert(results, {connection = connection, event = event})
    else
        sendRefusal(connection, event)
    end
end

local function sendSpecial(key, id)
    if g_server ~= nil then
        local ok, textKey, args = answerRequest(handleSpecial, nil, g_currentMission:getFarmId(),
            g_currentMission.playerNickname or "", key, id)
        S.sync()
        AKBookMenu.onDataChanged()
        showResult(ok, textKey, args, 0)
    else
        g_client:getServerConnection():sendEvent(ABSpecialActionEvent.new(key, id))
    end
end

---Frage zum Namen: aus dem Knopftext, ausser bei den Herden (und wenn der Knopf nicht mehr da ist)
local function namePrompt(key, id)
    local name = string.match(key, "^s:([^:]+):")
    if name ~= nil and name ~= "stall" then
        for _, e in ipairs(S.getEntries(g_currentMission:getFarmId())) do
            for _, b in ipairs(e.key == key and e.buttons or {}) do
                if b.id == id then
                    return S.text(b.text)
                end
                for _, o in ipairs(b.options or {}) do
                    if o.id == id then
                        return S.text(o.text)
                    end
                end
            end
        end
    end
    return AK.text("ak_hm_name_prompt")
end

---Knopf unter "Besonderes". id = die Kennung, wie sie beim Aufbau der Seite dastand; gilt sie nicht mehr, sagt der
---Server ab. "name:..." fragt erst nach dem neuen Namen, leer = der naechste aus der Liste
function S.send(key, id)
    if key == "s:ui:fold" then      -- nur die Anzeige an diesem PC
        AK.specialShowAll = not AK.specialShowAll
        AKBookMenu.onResult(true, "", 0)
        return
    end
    id = tostring(id)
    if string.sub(id, 1, 5) == "name:" and TextInputDialog ~= nil and TextInputDialog.show ~= nil then
        local prompt = namePrompt(key, id)
        local ok = pcall(TextInputDialog.show, function(text, confirmed)
            if confirmed then
                sendSpecial(key, id .. ":" .. tostring(text or ""))
            end
        end, nil, "", prompt, prompt, 24, AK.text("ak_hm_name_ok"))
        if ok then
            AKBookMenu.onResult(true, "", 0)    -- die Frage steht noch offen, nichts ist unterwegs
            return
        end
    end
    sendSpecial(key, id)
end

---Wunsch des Spielers an diesem PC. key = "c<id>", arg = Nummer des Schritts oder nil; bei "Besonderes" (key "b:", "s:")
---die Kennung der Wahl. Die Antwort kommt immer ueber AKBookMenu.onResult.
function AK.sendBookAction(action, key, arg)
    if string.match(key, "^[bs]:") then
        S.send(key, arg)
        return
    end
    arg = AK.toRange("u16", arg)
    if g_server ~= nil then
        local ok, textKey, args = answerRequest(handleRequest, nil, g_currentMission:getFarmId(),
            g_currentMission.playerNickname or "", action, key, arg)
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

local syncWait = 0

AK.registerModule("Netz", {
    onPlayerJoined = function(connection)
        connection:sendEvent(ABStateEvent.new())
        if next(S.cache) ~= nil then
            connection:sendEvent(ABSpecialStateEvent.new(S.cache))
        end
    end,
    onSecond = function()
        if g_server ~= nil then
            sendProgress()
            syncWait = syncWait - 1
            if syncWait <= 0 then
                syncWait = 2
                S.sync()
            end
        else
            resolveMissions()
        end
    end,
    onDeleteMap = function()
        progress, results = {}, {}
        lastSignature, S.cache = "", {}
        AK.bookReceived = false
    end
})

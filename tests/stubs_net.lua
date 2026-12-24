-- Netz-Nachbau: getippte Datenstroeme, mehrere Mitspieler, Objekt-Nummern, Rechte
--
--   local anna = T.join("Anna", {farmId = 1, rights = true})    neuer Mitspieler, T.leave(anna) trennt ihn
--   anna.toClient                  Verbindung, wie der Server sie sieht (sendEvent legt ein Paket in anna.inbox)
--   T.receive(anna)                Anna liest alle Pakete; gibt die Namen der Ereignisse zurueck
--   T.at(anna, function() ... end) laeuft auf Annas PC: g_server == nil, eigenes AK.book, eigene Meldungen
--   T.sendRaw(anna, event)         Anna schickt ein beliebiges Ereignis an den Server (auch gefaelschte)
--   T.registerObject(obj)          Objekt bekommt eine Netz-Nummer; anna.objects[id] = Annas Kopie davon
--
-- Schreibt eine Seite etwas anderes, als die andere liest, bricht der Test ab. Stroeme mit einer Zahl als Nummer nutzen
-- weiter die einfache Warteschlange T.stream aus stubs.lua.

---Zahl so, wie sie nach 32 Bit Kommazahl aussieht
function T.f32(v)
    if v == 0 or v ~= v or v == math.huge or v == -math.huge then return v end
    local m, e = math.frexp(v)
    return math.ldexp(math.floor(m * 16777216 + 0.5) / 16777216, e)
end

local function wrap(v, lo, size)
    if v ~= math.floor(v) then error("Kommazahl in einem Feld fuer ganze Zahlen: " .. tostring(v)) end
    return (v - lo) % size + lo      -- wie das Spiel: ein zu grosser Wert laeuft still ueber
end

local TYPES = {
    Bool = {bytes = 1, conv = function(v) assert(type(v) == "boolean", "kein bool") return v end},
    UInt8 = {bytes = 1, conv = function(v) return wrap(v, 0, 256) end},
    UInt16 = {bytes = 2, conv = function(v) return wrap(v, 0, 65536) end},
    Int32 = {bytes = 4, conv = function(v) return wrap(v, -2147483648, 4294967296) end},
    Float32 = {bytes = 4, conv = T.f32},
    String = {bytes = 2, conv = function(v) assert(type(v) == "string", "kein Text: " .. type(v)) return v end}
}

function T.newStream() return {pos = 1, bytes = 0} end

for typ, t in pairs(TYPES) do
    local oldWrite, oldRead = _G["streamWrite" .. typ], _G["streamRead" .. typ]
    _G["streamWrite" .. typ] = function(stream, v)
        if type(stream) ~= "table" then return oldWrite(stream, v) end
        if v == nil then error("nil im Strom") end
        v = t.conv(v)
        table.insert(stream, {typ, v})
        stream.bytes = stream.bytes + t.bytes + (typ == "String" and #v or 0)
    end
    _G["streamRead" .. typ] = function(stream)
        if type(stream) ~= "table" then return oldRead(stream) end
        local item = stream[stream.pos]
        if item == nil then error("Strom zu Ende, gelesen wird " .. typ) end
        if item[1] ~= typ then error(string.format("Stelle %d: geschrieben %s, gelesen %s", stream.pos, item[1], typ)) end
        stream.pos = stream.pos + 1
        return item[2]
    end
end

-- Objekt-Nummern
T.objectIds, T.serverObjects = {}, {}
local current = nil     -- der Mitspieler, auf dessen PC gerade gerechnet wird; nil = Server
local nextObjectId = 1
function T.registerObject(obj)
    T.objectIds[obj] = nextObjectId
    T.serverObjects[nextObjectId] = obj
    nextObjectId = nextObjectId + 1
    return nextObjectId - 1
end
NetworkUtil = {
    getObjectId = function(obj) return T.objectIds[obj] end,
    getObject = function(id) return (current ~= nil and current.objects or T.serverObjects)[id] end,
    writeNodeObjectId = function(stream, id) streamWriteInt32(stream, id) end,
    readNodeObjectId = function(stream) return streamReadInt32(stream) end
}

-- Mitspieler
T.clients = {}
local WORLD = {"book", "settings", "client", "bookReceived", "factors", "vehicleRewards", "chains", "chainOrder", "keyIndex"}

local function send(inbox, conn, event)
    local stream = T.newStream()
    event:writeStream(stream, conn)
    table.insert(inbox, {cls = getmetatable(event).__index, stream = stream})
end

function T.join(name, user)
    local c = {name = name, inbox = {}, objects = {}, notifications = {}, farmId = user.farmId or 0, rights = user.rights, admin = user.admin}
    c.world = {book = Auftragsketten.newBook(), client = {received = false, lastRequest = 0}, factors = {}, vehicleRewards = {}, chains = {},
        chainOrder = {}, keyIndex = {}, bookReceived = false}
    c.toClient = {getIsServer = function() return false end, sendEvent = function(conn, event)
        if c.gone then return end      -- wie das Spiel: an eine getrennte Verbindung geht nichts
        send(c.inbox, conn, event)
    end}
    c.toServer = {getIsServer = function() return true end, sendEvent = function(_, event) T.sendRaw(c, event) end}
    T.users[c.toClient] = name
    table.insert(T.clients, c)
    return c
end

function T.leave(c)
    c.gone = true
    T.users[c.toClient] = nil
    table.removeElement(T.clients, c)
end

function T.at(c, func)
    local AK = Auftragsketten
    local saved = {}
    for _, name in ipairs(WORLD) do saved[name] = AK[name]; AK[name] = c.world[name] end
    local server, client, dedicated, farmId, notifications = g_server, g_client, g_dedicatedServer, g_currentMission.farmId, T.notifications
    g_server, g_client, g_dedicatedServer = nil, {getServerConnection = function() return c.toServer end}, nil
    g_currentMission.farmId, T.notifications, current = c.farmId, c.notifications, c
    local ok, err = pcall(func)
    for _, name in ipairs(WORLD) do c.world[name] = AK[name]; AK[name] = saved[name] end
    g_server, g_client, g_dedicatedServer = server, client, dedicated
    g_currentMission.farmId, T.notifications, current = farmId, notifications, nil
    if not ok then error(err, 0) end
end

local CLASSES = {"ABStateEvent", "ABProgressEvent", "ABActionEvent", "ABResultEvent", "ABDeadlineEvent", "AKStateEvent", "AKNotifyEvent",
    "AKRequestStateEvent"}
local function nameOf(cls)
    for _, name in ipairs(CLASSES) do if _G[name] == cls then return name end end
end

---ein Paket lesen; am Ziel darf nichts uebrig bleiben, ausser der Empfaenger lehnt das Ereignis ganz ab
local function read(packet, conn)
    packet.cls.emptyNew():readStream(packet.stream, conn)
    if packet.stream.pos ~= #packet.stream + 1 and packet.stream.pos ~= 1 then
        error(nameOf(packet.cls) .. ": Rest im Strom")
    end
end

function T.receive(c)
    local names, bytes = {}, 0
    local inbox = c.inbox
    c.inbox = {}
    T.at(c, function()
        for _, packet in ipairs(inbox) do
            table.insert(names, nameOf(packet.cls))
            bytes = bytes + packet.stream.bytes
            read(packet, c.toServer)
        end
    end)
    return names, bytes
end

---Ereignis eines Mitspielers kommt am Server an, egal auf welchem PC es entstand
function T.sendRaw(c, event)
    local inbox = {}
    send(inbox, c.toServer, event)
    local onClient = g_server == nil
    if onClient then
        table.insert(T.serverInbox, {packet = inbox[1], from = c})
    else
        read(inbox[1], c.toClient)
    end
end

---Server liest, was die Mitspieler geschickt haben
T.serverInbox = {}
function T.serverReceive()
    local inbox = T.serverInbox
    T.serverInbox = {}
    for _, m in ipairs(inbox) do
        if not m.from.gone then read(m.packet, m.from.toClient) end
    end
end

local oldBroadcast = g_server.broadcastEvent
function g_server:broadcastEvent(event)
    oldBroadcast(self, event)
    for _, c in ipairs(T.clients) do c.toClient:sendEvent(event) end
end

-- Benutzer, Hoefe, Rechte (wie FSBaseMission.getHasPlayerPermission am Server)
local function clientOf(conn)
    for _, c in ipairs(T.clients) do if c.toClient == conn then return c end end
end
local oldGetUser = g_currentMission.userManager.getUserByConnection
g_currentMission.userManager.getUserByConnection = function(self, conn)
    local user, c = oldGetUser(self, conn), clientOf(conn)
    if user ~= nil and c ~= nil then user.getId = function() return c end end
    return user
end
g_farmManager = g_farmManager or {}
g_farmManager.getFarmByUserId = function(_, c) return {farmId = c.farmId} end
function g_currentMission:getHasPlayerPermission(permission, conn, farmId)
    if conn == nil then return T.localRights ~= false end
    local c = clientOf(conn)
    return c ~= nil and (c.admin == true or (permission == "manageContracts" and c.farmId == farmId and c.rights == true))
end

function copyFile(from, to) T.files[to] = T.files[from] end

-- Zufallsdaten nach AK.SCHEMA -------------------------------------------------------------------------------------------

local TEXTS = {"", "Müller & Söhne", "<a href=\"x\">'", "a|b|@akb_month_3|$5", "WHEAT", "npc:HANS", string.rep("lang ", 60), "100 %"}
local LIMITS = {u8 = {0, 255}, u16 = {0, 65535}, i32 = {-2147483648, 2147483647}}

function T.randomValue(typ)
    if typ == "str" then return TEXTS[math.random(#TEXTS)] end
    if typ == "bool" then return math.random(2) == 1 end
    if typ == "f32" then return ({0, 0.1, 12.5, 98765.43, -3.25, 1000000})[math.random(6)] end
    local lo, hi = LIMITS[typ][1], LIMITS[typ][2]
    local dice = math.random(4)
    return dice == 1 and lo or dice == 2 and hi or math.random(0, 200)
end

---zufaelliger Datensatz; fix(schemaName, datensatz) kann danach Werte festlegen
function T.randomRecord(schemaName, fix)
    local t = {}
    local function one(field)
        if field.typ == "record" then return T.randomRecord(field.of, fix) end
        if field.typ == "list" then
            local list = {}
            for i = 1, math.random(0, 4) do list[i] = T.randomRecord(field.of, fix) end
            return list
        end
        return T.randomValue(field.typ)
    end
    for _, field in ipairs(Auftragsketten.SCHEMA[schemaName]) do
        if field.keys ~= nil then
            t[field.name] = {}
            for _ = 1, math.random(0, 5) do
                local keys = {}
                for i, typ in ipairs(field.keys) do keys[i] = T.randomValue(typ) end
                Auftragsketten.putEntry(t[field.name], keys, one(field))
            end
        elseif field.typ == "node" then
            if math.random(2) == 1 then
                t[field.name] = {}
                T.registerObject(t[field.name])
            end
        elseif field.typ ~= "record" or math.random(2) == 1 then
            t[field.name] = one(field)
        end
    end
    if fix ~= nil then fix(schemaName, t) end
    return t
end

local EMPTY = {u8 = 0, u16 = 0, i32 = 0, f32 = 0, bool = false, str = ""}

---erster Unterschied zwischen dem Original a und der Kopie b als Pfad, sonst nil. way = "net" oder "save":
---Felder ohne diesen Weg muessen in der Kopie leer sein. sameNode(objA, objB) vergleicht Spiel-Objekte.
function T.difference(a, b, schemaName, way, sameNode, path)
    path = path or schemaName
    local function one(field, x, y, p)
        if field.typ == "record" then
            if (x == nil) ~= (y == nil) then return p .. " (nil)" end
            return x ~= nil and T.difference(x, y, field.of, way, sameNode, p) or nil
        elseif field.typ == "list" then
            if #x ~= #y then return p .. " (Anzahl)" end
            for i in ipairs(x) do
                local d = T.difference(x[i], y[i], field.of, way, sameNode, p .. "[" .. i .. "]")
                if d ~= nil then return d end
            end
        elseif field.typ == "f32" then
            if type(y) ~= "number" or math.abs(x - y) > math.max(1e-6, math.abs(x) * 1e-6) then return p end
        elseif field.typ == "node" then
            if not sameNode(x, y) then return p end
        elseif x ~= y then
            return string.format("%s (%s ~= %s)", p, tostring(x), tostring(y))
        end
    end
    for _, field in ipairs(Auftragsketten.SCHEMA[schemaName]) do
        local x, y, p = a[field.name], b[field.name], path .. "." .. field.name
        if not field[way] then
            if field.keys ~= nil or field.typ == "list" then
                if y == nil or next(y) ~= nil then return p .. " (nicht leer)" end
            elseif field.typ ~= "node" and field.name ~= "rev" and y ~= EMPTY[field.typ] and field.name ~= "nextId" then
                return p .. " (nicht leer)"
            end
        elseif field.keys ~= nil then
            local ex, ey = Auftragsketten.listEntries(field, x), Auftragsketten.listEntries(field, y)
            if #ex ~= #ey then return p .. " (Anzahl)" end
            for i, e in ipairs(ex) do
                for k, key in ipairs(e.keys) do if key ~= ey[i].keys[k] then return p .. " (Schluessel)" end end
                local d = one(field, e.value, ey[i].value, p .. "{" .. table.concat(e.keys, ",") .. "}")
                if d ~= nil then return d end
            end
        else
            local d = one(field, x, y, p)
            if d ~= nil then return d end
        end
    end
end

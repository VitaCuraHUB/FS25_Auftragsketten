-- FS25_Auftragsketten - Auftragsbuch: Spielstand (auftragsbuch.xml, Version 2)
--
-- Das Buch steht unter auftragsketten.book, Felder nach AK.SCHEMA. In dieselbe Datei kommen die Zufallsfaktoren und
-- Fahrzeug-Belohnungen der Einzelauftraege, mit denselben Pfaden wie in der alten auftragsketten.xml (Version 1).
-- Darum heisst das Wurzelelement weiter "auftragsketten": AK.saveVehicles und AK.loadVehicles nutzen feste Pfade.
-- Die alte Datei wird nur gelesen, und nur solange es noch keine neue gibt.

local AK = Auftragsketten

local FILE = "auftragsbuch.xml"
local OLD_FILE = AK.SAVE_FILENAME
local DAMAGED_FILE = "auftragsbuch_beschaedigt.xml"     -- Kopie im Einstellungsordner der Mod, wenn Vertraege wegfallen
local VERSION = 2
local ROOT = "auftragsketten"

AK.loadFailed = false   -- true: das Buch ist nicht sicher geladen, AKMain.lua speichert es dann nicht

---------------------------------------------------------------------------------------------------
-- Eigene Knoten der Module: auftragsketten.<name>
---------------------------------------------------------------------------------------------------

AK.saveNodes = {}       -- {name, node} in der Reihenfolge der Anmeldung

---node = {save = function(xmlFile, key), load = function(xmlFile, key), clear = function(farmId)}
---save und load laufen nach dem Buch (load nur, wenn der Knoten in der Datei steht). clear(farmId) raeumt einen
---geloeschten Hof weg, clear() ohne Hof alles (vor dem Laden und beim Kartenwechsel). Alte Fassungen ueberlesen die Knoten.
function AK.registerSaveNode(name, node)
    table.insert(AK.saveNodes, {name = name, node = node})
end

local function callNodes(fnName, ...)
    for _, entry in ipairs(AK.saveNodes) do
        if entry.node[fnName] ~= nil then
            local ok, err = pcall(entry.node[fnName], ...)
            if not ok then
                AK.log("Warnung: Knoten %s, %s: %s", entry.name, fnName, tostring(err))
            end
        end
    end
end

---------------------------------------------------------------------------------------------------
-- Felder schreiben und lesen
---------------------------------------------------------------------------------------------------

local WRITE = {
    u8 = function(xml, path, v) setXMLInt(xml, path, AK.toRange("u8", v)) end,
    u16 = function(xml, path, v) setXMLInt(xml, path, AK.toRange("u16", v)) end,
    i32 = function(xml, path, v) setXMLInt(xml, path, AK.toRange("i32", v)) end,
    f32 = function(xml, path, v) setXMLFloat(xml, path, v or 0) end,
    bool = function(xml, path, v) setXMLBool(xml, path, v == true) end,
    str = function(xml, path, v) setXMLString(xml, path, tostring(v or "")) end
}

local READ = {
    u8 = function(xml, path) return AK.toRange("u8", getXMLInt(xml, path)) end,
    u16 = function(xml, path) return AK.toRange("u16", getXMLInt(xml, path)) end,
    i32 = function(xml, path) return AK.toRange("i32", getXMLInt(xml, path)) end,
    f32 = function(xml, path) return AK.cleanFloat(getXMLFloat(xml, path) or 0) end,
    bool = function(xml, path) return getXMLBool(xml, path) == true end,
    str = function(xml, path) return getXMLString(xml, path) or "" end
}

local saveFields, loadFields

---Einzelwerte stehen als Attribut, record als Element, list als nummerierte Elemente
local function saveValue(xml, path, name, field, v)
    if field.typ == "record" then
        if v ~= nil then
            saveFields(xml, path .. "." .. name, v, field.of)
        end
    elseif field.typ == "list" then
        for i, item in ipairs(v or {}) do
            saveFields(xml, string.format("%s.%s(%d)", path, name, i - 1), item, field.of)
        end
    else
        WRITE[field.typ](xml, path .. "#" .. name, v)
    end
end

---ruft func(pfad) fuer path(0), path(1) ... solange es das Element gibt
local function eachElement(xml, path, func)
    local i = 0
    while hasXMLProperty(xml, string.format("%s(%d)", path, i)) do
        func(string.format("%s(%d)", path, i))
        i = i + 1
    end
end

local function loadValue(xml, path, name, field)
    if field.typ == "record" then
        local element = path .. "." .. name
        return hasXMLProperty(xml, element) and loadFields(xml, element, field.of) or nil
    elseif field.typ == "list" then
        local list = {}
        eachElement(xml, path .. "." .. name, function(element)
            table.insert(list, loadFields(xml, element, field.of))
        end)
        return list
    end
    return READ[field.typ](xml, path .. "#" .. name)
end

---Felder mit Schluesseln: je Eintrag ein Element mit #key1, #key2 und dem Wert unter "value"
function saveFields(xml, path, t, schemaName)
    for _, field in ipairs(AK.SCHEMA[schemaName]) do
        if field.save and field.keys ~= nil then
            for n, entry in ipairs(AK.listEntries(field, t[field.name])) do
                local element = string.format("%s.%s(%d)", path, field.name, n - 1)
                for i, typ in ipairs(field.keys) do
                    WRITE[typ](xml, element .. "#key" .. i, entry.keys[i])
                end
                saveValue(xml, element, "value", field, entry.value)
            end
        elseif field.save then
            saveValue(xml, path, field.name, field, t[field.name])
        end
    end
end

function loadFields(xml, path, schemaName)
    local t = {}
    for _, field in ipairs(AK.SCHEMA[schemaName]) do
        if field.save and field.keys ~= nil then
            t[field.name] = {}
            eachElement(xml, path .. "." .. field.name, function(element)
                local keys = {}
                for i, typ in ipairs(field.keys) do
                    keys[i] = READ[typ](xml, element .. "#key" .. i)
                end
                AK.putEntry(t[field.name], keys, loadValue(xml, element, "value", field))
            end)
        elseif field.save then
            t[field.name] = loadValue(xml, path, field.name, field)
        end
    end
    return AK.fillFields(t, schemaName)
end

---------------------------------------------------------------------------------------------------
-- Pruefung: ein halb gelesenes Buch darf nie das ganze ersetzen. Ein einzelner beschaedigter Vertrag faellt dagegen weg.
---------------------------------------------------------------------------------------------------

local function set(list)
    local s = {}
    for _, v in ipairs(list) do
        s[v] = true
    end
    return s
end

local KINDS = set(AK.KINDS)
local STATES = set({"offer", "active", "done", "ended", "missed", "cancelled"})
local STEP_STATES = set({"pending", "ready", "queued", "running", "finished", "paid", "skipped", "missed", "failed"})

---nil = der Vertrag ist in Ordnung, sonst was nicht stimmt
local function findDamage(c)
    if not KINDS[c.kind] or not STATES[c.state] then
        return string.format("Art '%s', Zustand '%s'", c.kind, c.state)
    end
    for i, st in ipairs(c.steps) do
        if not STEP_STATES[st.state] then
            return string.format("Schritt %d, Zustand '%s'", i, st.state)
        end
    end
    return nil
end

---beschaedigte Vertraege aus dem gelesenen Buch nehmen; Rueckgabe: ihre Anzahl
local function dropDamaged(book)
    local count = 0
    local function isDamaged(c, damage, label)
        if damage ~= nil then
            count = count + 1
            AK.log("FEHLER: %s %d ist beschaedigt und faellt weg (%s)", label, c.id, damage)
        end
        return damage ~= nil
    end
    for id, c in pairs(book.contracts) do
        if isDamaged(c, c.id ~= id and "Nummer " .. id or findDamage(c), "Vertrag") then
            book.contracts[id] = nil
        end
    end
    for _, list in pairs(book.history) do
        for i = #list, 1, -1 do
            if isDamaged(list[i], findDamage(list[i]), "Erledigter Vertrag") then
                table.remove(list, i)
            end
        end
    end
    return count
end

local function countContracts(book)
    local active, closed = 0, 0
    for _ in pairs(book.contracts) do
        active = active + 1
    end
    for _, list in pairs(book.history) do
        closed = closed + #list
    end
    return active, closed
end

---------------------------------------------------------------------------------------------------
-- Datei schreiben
---------------------------------------------------------------------------------------------------

local function writeFile(xml)
    setXMLInt(xml, ROOT .. "#version", VERSION)
    setXMLFloat(xml, ROOT .. "#largeCooldownUntil", AK.largeCooldownUntil or 0)
    -- Gegenprobe beim Laden
    local active, closed = countContracts(AK.book)
    setXMLInt(xml, ROOT .. "#contracts", active)
    setXMLInt(xml, ROOT .. "#history", closed)
    saveFields(xml, ROOT .. ".book", AK.book, "book")
    AK.saveVehicles(xml)
    local i = 0
    for key, f in pairs(AK.factors) do
        local element = string.format("%s.factor(%d)", ROOT, i)
        setXMLString(xml, element .. "#key", key)
        setXMLFloat(xml, element .. "#f", f)
        i = i + 1
    end
    for _, entry in ipairs(AK.saveNodes) do
        local ok, err = pcall(entry.node.save, xml, ROOT .. "." .. entry.name)
        if not ok then
            AK.log("Warnung: Knoten %s nicht gespeichert: %s", entry.name, tostring(err))
        end
    end
end

---AK.book nach dir schreiben (Ordner des Spielstands). false = nicht geschrieben, Grund steht im Log
function AK.saveBook(dir)
    AK.convertOld()     -- nie ohne die alten Ketten speichern
    local xml = createXMLFile("ABSave", dir .. "/" .. FILE, ROOT)
    if xml == nil or xml == 0 then
        AK.log("FEHLER: %s laesst sich nicht anlegen", FILE)
        return false
    end
    local ok, err = pcall(writeFile, xml)
    if ok and saveXMLFile(xml) == false then
        ok, err = false, "Schreiben gescheitert"
    end
    delete(xml)
    if not ok then
        AK.log("FEHLER beim Speichern von %s: %s", FILE, tostring(err))
    end
    return ok
end

---------------------------------------------------------------------------------------------------
-- Datei lesen
---------------------------------------------------------------------------------------------------

---Einzelauftraege: gleich in Version 1 und 2
local function readSingles(xml)
    AK.largeCooldownUntil = getXMLFloat(xml, ROOT .. "#largeCooldownUntil") or 0
    AK.loadVehicles(xml)
    AK.factors = {}
    eachElement(xml, ROOT .. ".factor", function(element)
        local key, f = getXMLString(xml, element .. "#key"), getXMLFloat(xml, element .. "#f")
        if key ~= nil and f ~= nil and f > 0 then
            AK.factors[key] = f
        end
    end)
end

---Rueckgabe: Anzahl der beschaedigten Vertraege, die weggefallen sind
local function readBook(xml)
    local version = getXMLInt(xml, ROOT .. "#version")
    if version ~= VERSION then
        error("unbekannte Version " .. tostring(version), 0)
    end
    local book = loadFields(xml, ROOT .. ".book", "book")
    local active, closed = countContracts(book)
    if active ~= getXMLInt(xml, ROOT .. "#contracts") or closed ~= getXMLInt(xml, ROOT .. "#history") then
        error("die Datei ist unvollstaendig", 0)
    end
    book.nextId = math.max(book.nextId, 1)
    for id in pairs(book.contracts) do
        book.nextId = math.max(book.nextId, id + 1)
    end
    local dropped = dropDamaged(book)
    AK.rebuildOrder(book)
    readSingles(xml)
    AK.book = book
    for _, entry in ipairs(AK.saveNodes) do
        local key = ROOT .. "." .. entry.name
        if hasXMLProperty(xml, key) then
            local ok, err = pcall(entry.node.load, xml, key)
            if not ok then
                AK.log("Warnung: Knoten %s nicht gelesen: %s", entry.name, tostring(err))
            end
        end
    end
    AK.log("Auftragsbuch geladen: %d Vertraege, %d erledigte", countContracts(book))
    return dropped
end

---Datei von 0.4.x: laufende Ketten werden Vertraege
local function readOldFile(xml)
    readSingles(xml)    -- zuerst: AK.loadV1 rechnet fehlende Loehne mit den Faktoren
    AK.log("Auftragsbuch: %d laufende Ketten in %s gefunden", AK.loadV1(xml), OLD_FILE)
end

---Datei oeffnen und mit read lesen; true = gelesen, dazu die Rueckgabe von read
local function loadFile(path, read)
    local xml = loadXMLFile("ABSave", path)
    if xml == nil or xml == 0 then
        AK.log("FEHLER: %s ist keine lesbare Datei", path)
        return false
    end
    local ok, result = pcall(read, xml)
    delete(xml)
    if not ok then
        AK.log("FEHLER in %s: %s", path, tostring(result))
    end
    return ok, result
end

local loadDir = nil     -- Ordner, aus dem das Buch kam

---AK.book aus dir lesen, sonst alte Datei umwandeln. false = Fehler; keine Datei ist kein Fehler
function AK.loadBook(dir)
    loadDir = dir
    callNodes("clear")
    if fileExists(dir .. "/" .. FILE) then
        local ok, dropped = loadFile(dir .. "/" .. FILE, readBook)
        if ok and dropped > 0 then
            -- beim naechsten Speichern stehen sie nicht mehr drin
            copyFile(dir .. "/" .. FILE, AK.getSettingsDir() .. DAMAGED_FILE, true)
            AK.log("Die Datei mit den beschaedigten Vertraegen liegt als %s im Einstellungsordner der Mod", DAMAGED_FILE)
        end
        return ok
    elseif fileExists(dir .. "/" .. OLD_FILE) then
        return loadFile(dir .. "/" .. OLD_FILE, readOldFile)
    end
    return true
end

---------------------------------------------------------------------------------------------------
-- Das Spiel speichert in einen neuen Ordner, der danach den alten ersetzt: was dort fehlt, ist weg. Darum kommen beide
-- Dateien zuerst unveraendert mit. AK.saveBook ersetzt die Kopie danach; nach einem Fehler bleibt der letzte gute Stand.
-- Dieser Haken laeuft vor dem Speichern in AKMain.lua, weil diese Datei vorher geladen wird.
---------------------------------------------------------------------------------------------------

AK.hookAppend(FSCareerMissionInfo, "saveToXMLFile", function()
    local dir = g_currentMission ~= nil and g_currentMission.missionInfo.savegameDirectory or nil
    if g_server == nil or loadDir == nil or dir == nil or dir == loadDir then
        return
    end
    for _, name in ipairs({FILE, OLD_FILE}) do
        if fileExists(loadDir .. "/" .. name) then
            copyFile(loadDir .. "/" .. name, dir .. "/" .. name, true)
        end
    end
end, "FSCareerMissionInfo.saveToXMLFile")

AK.registerModule("Spielstand", {
    onFarmDeleted = function(farmId)
        callNodes("clear", farmId)
    end,
    onDeleteMap = function()
        loadDir = nil
        callNodes("clear")
    end
})

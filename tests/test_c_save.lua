-- Auftragsbuch speichern und laden, auch kaputte und alte Dateien
local AK = Auftragsketten
local check, finish = T.suite()
math.randomseed(815)

-- wie das Spiel: ganze Zahlen bleiben ganz, Kommazahlen haben 6 Nachkommastellen, falscher Inhalt gibt nil
local setInt, setFloat, setString, getInt, getFloat = setXMLInt, setXMLFloat, setXMLString, getXMLInt, getXMLFloat
setXMLInt = function(h, p, v) assert(v == math.floor(v) and v >= -2 ^ 31 and v < 2 ^ 31, "keine ganze Zahl: " .. p) setInt(h, p, v) end
setXMLFloat = function(h, p, v) assert(type(v) == "number", "keine Zahl: " .. p) setFloat(h, p, tonumber(string.format("%.6f", v))) end
setXMLString = function(h, p, v) assert(type(v) == "string", "kein Text: " .. p) setString(h, p, v) end
getXMLInt = function(h, p) local v = getInt(h, p) return type(v) == "number" and math.floor(v) or nil end
getXMLFloat = function(h, p) local v = getFloat(h, p) return type(v) == "number" and v or nil end

local NEW, OLD = "/sg/auftragsbuch.xml", "/sg/auftragsketten.xml"
local STEP_STATES = {"pending", "ready", "queued", "running", "finished", "paid", "skipped", "missed", "failed"}
local STATES = {"offer", "active", "done", "ended", "missed", "cancelled"}

local function logged(text)
    local n = 0
    for _, line in ipairs(T.log) do
        if string.find(line, text, 1, true) ~= nil then n = n + 1 end
    end
    return n
end
local function countKeys(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end

-- gueltige Zufallsdaten: Arten und Zustaende, die es gibt; Nummer = Schluessel
local function randomBook()
    local book = AK.fillFields(T.randomRecord("book", function(name, t)
        if name == "contract" then
            t.kind, t.state = AK.KINDS[math.random(#AK.KINDS)], STATES[math.random(#STATES)]
        elseif name == "step" then
            t.state = STEP_STATES[math.random(#STEP_STATES)]
        end
    end), "book")
    book.contracts[2147483647], book.nextId = nil, math.max(math.min(book.nextId, 2147483000), 1)
    for id, c in pairs(book.contracts) do c.id, book.nextId = id, math.max(book.nextId, id + 1) end
    AK.rebuildOrder(book)
    return book
end

-- 1. Rundlauf: alle Felder mit S, alles andere leer
local bad, contracts, steps, closed = nil, 0, 0, 0
for _ = 1, 150 do
    local book = randomBook()
    AK.book = book
    AK.largeCooldownUntil, AK.factors = 123.5, {["WHEAT:12"] = 1.31}
    if not AK.saveBook("/sg") then bad = bad or "nicht geschrieben: " .. T.log[#T.log] end
    AK.book, AK.largeCooldownUntil, AK.factors = AK.newBook(), 0, {}
    if not AK.loadBook("/sg") then bad = bad or "nicht gelesen: " .. T.log[#T.log] end
    bad = bad or T.difference(book, AK.book, "book", "save")
    if table.concat(book.order, " ") ~= table.concat(AK.book.order, " ") then bad = bad or "order" end
    if AK.largeCooldownUntil ~= 123.5 or AK.factors["WHEAT:12"] ~= 1.31 then bad = bad or "Einzelauftraege" end
    for id, c in pairs(AK.book.contracts) do
        contracts, steps = contracts + 1, steps + #c.steps
        if AK.book.nextId <= id then bad = bad or "nextId" end
    end
    for _, list in pairs(AK.book.history) do closed = closed + #list end
end
check(bad == nil, "150 Zufallsbuecher speichern und laden: " .. tostring(bad))
check(contracts > 150 and steps > 150 and closed > 150, string.format("genug Inhalt (%d Vertraege, %d Schritte, %d erledigte)", contracts, steps, closed))
check(T.files[NEW]["auftragsketten#version"] == 2 and T.files[OLD] == nil, "Version 2 in der neuen Datei, die alte bleibt unberuehrt")
T.log = {}

-- Fahrzeug-Belohnungen der Einzelauftraege stehen mit in der Datei
AK.book = AK.newBook()
AK.vehicleRewards = {["harvestMission:12"] = {xml = "mower1.xml", name = "EasyCut", price = 18000, kind = "harvestMission"}}
AK.pendingVehicles = {{farmId = 1, xml = "plow.xml", name = "Servo", money = 5000, since = 1, noteAt = 0}}
AK.saveBook("/sg")
AK.vehicleRewards, AK.pendingVehicles = {}, {}
AK.loadBook("/sg")
check(countKeys(AK.vehicleRewards) == 1 and #AK.pendingVehicles == 1 and AK.pendingVehicles[1].money == 5000, "Fahrzeug-Belohnungen bleiben")
AK.vehicleRewards, AK.pendingVehicles, AK.factors = {}, {}, {}

-- 2. Start mit Spielstand: Hilfen
g_currentMission.environment = {currentPeriod = 6, currentDay = 1, dayTime = 0}
local v1Calls, v1Factors = 0, nil
AK.loadV1 = function(xml)
    v1Calls = v1Calls + 1
    v1Factors = AK.factors["WHEAT:12"]
    AK.addContract({kind = "season", state = "active", farmId = 1, steps = {{type = "sowMission", state = "ready", fieldId = getXMLInt(xml, "auftragsketten.chain(0)#fieldId")}}})
    return 1
end
local function start()
    if AK.isInitialized then T.listener:deleteMap() end
    v1Calls, v1Factors, T.log = 0, nil, {}
    Mission00.loadMission00Finished()
end
-- das Spiel speichert in einen neuen Ordner, der danach den Spielstand ersetzt
local function save()
    g_currentMission.missionInfo.savegameDirectory = "/temp"
    FSCareerMissionInfo.saveToXMLFile(g_currentMission.missionInfo)
    g_currentMission.missionInfo.savegameDirectory = "/sg"
    local files = {}
    for path, file in pairs(T.files) do
        if string.sub(path, 1, 6) == "/temp/" then
            files["/sg/" .. string.sub(path, 7)] = file
        elseif string.sub(path, 1, 4) ~= "/sg/" then
            files[path] = file
        end
    end
    T.files = files
end
local function goodFile()
    AK.book = AK.newBook()
    AK.addContract({kind = "season", state = "active", farmId = 1, heldMoney = 500, steps = {{type = "sowMission", state = "ready"}, {type = "harvestMission", state = "pending"}}})
    AK.addContract({kind = "delivery", state = "offer", delivery = {fillType = "FLOUR", liters = 60000}})
    AK.book.history[1] = {AK.fillFields({kind = "grass", state = "done"}, "contract")}
    AK.book.monthNo = 7
    AK.saveBook("/good")
    return T.files["/good/auftragsbuch.xml"]
end
local function changed(file, changes)
    local copy = {}
    for k, v in pairs(file) do copy[k] = v end
    for k, v in pairs(changes) do if v == "weg" then copy[k] = nil else copy[k] = v end end
    return copy
end
local good = goodFile()
AK.book = AK.newBook()

-- neues Spiel: keine Datei ist kein Fehler
T.files[NEW], T.files[OLD] = nil, nil
start()
check(AK.loadFailed == false and countKeys(AK.book.contracts) == 0 and v1Calls == 0, "ohne Datei: leeres Buch, kein Fehler")
save()
check(T.files[NEW] ~= nil, "danach wird gespeichert")

-- normaler Ablauf ueber zwei Neustarts
T.files[NEW] = good
start()
check(not AK.loadFailed and AK.book.monthNo == 7 and AK.getContract(1).heldMoney == 500 and AK.getContract(2).delivery.fillType == "FLOUR", "guter Stand geladen")
AK.getContract(1).heldMoney = 900
save()
start()
check(not AK.loadFailed and AK.getContract(1).heldMoney == 900 and #AK.book.history[1] == 1 and AK.addContract({kind = "grass", state = "offer"}) == 3, "neuer Stand nach dem Speichern, Nummern laufen weiter")

-- 3. kaputte Dateien
local BROKEN = {
    ["ohne Version"] = {["auftragsketten#version"] = "weg"},
    ["neuere Version"] = {["auftragsketten#version"] = 3},
    ["Version ist Text"] = {["auftragsketten#version"] = "zwei"},
    ["doppelte Nummer"] = {["auftragsketten.book.contracts(1)#key1"] = 1},
    ["Anzahl passt nicht"] = {["auftragsketten#contracts"] = 5}
}
for name, changes in pairs(BROKEN) do
    local file = changed(good, changes)
    T.files[NEW], T.files[OLD] = file, nil
    start()
    check(AK.loadFailed == true and countKeys(AK.book.contracts) == 0 and #AK.book.order == 0, name .. ": erkannt, Buch leer")
    check(logged("FEHLER in " .. NEW) == 1, name .. ": Grund steht im Log")
    check(AK.book.broken == true, name .. ": die Mitspieler erfahren es")
    save()
    check(T.files[NEW] == file, name .. ": Datei wandert unveraendert in den neuen Spielstand")
    save()
    check(T.files[NEW] == file, name .. ": auch beim zweiten Speichern")
    T.log = {}
end
-- ein einzelner beschaedigter Vertrag faellt weg, der Rest bleibt
local COPY = AK.getSettingsDir() .. "auftragsbuch_beschaedigt.xml"
local DAMAGED = {
    {"unbekannter Zustand", {["auftragsketten.book.contracts(0).value#state"] = "aktiv"}, 2, 1},
    {"unbekannte Art", {["auftragsketten.book.contracts(1).value#kind"] = ""}, 1, 1},
    {"Schritt ohne Zustand", {["auftragsketten.book.contracts(0).value.steps(1)#state"] = "weg"}, 2, 1},
    {"Nummer passt nicht", {["auftragsketten.book.contracts(0).value#id"] = 5}, 2, 1},
    {"erledigter ohne Zustand", {["auftragsketten.book.history(0).value(0)#state"] = "weg"}, 1, 0}
}
for _, case in ipairs(DAMAGED) do
    local name, changes, id, closed = unpack(case)
    local file = changed(good, changes)
    T.files[NEW], T.files[OLD], T.files[COPY] = file, nil, nil
    start()
    local total = closed == 0 and 2 or 1
    check(not AK.loadFailed and not AK.book.broken and countKeys(AK.book.contracts) == total and #AK.book.order == total
        and AK.getContract(id) ~= nil and #AK.book.history[1] == closed and AK.book.monthNo == 7, name .. ": nur dieser Vertrag faellt weg")
    check(logged("ist beschaedigt und faellt weg") == 1 and T.files[COPY] == file, name .. ": steht im Log, die Datei ist gesichert")
    T.log = {}
    save()
    start()
    check(AK.addContract({kind = "grass", state = "offer"}) == 3 and logged("beschaedigt") == 0, name .. ": wird wieder gespeichert, Nummern laufen weiter")
end
-- gar keine lesbare Datei
local load = loadXMLFile
loadXMLFile = function(name, path) return path == NEW and 0 or load(name, path) end
T.files[NEW] = "KAPUTT"
T.files[OLD] = {["auftragsketten#version"] = 1, ["auftragsketten.chain(0)#fieldId"] = 12}
start()
check(AK.loadFailed and v1Calls == 0, "unlesbare neue Datei: die alte springt nicht ein")
loadXMLFile = load
save()
check(T.files[NEW] == "KAPUTT", "unlesbare Datei wandert mit")
-- nach der Reparatur geht es weiter
T.files[NEW] = good
start()
check(not AK.loadFailed and AK.getContract(1) ~= nil, "reparierte Datei wird wieder gelesen")
T.log = {}

-- Nummern ueber 65535: nach Jahren im Dauerbetrieb
T.files[NEW] = good
start()
AK.book.nextId = 65535
local first, second, third = AK.addContract({kind = "grass", state = "offer"}), AK.addContract({kind = "grass", state = "offer"}),
    AK.addContract({kind = "prep", state = "offer"})
save()
start()
check(not AK.loadFailed and countKeys(AK.book.contracts) == 5 and third == 65537 and AK.getContract(third).kind == "prep"
    and AK.getContract(second).id == second and AK.getContract(first) ~= nil and AK.book.nextId == 65538, "grosse Nummern ueberstehen das Speichern")
T.log = {}

-- 4. unsinnige, aber harmlose Werte
T.files[NEW] = changed(good, {["auftragsketten.book#nextId"] = 1, ["auftragsketten.book.contracts(0).value#farmId"] = 999,
    ["auftragsketten.book.contracts(0).value#areaHa"] = "viel", ["auftragsketten.book.contracts(0).value#bonus"] = "weg", ["auftragsketten.factor(0)#key"] = "X",
    ["auftragsketten.factor(0)#f"] = -1, ["auftragsketten.unbekannt#x"] = 1})
start()
local c = AK.getContract(1)
check(not AK.loadFailed and c.farmId == 255 and c.areaHa == 0 and c.bonus == 0 and AK.book.nextId == 3 and AK.factors.X == nil, "harmlose Fehler werden zu leeren Werten")

-- 5. Umstieg von Version 1
local old = {["auftragsketten#version"] = 1, ["auftragsketten#nextId"] = 8, ["auftragsketten#largeCooldownUntil"] = 30,
    ["auftragsketten.factor(0)#key"] = "WHEAT:12", ["auftragsketten.factor(0)#f"] = 1.31, ["auftragsketten.chain(0)#fieldId"] = 12}
T.files[NEW], T.files[OLD] = nil, old
start()
check(v1Calls == 1 and not AK.loadFailed and AK.getContract(1).steps[1].fieldId == 12, "alte Datei: genau einmal umgewandelt")
check(v1Factors == 1.31 and AK.largeCooldownUntil == 30, "Faktoren sind da, bevor umgewandelt wird")
save()
check(T.files[NEW] ~= nil and T.files[NEW]["auftragsketten.factor(0)#f"] == 1.31, "neue Datei geschrieben")
start()
check(v1Calls == 0 and countKeys(AK.book.contracts) == 1, "danach zaehlt nur die neue Datei")

T.files[NEW], T.files[OLD] = nil, old
local convert = AK.loadV1
AK.loadV1 = function(xml) convert(xml) error("Umwandeln kaputt") end
start()
check(AK.loadFailed and countKeys(AK.book.contracts) == 0, "Umwandeln gescheitert: Buch leer")
save()
check(T.files[NEW] == nil and T.files[OLD] == old, "alte Datei bleibt fuer den naechsten Versuch")
AK.loadV1 = convert
start()
check(not AK.loadFailed and v1Calls == 1, "der naechste Versuch gelingt")
T.log = {}

-- 6. Schreiben scheitert: der letzte gute Stand bleibt
T.files[NEW], T.files[OLD] = good, nil
start()
local write, create = saveXMLFile, createXMLFile
saveXMLFile = function(h) if T.failSave then return false end return write(h) end
T.failSave = true
check(AK.saveBook("/temp") == false and logged("FEHLER beim Speichern") == 1, "nicht geschrieben wird gemeldet")
save()
check(T.files[NEW] == good, "Schreibfehler: letzter guter Stand wandert mit")
T.failSave = false
createXMLFile = function() return 0 end
check(AK.saveBook("/temp") == false, "Datei laesst sich nicht anlegen")
createXMLFile = create
T.log = {}
AK.book.contracts[1].steps = {{state = function() end}}
local list = AK.listEntries
AK.listEntries = function() error("Absicht") end
check(AK.saveBook("/sg") == false and T.files[NEW] == good, "Fehler beim Schreiben: halbe Datei wird verworfen")
AK.listEntries = list
T.log = {}

return finish()

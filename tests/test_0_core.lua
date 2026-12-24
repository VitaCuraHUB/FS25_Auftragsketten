-- Grundgeruest des Auftragsbuchs: Felder-Liste, Buch, Module, Takt, Grenzfunktionen
local AK = Auftragsketten
local check, finish = T.suite()

local function logged(text)
    local n = 0
    for _, line in ipairs(T.log) do
        if string.find(line, text, 1, true) ~= nil then n = n + 1 end
    end
    return n
end

-- Module schreiben mit, was sie bekommen
local calls = {}
local function count(name) return calls[name] ~= nil and #calls[name] or 0 end
local recorder = {}
for _, name in ipairs({"onLoaded", "onStartMission", "onUpdate", "onSecond", "onDeleteMap", "onHour", "onMonth", "onFarmDeleted",
    "onPlayerJoined", "onContractClosed"}) do
    recorder[name] = function(...)
        calls[name] = calls[name] or {}
        table.insert(calls[name], {...})
    end
end
AK.registerModule("kaputt", {onHour = function() error("Absicht") end, onLoaded = function() error("Absicht") end})
AK.registerModule("mitschrift", recorder)

local function publish(messageType, ...) g_messageCenter:publish(messageType, ...) end
local function run(ms) for _ = 1, ms / 100 do g_time = g_time + 100; T.listener:update(100) end end

-- Start
g_currentMission.environment = {currentPeriod = 6, currentDay = 1, dayTime = 0}
local loadDir, saved = nil, 0
local emptyLoad, emptySave = AK.loadBook, AK.saveBook
AK.loadBook = function(dir) loadDir = dir; return emptyLoad(dir) end
AK.saveBook = function(dir) saved = saved + 1; return emptySave(dir) end
Mission00.loadMission00Finished()
check(count("onLoaded") == 1 and logged("kaputt.onLoaded") == 1, "onLoaded kommt an, Fehler eines anderen Moduls steht im Log")
check(loadDir == "/sg" and AK.loadFailed == false, "Buch aus dem Spielstand gelesen")
publish(MessageType.PERIOD_CHANGED)
publish(MessageType.HOUR_CHANGED)
run(500)
check(AK.cal.monthNo() == 0 and count("onHour") == 0, "vor dem fertigen Spielstand zaehlt nichts")
check(count("onUpdate") == 0, "vor dem fertigen Spielstand kein Takt")
publish(MessageType.SAVEGAME_LOADED)
run(3000)
check(count("onUpdate") == 30 and count("onSecond") == 3, "Takt: jedes Bild, jede Sekunde")
FSBaseMission.onStartMission(g_currentMission)
check(count("onStartMission") == 1, "onStartMission")

-- Einstellungen
for _, name in ipairs({"bookCustomers", "bookDelivery", "bookShared"}) do
    check(AK.cfg(name) == true, "Schalter an: " .. name)
    check(T.files["/profile/modSettings/FS25_Auftragsketten/auftragsketten.xml"]["auftragsketten.settings." .. name] == true,
        "Schalter steht in der Einstellungsdatei: " .. name)
end
AK.registerDefaults({testWhole = 3, testShare = 0.25, testText = "a b"})
T.files["/profile/modSettings/FS25_Auftragsketten/auftragsketten.xml"]["auftragsketten.settings.testWhole"] = 4.2
T.files["/profile/modSettings/FS25_Auftragsketten/auftragsketten.xml"]["auftragsketten.settings.testShare"] = 0.5
T.files["/profile/modSettings/FS25_Auftragsketten/auftragsketten.xml"]["auftragsketten.settings.bookShared"] = false
AK.loadSettings()
check(AK.cfg("testWhole") == 4 and AK.cfg("testShare") == 0.5 and AK.cfg("testText") == "a b", "angemeldete Einstellungen werden gelesen")
check(AK.cfg("bookShared") == false, "Schalter laesst sich ausschalten")

-- Stunde und Monat
publish(MessageType.HOUR_CHANGED)
publish(MessageType.HOUR_CHANGED)
check(count("onHour") == 2 and logged("kaputt.onHour") == 1, "onHour trotz Fehler im Modul davor, Fehler nur einmal im Log")
g_currentMission.environment.currentPeriod = 7
publish(MessageType.PERIOD_CHANGED)
publish(MessageType.HOUR_CHANGED)
check(AK.cal.monthNo() == 1 and count("onMonth") == 0, "Monat gezaehlt, gemeldet erst nach dem Wachstum")
publish(MessageType.FINISHED_GROWTH_PERIOD)
publish(MessageType.FINISHED_GROWTH_PERIOD)
publish(MessageType.HOUR_CHANGED)
publish(MessageType.HOUR_CHANGED)
check(count("onMonth") == 1 and calls.onMonth[1][1] == 1 and calls.onMonth[1][2] == 7, "onMonth(1, 7) genau einmal")
publish(MessageType.PERIOD_CHANGED)
publish(MessageType.HOUR_CHANGED)
publish(MessageType.HOUR_CHANGED)
check(count("onMonth") == 2, "ohne Wachstum kommt onMonth nach zwei Stunden")
publish(MessageType.PERIOD_CHANGED)
publish(MessageType.PERIOD_CHANGED)
publish(MessageType.FINISHED_GROWTH_PERIOD)
check(AK.cal.monthNo() == 4 and count("onMonth") == 4, "zwei Monate direkt nacheinander: beide gemeldet")
-- Schlafen: zwei Stunden sind um, bevor die Felder fertig gewachsen sind
g_currentMission.growthSystem = {numEngineStepsActive = 2, currentGrowthPeriod = 3}
publish(MessageType.PERIOD_CHANGED)
for _ = 1, 5 do publish(MessageType.HOUR_CHANGED) end
check(count("onMonth") == 4 and AK.isMonthPending(), "waechst es noch, wird auch nach Stunden nicht gemeldet")
g_currentMission.growthSystem = {numEngineStepsActive = 0}
publish(MessageType.FINISHED_GROWTH_PERIOD)
check(count("onMonth") == 5 and not AK.isMonthPending(), "nach dem Wachstum gemeldet")
g_currentMission.growthSystem = {numEngineStepsActive = 2}
publish(MessageType.PERIOD_CHANGED)
g_time = (g_time or 0) + 11 * 60000
publish(MessageType.HOUR_CHANGED); publish(MessageType.HOUR_CHANGED)
check(count("onMonth") == 6, "bleibt das Ende des Wachstums aus, geht es nach zehn Minuten trotzdem weiter")
g_currentMission.growthSystem = nil
AK.book.monthNo = 4
check(AK.cal.periodOf(4) == 7 and AK.cal.periodOf(10) == 1 and AK.cal.periodOf(3) == 6, "Monat zu monthNo ueber den Jahreswechsel")

-- Hoefe und Beitritt
publish(MessageType.FARM_DELETED, 3)
check(count("onFarmDeleted") == 1 and calls.onFarmDeleted[1][1] == 3, "onFarmDeleted(3)")
local conn = T.connection("Anna")
conn.sendEvent = function() end
FSBaseMission.onConnectionFinishedLoading(g_currentMission, conn)
check(calls.onPlayerJoined[1][1] == conn and calls.onPlayerJoined[1][2] == 0, "Beitritt ohne Hof: farmId 0")
g_currentMission.userManager.getUserByConnection = function() return {getId = function() return 5 end} end
g_farmManager = {getFarmByUserId = function(_, userId) return {farmId = userId == 5 and 2 or 9} end}
check(AK.getConnectionFarmId(conn) == 2, "Hof kommt aus der Verbindung")

-- Felder-Liste
local types = {u8 = true, u16 = true, i32 = true, f32 = true, bool = true, str = true, node = true, record = true, list = true}
for name, list in pairs(AK.SCHEMA) do
    local seen = {}
    for _, f in ipairs(list) do
        check(types[f.typ] and not seen[f.name] and type(f.save) == "boolean" and type(f.net) == "boolean" and (f.save or f.net),
            "Feld gueltig: " .. name .. "." .. tostring(f.name))
        check((f.typ == "record" or f.typ == "list") == (f.of ~= nil) and (f.of == nil or AK.SCHEMA[f.of] ~= nil),
            "Unterliste gibt es: " .. name .. "." .. f.name)
        seen[f.name] = true
    end
end

-- Vertraege
AK.dirty = false
local c = {kind = "season", state = "offer", steps = {{type = "sowMission", fieldId = 12, pay = 8120}}, vehicle = {xml = "a.xml"}}
local id = AK.addContract(c)
check(id == 1 and AK.getContract(1) == c and AK.book.order[1] == 1 and AK.book.nextId == 2, "Vertrag aufgenommen")
check(AK.dirty and c.rev == 1 and c.createdMonth == 4, "neuer Vertrag geht an alle, Monat gemerkt")
check(c.farmId == 0 and c.shared == false and c.closeReason == "" and #c.parties == 0 and c.delivery == nil, "fehlende Felder ergaenzt")
check(c.steps[1].optional == false and c.steps[1].leaseFiles == "" and c.steps[1].pay == 8120 and c.steps[1].mission == nil,
    "fehlende Felder im Schritt ergaenzt")
check(c.vehicle.price == 0 and c.vehicle.xml == "a.xml", "fehlende Felder im Fahrzeug ergaenzt")
AK.touch(c)
check(c.rev == 2, "touch zaehlt")
c.rev = 65535
AK.touch(c)
check(c.rev == 1, "rev bleibt in 16 Bit")
check(AK.addContract({kind = "delivery", createdMonth = 2, delivery = {liters = 5000}}) == 2, "naechste Nummer")
check(AK.getContract(2).createdMonth == 2 and AK.getContract(2).delivery.delivered == 0, "eigener Monat bleibt, Lieferung ergaenzt")
check(AK.getContract(99) == nil, "unbekannter Vertrag: nil")

-- Werte in Meldungen
g_i18n.texts.test_field = "Saison auf Feld %s fuer %s"
check(AK.argText("Anna") == "Anna" and AK.argText(12) == "12" and AK.argText("5 $") == "5 $", "einfache Werte bleiben")
check(AK.argText("$8120") == "8120 EUR" and AK.argText("$kein Geld") == "$kein Geld", "Geld")
check(AK.argText("@test_field|54|$900") == "Saison auf Feld 54 fuer 900 EUR", "Text mit Werten")

-- doppelte Anmeldung faellt auf
AK.registerAction("probe", function() return true end)
AK.registerKind("probeArt", {sums = true})
check(AK.bookActions.probe() == true and AK.kindHandlers.probeArt.sums == true, "Aktion und Art angemeldet")
check(logged("doppelt angemeldet") == 0, "bisher nichts doppelt")
AK.registerAction("probe", function() return false end)
AK.registerDefaults({bonusMax = 1})
check(logged("doppelt angemeldet") == 2 and AK.DEFAULTS.bonusMax ~= 1, "doppelte Aktion und Einstellung stehen im Log")

-- Grenzfunktionen zwischen den Paketen (Bauplan 3.3): keine darf fehlen oder umbenannt werden
for _, name in ipairs({"runBookAction", "getActions", "calcSums", "buildMultiOffer", "takeStep", "pay", "setMissionDeadline",
    "isReservedField", "farmWasOnline", "loadV1", "closeContract", "customerOfField", "getCustomer", "getRep", "getRepLevel", "getRepBonus",
    "getRepExtraMonths", "canTakeTier", "roleAllows", "splitBonus", "markDirty", "touchProgress", "sendBookAction", "sendDeadline",
    "notifyFarm", "notifyAll", "saveBook", "loadBook", "getBookEntries", "showNotification"}) do
    check(type(AK[name]) == "function", "Grenzfunktion fehlt: AK." .. name)
end
for _, name in ipairs({"monthNo", "period", "periodOf", "hoursPerMonth", "endDay", "ripeWindow"}) do
    check(type(AK.cal[name]) == "function", "Grenzfunktion fehlt: AK.cal." .. name)
end
check(type(AKBookMenu.onDataChanged) == "function" and type(AKBookMenu.onResult) == "function" and type(AKBookView) == "table", "Seite")

-- Speichern, Kartenwechsel
FSCareerMissionInfo.saveToXMLFile({})
check(saved == 1, "Buch wird mit dem Spielstand gespeichert")
T.listener:deleteMap()
check(count("onDeleteMap") == 1 and next(AK.book.contracts) == nil and AK.book.monthNo == 0, "Kartenwechsel: leeres Buch")

-- Ladefehler: leeres Buch, nichts wird ueberschrieben
T.log = {}
AK.loadBook = function() AK.addContract({kind = "season"}); error("kaputte Datei") end
Mission00.loadMission00Finished()
check(AK.loadFailed and next(AK.book.contracts) == nil and logged("kaputte Datei") == 1, "Ladefehler: leeres Buch, Zeile im Log")
FSCareerMissionInfo.saveToXMLFile({})
check(saved == 1, "nach einem Ladefehler wird das Buch nicht gespeichert")
T.listener:deleteMap()

-- Mitspieler: Takt ja, Stunde und Monat nein
local server = g_server
g_server = nil
g_client = {getServerConnection = function() return nil end}
calls = {}
Mission00.loadMission00Finished()
run(1000)
publish(MessageType.HOUR_CHANGED)
publish(MessageType.PERIOD_CHANGED)
check(count("onLoaded") == 1 and count("onUpdate") == 10 and count("onSecond") >= 1, "Mitspieler: geladen und im Takt")
check(count("onHour") == 0 and AK.cal.monthNo() == 0, "Mitspieler: zaehlt nicht selbst")
g_server, g_client = server, nil

T.log = {}
return finish()

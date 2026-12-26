-- Meldungen an einen Hof oder alle, Erinnerung beim Beitritt
local AK = Auftragsketten
local check, finish = T.suite()

g_currentMission.environment = {currentPeriod = 6, currentDay = 1, dayTime = 0}
g_currentMission.missionInfo.savegameDirectory = nil
g_i18n.texts.akb_test = "%s fuer %s bis %s"
g_fillTypeManager.getFillTypeByName = function() return nil end
g_i18n.texts.akb_farm_login = "%s laufende, %s bereit, Ende %s, %s"
g_i18n.texts.akb_farm_loginNoDue = "%s laufende, nichts zu tun"
g_i18n.texts.akb_month_8, g_i18n.texts.akb_month_2 = "Oktober", "April"
Mission00.loadMission00Finished()
g_messageCenter:publish(MessageType.SAVEGAME_LOADED)
local function run(ms) for _ = 1, ms / 100 do g_time = g_time + 100; T.listener:update(100) end end
run(1000)

local anna, ben, zora = T.join("Anna", {farmId = 1}), T.join("Ben", {farmId = 2}), T.join("Zora", {farmId = 0})
local function starts(text, prefix) return type(text) == "string" and text:find(prefix, 1, true) == 1 end
local function shown(client)
    T.receive(client)
    local list = client.notifications
    client.notifications = {}
    return table.concat(list, " / ")
end

-- 1. Meldungen
AK.notifyFarm(1, "akb_test", "$1000", "Müller", "@akb_month_8")
check(shown(anna) == "1000 EUR fuer Müller bis Oktober", "Meldung beim eigenen Hof uebersetzt")
check(shown(ben) == "" and shown(zora) == "", "andere Hoefe sehen sie nicht")
AK.notifyFarm(0, "akb_test")
AK.notifyFarm(nil, "akb_test")
check(shown(anna) == "" and shown(zora) == "", "ohne Hof geht nichts raus")
AK.notifyAll("akb_test", 1, 2, 3)
check(shown(anna) == "1 fuer 2 bis 3" and shown(ben) == "1 fuer 2 bis 3" and shown(zora) == "1 fuer 2 bis 3", "an alle")
check(#T.notifications == 0, "Dedicated Server zeigt selbst nichts")
T.at(anna, function() AK.notifyFarm(1, "akb_test", 1, 2, 3) end)
check(shown(anna) == "" and #ben.inbox == 0, "ein Mitspieler kann keine Meldungen verschicken")

-- Gastgeber
g_dedicatedServer, g_client = nil, {}
AK.notifyFarm(1, "akb_test", 1, 2, 3)
AK.notifyFarm(2, "akb_test", 1, 2, 3)
check(#T.notifications == 1 and #ben.inbox == 2, "Gastgeber sieht nur Meldungen fuer seinen Hof")
T.notifications = {}
g_dedicatedServer, g_client = {}, nil
shown(anna) shown(ben)

-- 2. Erinnerung beim Beitritt
AK.book.monthNo = 10
AK.addContract({kind = "season", state = "active", farmId = 1, steps = {{type = "sowMission", state = "paid", dueMonth = 9},
    {type = "fertilizeMission", state = "ready", dueMonth = 13}, {type = "harvestMission", state = "pending"}}})
AK.addContract({kind = "evening", state = "active", farmId = 1, steps = {{type = "harvestMission", state = "running", dueMonth = 12},
    {type = "plowMission", state = "ready", dueMonth = 12}}})
AK.addContract({kind = "season", state = "offer", steps = {{type = "sowMission", state = "ready", dueMonth = 10}}})
AK.addContract({kind = "season", state = "active", farmId = 2, steps = {{type = "sowMission", state = "pending"}}})
AK.addContract({kind = "delivery", shared = true, state = "active", delivery = {dueMonth = 18}, parties = {{farmId = 3}, {farmId = 4}}})
AK.addContract({kind = "multi", shared = true, state = "active", parties = {{farmId = 4}}, steps = {{state = "ready", farmId = 0, dueMonth = 10},
    {state = "ready", farmId = 3, dueMonth = 10}, {state = "running", farmId = 4, dueMonth = 12}}})
AK.broadcastState()

---Beitritt auf einem PC: Ladebildschirm zu, dann vergehen Sekunden
local function login(client, seconds)
    T.at(client, function()
        AK.callModules("onStartMission")
        for _ = 1, seconds do AK.callModules("onSecond") end
    end)
end
login(anna, 4)
check(#anna.notifications == 0, "in den ersten Sekunden noch keine Erinnerung")
T.receive(anna)
T.at(anna, function() for _ = 1, 3 do AK.callModules("onSecond") end end)
local seen = shown(anna)
check(seen:find("2 laufende, 2 bereit, Ende Oktober, ", 1, true) == 1 and #seen > 45, "Erinnerung mit der naechsten Frist und dem Vertrag: " .. seen)
T.at(anna, function() for _ = 1, 60 do AK.callModules("onSecond") end end)
check(shown(anna) == "", "nur einmal je Sitzung")

-- der Stand kommt erst spaeter
login(ben, 20)
check(#ben.notifications == 0, "ohne Stand keine Erinnerung")
T.receive(ben)
T.at(ben, function() AK.callModules("onSecond") end)
check(shown(ben) == "1 laufende, nichts zu tun", "ohne offene Arbeit eigener Satz")

-- der Spielstand des Buchs war nicht lesbar
AK.book.broken = true
AK.broadcastState()
T.receive(ben)
login(ben, 10)
check(shown(ben) == AK.text("akb_err_broken"), "Spielstand beschaedigt: das steht statt der Erinnerung da")
AK.book.broken = false
AK.broadcastState()

-- noch kein Hof, spaeter beigetreten
login(zora, 20)
T.receive(zora)
T.at(zora, function() AK.callModules("onSecond") end)
check(shown(zora) == "", "ohne Hof keine Erinnerung")
zora.farmId = 4
T.at(zora, function() AK.callModules("onSecond") end)
check(starts(shown(zora), "2 laufende, 0 bereit, Ende Oktober, "), "gemeinsame Vertraege: nur eigene Felder und Fristen zaehlen")
local dora = T.join("Dora", {farmId = 3})
FSBaseMission.onConnectionFinishedLoading(g_currentMission, dora.toClient)
T.receive(dora)
login(dora, 6)
check(starts(shown(dora), "1 laufende, 0 bereit, Ende April, "), "Lieferfrist zaehlt")
local emil = T.join("Emil", {farmId = 5})
FSBaseMission.onConnectionFinishedLoading(g_currentMission, emil.toClient)
T.receive(emil)
login(emil, 60)
check(shown(emil) == "", "ohne Vertraege keine Erinnerung")

-- Dedicated Server nie, Gastgeber und Einzelspiel schon
AK.callModules("onStartMission")
run(10000)
check(#T.notifications == 0, "Dedicated Server erinnert niemanden")
g_dedicatedServer, g_client = nil, {}
FSBaseMission.onStartMission(g_currentMission)
run(10000)
check(#T.notifications == 1 and starts(T.notifications[1], "2 laufende, 2 bereit, Ende Oktober, "), "Gastgeber wird erinnert")

-- Kartenwechsel vor der Erinnerung
T.notifications = {}
AK.callModules("onStartMission")
T.listener:deleteMap()
Mission00.loadMission00Finished()
g_messageCenter:publish(MessageType.SAVEGAME_LOADED)
AK.addContract({kind = "delivery", state = "active", farmId = 1, delivery = {fillType = "WHEAT", liters = 10, dueMonth = 3}})
run(10000)
check(#T.notifications == 0, "erst nach dem naechsten Ladebildschirm")

return finish()

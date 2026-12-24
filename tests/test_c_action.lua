-- Wuensche der Mitspieler, Rechte und Antworten
local AK = Auftragsketten
local check, finish = T.suite()

g_currentMission.environment = {currentPeriod = 6, currentDay = 1, dayTime = 0}
g_currentMission.missionInfo.savegameDirectory = nil
local function run(ms) for _ = 1, ms / 100 do g_time = g_time + 100; T.listener:update(100) end end

-- Nachbau von ABContracts.lua: nimmt an, was da ist, und schreibt mit
local calls = {}
AK.runBookAction = function(farmId, action, key, playerName, arg)
    table.insert(calls, {farmId = farmId, action = action, key = key, playerName = playerName, arg = arg})
    if action == "crash" then error("Absicht") end
    if action == "silent" then return true end
    if action == "nothing" then return end
    local c = AK.getContract(tonumber(string.sub(key, 2)))
    if c == nil then return false, "akb_err_gone" end
    if c.state ~= "offer" then return false, "akb_err_taken" end
    c.state, c.farmId, c.acceptedBy = "active", farmId, playerName
    AK.touch(c)
    return true, "akb_done_test", {"@akb_kind_test", "$1000", playerName}
end
g_i18n.texts.akb_done_test = "%s fuer %s an %s"
g_i18n.texts.akb_kind_test = "Saison"
for _, key in ipairs({"akb_off_noFarm", "akb_off_permission", "akb_err_unknown", "akb_err_taken", "akb_err_gone"}) do
    g_i18n.texts[key] = key .. "!"
end

-- jede Seite schreibt mit, was der Spieler sieht und welchen Stand er dabei hat
local seen = {}
AKBookMenu.onResult = function(ok, text, contractId)
    local c = AK.getContract(contractId)
    table.insert(seen, {ok = ok, text = text, id = contractId, state = c ~= nil and c.state or nil})
end
local function ask(client, action, key, arg)
    T.at(client, function() AK.sendBookAction(action, key, arg) end)
end
local function answers(client)
    seen = {}
    local names = T.receive(client)
    return seen, names
end

local anna = T.join("Anna", {farmId = 1, rights = true})
local otto = T.join("Otto", {farmId = 1})
local zora = T.join("Zora", {farmId = 0, rights = true})
local chef = T.join("Chef", {farmId = 2, admin = true})

-- noch nicht fertig geladen
Mission00.loadMission00Finished()
AK.addContract({kind = "season", state = "offer"})
ask(anna, "accept", "c1")
T.serverReceive()
check(#calls == 0, "vor dem fertigen Spielstand wird nichts ausgefuehrt")
g_messageCenter:publish(MessageType.SAVEGAME_LOADED)
run(1000)
local got = answers(anna)
check(#got == 1 and got[1].ok == false and got[1].text == "akb_err_unknown!", "die Antwort kommt trotzdem")

-- ohne Hof, ohne Recht
for _, client in ipairs({otto, zora}) do ask(client, "accept", "c1") end
T.serverReceive()
run(600)
got = answers(otto)
check(#got == 1 and not got[1].ok and got[1].text == "akb_off_permission!" and got[1].id == 1, "ohne Recht abgelehnt")
got = answers(zora)
check(#got == 1 and not got[1].ok and got[1].text == "akb_off_noFarm!", "ohne Hof abgelehnt")
check(#calls == 0 and AK.getContract(1).state == "offer", "Stand am Server unveraendert")

-- erlaubt: Hof und Name kommen aus der Verbindung
T.at(anna, function() g_currentMission.farmId = 2 end)
ask(anna, "accept", "c1")
T.serverReceive()
check(calls[1].farmId == 1 and calls[1].playerName == "Anna" and calls[1].arg == 0 and calls[1].key == "c1", "Hof und Name bestimmt der Server")
run(600)
local names
got, names = answers(anna)
check(#got == 1 and got[1].ok and got[1].text == "Saison fuer 1000 EUR an Anna" and got[1].id == 1, "Antwort uebersetzt: " .. tostring(got[1] and got[1].text))
check(got[1].state == "active" and names[#names] == "ABResultEvent", "erst der neue Stand, dann die Antwort")
check(#answers(otto) == 0 and #answers(chef) == 0, "nur wer fragt, bekommt die Antwort")

-- der Admin handelt nur fuer seinen eigenen Hof
AK.addContract({kind = "season", state = "offer"})
ask(chef, "accept", "c2", 3)
T.serverReceive()
check(calls[#calls].farmId == 2 and calls[#calls].arg == 3, "Admin: eigener Hof")

-- zwei zugleich: einer bekommt den Vertrag, beide genau eine Antwort
run(600)
answers(chef)
AK.addContract({kind = "season", state = "offer"})
run(600)
answers(anna)
answers(chef)
ask(anna, "accept", "c3")
ask(chef, "accept", "c3")
T.serverReceive()
run(600)
local a, b = answers(anna), answers(chef)
check(#a == 1 and a[1].ok and #b == 1 and not b[1].ok and b[1].text == "akb_err_taken!", "zwei zugleich: einer gewinnt, beide wissen es")
check(AK.getContract(3).farmId == 1, "der erste hat ihn")

-- Fehler, leere Antworten, Unsinn
T.log = {}
for _, action in ipairs({"crash", "silent", "nothing"}) do ask(anna, action, "c3") end
for _, key in ipairs({"", "c", "c-1", "c99999999", "x5", "c3; ", string.rep("9", 400)}) do ask(anna, "accept", key) end
T.serverReceive()
run(600)
got = answers(anna)
check(#got == 10, "10 Wuensche, 10 Antworten (" .. #got .. ")")
check(not got[1].ok and got[1].text == "akb_err_unknown!" and got[1].id == 3, "Fehler im Ablauf wird zur Absage")
check(got[2].ok and got[2].text == "" and not got[3].ok and got[3].text == "akb_err_unknown!", "ohne Text und ohne Antwort")
check(got[4].id == 0 and got[7].id == 99999999 and got[8].id == 0, "Unsinn als Nummer schadet nicht")
check(#T.log == 1 and string.find(T.log[1], "Absicht") ~= nil, "der Fehler steht im Log")
T.log = {}

-- 50 Wuensche in einer Sekunde: 50 Antworten, der Stand geht hoechstens zweimal raus
run(1000)
answers(anna)
answers(chef)
for i = 1, 10 do
    for _ = 1, 5 do ask(anna, "accept", "c1") end
    T.serverReceive()
    run(100)
end
local states = 0
got, names = answers(anna)
for _, name in ipairs(names) do states = states + (name == "ABStateEvent" and 1 or 0) end
check(states >= 1 and states <= 2, "Stand geht hoechstens zweimal je Sekunde raus (" .. states .. ")")
run(600)
local rest = answers(anna)
check(#got + #rest == 50, "50 Wuensche, 50 Antworten (" .. #got + #rest .. ")")
run(2000)
check(#answers(anna) == 0, "keine Antwort kommt doppelt")

-- Absagen: nur wer gefragt hat, bekommt den Stand, und den nicht bei jedem Klick
run(3000)
answers(chef)
answers(otto)
for _ = 1, 20 do
    ask(otto, "accept", "c1")
    T.serverReceive()
    run(100)
end
got, names = answers(otto)
states = 0
for _, name in ipairs(names) do states = states + (name == "ABStateEvent" and 1 or 0) end
check(#got == 20 and states == 1 and names[1] == "ABStateEvent", "20 Absagen in 2 s: 20 Antworten, der Stand einmal zuerst (" .. states .. ")")
_, names = answers(chef)
check(#names == 0, "die anderen bekommen davon nichts (" .. #names .. ")")

-- wer geht, bevor die Antwort da ist, haelt die anderen nicht auf
ask(chef, "silent", "c1")
ask(anna, "silent", "c1")
T.serverReceive()
T.leave(chef)
run(600)
check(#answers(anna) == 1 and #answers(chef) == 0, "Mitspieler weg: die anderen bekommen ihre Antwort")

-- ein Wunsch-Ereignis vom Server oder auf einem Mitspieler-PC wird nie ausgefuehrt
local n, sent = #calls, 0
local server = {getIsServer = function() return true end, sendEvent = function() sent = sent + 1 end}
T.at(anna, function() ABActionEvent.new("accept", "c1", 0):run(server) end)
ABActionEvent.new("accept", "c1", 0):run(server)
AK.broadcastState()
check(#calls == n and sent == 0, "Wuensche fuehrt nur der Server aus, und nur die der Mitspieler")

-- Gastgeber und Einzelspiel: sofort, mit denselben Regeln
g_dedicatedServer, g_client = nil, {}
g_currentMission.playerNickname = "Gast"
AK.addContract({kind = "season", state = "offer"})
seen = {}
local changes = 0
AKBookMenu.onDataChanged = function() changes = changes + 1 end
AK.sendBookAction("accept", "c4", 1)
check(#seen == 1 and seen[1].ok and seen[1].state == "active" and seen[1].text == "Saison fuer 1000 EUR an Gast" and changes == 1, "Gastgeber: Antwort sofort")
check(calls[#calls].farmId == 1 and calls[#calls].arg == 1, "Gastgeber: eigener Hof")
T.localRights = false
AK.sendBookAction("accept", "c4")
check(#seen == 2 and seen[2].text == "akb_off_permission!", "Gastgeber: auch hier zaehlt das Recht")
T.localRights = nil
g_currentMission.farmId = 0
AK.sendBookAction("accept", "c4")
check(#seen == 3 and seen[3].text == "akb_off_noFarm!", "Gastgeber: ohne Hof geht nichts")
g_currentMission.farmId = 1
g_currentMission.playerNickname = nil
AK.sendBookAction("accept", "c4")
check(#seen == 4 and calls[#calls].playerName == "", "ohne Namen leerer Text statt nil")

-- Kartenwechsel: offene Antworten sind weg
g_dedicatedServer, g_client = {}, nil
answers(anna)
ask(anna, "accept", "c1")
T.serverReceive()
T.listener:deleteMap()
AK.broadcastState()
check(#answers(anna) == 0, "nach dem Kartenwechsel keine alten Antworten")

return finish()

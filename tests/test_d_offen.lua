-- "Vor dem Schlafen noch offen": nur, was in diesem Monat zu tun ist oder mit dem Monatswechsel verfaellt
local AK = Auftragsketten
local check, finish = T.suite()
g_fillTypeManager.getFillTypeByName = function() return nil end

g_currentMission.environment = {currentPeriod = 6, currentDay = 1, dayTime = 0}
g_currentMission.missionInfo.savegameDirectory = nil
Mission00.loadMission00Finished()
g_messageCenter:publish(MessageType.SAVEGAME_LOADED)

AK.book.monthNo = 10
local function step(state, due, extra)
    local st = {type = "baleMission", fieldId = 19, state = state, dueMonth = due, readyMonth = 9, pay = 1000}
    for k, v in pairs(extra or {}) do st[k] = v end
    return st
end
local function add(c)
    c.state = c.state or "active"
    return AK.addContract(c)
end
add({kind = "evening", farmId = 1, customerName = "Walter", steps = {step("ready", 10)}})
add({kind = "season", farmId = 1, customerName = "Walter", steps = {step("running", 11), step("paid", 10), step("pending", 10)}})
add({kind = "grass", farmId = 1, customerName = "Walter", steps = {step("finished", 10), step("running", 10, {optional = true})}})
add({kind = "multi", shared = true, farmId = 2, customerName = "Walter", parties = {{farmId = 1}, {farmId = 2}},
    steps = {step("ready", 10, {farmId = 1}), step("ready", 10, {farmId = 2}), step("ready", 10, {farmId = 0})}})
add({kind = "evening", farmId = 2, customerName = "Walter", steps = {step("ready", 10)}})
add({kind = "evening", state = "offer", farmId = 1, customerName = "Walter", steps = {step("ready", 10)}})
add({kind = "delivery", farmId = 1, customerName = "Walter", delivery = {fillType = "WHEAT", liters = 5000, delivered = 2000, dueMonth = 10, premium = 700}})
add({kind = "delivery", farmId = 1, customerName = "Walter", delivery = {fillType = "WHEAT", liters = 5000, delivered = 0, dueMonth = 11, premium = 700}})
add({kind = "delivery", farmId = 1, customerName = "Walter", delivery = {fillType = "WHEAT", liters = 5000, delivered = 5000, dueMonth = 10, premium = 700}})
add({kind = "lot", farmId = 1, customerName = "Walter", lot = {fillType = "WHEAT", liters = 4000, delivered = 1000, dueMonth = 10, sowFrom = 1}})

local list = AK.getMonthOpen(1)
local texts = {}
for i, r in ipairs(list) do texts[i] = r.text .. " | " .. r.folge .. " | " .. r.ort end
local all = table.concat(texts, "\n")
check(#list == 6, "nur dieser Monat, eigener Hof, offene Menge: " .. #list .. "\n" .. all)
check(string.find(list[1].text, "Feld 19 (Abendkette, Walter)", 1, true) ~= nil, "Text: " .. list[1].text)
check(string.find(list[1].folge, "sonst verfällt der Vertrag, noch ", 1, true) == 1, "Folge: " .. list[1].folge)
check(list[1].ort == "Auftragsbuch, Laufende", "Ort")
check(list[2].folge == "nur noch abrechnen", "fertig: nur abrechnen")
check(string.find(list[3].folge, "freiwillig", 1, true) == 1, "freiwillig")
check(string.find(list[4].text, "Gemeinschaftsauftrag", 1, true) ~= nil and string.find(list[4].folge, "dein Feld", 1, true) ~= nil, "gemeinsam: nur mein Feld")
check(string.find(list[5].folge, "Prämie", 1, true) ~= nil, "Lieferung: " .. list[5].text)
check(string.find(list[6].text, "Festpreis", 1, true) == 1 and list[6].ort == "Auftragsbuch, Markt", "Festpreis")
check(#AK.getMonthOpen(3) == 0 and #AK.getMonthOpen(0) == 0, "anderer oder kein Hof")

AK.book.broken = true
check(#AK.getMonthOpen(1) == 0, "beschaedigtes Buch")
AK.book.broken = false

-- Anmeldung: Server fragt nach Auftraegen, der Spieler-PC liefert
AK.callModules("onStartMission")
check(type(g_currentMission.akIsContractMission) == "function", "Server: Frage nach Vertragsauftraegen")
check(g_currentMission.akIsContractMission({uniqueId = "fremd"}) == false, "fremder Auftrag")
check(g_currentMission.hofOffen == nil, "Dedicated Server meldet keine Zeilen an")
local server = g_server
g_dedicatedServer, g_server = nil, nil
AK.callModules("onStartMission")
check(g_currentMission.hofOffen.auftragsketten == AK.getMonthOpen, "Spieler-PC: Lieferant angemeldet")
AK.bookReceived = false
check(#AK.getMonthOpen(1) == 0, "Mitspieler ohne Stand: nichts")
AK.bookReceived = true
check(#AK.getMonthOpen(1) == 6, "Mitspieler mit Stand")
g_dedicatedServer, g_server = {}, server
return finish()

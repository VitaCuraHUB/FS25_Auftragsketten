-- Etappe 1 und 2 des Hofmenues: Liefergeld in zwei Zahlen, kleine Lieferungen eingeklappt, vier Zeilen, Kunden mit Erledigt,
-- "Heute" (hofMenu.heute.ak), Sprungziele, Bruecke hofBuchLiefert, Hofpost statt Einblendung
local AK, M, V = Auftragsketten, AKBookMenu, AKBookView
local check, finish = T.suite()
local W = dofileFn("book_world.lua")
dofileFn("book_fakes.lua")
dofileFn("book_demo.lua")
AK.settings = {maxActiveChainsPerFarm = 99, maxRunningSteps = 99}
AKBookDemo.fill()

local function find(list, key)
    for i, e in ipairs(list) do if e.key == key then return e, i end end
    return nil
end
local function offers() return AK.getBookEntries("offers", 1) end
local function delivery(id, premium, extra)
    local c = {kind = "delivery", state = "offer", customerName = "Otto", offerUntil = AK.cal.monthNo() + 1,
        delivery = {fillType = "WHEAT", liters = 1000, stationId = "mill1", price = 0.5, premium = premium, dueMonth = AK.cal.monthNo() + 2}}
    for k, v in pairs(extra or {}) do c[k] = v end
    return AK.getContract(AK.addContract(c))
end

---------------------------------------------------------------- Lieferungen: zwei Zahlen, kleine eingeklappt
local big, small = delivery(1, 2000), delivery(2, 300)
AK.smallShowAll = false
local list = offers()
local e = find(list, "c" .. big.id)
check(e.moneyLine == "Ware ca. 500 EUR + 2000 EUR extra", "zwei Zahlen: " .. tostring(e.moneyLine))
check(find(list, "c" .. small.id) == nil, "unter 1.000 EUR extra: eingeklappt")
local more, at = find(list, "smallMore")
check(more ~= nil and list[at - 1].header and string.find(list[at - 1].title, "Wenn ihr sowieso hinfahrt (", 1, true) == 1
    and at == #list, "Sammelzeile ganz unten")
AK.smallShowAll = true
list = offers()
local shown, pos = find(list, "c" .. small.id)
check(shown ~= nil and pos > select(2, find(list, "smallMore")), "aufgeklappt darunter")
AK.smallShowAll = false

-- vier Zeilen ganz oben, die Frist nicht noch einmal
e = find(offers(), "c" .. big.id)
local names = {}
for i = 1, 4 do names[i] = e.rows[i].c1 end
check(table.concat(names, ",") == "Du bekommst,Du tust,Bis,Am Ende", "vier Zeilen: " .. table.concat(names, ","))
check(e.rows[2].c2 == "1000 l Weizen an " .. AK.customerName(big) .. " verkaufen", "Du tust: " .. e.rows[2].c2)
for _, r in ipairs(e.rows) do check(r.c1 ~= "Fertig bis", "keine zweite Frist") end
for _, entry in ipairs(offers()) do
    if not entry.header and entry.key ~= "smallMore" and string.sub(entry.key, 1, 2) ~= "s:" then
        check(entry.rows[1].c1 == "Du bekommst" or entry.rows[2].c1 == "Du bekommst", "Karte bei " .. entry.key)
    end
end

-- Gruppe: ein Eintrag mit Teilen
local group = "order:T1:1:1"
local p1 = delivery(3, 600, {group = group, forFarmId = 1})
local p2 = delivery(4, 600, {group = group, forFarmId = 1})
local g = find(offers(), "b:" .. group)
check(g ~= nil and string.find(g.title, "(2 Teile)", 1, true) ~= nil, "ein Eintrag mit 2 Teilen: " .. tostring(g and g.title))
check(g.moneyLine == "Ware ca. 1000 EUR + 1200 EUR extra" and g.actions[1].options[1].id == "accept", "Summe getrennt, Annehmen wie bisher")
AK.dropOffer(p1)
AK.dropOffer(p2)

---------------------------------------------------------------- Seite: Zellenart, Sammelzeile, Kunden und Erledigt
g_dedicatedServer = nil
local menu = W.newMenu(true)
M.install()
local frame = menu.akbBookFrame
frame:onFrameOpen()
local i = select(2, find(frame.akbEntries, "c" .. big.id))
check(frame:getCellTypeForItemInSection(frame.akbList, 1, i) == "money", "eigene Zelle fuer Lieferungen")
local fold = find(frame.akbEntries, "smallMore")
frame:akbPress(fold, fold.actions[1])
check(AK.smallShowAll == true and find(frame.akbEntries, "c" .. small.id) ~= nil, "Zeigen klappt auf")
AK.smallShowAll = false
check(#M.TABS == 3 + 1 and M.TABS[3] == "customers" and M.TABS[4] == "market", "Reiter Erledigt ist weg")
local customers = AK.getBookEntries("customers", 1)
local head, done = false, false
for _, x in ipairs(customers) do
    head = head or x.header and x.title == "Erledigt"
    done = done or head and string.sub(x.key, 1, 1) == "c"
end
check(head and done, "Gruppe Erledigt unter Kunden")
check(AK.text("akb_title") == "AUFTRÄGE – Womit verdienen wir Geld?", "Seitentitel")

---------------------------------------------------------------- Heute
local server = g_server
g_dedicatedServer, g_server = nil, nil
local refreshed = 0
g_currentMission.hofMenu = {api = 1, heute = {}, ziel = {}, neu = function(id) if id == "ak" then refreshed = refreshed + 1 end end}
AK.callModules("onStartMission")
local heute = g_currentMission.hofMenu.heute.ak
check(heute == AK.getHeute, "Anbieter angemeldet")
AK.bookReceived = false
check(heute(1) == nil, "ohne Stand: nil")
AK.bookReceived = true
M.onDataChanged()
check(refreshed >= 1, "neuer Stand: hofMenu.neu " .. refreshed)
check(#heute(0) == 0, "ohne Hof: leer")

local now = AK.cal.monthNo()
local due = AK.getContract(AK.addContract({kind = "delivery", state = "active", farmId = 1, customerName = "Otto",
    delivery = {fillType = "MILK", liters = 1000, delivered = 0, stationId = "mill1", price = 1, premium = 1500, dueMonth = now}}))
local later = AK.getContract(AK.addContract({kind = "delivery", state = "active", farmId = 1, customerName = "Otto",
    delivery = {fillType = "WHEAT", liters = 1000, delivered = 0, stationId = "mill1", price = 1, premium = 1500, dueMonth = now + 3}}))
local lines = heute(1)
local m = find(lines, "hof:ak:c" .. due.id)
local l = find(lines, "hof:ak:c" .. later.id)
check(m ~= nil and m.block == "muss" and m.rechts == "bis Monatsende" and m.revier == "tiere", "Frist diesen Monat: muss")
local sonst
for _, row in ipairs(m.blatt) do if row[1] == "Sonst" then sonst = row[2] end end
check(sonst ~= nil and string.find(sonst, "1500 EUR", 1, true) ~= nil, "Folge in Euro: " .. tostring(sonst))
check(l ~= nil and l.block == "lohnt" and l.rechts == "1500 EUR" and l.ort == "Aufträge, Laufende", "spaeter: lohnt")
local n, offerLine = 0, nil
for _, x in ipairs(lines) do
    check(string.sub(x.key, 1, 7) == "hof:ak:", "Vorsilbe: " .. x.key)
    check(x.block == "muss" or x.block == "lohnt", "nur muss und lohnt")
    n = n + (x.key == "hof:ak:c" .. due.id and 1 or 0)
    offerLine = x.key == "hof:ak:angebote" and x or offerLine
end
check(n == 1, "jeder Vertrag nur einmal")
check(offerLine ~= nil and string.find(offerLine.text, "Angebote", 1, true) ~= nil, "eine Sammelzeile fuer Angebote")

-- Sprung: Ziel oeffnet das Auftragsbuch beim Vertrag
local went
g_inGameMenu.goToPage = function(_, page) went = page end
g_currentMission.hofMenu.ziel[l.ziel]()
check(went == frame and frame.akbTab == M.TAB_ACTIVE and frame.akbSelectedKey == "c" .. later.id, "Dorthin")

-- Festpreis: "Dorthin" landet auf der Seite "Hof" im Reiter Markt, auch wenn die Seite schon offen ist
local lot = AK.getContract(AK.addContract({kind = "lot", state = "active", farmId = 1,
    lot = {fillType = "WHEAT", liters = 1000, delivered = 0, price = 1, dueMonth = now}}))
local oldBoard, opened, tabs = g_inGameMenu.srBoardFrame, 0, {}
local board = {srExtraApi = 1, srSetTab = function(_, tab) table.insert(tabs, tab) end}
g_inGameMenu.srBoardFrame = board
local fix = find(heute(1), "hof:ak:c" .. lot.id)
check(fix ~= nil and fix.block == "muss", "Festpreis laeuft ab: muss")
g_inGameMenu.goToPage = function(menu_, page) opened = opened + 1; menu_.currentPage = page end
g_inGameMenu.currentPage = board
g_currentMission.hofMenu.ziel[fix.ziel]()
check(opened == 0 and #tabs == 1 and tabs[1] == 5, "schon auf der Seite: Reiter Markt, " .. tostring(tabs[1]))
g_inGameMenu.currentPage = frame
g_currentMission.hofMenu.ziel[fix.ziel]()
check(opened == 1 and g_inGameMenu.currentPage == board and tabs[2] == 5, "von woanders: Seite und Reiter")
g_inGameMenu.srBoardFrame = oldBoard
AK.getContract(lot.id).state = "done"

-- Anbieter mit Knopf (Stallbesuch) unter lohnt, Umbenennen allein zaehlt nicht
local realEntries = AK.special.getEntries
AK.special.getEntries = function()
    return {{key = "s:stall:herds", provider = "stall", revier = "stall", title = "Eure Herden",
        buttons = {{id = "invite", text = "Besuch einladen"}, {id = "rename", text = "Name"}}},
        {key = "s:x:y", provider = "x", title = "Nur Name", buttons = {{id = "rename", text = "Name"}}}}
end
lines = heute(1)
local visit = find(lines, "hof:ak:s:stall:herds")
check(visit ~= nil and visit.block == "lohnt" and visit.revier == "tiere" and visit.text == "Eure Herden: Besuch einladen", "Besuch")
check(find(lines, "hof:ak:s:x:y") == nil, "nur Umbenennen: keine Zeile")
AK.special.getEntries = realEntries

-- Beitritt: mit Wirt keine eigene Erinnerung
g_currentMission.hofMenu.wirt = 1
local shownBefore = #(T.notes or {})
local reminded = 0
local realShow = AK.showNotification
AK.showNotification = function() reminded = reminded + 1 end
for _ = 1, 8 do AK.callModules("onSecond") end
check(reminded == 0, "Wirt da: keine Beitrittsmeldung")
g_currentMission.hofMenu.wirt = nil
AK.callModules("onStartMission")
for _ = 1, 8 do AK.callModules("onSecond") end
check(reminded == 1, "ohne Wirt wie bisher")
AK.showNotification = realShow
g_dedicatedServer, g_server = {}, server

---------------------------------------------------------------- Server: Bruecke und Post
AK.isInitialized = true
AK.callModules("onStartMission")
local liefert = g_currentMission.hofBuchLiefert
g_fillTypeManager.getFillTypeNameByIndex = function(_, index) return index end
local milk, wheat = "MILK", "WHEAT"
check(type(liefert) == "function", "Bruecke angemeldet")
AK.addContract({kind = "delivery", state = "active", farmId = 1, customerName = "Otto",
    delivery = {fillType = "MILK", liters = 1000, delivered = 0, stationId = "mill1", price = 1, premium = 1500, dueMonth = now}})
AK.addContract({kind = "delivery", state = "active", farmId = 1, customerName = "Otto",
    delivery = {fillType = "WHEAT", liters = 1000, delivered = 0, stationId = "mill1", price = 1, premium = 1500, dueMonth = now}})
check(liefert(1, milk, "mill1") == true and liefert(1, wheat, "mill1") == true, "laufender Liefervertrag zaehlt")
check(liefert(1, milk, "anderswo") == false and liefert(2, milk, "mill1") == false, "andere Stelle, anderer Hof")
check(liefert(1, milk, nil) == true, "ohne Stelle")

check(type(g_currentMission.hofNachbarn) == "function", "Nachbarn angemeldet")
local realLands = g_farmlandManager
g_farmlandManager = {}
local function land(name, title) return {getNPC = function() return name ~= nil and {name = name, title = title} or nil end} end
g_farmlandManager.farmlands = {land("NPC_B", "Walter"), land("NPC_A", "Katie"), land("NPC_B", "Walter"), land(nil), {}}
local n = g_currentMission.hofNachbarn()
check(#n == 2 and n[1].name == "NPC_A" and n[1].title == "Katie" and n[2].title == "Walter", "Nachbarn einmal, fest sortiert")
g_farmlandManager = realLands

local posts = {}
g_currentMission.hofPost = function(farmId, entry) table.insert(posts, {farmId, entry}) end
local sent = 0
local realBroadcast = AK.broadcast
AK.broadcast = function() sent = sent + 1 end
AK.notify(1, "akb_all_shared", "Weizen")
check(#posts == 1 and sent == 0 and posts[1][2].art == "info" and posts[1][2].ort == "Aufträge, Angebote"
    and string.find(posts[1][2].text, "Weizen", 1, true) ~= nil, "neues Angebot nur in die Post")
AK.notify(1, "akb_farm_lastDay", "x", 1)
check(#posts == 1 and sent == 1, "Frist bleibt eine Meldung")
g_currentMission.hofPost = nil
AK.notify(1, "akb_all_shared", "Weizen")
check(sent == 2, "ohne Post wie bisher")
AK.broadcast = realBroadcast

-- ohne "Unser Hof" liegt der Markt im Auftragsbuch: die Meldung nennt den richtigen Ort
local texts = {}
local realNote = g_currentMission.addIngameNotification
g_currentMission.addIngameNotification = function(_, _, text) table.insert(texts, text) end
g_inGameMenu.srBoardFrame = nil
AK.showNotification(0, "akb_farm_lots", {"Weizen"})
g_inGameMenu.srBoardFrame = {srExtraApi = 1}
AK.showNotification(0, "akb_farm_lots", {"Weizen"})
check(texts[1] == "Neue Festpreise (Aufträge, Markt): Weizen." and texts[2] == "Neue Festpreise (Hof, Markt): Weizen.",
    "Ort der Festpreise: " .. tostring(texts[1]) .. " / " .. tostring(texts[2]))
g_currentMission.addIngameNotification = realNote
return finish()

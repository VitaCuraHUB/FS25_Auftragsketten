-- Menueseite im nachgebauten Spielmenue: Einhaengen, Reiter, Auswahl, Knoepfe, Rueckfragen, Antworten, Karte
local AK, M, V = Auftragsketten, AKBookMenu, AKBookView
local check, finish = T.suite()
local W = dofileFn("book_world.lua")
local F = dofileFn("book_fakes.lua")
dofileFn("book_demo.lua")
AK.settings = {maxActiveChainsPerFarm = 99, maxRunningSteps = 99}   -- in den Beispielen laeuft mehr, als ein Hof darf

local function logged(text)
    for _, line in ipairs(T.log) do if string.find(line, text, 1, true) ~= nil then return true end end
    return false
end
local function orderOf(list, pick)
    local names = {}
    for _, item in ipairs(list) do table.insert(names, pick(item).name) end
    return table.concat(names, " ")
end
local function checkOrder(menu, want, text)
    check(orderOf(menu.pagingElement.elements, function(x) return x end) == want
        and orderOf(menu.pagingElement.pages, function(x) return x.element end) == want
        and orderOf(menu.pageFrames, function(x) return x end) == want, text)
end

---------------------------------------------------------------- Einhaengen

g_dedicatedServer = {}
local menu = W.newMenu(false)
FSBaseMission.onStartMission(g_currentMission)
check(menu.akbBookFrame == nil, "Dedicated Server: keine Seite")
g_dedicatedServer = nil
AK.callModules("onStartMission")
checkOrder(menu, "map other akbBookFrame settings", "ohne Unser Hof: vor den Einstellungen")
check(menu.tabs[menu.akbBookFrame] == AK.MOD_DIR .. "gui/akBookIcon.dds", "Symbol")
AK.callModules("onStartMission")
checkOrder(menu, "map other akbBookFrame settings", "zweimal gestartet: nur eine Seite")
AK.callModules("onDeleteMap")
menu = W.newMenu(true)
M.install()
checkOrder(menu, "map board akbBookFrame other settings", "hinter Unser Hof")
AKBookDemo.fill()
local frame = menu.akbBookFrame

---------------------------------------------------------------- Hilfen

local list, detail = frame.akbList, frame.akbDetailList
local function button(key)
    for _, b in ipairs(frame:getMenuButtonInfo()) do if b.inputAction == key then return b end end
    return nil
end
local function press(key)
    local b = button(key)
    if b ~= nil and not b.disabled then b.callback() end
end
local function current() return frame.akbEntries[frame.akbSelected] end
local function select(key)
    for i, e in ipairs(frame.akbEntries) do if e.key == key then list:setSelectedIndex(i) return end end
    error("nicht in der Liste: " .. key)
end
local function wait(ms)
    for _ = 1, ms / 100 do g_time = g_time + 100; frame:update(100) end
end
---gibt es im Detailfeld eine Zeile mit diesem Text?
local function shows(text)
    for _, cell in ipairs(detail.cells) do
        for _, e in ipairs(cell.children) do
            if e.text ~= nil and string.find(e.text, text, 1, true) ~= nil then return true end
        end
    end
    return false
end
local function sent() return #F.sent end

---------------------------------------------------------------- Oeffnen, Reiter, Auswahl

frame:onFrameOpen()
check(frame.akbTab == 1 and current().key == "c1" and list.selected == 2, "offen: erstes Angebot, nicht die Gruppenzeile")
check(frame.akbDetailTitle.text == "Abendkette Feld 1" and frame.akbDetailImage.image == "npc_FARMER.dds" and shows("92620") == false and shows("97520 EUR"), "Detailfeld zeigt den Vertrag")
list:setSelectedIndex(1)
check(current().key == "c1" and list.selected == 2, "Gruppenzeile oben: zurueck zum Eintrag")
select("c3")
list:setSelectedIndex(5)
check(current().key == "c4", "Gruppenzeile beim Runtergehen: der naechste Eintrag")
list:setSelectedIndex(5)
check(current().key == "c3", "Gruppenzeile beim Hochgehen: der vorige Eintrag")

frame:onClickAkbTab2()
check(frame.akbTab == 2 and frame.akbPaging:getState() == 2 and current().key == "c11", "Reiter Laufende")
check(frame.akbTabs[2]:getIsSelected() and not frame.akbTabs[1]:getIsSelected(), "der offene Reiter ist markiert")
frame.akbPaging:setState(3)
frame:onAkbPaging(3)
check(frame.akbTab == 3 and frame.akbDetailTitle.text == "Noah" and #frame:getMenuButtonInfo() == 1, "Kunden: nur Zurueck")
local doneGroup, doneAfter = false, false
for _, e in ipairs(frame.akbEntries) do
    doneGroup = doneGroup or e.header and e.title == "Erledigt"
    doneAfter = doneAfter or doneGroup and e.key == "c20"
end
check(doneGroup and doneAfter, "Erledigtes als Gruppe unter den Kunden")

-- alle Beispiele in allen Reitern: nichts ist breiter als seine Zelle, nichts endet mit Punkten
local overflow, dots, cells, tooDeep = {}, 0, 0, {}
local function measure(e)
    local text = e:overflow()
    if text ~= nil then table.insert(overflow, text) end
    if e.text ~= nil and (string.find(e.text, "...", 1, true) ~= nil or string.find(e.text, "\226\128\166", 1, true) ~= nil) then dots = dots + 1 end
    cells = cells + (e.text ~= nil and 1 or 0)
    for _, child in ipairs(e.children) do measure(child) end
end
local HEIGHTS = {}
for _, node in ipairs(detail.node.children) do HEIGHTS[node.attrs.name] = W.heightOf(node.attrs.profile) end
local listHeight = tonumber(string.match(detail.node.attrs.size, "(%d+)px$"))
for tab = 1, 3 do
    frame:akbSetTab(tab)
    for _, cell in ipairs(list.cells) do measure(cell) end
    for i, e in ipairs(frame.akbEntries) do
        if not e.header then
            list:setSelectedIndex(i)
            for _, cell in ipairs(detail.cells) do measure(cell) end
            measure(frame.akbDetailTitle)
            measure(frame.akbDetailStatus)
            local height = 0
            for _, line in ipairs(frame.akbLines) do
                height = height + HEIGHTS[V.cellOf(line)]
                if line.kind == "total" then
                    if height > listHeight then table.insert(tooDeep, e.title .. " " .. height) end
                    break
                end
            end
        end
    end
end
check(#overflow == 0, "keine Zelle zu schmal: " .. tostring(overflow[1]))
check(dots == 0 and cells > 1000, "nirgends drei Punkte (" .. cells .. " Texte)")
check(#tooDeep == 0, "Gesamtsumme immer ohne Rollen zu sehen: " .. tostring(tooDeep[1]))
check(frame.akbLastError == nil, "kein Fehler beim Zeichnen: " .. tostring(frame.akbLastError))

---------------------------------------------------------------- Auswahl bleibt beim selben Vertrag

frame:akbSetTab(1)
select("c7")
AK.book.contracts[1] = nil
AK.book.contracts[2] = nil
M.onDataChanged()
check(current().key == "c7" and list.selected == frame.akbSelected, "Liste verschoben: derselbe Vertrag bleibt gewaehlt")
local reloads = list.reloads
wait(3000)
check(list.reloads == reloads, "nichts geaendert: nichts neu gezeichnet")
AK.getContract(7).bonusPercent = 36
wait(1000)
check(list.reloads == reloads + 1 and current().key == "c7", "Aenderung ohne Nachricht: spaetestens nach einer Sekunde da")
AK.book.contracts[7] = nil
M.onDataChanged()
check(current() ~= nil and not current().header, "gewaehlter Vertrag weg: ein Nachbar")
detail.viewOffset = 50
M.onDataChanged()
check(detail.viewOffset == 50, "derselbe Vertrag behaelt den Rollstand")
select("c4")
check(detail.viewOffset == 0, "ein anderer beginnt oben")
frame:onFrameClose()
AK.book.contracts[3] = nil
reloads = list.reloads
M.onDataChanged()
wait(2000)
check(list.reloads == reloads, "geschlossen: zeichnet nichts")

---------------------------------------------------------------- Knoepfe

AKBookDemo.fill()
frame:onFrameOpen()
select("c1")
check(#frame:getMenuButtonInfo() == 4 and button("SPACE").text == "Annehmen" and button("X").text == "Mit Leihger\195\164ten"
    and button("C").showWhenPaused, "Tasten: Leertaste, X, C")
press("SPACE")
check(sent() == 1 and F.sent[1][1] == "accept" and F.sent[1][2] == "c1" and F.sent[1][3] == 0 and #W.dialogs == 0, "Annehmen ohne Rueckfrage gesendet")
check(button("SPACE").disabled and button("X").disabled and not button("C").disabled, "bis zur Antwort grau, die Karte geht")
press("SPACE")
check(sent() == 1, "kein zweites Mal")
wait(4000)
check(not button("SPACE").disabled, "keine Antwort: nach drei Sekunden wieder frei")

-- Antwort: Vertrag laeuft
press("SPACE")
local c = AK.getContract(1)
c.state, c.farmId, c.steps[1].farmId, c.steps[1].state = "active", 1, 1, "queued"
M.onDataChanged()
M.onResult(true, "Angenommen.", 1)
check(frame.akbTab == 2 and current().key == "c1" and frame.akbDetailStatus.text == "Angenommen.", "angenommen: unter Laufende gewaehlt, Antwort steht da")
check(button("BACKSPACE") ~= nil and not button("BACKSPACE").disabled, "danach sind die Knoepfe frei")
M.showMessage("Meldung an den Hof")
check(frame.akbDetailStatus.text == "Angenommen.", "die eigene Antwort geht vor")
wait(9000)
check(frame.akbDetailStatus.text ~= "Angenommen.", "die Antwort verschwindet wieder")
local good = frame.akbDetailStatus.color[1]
M.showMessage("Meldung an den Hof", true)
check(frame.akbDetailStatus.text == "Meldung an den Hof" and frame.akbDetailStatus.color[1] ~= good, "Meldung an den Hof steht auf der offenen Seite, schlechte orange")

-- Absage
frame:akbSetTab(1)
select("c4")
press("SPACE")
M.onResult(false, "Zu spaet.", 4)
check(W.lastDialog().text == "Zu spaet." and not button("SPACE").disabled and frame.akbTab == 1, "Absage: Dialog, Reiter bleibt, Knoepfe frei")

-- graue Knoepfe mit Grund
F.off = {accept = {"akb_off_limit", {3}}}
M.onDataChanged()
check(button("SPACE").disabled and not button("X").disabled and shows("Annehmen geht gerade nicht: Euer Hof hat schon 3 laufende"), "grauer Knopf mit Grund im Detailfeld")
local before = sent()
button("SPACE").callback()
check(sent() == before, "grauer Knopf sendet nichts")
F.off = {}
M.onDataChanged()

-- Leihgeraete: Rueckfrage
press("X")
local dialog = W.lastDialog()
check(dialog.kind == "yesNo" and sent() == before and string.find(dialog.text, "Miete: 1300 EUR", 1, true) ~= nil, "Leihen: erst fragen")
dialog.callback(false)
check(sent() == before, "Nein: nichts gesendet")
press("X")
W.lastDialog().callback(true)
check(sent() == before + 1 and F.sent[sent()][1] == "acceptLease", "Ja: gesendet")
wait(4000)

-- mehrere Felder: Auswahl
frame:akbSetTab(2)
select("c14")
press("SPACE")
dialog = W.lastDialog()
check(dialog.kind == "option" and #dialog.options == 2 and dialog.options[2] == "Feld 21: Ernten, 15430 EUR", "zwei Felder: erst fragen, welches")
before = sent()
dialog.callback(0)
check(sent() == before, "Auswahl abgebrochen")
dialog.callback(2)
check(sent() == before + 1 and F.sent[sent()][3] == 3, "das gewaehlte Feld")
wait(4000)
press("X")
W.lastDialog().callback(1)
dialog = W.lastDialog()
check(dialog.kind == "yesNo" and sent() == before + 1, "Feld gewaehlt, mit Leihgeraeten: noch eine Frage")
dialog.callback(true)
check(F.sent[sent()][1] == "startLease" and F.sent[sent()][3] == 2, "Start mit Leihgeraeten")
wait(4000)

-- Kuendigen
select("c11")
before = sent()
press("BACKSPACE")
dialog = W.lastDialog()
check(dialog.kind == "yesNo" and sent() == before and dialog.title == "Vertrag k\195\188ndigen", "Kuendigen fragt immer")
W.farmId = 2
dialog.callback(true)
check(sent() == before, "Hof waehrend der Frage gewechselt: nichts gesendet")
W.farmId = 1
press("BACKSPACE")
W.lastDialog().callback(true)
check(sent() == before + 1 and F.sent[sent()][1] == "cancel" and F.sent[sent()][2] == "c11", "gekuendigt")
wait(4000)
W.farmId = 2
wait(1000)
check(current() == nil or current().key ~= "c11", "anderer Hof: andere Vertraege")
W.farmId = 1
wait(1000)

---------------------------------------------------------------- Karte

frame:akbSetTab(2)
select("c14")
press("C")
check(menu.currentPage == menu.pageMapOverview and menu.pageMapOverview.ingameMap.center[1] == 190 and menu.pageMapOverview.ingameMap.zoomTarget == M.MAP_ZOOM,
    "Karte offen und auf dem Feld")
local marks = 0
for h in pairs(W.marks) do marks = marks + 1; check(h.field ~= nil, "Markierung haengt an einem Feld") end
check(marks == 3 and M.isMarked("c14"), "alle offenen Felder markiert")
frame:onFrameOpen()
frame:akbSetTab(2)
select("c14")
check(button("C").text == "Markierung l\195\182schen", "derselbe Knopf nimmt sie weg")
press("C")
check(next(W.marks) == nil and g_currentMission.currentMapTargetHotspot == nil and button("C").text == "Auf Karte zeigen", "Markierung weg")
select("c16")
press("C")
check(menu.pageMapOverview.ingameMap.center[1] == 500 and next(W.marks) == nil, "Verkaufsstelle: ihr eigenes Symbol, kein neues")
g_currentMission.currentMapTargetHotspot = nil
check(not M.isMarked("c16"), "Ziel erreicht: das Spiel hat es weggenommen")
AK.getContract(16).delivery.stationId = "weg"
M.onDataChanged()
press("C")
check(W.lastDialog().text == AK.text("akb_map_none"), "Stelle unbekannt: Hinweis")
-- laufende Ernte: Feld oder Abladestelle?
local map = menu.pageMapOverview.ingameMap
AK.getContract(11).steps[2].mission.sellingStation = W.mill
frame:onFrameOpen()
frame:akbSetTab(2)
select("c11")
press("C")
dialog = W.lastDialog()
check(dialog.kind == "option" and #dialog.options == 2 and string.find(dialog.options[2], "Getreidemuehle Goldcrest Valley", 1, true) ~= nil, "erst fragen, was")
map.center = nil
dialog.callback(0)
check(map.center == nil and not M.isMarked("c11"), "Auswahl abgebrochen")
dialog.callback(2)
check(map.center[1] == 500 and M.isMarked("c11"), "Abladestelle auf der Karte")
frame:onFrameOpen()
press("C")
check(not M.isMarked("c11"), "Markierung wieder weg")
press("C")
W.lastDialog().callback(1)
check(map.center[1] ~= 500 and M.isMarked("c11") and next(W.marks) ~= nil, "das Feld geht auch")
M.removeMark()

-- Mitspieler: ein spaeter gebautes Gebaeude hat dort eine andere uniqueId, gefunden wird es am Ort
local delivery, built = AK.getContract(16).delivery, {x = 1210, z = 1320}
delivery.stationId, delivery.x, delivery.z = "server7", built.x + 0.2, built.z
table.insert(W.stations, {isSellingPoint = true, getName = function() return "Neue Muehle" end, getEffectiveFillTypePrice = function() return 1 end,
    owningPlaceable = {rootNode = built, getUniqueId = function() return "client3" end, getOwnerFarmId = function() return 0 end,
        spec_hotspots = {mapHotspots = {{getWorldPosition = function() return 1200, 1300 end}}}}})
M.onDataChanged()
select("c16")
press("C")
check(map.center[1] == 1200 and M.isMarked("c16") and #W.dialogs == 0, "gefunden und markiert")
M.removeMark()
W.stations[2] = nil
press("C")
check(map.center[1] == built.x + 0.2 and M.mark == nil and #W.dialogs == 0, "kein Gebaeude da: die Karte zeigt trotzdem den Ort")

menu.pageMapOverview.ingameMap.zoom = nil
select("c12")
press("C")
check(M.isMarked("c12") and logged("Karte: "), "Karte laesst sich nicht stellen: Markierung bleibt")

---------------------------------------------------------------- Leer, Fehler, Schalter

AK.book = AK.newBook()
frame:onFrameOpen()
for tab, name in ipairs(M.TABS) do
    frame:akbSetTab(tab)
    check(frame.akbDetailTitle.text == "Nichts da" and shows(string.sub(AK.text("akb_empty_" .. name), 1, 30)) and #frame:getMenuButtonInfo() == 1,
        "leerer Reiter: " .. name)
end
AK.book.broken = true
frame:akbSetTab(1)
check(shows(string.sub(AK.text("akb_err_broken"), 1, 30)), "Spielstand nicht lesbar: steht statt der Angebote da")
AK.book.broken = false
check(frame.akbLastError == nil, "bis hier kein Fehler: " .. tostring(frame.akbLastError))
AKBookDemo.fill()
local real = AK.getBookEntries
AK.getBookEntries = function() error("Absicht") end
wait(3000)
check(logged("Fehler im Auftragsbuch"), "Fehler steht im Log, das Menue laeuft weiter")
T.log = {}
AK.getBookEntries = real
AK.settings.bookCustomers = false
frame:akbSetTab(3)
frame:onFrameOpen()
check(frame.akbTabs[3].text == "Erledigt" and #frame.akbPaging.texts == 3, "Kunden abgeschaltet: der Reiter heisst Erledigt")
frame.akbPaging:setState(3)
frame:onAkbPaging(3)
check(frame.akbTab == 3 and frame.akbEntries[1].header and frame.akbEntries[1].title == "Erledigt", "nur das Erledigte")
AK.settings.bookCustomers = true
frame:onFrameOpen()
check(frame.akbTabs[3].text == "Kunden" and frame.akbPaging:getState() == 3, "wieder da, offener Reiter bleibt")

-- Antwort bei geschlossener Seite
frame:onFrameClose()
local notes = #T.notifications
M.onResult(false, "Zu spaet.", 1)
M.showMessage("x")
check(#T.notifications == notes + 1 and #W.dialogs == 0, "Seite zu: Antwort als Meldung")
AK.callModules("onDeleteMap")
check(M.frame == nil and M.mark == nil, "Karte weg: nichts bleibt")
M.onDataChanged()
---------------------------------------------------------------- Fabriken der Karte: erst das Produkt, dann die Menge

W.dialogs, W.farmId = {}, 1
wait(9000)
local sentBefore = sent()
frame:akbPress({key = "c1"}, {id = "process", text = "Verarbeiten lassen", options = {
    {text = "A", options = {{arg = 11, text = "a1"}, {arg = 12, text = "a2"}}}, {text = "B", options = {{arg = 21, text = "b1"}}}}})
dialog = W.lastDialog()
check(dialog.kind == "option" and #dialog.options == 2 and dialog.options[2] == "B", "erst das Produkt")
dialog.callback(1)
dialog = W.lastDialog()
check(dialog.kind == "option" and dialog.options[2] == "a2" and sent() == sentBefore, "dann die Menge")
dialog.callback(2)
check(sent() == sentBefore + 1 and F.sent[sent()][1] == "process" and F.sent[sent()][3] == 12, "gesendet mit der Wahl")

---------------------------------------------------------------- Sammelzeile der Fabriken: nur Anzeige, nichts an den Server
wait(9000)
sentBefore = sent()
local dialogs = #W.dialogs
frame:akbPress({key = "tollMore"}, {id = "tollFold", arg = 0, text = "Alle zeigen"})
check(AK.tollShowAll == true and sent() == sentBefore and #W.dialogs == dialogs, "Alle zeigen: nur an diesem PC")
frame:akbPress({key = "tollMore"}, {id = "tollFold", arg = 0, text = "Einklappen"})
check(AK.tollShowAll == false and sent() == sentBefore, "Einklappen")
AK.tollShowAll = true
AK.callModules("onDeleteMap")
check(AK.tollShowAll == false, "Karte weg: wieder eingeklappt")

---------------------------------------------------------------- Besonderes: gesendet wird die Kennung, nie die Position
wait(9000)
sentBefore = sent()
frame:akbPress({key = "s:x:y"}, {id = "special", text = "Mitmachen", options = {{arg = 1, id = "half:a:WOOD", text = "Holz"}}})
check(sent() == sentBefore + 1 and F.sent[sent()][3] == "half:a:WOOD", "Kennung gesendet: " .. tostring(F.sent[sent()][3]))

return finish()

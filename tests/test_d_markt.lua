-- Markt: auf der Seite "Unser Hof" (AKMarket.lua) und als Reiter im Auftragsbuch, wenn diese Seite das nicht kann
local AK, M = Auftragsketten, AKBookMenu
local check, finish = T.suite()
local W = dofileFn("book_world.lua")
local F = dofileFn("book_fakes.lua")
dofileFn("book_demo.lua")

g_fruitTypeManager.getFruitTypeByName = function() return {name = "WHEAT", literPerSqm = 0.89, fillType = g_fillTypeManager:getFillTypeByName("WHEAT")} end
AK.lots.getOwnArea = function() return 4 end
AK.settings = {marketReport = true, bookLots = true}
g_dedicatedServer = nil

local function fill()
    AKBookDemo.fill()
    AK.book.market, AK.book.marketNext = {WHEAT = -12, STRAW = 9}, {}
    local month = AK.cal.monthNo()
    return AK.addContract({kind = "lot", state = "offer", fruit = "WHEAT", offerUntil = month + 2,
        lot = {fillType = "WHEAT", price = 0.85, percent = 15, draw = month, sowFrom = month + 1, sowTo = month + 2, harvest = month + 8, dueMonth = month + 15}})
end

---------------------------------------------------------------- ohne "Unser Hof" mit Schnittstelle: Reiter im Buch

local menu = W.newMenu(true)        -- alte ServerRules: Seite da, aber ohne srExtraApi
M.install()
local lot = fill()
local frame = menu.akbBookFrame
frame:onFrameOpen()
check(frame.akbTabs[5].visible ~= false and #frame.akbVisibleTabs == 5, "Reiter Markt im Auftragsbuch")
frame:akbSetTab(M.TAB_MARKET)
local keys = {}
for _, e in ipairs(frame.akbEntries) do keys[e.key] = e end
check(keys.market ~= nil and keys["c" .. lot] ~= nil and keys["c" .. lot].title == "Festpreis: Weizen", "Bericht und Festpreis im Reiter Markt")
for _, tab in ipairs({"offers", "active"}) do
    for _, e in ipairs(AK.getBookEntries(tab, 1)) do
        check(e.key ~= "market" and e.key ~= "c" .. lot, "nicht unter " .. tab)
    end
end
frame.akbPending = {action = "accept", untilTime = g_time + 1000}
M.onResult(true, "ok", lot)
check(frame.akbTab == M.TAB_MARKET, "annehmen: man bleibt im Markt")
AK.settings.marketReport, AK.settings.bookLots = false, false
frame:onFrameOpen()
check(#frame.akbVisibleTabs == 4 and frame.akbTab == 1, "nichts zu zeigen: kein Reiter")
AK.settings.marketReport, AK.settings.bookLots = true, true

---------------------------------------------------------------- mit "Unser Hof"

AK.callModules("onDeleteMap")
g_currentMission.srBoardTabs = nil
menu = W.newMenu(true)
local changed, shown = 0, false
menu.srBoardFrame.srExtraApi = 1
menu.srBoardFrame.srExtraChanged = function() changed = changed + 1 end
menu.srBoardFrame.srExtraShown = function() return shown end
AKMarket.register()                 -- Reihenfolge egal: vor der Seite des Auftragsbuchs
M.install()
lot = fill()
frame = menu.akbBookFrame
frame:onFrameOpen()
check(#frame.akbVisibleTabs == 4, "mit Unser Hof: kein Reiter Markt im Buch")
local provider = g_currentMission.srBoardTabs.auftragsMarkt
check(provider.title == "Markt", "Reiter fuer Unser Hof angemeldet")

local function find(key)
    for _, e in ipairs(provider.entries(1)) do if e.key == key then return e end end
    return nil
end
local e = find("c" .. lot)
check(e ~= nil and e.title == "Festpreis: Weizen" and #e.buttons == 1 and e.buttons[1].text ~= "" and not e.buttons[1].disabled, "Festpreis mit Knopf")
local types = {text = true, header = true, row = true}
local good = e ~= nil
for _, r in ipairs(e.rows) do good = good and types[r[1]] == true and type(r[2]) == "string" end
check(good, "Zeilen in der Form der Seite")
check(find("market").status:find("Gefragt", 1, true) ~= nil and #find("market").buttons == 0, "Marktbericht")

local before = #F.sent
g_time = g_time + 10000
e.buttons[1].run()
check(#F.sent == before + 1, "Annehmen geht ueber die Wege der Auftragsmod")
check(find("c" .. lot).buttons[1].disabled == true and changed > 0, "unterwegs: Knopf grau, Seite neu gezeichnet")
e.buttons[1].run()
check(#F.sent == before + 1, "nicht doppelt")
frame.akbOpen = false
shown = true
local text
InfoDialog = {show = function(s) text = s end}
M.onResult(true, "Festpreis angenommen", lot)
check(text == "Festpreis angenommen", "Antwort als Fenster auf Unser Hof")
text = nil
M.onResult(true, "etwas anderes", lot)
check(text == nil, "ohne eigenen Wunsch kein Fenster")
local n = changed
M.onDataChanged()
check(changed == n + 1, "neuer Stand: Seite neu")

-- schon angenommen: oben der eigene, das Angebot faellt weg; Grenze erreicht: Grund oben
local mine = AK.addContract({kind = "lot", state = "active", farmId = 1, forFarmId = 1, fruit = "WHEAT",
    lot = {fillType = "WHEAT", price = 0.85, percent = 15, liters = 43000, delivered = 0, topUp = 0, draw = AK.cal.monthNo(), sowFrom = AK.cal.monthNo(),
        sowTo = AK.cal.monthNo() + 2, harvest = AK.cal.monthNo() + 8, dueMonth = AK.cal.monthNo() + 15}})
check(find("c" .. mine) ~= nil and find("c" .. lot) == nil and #find("c" .. mine).buttons == 1, "laufender mit Zurueckgeben, Angebot weg")
AK.getContract(mine).lot.fillType = "BARLEY"
e = find("c" .. lot)
check(e ~= nil and e.buttons[1].disabled and e.color == "warn" and e.status:find("Festpreise", 1, true) ~= nil, "Grenze: Grund oben: " .. tostring(e and e.status))
---------------------------------------------------------------- Zurueckgeben heisst nicht kuendigen; ohne Vertragsrecht
AK.getContract(mine).lot.fillType = "WHEAT"
e = find("c" .. mine)
check(e.buttons[1].text == "Zurückgeben", "Knopf beim Festpreis: " .. tostring(e.buttons[1].text))
local state = e.status
W.permission = false
e = find("c" .. mine)
check(e.status == state and e.rows[1][2]:find("keine", 1, true) ~= nil, "ohne Recht: Stand bleibt, Grund in den Zeilen: " .. tostring(e.status))
check(find("c" .. lot) == nil, "ohne Recht: angenommener Festpreis nicht doppelt")
W.permission = true

local ok = AK.lots.has(1, AK.getContract(lot))
check(ok, "der Hof hat diesen Festpreis")

---------------------------------------------------------------- Marktbericht: auf Unser Hof ungekuerzt
local firstFit = AKBookView.firstFit
AKBookView.firstFit = function() return "Gefragt" end
check(find("market").status:find("Gefragt: ", 1, true) == 1, "Marktbericht nennt die Frucht: " .. tostring(find("market").status))
AKBookView.firstFit = firstFit

---------------------------------------------------------------- zurueckgegeben: Verlauf
AK.book.history[1] = {}
AK.closeContract(AK.getContract(mine), "cancelled", "")
local done
for _, d in ipairs(AK.getBookEntries("done", 1)) do if d.key == "c" .. mine then done = d end end
check(done ~= nil and done.duration == "zurückgegeben" and done.status:find("Zurückgegeben", 1, true) == 1, "Verlauf: " .. tostring(done and done.status))
AK.callModules("onDeleteMap")
return finish()

-- Eigene Speicherknoten der Module, neue Felder, unbekannte Knoten und Sorten
local AK = Auftragsketten
local check, finish = T.suite()
T.addWares({"EGG"})
T.tradeWorld()
T.fakeBook()
T.addStation("market", "Markt", {EGG = 1.2, FLOUR = 0.69})
T.startWorld()

local NEW = "/sg/auftragsbuch.xml"
local data, cleared, loads = {value = 7}, {}, 0
AK.registerSaveNode("testnode", {
    save = function(xml, key) setXMLInt(xml, key .. "#value", data.value) end,
    load = function(xml, key) loads = loads + 1; data.value = getXMLInt(xml, key .. "#value") end,
    clear = function(farmId) table.insert(cleared, farmId or "alles"); if farmId == nil then data.value = 0 end end
})
AK.registerSaveNode("kaputt", {
    save = function() error("kaputt") end,
    load = function() error("kaputt") end,
    clear = function() end
})

local c = AK.delivery.addOffer(1, AK.delivery.makeOffer({fillType = "EGG", liters = 300, bonus = 500, group = "g", chapter = 2, revier = "stall",
    groupBonus = 900, occasion = "o", bonusCapShare = 80, notBefore = 3, once = true, months = 2, customerName = "Konditorin"}))
AK.book.done[1] = {EGG = 4}
check(AK.saveBook("/sg"), "speichern trotz kaputtem Knoten")
check(T.files[NEW]["auftragsketten.testnode#value"] == 7, "eigener Knoten unter auftragsketten.<name>")
-- unbekannter Knoten eines anderen Stands
T.files[NEW]["auftragsketten.fremd#x"] = 5
T.files[NEW]["auftragsketten.fremd.kind(0)#y"] = "a"
data.value, cleared, AK.book = 0, {}, AK.newBook()
T.log = {}
check(AK.loadBook("/sg"), "laden")
check(cleared[1] == "alles" and loads == 1 and data.value == 7, "erst alles leeren, dann lesen")
local n = AK.getContract(c.id)
check(n ~= nil and n.group == "g" and n.chapter == 2 and n.revier == "stall" and n.groupBonus == 900 and n.occasion == "o"
    and n.bonusFix == 500 and n.bonusCapShare == 80 and n.notBefore == 3 and n.once == true and n.months == 2 and n.delivery.special
    and n.customerName == "Konditorin", "neue Felder ueberstehen Speichern und Laden")
check(AK.book.done[1].EGG == 4 and AK.book.groups[1]["g#2"] == -1, "done und groups")
T.log = {}

-- kein Knoten in der Datei: load nicht rufen
for key in pairs(T.files[NEW]) do
    if string.find(key, "testnode", 1, true) then T.files[NEW][key] = nil end
end
loads = 0
check(AK.loadBook("/sg") and loads == 0, "ohne Knoten kein load")

-- Hof geloescht
cleared = {}
g_messageCenter:publish(MessageType.FARM_DELETED, 1)
check(cleared[1] == 1, "clear(farmId)")
check(AK.book.done[1] == nil and AK.book.groups[1] == nil, "done und groups des Hofs weg")
T.log = {}

-- Vertrag mit HM-Sorte ohne HM: laden und still beenden
AK.book = AK.newBook()
local m = AK.delivery.addOffer(1, AK.delivery.makeOffer({fillType = "EGG", liters = 300, bonus = 500}))
AK.runBookAction(1, "accept", "c" .. m.id, "Anna", 0)
m.delivery.fillType = "HM_FARMBASKET"
check(AK.saveBook("/sg"), "speichern")
AK.book = AK.newBook()
check(AK.loadBook("/sg"), "laden ohne die Mod")
T.log = {}
T.hour()
check(AK.getContract(m.id) == nil and AK.book.history[1][1].state == "ended" and T.sumPaid(1) == 0, "endet still, ohne Strafe")
check(AK.book.rep[1] == nil or next(AK.book.rep[1]) == nil, "kein Rufverlust")

return finish()

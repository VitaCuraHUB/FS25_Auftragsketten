-- Kunden, Ruf und Hof-Rollen
local AK = Auftragsketten
local check, finish = T.suite()
T.tradeWorld()
T.fakeBook()
local mill = T.addStation("ps1", "Muehle", {WHEAT = 0.3})
T.startWorld()

-- Kunde eines Felds
local field = Field.new(5, 0, 0, 2)
local key, name = AK.customerOfField(field)
check(key == "npc:UNKNOWN" and name == AK.text("akb_customer_unknown"), "Feld ohne Land: unbekannter Kunde")
field.farmland = {id = 5, getNPC = function() return nil end}
check(AK.customerOfField(field) == "npc:UNKNOWN" and AK.customerOfField(nil) == "npc:UNKNOWN", "Land ohne Bauer, kein Feld: unbekannter Kunde")
field.farmland.getNPC = function() return {name = "FARMER", title = "Bauer Otto"} end
key, name = AK.customerOfField(field)
check(key == "npc:FARMER" and name == "Bauer Otto", "Kunde ist der Bauer des Lands")
field.farmland.getNPC = function() return {name = "FARMER"} end
check(select(2, AK.customerOfField(field)) == "FARMER", "Bauer ohne Titel: sein Name")

-- Angaben zum Kunden
local c = AK.getCustomer("npc:FARMER")
check(c.key == "npc:FARMER" and c.kind == "npc" and c.name == "Bauer Otto" and c.npcName == "FARMER" and c.stationId == "", "Feldkunde")
c = AK.getCustomer("station:ps1")
check(c.kind == "station" and c.name == "Muehle" and c.stationId == "ps1" and c.npcName == "", "Handelskunde")
mill.name = ""
check(AK.getCustomer("station:ps1").name == "Gebaeude Muehle", "Verkaufsstelle ohne Namen: Name des Gebaeudes")
mill.name = "Muehle"
check(AK.getCustomer("station:weg").name == AK.text("akb_customer_station"), "unbekannte Stelle: allgemeiner Name")
check(AK.getCustomer("npc:NIEMAND").name == AK.text("akb_customer_unknown"), "unbekannter Bauer: allgemeiner Name")
AK.addContract({kind = "season", state = "offer", customer = "npc:NIEMAND", customerName = "Bauer Kai"})
AK.book.history[2] = {{customer = "station:weg", customerName = "Alte Muehle"}}
check(AK.getCustomer("npc:NIEMAND").name == "Bauer Kai" and AK.getCustomer("station:weg").name == "Alte Muehle",
    "Name steht noch im Buch: der wird gezeigt")

-- Stufen
for _, t in ipairs({{0, 1, 3}, {2, 1, 1}, {3, 2, 5}, {7, 2, 1}, {8, 3, 8}, {15, 3, 1}, {16, 4, nil}, {99, 4, nil}}) do
    local level, toNext = AK.getRepLevel(t[1])
    check(level == t[2] and toNext == t[3], string.format("%d Punkte: Stufe %d", t[1], t[2]))
end

-- Punkte
local function close(state, tier, farmId)
    local id = AK.addContract({kind = "season", state = "active", farmId = farmId or 1, customer = "npc:FARMER", customerName = "Bauer Otto",
        tier = tier or "small"})
    AK.closeContract(AK.getContract(id), state, "")
    return AK.getRep(farmId or 1, "npc:FARMER")
end
check(AK.getRep(1, "npc:FARMER") == 0, "Anfang: kein Ruf")
check(close("missed") == 0 and close("cancelled") == 0 and AK.book.rep[1] == nil, "nie unter 0, kein leerer Eintrag")
check(close("done") == 1 and close("done", "large") == 3, "erfuellt +1, grosser Vertrag +2")
local news = T.takeNews(1, "akb_farm_rep")
check(#news == 1 and news[1].args[1] == "Bauer Otto" and news[1].args[2] == "@akb_rep_level_2", "Meldung nur beim Stufenwechsel")
check(close("ended") == 3, "ohne Schuld beendet: bleibt")
check(close("missed") == 2 and close("cancelled") == 1, "verpasst und gekuendigt je -1")
check(#T.takeNews(1, "akb_farm_rep") == 1, "zurueckgestuft: eine Meldung")
check(AK.getRep(2, "npc:FARMER") == 0 and AK.getRep(1, "station:ps1") == 0, "jeder Hof und jeder Kunde fuer sich")

-- Vorteile
local function setRep(points) AK.book.rep[1] = {["npc:FARMER"] = points} end
for _, t in ipairs({{0, 0, 0}, {3, 2, 0}, {8, 5, 0}, {16, 8, 1}}) do
    setRep(t[1])
    check(AK.getRepBonus(1, "npc:FARMER") == t[2] and AK.getRepExtraMonths(1, "npc:FARMER") == t[3],
        string.format("%d Punkte: +%d Prozentpunkte, +%d Monate", t[1], t[2], t[3]))
end
setRep(1)
local ok, missing = AK.canTakeTier(1, "npc:FARMER", "large")
check(ok == false and missing == 2, "gross: noch 2 Vertraege bis Bekannt")
check(AK.canTakeTier(1, "npc:FARMER", "medium") and AK.canTakeTier(1, "npc:FARMER", "small"), "klein und mittel darf jeder")
setRep(3)
check(AK.canTakeTier(1, "npc:FARMER", "large") == true, "Bekannte duerfen grosse Vertraege")

-- geloeschter Hof
T.farms[3] = nil
check(close("done", "small", 3) == 0 and AK.book.rep[3] == nil, "geloeschter Hof: kein Eintrag")
g_messageCenter:publish(MessageType.FARM_DELETED, 1)
check(AK.book.rep[1] == nil, "Hof geloescht: sein Ruf ist weg")

-- abgeschaltet: niemand bekommt Vorteile, niemand wird gebremst, nichts wird gezaehlt
setRep(16)
AK.settings.bookCustomers = false
check(AK.getRepBonus(1, "npc:FARMER") == 0 and AK.getRepExtraMonths(1, "npc:FARMER") == 0, "abgeschaltet: keine Vorteile")
check(AK.canTakeTier(2, "npc:FARMER", "large") == true, "abgeschaltet: grosse Vertraege fuer alle")
check(close("done") == 16, "abgeschaltet: Punkte bleiben stehen")
AK.settings.bookCustomers = true

-- Hof-Rollen
check(AK.roleAllows(1, "harvestMission") and AK.trade.roleAllowsSale(1, 1), "ohne FS25_ServerRules ist alles erlaubt")
local mode = "block"
FS25_ServerRules = {ServerRulesRoles = {
    getRoleOfFarm = function(farmId) return farmId == 1 and {id = "forst"} or nil end,
    getMode = function() return mode end,
    canTakeMission = function(role, mission) return mission.type.name ~= "harvestMission" end,
    canSell = function(role, index) return index ~= 5 end
}}
check(not AK.roleAllows(1, "harvestMission") and AK.roleAllows(1, "sowMission"), "Rolle verbietet Ernten, nicht Saeen")
check(not AK.trade.roleAllowsSale(1, 5) and AK.trade.roleAllowsSale(1, 1), "Rolle verbietet Mehl, nicht Weizen")
check(AK.roleAllows(2, "harvestMission"), "Hof ohne Rolle darf alles")
mode = "warn"
check(AK.roleAllows(1, "harvestMission"), "warnt die Mod nur, ist es erlaubt")
mode = "block"
FS25_ServerRules.ServerRulesRoles.canTakeMission = nil
check(AK.roleAllows(1, "harvestMission") and AK.roleAllows(1, "harvestMission"), "Regeln nicht lesbar: erlaubt")
local warnings = 0
for _, line in ipairs(T.log) do if string.find(line, "Hof%-Rollen nicht lesbar") then warnings = warnings + 1 end end
check(warnings == 1, "Regeln nicht lesbar: eine Zeile im Log")
FS25_ServerRules = nil

return finish()

-- der Stand des Buchs auf dem Weg zu den Mitspielern
local AK = Auftragsketten
local check, finish = T.suite()
math.randomseed(4711)

-- Feste Liste aller Felder (Bauplan Abschnitt 2): ein neues oder umbenanntes Feld faellt hier auf. Hinter / steht, wohin es
-- geht: S = Spielstand, N = Netz
local FIELDS = {
    book = "contracts/SN nextId/S monthNo/SN rep/SN sold/S farmSeen/S history/SN "
        .. "market/SN marketNext/SN marketSince/SN lotDrawn/S tollTotal/SN tollFarm/SN rules/S done/S groups/S broken/N",
    contract = "id/SN rev/N kind/SN shared/SN state/SN farmId/SN forFarmId/SN customer/SN customerName/SN fruit/SN areaHa/SN tier/SN "
        .. "payFactor/SN bonusPercent/SN bonus/SN bonusPaid/S createdMonth/SN offerUntil/SN acceptedMonth/SN acceptedBy/SN closedMonth/SN "
        .. "closeReason/SN vehicle/SN heldMoney/S heldPaid/S steps/SN delivery/SN parties/SN lot/SN toll/SN group/SN chapter/SN revier/SN "
        .. "groupBonus/SN occasion/SN bonusFix/SN bonusCapShare/SN notBefore/SN once/SN months/SN ownShop/SN finalShare/SN quality/SN",
    step = "type/SN types/SN fieldId/SN group/SN optional/SN state/SN pay/SN farmId/SN by/SN readyMonth/SN dueMonth/SN useLease/SN "
        .. "leaseSize/SN leaseVariant/SN leaseGroup/SN leaseCount/SN leaseCost/SN leaseFiles/S extra/SN uniqueId/S mission/N note/SN fruit/SN",
    delivery = "stationId/SN x/SN z/SN fillType/SN liters/SN delivered/SN price/SN premiumPercent/SN premium/SN dueMonth/SN harvest/N wareGroup/SN special/SN",
    lot = "fillType/SN price/SN percent/SN liters/SN delivered/SN topUp/SN draw/SN sowFrom/SN sowTo/SN harvest/SN dueMonth/SN",
    toll = "stationId/SN name/SN x/SN z/SN products/SN liters/SN delivered/SN done/SN paid/SN dueMonth/SN closing/SN",
    tollProduct = "input/SN output/SN parts/SN",
    tollPart = "fillType/SN ratio/SN",
    party = "farmId/SN amount/SN pay/SN share/SN joinedBy/SN",
    vehicle = "xml/SN name/SN price/SN kind/SN choice/SN",
    sold = "month0/S month1/S month2/S"
}
for name, fields in pairs(AK.SCHEMA) do
    local list = {}
    for _, f in ipairs(fields) do
        table.insert(list, f.name .. "/" .. (f.save and "S" or "") .. (f.net and "N" or ""))
    end
    check(table.concat(list, " ") == FIELDS[name], "Felder von " .. name .. " wie im Bauplan")
end

-- Zahlen ausserhalb ihres Typs werden begrenzt statt still zu einer anderen Zahl
check(AK.toRange("u8", 256) == 255 and AK.toRange("u8", -1) == 0 and AK.toRange("u16", 70000) == 65535 and AK.toRange("i32", 3e9) == 2147483647
    and AK.toRange("i32", 12.6) == 13 and AK.toRange("u8", nil) == 0, "Zahlen bleiben im Bereich ihres Typs")

-- Start des Servers
g_currentMission.environment = {currentPeriod = 6, currentDay = 1, dayTime = 0}
g_currentMission.missionInfo.savegameDirectory = nil
Mission00.loadMission00Finished()
g_messageCenter:publish(MessageType.SAVEGAME_LOADED)
local function run(ms) for _ = 1, ms / 100 do g_time = g_time + 100; T.listener:update(100) end end
run(1000)

local changes = 0
AKBookMenu.onDataChanged = function() changes = changes + 1 end
local function same(a, b) return a == b end

-- 1. Zufallsdaten: Server -> Mitspieler, alle Felder mit N
local anna = T.join("Anna", {farmId = 1, rights = true})
local bad, contracts, steps = nil, 0, 0
for round = 1, 300 do
    AK.book = AK.fillFields(T.randomRecord("book"), "book")
    for _, c in pairs(AK.book.contracts) do
        contracts, steps = contracts + 1, steps + #c.steps
        for _, st in ipairs(c.steps) do
            if st.mission ~= nil then anna.objects[T.objectIds[st.mission]] = st.mission end
        end
    end
    for _, list in pairs(AK.book.history) do
        for _, c in ipairs(list) do
            for _, st in ipairs(c.steps) do
                if st.mission ~= nil then anna.objects[T.objectIds[st.mission]] = st.mission end
            end
        end
    end
    AK.broadcastState()
    T.receive(anna)
    bad = bad or T.difference(AK.book, anna.world.book, "book", "net", same)
    for i, id in ipairs(anna.world.book.order) do
        if AK.book.contracts[id] == nil or (i > 1 and anna.world.book.order[i - 1] >= id) then bad = bad or "order" end
    end
end
check(bad == nil, "300 Zufallsbuecher kommen gleich an: " .. tostring(bad))
check(contracts > 300 and steps > 300, string.format("genug Inhalt (%d Vertraege, %d Schritte)", contracts, steps))

-- 2. fester Stand fuer alles Weitere
AK.book = AK.newBook()
local mission = {endDate = {endDay = 3, endDayTime = 86399999}}
local missionId = T.registerObject(mission)
local id = AK.addContract({kind = "season", state = "active", farmId = 1, heldMoney = 777, steps = {
    {type = "sowMission", state = "running", fieldId = 12, pay = 4000, mission = mission, uniqueId = "geheim"}}})
local shared = AK.addContract({kind = "delivery", shared = true, state = "active", delivery = {liters = 60000, fillType = "FLOUR"},
    parties = {{farmId = 1, amount = 10}, {farmId = 2, amount = 20}}})
anna.inbox = {}

-- mehrere Verbindungen, spaeter Beitritt
local ben = T.join("Ben", {farmId = 2, rights = true})
run(600)
T.receive(anna)
T.receive(ben)
check(anna.world.book.contracts[id].steps[1].pay == 4000 and ben.world.book.contracts[id].steps[1].pay == 4000, "beide Mitspieler haben den Stand")
check(anna.world.book ~= ben.world.book and anna.world.book ~= AK.book, "jeder hat seine eigene Kopie")
local cleo = T.join("Cleo", {farmId = 0})
FSBaseMission.onConnectionFinishedLoading(g_currentMission, cleo.toClient)
check(#anna.inbox == 0, "beim Beitritt bekommt nur der Neue den Stand")
local names = T.receive(cleo)
check(table.concat(names, " ") == "AKStateEvent ABStateEvent" and cleo.world.bookReceived and cleo.world.client.received,
    "spaeter Beitritt: Einstellungen und Stand kommen an (" .. table.concat(names, " ") .. ")")
check(cleo.world.book.contracts[id].heldMoney == 0 and cleo.world.book.contracts[id].steps[1].uniqueId == "", "Internes bleibt am Server")
check(cleo.world.book.contracts[shared].parties[2].amount == 20, "auch ohne Hof sieht man den Stand")

-- Erntepreise 1,5-fach: der Mitspieler rechnet Lohn und Miete wie der Server, nicht mit dem Faktor zum Quadrat
local function rechnung()
    return {AK.getPriceIndex(), AK.cfg("payScale"), AK.cfg("rewardFloor"), AK.cfg("bonusMax"), AK.estimateTypeReward("sowMission", 6.5),
        AK.getLeaseShareCost(AK.estimateTypeReward("sowMission", 6.5), "large")}
end
local keptIndex, keptShare = AK.priceIndex, AK.settings.leaseShareLarge
AK.priceIndex, AK.settings.leaseShareLarge = 1.5, 35
local server, gleich, mitspieler = rechnung(), true, nil
FSBaseMission.onConnectionFinishedLoading(g_currentMission, cleo.toClient)
T.receive(cleo)
AK.priceIndex = 1       -- beim Mitspieler zaehlt der Wert des Servers
T.at(cleo, function() mitspieler = rechnung() end)
for i, v in ipairs(server) do gleich = gleich and math.abs(v - mitspieler[i]) < 0.01 * math.max(1, v / 1000) end
check(gleich and server[1] == 1.5 and server[6] > 0, string.format("1,5-fache Preise: Lohn %d / %d, Miete %d / %d", server[5], mitspieler[5], server[6], mitspieler[6]))
AK.priceIndex, AK.settings.leaseShareLarge = keptIndex, keptShare
FSBaseMission.onConnectionFinishedLoading(g_currentMission, cleo.toClient)
T.receive(cleo)

-- Auftrags-Objekt fehlt noch und kommt spaeter
local st = cleo.world.book.contracts[id].steps[1]
check(st.mission == nil and st.missionId == missionId, "fehlender Auftrag: Nummer gemerkt")
changes = 0
T.at(cleo, function() AK.callModules("onSecond") end)
check(st.mission == nil and changes == 0, "Auftrag fehlt weiter, nichts neu zu zeichnen")
local copy = {setEndDate = function(self, day, time) self.endDate = {endDay = day, endDayTime = time} end}
cleo.objects[missionId] = copy
T.at(cleo, function() AK.callModules("onSecond") end)
check(st.mission == copy and changes == 1, "Auftrag wird nachgeholt, die Seite zeichnet neu")
T.at(cleo, function() AK.callModules("onSecond") end)
check(changes == 1, "danach ist Ruhe")

-- Auftrag ohne Netz-Nummer (schon geloescht)
AK.book.contracts[id].steps[1].mission = {}
AK.touch(AK.book.contracts[id])
run(600)
T.receive(cleo)
check(cleo.world.book.contracts[id].steps[1].missionId == nil, "geloeschter Auftrag bricht den Versand nicht ab")
AK.book.contracts[id].steps[1].mission = mission

-- "Bitte den Stand schicken", hoechstens alle 5 s je Verbindung
g_time = g_time + 10000
T.receive(anna)
T.at(anna, function() g_client:getServerConnection():sendEvent(AKRequestStateEvent.new()) end)
T.at(anna, function() g_client:getServerConnection():sendEvent(AKRequestStateEvent.new()) end)
T.serverReceive()
check(table.concat(T.receive(anna), " ") == "AKStateEvent ABStateEvent", "Nachfrage: genau einmal beide Teile")

-- 3. gelieferte Mengen
run(600)
T.receive(anna)
local c = AK.book.contracts[shared]
local sent = 0
local before = anna.world.book.contracts[shared].rev
for i = 1, 1000 do
    c.delivery.delivered = i * 5
    c.parties[1].amount = i
    AK.touchProgress(c)
    if i % 100 == 0 then
        run(500)
        for _, name in ipairs(T.receive(anna)) do
            sent = sent + 1
            check(name == "ABProgressEvent", "Menge kommt allein: " .. name)
        end
    end
end
check(sent >= 4 and sent <= 5, "1000 Verkaeufe in 5 s: Menge hoechstens einmal je Sekunde (" .. sent .. ")")
run(1000)
T.receive(anna)
local got = anna.world.book.contracts[shared]
run(5000)
check(#T.receive(anna) == 0, "danach ist Ruhe, bis wieder etwas verkauft wird")
check(got.delivery.delivered == 5000 and got.parties[1].amount == 1000 and got.rev ~= before and got.delivery.liters == 60000, "Menge angekommen")
AK.touchProgress(c)
AK.touch(c)
run(1000)
names = T.receive(anna)
check(table.concat(names, " ") == "AKStateEvent ABStateEvent" or table.concat(names, " ") == "ABProgressEvent AKStateEvent ABStateEvent",
    "Stand enthaelt die Menge: " .. table.concat(names, " "))
run(3000)
check(#T.receive(anna) == 0, "ohne Aenderung wird nichts verschickt")
AK.touchProgress(c)
AK.book.contracts[shared] = nil
table.removeElement(AK.book.order, shared)
run(1100)
check(#T.receive(anna) == 0, "Menge eines geschlossenen Vertrags geht nicht mehr raus")
AK.book.contracts[shared] = c
table.insert(AK.book.order, shared)
AK.touchProgress(c)
T.at(anna, function() AK.book.contracts[shared] = nil end)
run(1100)
T.receive(anna)
check(anna.world.book.contracts[shared] == nil, "Menge zu einem unbekannten Vertrag wird uebergangen")

-- 4. Fristen
T.clients = {anna, ben}
local annaCopy = {setEndDate = copy.setEndDate}
anna.objects[missionId] = annaCopy
AK.sendDeadline(mission)
check(table.concat(T.receive(anna), " ") == "ABDeadlineEvent" and annaCopy.endDate.endDay == 3 and annaCopy.endDate.endDayTime == 86399999,
    "Frist kommt auf die Millisekunde an")
T.receive(ben)
check(true, "Frist zu einem Auftrag, den Ben noch nicht hat, schadet nicht")
AK.sendDeadline({endDate = {endDay = 1, endDayTime = 0}})
AK.sendDeadline({})
check(#anna.inbox == 0, "ohne Netz-Nummer oder Frist wird nichts verschickt")

-- 5. gefaelschte Ereignisse eines Mitspielers am Server
local serverCopy = AK.book
local fake = AK.newBook()
fake.contracts[9] = AK.fillFields({id = 9, state = "done", farmId = 2}, "contract")
local log = #T.log
AK.book = fake
local stateEvent, stream = ABStateEvent.new(), T.newStream()
stateEvent:writeStream(stream, ben.toServer)
AK.book = serverCopy
ABStateEvent.emptyNew():readStream(stream, ben.toClient)
T.sendRaw(ben, ABProgressEvent.new({AK.fillFields({id = id, delivery = {delivered = 99}}, "contract")}))
T.sendRaw(ben, ABResultEvent.new(true, "akb_done_cancel", {}, 1))
mission.setEndDate = function() error("Frist vom Mitspieler angenommen") end
T.sendRaw(ben, ABDeadlineEvent.new({endDate = {endDay = 99, endDayTime = 5}}))
local forged = ABDeadlineEvent.new(mission)
forged.endDay = 99
T.sendRaw(ben, forged)
T.sendRaw(ben, AKNotifyEvent.new(0, "akb_farm_done", "x"))
local forgedState = AKStateEvent.new()
T.sendRaw(ben, forgedState)
check(AK.book == serverCopy and AK.book.contracts[9] == nil and AK.book.contracts[id].delivery == nil and mission.endDate.endDay == 3,
    "Stand, Menge, Frist vom Mitspieler werden ignoriert")
check(#T.log == log and #T.notifications == 0, "gefaelschte Ereignisse loesen nichts aus")

-- 6. alle Einstellungen gleich, auch angemeldete
AK.registerDefaults({netTestShare = 0.35, netTestText = "a b", netTestSwitch = false, netTestWhole = 16777215})
AK.loadSettings()
for _, name in ipairs(AK.NUMBER_KEYS) do
    if name ~= "netTestWhole" then AK.settings[name] = AK.cfg(name) + 1 end
end
for _, name in ipairs(AK.BOOL_KEYS) do AK.settings[name] = not AK.cfg(name) end
for _, name in ipairs(AK.STRING_KEYS) do AK.settings[name] = AK.cfg(name) .. " x" end
AK.broadcastState()
T.receive(anna)
local wrong = {}
for name in pairs(AK.DEFAULTS) do
    if anna.world.settings[name] ~= AK.cfg(name) then table.insert(wrong, name) end
end
check(#wrong == 0, "jede Einstellung kommt genau an: " .. table.concat(wrong, " "))

-- 7. Groesse: voller Server (30 laufende Vertraege, 20 Angebote, 20 erledigte je Hof bei 4 Hoefen)
AK.book = AK.newBook()
local function typical(state)
    local list = {}
    for i = 1, 6 do
        list[i] = {type = "fertilizeMission", types = "", state = "pending", fieldId = 40 + i, pay = 12000, by = "Spieler", leaseSize = "medium",
            leaseVariant = "GRAIN", leaseCount = 4, leaseCost = 1200}
    end
    return AK.fillFields({kind = "season", state = state, farmId = 1, customer = "npc:FARMER_JOHN", customerName = "Hans Muster", fruit = "WHEAT",
        tier = "medium", acceptedBy = "Spieler", steps = list}, "contract")
end
for i = 1, 50 do AK.addContract(typical(i <= 30 and "active" or "offer")) end
for farmId = 1, 4 do
    AK.book.history[farmId] = {}
    for i = 1, 20 do AK.book.history[farmId][i] = typical("done") end
end
stream = T.newStream()
ABStateEvent.new():writeStream(stream, anna.toClient)
realPrintFn(string.format("  Groesse des Stands bei vollem Server: %.1f KB", stream.bytes / 1024))
check(stream.bytes < 100 * 1024, "Stand bleibt unter 100 KB")

-- 8. Einzelspiel: kein Versand, die Seite erfaehrt es trotzdem
g_currentMission.missionDynamicInfo.isMultiplayer = false
g_dedicatedServer = nil
T.broadcasts, changes, anna.inbox = {}, 0, {}
AK.touch(AK.book.contracts[1])
run(600)
check(#T.broadcasts == 0 and changes == 1, "Einzelspiel: kein Netz, Seite zeichnet neu")
AK.touchProgress(AK.book.contracts[1])
run(1100)
check(#T.broadcasts == 0 and changes == 2, "Einzelspiel: Menge zeichnet neu")
AK.sendDeadline(mission)
check(#T.broadcasts == 0, "Einzelspiel: keine Frist im Netz")
g_currentMission.missionDynamicInfo.isMultiplayer = true
g_dedicatedServer = {}

-- 9. Kartenwechsel
AK.touchProgress(AK.book.contracts[1])
T.listener:deleteMap()
check(AK.bookReceived == false and next(AK.book.contracts) == nil, "nach dem Kartenwechsel leer")

return finish()

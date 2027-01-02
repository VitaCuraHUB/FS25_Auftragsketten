-- Angezeigt ist, was gebucht wurde: Abzuege und Erstattungen des Spiels, Miete, Fahrzeug-Vertraege, Fehler beim Buchen, geloeschte Hoefe
local AK, sim = Auftragsketten, T.sim
local check, finish = T.suite()

sim.neutral()
sim.listen()
sim.planRates()
T.npcWork, T.fieldDelay = true, 3000

---neue Welt mit benannten Hoefen und Waren: so lassen sich auch die Eintraege der Seite pruefen
local function world(period, offers, fields, online)
    sim.begin(period, offers, function() fields(); T.tradeWares() end, online)
    for _, f in pairs(sim.farms) do f.name = "Hof " .. f.farmId end
end
local function harvest(period)
    world(period or 6, {offerEvening = 1}, function() sim.field({id = 1, ha = 5, ripe = true, fruit = 1}) end)
    return sim.contracts("evening", "offer")[1]
end
local function start(c, index, action) sim.act(1, action, c, index); sim.run(3000) end
local function doneEntry(c)
    for _, e in ipairs(AK.getBookEntries("done", 1)) do if e.key == "c" .. c.id then return e end end
end
---Betrag der Zeile mit diesem Text
local function amount(e, textKey)
    for _, r in ipairs(e.rows) do if r.c1 == AK.text(textKey) then return r.c3 end end
end
local function euro(v) return AK.formatMoney(v) end
---letzte Meldung dieser Art mit fertigen Werten
local function lastNote(key)
    for i = #sim.notes, 1, -1 do
        local n = sim.notes[i]
        if n[2] == key then return n end
    end
end

---------------------------------------------------------------------------------------------------
-- Das Spiel zieht fehlende Ware ab oder erstattet Saatgut
---------------------------------------------------------------------------------------------------
for _, case in ipairs({{missing = 4000}, {reimbursement = 600}, {missing = 900.4, reimbursement = 100, lease = true}}) do
    local c = harvest()
    start(c, 0, case.lease and "acceptLease" or "accept")
    local m, st = c.steps[1].mission, c.steps[1]
    m.missing, m.reimbursement = case.missing, case.reimbursement
    sim.work(c, 1)
    local ok, key, args = sim.act(1, "settle", c, 1)
    local booked = math.floor(sim.money(1) + 0.5)
    local expected = math.floor(15430 - (case.missing or 0) + (case.reimbursement or 0) - (case.lease and st.leaseCost or 0) + 0.5)
    check(ok and booked == expected, "das Spiel bucht " .. booked .. ", erwartet " .. expected)
    check(args[1] == "$" .. booked, "Antwort nennt den gebuchten Betrag: " .. args[1])
    check(lastNote("akb_farm_settled")[5] == "$" .. booked, "Meldung an den Hof auch")
    sim.settle()
    AK.closeContract(c, "ended", "akb_reason_field")
    local e = doneEntry(c)
    check(e.sum == euro(sim.money(1)), "Erledigt: " .. e.sum .. " / " .. sim.money(1))
    local extra = math.floor((case.reimbursement or 0) - (case.missing or 0) + 0.5)
    check(amount(e, extra < 0 and "akb_goods_missing" or "akb_goods_refund") == euro(extra), "mit eigener Zeile")
    sim.restart()
    check(AK.book.history[1][1].steps[1].extra == extra, "steht im Spielstand")
end

-- Kuendigen mitten in der Ernte: Miete und fehlende Ware stehen in der Antwort und unter Erledigt
local c = harvest()
start(c, 0, "acceptLease")
c.steps[1].mission.missing = 2500
local ok, key, args = sim.act(1, "cancel", c, 0)
check(ok and key == "akb_ok_cancelledCost" and args[1] == "$3800" and sim.money(1) == -3800, "Kuendigen nennt die Kosten: " .. tostring(args[1]))
local e = doneEntry(c)
check(e.sum == euro(-3800) and amount(e, "akb_goods_missing") == euro(-2500) and amount(e, "akb_lease_paid") == euro(-1300), "Erledigt: " .. e.sum)
c = harvest()
start(c, 0, "accept")
_, key = sim.act(1, "cancel", c, 0)
check(key == "akb_ok_cancelled" and sim.money(1) == 0, "ohne Kosten der kurze Satz")

-- verpasst: auch da zaehlt, was das Spiel abzieht
c = harvest()
start(c, 0, "acceptLease")
c.steps[1].mission.missing = 700
c.steps[1].mission:finish(MissionFinishState.TIMED_OUT)
sim.run(2000); sim.settle(); sim.hour()
check(c.state == "missed" and sim.money(1) == -2000 and doneEntry(c).sum == euro(-2000), "verpasst: " .. c.state .. " " .. sim.money(1))

---------------------------------------------------------------------------------------------------
-- Die Miete bleibt, wie sie im Vertrag steht, auch wenn jemand die Schwierigkeit aendert
---------------------------------------------------------------------------------------------------
c = harvest()
start(c, 0, "acceptLease")
local info = g_currentMission.missionInfo
info.economicDifficulty = info.economicDifficulty + 2
check(AbstractMission.getVehicleCosts({vehiclesToLoad = {1, 2, 3, 4, 5}}) > 1300, "ein neuer Einzelauftrag kostet jetzt mehr")
sim.work(c, 1)
_, _, args = sim.act(1, "settle", c, 1)
check(args[1] == "$14130" and sim.money(1) == 14130, "abgezogen wird die vereinbarte Miete: " .. sim.money(1))
info.economicDifficulty = info.economicDifficulty - 2
c = harvest()
info.economicDifficulty = info.economicDifficulty + 2
start(c, 0, "acceptLease")
check(c.steps[1].leaseCost == 1300, "geaendert zwischen Angebot und Start: es gilt das Angebot")
info.economicDifficulty = info.economicDifficulty - 2

---------------------------------------------------------------------------------------------------
-- Fahrzeug-Vertrag: Pflichtlohn wird einbehalten, freiwillige Arbeit normal bezahlt
---------------------------------------------------------------------------------------------------
---Feld herrichten mit freiwilligem Steinesammeln, bis zum Ende gespielt; optionalMoney = Kontostand durch die freiwillige Arbeit
local function playPrep(asVehicle, action)
    world(7, {}, function() sim.field({id = 1, ha = 5, cut = true, needsPlowing = true, stonesBelow = true}) end)
    AK.settings.vehicleReward, AK.settings.vehicleShare, AK.settings.offerPrep = asVehicle, asVehicle and 1 or 0, 1
    T.spawned = {}
    local contract
    for _ = 1, 60 do
        sim.hour()
        contract = sim.contracts("prep", "offer")[1]
        if contract ~= nil and string.find(sim.types(contract), "stonePick") then break end
        if contract ~= nil then AK.dropOffer(contract) contract = nil end
    end
    start(contract, 0, action == "startLease" and "acceptLease" or "accept")
    local optional = 0
    for _ = 1, 100 do
        if contract.state ~= "active" then break end
        for i, st in ipairs(contract.steps) do
            local b = sim.button(contract, 1, action, i)
            if b ~= nil and b.off == nil then start(contract, i, action) end
            if st.state == "running" then sim.work(contract, i) end
            if st.state == "finished" then
                local before = sim.money(1)
                local _, _, values = sim.act(1, "settle", contract, i)
                optional = optional + (st.optional and sim.money(1) - before or 0)
                if asVehicle and not st.optional then
                    local text = AK.argText(values[1])
                    check(string.find(text, euro(st.pay), 1, true) ~= nil and string.find(text, "einbehalten", 1, true) ~= nil,
                        "Antwort sagt, dass der Lohn einbehalten wird: " .. text)
                    check(AK.argText(lastNote("akb_farm_settled")[5]) == text, "Meldung an den Hof auch")
                end
                sim.settle()
            end
        end
        sim.hour()
    end
    if asVehicle then
        T.choose("vehicle")
        sim.run(3000)
    end
    return contract, optional
end
for _, action in ipairs({"start", "startLease"}) do
    local optional, lease, held
    c, optional = playPrep(true, action)
    lease, held = 0, 0
    for _, st in ipairs(c.steps) do
        lease = lease + (st.useLease and st.leaseCost or 0)
        held = held + (st.state == "paid" and not st.optional and st.pay or 0)
    end
    check(c.state == "done" and #T.spawned == 1 and optional > 0, action .. ": Fahrzeug geliefert, freiwillige Arbeit brachte " .. optional)
    check(c.heldMoney == held and held > 0, "einbehalten nur der Pflichtlohn: " .. c.heldMoney)
    check(sim.money(1) == 15430 - lease, "auf dem Konto: Lohn der freiwilligen Arbeit minus Miete, " .. sim.money(1))
    e = doneEntry(c)
    check(amount(e, "akb_vehicle_account") == euro(sim.money(1)), "Erledigt nennt das Geld neben dem Fahrzeug")
end
c = playPrep(false, "start")
check(sim.money(1) == 3 * 15430 + c.bonus, "ohne Fahrzeug: alles auf dem Konto, " .. sim.money(1))

---------------------------------------------------------------------------------------------------
-- Ein Fehler beim Buchen (andere Mod) laesst keinen Vertrag haengen
---------------------------------------------------------------------------------------------------
c = harvest()
start(c, 0, "accept")
sim.work(c, 1); sim.act(1, "settle", c, 1); sim.settle()
local before, addMoney = sim.money(1), g_currentMission.addMoney
g_currentMission.addMoney = function() error("fremde Mod") end
T.log = {}
AK.closeContract(c, "done", "")
g_currentMission.addMoney = addMoney
check(c.state == "done" and AK.getContract(c.id) == nil and AK.book.history[1][1] == c, "Vertrag ist zu und steht unter Erledigt")
check(#T.log == 2 and string.find(T.log[1], "Fehler beim Buchen von " .. c.bonus .. " EUR fuer Hof 1", 1, true) ~= nil, "Betrag und Hof stehen im Log: " .. tostring(T.log[1]))
check(sim.money(1) == before, "nichts gebucht")
T.log = {}
-- Fehler im Spiel selbst, waehrend ein laufender Schritt abgebrochen wird
c = harvest()
start(c, 0, "accept")
local mission = c.steps[1].mission
mission.removeAccess = function() error("fremde Mod") end
sim.act(1, "cancel", c, 0)
mission.removeAccess = nil
check(c.state == "cancelled" and AK.getContract(c.id) == nil and string.find(table.concat(T.log), "Fehler beim Schliessen von Vertrag " .. c.id, 1, true) ~= nil,
    "auch dann geht der Vertrag zu Ende: " .. table.concat(T.log, " / "))
T.log = {}

---------------------------------------------------------------------------------------------------
-- Hof geloescht: der naechste neue Hof bekommt dieselbe Nummer, aber nichts vom alten
---------------------------------------------------------------------------------------------------
local function replaceFarm(farmId)
    local farm = sim.farms[farmId]
    sim.farms[farmId] = nil
    g_messageCenter:publish(MessageType.FARM_DELETED, farmId)
    sim.run(2000)
    sim.farms[farmId] = farm
end

-- wartendes Fahrzeug, eins davon wird gerade geladen
harvest()
T.spawned, AK.pendingVehicles = {}, {}
local vehicle = {xml = "plow.xml", name = "Servo", price = 5000, kind = "plowMission"}
T.spawnBlocked = true
AK.giveVehicle(2, vehicle, 5000)
AK.giveVehicle(1, vehicle, 5000)
check(#AK.pendingVehicles == 2, "zwei Fahrzeuge warten auf Platz")
local loading = AK.pendingVehicles[1]
local deleted = 0
replaceFarm(2)
check(#AK.pendingVehicles == 1 and AK.pendingVehicles[1].farmId == 1, "nur das des anderen Hofs bleibt")
AK.onVehicleLoaded(nil, {{delete = function() deleted = deleted + 1 end}}, VehicleLoadingState.OK, loading)
check(deleted == 1, "kommt das Laden erst danach an, verschwindet das Fahrzeug wieder")
T.spawnBlocked = false
sim.run(40000)
check(#T.spawned == 1 and T.spawned[1].farmId == 1 and sim.money(2) == 0, "der neue Hof 2 bekommt nichts")

-- Gemeinschafts-Ernte: bezahlte Felder des alten Hofs gehoeren niemandem mehr
world(6, {}, function() for i = 1, 4 do sim.field({id = i, ha = 5, ripe = true, fruit = 1, x = i * 100}) end end, {1, 2, 3})
AK.settings.offerSharedMulti, AK.settings.bookShared = 1, true
sim.hour(2)
for _, x in ipairs(sim.contracts("multi")) do if x.shared then c = x end end
check(c.shared and c.state == "offer", "gemeinsames Angebot")
sim.act(2, "take", c, 1); sim.run(3000); sim.work(c, 1); sim.act(2, "settle", c, 1); sim.settle()
sim.act(1, "take", c, 2); sim.run(3000)
check(sim.money(2) == 15430, "Hof 2 hat sein Feld bezahlt bekommen")
replaceFarm(2)
local bonus = AK.getSharedBonus(c)
check(c.steps[1].farmId == AK.GONE_FARM and #c.parties == 1, "das Feld gehoert keinem Hof mehr")
sim.act(2, "take", c, 3); sim.run(3000)
check(AK.calcSums(c, 2).paid == 0 and AK.getSharedBonus(c) == bonus, "der neue Hof 2: noch nichts bezahlt, der Zuschlag bleibt weg")
sim.work(c, 3); sim.act(2, "settle", c, 3); sim.settle()
sim.work(c, 2); sim.act(1, "settle", c, 2); sim.settle()
for i = 4, #c.steps do sim.act(1, "take", c, i); sim.run(3000); sim.work(c, i); sim.act(1, "settle", c, i); sim.settle() end
sim.hour(2)
check(c.state == "done", "Vertrag zu Ende: " .. c.state .. " " .. sim.states(c))
local party = AK.trade.getParty(c, 2)
check(party.amount == 5 and party.pay == 15430 and party.share == AK.getSharedFieldBonus(c, c.steps[3]), "Hof 2 bekommt nur den Bonus seines Felds: " .. party.share)
check(sim.money(2) == 2 * 15430 + party.share, "und genau das steht auf dem Konto")
-- im Verlauf der anderen heisst der alte Hof nicht wie der neue
replaceFarm(2)
sim.farms[2].name = "Ganz neu"
e = doneEntry(c)
for _, r in ipairs(e.rows) do
    check(string.find((r.c1 or "") .. (r.c2 or ""), "Ganz neu", 1, true) == nil, "Verlauf: " .. tostring(r.c1) .. " " .. tostring(r.c2))
end

---------------------------------------------------------------------------------------------------
-- Lohn als Fahrzeug: Hofwirtschaft erfaehrt den Wert einmal (ohne Buchung), beim Ersatz in Geld nicht zusaetzlich
---------------------------------------------------------------------------------------------------
do
    local told = {}
    FS25_Hofwirtschaft = {HWBank = {sachEinnahme = function(farmId, money) table.insert(told, {farmId, money}) return true end}}
    T.spawned, AK.pendingVehicles, T.spawnBlocked = {}, {}, false
    local before = sim.money(1)
    AK.giveVehicle(1, {xml = "plow.xml", name = "Servo", price = 5000, kind = "plowMission"}, 5000)
    sim.run(40000)
    check(#T.spawned == 1 and #told == 1 and told[1][1] == 1 and told[1][2] == 5000, "die Bank erfaehrt den Wert des Fahrzeugs einmal")
    check(sim.money(1) == before, "ohne Geldbuchung")
    -- kommt das Fahrzeug nicht, gibt es Geld: das sieht die Bank selbst
    T.spawnBlocked = true
    AK.giveVehicle(1, {xml = "plow.xml", name = "Servo", price = 5000, kind = "plowMission"}, 5000)
    sim.hour((AK.cfg("vehicleFallbackHours") or 24) + 2)
    check(#AK.pendingVehicles == 0 and sim.money(1) == before + 5000 and #told == 1, "Ersatz in Geld: nicht zweimal gemeldet")
    -- ein Fehler dort oder keine Mod: die Lieferung laeuft trotzdem
    FS25_Hofwirtschaft = {HWBank = {sachEinnahme = function() error("kaputt") end}}
    T.spawned, T.spawnBlocked = {}, false
    AK.giveVehicle(1, {xml = "plow.xml", name = "Servo", price = 5000, kind = "plowMission"}, 5000)
    sim.run(40000)
    check(#T.spawned == 1 and #AK.pendingVehicles == 0, "Fehler bei der Bank stoert die Lieferung nicht")
    FS25_Hofwirtschaft = nil
    AK.tellBankVehiclePay(1, 5000)
end

return finish()

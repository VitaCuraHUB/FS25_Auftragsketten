-- Die fuenf Arten von Anfang bis Ende: Angebot, Annehmen, jeder Schritt, Abrechnen, Bonus
local AK, sim = Auftragsketten, T.sim
local check, finish = T.suite()
sim.neutral()

local world = sim.begin

local function only(list, text)
    check(#list == 1, text .. " (" .. #list .. ")")
    return list[1]
end

---Schritt fertig machen und abrechnen, dann misst die Mod das Feld neu
local function doStep(c, i, farmId)
    check(c.steps[i].state == "running", string.format("Schritt %d laeuft (%s)", i, sim.states(c)))
    sim.work(c, i)
    check(c.steps[i].state == "finished", string.format("Schritt %d ist fertig", i))
    local ok, key = sim.act(farmId or 1, "settle", c, i)
    check(ok, "abgerechnet: " .. tostring(key))
    sim.settle()
end

local function startStep(c, i, farmId)
    local ok, key = sim.act(farmId or 1, "start", c, i)
    check(ok, string.format("Schritt %d angestellt: %s", i, tostring(key)))
    sim.run(3000)
end

sim.listen()
sim.planRates()
T.npcWork = true
T.fieldDelay = 3000     -- wie im Spiel: das Feld aendert sich erst kurz nach dem Abrechnen

---------------------------------------------------------------------------------------------------
-- Abendkette im August: Ernten, Stroh, Grubbern, Saeen an einem Tag
---------------------------------------------------------------------------------------------------
world(6, {offerEvening = 2}, function() sim.field({id = 1, ha = 5, ripe = true, fruit = 1}) end)
local c = only(sim.contracts("evening", "offer"), "eine Abendkette")
check(sim.types(c) == "harvest bale cultivate sow", "vier Schritte: " .. sim.types(c))
check(#g_missionManager.missions == 0 and g_fieldManager.fields[1].currentMission == nil, "nur angeboten: kein Auftrag im Spiel")
check(c.offerUntil == 0 and c.steps[4].dueMonth >= 0 and not c.steps[2].optional, "gilt diesen Monat, Stroh ist Pflicht")
local sums = AK.calcSums(c, 1)
check(sums.fixed == 61720 and sums.bonus == 30900 and sums.total == 92620 and sums.open == 92620 and sums.paid == 0, "Summen im Angebot")
local ok, key = sim.act(1, "accept", c, 0)
check(ok and key == "akb_ok_accepted" and c.state == "active" and c.farmId == 1, "angenommen")
check(c.steps[1].state == "queued" and AK.isReservedField(1), "erster Schritt steht an, Feld reserviert")
sim.run(3000)
check(sim.noted(1, "akb_farm_accepted") == 1 and sim.noted(1, "akb_farm_started") == 1, "Meldungen: angenommen, gestartet")
doStep(c, 1)
check(c.steps[2].state == "ready" and sim.noted(1, "akb_farm_ready") == 1, "Stroh ist gleich bereit")
startStep(c, 2); doStep(c, 2)
startStep(c, 3); doStep(c, 3)
check(c.steps[4].state == "ready", "Saeen ist bereit: " .. sim.states(c))
startStep(c, 4); doStep(c, 4)
check(c.state == "done" and AK.getContract(c.id) == nil and AK.book.history[1][1] == c, "erfuellt und im Verlauf")
check(sim.money(1) == 92620 and c.bonus == 30900, "ausgezahlt genau die Gesamtsumme: " .. sim.money(1))
check(sim.noted(1, "akb_farm_done") == 1 and sim.noted(1, "akb_farm_stepDone") == 4 and sim.noted(1, "akb_farm_settled") == 4, "Meldungen: Schritte, Bonus")
check(#g_missionManager.missions == 0 and not AK.isReservedField(1), "nichts bleibt liegen")
check(g_fieldManager.fields[1].state.sown and g_fieldManager.fields[1].state.fruit ~= 1, "gesaet, andere Frucht als vorher")

---------------------------------------------------------------------------------------------------
-- Juli: Saeen geht nicht, also drei Schritte. September/Oktober: Mais hat kein Stroh
---------------------------------------------------------------------------------------------------
world(5, {offerEvening = 2}, function() sim.field({id = 1, ha = 5, ripe = true, fruit = 5}) end)
check(sim.types(sim.contracts("evening")[1]) == "harvest bale cultivate", "Juli ohne Saat")
world(8, {offerEvening = 2}, function() sim.field({id = 1, ha = 5, ripe = true, fruit = 2}) end)
check(sim.types(sim.contracts("evening")[1]) == "harvest cultivate sow", "Oktober ohne Stroh")
world(6, {offerEvening = 2}, function() sim.field({id = 1, ha = 5, ripe = true, fruit = 3}) end)
check(#sim.contracts() == 0, "Kartoffeln kommen in keinem Vertrag vor")

---------------------------------------------------------------------------------------------------
-- Feld herrichten: Pfluegen, Steine (freiwillig), Saeen
---------------------------------------------------------------------------------------------------
math.randomseed(3)
world(7, {offerPrep = 2}, function() sim.field({id = 1, ha = 5, cut = true, fruit = 1, stonesBelow = true}) end)
c = only(sim.contracts("prep", "offer"), "ein Vertrag Feld herrichten")
for _ = 1, 20 do
    if c.steps[1].type == "plowMission" then break end
    AK.book.contracts, AK.book.order = {}, {}
    sim.hour()
    c = sim.contracts("prep")[1]
end
check(sim.types(c) == "plow stonePick sow" and c.steps[2].optional, "Pfluegen, Steine freiwillig, Saeen")
check(AK.calcSums(c, 1).total == 41660 and AK.calcSums(c, 1).optional == 15430, "Steine zaehlen nicht zur Gesamtsumme")
sim.act(1, "accept", c, 0); sim.run(3000)
doStep(c, 1)
check(c.steps[2].state == "ready" and c.steps[3].state == "ready", "F6: Steine liegen nach dem Pfluegen, Saeen geht auch schon: " .. sim.states(c))
startStep(c, 2)
check(sim.button(c, 1, "start", 3) == nil or c.steps[3].state ~= "running", "Saeen wartet, solange Steine gesammelt werden")
doStep(c, 2)
check(c.steps[3].state == "ready", "danach Saeen: " .. sim.states(c))
startStep(c, 3); doStep(c, 3)
check(c.state == "done" and sim.money(1) == 41660 + 15430, "Gesamtsumme und Lohn fuer die Steine")

---------------------------------------------------------------------------------------------------
-- Gras: Maehen, Wenden (weggelassen), Wickeln
---------------------------------------------------------------------------------------------------
world(4, {offerBale = 1}, function() sim.field({id = 1, ha = 5, grass = true}) end)
c = only(sim.contracts("grass", "offer"), "ein Grasvertrag")
check(sim.types(c) == "mow tedder baleWrap", "Maehen, Wenden, Wickeln")
sim.act(1, "accept", c, 0); sim.run(3000); doStep(c, 1)
check(sim.states(c) == "paid ready ready", "Wenden und Wickeln gehen beide: " .. sim.states(c))
startStep(c, 3)
check(c.steps[2].state == "skipped", "wer wickelt, laesst das Wenden weg")
doStep(c, 3)
check(c.state == "done" and sim.money(1) == AK.calcSums(c, 1).total, "Gesamtsumme bezahlt")

---------------------------------------------------------------------------------------------------
-- Grossauftrag: drei Felder nebeneinander, mit Leihgeraeten
---------------------------------------------------------------------------------------------------
world(6, {offerMulti = 1}, function()
    for i = 1, 3 do sim.field({id = i, ha = 5, ripe = true, fruit = 1}) end
end)
AK.settings.multiTypes, AK.settings.multiMinFields = "harvestMission", 3
AK.book.contracts, AK.book.order = {}, {}
sim.hour()
c = only(sim.contracts("multi", "offer"), "ein Grossauftrag")
sums = AK.calcSums(c, 1)
check(#c.steps == 3 and sums.total == 62490 and sums.lease == 3 * 1300, "drei Felder, 62490, Miete 3900")
sim.act(1, "acceptLease", c, 0); sim.run(3000)
check(sim.states(c) == "running ready ready" and #c.steps[1].mission.vehicles == 5, "das erste Feld laeuft mit Geraeten, die anderen warten")
sim.act(1, "start", c, 2); sim.act(1, "startLease", c, 3); sim.run(6000)
check(sim.states(c) == "running running running", "alle drei laufen: " .. sim.states(c))
for i = 1, 3 do sim.work(c, i) end
for i = 1, 3 do ok, key = sim.act(1, "settle", c, i); check(ok, key) end
check(c.state == "done" and sim.money(1) == 62490 - 2 * 1300, "Lohn und Bonus, Miete nur fuer zwei Felder: " .. sim.money(1))
for _, v in ipairs(T.leased) do check(v.deleted, "Leihgeraet zurueck") end

---------------------------------------------------------------------------------------------------
-- Saison: Raps im August saeen, im Juli ernten (F2)
---------------------------------------------------------------------------------------------------
world(6, {offerSeason = 1}, function() sim.field({id = 1, ha = 5, plowed = true, weeds = true}) end)
c = only(sim.contracts("season", "offer"), "ein Saisonvertrag")
check(c.fruit == "CANOLA" and sim.types(c) == "sow fertilize herbicide harvest", "Raps: " .. sim.types(c))
check(c.steps[4].readyMonth == 11 and c.steps[4].dueMonth == 12, "Ernte in 11 Monaten, zwei Monate reif: " .. c.steps[4].readyMonth .. "-" .. c.steps[4].dueMonth)
check(AK.calcSums(c, 1).total == 41660, "Saeen und Ernten")
sim.act(1, "accept", c, 0); sim.run(3000); doStep(c, 1)
check(sim.states(c) == "paid ready ready pending", "Duengen und Unkraut gehen: " .. sim.states(c))
startStep(c, 2); doStep(c, 2)
check(c.steps[4].readyMonth == 11, "Erntemonat bleibt")
local button = sim.button(c, 1, "start", 4)
check(button == nil or button.off == "akb_off_notRipe", "die Ernte ist grau: noch nicht reif")
for month = 1, 10 do
    sim.month(); sim.settle()
    check(c.state == "active" and c.steps[4].state == "pending" and c.steps[4].readyMonth == 11, "Monat " .. month .. ": wartet auf die Ernte, " .. sim.states(c))
end
check(sim.states(c) == "paid paid skipped pending", "das Unkraut hat niemand gemacht: " .. sim.states(c))
button = sim.button(c, 1, "start", 4)
check(button ~= nil and button.off == "akb_off_notRipe" and button.offArgs[1] == "@akb_month_5", "Knopf grau: reif im Juli")
sim.month(); sim.settle()
check(c.steps[4].state == "ready" and sim.noted(1, "akb_farm_ripe") == 1, "reif im Juli, Meldung")
startStep(c, 4); doStep(c, 4)
check(c.state == "done" and sim.money(1) == 41660 + 15430, "Saison erfuellt, Duengen dazu: " .. sim.money(1))

return finish()

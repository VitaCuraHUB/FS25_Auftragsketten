-- Was gesaet wird, steht im Vertrag, und die Frist richtet sich nach dieser Frucht (Meldung von Alex am 26.12.2026: Abendkette
-- zeigte "Frucht: Weizen" von der Ernte, der Auftrag des Spiels wollte Raps, und "bis Ende Oktober" war fuer Raps zu spaet)
local AK, sim = Auftragsketten, T.sim
local check, finish = T.suite()
sim.neutral(); sim.listen(); sim.planRates()
T.npcWork, T.fieldDelay = true, 3000

g_npcManager = g_npcManager or {getNPCByName = function() return nil end}
g_fillTypeManager.getFillTypeByName = g_fillTypeManager.getFillTypeByName or function() return nil end
local pick = AK.pickSowFruit
local function wish(name)
    AK.pickSowFruit = function() return g_fruitTypeManager:getFruitTypeByName(name) end
end
---Abendkette im September bis zur laufenden Saat
local function chain(fruit)
    wish(fruit)
    sim.begin(7, {offerEvening = 1}, function() sim.field({id = 1, ha = 5, ripe = true, fruit = 1}) end)
    local c = sim.contracts("evening", "offer")[1]
    check(c ~= nil and c.steps[#c.steps].type == "sowMission" and c.steps[#c.steps].fruit == fruit and c.steps[1].fruit == "WHEAT", "Angebot nennt Weizen fuer die Ernte und die Saat: " .. tostring(c.steps[#c.steps].fruit))
    check(sim.act(1, "accept", c, 0), "angenommen"); sim.run(3000)
    for i = 1, #c.steps - 1 do
        sim.work(c, i); check(sim.act(1, "settle", c, i), "abgerechnet " .. i); sim.settle()
        check(sim.act(1, "start", c, i + 1), "gestartet " .. (i + 1)); sim.run(3000)
    end
    return c, c.steps[#c.steps]
end

local c, st = chain("CANOLA")
check(st.state == "running" and st.fruit == "CANOLA" and c.fruit == "WHEAT", "gesaet wird Raps, geerntet wurde Weizen: " .. st.state .. " " .. tostring(st.fruit))
check(st.dueMonth == AK.cal.monthNo(), "Raps geht nur noch im September: " .. st.dueMonth .. " statt " .. AK.cal.monthNo())
check(st.mission.endDate.endDay == AK.cal.endDay(AK.cal.monthNo()), "das Spiel hat dieselbe Frist")
check(sim.noted(1, "akb_farm_thisMonth") == 1, "Warnung: vorher nicht schlafen")
check(AK.getWorkArg(st) == "@akb_work_sowMission|&CANOLA", "Meldung nennt die Frucht: " .. AK.getWorkArg(st))
local shown = AK.argText(AK.getWorkArg(st))
check(string.find(shown, "akb_", 1, true) == nil and string.find(shown, "&", 1, true) == nil, "uebersetzt: " .. shown)

-- Spielstand von vor 0.13.1: laeuft schon, Frucht und Frist fehlen
st.fruit, st.dueMonth = "", AK.cal.monthNo() + 1
AK.bindLoaded()
check(st.fruit == "CANOLA" and st.dueMonth == AK.cal.monthNo(), "nach dem Laden nachgetragen: " .. tostring(st.fruit) .. " " .. st.dueMonth)
sim.work(c, #c.steps); check(sim.act(1, "settle", c, #c.steps), "Saat abgerechnet"); sim.settle()
check(c.state == "done", "Vertrag erfuellt: " .. c.state)

c, st = chain("WHEAT")
check(st.fruit == "WHEAT" and st.dueMonth == AK.cal.monthNo() + 1, "Weizen geht auch im Oktober: " .. st.dueMonth)
check(AK.getWorkArg(c.steps[1]) == "@akb_work_harvestMission|&WHEAT" and AK.getWorkArg(c.steps[3]) == "@ak_type_cultivateMission", "Ernte mit Frucht, andere Arbeiten wie bisher")
check(AK.argText("&GIBTESNICHT") == "&GIBTESNICHT", "unbekannte Frucht bleibt stehen")

-- Raps versprochen, aber erst im Oktober gestartet: die Kette geht mit einer anderen Frucht weiter, der Hof erfaehrt es
wish("CANOLA")
sim.begin(7, {offerEvening = 1}, function() sim.field({id = 1, ha = 5, ripe = true, fruit = 1}) end)
c = sim.contracts("evening", "offer")[1]
check(sim.act(1, "accept", c, 0), "angenommen"); sim.run(3000)
for i = 1, #c.steps - 1 do
    sim.work(c, i); sim.act(1, "settle", c, i); sim.settle()
    if i < #c.steps - 1 then sim.act(1, "start", c, i + 1); sim.run(3000) end
end
st = c.steps[#c.steps]
check(st.state == "ready" and st.fruit == "CANOLA" and AK.getStepDue(st) == AK.cal.monthNo() and st.dueMonth == AK.cal.monthNo() + 1, "bereit: angezeigt wird Ende September")
local function shownNow()
    local list = {}
    for _, e in ipairs(AK.getBookEntries("active", 1)) do
        for _, r in ipairs(e.rows or {}) do
            for _, v in pairs(r) do
                if type(v) == "string" and string.find(v, "bis Ende", 1, true) ~= nil then table.insert(list, v) end
            end
        end
    end
    return table.concat(list, " / ")
end
check(string.find(shownNow(), "jetzt, bis Ende September", 1, true) ~= nil and string.find(shownNow(), "Oktober", 1, true) == nil, "Schrittzeile im Auftragsbuch: " .. shownNow())
wish("WHEAT")
sim.month(); sim.settle()
check(st.state == "ready" and st.fruit == "WHEAT" and sim.noted(1, "akb_farm_newFruit") == 1, "Oktober: jetzt Weizen, mit Meldung: " .. st.state .. " " .. st.fruit)
check(AK.getStepDue(st) == AK.cal.monthNo(), "Frist Oktober")
AK.pickSowFruit = pick
return finish()

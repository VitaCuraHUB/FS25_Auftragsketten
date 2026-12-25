-- Das Anbaujahr: Marktbericht (Jahreswert je Frucht) und Lose (Festpreis), mit den echten Vorgaben und dem echten Vertragsteil
local AK, sim = Auftragsketten, T.sim
local check, finish = T.suite()
sim.neutral()
sim.listen()
math.randomseed(20261224)
AK.DEFAULTS.marketReport, AK.DEFAULTS.bookLots = false, false      -- world() schaltet beides ein, wenn die Waren da sind

-- Waren wie im Spiel: Preis je Liter, Saisonfaktoren (1 = Maerz), Ertrag je m2
local GOODS = {
    WHEAT = {"Weizen", 0.337, 0.89, {0.94, 0.85, 0.86, 0.9, 0.83, 0.81, 0.9, 1, 1.08, 1.13, 1.21, 1.08}},
    BARLEY = {"Gerste", 0.313, 0.96, {0.94, 0.85, 0.86, 0.9, 0.83, 0.81, 0.9, 1, 1.08, 1.13, 1.21, 1.08}},
    OAT = {"Hafer", 0.532, 0.57, {0.94, 0.85, 0.86, 0.9, 0.83, 0.81, 0.9, 1, 1.08, 1.13, 1.21, 1.08}},
    CANOLA = {"Raps", 0.603, 0.58, {0.99, 0.95, 0.9, 0.85, 0.81, 0.86, 0.95, 1.05, 1.1, 1.21, 1.15, 1.05}},
    SORGHUM = {"Hirse", 0.43, 0.82, {1.12, 1.04, 0.93, 0.85, 0.79, 0.79, 0.86, 0.96, 1.08, 1.16, 1.22, 1.21}},
    MAIZE = {"Mais", 0.38, 0.92, {1.2, 1.1, 1.05, 1, 0.95, 0.9, 0.8, 0.7, 0.61, 0.9, 1.33, 1.3}},
    SOYBEAN = {"Soja", 0.778, 0.45, {0.99, 1.05, 1.16, 1.42, 1.59, 1.13, 0.87, 0.81, 0.77, 0.87, 0.74, 0.64}},
    SUNFLOWER = {"Sonnenblumen", 0.673, 0.52, {1.2, 1.17, 1.05, 0.87, 0.94, 0.99, 1.1, 1.11, 1.06, 0.65, 0.74, 1.12}},
    POTATO = {"Kartoffeln", 0.222, 4.13, {1, 0.95, 0.9, 0.95, 1, 1, 1, 1.05, 1.1, 1.15, 1.1, 1.05}},
    GRASS = {"Gras", 0.045, 4.37, {1}}, FLOUR = {"Mehl", 0.69, nil, {1}}
}
T.fillTypes = {}
for name, g in pairs(GOODS) do
    table.insert(T.fillTypes, {name = name, title = g[1], pricePerLiter = g[2], economy = {factors = g[4]}, hudOverlayFilename = name .. ".dds"})
end
table.sort(T.fillTypes, function(a, b) return a.name < b.name end)
for i, ft in ipairs(T.fillTypes) do ft.index = i end
for _, desc in ipairs(T.fruits) do desc.literPerSqm = GOODS[desc.name] ~= nil and GOODS[desc.name][3] or 1 end
EconomyManager = {getPriceMultiplier = function() return 1.8 end}
local ALL = {}
for name, g in pairs(GOODS) do ALL[name] = g[2] * 1.8 end
local mill, field

---Welt im Monat period, noch ohne Lose. ha = eigener Acker von Hof 1
local function world(period, ha, prices)
    sim.begin(period, {marketReport = false, bookLots = false}, function() field = sim.field({id = 1, ha = ha or 2, cut = true, fruit = 1}) end)
    T.tradeWares()
    mill = T.addStation("ps1", "Muehle", prices or ALL)
    T.landOwner[1] = 1
    field.farmland = {id = 1}
    g_fruitTypeManager.getFillTypeByFruitTypeIndex = function(_, i) return g_fillTypeManager:getFillTypeByName(T.fruits[i].name) end
    AK.settings.marketReport, AK.settings.bookLots = true, true
    AK.book.marketSince, T.sim.notes = 0, {}
    sim.run(6000)
end
local function lots(state) return sim.contracts("lot", state) end
local function index(name) return g_fillTypeManager:getFillTypeIndexByName(name) end
local function price(name) return mill:getEffectiveFillTypePrice(index(name)) end
local function sell(farmId, name, liters) mill:sellFillType(farmId, liters, index(name), 0) end
local function names(list) local t = {} for i, c in ipairs(list) do t[i] = c.lot.fillType end table.sort(t) return table.concat(t, " ") end
local function noted(key) local n = 0 for _, x in ipairs(T.sim.notes) do if x[2] == key then n = n + 1 end end return n end

---------------------------------------------------------------------------------------------------
-- Marktbericht
---------------------------------------------------------------------------------------------------
world(1)
local n, zero = 0, 0
for name, percent in pairs(AK.book.market) do
    n = n + 1
    zero = zero + (percent == 0 and 1 or 0)
    check(percent >= -15 and percent <= 15 and percent == math.floor(percent), name .. ": ganze Prozent zwischen -15 und 15: " .. percent)
    check(math.abs(price(name) - ALL[name] * (1 + percent / 100)) < 1e-9, name .. ": der Verkaufspreis folgt dem Bericht")
end
check(n == 9 and AK.book.market.GRASS == nil and AK.book.market.FLOUR == nil, "jede Feldfrucht einmal, kein Gras und keine Waren: " .. n)
check(math.abs(price("FLOUR") - ALL.FLOUR) < 1e-9, "andere Waren unveraendert")
AK.settings.marketReport = false
AK.lots.test.startYear()
check(math.abs(price("WHEAT") - ALL.WHEAT) < 1e-9 and AK.lots.getPercent("WHEAT") == nil, "abgeschaltet: Preise wie im Spiel")

-- Saisonspitzen: bei Server und Mitspielern gleich gekappt, abgeschaltet wie im Spiel
AK.settings.marketReport = true
AK.lots.test.capSeason()
local soy = g_fillTypeManager:getFillTypeByName("SOYBEAN").economy.factors
check(soy[5] == 1.25 and soy[4] == 1.25 and soy[3] == 1.16 and soy[12] == 0.64, "Soja im Juli 1,25 statt 1,59, der Rest wie im Spiel")
AK.settings.marketReport = false
AK.lots.test.capSeason()
check(soy[5] == 1.59, "abgeschaltet: wieder wie im Spiel")

-- im Schnitt gewinnt niemand: blind und ausgeglichen
AK.settings.marketReport = true
local sum, count, best = 0, 0, {}
for _ = 1, 3000 do
    AK.book.marketNext = {}
    AK.lots.test.startYear()
    local top, topName = -99, ""
    for name, percent in pairs(AK.book.market) do
        sum, count = sum + percent, count + 1
        if percent > top then top, topName = percent, name end
    end
    best[topName] = (best[topName] or 0) + 1
end
check(math.abs(sum / count) < 0.25, string.format("im Schnitt %.2f %%", sum / count))
for name in pairs(AK.book.market) do check(best[name] > 150, name .. " war " .. (best[name] or 0) .. "-mal die beste") end

---------------------------------------------------------------------------------------------------
-- Ein Jahr: Januar Fruehjahrslose, Juli Herbstlose mit Ausblick
---------------------------------------------------------------------------------------------------
world(10)
AK.book.contracts, AK.book.order, T.sim.notes = {}, {}, {}
sim.month(); sim.settle()
check(g_currentMission.environment.currentPeriod == 11 and #lots("offer") == 3, "Januar: drei Lose, " .. #lots("offer"))
check(sim.noted(1, "akb_farm_market") == 1 and sim.noted(2, "akb_farm_market") == 1 and noted("akb_farm_lots") == 0, "eine Meldung je Hof fuer Bericht und Lose")
for _, c in ipairs(lots("offer")) do
    local desc = g_fruitTypeManager:getFruitTypeByName(c.fruit)
    check(desc.name ~= "WHEAT" and desc.name ~= "BARLEY" and desc.name ~= "CANOLA" and desc.name ~= "GRASS", desc.name .. " ist eine Fruehjahrssaat")
    local peak = 1
    for _, f in ipairs(g_fillTypeManager:getFillTypeByName(c.lot.fillType).economy.factors) do peak = math.max(peak, f) end
    local factor = c.lot.price / (GOODS[c.lot.fillType][2] * 1.8 * peak)
    check(factor > 1.09 and factor < 1.21, string.format("%s: Festpreis %.2f-mal der beste Monat", c.lot.fillType, factor))
    check(factor < 1.1 * 1.15, "und nie ueber dem kleinsten Einkaufspreis (1,1 mal Spitze mal 1,15)")
    check(c.offerUntil == c.lot.sowTo and c.lot.harvest > c.lot.sowTo and c.lot.dueMonth > c.lot.harvest and c.lot.dueMonth - c.lot.sowTo <= 18,
        "Fristen in der richtigen Reihenfolge")
end
local january = AK.book.market
for _ = 1, 6 do sim.month(); sim.settle() end
check(g_currentMission.environment.currentPeriod == 5, "Juli")
local autumn = names(lots("offer"))
check(#lots("offer") == 2 and not string.find(autumn, "MAIZE") and not string.find(autumn, "OAT"), "zwei von drei Herbstfruechten: " .. autumn)
check(AK.book.marketNext.WHEAT ~= nil and AK.book.marketNext.MAIZE == nil and AK.book.market == january, "Ausblick nur fuer die Herbstsaat, das laufende Jahr bleibt")
check(noted("akb_farm_marketNext") >= 1, "Ausblick gemeldet")
local promised = AK.book.marketNext.WHEAT
for _ = 1, 6 do sim.month(); sim.settle() end
check(AK.book.market.WHEAT == promised and next(AK.book.marketNext) == nil, "im Januar gilt genau, was im Juli angekuendigt war")

-- ein neuer Spielstand im August hat sofort Lose, die man noch saeen kann
world(6)
check(#lots("offer") == 2 and lots("offer")[1].lot.sowFrom >= AK.cal.monthNo(), "Start im August: sofort zwei Herbstlose")

-- Start im Juni: bis zum Juli ist keine Saatzeit mehr, also schon die fuer den Herbst
world(4)
check(#lots("offer") == 2 and AK.cal.periodOf(lots("offer")[1].lot.sowFrom) >= 6, "Start im Juni: Herbstlose, nicht nichts")
world(12)
check(#lots("offer") == 3, "Start im Februar: drei Fruehjahrslose")

-- keine Frucht kommt zu oft und keine zu selten
world(11)
AK.book.lotDrawn = {}
local drawn = {}
for _ = 1, 400 do
    for _, c in ipairs(AK.lots.test.draw(6)) do drawn[c.lot.fillType] = (drawn[c.lot.fillType] or 0) + 1 end
end
check(drawn.OAT > 190 and drawn.MAIZE > 190 and drawn.SOYBEAN > 190 and drawn.SUNFLOWER > 190 and drawn.SORGHUM > 190, "einfache Fruechte gleich oft: " .. drawn.OAT .. " " .. drawn.MAIZE)
check(drawn.POTATO > 40 and drawn.POTATO < 120, "Kartoffeln seltener: " .. drawn.POTATO)

---------------------------------------------------------------------------------------------------
-- Annehmen, verkaufen, Festpreis
---------------------------------------------------------------------------------------------------
world(11)
local offer = lots("offer")[1]
local name = offer.lot.fillType
local before = #AK.book.order
sim.act(1, "accept", offer, 0)
local c = lots("active")[1]
check(c ~= nil and c.farmId == 1 and c.id ~= offer.id and AK.getContract(offer.id) == offer and #AK.book.order == before + 1, "Los genommen, das Angebot bleibt fuer die anderen")
local wanted = math.floor(3 * 10000 * GOODS[name][3] * 1.6 / 1000 + 0.5) * 1000
check(c.lot.liters == wanted, string.format("kleiner Hof: Ernte von 3 ha, %d Liter", c.lot.liters))
local a = AK.getActions(offer, 1)[1]
check(a.off == "akb_off_lotHave", "dasselbe Los nicht zweimal")
a = AK.getActions(lots("offer")[2], 1)[1]
check(a.off == "akb_off_lotLimit" and a.offArgs[1] == 1, "ein Los je Ziehung")
check(AK.getActions(offer, 2)[1].off == nil and #AK.getActions(offer, 0) == 0, "der andere Hof kann es auch nehmen, wer keinen Hof hat nicht")
sim.act(2, "accept", offer, 0)
check(#lots("active") == 2, "zwei Hoefe, zwei eigene Lose")

local paid, market = sim.money(1), price(name)
sell(1, name, 10000)
sim.run(1200)
local extra = math.floor(10000 * math.max(0, c.lot.price - market))
check(c.lot.delivered == 10000 and math.abs(sim.money(1) - paid - 10000 * market - extra) <= 1 and c.lot.topUp >= extra - 1, string.format("10.000 l: Handel plus Aufschlag bis zum Festpreis (%d)", extra))
check(lots("active")[2].lot.delivered == 0, "der Verkauf zaehlt nur fuer den eigenen Hof")
sell(1, "FLOUR", 5000)
sim.run(1200)
check(c.lot.delivered == 10000, "andere Waren zaehlen nicht")

-- der Handel zahlt mehr: der Hof bekommt mehr, kein Aufschlag
local topUp = c.lot.topUp
AK.book.market[name] = 15
AK.lots.test.capSeason()
mill.prices[index(name)] = c.lot.price * 1.4
paid = sim.money(1)
local high = price(name)        -- mit dem Jahreswert der Frucht, der ist gewuerfelt
sell(1, name, 1000)
sim.run(1200)
check(high > c.lot.price and c.lot.topUp == topUp and sim.money(1) - paid >= 1000 * high - 1, "Handel ueber dem Festpreis: voller Handelspreis")
mill.prices[index(name)] = ALL[name]

-- in vielen kleinen Schritten wie beim Abladen, ueber die Menge hinaus
paid, topUp = sim.money(1), c.lot.topUp
local left = c.lot.liters - c.lot.delivered
local perLiter = c.lot.price - price(name)
for _ = 1, math.ceil((left + 5000) / 37) do sell(1, name, 37) end
sim.run(1200)
check(c.state == "done" and AK.getContract(c.id) == nil and c.lot.delivered == c.lot.liters, "Menge erreicht: Los erfuellt")
check(math.abs(c.lot.topUp - topUp - left * perLiter) <= 1, string.format("Aufschlag auf den Euro fuer genau die Restmenge: %d", c.lot.topUp - topUp))
check(noted("akb_farm_lotDone") == 1 and noted("akb_farm_done") == 0 and c.bonus == 0, "eine Meldung, kein zweiter Bonus")
check(AK.book.history[1][1] == c and next(AK.book.rep[1] or {}) == nil, "im Verlauf, kein Kunde bekommt Punkte")
check(AK.getActions(offer, 1)[1].off == "akb_off_lotLimit", "ein erfuelltes Los zaehlt fuer diese Ziehung")

---------------------------------------------------------------------------------------------------
-- Zurueckgeben, Ablauf, grosser Hof, Loeschen, Speichern
---------------------------------------------------------------------------------------------------
world(11)
offer = lots("offer")[1]
sim.act(1, "accept", offer, 0)
c = lots("active")[1]
sim.act(1, "cancel", c, 0)
check(c.state == "cancelled" and #lots("active") == 0 and AK.getActions(lots("offer")[2], 1)[1].off == nil, "nichts verkauft: zurueckgeben und ein anderes nehmen")
sim.act(1, "accept", lots("offer")[2], 0)
c = lots("active")[1]
sell(1, c.lot.fillType, 5000)
sim.run(1200)
sim.act(1, "cancel", c, 0)
check(AK.getActions(lots("offer")[1], 1)[1].off == "akb_off_lotLimit", "schon verkauft: das Los ist verbraucht")

world(11)
offer = lots("offer")[1]
sim.act(1, "accept", offer, 0)
c = lots("active")[1]
sell(1, c.lot.fillType, 5000)
paid = nil
for _ = 1, 24 do if c.state == "active" then sim.month(); sim.settle() end end
check(c.state == "ended" and c.closeReason == "akb_reason_lotOver" and AK.cal.monthNo() == c.lot.dueMonth + 1, "Zeit um: Ende ohne Strafe, genau nach der Frist")
check(noted("akb_farm_lotOver") >= 1 and noted("akb_farm_ended") == 0, "eigene Meldung")

world(11, 40)
offer = lots("offer")[1]
check(AK.lots.getLimit(1) == 2 and AK.lots.getLimit(2) == 1, "ab 15 ha eigenem Acker zwei Lose")
check(AK.lots.getLiters(offer, 1) > 3 * AK.lots.getLiters(offer, 2), "grosser Hof: Menge nach eigenem Acker")
sim.act(1, "accept", offer, 0); sim.act(1, "accept", lots("offer")[2], 0)
check(#lots("active") == 2, "beide genommen")
g_messageCenter:publish(MessageType.FARM_DELETED, 1)
check(#lots("active") == 0 and #lots("offer") == 3, "Hof geloescht: seine Lose sind weg, die Angebote bleiben")

world(11)
sim.act(1, "accept", lots("offer")[1], 0)
c = lots("active")[1]
sell(1, c.lot.fillType, 1000); sim.run(1200)
local old, oldMarket = T.difference ~= nil and c, AK.book.market
AK.saveBook("/sg"); AK.book = AK.newBook(); AK.loadBook("/sg")
local again = AK.getContract(c.id)
check(again ~= nil and again.lot.delivered == 1000 and again.lot.price == AK.cleanFloat(c.lot.price) and again.lot.topUp == c.lot.topUp and again.lot.dueMonth == c.lot.dueMonth, "Los gespeichert und geladen")
local same = true
for k, v in pairs(oldMarket) do same = same and AK.book.market[k] == v end
check(same and AK.book.marketSince > 0, "Marktbericht gespeichert: Neuladen wuerfelt nicht neu")
check(#lots("offer") == 3, "die Angebote auch")

-- ohne Verkaufsstelle fuer eine Frucht gibt es kein Los dafuer; mit nur einer Frucht genau eins
world(11, 2, {OAT = 0.95})
check(names(lots("offer")) == "OAT", "nur Hafer verkaeuflich: ein Los")
world(11, 2, {FLOUR = 1})
check(#lots("offer") == 0 and next(AK.book.market) == nil, "keine Feldfrucht verkaeuflich: nichts, kein Fehler")
AK.settings.bookLots = false
AK.updateOffers()
return finish()

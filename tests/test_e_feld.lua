-- Feld-Paket: dicker Auftrag je Monat, Gesellenstueck, Schlusszahlung, Anbauzusage mit Guete, Winterkunde, Kundenliste
local AK, sim = Auftragsketten, T.sim
local check, finish = T.suite()
sim.neutral()
sim.listen()
sim.planRates()
math.randomseed(20261226)

-- die Felder des Schemas legt der Lieferkern an; hier nur, falls sie noch fehlen
local have = {}
for _, f in ipairs(AK.SCHEMA.contract) do have[f.name] = true end
for _, f in ipairs({{"finalShare", "f32"}, {"quality", "f32"}, {"once", "bool"}, {"revier", "str"}, {"notBefore", "u16"}}) do
    if not have[f[1]] then table.insert(AK.SCHEMA.contract, {name = f[1], typ = f[2], save = true, net = true}) end
end

local GOODS = {WHEAT = {"Weizen", 0.337, 0.89}, BARLEY = {"Gerste", 0.313, 0.96}, OAT = {"Hafer", 0.532, 0.57},
    CANOLA = {"Raps", 0.603, 0.58}, MAIZE = {"Mais", 0.38, 0.92}, SOYBEAN = {"Soja", 0.778, 0.45},
    SUNFLOWER = {"Sonnenblumen", 0.673, 0.52}, SORGHUM = {"Hirse", 0.43, 0.82}, POTATO = {"Kartoffeln", 0.222, 4.13}}
T.fillTypes = {}
for name, g in pairs(GOODS) do
    table.insert(T.fillTypes, {name = name, title = g[1], pricePerLiter = g[2], economy = {factors = {1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1}}})
end
table.sort(T.fillTypes, function(a, b) return a.name < b.name end)
for i, ft in ipairs(T.fillTypes) do ft.index = i end
for _, desc in ipairs(T.fruits) do desc.literPerSqm = GOODS[desc.name] ~= nil and GOODS[desc.name][3] or 1 end
EconomyManager = {getPriceMultiplier = function() return 1 end}
local PRICES = {}
for name, g in pairs(GOODS) do PRICES[name] = g[2] end

-- schon beim Aufsetzen der Welt da (stubs_b setzt es erst in T.tradeWares)
g_fruitTypeManager.getFillTypeByFruitTypeIndex = function(_, i) return g_fillTypeManager.getFillTypeByName ~= nil and g_fillTypeManager:getFillTypeByName(T.fruits[i].name) or nil end

local mill
local function world(period, offers, fields, online)
    sim.begin(period, offers or {}, function()
        for i = 1, 24 do
            local ha = 4 + (i % 7)
            sim.field({id = i, ha = ha, ripe = i % 2 == 0, cut = i % 4 == 1, plowed = i % 4 == 3, fruit = 1})
        end
        fields()
    end, online or {1})
    T.tradeWares()
    mill = T.addStation("ps1", "Muehle", PRICES)
end
local function none() end

local function offers() return sim.contracts(nil, "offer") end
local function bigs()
    local list = {}
    for _, c in ipairs(offers()) do
        if AK.getFinalShare(c) > 0 and not AK.isOnce(c) then list[#list + 1] = c end
    end
    return list
end
local function gesells(farmId)
    local list = {}
    for _, c in ipairs(offers()) do
        if AK.isOnce(c) and c.forFarmId == farmId then list[#list + 1] = c end
    end
    return list
end
local function fieldsOf(c)
    local seen, n = {}, 0
    for _, st in ipairs(c.steps) do
        if not seen[st.fieldId] then seen[st.fieldId] = true; n = n + 1 end
    end
    return n
end
local function full(c)
    local sum = 0
    for _, st in ipairs(c.steps) do sum = sum + (st.optional and 0 or st.pay + AK.getFinalPart(c, st)) end
    return sum
end
local function workAll(c)
    for i = 1, #c.steps do
        local st = c.steps[i]
        if st.state == "ready" then sim.act(1, "start", c, i); sim.run(6000) end
        if st.state == "running" then sim.work(c, i); sim.act(1, "settle", c, i); sim.run(2000) end
    end
end

---------------------------------------------------------------------------------------------------
-- Dicker Auftrag: 12 Monate lang jeden Monat genau ein Angebot
---------------------------------------------------------------------------------------------------
T.npcWork = true
world(6, {}, none)
AK.settings.bookGesell, AK.settings.bookGrowing, AK.settings.bookWinter = false, false, false
for _, o in ipairs(offers()) do AK.dropOffer(o) end
AK.book.lotDrawn = {}
sim.hour()
local seenIds, shapes = {}, {}
for month = 1, 12 do
    local list = bigs()
    check(#list == 1, "Monat " .. month .. ": genau ein dickes Angebot, waren " .. #list)
    local c = list[1]
    if c ~= nil then
        check(AK.field.isBig(c), "gemerkt als dicker Auftrag")
        check(fieldsOf(c) >= 2 and fieldsOf(c) <= 3 or #c.steps >= 3 and #c.steps <= 4, "2 bis 3 Felder oder 3 bis 4 Schritte: "
            .. fieldsOf(c) .. " Felder, " .. #c.steps .. " Schritte")
        check(c.finalShare == 25 and c.revier == "acker" and c.vehicle == nil, "Schlusszahlung, Acker, kein Fahrzeug")
        check(c.offerUntil == AK.cal.monthNo(), "gilt bis Monatsende")
        local sums = AK.calcSums(c, FarmManager.SPECTATOR_FARM_ID)
        check(sums.final > 0 and sums.total == sums.fixed + sums.bonus and sums.net == sums.total - sums.lease, "Summen stimmen")
        check(math.abs(sums.final - full(c) * 0.25) < 30, "Schlusszahlung ein Viertel: " .. sums.final .. " von " .. full(c))
        check(not seenIds[c.id], "jeden Monat ein neues")
        seenIds[c.id] = true
    end
    sim.month()
    sim.settle()
end

-- Groesse nach dem Alter des Buchs
world(6, {}, none)
AK.book.monthNo = 3
check(select(1, AK.field.getWindow()) == 25000 and select(2, AK.field.getWindow()) == 35000, "frueh 25 bis 35")
AK.book.monthNo = 10
check(select(1, AK.field.getWindow()) == 40000 and select(2, AK.field.getWindow()) == 60000, "mittel 40 bis 60")
AK.book.monthNo = 30
check(select(1, AK.field.getWindow()) == 60000 and select(2, AK.field.getWindow()) == 100000, "spaet 60 bis 100")

-- angenommen: in diesem Monat kommt kein zweites
AK.book.monthNo = 3
AK.settings.bookGesell, AK.settings.bookGrowing, AK.settings.bookWinter = false, false, false
AK.book.lotDrawn = {}
sim.hour()
local c = bigs()[1]
check(c ~= nil and sim.act(1, "accept", c, 0), "angenommen")
sim.hour(); sim.hour()
check(#bigs() == 0, "vergeben: keins mehr in diesem Monat")

-- abgeschaltet
AK.settings.bookBig = false
AK.book.lotDrawn = {}
for _, o in ipairs(offers()) do AK.dropOffer(o) end
sim.hour()
check(#bigs() == 0, "bookBig aus: nichts")
AK.settings.bookBig = true

---------------------------------------------------------------------------------------------------
-- Gesellenstueck: je Hof einmal, ohne Ruf-Sperre, Schlusszahlung bei jedem Ausgang
---------------------------------------------------------------------------------------------------
math.randomseed(20261226)    -- die Zahlen des Gesellenstuecks haengen vom Zufall ab: feste Reihe, egal was vorher gezogen wurde
world(6, {}, none)
AK.settings.bookBig, AK.settings.bookGrowing, AK.settings.bookWinter = false, false, false
AK.book.lotDrawn = {}
for _, o in ipairs(offers()) do AK.dropOffer(o) end
sim.hour()
for farmId = 1, 3 do check(#gesells(farmId) == 1, "Hof " .. farmId .. ": ein Gesellenstueck, waren " .. #gesells(farmId)) end
sim.hour(); sim.hour()
check(#gesells(1) == 1, "kein zweites")
c = gesells(1)[1]
check(c.finalShare == 25 and (fieldsOf(c) == 3 or #c.steps == 3), "drei Felder oder drei Schritte")
local gear = true
for _, st in ipairs(c.steps) do gear = gear and (st.optional or st.leaseCount > 0) end
check(gear, "mit Leihgeraeten")
local net = AK.calcSums(c, 1).net
check(net >= 15000 and net <= 45000, "netto in etwa 25 bis 35 Tausend: " .. net)
check(sim.button(c, 2, "accept").off == "akb_off_otherFarm", "fuer einen anderen Hof grau")
check(AK.field.isBig(c) == false, "kein Teil des dicken Monatsauftrags")

-- ohne Ruf-Sperre: bei Neukunden gibt es sonst keine grossen Vertraege
function AK.canTakeTier() return false, 3 end
c.tier = "large"
check(sim.button(c, 1, "accept").off == nil, "Gesellenstueck ohne Ruf-Sperre")
function AK.canTakeTier() return true end

-- gekuendigt ohne bezahlte Arbeit: es kommt wieder
check(sim.act(1, "accept", c, 0), "annehmen")
sim.run(6000)
sim.hour()
check(#gesells(1) == 0, "laeuft: kein neues")
check(sim.act(1, "cancel", c, 0), "kuendigen")
sim.hour()
check(#gesells(1) == 1, "ohne Arbeit gekuendigt: wieder da")

-- eine Arbeit bezahlt, dann gekuendigt: kein Lohn verloren, kein neues
c = gesells(1)[1]
local before = sim.money(1)
local first = c.steps[1].pay
local part = AK.getFinalPart(c, c.steps[1])
sim.act(1, "accept", c, 0); sim.run(6000)
sim.work(c, 1); sim.act(1, "settle", c, 1); sim.run(2000)
check(c.steps[1].state == "paid" and c.heldMoney == part and part > 0, "Teil zurueckbehalten: " .. c.heldMoney)
check(sim.money(1) - before == first, "sofort nur der kleinere Lohn")
sim.act(1, "cancel", c, 0); sim.run(3000)
check(sim.money(1) - before == first + part, "gekuendigt: der zurueckbehaltene Lohn kommt trotzdem, " .. (sim.money(1) - before))
check(c.bonus == part and c.heldMoney == 0, "steht in der Geschichte")
sim.hour()
check(#gesells(1) == 0, "nach bezahlter Arbeit nicht noch einmal")

-- ganz erfuellt: auf dem Konto der volle Lohn plus Bonus, Meldung mit Summe
c = gesells(2)[1]
T.landOwner = T.landOwner or {}
local total = AK.calcSums(c, FarmManager.SPECTATOR_FARM_ID).total
local lease = 0
before = sim.money(2)
g_i18n.texts.ak_hm_done_total = "Geschafft: %s. Zusammen habt ihr damit %s verdient."
sim.online({2})
sim.notes = {}
sim.act(2, "accept", c, 0); sim.run(6000)
for _ = 1, 30 do
    local busy = false
    for i, st in ipairs(c.steps) do
        if st.state == "ready" then sim.act(2, "start", c, i); sim.run(6000) end
        if st.state == "running" then
            lease = lease + (st.useLease and st.leaseCost or 0)
            sim.work(c, i); sim.act(2, "settle", c, i); sim.run(3000)
            busy = true
        end
    end
    if c.state ~= "active" then break end
    if not busy then sim.month() end
end
sim.settle()
check(c.state == "done", "Gesellenstueck erfuellt: " .. c.state .. " " .. sim.states(c))
if c.state == "done" then
    check(math.abs(sim.money(2) - before - total) <= 40, "alles bekommen: " .. (sim.money(2) - before) .. " von " .. total)
    check(sim.noted(2, "ak_hm_done_total") == 1 and sim.noted(2, "akb_farm_done") == 0, "Meldung mit Summe")
end
sim.online({1})

-- Hof geloescht: Merker und Angebot weg
AK.callModules("onFarmDeleted", 3)
check(AK.book.lotDrawn["akfeld.gesell.3"] == nil and #gesells(3) == 0, "geloeschter Hof")

---------------------------------------------------------------------------------------------------
-- makeMulti mit Vorgaben (Geschichten)
---------------------------------------------------------------------------------------------------
world(3, {}, function()
    sim.field({id = 30, ha = 5, plowed = true})
    sim.field({id = 31, ha = 5, ripe = true, fruit = 1})
    sim.field({id = 32, ha = 5, ripe = true, fruit = 1})
end)
AK.settings.bookBig, AK.settings.bookGesell, AK.settings.bookGrowing, AK.settings.bookWinter = false, false, false, false
for _, o in ipairs(offers()) do AK.dropOffer(o) end
local m = AK.field.makeMulti({farmId = 1, fields = {31, 32}, type = "harvestMission", customerName = "Opa", revier = "acker"})
check(m ~= nil and m.kind == "multi" and #m.steps == 2 and m.customerName == "Opa" and m.forFarmId == 1 and m.finalShare == 0,
    "zwei Felder ernten")
local s = AK.field.makeMulti({farmId = 1, steps = {{types = "sowMission", fieldId = 30, fruit = "WHEAT"},
    {types = "harvestMission", fieldId = 30, fruit = "WHEAT"}}, finalShare = 25, once = true})
check(s ~= nil and s.kind == "season" and #s.steps == 2 and s.once == true and s.finalShare == 25, "Saison aus Schritten")
check(AK.field.makeMulti({farmId = 1, fields = {31}}) == nil, "Feld schon im Angebot: nichts")
check(AK.field.makeMulti({farmId = 1, fields = {999}}) == nil, "unbekanntes Feld: nichts")
local one = AK.field.makeMulti({farmId = 2, steps = 1, revier = "acker", customerName = "Opa"})
check(one ~= nil and #one.steps == 1 and one.forFarmId == 2 and one.finalShare == 0 and one.id ~= nil, "nur ein Schritt")

---------------------------------------------------------------------------------------------------
-- Alte Vertraege: auf den Euro wie vorher
---------------------------------------------------------------------------------------------------
world(6, {offerMulti = 1, multiTypes = "harvestMission", multiMinFields = 2, multiMaxFields = 2}, none)
AK.settings.bookBig, AK.settings.bookGesell, AK.settings.bookGrowing, AK.settings.bookWinter = false, false, false, false
for _, o in ipairs(offers()) do AK.dropOffer(o) end
sim.hour()
c = sim.contracts("multi", "offer")[1]
local sums = AK.calcSums(c, 1)
check(sums.final == 0 and AK.getFinalPart(c, c.steps[1]) == 0 and sums.total == sums.fixed + sums.bonus
    and sums.bonus == AK.calcBonus(sums.fixed, sums.bonusPercent), "wie vorher gerechnet")
before = sim.money(1)
local pay1 = c.steps[1].pay
sim.act(1, "accept", c, 0); sim.run(6000); sim.work(c, 1); sim.act(1, "settle", c, 1); sim.run(2000)
check(sim.money(1) - before == pay1 and c.heldMoney == 0, "voller Lohn sofort")
sim.act(1, "start", c, 2); sim.run(6000); sim.work(c, 2); sim.act(1, "settle", c, 2); sim.run(3000)
check(sim.money(1) - before == sums.total and c.state == "done", "Summe auf den Euro: " .. (sim.money(1) - before) .. " / " .. sums.total)

---------------------------------------------------------------------------------------------------
-- Anbauzusage mit Guete
---------------------------------------------------------------------------------------------------
local quality = {}      -- fieldId -> {limeLevel, weedState, sprayLevel}
local update = Field.updateState
Field.updateState = function(self)
    update(self)
    for k, v in pairs(quality[self.id] or {}) do self.fs[k] = v end
end

local function growWorld(period)
    world(period or 6, {}, function()
        sim.field({id = 40, ha = 3, owned = true, plowed = true})
        sim.field({id = 41, ha = 3, owned = true, plowed = true})
    end)
    for _, id in ipairs({40, 41}) do
        g_fieldManager.fields[id].farmland = {id = id}
        T.landOwner[id] = 1
    end
    AK.settings.bookBig, AK.settings.bookGesell, AK.settings.bookWinter = false, false, false
    for _, o in ipairs(offers()) do AK.dropOffer(o) end
    AK.book.lotDrawn = {}
end

growWorld(1)
local f = AK.lots.checkQuality(g_fieldManager.fields[40])
check(f.limed == false and f.weedfree == false and f.fertilized == false, "ohne Werte nichts erfuellt")
quality[40] = {limeLevel = 1, weedState = 0, sprayLevel = 2}
f = AK.lots.checkQuality(g_fieldManager.fields[40])
check(f.limed and f.weedfree and f.fertilized, "gekalkt, sauber, gedüngt")

-- jede Feldfrucht kann dran sein, keine bevorzugt
local fruits = {}
for _ = 1, 40 do
    for _, o in ipairs(offers()) do AK.dropOffer(o) end
    local g = AK.lots.makeGrowing(1, 40)
    if g ~= nil then fruits[g.fruit] = (fruits[g.fruit] or 0) + 1 end
end
local n = 0
for _ in pairs(fruits) do n = n + 1 end
check(n >= 4, "verschiedene Fruechte: " .. n)
growWorld()
quality[40] = {limeLevel = 1, weedState = 0, sprayLevel = 2}

local g = AK.lots.makeGrowing(1, 40, "WHEAT", {"limed", "weedfree"})
check(g ~= nil and g.kind == "lot" and g.forFarmId == 1 and g.lot.liters > 0 and g.lot.draw == 40, "Zusage fuers Feld")
local q = AK.lots.getQuality(g)
check(q.field == 40 and #q.need == 2 and q.pct >= 8 and q.pct <= 12 and not q.checked, "Bedingungen und Zuschlag")
check(AK.lots.makeGrowing(1, 41, "WHEAT") == nil, "je Ernte eine Zusage")
check(AK.lots.makeGrowing(2, 40) == nil and AK.lots.makeGrowing(1, 999) == nil, "nur auf eigenem Feld")
check(sim.button(g, 2, "accept") == nil and sim.button(g, 1, "accept") ~= nil, "nur der Hof selbst")
check(AK.lots.getLiters(g, 1) == g.lot.liters, "feste Menge")
check(sim.act(1, "accept", g, 0), "Zusage angenommen")
check(g.state == "active" and g.farmId == 1 and #sim.contracts("lot") == 1, "die Zusage wird selbst zum Vertrag")

-- ein Los derselben Frucht ist nach dem Annehmen gesperrt
AK.addContract({kind = "lot", state = "offer", customer = "", customerName = "", payFactor = 1, tier = "small", fruit = "WHEAT",
    offerUntil = AK.cal.monthNo() + 3, lot = {fillType = "WHEAT", price = 0.5, percent = 10, draw = AK.cal.monthNo(), sowFrom = 0,
        sowTo = 0, harvest = 0, dueMonth = AK.cal.monthNo() + 9, liters = 0, delivered = 0, topUp = 0}})
local los = sim.contracts("lot", "offer")[1]
check(sim.button(los, 1, "accept").off == "akb_off_lotHave", "Los gesperrt: " .. tostring(sim.button(los, 1, "accept").off))
AK.dropOffer(los)

-- noch nicht reif: nicht gemessen
sim.hour()
check(not AK.lots.getQuality(g).checked, "noch nicht gemessen")
-- reif, gekalkt, aber Unkraut
quality[40] = {limeLevel = 1, weedState = 3, sprayLevel = 0}
local st40 = g_fieldManager.fields[40].state
st40.plowed, st40.sown, st40.ripe, st40.fruit = false, true, true, 1
sim.hour()
q = AK.lots.getQuality(g)
check(q.checked and q.ok.limed and not q.ok.weedfree, "gemessen bei der Ernte: " .. g.quality)
before = sim.money(1)
mill:sellFillType(1, g.lot.liters, g_fillTypeManager:getFillTypeIndexByName("WHEAT"), 0)
sim.run(3000)
local paid = sim.money(1) - before - g.lot.liters * PRICES.WHEAT
local base = g.lot.liters * (g.lot.price - PRICES.WHEAT)
local bonus = g.lot.liters * g.lot.price * q.pct / 100 / 2
check(math.abs(paid - base - bonus) < 5, "Festpreis plus halber Guetezuschlag: " .. paid .. " / " .. (base + bonus))
check(g.state == "done" and math.abs(g.lot.topUp - paid) < 5, "erfuellt")

-- ohne erfuellte Bedingung nur der Festpreis
growWorld()
quality[40] = {limeLevel = 0, weedState = 3, sprayLevel = 0}
g = AK.lots.makeGrowing(1, 40, "WHEAT", {"limed", "weedfree"})
sim.act(1, "accept", g, 0)
st40 = g_fieldManager.fields[40].state
st40.plowed, st40.sown, st40.ripe, st40.fruit = false, true, true, 1
before = sim.money(1)
mill:sellFillType(1, g.lot.liters, g_fillTypeManager:getFillTypeIndexByName("WHEAT"), 0)
sim.run(3000)
paid = sim.money(1) - before - g.lot.liters * PRICES.WHEAT
check(math.abs(paid - g.lot.liters * (g.lot.price - PRICES.WHEAT)) < 5, "nur Festpreis: " .. paid)

-- monatliche Angebote: eines je Hof, abgeschaltet keine
growWorld()
AK.lots.updateGrowing()
AK.lots.updateGrowing()
check(#sim.contracts("lot", "offer") == 1, "eines im Monat")
for _, o in ipairs(offers()) do AK.dropOffer(o) end
AK.settings.bookGrowing, AK.book.lotDrawn = false, {}
AK.lots.updateGrowing()
check(#sim.contracts("lot", "offer") == 0, "abgeschaltet")
quality = {}

---------------------------------------------------------------------------------------------------
-- Nachpruefung: besondere Angebote verdraengen die normalen nicht
---------------------------------------------------------------------------------------------------
world(6, {offerMulti = 1, multiTypes = "harvestMission", multiMinFields = 2, multiMaxFields = 2}, none)
AK.settings.bookBig, AK.settings.bookGesell, AK.settings.bookGrowing, AK.settings.bookWinter = false, false, false, false
for _, o in ipairs(offers()) do AK.dropOffer(o) end
local ripe = {}
for i = 2, 24, 2 do ripe[#ripe + 1] = i end
check(AK.field.makeMulti({farmId = 1, fields = {ripe[1], ripe[2]}, type = "harvestMission"}) ~= nil, "besonderes Angebot steht")
sim.hour()
local normal = 0
for _, o in ipairs(sim.contracts("multi", "offer")) do if (o.revier or "") == "" then normal = normal + 1 end end
check(normal == 1, "das normale Grossangebot kommt trotzdem: " .. normal)

-- und sie zaehlen nicht gegen die grossen: weder als offenes Angebot noch fuer die Pause
for _, o in ipairs(offers()) do AK.dropOffer(o) end
local big = AK.field.makeMulti({farmId = 1, fields = {ripe[1], ripe[2]}, type = "harvestMission"})
big.tier = "large"
AK.settings.tierProbSmall, AK.settings.tierProbMedium, AK.settings.tierProbLarge, AK.settings.largeMaxOffers = 1, 0, 1000000, 1
AK.largeCooldownUntil = 0
check(AK.pickTargetTier() == "large", "grosse normale Angebote bleiben moeglich")
AK.onLargeAccepted(big)
check(AK.largeCooldownUntil == 0, "das besondere startet keine Pause")

---------------------------------------------------------------------------------------------------
-- Nachpruefung: angenommenes dickes Angebot sperrt den naechsten Monat nicht
---------------------------------------------------------------------------------------------------
world(6, {}, none)
AK.settings.bookGesell, AK.settings.bookGrowing, AK.settings.bookWinter = false, false, false
for _, o in ipairs(offers()) do AK.dropOffer(o) end
AK.book.lotDrawn = {}
sim.hour()
c = bigs()[1]
check(c ~= nil and sim.act(1, "accept", c, 0), "angenommen")
sim.month()
sim.settle()
sim.hour()
check(c.state == "active" and #bigs() == 1, "Vertrag laeuft noch, trotzdem ein neues: " .. c.state .. " " .. #bigs())

---------------------------------------------------------------------------------------------------
-- Nachpruefung: ein anderer einmaliger Vertrag ist nicht das Gesellenstueck; geloeschter Hof
---------------------------------------------------------------------------------------------------
world(6, {}, none)
AK.settings.bookBig, AK.settings.bookGesell, AK.settings.bookGrowing, AK.settings.bookWinter = false, false, false, false
for _, o in ipairs(offers()) do AK.dropOffer(o) end
AK.book.lotDrawn = {}
local story = AK.field.makeMulti({farmId = 1, steps = 1, once = true, customerName = "Opa"})
check(story ~= nil and sim.act(1, "accept", story, 0), "einmaliger Geschichtenschritt angenommen")
AK.settings.bookGesell = true
sim.hour()
check(#gesells(1) == 1, "das Gesellenstueck kommt trotzdem")
local other = AK.field.makeMulti({farmId = 3, steps = 1, customerName = "Opa"})
check(other ~= nil, "Angebot fuer Hof 3")
AK.callModules("onFarmDeleted", 3)
check(AK.getContract(other.id) == nil, "Angebote des geloeschten Hofs sind weg")

---------------------------------------------------------------------------------------------------
-- Nachpruefung: Anbauzusage
---------------------------------------------------------------------------------------------------
local function ripen(id)
    local st = g_fieldManager.fields[id].state
    st.plowed, st.sown, st.ripe, st.cut, st.fruit = false, true, true, false, 1
end
local function normalLot(fruit)
    local l = {kind = "lot", state = "offer", customer = "", customerName = "", payFactor = 1, tier = "small", fruit = fruit,
        offerUntil = AK.cal.monthNo() + 3, lot = {fillType = fruit, price = 0.5, percent = 10, draw = AK.cal.monthNo(), sowFrom = 0,
            sowTo = 0, harvest = 0, dueMonth = AK.cal.monthNo() + 9, liters = 0, delivered = 0, topUp = 0}}
    AK.addContract(l)
    return l
end
local wheat = function() return g_fillTypeManager:getFillTypeIndexByName("WHEAT") end

-- ein nur angebotener Vertrag sperrt nichts
growWorld()
g = AK.lots.makeGrowing(1, 40, "WHEAT", {"limed"})
local l = normalLot("WHEAT")
check(sim.button(l, 1, "accept").off == nil, "das Los bleibt annehmbar: " .. tostring(sim.button(l, 1, "accept").off))
check(sim.act(1, "accept", l, 0), "Los angenommen")
check(AK.getContract(g.id) == nil, "die offene Zusage dazu faellt weg")
-- mit laufendem Los bleibt eine Zusage gesperrt
check(AK.lots.makeGrowing(1, 40, "WHEAT") == nil, "nie stapeln")

-- Feldnummer und Ziehungsmonat koennen gleich sein: die Zusage ist trotzdem kein Los dieser Ziehung
growWorld()
g = AK.lots.makeGrowing(1, 40, "WHEAT", {"limed"})
sim.act(1, "accept", g, 0)
check(AK.lots.has(1, {lot = {draw = 40, fillType = "WHEAT"}}) == false, "Zusage gilt nicht als Los")

-- Lagerware vor der Ernte zaehlt nicht
growWorld()
quality[40] = {limeLevel = 1, weedState = 0, sprayLevel = 2}
g = AK.lots.makeGrowing(1, 40, "WHEAT", {"limed"})
sim.act(1, "accept", g, 0)
before = sim.money(1)
mill:sellFillType(1, 1000, wheat(), 0)
sim.run(3000)
check(g.lot.delivered == 0 and g.lot.topUp == 0, "vor der Ernte zaehlt nichts: " .. g.lot.delivered)
ripen(40)
mill:sellFillType(1, 1000, wheat(), 0)
sim.run(3000)
check(g.lot.delivered == 1000 and AK.lots.getQuality(g).checked, "nach der Ernte zaehlt es")

-- frueh geerntet: auf dem Feld waechst die Frucht, dann ist sie abgeerntet, ohne dass eine volle Stunde sie reif gesehen hat
growWorld()
quality[40] = {limeLevel = 1, weedState = 0, sprayLevel = 2}
g = AK.lots.makeGrowing(1, 40, "WHEAT", {"limed"})
sim.act(1, "accept", g, 0)
local s40 = g_fieldManager.fields[40].state
s40.plowed, s40.sown, s40.ripe, s40.fruit = false, true, false, 1
sim.hour()
s40.cut = true
check(AK.cal.monthNo() < g.lot.harvest, "noch vor der geschaetzten Erntezeit")
mill:sellFillType(1, 1000, wheat(), 0)
sim.run(3000)
q = AK.lots.getQuality(g)
check(g.lot.delivered == 1000 and q.checked and q.ok.limed, "frueh geerntet zaehlt mit Guete: " .. g.lot.delivered)

-- Feld weg: das Angebot faellt weg
growWorld()
g = AK.lots.makeGrowing(1, 40, "WHEAT", {"limed"})
T.landOwner[40] = 0
sim.hour()
check(AK.getContract(g.id) == nil, "Feld verkauft: Angebot weg")
quality = {}

---------------------------------------------------------------------------------------------------
-- Winterkunde
---------------------------------------------------------------------------------------------------
local made, added = {}, {}
AK.delivery = AK.delivery or {}
AK.delivery.makeOffer = function(spec)
    made[#made + 1] = spec
    return {kind = "delivery", state = "offer", forFarmId = spec.farmId, delivery = {fillType = spec.fillType}, notBefore = spec.notBefore}
end
AK.delivery.addOffer = function(farmId, offer) added[#added + 1] = {farmId = farmId, offer = offer}; return offer end
local wares = AK.trade.getWares
AK.trade.getWares = function() return {{name = "WHEAT", index = g_fillTypeManager:getFillTypeIndexByName("WHEAT"), liters = 250000}} end

world(6, {}, none)   -- September
AK.settings.bookBig, AK.settings.bookGesell, AK.settings.bookGrowing = false, false, false
made, added, AK.book.lotDrawn = {}, {}, {}
sim.hour()
AK.lots.updateWinter()
AK.lots.updateWinter()
check(#made == 3 and #added == 3, "je Hof einmal: " .. #made)
local spec = made[1]
check(spec ~= nil and AK.cal.periodOf(spec.notBefore) == 10 and spec.notBefore > AK.cal.monthNo(), "erst ab Dezember")
check(spec ~= nil and spec.liters == 100000 and spec.stationId == "ps1", "hoechstens eine Silofuellung")
local value = spec ~= nil and spec.liters * PRICES.WHEAT or 1
check(spec ~= nil and spec.bonus >= value * 0.1 - 100 and spec.bonus <= value * 0.15 + 100, "Zuschlag 10 bis 15 %")
check(spec ~= nil and spec.months == 1 and spec.revier == "acker", "ein Monat ab Dezember: Frist bis Januar")

world(1, {}, none)  -- Maerz: kein Winterkunde
made, AK.book.lotDrawn = {}, {}
AK.lots.updateWinter()
check(#made == 0, "ausserhalb Juli bis November nichts")

-- eine Zusage der Frucht: kein Winterkunde
world(6, {}, none)
AK.settings.bookBig, AK.settings.bookGesell, AK.settings.bookGrowing = false, false, false
made, AK.book.lotDrawn = {}, {}
for farmId = 1, 3 do
    AK.addContract({kind = "lot", state = "active", farmId = farmId, fruit = "WHEAT", customer = "", customerName = "",
        lot = {fillType = "WHEAT", price = 0.5, percent = 0, draw = 0, sowFrom = 0, sowTo = 0, harvest = 0,
            dueMonth = AK.cal.monthNo() + 5, liters = 1000, delivered = 0, topUp = 0}})
end
AK.lots.updateWinter()
check(#made == 0, "nie stapeln")

-- lehnt der Lieferkern ab, ist der Winterkunde des Jahres nicht verbraucht
world(6, {}, none)
AK.settings.bookBig, AK.settings.bookGesell, AK.settings.bookGrowing = false, false, false
AK.book.lotDrawn = {}
AK.delivery.addOffer = function() return nil end
AK.lots.updateWinter()
check(AK.book.lotDrawn["akfeld.w.1"] == nil, "abgelehnt: nicht verbraucht")

AK.delivery.makeOffer = nil
AK.book.contracts, AK.book.order, AK.book.lotDrawn = {}, {}, {}
AK.lots.updateWinter()
check(true, "ohne Lieferkern passiert nichts")
AK.trade.getWares = wares

---------------------------------------------------------------------------------------------------
-- Kundenliste und Speichern
---------------------------------------------------------------------------------------------------
check(#AK.FAMILIES == 13, "dreizehn Familien")
local reviere = {}
for _, fam in ipairs(AK.FAMILIES) do reviere[fam.revier] = (reviere[fam.revier] or 0) + 1 end
check(reviere.acker == 4 and reviere.stall == 7 and reviere.wald == 2, "alle drei Reviere")
for name in pairs(GOODS) do check(AK.getFamily(name) ~= nil, "Familie fuer " .. name) end
check(AK.getFamily("WOOL").id == "wolle" and AK.getFamily("STONE").id == "stein" and AK.getFamily("XYZ") == nil, "Familien")
check(AK.getFamilyCustomerName("korn") ~= "", "Name auch ohne Text")

world(6, {}, none)
AK.settings.bookGrowing, AK.settings.bookWinter = false, false
for _, o in ipairs(offers()) do AK.dropOffer(o) end
AK.book.lotDrawn = {}
sim.hour()
local bigId = AK.book.lotDrawn["akfeld.bigId"]
c = AK.getContract(bigId)
check(c ~= nil, "dickes Angebot vor dem Speichern")
local pay = c.steps[1].pay
sim.restart()
c = AK.getContract(bigId)
check(c ~= nil and c.finalShare == 25 and c.revier == "acker" and c.steps[1].pay == pay, "nach dem Laden gleich")
check(AK.field.isBig(c) and #gesells(1) == 1 and AK.isOnce(gesells(1)[1]), "Merker ueberstehen den Neustart")

growWorld()
quality[40] = {limeLevel = 1, weedState = 0, sprayLevel = 0}
g = AK.lots.makeGrowing(1, 40, "WHEAT", {"limed", "fertilized"})
sim.act(1, "accept", g, 0)
st40 = g_fieldManager.fields[40].state
st40.plowed, st40.sown, st40.ripe, st40.fruit = false, true, true, 1
sim.hour()
local code = g.quality
sim.restart()
g = sim.contracts("lot", "active")[1]
q = AK.lots.getQuality(g)
check(g.quality == code and q.field == 40 and #q.need == 2 and q.checked and q.ok.limed and not q.ok.fertilized, "Guete nach dem Laden")
quality = {}
sim.hour()
check(#bigs() == 1 and #gesells(1) == 1, "nichts doppelt nach dem Laden")

-- Gelegenheit und Geschichten: nie ein Fahrzeug statt Lohn
do
    world(2, {}, none)
    AK.settings.vehicleShare, AK.settings.vehicleMaxOffers, AK.settings.vehicleMinValue = 1, 100, 0
    AK.settings.vehicleReward = true
    local getPool, roll = AK.getVehiclePool, AK.pickVehicle
    AK.pickVehicle = function() return {xml = "x.xml", name = "Geraet", price = 100} end
    for _, o in ipairs(offers()) do AK.dropOffer(o) end      -- Feld 2 ist sicher frei
    local plain = AK.field.makeMulti({farmId = 1, fields = {2}, type = "harvestMission", revier = "acker"})
    check(plain ~= nil and plain.vehicle ~= nil, "Gegenprobe: gewoehnliche Feldvertraege koennen ein Fahrzeug bringen")
    local c = AK.hm.fieldContract(1, {group = "ev:harvest:1:1", revier = "acker", type = "harvestMission", customerName = "x"}, "s")
    check(c ~= nil and c.vehicle == nil, "doppelter Lohn: kein Fahrzeug")
    AK.pickVehicle, AK.getVehiclePool = roll, getPool
end

return finish()

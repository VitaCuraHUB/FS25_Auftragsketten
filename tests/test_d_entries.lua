-- Eintraege der Seite: Betraege aus dem Bauplan (4.2), Gruppen, Zustaende, Knoepfe, Schalter
local AK = Auftragsketten
local check, finish = T.suite()
local W = dofileFn("book_world.lua")
local F = dofileFn("book_fakes.lua")
dofileFn("book_demo.lua")
AK.settings = {maxActiveChainsPerFarm = 99, maxRunningSteps = 99}   -- in den Beispielen laeuft mehr, als ein Hof darf
AKBookDemo.fill()

local function amount(text) return tonumber(string.match(text, "^(%-?%d+) EUR$")) end
local function find(tab, id)
    for _, e in ipairs(AK.getBookEntries(tab, 1)) do
        if e.key == "c" .. id or e.key == id then return e end
    end
    return nil
end
---alle Zeilen einer Art; text = Anfang der ersten Spalte
local function rowsOf(e, kind, text)
    local list = {}
    for _, r in ipairs(e.rows) do
        if r.kind == kind and (text == nil or string.sub(r.c1, 1, #text) == text) then table.insert(list, r) end
    end
    return list
end
local function has(e, text)
    for _, r in ipairs(e.rows) do
        for _, column in ipairs({"c1", "c2", "c3"}) do
            if r[column] ~= nil and string.find(r[column], text, 1, true) ~= nil then return true end
        end
    end
    return false
end
local function groupsOf(tab)
    local list, group = {}, nil
    for _, e in ipairs(AK.getBookEntries(tab, 1)) do
        if e.header then group = e.title elseif group ~= nil then list[e.key] = group end
    end
    return list
end

---------------------------------------------------------------- Angebote: jeder Schritt mit Lohn, Bonus und Summe gehen auf

local count = 0
for _, e in ipairs(AK.getBookEntries("offers", 1)) do
    local c = not e.header and AK.getContract(tonumber(string.sub(e.key, 2))) or nil
    if c ~= nil and c.delivery == nil and c.state == "offer" then
        count = count + 1
        local sum, mandatory, optional = 0, 0, 0
        for _, st in ipairs(c.steps) do
            if st.optional then optional = optional + 1 else mandatory = mandatory + 1 end
        end
        -- Zeilen bis zur Gesamtsumme zusammenzaehlen, alles danach (Leihgeraete, freiwillige Arbeiten) zaehlt nicht dazu
        local steps, total = 0, nil
        for _, r in ipairs(e.rows) do
            if r.kind == "total" then total = amount(r.c3) break end
            if r.kind == "step" then steps = steps + 1 end
            if r.kind == "step" or r.kind == "amount" then sum = sum + amount(r.c3) end
        end
        check(steps == mandatory, e.title .. ": jeder Pflichtschritt mit Lohn vor der Summe")
        if c.vehicle ~= nil then
            check(total == c.vehicle.price and has(e, AK.formatMoney(sum)), e.title .. ": Fahrzeugwert als Summe, einbehaltener Lohn steht da")
        else
            check(total == sum, e.title .. ": Zeilen ergeben die Gesamtsumme")
        end
        check(e.sum == rowsOf(e, "total")[1].c3, e.title .. ": links steht dieselbe Summe")
        check(#rowsOf(e, "gear") >= mandatory, e.title .. ": Leihgeraete zu jedem Schritt")
        check((optional > 0) == has(e, AK.text("akb_head_optional")), e.title .. ": freiwillige Arbeiten getrennt")
    end
end
check(count == 8, "8 Feldangebote geprueft")

-- Tabelle 4.2 ohne Zuschlag aus dem Ruf
AK.book.rep = {}
local percentOf = {[1] = {92620, 50}, [2] = {188780, 50}, [3] = {20340, 25}, [4] = {41660, 35}, [7] = {62490, 35}}
for id, want in pairs(percentOf) do
    local e = find("offers", id)
    check(amount(rowsOf(e, "total")[1].c3) == want[1], e.title .. ": Gesamtsumme laut Plan " .. want[1])
    check(#rowsOf(e, "amount", AK.text("akb_bonus", want[2])) == 1, e.title .. ": Bonus mit " .. want[2] .. " %")
end
check(not has(find("offers", 1), "davon"), "kein Zuschlag, kein Hinweis auf den Ruf")
AK.book.rep = {[1] = {["npc:BEN"] = 0, ["npc:FORESTER"] = 17}}
check(rowsOf(find("offers", 4), "total")[1].c3 == "44160 EUR" and has(find("offers", 4), "davon 8 %"), "Vertrauter: 43 %, 44160 laut Plan")
AKBookDemo.fill()

---------------------------------------------------------------- Einzelheiten der Angebote

local groups = groupsOf("offers")
check(groups.c1 == "Heute machbar" and groups.c3 == "Heute machbar" and groups.c4 == "\195\156ber mehrere Monate" and groups.c6 == groups.c4
    and groups.c7 == "Mehrere Felder" and groups.c8 == "Lieferungen" and groups.c9 == "Zusammen mit anderen H\195\182fen" and groups.c18 == groups.c9,
    "Gruppen der Angebote")
local e = find("offers", 4)
check(e.duration == "etwa 10 Monate" and not has(e, "Stunden"), "Dauer in Monaten, ohne Stunden")
check(has(e, "Raps") and has(e, "4, 5.0 ha") and has(e, "Ende Juli") and has(e, "Gut bezahlt"), "Frucht, Feld, Frist, Bezahlung")
check(has(e, "Unkraut bek\195\164mpfen") and has(e, AK.text("akb_season_hint")), "offene Unkrautarbeit und Hinweis zum Wachsen")
check(#rowsOf(e, "gear") == 3 and rowsOf(e, "gear")[1].c3 == "1300 EUR", "Miete je Schritt")
check(rowsOf(e, "amount", AK.text("akb_lease_total"))[1].c3 == "2600 EUR", "Miete zusammen nur fuer die Pflichtschritte")
local gear = rowsOf(find("offers", 1), "gear")[1]
check(gear.images[4] == "store_tractorM_2.dds" and gear.images[1] == "store_combine.xml", "Bild passt zur Ausstattung des Geraets")
check(string.find(gear.names, "Horsch Leeb 6.300", 1, true) ~= nil, "alle Geraete mit Namen")
check(find("offers", 5).image == "store_combine.xml" and find("offers", 1).image == "npc_FARMER.dds" and find("offers", 8).image == "hud_FLOUR.dds",
    "Bild: Fahrzeug, Kunde, Ware")
check(find("offers", 9).listTitle == "Ernten, 3 Felder", "langer Name: links die kurze Fassung")
e = find("offers", 8)
check(has(e, "20000 Liter Mehl an Getreidemuehle Goldcrest Valley") and rowsOf(e, "total")[1].c3 == "1400 EUR" and has(e, "13800 EUR"),
    "Lieferung: Menge, Warenwert, Praemie")
check(e.marks.places[1].stationId == "mill1" and find("offers", 7).marks.fields[3] ~= nil, "Karte: Verkaufsstelle oder alle Felder")
e = find("offers", 9)
check(has(e, "4600 EUR") and rowsOf(e, "total")[1].c3 == "62490 EUR", "gemeinsam: Zuschlag laut Plan steht da, zaehlt aber nicht zur Summe")
check(find("offers", 1).statusColor == "warn" and find("offers", 4).statusColor == nil, "letzter Monat eines Angebots faellt auf")

-- ohne Leihgeraete, Satz auf diesem PC unbekannt
local c = AK.getContract(1)
c.steps[1].leaseGroup = 0
c.steps[2].leaseGroup = 7
e = find("offers", 1)
check(rowsOf(e, "row", "1. Ernten")[1].c2 == AK.text("akb_gear_none"), "keine Leihgeraete: steht da")
check(rowsOf(e, "step", "2. Stroh")[2].c2 == "5 Ger\195\164te", "unbekannter Satz: nur die Anzahl")
c.steps[1].leaseGroup, c.steps[2].leaseGroup = 1, 1

---------------------------------------------------------------- Laufende

groups = groupsOf("active")
check(groups.c11 == "Jetzt etwas zu tun" and groups.c12 == "Wartet auf das Feld" and groups.c17 == groups.c11 and groups.c18 == nil, "Gruppen der laufenden")
local order = {}
for _, entry in ipairs(AK.getBookEntries("active", 1)) do table.insert(order, entry.key) end
check(table.concat(order, " ", 1, 4) == "h_todo c11 c15 c13", "zuerst, was am ehesten faellig ist: " .. table.concat(order, " "))
e = find("active", 11)
check(has(e, "l\195\164uft, 42 %") and e.duration == "bis Ende August" and e.durationColor == "warn", "Fortschritt und nahe Frist")
AK.getContract(11).steps[2].mission = nil
check(has(find("active", 11), "l\195\164uft"), "Auftrag noch nicht uebertragen: ohne Prozent")
e = find("active", 12)
check(e.status == "Wartet auf das Feld: Ernten ab Mai" and e.duration == "ab Mai", "wartet: Monat statt Frist")
check(has(e, "nicht n\195\182tig") and rowsOf(e, "amount", "Schon bezahlt")[1].c3 == "15430 EUR", "uebersprungener Schritt, bezahlt")
for _, st in ipairs(AK.getContract(12).steps) do st.dueMonth = 0 end
check(has(find("active", 12), "Ende Mai"), "Frist steht noch nicht fest: der geschaetzte Monat")
e = find("active", 13)
check(e.duration == "abrechnen" and e.actions[1].id == "settle" and #e.actions == 2, "fertig: Abrechnen statt Starten")
e = find("active", 14)
check(#e.actions[1].options == 2 and e.actions[1].options[1].text == "Feld 20: Ernten, 15430 EUR", "zwei Felder startbar: Auswahl")
check(has(e, AK.text("akb_err_gear")), "warum es gerade nicht geht")
e = find("active", 17)
check(has(e, "macht: Hof Mitte") and has(e, "noch frei") and rowsOf(e, "total")[1].c3 == "20830 EUR", "gemeinsam: wer macht was, nur eigene Felder zaehlen")
check(e.actions[1].id == "take" and e.actions[1].options[1].arg == 3, "freies Feld kann uebernommen werden")
check(has(find("active", 19), "14000 Liter (67 %)"), "gemeinsame Lieferung: Anteile")
check(find("offers", 18) ~= nil and rowsOf(find("offers", 18), "total")[1].c3 == "41660 EUR", "mitmachen: Summe der freien Felder")

---------------------------------------------------------------- Rueckfragen und graue Knoepfe

local function action(tab, id, name)
    for _, a in ipairs(find(tab, id).actions) do if a.id == name then return a end end
    return nil
end
local text = action("active", 11, "cancel").options[1].confirm
check(string.find(text, "15430 EUR", 1, true) and string.find(text, "30900 EUR", 1, true) and string.find(text, "1300 EUR", 1, true)
    and string.find(text, "Maximiliane", 1, true), "Kuendigen: bezahlt, Bonus, Miete, Ruf")
check(string.find(action("active", 12, "cancel").options[1].confirm, "Miete", 1, true) == nil, "Kuendigen ohne laufende Leihgeraete: keine Miete")
check(string.find(action("active", 15, "cancel").options[1].confirm, "Claas Trion 750", 1, true) ~= nil, "Kuendigen: Fahrzeug entfaellt")
check(string.find(action("active", 16, "cancel").options[1].confirm, "1500 EUR", 1, true) ~= nil, "Kuendigen: Praemie entfaellt")
check(action("active", 17, "cancel") == nil, "gemeinsam: das eigene Feld ist fertig, nichts abzugeben")
AK.getContract(17).steps[3].farmId = 1
check(string.find(action("active", 17, "cancel").options[1].confirm, "abgeben", 1, true) ~= nil
    and string.find(action("active", 19, "cancel").options[1].confirm, "Anteil", 1, true) ~= nil, "gemeinsam: nur der eigene Teil")
AK.getContract(17).steps[3].farmId = 0
text = action("offers", 1, "acceptLease").options[1].confirm
check(string.find(text, "Horsch", 1, true) and string.find(text, "1300 EUR", 1, true) and action("offers", 1, "accept").options[1].confirm == nil,
    "Leihen: Geraete und Miete in der Frage")
AK.settings.leaseConfirm = false
check(action("offers", 1, "acceptLease").options[1].confirm == nil, "Frage vor dem Leihen abgeschaltet")
AK.settings.leaseConfirm = true
F.off = {accept = {"akb_off_rep", {"Noah", 2}}, acceptLease = {"akb_off_steps", {"@akb_month_1"}}}
check(action("offers", 1, "accept").off == "Noah kennt euch kaum. Gro\195\159e Vertr\195\164ge nach 2 weiteren Vertr\195\164gen dort."
    and #action("offers", 1, "accept").options == 0, "grauer Knopf mit Grund")
check(string.find(action("offers", 1, "acceptLease").off, "M\195\164rz", 1, true) ~= nil, "Werte im Grund werden uebersetzt")
F.off = {start2 = {"akb_off_wait"}}
e = action("active", 14, "start")
check(e.off == nil and #e.options == 1 and e.options[1].arg == 3, "ein Feld grau, das andere geht: Knopf geht")
F.off = {}
W.permission = false
check(action("offers", 1, "accept").off == AK.text("akb_off_permission") and action("active", 11, "cancel").off ~= nil, "ohne Recht ist alles grau")
W.permission = true
local spectator = AK.getBookEntries("offers", 0)
check(#spectator > 0 and #AK.getBookEntries("active", 0) == 0, "ohne Hof: Angebote ansehen, nichts laeuft")
check(spectator[2].actions[1].off == AK.text("akb_off_noFarm"), "ohne Hof: grau")

---------------------------------------------------------------- Erledigt und Kunden

local done = AK.getBookEntries("done", 1)
check(#done == 7 and done[1].sum == "55790 EUR" and has(done[1], "-1300 EUR"), "erfuellt: Lohn, Bonus, Miete abgezogen")
check(done[2].duration == "verpasst" and done[2].durationColor == "bad" and done[2].sum == "8120 EUR", "verpasst: bezahlte Arbeit bleibt")
check(has(done[3], AK.text("akb_reason_calendar")) and has(done[3], "entfallen"), "beendet: Grund steht da")
check(done[5].sum == "48500 EUR" and has(done[5], "Statt Geld gab es"), "Fahrzeug-Vertrag")
check(done[7].sum == "44760 EUR" and has(done[7], "13900 EUR") and has(done[7], "Hof Mitte: bezahlt"), "gemeinsam: eigener Anteil")
local customers = {}
for _, e in ipairs(AK.getBookEntries("customers", 1)) do
    if string.sub(e.key, 1, 1) == "k" then table.insert(customers, e) end
end
check(#customers == 6 and customers[1].title == "Noah" and customers[1].sum == "Vertrauter" and customers[1].status == AK.text("akb_rep_max"), "Kunden nach Ruf")
check(find("customers", "knpc:FORESTER").status == "noch 2 Vertr\195\164ge bis Bekannt", "noch so viele Vertraege")
check(has(find("customers", "knpc:FARMER"), "einen Monat mehr Zeit") and has(find("customers", "kstation:mill1"), "10 % Lieferpr\195\164mie"), "was der Ruf bringt")
check(find("customers", "kstation:mill1").marks.places[1].stationId == "mill1", "Verkaufsstelle auf der Karte")
AK.book.rep[1]["npc:WEG"] = 2
check(find("customers", "knpc:WEG").title == AK.text("akb_customer_unknown"), "Kunde, den es auf der Karte nicht mehr gibt")

---------------------------------------------------------------- Ernte und Ballen: die Ware gehoert dem Kunden

AKBookDemo.fill()
local HINT, DROP_OFF, MILL = AK.text("akb_harvest_customer"), AK.text("akb_row_dropoff"), "Getreidemuehle Goldcrest Valley"
check(has(find("offers", 1), HINT) and has(find("offers", 7), HINT) and not has(find("offers", 3), HINT) and not has(find("offers", 6), HINT),
    "Angebot mit Ernte: sagt, dass die Ware dem Kunden gehoert")
e = find("active", 11)
check(has(e, HINT) and #rowsOf(e, "row", DROP_OFF) == 0 and #e.marks.places == 0, "Abladestelle noch unbekannt: nur der Hinweis")
local baleStep = AK.getContract(11).steps[2]
baleStep.mission.sellingStation = W.mill
e = find("active", 11)
check(rowsOf(e, "row", DROP_OFF)[1].c2 == MILL and not has(e, HINT), "laeuft: Name der Abladestelle")
check(#e.marks.places == 1 and e.marks.places[1].x == 505 and #e.marks.fields == 1, "Karte: Feld und Abladestelle")
check(#find("active", 14).marks.places == 0, "Ernte ohne bekannte Stelle: nur das Feld")
-- beim Mitspieler sucht der Auftrag seine Stelle erst auf Nachfrage
AK.getContract(14).steps[1].mission.tryToResolveSellingStation = function(mission) mission.sellingStation = W.mill end
check(rowsOf(find("active", 14), "row", DROP_OFF)[1].c2 == MILL, "Mitspieler: Stelle wird nachgeholt")
AK.getContract(14).steps[1].mission = {completion = 0.8, tryToResolveSellingStation = function() error("fremde Mod") end}
check(find("active", 14) ~= nil, "Fehler dabei stoert die Seite nicht")
AK.getContract(17).steps[2].mission = {completion = 0.1, sellingStation = W.mill}
check(#rowsOf(find("active", 17), "row", DROP_OFF) == 0 and #find("active", 17).marks.places == 0, "gemeinsam: die Stelle des anderen Hofs steht nicht da")

local PENALTY, GOODS = AK.text("akb_confirm_cancelNoPenalty"), AK.text("akb_confirm_cancelGoods")
text = action("active", 11, "cancel").options[1].confirm
check(string.find(text, GOODS, 1, true) ~= nil and string.find(text, PENALTY, 1, true) == nil, "Kuendigen bei laufender Ballenarbeit: ehrlich")
-- nennt das Spiel einen Abzug, steht er in der Frage (im Spiel gemessen: halbe Ernte = 18.449 EUR)
baleStep.mission.getStealingCosts = function() return 18448.7 end
text = action("active", 11, "cancel").options[1].confirm
check(string.find(text, "18449 EUR", 1, true) ~= nil and string.find(text, GOODS, 1, true) == nil, "Kuendigen: Abzug mit Betrag: " .. text)
baleStep.mission.getStealingCosts = function() error("fremde Mod") end
check(string.find(action("active", 11, "cancel").options[1].confirm, GOODS, 1, true) ~= nil, "Abzug nicht lesbar: Hinweis ohne Betrag")
baleStep.mission.getStealingCosts = nil
text = action("active", 12, "cancel").options[1].confirm
check(string.find(text, GOODS, 1, true) == nil and string.find(text, PENALTY, 1, true) ~= nil, "sonst: keine Strafe")

local delivery = AK.getContract(16).delivery
check(not has(find("active", 16), AK.text("akb_delivery_harvest")), "Lieferung ohne Ernteauftrag: kein Hinweis")
delivery.harvest = true
check(has(find("active", 16), AK.text("akb_delivery_harvest")), "Lieferung und Ernteauftrag treffen sich: Hinweis")

-- Fahrzeug-Vertrag: bezahlte Pflichtarbeit heisst einbehalten, freiwillige bezahlt
c = AK.getContract(15)
c.steps[1].optional = nil
check(rowsOf(find("active", 15), "step", "1. S")[1].c2 == AK.text("akb_state_held"), "einbehalten statt bezahlt")
table.insert(c.steps, AK.fillFields({type = "stonePickMission", state = "paid", optional = true, pay = 8120, fieldId = c.steps[1].fieldId, farmId = 1}, "step"))
check(rowsOf(find("active", 15), "step", AK.text("ak_type_stonePickMission"))[1].c2 == AK.text("akb_state_paid"), "freiwillig: bezahlt")
text = action("active", 15, "cancel").options[1].confirm
check(string.find(text, "(8120 EUR)", 1, true) ~= nil, "Kuendigen: ausgezahlt wird nur der einbehaltene Lohn")
AKBookDemo.fill()

---------------------------------------------------------------- Schalter

AK.settings.bookDelivery, AK.settings.bookShared, AK.settings.bookCustomers = false, false, false
check(find("offers", 8) == nil and find("offers", 9) == nil and find("offers", 1) ~= nil, "abgeschaltet: keine Lieferungen und Gemeinschafts-Angebote")
check(find("active", 16) ~= nil and find("active", 17) ~= nil, "abgeschaltet: laufende bleiben")
check(string.find(action("active", 11, "cancel").options[1].confirm, "Ruf", 1, true) == nil, "ohne Kunden: kein Wort vom Ruf")

-- fremde und unbekannte Dinge
AK.settings.bookDelivery, AK.settings.bookShared, AK.settings.bookCustomers = true, true, true
AK.getContract(8).forFarmId = 2
check(find("offers", 8) == nil, "Lieferangebot fuer einen anderen Hof")
AK.getContract(16).delivery.fillType = "GIBTSNICHT"
check(find("active", 16).title == "GIBTSNICHT liefern", "Ware aus einer entfernten Mod: Name statt Fehler")
AK.book = AK.newBook()
for _, tab in ipairs(AKBookMenu.TABS) do check(#AK.getBookEntries(tab, 1) == 0, "leeres Buch: " .. tab) end
---------------------------------------------------------------- Das Anbaujahr: Marktbericht und Lose

AK.settings.marketReport, AK.settings.bookLots = true, true
AK.book.market, AK.book.marketNext = {WHEAT = -12, FLOUR = 2, STRAW = 9}, {WHEAT = 7}
AK.lots.getOwnArea = function() return 4 end
g_fruitTypeManager.getFruitTypeByName = function() return {name = "WHEAT", literPerSqm = 0.89, fillType = g_fillTypeManager:getFillTypeByName("WHEAT")} end
local month = AK.cal.monthNo()
local lot = AK.addContract({kind = "lot", state = "offer", fruit = "WHEAT", offerUntil = month + 2,
    lot = {fillType = "WHEAT", price = 0.85, percent = 15, draw = month, sowFrom = month + 1, sowTo = month + 2, harvest = month + 8, dueMonth = month + 15}})
local e = find("market", "market")
check(AK.getBookEntries("market", 1)[1].header and AK.getBookEntries("market", 1)[2].key == "market", "Marktbericht steht ganz oben im Markt")
check(find("offers", "market") == nil and find("offers", lot) == nil, "nichts vom Markt unter Angebote")
check(e ~= nil and #e.actions == 0 and has(e, "+9 %") and has(e, "-12 %") and has(e, "+7 %"), "Bericht: gefragt, schwach und das naechste Jahr mit Vorzeichen")
e = find("market", lot)
check(e.title == "Festpreis: Weizen" and has(e, "So geht's") and has(e, "1. Annehmen bis Ende") and has(e, "4. Verkaufen bis Ende") and has(e, "kein Risiko") == false and has(e, "Kein Risiko") and has(e, "passiert nichts"), "Festpreis erklaert sich selbst")
check(has(e, "3.0 ha") or has(e, "3,0 ha") or has(e, "3 ha"), "Festpreis: Hektar")
check(e ~= nil and e.sum == "36550 EUR" and has(e, "850 EUR") and has(e, "43000"), "Los: Festpreis je 1.000 l, Menge und Summe: " .. e.sum)
check(#e.actions >= 1 and e.actions[1].off == nil, "Los: annehmen geht")
local mine = AK.addContract({kind = "lot", state = "active", farmId = 1, forFarmId = 1, fruit = "WHEAT",
    lot = {fillType = "WHEAT", price = 0.85, percent = 15, liters = 43000, delivered = 13000, topUp = 3300, draw = month, sowFrom = month, sowTo = month + 2, harvest = month + 8, dueMonth = month + 15}})
e = find("market", mine)
check(e ~= nil and has(e, "13000") and has(e, "30000 Liter") and has(e, "3300 EUR"), "laufender Festpreis: geliefert, frei und Aufschlag")
check(find("active", mine) == nil and find("market", lot) == nil, "laufender Festpreis nur im Markt, das eigene Angebot faellt weg")
for _, customer in ipairs(AK.getBookEntries("customers", 1)) do check(customer.key ~= "" and customer.title ~= AK.text("akb_customer_unknown"), "Lose machen keinen Kunden ohne Namen") end
AK.settings.bookLots, AK.settings.marketReport = false, false
check(find("market", "market") == nil and find("market", lot) == nil, "abgeschaltet: kein Bericht, keine Angebote")
check(find("market", mine) ~= nil, "abgeschaltet: der laufende Festpreis bleibt")

---------------------------------------------------------------- Fabriken der Karte

EconomyManager = {getPriceMultiplier = function() return 1 end}
local mill = {stationId = "muehle", name = "Getreidem\195\188hle", x = 10, z = 20, products = {
    {input = "WHEAT", output = "FLOUR", parts = {{fillType = "FLOUR", ratio = 0.8}}}}}
local offered = AK.addContract({kind = "toll", state = "offer", customerName = mill.name, offerUntil = 65535, toll = mill})
check(find("offers", offered) == nil, "ohne laufenden Vertrag eingeklappt")
e = find("offers", "tollMore")
check(e ~= nil and e.title == "Fabriken der Karte (1)" and e.actions[1].text == "Alle zeigen" and has(e, "Getreidem\195\188hle")
    and has(e, "Weizen"), "Sammelzeile nennt Betrieb und Waren")
AKBookView.displayRows(e)
AK.tollShowAll = true
check(find("offers", "tollMore").actions[1].text == "Einklappen", "ausgeklappt: Knopf klappt wieder ein")
e = find("offers", offered)
check(e ~= nil and e.title == "Getreidem\195\188hle" and e.sum == "", "Betrieb unter Angebote")
check(e.duration == "30000 l frei" and #e.actions == 1 and e.actions[1].text == "Verarbeiten lassen" and #e.actions[1].options == 1
    and #e.actions[1].options[1].options == 4, "freies Kontingent, ein Produkt, vier Mengen")
check(#rowsOf(e, "step") == 1 and has(e, "direkt"), "Vergleich mit dem direkten Verkauf")
AKBookView.displayRows(e)
AK.settings.tollQuota = 3000
e = find("offers", offered)
check(e.actions[1].off ~= nil and #e.actions[1].options == 0, "ausgebucht: grauer Knopf mit Grund")
AK.settings.tollQuota = nil
local running = AK.addContract({kind = "toll", state = "active", farmId = 1, customerName = mill.name, acceptedMonth = month, acceptedBy = "Anna",
    toll = {stationId = "muehle", name = mill.name, x = 10, z = 20, products = mill.products, liters = 10000, delivered = 4000, dueMonth = month + 1}})
AK.tollShowAll = false
check(find("offers", offered) ~= nil and find("offers", "tollMore") == nil and groupsOf("offers")["c" .. offered] == "Fabriken der Karte",
    "mit laufendem Vertrag bleibt der Betrieb sichtbar, keine Sammelzeile")
check(#AK.getBookEntries("offers", 0) > 0, "Zuschauer: Seite geht")
e = find("active", running)
check(e ~= nil and has(e, "4000") and has(e, "Anna") and e.actions[1].id == "cancel" and e.marks.places[1].stationId == "muehle", "laufender Auftrag")
AKBookView.displayRows(e)
AK.book.contracts[running] = nil
table.removeElement(AK.book.order, running)
AK.book.history[1] = {AK.fillFields({id = running, kind = "toll", state = "done", farmId = 1, customerName = mill.name, closedMonth = month,
    toll = {stationId = "muehle", name = mill.name, products = mill.products, done = 10000, paid = 3974}}, "contract")}
e = find("done", running)
check(e ~= nil and e.sum == "3974 EUR" and has(e, "10000"), "erledigter Auftrag mit Lohn")
AKBookView.displayRows(e)
for _, customer in ipairs(AK.getBookEntries("customers", 1)) do
    check(string.sub(customer.key, 1, 1) ~= "k" or customer.title ~= "Getreidem\195\188hle", "Betriebe sind keine Kunden")
end

return finish()

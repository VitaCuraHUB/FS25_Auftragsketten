-- "Besonderes": hoechstens drei Eintraege, Reihenfolge, Knoepfe im Netz, alles aus = Buch wie vorher, Texte
local AK = Auftragsketten
local check, finish = T.suite()
local W = dofileFn("hm_welt.lua")
local H = AK.hm
check(AK.SPECIAL_MAX == 5, "fuenf Plaetze")
-- die Regeln der Plaetze werden mit drei geprueft, dann passt weniger Aufbau in jeden Fall; fuenf weiter unten
AK.SPECIAL_MAX = 3
AK.settings.bookEvents = false
AK.settings.bookStall = false
AK.settings.bookProject = false
W.has(1, "WHEAT", "MILK", "WOOD", "FLOUR", "EGG", "CHEESE", "HONEY", "BREAD")
H.fill()

local function entries()
    local list, header = {}, false
    for _, e in ipairs(AK.getBookEntries("offers", 1)) do
        if e.header and e.key == "h_special" then
            header = true
        elseif e.header then
            break
        elseif header then
            list[#list + 1] = e
        end
    end
    return list, header
end

AK.special.register("probe2", {entries = function() return {{key = "x", revier = "wald", title = "@ak_hm_title_herds", lines = {},
    buttons = {}}} end, action = function() return false end})
local list, header = entries()
check(header, "Ueberschrift Besonderes steht oben")
check(AK.getBookEntries("offers", 1)[1].key == "h_special", "ganz oben")
local function isOrder(e)
    return string.match(e.key, "^b:order:") ~= nil
end
local plain, big = 0, 0
for i = 1, #list - 1 do
    if isOrder(list[i]) then big = big + 1 else plain = plain + 1 end
end
check(plain == 3 and big == 1 and list[#list].key == "s:ui:fold", "drei Eintraege, die grosse Hofbestellung und eine Zeile fuer den Rest: " .. plain .. "/" .. big)
AK.specialShowAll = true
local all = entries()
check(#all > #list, "Mehr zeigen")
AK.specialShowAll = false

local bundle
for _, e in ipairs(all) do
    if string.sub(e.key, 1, 2) == "b:" then bundle = bundle or e end
end
check(bundle ~= nil, "Liefer-Angebot als Buendel")
local marks = {Acker = true, Stall = true, Wald = true, Zusammen = true}
for _, e in ipairs(all) do
    if e.key ~= "s:ui:fold" then
        check(marks[string.match(e.title, "^(%a+): ")] == true, "Marke vorne: " .. e.title)
        check(#e.actions <= 1, "eine Taste je Eintrag")
    end
end
local text = ""
for _, row in ipairs(bundle.rows) do text = text .. (row.c1 or "") .. "|" .. (row.c2 or "") .. "\n" end
for _, label in ipairs({"Was", "Wohin", "Wie viel", "Geld"}) do
    check(string.find(text, label .. "|", 1, true) ~= nil, "Zeile " .. label)
end
check(bundle.actions[1].id == "special" and bundle.duration ~= "", "annehmen und Frist")

-- Knopf am Server: falsche Kennungen nichts, richtige nimmt an
check(AK.special.run(1, "b:gibtsnicht", "accept") == false, "unbekannte Gruppe")
check(AK.special.run(1, "s:nix:x", "y") == false, "unbekannter Anbieter")
check(AK.special.run(2, bundle.key, "accept") == false, "anderer Hof")
local group = string.sub(bundle.key, 3)
local ok, key = AK.special.run(1, bundle.key, "accept", nil, "Anna")
check(ok and key == "ak_hm_ok_accepted", "angenommen: " .. tostring(key))
for _, c in ipairs(H.groupContracts(group)) do check(c.state == "active", "jede Lieferung angenommen") end

-- ueber das Netz: Mitspieler sieht die Eintraege und drueckt den Knopf
local anna = T.join("Anna", {farmId = 1, rights = true})
local ben = T.join("Ben", {farmId = 2, rights = false})
-- die Spielwelt dieser Tests kennt die Benutzer nicht selbst: Hof je Verbindung
AK.getConnectionFarmId = function(connection) return connection == anna.toClient and 1 or 2 end
W.reset()
W.has(1, "WHEAT", "WOOD")
H.fill()
local provider = {entries = function() return {{key = "p", revier = "stall", title = "@ak_hm_title_herds", lines = {"@ak_hm_invite_text"},
    buttons = {{id = "go", text = "@ak_hm_btn_dealer"}}}} end, action = function() return true, "ak_hm_ok" end}
AK.special.register("probe", provider)
AK.special.sync()
local packets = T.receive(anna)
check(#packets > 0, "Stand kommt an")
local seen
T.at(anna, function() seen = AK.special.getEntries(1) end)
local found = false
for _, e in ipairs(seen or {}) do found = found or e.key == "s:probe:p" end
check(found, "Mitspieler hat den Eintrag")
local row
T.at(anna, function() for _, e in ipairs(AK.getBookEntries("offers", 1)) do if e.key == "s:probe:p" then row = e end end end)
check(row ~= nil and row.actions[1].text ~= nil and row.title == AK.text("ak_hm_title", "Stall", AK.text("ak_hm_title_herds")), "beim Mitspieler lesbar")
T.sendRaw(anna, ABSpecialActionEvent.new("s:probe:p", "go"))
T.seconds(1)
local answers = T.receive(anna)
check(table.concat(answers, " "):find("ABResultEvent", 1, true) ~= nil, "Antwort kommt")
local before = #AK.book.order
local offer
for _, c in ipairs(W.list(1)) do offer = offer or (c.delivery ~= nil and c) or nil end
T.sendRaw(ben, ABSpecialActionEvent.new("b:" .. offer.group, "accept"))
check(offer.state == "offer" and #AK.book.order == before, "ohne Recht und fremd: nichts")
T.receive(ben)
T.sendRaw(anna, ABSpecialActionEvent.new("b:" .. offer.group, "accept"))
check(offer.state == "active", "mit Recht angenommen")
T.receive(anna)
AK.special.providers.probe = nil
table.removeElement(AK.special.order, "probe")

AK.special.providers.probe2 = nil
table.removeElement(AK.special.order, "probe2")

-- alle Bausteine aus: Buch ohne "Besonderes"
W.reset()
W.has(1, "WHEAT", "MILK", "WOOD")
for _, name in ipairs({"bookStory", "bookEvents", "bookStall", "bookProject"}) do AK.settings[name] = false end
H.fill()
T.hour()
check(#AK.book.order == 0 and #AK.getBookEntries("offers", 1) == 0, "aus: wie vorher")

-- "Nach Miete bleiben etwa" nur bei Angeboten mit Miete
AK.settings.bookStory = true
W.reset()
AK.addContract({kind = "prep", state = "offer", forFarmId = 1, farmId = 0, shared = false, customer = "", customerName = "Otto",
    fruit = "", areaHa = 1, tier = "small", payFactor = 1, bonus = 0, bonusPercent = 0, bonusPaid = false, parties = {},
    offerUntil = AK.cal.monthNo() + 1, createdMonth = 0, acceptedMonth = 0, closedMonth = 0, closeReason = "", acceptedBy = "",
    steps = {{type = "plowMission", fieldId = 1, pay = 5000, leaseCost = 1200, state = "pending", group = 1, optional = false,
        readyMonth = 0, dueMonth = 0, leaseGroup = 0, leaseCount = 0, note = ""}}})
local rent
for _, e in ipairs(AK.getBookEntries("offers", 1)) do
    for _, r in ipairs(e.rows or {}) do
        if r.c1 ~= nil and string.find(r.c1, "Nach Miete", 1, true) then rent = r.c1 end
    end
end
check(rent ~= nil, "Zeile nach Miete")

-- Texte: jedes Kapitel, jede Gelegenheit, Laengen
local function exists(k) return g_i18n:hasText(k) end
for _, s in ipairs(H.STORIES) do
    check(exists("ak_hm_who_" .. s.id), "Name " .. s.id)
    for n = 1, #s.chapters do
        local k = "ak_hm_text_" .. s.id .. "_" .. n
        check(exists(k) and utf8Len ~= "" and #AK.text(k) <= 130, "Text " .. k)
    end
end
for _, id in ipairs({"lkw", "harvest", "baker", "inn", "testdrive", "wool", "wedding", "beekeeper", "fish", "storm", "garden", "site",
    "cold", "big"}) do
    check(exists("ak_hm_ev_text_" .. id) and exists("ak_hm_ev_title_" .. id), "Gelegenheit " .. id)
end
for i = 1, 4 do check(exists("ak_hm_text_order_" .. i) and exists("ak_hm_who_order_" .. i) and exists("ak_hm_proj_" .. i), "Anlass " .. i) end
for i = 1, 16 do check(exists("ak_hm_herd_name_" .. i), "Herdenname " .. i) end
for _, k in ipairs({"ok", "ok_accepted", "ok_dealer", "ok_gift", "ok_named", "ok_invited", "ok_registered"}) do
    check(AKBookView.fits(AK.text("ak_hm_" .. k), "status"), "Antwort passt in die Statuszeile: " .. k)
end

-- Die drei Plaetze: Fund oben, dann je einer aus Acker, Stall und Zusammen/Wald, Einmaliges zuerst
local realSpecial = AK.special.getEntries
local provided = {}
AK.special.getEntries = function() return provided end
local function provider(name, key, revier)
    return {provider = name, key = key, revier = revier, title = "@ak_hm_title_herds", image = "", lines = {}, buttons = {}, herds = {}}
end
local function fresh()
    W.reset()
    for _, name in ipairs({"bookStory", "bookEvents", "bookStall", "bookProject"}) do AK.settings[name] = false end
    provided = {}
end
local function bundle2(kind, id, revier)
    local group = H.makeGroup(kind, id, 1, 1)
    check(H.offer(1, group, {{name = "WHEAT", liters = 1000, station = "ps1", bonus = 2000},
        {name = "MILK", liters = 1000, station = "ps1", bonus = 3000}}, {revier = revier, chapter = 1, customerName = "Otto"}),
        "Angebot " .. group)
    return "b:" .. group
end
local function field(revier, once)
    local id = AK.addContract({kind = "prep", state = "offer", forFarmId = 1, farmId = 0, shared = false, customer = "",
        customerName = "Otto", fruit = "", areaHa = 1, tier = "small", payFactor = 1, bonus = 0, bonusPercent = 0, bonusPaid = false,
        parties = {}, revier = revier, once = once, offerUntil = AK.cal.monthNo() + 1, createdMonth = 0, acceptedMonth = 0,
        closedMonth = 0, closeReason = "", acceptedBy = "", steps = {{type = "plowMission", fieldId = 1, pay = 5000, leaseCost = 0,
        state = "pending", group = 1, optional = false, readyMonth = 0, dueMonth = 0, leaseGroup = 0, leaseCount = 0, note = ""}}})
    return "c" .. id
end
local function keys()
    local list = {}
    for _, e in ipairs(entries()) do list[#list + 1] = e.key end
    return list
end
local function expect(want, what)
    local got = table.concat(keys(), " ")
    check(got == table.concat(want, " "), what .. ": " .. got)
end

fresh()
local lkw = bundle2("ev", "lkw", "acker")
local acker2 = bundle2("story", "baker", "acker")
local gesell = field("acker", true)
local wool = bundle2("ev", "wool", "stall")
local first = bundle2("first", "hof", "stall")
local big = bundle2("order", "A1", "stall")
local shop = bundle2("shop", "wunsch", "zusammen")
local wood = bundle2("wood", "fuhre", "wald")
provided = {provider("stall", "s:stall:herds", "stall")}
local top = {gesell, first, wood, big}
expect({gesell, first, wood, big, "s:ui:fold"}, "je Revier eines, Einmaliges zuerst")
AK.specialShowAll = true
local open = keys()
for i, key in ipairs(top) do check(open[i] == key, "aufgeklappt bleibt oben gleich: " .. i .. " " .. tostring(open[i])) end
check(#open == 10, "alle zu sehen: " .. #open)
local fold = entries()
fold = fold[#fold]
check(fold.title == "Weniger zeigen" and fold.listTitle == "Weniger zeigen" and fold.actions[1].text == "Weniger zeigen",
    "aufgeklappt heisst die Zeile Weniger zeigen: " .. fold.title)
AK.specialShowAll = false
fold = entries()
check(fold[#fold].title == AK.text("ak_hm_more", 5), "zu: Noch n weitere: " .. fold[#fold].title)

provided = {provider("stall", "s:stall:herds", "stall"), provider("fund", "s:fund:fund", "acker")}
expect({"s:fund:fund", gesell, first, big, "s:ui:fold"}, "Fund immer ganz oben")

fresh()
local a1, a2, z = bundle2("ev", "lkw", "acker"), bundle2("story", "baker", "acker"), bundle2("shop", "wunsch", "zusammen")
provided = {provider("stall", "s:stall:herds", "stall")}
expect({a1, "s:stall:herds", z, "s:ui:fold"}, "Eure Herden zaehlt als Stall")
local s1 = bundle2("pack", "korb", "stall")
expect({a1, s1, z, "s:ui:fold"}, "Auftraege vor Eure Herden")

fresh()
a1, a2 = bundle2("ev", "lkw", "acker"), bundle2("story", "baker", "acker")
local a3 = bundle2("story", "inn", "acker")
local w = bundle2("ev", "storm", "wald")
expect({a1, w, a2, "s:ui:fold"}, "fehlt ein Revier, rueckt der naechste nach")

-- Geld in der Liste: Lieferungen als Zusatz mit Plus, Einzelheiten wie bisher
fresh()
local key = bundle2("ev", "lkw", "acker")
local offered = entries()[1]
check(offered.sum == "+ " .. AK.formatMoney(5000), "Buendel: Zusatz mit Plus: " .. offered.sum)
local total, needs
for _, row in ipairs(offered.rows) do
    if row.kind == "total" then total = row.c3 end
    needs = needs or (row.c1 == "Das Geld gibt es je Lieferung. Komplett ist die Bestellung mit beidem." and row.c1) or nil
end
check(total == AK.formatMoney(6000), "Einzelheiten: zusammen wie bisher: " .. tostring(total))
check(needs ~= nil, "Geld je Lieferung")
check(string.find(AK.text("ak_hm_needAll"), "je Lieferung", 1, true) ~= nil, "Geld je Lieferung, mehrere Waren")

local single = AK.delivery.makeOffer({fillType = "WHEAT", liters = 1000, stationId = "ps1", bonusFix = 400, months = 2,
    customerName = "Otto"})
AK.delivery.addOffer(1, single)
AK.smallShowAll = true      -- unter 1.000 EUR extra steht es sonst eingeklappt
local function row(tab, id)
    for _, e in ipairs(AK.getBookEntries(tab, 1)) do
        if e.key == id then return e end
    end
end
local e = row("offers", "c" .. single.id)
check(e ~= nil and e.sum == "+ " .. AK.formatMoney(400), "gewoehnliche Lieferung: " .. tostring(e and e.sum))
local hint, value
for _, r in ipairs(e.rows) do
    hint = hint or r.c1 == AK.text("akb_delivery_hint")
    value = value or r.c1 == AK.text("akb_delivery_value") and r.c3 == AK.formatMoney(500)
end
check(hint and value, "Einzelheiten: normaler Preis kommt dazu")
single.state, single.farmId = "active", 1
e = row("active", "c" .. single.id)
check(e ~= nil and e.sum == "+ " .. AK.formatMoney(400), "laufende Lieferung: " .. tostring(e and e.sum))
single.state, single.bonus, single.closedMonth = "done", 400, AK.cal.monthNo()
AK.book.history[1] = {single}
e = row("done", "c" .. single.id)
check(e ~= nil and e.sum == "+ " .. AK.formatMoney(400), "erledigte Lieferung: " .. tostring(e and e.sum))
local plow = field("", nil)
e = row("offers", plow)
check(e ~= nil and e.sum == AK.formatMoney(5000), "Feldauftrag zeigt den Lohn: " .. tostring(e and e.sum))
AK.special.getEntries = realSpecial

-- Fuenf Plaetze: Fund, drei Maschinen zur Wahl und die "Doch nicht"-Zeile zusammen, auch wenn Kunden warten
AK.SPECIAL_MAX = 5
AK.special.getEntries = function() return provided end
fresh()
bundle2("ev", "lkw", "acker"); bundle2("story", "baker", "acker"); bundle2("ev", "wool", "stall"); bundle2("shop", "wunsch", "zusammen")
local function wahl(i, revier)
    local p = provider("jahr", "s:jahr:wahl:reihe:" .. i, revier)
    p.rang = 2
    return p
end
provided = {provider("fund", "s:fund:fund", "acker"), wahl(1, "acker"), wahl(2, "stall"), wahl(3, "zusammen")}
local got = " " .. table.concat(keys(), " ") .. " "
for _, k in ipairs({"s:fund:fund", "s:jahr:wahl:reihe:1", "s:jahr:wahl:reihe:2", "s:jahr:wahl:reihe:3"}) do
    check(string.find(got, " " .. k .. " ", 1, true) ~= nil, "sofort zu sehen: " .. k .. " in" .. got)
end
check(#keys() == 6, "fuenf und die Zeile fuer den Rest:" .. got)
AK.special.getEntries = realSpecial

return finish()

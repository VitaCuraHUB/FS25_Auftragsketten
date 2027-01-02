-- Kundengeschichten, Erste Hofbestellung, Erste Fuhre, Grosse Hofbestellung, Kundenpaket, Hofladen-Wunsch
local AK = Auftragsketten
local check, finish = T.suite()
local W = dofileFn("hm_welt.lua")
local H = AK.hm
for _, name in ipairs({"bookEvents", "bookProject"}) do AK.settings[name] = false end

-- ohne Ware gibt es nichts
local function onlyThese(...)
    local keep = {}
    for _, id in ipairs({...}) do keep[id] = true end
    for _, s in ipairs(H.STORIES) do
        if not keep[s.id] then H.storyStore.set(1, s.id .. ".ch", 99) end
    end
end

H.fill()
local ware = 0
for _, id in ipairs(AK.book.order) do ware = ware + (AK.getContract(id).delivery ~= nil and 1 or 0) end
check(ware == 0, "nichts auf dem Hof: keine Lieferung")
check(W.fields[1] ~= nil, "Opa braucht keine Ware, nur ein Feld")

-- eine Geschichte je Revier, nur mit Ware, hoechstens drei Angebote
W.reset()
W.has(1, "WHEAT", "MILK", "WOOD")
H.fill()
local function groups(farmId)
    local seen, list = {}, {}
    for _, id in ipairs(AK.book.order) do
        local c = AK.getContract(id)
        if c.forFarmId == farmId and not seen[c.group] then
            seen[c.group] = true
            list[#list + 1] = H.parseGroup(c.group)
        end
    end
    return list
end
check(#groups(1) >= 1 and #groups(1) <= H.MAX_OFFERS, "hoechstens drei Angebote: " .. #groups(1))
local reviers = {}
for _, g in ipairs(groups(1)) do
    if g.kind == "story" then
        local revier = H.STORY_BY_ID[g.id].revier
        check(not reviers[revier], "eine Geschichte je Revier")
        reviers[revier] = true
        check(g.chapter == 1, "Kapitel 1 zuerst")
    end
end
for _, c in ipairs(W.list(1)) do
    if c.delivery ~= nil then
        check(c.delivery.fillType == "WHEAT" or c.delivery.fillType == "MILK" or c.delivery.fillType == "WOOD",
            "nur vorhandene Ware: " .. c.delivery.fillType)
    end
end
check(#W.list(2) == 0 or W.list(2)[1].lot == nil and W.list(2)[1].delivery == nil, "Hof ohne Ware: keine Lieferung")

-- Kapitel: annehmen, erfuellen, Abstand, Gruppenbonus genau einmal
W.reset()
W.has(1, "WHEAT", "FLOUR", "BREAD")
AK.settings.bookStall = false
onlyThese("baker")
H.orderStore.set(1, "first.done", true)
local function onlyStory(id)
    for _, c in ipairs(W.list(1)) do
        local g = H.parseGroup(c.group)
        if g.kind ~= "story" or g.id ~= id then AK.dropOffer(c) end
    end
    return W.list(1, "story")
end
local function monthNow() return AK.cal.monthNo() end
H.fill()
local offers = onlyStory("baker")
check(#offers == 1, "die Baeckerin fragt: " .. #offers)
local c = offers[1]
check(c.delivery.fillType == "WHEAT" and c.delivery.premium == 2000 and c.chapter == 1, "Kapitel 1: Korn, 2.000")
check(c.delivery.dueMonth >= monthNow() + 2, "Frist mindestens zwei Monate")
local ok, key = H.accept(1, c.group, "Anna")
check(ok and key == "ak_hm_ok_accepted" and c.state == "active", "angenommen")
check(#T.takeNews(1, "akb_farm_accepted") == 0, "keine Einzelmeldung je Lieferung")
H.fill()
check(#W.list(1, "story", "offer") == 0 or W.list(1, "story", "offer")[1].revier ~= "acker", "laufende Geschichte: kein zweites Kapitel")
W.finish({c})
check(#T.takeNews(1, "ak_hm_farm_done") == 1, "eine Abschlussmeldung mit Summe")
check(H.storyStore.get(1, "baker.ch") == 2, "Kapitel 2 ist dran")
local function chapters()
    for _, o in ipairs(W.list(1, "story", "offer")) do
        if H.parseGroup(o.group).id == "baker" then return o end
    end
end
H.fill()
check(chapters() == nil, "im selben Monat noch nicht")
T.month()
check(chapters() == nil, "nach einem Monat noch nicht")
T.month()
for _, o in ipairs(W.list(1, nil, "offer")) do
    local g = H.parseGroup(o.group)
    if g.kind ~= "story" or g.id ~= "baker" then AK.dropOffer(o) end
end
H.fill()
check(chapters() ~= nil and chapters().delivery.premium == 4000, "nach zwei Monaten Kapitel 2 mit 4.000")

-- Liegenlassen kostet nichts, das Kapitel kommt wieder
local again = chapters()
AK.dropOffer(again)
H.fill()
check(chapters() ~= nil and H.storyStore.get(1, "baker.ch") == 2 and T.sumPaid(1) >= 0, "verfallen: dasselbe Kapitel noch einmal")
local two = chapters()
H.accept(1, two.group, "Anna")
W.finish({two}, "ended")
check(H.storyStore.get(1, "baker.ch") == 2 and #T.takeNews(1, "ak_hm_farm_done") == 0, "verpasst: keine Meldung, kein Fortschritt")

-- Kapitel 4: "von allem etwas" braucht zwei Teile, Bonus verteilt sich, Fund genau einmal
W.reset()
W.has(1, "WHEAT", "FLOUR")
onlyThese("baker")
H.orderStore.set(1, "first.done", true)
H.storyStore.set(1, "baker.ch", 4)
H.storyStore.set(1, "baker.sum", 12000)
H.fill()
offers = onlyStory("baker")
check(#offers == 2, "zwei Waren: " .. #offers)
check(offers[1].delivery.premium + offers[2].delivery.premium == 12000 and offers[1].group == offers[2].group, "Bonus verteilt")
H.accept(1, offers[1].group, "Anna")
W.finish({offers[1]})
check(#W.funds == 0 and #T.takeNews(1, "ak_hm_farm_done") == 0, "erst eine Haelfte")
W.finish({offers[2]})
local news = T.takeNews(1, "ak_hm_farm_done")
check(#news == 1 and #W.funds == 1 and W.funds[1].sum > 24000, "Geschichte fertig: eine Meldung mit der Gesamtsumme, ein Fund")
check(H.storyStore.get(1, "baker.ch") == 5, "fertig erzaehlt")
T.month() T.month()
H.fill()
check(chapters() == nil, "jede Geschichte nur einmal")

-- Erste Hofbestellung und Erste Fuhre: nur einmal
W.reset()
W.has(1, "MILK", "EGG", "CHEESE", "WOOD")
H.fill()
local first = W.list(1, "first")
check(#first >= 2 and #first <= 3, "zwei bis drei Lieferungen: " .. #first)
local sum = 0
for _, o in ipairs(first) do sum = sum + o.delivery.premium end
check(sum == 14000, "zusammen 14.000: " .. sum)
H.accept(1, first[1].group, "Anna")
W.finish(first)
check(#W.funds == 1, "Hofbestellung: Fund")
T.month()
H.fill()
check(#W.list(1, "first") == 0, "nur einmal je Hof")
W.reset()
W.has(1, "WOOD")
for number, bonus in ipairs({4000, 4000, 6000}) do
    H.fill()
    local wood = W.list(1, "wood")
    check(#wood == 1 and wood[1].delivery.premium == bonus and wood[1].chapter == number, "Fuhre " .. number)
    for _, o in ipairs(W.list(1)) do
        if o ~= wood[1] then AK.dropOffer(o) end
    end
    H.accept(1, wood[1].group, "Anna")
    W.finish(wood)
end
H.fill()
check(#W.list(1, "wood") == 0, "drei Fuhren, dann Schluss")

-- Grosse Hofbestellung monatlich, zur Wahl: angenommen faellt die andere weg
W.reset()
W.has(1, "FLOUR", "BREAD", "CHEESE", "EGG", "HONEY", "BUTTER")
H.orderStore.set(1, "first.done", true)
local rival = false
for _ = 1, 24 do
    for _, o in ipairs(W.list(1)) do AK.dropOffer(o) end
    H.storyStore.data = {}
    for _, s in ipairs(H.STORIES) do H.storyStore.set(1, s.id .. ".ch", 99) end
    H.fill()
    local big = W.list(1, "order")
    local set = {}
    for _, o in ipairs(big) do set[o.group] = true end
    local n = 0
    for _ in pairs(set) do n = n + 1 end
    check(n >= 1 and n <= 2, "eine oder zwei Bestellungen: " .. n)
    for group in pairs(set) do
        local total, count, goods = 0, 0, 0
        for _, o in ipairs(H.groupContracts(group)) do total, count, goods = total + o.delivery.premium, count + 1, goods + o.delivery.liters * o.delivery.price end
        check(total <= math.max(3000, goods * 0.6 + 3000) + 400, "ein paar Liter bringen keinen grossen Zuschlag: " .. total .. " bei Warenwert " .. math.floor(goods))
        check(total >= 3000 and total <= 24000 and count >= 2 and count <= 4, "Bonus und Anzahl: " .. total .. "/" .. count)
    end
    if n == 2 then
        rival = true
        H.accept(1, big[1].group, "Anna")
        check(#W.list(1, "order", "offer") == 0, "die andere faellt weg")
        break
    end
    T.month()
end
check(rival, "manchmal stehen zwei zur Wahl")

-- Kundenpaket und Hofladen-Wunsch
W.reset()
AK.settings.bookStall = true
W.has(1, "MILK", "EGG", "HONEY")
for _, s in ipairs(H.STORIES) do H.storyStore.set(1, s.id .. ".ch", 99) end
H.orderStore.set(1, "first.done", true)
H.orderStore.set(1, "order.month", AK.cal.monthNo())
H.fill()
local wish = W.list(1, "shop")
check(#wish == 1 and wish[1].ownShop == true and wish[1].delivery.stationId == "shop1", "Wunsch an den eigenen Laden")
check(wish[1].delivery.premium >= 1000 and wish[1].delivery.premium <= 3000, "1.000 bis 3.000")
local pack = W.list(1, "pack")
local total = 0
for _, o in ipairs(pack) do total = total + o.delivery.premium end
check(#pack >= 2 and #pack <= 3 and total >= 3000 and total <= 8000, "Paket: " .. #pack .. " Teile, " .. total)

-- Opa: Feldschritt, ganz am Ende sein Geraet
W.reset()
H.fill()
local field = W.list(1, "story")
check(#field == 1 and H.parseGroup(field[1].group).id == "grandpa" and field[1].tier == "small" and field[1].vehicle == nil, "Feldschritt ohne Ruf-Huerde")
W.reset()
H.storyStore.set(1, "grandpa.ch", 5)
local lowShare, highShare = AK.settings.vehicleMinPriceShare, AK.settings.vehicleMaxPriceShare
AK.settings.vehicleMinPriceShare, AK.settings.vehicleMaxPriceShare = 0.1, 100    -- die sechs Geraete dieser Welt passen immer
H.fill()
check(W.list(1, "story")[1].vehicle ~= nil, "letzter Schritt: sein altes Geraet")
W.reset()
H.storyStore.set(1, "grandpa.ch", 5)
AK.settings.vehicleMinPriceShare, AK.settings.vehicleMaxPriceShare = 100, 100    -- nichts in dieser Spanne
H.fill()
check(W.list(1, "story")[1].vehicle == nil, "passt nichts: es bleibt beim Geld")
AK.settings.vehicleMinPriceShare, AK.settings.vehicleMaxPriceShare = lowShare, highShare

-- Braugerste als Anbauzusage, sonst Lieferung
W.reset()
AK.settings.bookStall = false
for _, s in ipairs(H.STORIES) do
    if s.id ~= "brewer" then H.storyStore.set(1, s.id .. ".ch", 99) end
end
W.make[1] = {HM_MALT = true}
W.has(1, "BARLEY")
T.addOwnField(31, 1, 2, {})
H.fill()
local brew = W.list(1, "story")
check(#brew == 1 and brew[1].lot ~= nil and W.growing[1].quality[1] == "limed", "Anbauzusage fuer Braugerste")
H.accept(1, brew[1].group, "Anna")
W.finish(brew)
check(H.storyStore.get(1, "brewer.ch") == 2 and T.sumPaid(1) == 2000, "Kapitel fertig, der Bonus kommt dazu: " .. T.sumPaid(1))
W.reset()
for _, s in ipairs(H.STORIES) do
    if s.id ~= "brewer" then H.storyStore.set(1, s.id .. ".ch", 99) end
end
H.fill()
check(#W.list(1, "story") == 0, "ohne Brauerei kein Braumeister")

-- eine neue Meldung je Monat
W.reset()
W.has(1, "WHEAT", "MILK", "WOOD")
H.fill()
H.fill()
check(#T.takeNews(1, "ak_hm_farm_news") == 1, "eine Meldung je Monat")

-- abschalten: offene Angebote verschwinden, laufende bleiben
local running = W.list(1)[1]
H.accept(1, running.group, "Anna")
AK.settings.bookStory = false
H.fill()
check(#W.list(1, nil, "offer") == 0 and #W.list(1, nil, "active") == 1, "aus: nur laufende bleiben")
AK.settings.bookStory = true

-- Spielstand: Stand geht durch Speichern und Laden
H.storyStore.set(2, "baker.ch", 3)
H.storyStore.set(2, "done", true)
local xml = createXMLFile("s", "s.xml", "r")
H.storyStore.save(xml, "r.story")
H.storyStore.data = {}
H.storyStore.load(xml, "r.story")
check(H.storyStore.get(2, "baker.ch") == 3 and H.storyStore.get(2, "done") == true, "Stand geladen")
H.storyStore.load(xml, "r.nichtda")
check(next(H.storyStore.data) == nil, "alter Spielstand ohne Knoten: leer, ohne Fehler")

return finish()

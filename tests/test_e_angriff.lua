-- Angriffe auf "Besonderes": Leeren vor dem Laden, halb gelieferte Gruppen, Absagen beim Annehmen, unvollstaendige Gruppen,
-- Anzeige des Kapitelbonus, Probefahrt ohne Geraet, Text zur vierten Etappe
local AK = Auftragsketten
local check, finish = T.suite()
local W = dofileFn("hm_welt.lua")
local H = AK.hm
for _, name in ipairs({"bookEvents", "bookStall", "bookProject"}) do AK.settings[name] = false end

-- der Speicher wird vor dem Laden ohne Hof geleert (ABSave ruft clear())
for _, s in ipairs(H.stores) do
    s.set(1, "x", 1)
    local ok = pcall(s.clear)
    check(ok and next(s.data) == nil, "alles leeren: " .. s.name)
end

local function only(id)
    for _, s in ipairs(H.STORIES) do
        if s.id ~= id then H.storyStore.set(1, s.id .. ".ch", 99) end
    end
    H.orderStore.set(1, "first.done", true)
    H.orderStore.set(1, "order.month", AK.cal.monthNo() + 100)
    H.orderStore.set(1, "shop.month", AK.cal.monthNo() + 100)
end
local function premiums(list)
    local sum = 0
    for _, c in ipairs(list) do sum = sum + c.delivery.premium end
    return sum
end
---wie ABDelivery bei abgelaufener Frist: die Praemie gibt es fuer den gelieferten Teil
local function lapse(c, share)
    c.delivery.delivered = math.floor(c.delivery.liters * share)
    c.delivery.premium = AK.round100(c.delivery.premium * share)
    AK.closeContract(c, "ended", "akb_hm_reason_lapsed")
end

-- halb erfuellt und verfallen: der Kapitelbonus kommt nicht zweimal
W.reset()
W.has(1, "WHEAT", "FLOUR")
only("baker")
H.storyStore.set(1, "baker.ch", 4)
H.fill()
local list = W.list(1, "story")
check(#list == 2 and premiums(list) == 12000, "Ausgangslage: zwei Waren, 12.000")
H.accept(1, list[1].group, "Anna")
W.finish({list[1]})
lapse(list[2], 0.5)
local paid = T.sumPaid(1)
check(paid > 0 and paid < 12000, "ein Teil ist bezahlt: " .. paid)
H.fill()
local again = W.list(1, "story", "offer")
check(#again == 2 and premiums(again) == 12000 - paid, "nur noch der Rest: " .. premiums(again) .. " bei " .. paid)
H.accept(1, again[1].group, "Anna")
W.finish(again)
check(T.sumPaid(1) == 12000, "zusammen genau der Kapitelbonus: " .. T.sumPaid(1))

-- dasselbe bei Erster Hofbestellung und Erster Fuhre
W.reset()
W.has(1, "MILK", "EGG", "CHEESE")
only("")
H.orderStore.set(1, "first.done", nil)
H.fill()
list = W.list(1, "first")
H.accept(1, list[1].group, "Anna")
W.finish({list[1]})
for i = 2, #list do lapse(list[i], 0) end
paid = T.sumPaid(1)
H.fill()
again = W.list(1, "first", "offer")
check(#again >= 2 and premiums(again) == 14000 - paid, "Hofbestellung: nur der Rest, " .. premiums(again))

W.reset()
W.has(1, "WOOD")
only("")
H.fill()
list = W.list(1, "wood")
H.accept(1, list[1].group, "Anna")
lapse(list[1], 0.75)
paid = T.sumPaid(1)
check(paid == 3000, "Fuhre zu drei Vierteln: " .. paid)
H.fill()
again = W.list(1, "wood", "offer")
check(#again == 1 and premiums(again) == 1000, "Fuhre: nur der Rest, " .. premiums(again))
H.accept(1, again[1].group, "Anna")
W.finish(again)
H.fill()
check(premiums(W.list(1, "wood", "offer")) == 4000, "die zweite Fuhre zahlt wieder voll")

-- dasselbe beim Dorffest
W.reset()
W.has(1, "BOARDS")
only("")
H.orderStore.set(1, "wood.ch", 99)
AK.settings.bookProject = true
local function half()
    for _, e in ipairs(AK.special.collect(1, {project = true})) do
        if e.raw == "stage" then
            for _, id in ipairs(AK.special.buttonIds(e)) do
                if id == "half:a:BOARDS" then return AK.special.run(1, "s:project:stage", id) end
            end
        end
    end
    return false
end
check(half(), "Haelfte angenommen")
lapse(W.list(1, "proj")[1], 0.5)
check(half(), "noch einmal angenommen")
check(premiums(W.list(1, "proj", "active")) == 2000, "Dorffest: nur der Rest")

-- Absage beim Annehmen (z. B. Zusage schon vergeben): nichts wird angenommen und nichts verschwindet
W.reset()
W.has(1, "WHEAT", "FLOUR")
only("baker")
AK.settings.bookProject = false
H.storyStore.set(1, "baker.ch", 4)
H.fill()
list = W.list(1, "story")
local before = AK.getActions
AK.getActions = function(c, farmId)
    if c == list[2] then return {{id = "accept", arg = 0, off = "akb_off_lotHave"}} end
    return before(c, farmId)
end
local ok, key = H.accept(1, list[1].group, "Anna")
check(ok == false and key == "akb_off_lotHave", "Absage mit Grund: " .. tostring(key))
check(list[1].state == "offer" and list[2].state == "offer", "nichts halb angenommen")
AK.getActions = before

-- die Spielfunktion selbst sagt Nein: das Angebot bleibt stehen
W.reset()
only("brewer")
W.make[1] = {HM_MALT = true}
W.has(1, "BARLEY")
T.addOwnField(31, 1, 2, {})
H.fill()
local lot = W.list(1, "story")[1]
local accept = AK.bookActions.accept
AK.bookActions.accept = function() return false, "akb_off_lotLimit" end
ok, key = H.accept(1, lot.group, "Anna")
check(ok == false and key == "akb_off_lotLimit" and AK.getContract(lot.id) == lot, "abgelehnt und noch da")
AK.bookActions.accept = accept

-- Anbauzusage als Kapitel: der Bonus steht schon im Angebot
local seen = ""
for _, e in ipairs(AK.getBookEntries("offers", 1)) do
    if e.key == "b:" .. lot.group then
        for _, r in ipairs(e.rows) do seen = seen .. (r.c2 or "") .. (r.c3 or "") .. "|" end
    end
end
check(AK.cfg("bookLots") == false, "die Lose sind in den Tests aus")
check(string.find(seen, AK.formatMoney(2000), 1, true) ~= nil, "Zusage sichtbar, mit 2.000: " .. seen)

-- eine Lieferung der Gruppe faellt weg: die Gruppe verschwindet ganz und kommt vollstaendig wieder
W.reset()
W.has(1, "WHEAT", "FLOUR")
only("baker")
H.storyStore.set(1, "baker.ch", 4)
H.fill()
list = W.list(1, "story")
local group = list[1].group
AK.dropOffer(list[2])
ok = H.accept(1, group, "Anna")
check(ok == false and #W.list(1, "story", "active") == 0, "halbe Gruppe wird nicht angenommen")
H.fill()
check(#W.list(1, "story", "offer") == 2 and premiums(W.list(1, "story")) == 12000, "wieder vollstaendig")
AK.dropOffer(W.list(1, "story")[1])
H.fill()
check(#W.list(1, "story", "offer") == 2 and premiums(W.list(1, "story")) == 12000, "auch ohne Klick: beim naechsten Lauf ersetzt")

-- Probefahrt ohne Leihgeraet waere leer: dann lieber nicht
W.reset()
AK.settings.bookStory = false
AK.settings.bookEvents = true
local events
for _, s in ipairs(H.stores) do if s.name == "events" then events = s end end
local make = AK.field.makeMulti
local gear = 0
AK.field.makeMulti = function(spec)
    local c = make(spec)
    c.steps[1].leaseCount = gear
    return c
end
local function drive()
    W.reset()
    events.set(1, "since", AK.cal.monthNo() - 2)
    events.set(1, "count", 1)
    events.set(1, "big", AK.cal.monthNo())
    events.set(1, "revier", 3)     -- jetzt Acker
    for _, id in ipairs({"lkw", "harvest", "baker", "inn", "dealer"}) do events.set(1, "used:" .. id, AK.cal.monthNo()) end
    T.hour()
    return W.list(1, "ev")
end
check(#drive() == 0, "ohne Geraet keine Probefahrt")
gear = 1
list = drive()
check(#list == 1 and list[1].occasion == "testdrive" and list[1].steps[1].leaseCost == 0, "mit Geraet ohne Miete")
AK.field.makeMulti = make
AK.settings.bookEvents = false

-- vierte Etappe: die linke Haelfte nennt auch den Weg mit zwei Kuechenwaren
W.reset()
AK.settings.bookProject = true
local project
for _, s in ipairs(H.stores) do if s.name == "project" then project = s end end
project.set(1, "stage", 4)
W.has(1, "FLOUR", "BREAD", "HM_FARMBASKET")
local text = ""
for _, e in ipairs(AK.special.collect(1, {project = true})) do
    for _, line in ipairs(e.lines) do text = text .. AK.special.text(line) .. "\n" end
end
check(string.find(text, "Küche", 1, true) ~= nil and string.find(text, "zwei", 1, true) ~= nil, "Weg mit zwei Waren genannt: " .. text)

-- ein gewoehnliches, nur angebotenes Liefergeschaeft derselben Ware haelt keine Geschichte auf (nie zwei fuer denselben
-- Liter: das regelt der Liefervertrag); ein angenommenes schon
W.reset()
AK.settings.bookProject = false
AK.settings.bookStory = true
W.has(1, "WHEAT")
only("baker")
local plain = {kind = "delivery", state = "offer", shared = false, forFarmId = 1, farmId = 0, customer = "", customerName = "Markt",
    steps = {}, parties = {}, bonus = 0, bonusPercent = 0, bonusPaid = false, offerUntil = AK.cal.monthNo() + 1, group = "",
    delivery = {fillType = "WHEAT", liters = 1000, stationId = "ps1", price = 0.5, premium = 100, delivered = 0,
        dueMonth = AK.cal.monthNo() + 2}}
AK.addContract(plain)
H.fill()
check(#W.list(1, "story") == 1, "die Baeckerin fragt trotzdem")
for _, c in ipairs(W.list(1, "story")) do AK.dropOffer(c) end
plain.state, plain.farmId = "active", 1
H.fill()
check(#W.list(1, "story") == 0, "laeuft die Ware schon, wartet sie")

return finish()

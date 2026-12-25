-- Angebote, die man auch annehmen kann: Grund oben, gesperrte hinten, grosse Vertraege nur bei Kunden, die schon jemanden kennen
local AK, sim = Auftragsketten, T.sim
local check, finish = T.suite()

sim.listen()
sim.planRates()
AK.DEFAULTS.marketReport, AK.DEFAULTS.bookLots = false, false
g_npcManager = g_npcManager or {getNPCByName = function() return nil end}
g_fillTypeManager.getFillTypeByName = g_fillTypeManager.getFillTypeByName or function() return nil end

local function farmer(field, name)
    field.farmland = field.farmland or {id = field:getId()}
    field.farmland.getNPC = function() return {name = name, title = name} end
end

---Welt mit reifen Feldern: Liste {Hektar, Name des Bauern}
local function world(offers, list)
    sim.begin(6, offers, function()
        for i, f in ipairs(list) do
            local field = sim.field({id = i, ha = f[1], ripe = true, fruit = 1})
            farmer(field, f[2])
        end
    end)
    AK.book.rep = {}
end

local function offers(farmId)
    local list, group = {}, nil
    for _, e in ipairs(AK.getBookEntries("offers", farmId or 1)) do
        if e.header then
            group = e.title
        else
            e.group = group
            table.insert(list, e)
        end
    end
    return list
end

local function find(c)
    for _, e in ipairs(offers()) do
        if e.key == "c" .. c.id then return e end
    end
    return nil
end

local function count(e, text)
    local n = 0
    for _, r in ipairs(AKBookView.displayRows(e)) do
        if string.find(r.c1, text, 1, true) then n = n + 1 end
    end
    return n
end

---ein Angebot auf dem Feld als Daten ins Buch, mit dieser Groesse
local function add(tier, customer)
    local c = AK.buildMultiOffer("medium", {type = "harvestMission", minFields = 2, maxFields = 2})
    c.tier, c.customer, c.customerName = tier, "npc:" .. customer, customer
    AK.addContract(c)
    return c
end

---------------------------------------------------------------------------------------------------
-- grosser Vertrag beim unbekannten Kunden
---------------------------------------------------------------------------------------------------
world({}, {{3, "David"}, {3, "David"}, {3, "David"}, {3, "David"}})
local large = add("large", "David")
local small = add("medium", "David")
local e = find(large)
check(e.blocked and e.status == "David kennt euch kaum. Gro\195\159e Vertr\195\164ge nach 3 weiteren Vertr\195\164gen dort.",
    "Grund in der Statuszeile: " .. tostring(e.status))
check(e.statusColor == "warn" and e.duration == "f\195\188r Bekannte" and e.durationColor == "warn", "auffaellig, in der Liste das kurze Wort")
for _, name in ipairs({"Katharina", "Grandpa Walter"}) do
    check(AKBookView.fits(AK.text("akb_off_rep", name, 3), "status") and AKBookView.fits(AK.text("akb_off_rep1", name, 1), "status"),
        "passt in die Statuszeile: " .. name)
end
check(count(e, "kennt euch") == 0 and count(e, "geht gerade nicht") == 0, "unten nicht noch einmal")
local list = offers()
check(#list == 2 and list[1].key == "c" .. small.id and list[2].key == "c" .. large.id and list[1].group == list[2].group,
    "gesperrt steht in der Gruppe hinter dem annehmbaren")

AK.book.rep = {[1] = {["npc:David"] = 2}}
e = find(large)
check(e.status == "David kennt euch kaum. Gro\195\159e Vertr\195\164ge nach 1 weiteren Vertrag dort.",
    "Einzahl: " .. tostring(e.status))
AK.book.rep = {[1] = {["npc:David"] = 3}}
e = find(large)
check(not e.blocked and e.duration ~= "f\195\188r Bekannte" and offers()[1].key == "c" .. large.id, "Bekannte: offen und wieder an seinem Platz")

-- zu viele Vertraege: "gesperrt"; passt der Satz nicht in die Zeile, steht er oben auf der Seite
AK.settings.maxActiveChainsPerFarm = 0
e = find(small)
check(e.duration == "gesperrt" and string.find(e.status, "Erst einen fertig machen", 1, true) ~= nil, "anderer Grund: gesperrt")
AK.book.rep = {}
AK.settings.maxActiveChainsPerFarm = 99
AK.book.contracts[large.id].customerName = string.rep("Landhandel ", 6)
e = find(large)
local rows = AKBookView.displayRows(e)
check(e.status == AK.text("akb_status_blocked") and AKBookView.fits(e.status, "status") and string.find(rows[1].c1, "Annehmen", 1, true) == 1
    and rows[1].color == "warn", "langer Name: kurze Statuszeile, ganzer Satz oben auf der Seite")

-- kein Recht: alles gesperrt, mit Grund
g_currentMission.getHasPlayerPermission = function() return false end
e = find(small)
check(e.blocked and e.duration == "gesperrt" and e.status == AK.text("akb_off_permission"), "kein Recht: oben")
g_currentMission.getHasPlayerPermission = function() return true end

-- nur der Knopf mit Leihgeraeten ist grau: Hinweis oben, Statuszeile bleibt
small.steps[1].leaseCount = 0
e = find(small)
rows = AKBookView.displayRows(e)
check(not e.blocked and string.find(e.status, "Angebot bis", 1, true) == 1 and string.find(rows[1].c1, "Mit Leih", 1, true) == 1,
    "ein Knopf grau: Hinweis ganz oben: " .. rows[1].c1)

-- Start gescheitert (Platz am Shop): der Hinweis steht ganz oben
sim.act(1, "accept", small, 0)
small.steps[1].state, small.steps[1].note = "ready", "akb_off_space"
local running
for _, entry in ipairs(AK.getBookEntries("active", 1)) do
    if entry.key == "c" .. small.id then running = entry end
end
rows = AKBookView.displayRows(running)
check(string.find(rows[1].c1, "Platz am Shop", 1, true) ~= nil, "Platz belegt: ganz oben, " .. rows[1].c1)
check(not running.reasonsOnTop, "laufend: graue Knoepfe stehen nicht oben")

---------------------------------------------------------------------------------------------------
-- welche Angebote gebaut werden
---------------------------------------------------------------------------------------------------
local ONLY_EVENING = {offerEvening = 2, tierProbSmall = 0, tierProbMedium = 0, tierProbLarge = 1}

world(ONLY_EVENING, {{5, "David"}, {5, "Erik"}})
sim.hour()
local made = sim.contracts("evening", "offer")
check(#made == 2 and made[1].tier ~= "large" and made[2].tier ~= "large", "niemand bekannt: trotzdem Abendketten, keine grossen (" .. #made .. ")")
check(#made[1].steps >= 2 and not find(made[1]).blocked, "gekuerzt, aber mindestens zwei Arbeiten, und annehmbar")

-- ein Kunde kennt einen Hof (auch einen anderen als meinen): sein Feld bekommt den grossen Vertrag, sonst niemand
world({}, {{5, "David"}, {5, "Erik"}})
AK.book.rep = {[2] = {["npc:Erik"] = 3}}
for _ = 1, 20 do
    local c = AK.addTestOffer("evening")
    if c ~= nil then
        check(c.tier ~= "large" or c.customerName == "Erik", "gross nur von Erik: " .. c.customerName .. " " .. c.tier)
        AK.dropOffer(c)
    end
end
AK.settings.tierProbSmall, AK.settings.tierProbMedium, AK.settings.tierProbLarge = 0, 0, 1
local c = AK.addTestOffer("evening")
check(c ~= nil and c.tier == "large" and c.customerName == "Erik", "gross vom bekannten Kunden")

-- vorhandene Angebote bleiben, auch wenn niemand mehr gut genug bekannt ist
AK.book.rep = {}
AK.updateOffers()
check(AK.getContract(c.id) == c, "ein vorhandenes grosses Angebot bleibt")

-- Kunden abgeschaltet: grosse fuer alle
world({}, {{5, "David"}})
AK.settings.bookCustomers = false
c = AK.addTestOffer("evening")
check(c ~= nil and c.tier == "large", "ohne Kunden: gross wie bisher")
AK.settings.bookCustomers = true

-- grosse Felder und niemand bekannt: sonst bliebe die Liste leer, also einmal je Art als mittlerer Vertrag
local BIG = {}
for i = 1, 6 do BIG[i] = {15, i % 2 == 0 and "Erik" or "David"} end
world({offerEvening = 2, offerPrep = 1, offerMulti = 2, tierProbSmall = 0.55, tierProbMedium = 0.35, tierProbLarge = 0.1}, BIG)
sim.hour()
made = sim.contracts("evening", "offer")
check(#made == 1 and made[1].tier == "medium" and made[1].bonusPercent == AK.getTierBonus("medium") and not find(made[1]).blocked,
    "grosse Felder, niemand bekannt: eine annehmbare Abendkette (" .. #made .. ")")
for _, o in ipairs(offers()) do
    check(not o.blocked, "nichts Gesperrtes: " .. o.key)
end

-- kennt der Kunde einen Hof, gibt es den Rueckfall nicht: grosse bleiben gross und selten
AK.book.rep = {[1] = {["npc:David"] = 3, ["npc:Erik"] = 3}}
for _, o in ipairs(sim.contracts("evening", "offer")) do AK.dropOffer(o) end
AK.settings.tierProbSmall, AK.settings.tierProbMedium, AK.settings.tierProbLarge = 0, 1, 0
check(AK.addTestOffer("evening") == nil, "Bekannte: kein grosser Vertrag an der Grenze vorbei")

return finish()

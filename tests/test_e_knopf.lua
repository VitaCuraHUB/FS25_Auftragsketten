-- Knoepfe unter "Besonderes": gesendet wird die Kennung von damals, nie die Position in der neuen Liste
local AK = Auftragsketten
local check, finish = T.suite()
local W = dofileFn("hm_welt.lua")
for _, name in ipairs({"bookStory", "bookEvents"}) do AK.settings[name] = false end
AK.settings.bookProject, AK.settings.bookStall = true, true

local results = {}
AKBookMenu.onResult = function(ok, text) results[#results + 1] = {ok = ok, text = text} end

---Knopf und Auswahl, wie sie die Seite beim Aufbau festhaelt
local function page(key)
    for _, e in ipairs(AK.getBookEntries("offers", 1)) do
        if e.key == key then return e, e.actions[1] end
    end
end
local function pick(a, part)
    for _, o in ipairs(a.options) do
        if string.find(o.text, part, 1, true) ~= nil then return o end
    end
end
-- wie akbSend
local function press(e, a, option)
    results = {}
    AK.sendBookAction(a.id, e.key, option.id or option.arg)
end

-- Dorffest: waehrend die Auswahl offen ist, verkauft ein Hofkollege die Bretter
W.has(1, "BOARDS", "WOOD", "EGG", "HONEY")
local e, a = page("s:project:stage")
local boards = pick(a, "Ware BOARDS")
check(boards ~= nil, "Bretter zur Wahl")
W.stock[1].BOARDS = 0
press(e, a, boards)
check(#W.list(1, "proj") == 0, "keine andere Ware angenommen: " .. #W.list(1, "proj"))
check(#results == 1 and results[1].ok == false, "Absage, die Seite wartet nicht")

-- und die letzte Wahl der Liste: auch dann eine Antwort
W.has(1, "BOARDS")
e, a = page("s:project:stage")
local last = a.options[#a.options]
W.stock[1] = {BOARDS = 20000}
press(e, a, last)
check(#W.list(1, "proj") == 0 and #results == 1 and results[1].ok == false, "hinter dem Ende: Absage")

-- Herden: waehrend die Auswahl offen ist, laedt der Kollege einen Besuch ein
AK.settings.bookProject = false
local function stable(id, typeName)
    local p = {uniqueId = id, spec_husbandryAnimals = {}}
    function p:getOwnerFarmId() return 1 end
    function p:getNumOfAnimals() return 10 end
    function p:getAnimalTypeIndex() return typeName end
    function p:getTotalFood() return 1000 end
    function p:getFoodCapacity() return 1000 end
    return p
end
g_currentMission.animalSystem = {getTypeByIndex = function(_, name) return {name = name} end}
g_currentMission.placeableSystem = {placeables = {stable("a", "COW"), stable("b", "SHEEP")}}
while AK.cal.period() ~= 7 do T.month() end
local store
for _, s in ipairs(AK.hm.stores) do if s.name == "stall" then store = s end end
e, a = page("s:stall:herds")
local first
for _, o in ipairs(a.options) do
    if o.id == "visit:a" or first == nil and string.find(o.text, "Besuch", 1, true) == 1 then first = o end
end
check(first ~= nil, "Besuch zur Wahl")
check(AK.special.run(1, "s:stall:herds", "visit:b") == true, "der Kollege war schneller")
press(e, a, first)
check(store.get(1, "show.due") == nil, "keine Anmeldung zur Herbstschau stattdessen")
check(#results == 1 and results[1].ok == false, "Absage")

-- Hofbestellung: alles gehoert zusammen; "Ihr habt die Wahl" nur bei zwei Bestellungen; sie kostet nichts
W.reset()
g_currentMission.placeableSystem = {placeables = {}}
W.has(1, "FLOUR", "BREAD")
local function order(id, chapter)
    return AK.hm.offer(1, AK.hm.makeGroup("order", id, chapter, 1), {{name = "FLOUR", liters = 1000, station = "ps1", bonus = 4000},
        {name = "BREAD", liters = 1000, station = "ps1", bonus = 4000}}, {revier = "stall", chapter = chapter,
        customerName = "Serversprache"})
end
local function card()
    for _, entry in ipairs(AK.getBookEntries("offers", 1)) do
        if string.sub(entry.key, 1, 8) == "b:order:" then
            local text = entry.title .. "|" .. entry.customer .. "|"
            for _, row in ipairs(entry.rows) do text = text .. (row.c1 or "") .. "|" end
            return text, entry.rows[#entry.rows].c1
        end
    end
end
local function has(text, key) return string.find(text, AK.text(key), 1, true) ~= nil end
check(order("A1", 1), "Bestellung angelegt")
local text, lastRow = card()
check(has(text, "ak_hm_needBoth") and not has(text, "ak_hm_or"), "beides noetig, keine Wahl")
check(lastRow == AK.text("ak_hm_noCost"), "letzte Zeile: " .. tostring(lastRow))
check(order("B1", 2), "zweite Bestellung")
check(has(card(), "ak_hm_or"), "zwei Bestellungen: Wahl")

-- Kundenname in der Sprache dieses PCs, nicht in der des Servers
g_i18n.texts.ak_hm_who_order_1 = "The party"
check(has(card(), "ak_hm_who_order_1") and string.find(card(), "Serversprache", 1, true) == nil, "Name aus dem Schluessel")

-- vorgegebener Herdenname: in der Sprache dieses PCs, ein selbst gesetzter bleibt
g_currentMission.placeableSystem = {placeables = {stable("a", "COW")}}
local sent = AK.special.collect(1, {stall = true})[1]
g_i18n.texts.ak_hm_herd_kind_stall = "Herd %s"
check(string.sub(AK.special.text(sent.herds[1].name), 1, 5) == "Herd ", "Herdenname uebersetzt: " .. AK.special.text(sent.herds[1].name))
AK.special.run(1, "s:stall:herds", "name:a:^x:1")
check(AK.special.collect(1, {stall = true})[1].herds[1].name == "x:1", "Sonderzeichen fliegen raus")

return finish()

-- Ohne FS25_Hofmarke: Ersatzware statt roher Sortennamen. Die grosse Hofbestellung hat ihren eigenen Platz.
local AK = Auftragsketten
local check, finish = T.suite()
local W = dofileFn("hm_welt.lua")
local H = AK.hm
for _, ft in ipairs(T.fillTypes) do
    if string.sub(ft.name, 1, 3) == "HM_" then ft.name = "weg_" .. ft.name end
end
for _, name in ipairs({"APPLEJUICE", "PLANKS", "FIREWOOD"}) do
    table.insert(T.fillTypes, {name = name, title = "Ware " .. name})
end
for _, name in ipairs({"bookEvents", "bookStall"}) do AK.settings[name] = false end

check(table.concat(H.substitute({"HM_FARMBASKET"}), ",") == "CAKE,CHEESE,BREAD", "Hofkorb: drei Ersatzwaren")
check(table.concat(H.substitute({"HM_FARMBEER"}, true), ",") == "GRAPEJUICE", "Hofbier: eine Ersatzware")
check(table.concat(H.substitute({"HM_HONEYCAKE", "CAKE", "HM_UNBEKANNT", "WHEAT"}), ",") == "CAKE,HONEY,WHEAT", "nichts doppelt, Unbekanntes weg")

local ware = {"BOARDS", "WOOD", "EGG", "HONEY", "MILK", "ROOFPLATES", "STRAW", "WOOL", "FLOUR", "BREAD", "CHEESE", "BUTTER",
    "CAKE", "GRAPEJUICE"}
W.has(1, unpack(ware))
local function stage()
    for _, e in ipairs(AK.special.collect(1, {project = true})) do
        if e.raw == "stage" then return e end
    end
end
local project
for _, s in ipairs(H.stores) do if s.name == "project" then project = s end end
for n = 1, 4 do
    project.set(1, "stage", n)
    local e = stage()
    local ids = e ~= nil and AK.special.buttonIds(e) or {}
    local a, b = false, false
    for _, id in ipairs(ids) do
        a = a or string.sub(id, 1, 7) == "half:a:"
        b = b or string.sub(id, 1, 7) == "half:b:"
    end
    check(a and b, "Etappe " .. n .. ": beide Haelften erfuellbar")
    local text = {}
    for _, line in ipairs(e.lines) do text[#text + 1] = AK.special.text(line) end
    for _, button in ipairs(e.buttons) do
        for _, o in ipairs(button.options or {}) do text[#text + 1] = AK.special.text(o.text) end
    end
    local all = table.concat(text, "\n")
    check(not string.find(all, "HM_", 1, true) and not string.find(all, "%s", 1, true), "Etappe " .. n .. ": kein roher Name")
end
project.set(1, "stage", nil)
AK.settings.bookProject = false

-- Geschichten, die offen stehen, verdraengen die grosse Bestellung nicht; sie hat ihren eigenen Platz
W.reset()
W.has(1, unpack(ware))
H.orderStore.set(1, "first.done", true)
H.fill()
local function count(kind)
    local seen, n = {}, 0
    for _, c in ipairs(W.list(1, kind, "offer")) do
        if not seen[c.group] then seen[c.group], n = true, n + 1 end
    end
    return n
end
check(H.openOffers(1) <= H.MAX_OFFERS and count("order") >= 1, "Bestellung neben den drei Angeboten: " .. count("order"))
for _, c in ipairs(W.list(1)) do
    check(string.sub(c.delivery ~= nil and c.delivery.fillType or "", 1, 4) ~= "weg_", "nur echte Waren")
end
local first = W.list(1, "order", "offer")[1]
check(H.accept(1, first.group, "Anna"), "angenommen")
T.month()
H.fill()
check(count("order") >= 1, "im naechsten Monat eine neue, obwohl die erste noch laeuft")
return finish()

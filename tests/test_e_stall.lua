-- Vorzeigen auf Einladung, Herdennamen, Herbstschau auf Anmeldung
local AK = Auftragsketten
local check, finish = T.suite()
local W = dofileFn("hm_welt.lua")
for _, name in ipairs({"bookStory", "bookEvents", "bookProject"}) do AK.settings[name] = false end

local function stable(id, typeName, owner, fill, animals)
    local p = {uniqueId = id, spec_husbandryAnimals = {}, spec_husbandryStraw = {inputFillType = 2}, fill = fill,
        animals = animals or 10, owner = owner}
    function p:getOwnerFarmId() return self.owner end
    function p:getNumOfAnimals() return self.animals end
    function p:getAnimalTypeIndex() return typeName end
    function p:getTotalFood() return self.fill end
    function p:getFoodCapacity() return 1000 end
    function p:getHusbandryCapacity() return 1000 end
    function p:getHusbandryFillLevel() return self.fill end
    return p
end
g_currentMission.animalSystem = {getTypeByIndex = function(_, name) return {name = name} end}
FillType = FillType or {}
FillType.STRAW, FillType.WATER = FillType.STRAW or 2, FillType.WATER or 1
local cows, sheep = stable("a", "COW", 1, 1000), stable("b", "SHEEP", 1, 1000, 100)
local hens, pigs = stable("c", "CHICKEN", 1, 300, 1), stable("d", "PIG", 2, 1000)
g_currentMission.placeableSystem = {placeables = {cows, sheep, hens, pigs, {uniqueId = "e", spec_beehive = {},
    getOwnerFarmId = function() return 1 end}}}

local function entry(farmId) return AK.special.collect(farmId, {stall = true})[1] end
local function ids(farmId)
    local set = {}
    for _, id in ipairs(entry(farmId) ~= nil and AK.special.buttonIds(entry(farmId)) or {}) do set[id] = true end
    return set
end
local function lines(farmId) return table.concat(entry(farmId).lines, " ") end
local function press(farmId, id) return AK.special.run(farmId, "s:stall:herds", id) end
local function toPeriod(p) while AK.cal.period() ~= p do T.month() end end
local function clear() T.paid, T.farmNews = {}, {} end
---Staende speichern und laden wie ein Neustart
local function reload()
    local xml = {}
    local save = {}
    for _, s in ipairs(AK.hm.stores) do
        if s.name == "stall" then save = s end
    end
    local set, has = setXMLString, hasXMLProperty
    local setInt, getString, getInt = setXMLInt, getXMLString, getXMLInt
    setXMLString = function(x, k, v) x[k] = v end
    setXMLInt = setXMLString
    getXMLString = function(x, k) return x[k] end
    getXMLInt = getXMLString
    hasXMLProperty = function(x, k) return x[k .. "#farm"] ~= nil end
    save.save(xml, "x")
    save.clear()
    save.load(xml, "x")
    setXMLString, hasXMLProperty, setXMLInt, getXMLString, getXMLInt = set, has, setInt, getString, getInt
end

-- ohne Knopfdruck nichts, auch wenn alles voll ist
toPeriod(1)
clear()
for _ = 1, 14 do T.month() end
check(#T.paid == 0 and #T.farmNews == 0, "ohne Einladung und Anmeldung kein Geld und keine Meldung: " .. #T.paid)

-- Auswahl: nur Staelle mit Tieren, nur die eigenen
toPeriod(1)
clear()
check(ids(1)["visit:a"] and ids(1)["visit:b"] and ids(1)["visit:c"] and not ids(1)["visit:e"] and not ids(1)["visit:d"], "Auswahl der Staelle")
check(not ids(1)["show"], "Herbstschau nicht im Maerz")
check(press(1, "show") == false, "Anmeldung nicht im Maerz")
check(press(1, "visit:d") == false and press(1, "visit:e") == false, "fremder Stall und Bienen nicht")
check(press(2, "visit:a") == false, "anderer Hof nicht")
local ok, key = press(1, "visit:a")
check(ok and key == "ak_hm_ok_invited", "eingeladen: " .. tostring(key))
check(string.find(lines(1), "@ak_hm_invite_wait|", 1, true) ~= nil and not ids(1)["visit:b"], "Hinweis, keine zweite Einladung")
check(press(1, "visit:a") == false and press(1, "visit:b") == false, "eine Einladung je Monat")
check(#T.paid == 0, "Geld erst beim Monatswechsel")
check(ids(2)["visit:d"], "der andere Hof laedt selbst ein")
reload()
check(string.find(lines(1), "@ak_hm_invite_wait|", 1, true) ~= nil, "Einladung ueberlebt das Laden")
T.month()
check(#T.paid == 1 and T.paid[1].farmId == 1 and T.paid[1].amount == 1100, "500 + 60 je Tier: " .. tostring(T.paid[1] and T.paid[1].amount))
check(#T.takeNews(1, "ak_hm_farm_show") == 1, "Meldung")
T.month()
check(#T.paid == 1, "nichts doppelt")

-- derselbe Stall fruehestens drei Monate spaeter wieder; andere Zahl der Tiere, Deckel und Runden
check(not ids(1)["visit:a"] and ids(1)["visit:b"], "Kuehe noch nicht wieder")
clear()
check(press(1, "visit:b"), "Schafe")
T.month()
check(T.paid[1].amount == 2500, "hoechstens 2.500: " .. tostring(T.paid[1].amount))
check(ids(1)["visit:a"], "nach drei Monaten wieder")
hens.fill = 1000
clear()
press(1, "visit:c")
T.month()
check(T.paid[1].amount == 600, "auf 100 gerundet: " .. tostring(T.paid[1].amount))

-- nicht voll: freundlich, kein Geld, keine Sperre
T.month()
T.month()
clear()
cows.fill = 500
press(1, "visit:a")
T.month()
check(#T.paid == 0 and #T.takeNews(1, "ak_hm_farm_visit_miss") == 1, "nicht voll: Meldung ohne Geld")
check(ids(1)["visit:a"], "keine Sperre")
cows.fill = 1000

-- verkauft oder leer: verfaellt still
clear()
press(1, "visit:a")
cows.animals = 0
T.month()
check(#T.paid == 0 and #T.farmNews == 0, "leer: still")
cows.animals = 10
press(1, "visit:a")
cows.owner = 2
T.month()
check(#T.paid == 0 and #T.farmNews == 0, "verkauft: still, auch nicht beim neuen Hof")
cows.owner = 1

-- uebersprungene Monate: genau ein Besuch beim ersten Wechsel
clear()
press(1, "visit:a")
g_messageCenter:publish(MessageType.PERIOD_CHANGED)
g_messageCenter:publish(MessageType.PERIOD_CHANGED)
g_messageCenter:publish(MessageType.PERIOD_CHANGED)
T.month()
check(#T.paid == 1, "nach dem Schlafen einmal: " .. #T.paid)

-- Herdennamen
local names = entry(1).herds
check(#names == 4, "vier Herden mit Bienen")
local before = names[1].name
ok, key = press(1, "name:a:Die Wiesenkoenige")
check(ok and key == "ak_hm_ok_named", "umbenannt")
check(entry(1).herds[1].name == "Die Wiesenkoenige", "neuer Name")
ok = press(1, "name:a")
check(ok and entry(1).herds[1].name ~= "Die Wiesenkoenige", "ohne Text: naechster aus der Liste")
ok, key = press(1, "name:a:" .. string.rep("x", 30))
check(not ok and key == "ak_hm_err_name", "zu lang")
check(press(1, "name:zzz:x") == false, "fremder Stall nicht")
check(before ~= nil, "Name von Anfang an")

-- Herbstschau: Anmeldung September und Oktober, Geld beim Wechsel in den November
cows.fill, sheep.fill, hens.fill, pigs.fill = 700, 700, 700, 700
toPeriod(7)
clear()
check(ids(1)["show"] and ids(2)["show"], "Anmeldung im September")
ok, key = press(1, "show")
check(ok and key == "ak_hm_ok_registered", "angemeldet")
check(press(1, "show") == false and not ids(1)["show"], "nur einmal")
check(string.find(lines(1), "@ak_hm_autumn_wait", 1, true) ~= nil, "Hinweis angemeldet")
reload()
T.month()
check(#T.paid == 0, "im Oktober noch nichts")
check(press(1, "show") == false, "auch im Oktober nicht doppelt")
T.month()
-- Kuehe 10: 1300, Schafe 100: 2000, Huehner 1: 850
check(#T.paid == 1 and T.paid[1].farmId == 1 and T.paid[1].amount == 4150, "nur der angemeldete Hof: " .. tostring(T.paid[1] and T.paid[1].amount))
local show = T.takeNews(1, "ak_hm_farm_autumn")
check(#show == 1 and show[1].args[1] == "3", "drei Preise")
T.month()
check(#T.paid == 1 and not ids(1)["show"], "danach nichts mehr")

-- Schaukorb: ein Preis, hoechstens drei, die hoechsten zuerst
W.has(1, "HM_FARMBASKET")
toPeriod(8)
clear()
check(press(1, "show"), "Anmeldung im Oktober")
T.month()
check(#T.paid == 1 and T.paid[1].amount == 2000 + 1500 + 1300, "mit Schaukorb: " .. tostring(T.paid[1] and T.paid[1].amount))

-- ohne versorgte Tiere: freundliche Meldung
toPeriod(7)
clear()
press(1, "show")
cows.fill, sheep.fill, hens.fill = 100, 100, 100
T.month()
T.month()
check(#T.paid == 0 and #T.takeNews(1, "ak_hm_farm_autumn_miss") == 1, "nicht versorgt: nur eine Meldung")

-- uebersprungene Monate
cows.fill = 700
toPeriod(7)
clear()
press(1, "show")
for _ = 1, 4 do g_messageCenter:publish(MessageType.PERIOD_CHANGED) end
T.month()
check(#T.paid == 1, "nach dem Schlafen einmal ausgezahlt: " .. #T.paid)

AK.settings.bookStall = false
clear()
cows.fill = 1000
T.month()
check(#T.paid == 0 and #AK.special.collect(1, {stall = true}) == 0, "aus: nichts")

return finish()

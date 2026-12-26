-- Das Dorffest: jede Haelfte zahlt allein, beide Haelften bringen den gemeinsamen Bonus, vierte Etappe mit Geraet, Hofmarke
local AK = Auftragsketten
local check, finish = T.suite()
local W = dofileFn("hm_welt.lua")
local H = AK.hm
for _, name in ipairs({"bookStory", "bookEvents", "bookStall"}) do AK.settings[name] = false end
local ware = {"BOARDS", "WOOD", "EGG", "HONEY", "ROOFPLATES", "STRAW", "WOOL", "MANURE", "FLOUR", "BREAD", "CHEESE", "BUTTER",
    "HM_FARMBASKET"}
W.has(1, unpack(ware))

local function entry(key)
    for _, e in ipairs(AK.special.collect(1, {project = true})) do
        if e.raw == key then return e end
    end
end
local function option(e, side)
    for _, id in ipairs(AK.special.buttonIds(e)) do
        if string.sub(id, 1, 7) == "half:" .. side .. ":" then return id end
    end
end

local e = entry("stage")
check(e ~= nil and option(e, "a") ~= nil and option(e, "b") ~= nil, "Etappe 1 mit beiden Haelften")

local function half(side)
    local id = option(entry("stage"), side)
    local ok, key = AK.special.run(1, "s:project:stage", id)
    check(ok, "Haelfte " .. side .. ": " .. tostring(key))
    check(AK.special.run(1, "s:project:stage", id) == false, "nicht zweimal")
    return W.list(1, "proj", "active")
end

local list = half("a")
local sum = 0
for _, c in ipairs(list) do sum = sum + c.delivery.premium end
check(sum == 4000 and list[1].delivery.dueMonth - AK.cal.monthNo() == 12, "4.000, lange Frist")
W.finish(list)
check(T.sumPaid(1) == 4000 and #T.takeNews(1, "ak_hm_farm_stage") == 0, "die Haelfte zahlt allein")
W.finish(half("b"))
check(T.sumPaid(1) == 10000 and #T.takeNews(1, "ak_hm_farm_stage") == 1, "gemeinsamer Bonus 2.000: " .. T.sumPaid(1))
check(#W.funds == 1 and W.funds[1].stage == 10000, "Fund-Anlass der Etappe")

for stage = 2, 4 do
    T.paid = {}
    local a, b = half("a"), nil
    W.finish(a)
    b = half("b")
    W.finish(b)
    local want = ({12000 + 3000, 16000 + 4000, 20000 + 6000})[stage - 1]
    check(T.sumPaid(1) == want, "Etappe " .. stage .. ": " .. T.sumPaid(1))
end
local gift = entry("gift")
check(gift ~= nil and #AK.special.buttonIds(gift) == 2, "zwei Geraete zur Wahl")
check(entry("stage") == nil, "keine fuenfte Etappe")
local ok = AK.special.run(1, "s:project:gift", "gift:2")
check(ok and #W.vehicles == 1 and W.vehicles[1].vehicle.price >= 10000, "das Geraet kommt")
check(entry("gift") == nil, "nur einmal")

-- verpasst: die Haelfte ist wieder frei
W.reset()
W.has(1, unpack(ware))
W.finish(half("a"), "missed")
check(option(entry("stage"), "a") ~= nil and T.sumPaid(1) == 0, "frei, nichts verloren")

-- Hofmarke nach der vierten Etappe
W.reset()
W.has(1, unpack(ware))
local store
for _, s in ipairs(H.stores) do if s.name == "project" then store = s end end
store.set(1, "stage", 5)
T.hour()
local mark = W.list(1, "mark")
check(#mark == 1 and mark[1].delivery.premium <= 2000 and mark[1].delivery.premium >= 100, "Zuschlag hoechstens 2.000")
T.hour()
check(#W.list(1, "mark") == 1, "ein Posten je Monat")

AK.settings.bookProject = false
T.hour()
check(#W.list(1, "mark", "offer") == 0 and #AK.special.collect(1, {project = true}) == 0, "aus: nichts")

return finish()

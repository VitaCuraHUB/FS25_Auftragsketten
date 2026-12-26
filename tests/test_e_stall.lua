-- Vorzeigen, Herdennamen, Herbstschau
local AK = Auftragsketten
local check, finish = T.suite()
local W = dofileFn("hm_welt.lua")
local H = AK.hm
for _, name in ipairs({"bookStory", "bookEvents", "bookProject"}) do AK.settings[name] = false end

local function stable(id, typeName, owner, fill)
    local p = {uniqueId = id, spec_husbandryAnimals = {}, spec_husbandryStraw = {inputFillType = 2}, fill = fill}
    function p:getOwnerFarmId() return owner end
    function p:getNumOfAnimals() return 10 end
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
local cows, sheep, poor = stable("a", "COW", 1, 1000), stable("b", "SHEEP", 1, 1000), stable("c", "CHICKEN", 1, 300)
g_currentMission.placeableSystem = {placeables = {cows, sheep, poor, stable("d", "PIG", 2, 0)}}

T.month()
local news = T.takeNews(1, "ak_hm_farm_show")
check(#news == 1, "ein Stall je Monat: " .. #news)
check(#T.paid == 1 and T.paid[1].amount >= 2000 and T.paid[1].amount <= 3000, "2.000 bis 3.000")
T.month()
check(#T.takeNews(1, "ak_hm_farm_show") == 1, "naechsten Monat wieder")
check(T.sumPaid(2) == 0, "leerer Stall: nichts, keine Strafe")
cows.fill, sheep.fill = 100, 100
T.paid = {}
T.month()
check(#T.paid == 0, "nicht voll: nichts")

-- Herdennamen
local entries = AK.special.collect(1, {stall = true})
check(#entries == 1 and #entries[1].herds == 3, "drei Herden")
local before = entries[1].herds[1].name
local ok, key = AK.special.run(1, "s:stall:herds", "name:a:Die Wiesenkoenige")
check(ok and key == "ak_hm_ok_named", "umbenannt")
check(AK.special.collect(1, {stall = true})[1].herds[1].name == "Die Wiesenkoenige", "neuer Name")
ok = AK.special.run(1, "s:stall:herds", "name:a")
check(ok and AK.special.collect(1, {stall = true})[1].herds[1].name ~= "Die Wiesenkoenige", "ohne Text: naechster aus der Liste")
ok, key = AK.special.run(1, "s:stall:herds", "name:a:" .. string.rep("x", 30))
check(not ok and key == "ak_hm_err_name", "zu lang")
check(AK.special.run(1, "s:stall:herds", "name:zzz:x") == false, "fremder Stall nicht")
check(before ~= nil, "Name von Anfang an")

-- Herbstschau im Oktober: je versorgter Art und Schaukorb, hoechstens drei
cows.fill, sheep.fill, poor.fill = 700, 700, 700
W.has(1, "HM_FARMBASKET")
T.paid = {}
while AK.cal.period() ~= 7 do T.month() end
T.paid, T.farmNews = {}, {}
T.month()
local show = T.takeNews(1, "ak_hm_farm_autumn")
check(#show == 1 and show[1].args[1] == "3", "drei Preise")
check(T.sumPaid(1) >= 6000 and T.sumPaid(1) <= 9000, "je 2.000 bis 3.000: " .. T.sumPaid(1))
T.paid = {}
T.month()
check(#T.takeNews(1, "ak_hm_farm_autumn") == 0, "nur einmal im Jahr")

AK.settings.bookStall = false
T.paid = {}
cows.fill = 1000
T.month()
check(#T.paid == 0 and #AK.special.collect(1, {stall = true}) == 0, "aus: nichts")

return finish()

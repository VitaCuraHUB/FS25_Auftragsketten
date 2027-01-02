-- Lohn mit Maschine: der Hof waehlt Geld oder Maschine, nie doppelt, Frist, Speichern, Preisregel, nur Nuetzliches
local AK, sim = Auftragsketten, T.sim
local check, finish = T.suite()

sim.neutral()
sim.listen()
sim.planRates()
T.npcWork, T.fieldDelay = true, 3000

local SETTINGS = "/profile/modSettings/FS25_Auftragsketten/auftragsketten.xml"

---------------------------------------------------------------------------------------------------
-- Einstellungen: neue Vorgaben, die alte 0,6 aus der Datei wandert auf 1,0, eigene Werte bleiben
---------------------------------------------------------------------------------------------------
check(AK.DEFAULTS.vehicleMinPriceShare == 1.0 and AK.DEFAULTS.vehicleMaxPriceShare == 1.3 and AK.DEFAULTS.rewardChoiceHours == 48,
    "Vorgaben: 100 bis 130 %, 48 Stunden")
local function loadWith(version, share)
    T.files[SETTINGS] = {["auftragsketten#settingsVersion"] = version, ["auftragsketten.settings.vehicleMinPriceShare"] = share}
    AK.loadSettings()
    return AK.settings.vehicleMinPriceShare, T.files[SETTINGS]
end
local share, file = loadWith(10, 0.6000000238)
check(share == 1.0 and file["auftragsketten#settingsVersion"] == 11 and file["auftragsketten.settings.vehicleMinPriceShare"] == 1.0
    and file["auftragsketten.settings.vehicleMaxPriceShare"] == 1.3, "Server-Datei mit 0,6: jetzt 1,0, " .. tostring(share))
check(loadWith(10, 0.8) == 0.8, "eigener Wert bleibt")
check(loadWith(11, 0.6) == 0.6, "ab Version 11 gilt die Datei")
T.files = {}
AK.loadSettings()

---------------------------------------------------------------------------------------------------
-- Ein Shop mit vielen Preisen, dazu Geraete, die nur manchem Hof nuetzen
---------------------------------------------------------------------------------------------------
local function add(xml, cat, price, specs, cats)
    table.insert(T.storeItems, {xmlFilename = xml, name = xml, categoryNames = cats or {cat}, price = price, species = StoreSpecies.VEHICLE,
        showInStore = true, brandIndex = 1, specs = specs or {}})
end
for i = 1, 200 do add("c" .. i .. ".xml", "CULTIVATORS", i * 2000) end
add("grape.xml", "GRAPETOOLS", 1000000, {}, {"SUBSOILERS", "GRAPETOOLS"})
add("olive.xml", "OLIVEHARVESTERS", 1000001)
add("header.xml", "CUTTERS", 1000002)
add("big.xml", "HARVESTERS", 1000003, {combinations = {"h"}, power = 400})
add("shovel.xml", "FRONTLOADERTOOLS", 1000004)
add("huge.xml", "PLOWS", 1000005, {neededPower = 500})
add("loader.xml", "FRONTLOADERS", 40000)
add("tractor.xml", "TRACTORSM", 90000, {power = 200})
add("myheader.xml", "CUTTERS", 20000)
function g_storeManager:getItemsByCombinationData() return {{storeItem = g_storeManager:getItemByXMLFilename("header.xml")},
    {storeItem = g_storeManager:getItemByXMLFilename("myheader.xml")}} end
AK.vehiclePool = nil
local function item(xml) return g_storeManager:getItemByXMLFilename(xml) end

---------------------------------------------------------------------------------------------------
-- Nur Nuetzliches
---------------------------------------------------------------------------------------------------
local vehicles, placeables = {}, {}
local function own(farmId, xml) table.insert(vehicles, {ownerFarmId = farmId, configFileName = xml, propertyState = 1}) end
local function world()
    g_currentMission.vehicleSystem = {vehicles = vehicles}
    g_currentMission.placeableSystem = {placeables = placeables}
end
sim.begin(6, {}, function() sim.field({id = 1, ha = 5}) end)
world()
check(AK.isVineItem({"subsoilers", "grapeTools"}) and AK.isVineItem({GRAPETRAILERS = true}) and not AK.isVineItem({"PLOWS"}), "Reben erkannt")
for _, farm in ipairs({1, 0}) do
    check(not AK.isUseful(farm, item("grape.xml")) and not AK.isUseful(farm, item("olive.xml")), "ohne Weinberg nie Reben")
end
check(not AK.isUseful(0, item("header.xml")) and not AK.isUseful(0, item("big.xml")) and not AK.isUseful(0, item("shovel.xml")),
    "Hof unbekannt: nichts, was ein Gegenstueck braucht")
check(AK.isUseful(0, item("c5.xml")), "ein Grubber nuetzt jedem")
check(not AK.isUseful(1, item("header.xml")) and not AK.isUseful(1, item("big.xml")), "Vorsatz ohne Maschine und Maschine ohne Vorsatz nie")
check(not AK.isUseful(1, item("shovel.xml")) and not AK.isUseful(1, item("huge.xml")), "Werkzeug ohne Lader, Pflug ohne Schlepper")
check(AK.isUseful(1, item("header.xml"), {item("big.xml")}), "mitkommende Maschine zaehlt")
own(1, "loader.xml")
own(1, "tractor.xml")
check(AK.isUseful(1, item("shovel.xml")) and not AK.isUseful(1, item("huge.xml")), "mit Lader ja, 500 PS weiter nein")
own(1, "big.xml")
check(AK.isUseful(1, item("header.xml")), "Vorsatz zur eigenen Maschine")
own(1, "myheader.xml")
check(AK.isUseful(1, item("big.xml")), "Maschine zum eigenen Vorsatz")
table.insert(placeables, {spec_vine = {}, getOwnerFarmId = function() return 2 end})
check(AK.hasVineyard(2) and not AK.hasVineyard(1), "Weinberg nur beim Besitzer")
check(AK.isUseful(2, item("olive.xml")) and not AK.isUseful(1, item("olive.xml")), "mit Hain auch Oliven")
check(AK.pickVehicle({"plowMission"}, 1000000, 1000000) == nil, "Rebengeraet wird nie gezogen")
check(AK.pickVehicle({"harvestMission"}, 1000000, 1000005, 2) == nil, "Hof ohne Maschine: weder Vorsatz noch Drescher")
vehicles, placeables = {}, {}
AK.vehiclePool = nil

---------------------------------------------------------------------------------------------------
-- Preisregel: Neupreis mindestens der Lohn mit dem besten Ruf-Bonus, hoechstens 130 %
---------------------------------------------------------------------------------------------------
local getRepBonus = AK.getRepBonus
function AK.getRepBonus(farmId) return farmId == 1 and 8 or 0 end
local function evening()
    sim.begin(6, {offerEvening = 0}, function() sim.field({id = 1, ha = 5, ripe = true, fruit = 1}) end)
    world()
    T.tradeWares()
    T.spawned = {}
    local s = AK.settings
    s.offerEvening, s.vehicleReward, s.vehicleShare = 1, true, 1
    sim.hour()
    return sim.contracts("evening", "offer")[1]
end
for _ = 1, 15 do
    local c = evening()
    local mine, plain = AK.calcSums(c, 1).total, AK.calcSums(c, 0).total
    check(c.vehicle ~= nil and mine > plain and c.vehicle.price >= mine and c.vehicle.price <= 1.3 * plain,
        string.format("Neupreis %s, Lohn %d, mit Ruf %d", tostring(c.vehicle and c.vehicle.price), plain, mine))
end
AK.getRepBonus = getRepBonus

-- nichts im Rahmen: es bleibt beim Geld
sim.begin(6, {offerEvening = 0}, function() sim.field({id = 1, ha = 5, ripe = true, fruit = 1}) end)
local s = AK.settings
s.offerEvening, s.vehicleReward, s.vehicleShare, s.vehicleMinPriceShare, s.vehicleMaxPriceShare = 1, true, 1, 50, 50
sim.hour()
check(sim.contracts("evening", "offer")[1].vehicle == nil, "keine Maschine im Rahmen: Geld")
s.vehicleMinPriceShare, s.vehicleMaxPriceShare = 1.0, 1.3

---------------------------------------------------------------------------------------------------
-- Vertrag: Abschluss erzeugt eine Wahl, Geld und Maschine je genau einmal
---------------------------------------------------------------------------------------------------
local bank = 0
FS25_Hofwirtschaft = {HWBank = {sachEinnahme = function(_, money) bank = bank + money end}}

local function playThrough(c)
    sim.act(1, "accept", c, 0)
    for _ = 1, 400 do
        if c.state ~= "active" then return end
        local isIdle = true
        for i, st in ipairs(c.steps) do
            if st.state == "running" then
                sim.work(c, i)
                sim.act(1, "settle", c, i)
                isIdle = false
            elseif st.state == "ready" and not st.optional and sim.act(1, "start", c, i) then
                isIdle = false
            end
        end
        if isIdle then sim.hour() end
        sim.settle()
    end
end

local function entries(farmId)
    local list = {}
    for _, e in ipairs(AK.special.collect(farmId, {reward = true})) do table.insert(list, e) end
    return list
end

local function press(farmId, id, what) return AK.special.run(farmId, "s:reward:" .. id, what) end

---Vertrag mit Maschine bis zum Ende; Rueckgabe: Vertrag, Wahl, Lohn
local function finished()
    local c = evening()
    local pay = AK.calcSums(c, 1).total
    playThrough(c)
    sim.run(2000)
    return c, AK.reward.list[1], pay
end

local c, e, pay = finished()
check(c.state == "done" and e ~= nil and #AK.reward.list == 1 and e.money == pay, "eine Wahl ueber den ganzen Lohn " .. pay)
check(sim.money(1) == 0 and #T.spawned == 0 and c.vehicle.choice == AK.CHOICE_OPEN, "noch weder Geld noch Maschine")
check(sim.noted(1, "akb_farm_doneVehicle") == 1 and sim.noted(1, "akb_farm_choice") == 0, "eine Meldung")
local list = entries(1)
check(#list == 1 and #entries(2) == 0 and list[1].image == "xml:" .. c.vehicle.xml and #list[1].buttons == 2, "Eintrag nur beim eigenen Hof")
check(string.find(AK.special.text(list[1].lines[4]), "48", 1, true) ~= nil, "die Frist steht dabei")
for _, b in ipairs(list[1].buttons) do
    check(string.find(AK.special.text(b.confirm), "@", 1, true) == nil and string.find(AK.special.text(b.confirm), "%", 1, true) == nil,
        "Rueckfrage uebersetzt: " .. AK.special.text(b.confirm))
end
-- im Buch unter Besonderes: immer zu sehen, Rueckfrage uebersetzt
local seen
for _, entry in ipairs(AK.getBookEntries("offers", 1)) do
    if entry.key == "s:reward:" .. e.id then seen = entry end
end
check(seen ~= nil and string.sub(seen.actions[1].options[1].confirm, 1, 1) ~= "@", "im Buch, Rueckfrage fertig uebersetzt")
check(#AK.getMonthOpen(1) >= 1, "steht auch unter dem, was noch offen ist")
check(press(2, e.id, "money") == false and press(1, e.id + 1, "money") == false and press(1, e.id, "beides") == false, "fremder Hof, falsche Nummer")
check(sim.money(1) == 0 and sim.money(2) == 0, "nichts gezahlt")

local ok, key = press(1, e.id, "money")
check(ok and key == "akb_reward_okMoney" and sim.money(1) == pay and c.vehicle.choice == AK.CHOICE_MONEY, "Geld")
ok, key = press(1, e.id, "money")
check(not ok and key == "akb_err_gone", "Doppelklick")
check(not press(1, e.id, "vehicle"), "auch nicht noch die Maschine")
sim.hour(60); sim.run(3000)
check(sim.money(1) == pay and #T.spawned == 0 and bank == 0, "Frist tut danach nichts")

bank = 0
c, e, pay = finished()
ok, key = press(1, e.id, "vehicle")
check(ok and key == "akb_reward_okVehicle" and c.vehicle.choice == AK.CHOICE_VEHICLE, "Maschine")
check(not press(1, e.id, "vehicle") and not press(1, e.id, "money"), "Doppelklick")
sim.run(5000)
check(#T.spawned == 1 and T.spawned[1].xml == c.vehicle.xml and sim.money(1) == 0 and bank == pay, "genau eine Maschine, die Bank zaehlt den Lohn")
sim.hour(60); sim.run(3000)
check(#T.spawned == 1 and sim.money(1) == 0, "nichts kommt nach")

-- kommt die Maschine nicht, gibt es das Geld
c, e, pay = finished()
T.loadFails = true
press(1, e.id, "vehicle"); sim.run(3000)
T.loadFails = false
check(sim.money(1) == pay, "laedt nicht: Geld")

-- gekuendigt: keine Wahl, der Lohn wie bisher
c = evening()
sim.act(1, "accept", c, 0); sim.run(3000); sim.work(c, 1); sim.act(1, "settle", c, 1); sim.settle()
sim.act(1, "cancel", c, 0)
check(#AK.reward.list == 0 and sim.money(1) > 0, "gekuendigt: keine Wahl")

---------------------------------------------------------------------------------------------------
-- Frist: nach 48 Spielstunden kommt das Geld
---------------------------------------------------------------------------------------------------
c, e, pay = finished()
sim.hour(47 - (AK.getGameHours() - (e.due - 48)))
sim.run(2000)
check(#AK.reward.list == 1 and sim.money(1) == 0, "eine Stunde vorher noch offen")
sim.hour(1); sim.run(2000)
check(#AK.reward.list == 0 and sim.money(1) == pay and c.vehicle.choice == AK.CHOICE_MONEY, "Frist: Geld")
check(sim.noted(1, "akb_farm_choiceExpired") == 1, "mit Meldung")
check(not press(1, e.id, "vehicle"), "Klick nach der Frist: nichts")
sim.run(3000)
check(sim.money(1) == pay and #T.spawned == 0, "genau einmal")

-- Klick im selben Moment wie die Frist, in beiden Reihenfolgen
c, e, pay = finished()
e.due = AK.getGameHours()
check(press(1, e.id, "vehicle"), "Klick zuerst")
AK.reward.expire(); sim.run(3000)
check(#T.spawned == 1 and sim.money(1) == 0, "dann nur die Maschine")
c, e, pay = finished()
e.due = AK.getGameHours()
AK.reward.expire()
check(not press(1, e.id, "vehicle"), "Frist zuerst")
sim.run(3000)
check(#T.spawned == 0 and sim.money(1) == pay, "dann nur das Geld")

---------------------------------------------------------------------------------------------------
-- Speichern und Laden mit offener Wahl, Hof geloescht
---------------------------------------------------------------------------------------------------
c, e, pay = finished()
local id, due, nextId = e.id, e.due, AK.reward.nextId
sim.restart(); world()
check(#AK.reward.list == 1 and AK.reward.list[1].id == id and AK.reward.list[1].money == pay and AK.reward.list[1].due == due
    and AK.reward.nextId == nextId and AK.reward.list[1].vehicle.xml == c.vehicle.xml, "die Wahl ueberlebt den Neustart")
check(AK.book.history[1][1].vehicle.choice == AK.CHOICE_OPEN and sim.money(1) == 0, "im Verlauf noch offen")
check(press(1, id, "money") and sim.money(1) == pay and AK.book.history[1][1].vehicle.choice == AK.CHOICE_MONEY, "Geld nach dem Laden")
sim.restart(); world()
check(#AK.reward.list == 0 and AK.reward.nextId == nextId and not press(1, id, "money") and sim.money(1) == pay, "kommt nicht wieder")
check(AK.book.history[1][1].vehicle.choice == AK.CHOICE_MONEY, "Verlauf behaelt die Wahl")

c, e, pay = finished()
check(press(1, e.id, "vehicle"), "Maschine gewaehlt, noch nicht geliefert")
sim.restart(); world()
sim.run(3000)
check(#AK.reward.list == 0 and #T.spawned == 1 and sim.money(1) == 0, "nach dem Laden genau eine Maschine")

c, e = finished()
g_messageCenter:publish(MessageType.FARM_DELETED, 1)
check(#AK.reward.list == 0, "Hof geloescht: Wahl weg")
sim.hour(60); sim.run(3000)
check(sim.money(1) == 0 and #T.spawned == 0, "nichts ausgezahlt")

---------------------------------------------------------------------------------------------------
-- Angebot nennt Wahl und Miete, "Erledigt" die offene Wahl
---------------------------------------------------------------------------------------------------
local function offerText(contract)
    local text = {}
    for _, entry in ipairs(AK.getBookEntries("offers", 1)) do
        if entry.key == "c" .. contract.id then
            for _, r in ipairs(entry.rows) do table.insert(text, (r.c1 or "") .. " " .. (r.c2 or "")) end
        end
    end
    return table.concat(text, "\n")
end
c = evening()
local sums = AK.calcSums(c, 1)
local text = offerText(c)
check(sums.lease > 0 and string.find(text, AK.text("akb_vehicle_rent", AK.formatMoney(sums.lease)), 1, true) ~= nil, "Miete mit Betrag: " .. text)
check(string.find(text, AK.text("akb_card_getChoice", AK.formatMoney(sums.total), c.vehicle.name), 1, true) ~= nil, "Karte: Geld oder Maschine")

c, e, pay = finished()
local function done()
    for _, entry in ipairs(AK.getBookEntries("done", 1)) do
        if entry.key == "c" .. c.id then return entry end
    end
end
local function totalRow(entry, key)
    for _, r in ipairs(entry.rows) do
        if r.kind == "total" and r.c1 == AK.text(key) then return r.c3 end
    end
end
check(totalRow(done(), "akb_reward_row_total") == AK.formatMoney(pay), "Erledigt: Lohn noch offen")
-- der Mitspieler bekommt heldMoney nicht geschickt: er sieht trotzdem denselben Betrag
local held, shown = c.heldMoney, done().sum
c.heldMoney = 0
check(held > 0 and totalRow(done(), "akb_reward_row_total") == AK.formatMoney(pay) and done().sum == shown, "beim Mitspieler derselbe Betrag")
c.heldMoney = held
press(1, e.id, "money")
check(totalRow(done(), "akb_total_got") == AK.formatMoney(pay), "Erledigt: ausgezahlt")

---------------------------------------------------------------------------------------------------
-- Einzelauftrag
---------------------------------------------------------------------------------------------------
sim.begin(6, {}, function() sim.field({id = 16, ha = 5, grass = true, fruit = 1}) end)
world()
T.spawned = {}
AK.settings.vehicleReward, AK.settings.vehicleShare, AK.settings.vehicleMinValue = true, 1, 0
for i = 1, 200 do add("m" .. i .. ".xml", "MOWERS", i * 200) end
AK.vehiclePool = nil
local m = AK.generateOnField("mowMission", AK.getFieldById(16))
g_missionManager:registerMission(m, g_missionManager:getMissionType("mowMission"))
local v = AK.getVehicleReward(m)
local reward = m:getReward()
check(v ~= nil and v.price >= math.floor(reward) and v.price <= 1.3 * reward, "Einzelauftrag: Neupreis im Rahmen")
g_missionManager:startMission(m, 1, false); sim.run(1000)
m:finish(MissionFinishState.SUCCESS)
g_missionManager:dismissMission(m)
sim.run(2000)
check(#AK.reward.list == 1 and AK.reward.list[1].contractId == 0 and sim.money(1) == 0 and #T.spawned == 0, "Wahl nach dem Abrechnen")
check(sim.noted(1, "akb_farm_choice") == 1, "Meldung zum Einzelauftrag")
pcall(g_missionManager.dismissMission, g_missionManager, m)
sim.run(2000)
check(#AK.reward.list == 1, "doppelt abgerechnet: eine Wahl")
e = AK.reward.list[1]
check(press(1, e.id, "money") and sim.money(1) == math.floor(reward), "Geld wie der Lohn")

---------------------------------------------------------------------------------------------------
-- Fragen beim Spieler: im Menue einmal, unterwegs nie
---------------------------------------------------------------------------------------------------
local dialogs, menuOpen, answer = {}, true, true
OptionDialog = {show = function(cb, text, title, options) table.insert(dialogs, {cb = cb, title = title, text = text, options = options}) end}
local yesNo = YesNoDialog
YesNoDialog = {show = function(cb) cb(answer) end}
g_gui = {getIsGuiVisible = function() return menuOpen end, getIsDialogVisible = function() return false end}
local getFarmId = g_currentMission.getFarmId
g_currentMission.getFarmId = function() return 1 end
AK.bookReceived = true
T.money = {}
AK.reward.list, AK.reward.seen, AK.reward.age = {}, {}, AK.reward.QUIET
AK.reward.add(1, {xml = "c5.xml", name = "Grubber", price = 12000, kind = ""}, 9000, 0)
AK.reward.popup(); AK.reward.popup()
check(#dialogs == 1 and #dialogs[1].options == 2 and string.find(dialogs[1].text, "@", 1, true) == nil, "im Menue einmal gefragt")
-- OptionDialog des Spiels: (callback, text, title, options). Die Ueberschrift ist kurz, der lange Text steht darunter
check(dialogs[1].title == AK.text("akb_reward_title") and string.find(dialogs[1].text, "\n", 1, true) ~= nil, "Ueberschrift und Text richtig herum")
menuOpen = false
AK.reward.add(1, {xml = "c6.xml", name = "Grubber 2", price = 12000, kind = ""}, 5000, 0)
AK.reward.popup()
menuOpen = true
AK.reward.popup()
check(#dialogs == 1, "unterwegs gekommen: keine Frage, auch spaeter nicht")
dialogs[1].cb(1)
check(sim.money(1) == 9000 and #AK.reward.list == 1, "Antwort Geld zahlt")
dialogs[1].cb(1)
check(sim.money(1) == 9000, "zweimal antworten zahlt nicht zweimal")
dialogs[1].cb(0)
AK.reward.list, AK.reward.seen, AK.reward.age = {}, {}, 0
AK.reward.add(1, {xml = "c5.xml", name = "Grubber", price = 12000, kind = ""}, 9000, 0)
AK.reward.popup()
check(#dialogs == 1, "eine Wahl vom Beitritt fragt nicht von selbst")
g_currentMission.getFarmId, g_gui, YesNoDialog, OptionDialog = getFarmId, nil, yesNo, nil

FS25_Hofwirtschaft = nil
return finish()

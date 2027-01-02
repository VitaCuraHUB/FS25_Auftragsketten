-- Gemeinsamer Durchlauf (Bauplan 6.2): zwei Hoefe, zwoelf Monate, alle Vertragsarten, nur echte Module und Einstellungen.
-- Beide Spieler sitzen an eigenen PCs: gedrueckt wird, was die Seite dort anbietet, gerechnet wird mit den Betraegen, die sie zeigt.
-- Dazwischen: zweimal Speichern und Neustart, ein Hof ist eine Weile nicht da, gleichzeitige Wuensche, Pannen beim Leihen.
local AK, sim = Auftragsketten, T.sim
local check, finish = T.suite()
math.randomseed(20261224)
T.npcWork, T.fieldDelay = true, 3000

local problems = {}     -- Meldung -> wie oft; jede Regel wird sehr oft geprueft, gezaehlt wird sie am Ende einmal
local function expect(ok, msg)
    if not ok then problems[msg] = (problems[msg] or 0) + 1 end
end

---------------------------------------------------------------------------------------------------
-- Welt
---------------------------------------------------------------------------------------------------

local NPC_FIELDS = 48
local KINDS = {{ripe = true}, {cut = true, stonesBelow = true}, {plowed = true}, {grass = true}, {ripe = true}, {ripe = true, weeds = true}}

---frische Arbeit auf einem Feld der Bauern
local function refresh(field)
    local kind = KINDS[field.id % #KINDS + 1]
    field.state = {plowed = false, sown = false, ripe = false, grass = false, mowed = false}
    for name, v in pairs(kind) do field.state[name] = v end
    if kind.ripe then field.state.fruit = field.id % 2 == 0 and 1 or 5 end
    field:updateState()
end

---Felder, auf denen gerade kein Vertrag und kein Auftrag laeuft: so ist jeden Monat etwas zu tun
local function refreshFields()
    local used = {}
    for _, c in pairs(AK.book.contracts) do
        for _, st in ipairs(c.steps) do used[st.fieldId] = true end
    end
    for _, field in pairs(g_fieldManager.fields) do
        if not field.owned and field.currentMission == nil and not used[field.id] then refresh(field) end
    end
end

local function buildWorld()
    T.tradeWares()
    for i = 1, NPC_FIELDS do
        local field = Field.new(i, (i % 8) * 250, math.floor(i / 8) * 250, 1 + (i * 7) % 9 / 1.5, false)
        field.farmland = {id = i, getNPC = function() return i % 3 == 0 and T.npcs.GRANDPA or T.npcs.FARMER end}
        g_fieldManager.fields[i] = field
        refresh(field)
    end
    for farmId = 1, 2 do T.addOwnField(100 + farmId, farmId, 4, {ripe = true, fruit = 1}) end
    for i = 1, 4 do T.addStation("ps" .. i, "Stelle " .. i, {WHEAT = 0.3 + i / 100, FLOUR = 0.6 + i / 100, BREAD = 1.1 + i / 100}) end
    for farmId, farm in ipairs(T.sim.farms) do farm.name = "Hof " .. farmId end
    -- Spieler sind hier die Mitspieler aus stubs_net.lua
    g_farmManager.getFarmByUserId = function(_, client) return T.sim.farms[client.farmId] end
    g_currentMission.userManager.getUsers = function()
        local list = {}
        for i, client in ipairs(T.clients) do list[i] = {getId = function() return client end} end
        return list
    end
end

---Einstellungen wie ausgeliefert
local function useDefaults()
    for name, v in pairs(AK.DEFAULTS) do AK.settings[name] = v end
end

-- Auftraege bekommen im Netz eine Nummer, jeder Mitspieler kennt sie
local addMission, removeMission = MissionManager.addMission, MissionManager.removeMission
function MissionManager:addMission(m) addMission(self, m) T.registerObject(m) end
function MissionManager:removeMission(m) removeMission(self, m) T.objectIds[m] = nil end

---------------------------------------------------------------------------------------------------
-- Die beiden Spieler
---------------------------------------------------------------------------------------------------

local NAMES = {"Anna", "Ben"}
local players, answers = {}, {}

function AKBookMenu.onResult(ok, text, contractId)
    table.insert(answers, {ok = ok, text = text, id = contractId})
end

local function join(farmId)
    players[farmId] = T.join(NAMES[farmId], {farmId = farmId, rights = true})
    players[farmId].objects = T.serverObjects
    FSBaseMission.onConnectionFinishedLoading(g_currentMission, players[farmId].toClient)
    T.receive(players[farmId])
end

local function leave(farmId)
    T.leave(players[farmId])
    players[farmId] = nil
end

---Server verschickt, die Mitspieler lesen
local function sync()
    sim.run(1000)
    for _, p in pairs(players) do T.receive(p) end
end

local function getEntries(p, tab)
    local list
    T.at(p, function() list = AK.getBookEntries(tab, p.farmId) end)
    return list
end

---Art eines Vertrags fuer die Zaehlung
local function kindOf(c) return (c.shared and "gemeinsam " or "") .. c.kind end

local isDone = {}       -- Arten, die schon einmal erfuellt wurden
---Wie gern wird dieser Knopf gedrueckt? Zuerst fehlende Arten, dann Arbeit, dann Angebote; gekuendigt wird selten
local function getWeight(p, tab, e, action)
    if string.sub(e.key, 1, 2) == "s:" then return 1 end    -- "Besonderes", etwa die Lohn-Wahl
    local isNew = not isDone[kindOf(p.world.book.contracts[tonumber(string.sub(e.key, 2))])]
    if action == "cancel" then return isNew and 0 or 0.002 end
    return isNew and 10 or tab == "active" and 1 or 0.3
end

---ein zufaelliger Knopf der Seite, der gerade geht, oder eine Pause
local function press(p)
    local list, sum = {}, 0
    for _, tab in ipairs({"offers", "active"}) do
        for _, e in ipairs(getEntries(p, tab)) do
            for _, a in ipairs(e.actions or {}) do
                if a.off == nil and a.id ~= "smallFold" then
                    sum = sum + getWeight(p, tab, e, a.id)
                    local option = a.options[math.random(#a.options)]
                    table.insert(list, {upTo = sum, a.id, e.key, a.id == "special" and option.id or option.arg})
                end
            end
        end
    end
    local dice, wish = math.random() * (sum + 0.3), nil
    for _, w in ipairs(list) do
        if wish == nil and dice < w.upTo then wish = w end
    end
    if wish == nil then return false end
    T.at(p, function() AK.sendBookAction(unpack(wish)) end)
    return true
end

local pressed, refused = 0, 0
---beide druecken gleichzeitig, der Server liest danach beide Wuensche
local function pressBoth()
    answers = {}
    local wishes = 0
    for _, p in pairs(players) do wishes = wishes + (press(p) and 1 or 0) end
    T.serverReceive()
    sync()
    expect(#answers == wishes, "auf jeden Wunsch genau eine Antwort")
    for i, answer in ipairs(answers) do
        expect(answer.text ~= AK.text("akb_err_unknown"), "kein Fehler im Ablauf eines Wunschs")
        expect(answer.ok or wishes == 2, "ein Knopf, den die Seite anbietet, geht: " .. answer.text)
        refused = refused + (answer.ok and 0 or 1)
    end
    pressed = pressed + wishes
end

---------------------------------------------------------------------------------------------------
-- Arbeit und Verkauf
---------------------------------------------------------------------------------------------------

local function finishSome()
    for _, m in ipairs({unpack(g_missionManager.missions)}) do
        if m.status == MissionStatus.RUNNING and math.random() < 0.5 then
            m:finish(math.random() < 0.97 and MissionFinishState.SUCCESS or MissionFinishState.FAILED)
        end
    end
end

local sold = 0
---eine Fuhre: dorthin, wo der Hof liefern soll, sonst Mehl irgendwohin. Volle Liter: halbe zeigt der Mitspieler auch einmal anders gerundet
local function sell(farmId)
    local station, ware = T.stations[math.random(#T.stations)], 5
    for _, c in ipairs(sim.contracts("delivery", "active")) do
        if AK.isTakingPart(c, farmId) and math.random() < 0.5 then
            station, ware = AK.trade.getStation(c.delivery.stationId).station, g_fillTypeManager:getFillTypeIndexByName(c.delivery.fillType)
        end
    end
    for _ = 1, 20 do sold = sold + station:sellFillType(farmId, math.random(1000), ware) end
end

---------------------------------------------------------------------------------------------------
-- Was die Seite zeigt
---------------------------------------------------------------------------------------------------

local function amount(text) return tonumber(string.match(text, "^(%-?%d+) EUR$")) end

---Eintrag unter "Erledigt" nachrechnen: Lohn der eigenen Arbeiten, Bonus oder Praemie und Miete ergeben "Insgesamt".
---Gibt das Geld zurueck, das es laut Seite gab; bei einem Fahrzeug nur die Miete.
local function readDone(e)
    local sum, total, isVehicle = 0, 0, false
    for _, r in ipairs(e.rows) do
        local isOther = r.c2 ~= nil and string.find(r.c2, "^Hof %d+: ") ~= nil
        if r.kind == "total" then
            total, isVehicle = amount(r.c3), r.c1 == AK.text("akb_total_vehicle")
        elseif (r.kind == "step" or r.kind == "amount") and r.c3 ~= nil and not isOther then
            sum = sum + amount(r.c3)
        end
    end
    if not isVehicle then
        expect(sum == total, "Erledigt: Zeilen ergeben die Summe, " .. e.title)
        return total
    end
    for _, r in ipairs(e.rows) do
        if r.c1 == AK.text("akb_lease_paid") then return amount(r.c3), true end
    end
    return 0, true
end

local shown, closed, vehicles = {0, 0}, {{}, {}}, 0
---neu geschlossene Vertraege der Mitspieler
local function readHistory()
    for farmId, p in pairs(players) do
        for i, e in ipairs(getEntries(p, "done")) do
            local c = p.world.book.history[farmId][i]
            -- mit offener Lohn-Wahl ist das Geld noch nicht klar: erst danach nachrechnen
            local isOpen = c.vehicle ~= nil and c.state == "done" and c.vehicle.choice == AK.CHOICE_OPEN
            if closed[farmId][c.id] == nil and not isOpen then
                closed[farmId][c.id] = c
                local shares = 0
                for _, party in ipairs(c.parties) do shares = shares + party.share end
                expect(not c.shared or shares == c.bonus, "Anteile ergeben zusammen den Bonus")
                isDone[kindOf(c)] = isDone[kindOf(c)] or c.state == "done"
                local money, isVehicle = readDone(e)
                shown[farmId] = shown[farmId] + money
                vehicles = vehicles + (isVehicle and 1 or 0)
            end
        end
    end
end

---alle Zeilen und Knoepfe eines Reiters als Text
local function flat(v)
    if type(v) ~= "table" then return tostring(v) end
    local keys, list = {}, {}
    for key in pairs(v) do table.insert(keys, key) end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    for _, key in ipairs(keys) do table.insert(list, tostring(key) .. "=" .. flat(v[key])) end
    return "{" .. table.concat(list, ",") .. "}"
end

local compared = 0
---Der Stand der Mitspieler ist der des Servers, und ihre Seite rechnet daraus dasselbe wie der Server
local function compare()
    for farmId, p in pairs(players) do
        local difference = T.difference(AK.book, p.world.book, "book", "net", rawequal)
        expect(difference == nil, "Stand beim Mitspieler: " .. tostring(difference))
        for _, tab in ipairs(AKBookMenu.TABS) do
            expect(flat(AK.getBookEntries(tab, farmId)) == flat(getEntries(p, tab)), "Seite beim Mitspieler wie am Server, Reiter " .. tab)
            compared = compared + 1
        end
    end
end

---Regeln, die immer gelten
local function checkRules()
    local fields, running = {}, {0, 0}
    for _, c in ipairs(sim.contracts()) do
        for _, st in ipairs(c.steps) do
            expect(fields[st.fieldId] == nil or fields[st.fieldId] == c.id, "jedes Feld nur in einem Vertrag")
            fields[st.fieldId] = c.id
            if st.farmId > 0 and (st.state == "running" or st.state == "queued") then running[st.farmId] = running[st.farmId] + 1 end
        end
    end
    expect(running[1] <= AK.cfg("maxRunningSteps") and running[2] <= AK.cfg("maxRunningSteps"), "nie mehr Arbeiten zugleich als erlaubt")
    for uid, entry in pairs(AK.stepByUid) do
        expect(g_missionManager:getMissionByUniqueId(uid) ~= nil and AK.getContract(entry.c.id) == entry.c, "keine Leiche in stepByUid")
    end
end

---------------------------------------------------------------------------------------------------
-- Speichern und Laden
---------------------------------------------------------------------------------------------------

local function copy(v)
    if type(v) ~= "table" then return v end
    local t = {}
    for key, sub in pairs(v) do if key ~= "mission" then t[key] = copy(sub) end end
    return t
end

local function restart(name)
    for _ = 1, 5 do sim.settle() end       -- nichts mehr in der Warteschlange
    sim.hour()                             -- alle Fristen sind neu gerechnet, wie gleich nach dem Laden
    sync()
    readHistory()
    local before = copy(AK.book)
    for farmId in pairs(players) do leave(farmId) end
    sim.restart()
    useDefaults()
    for farmId = 1, 2 do join(farmId) end
    check(T.files["/sg/auftragsbuch.xml"] ~= nil and #AK.book.order > 5, name .. ": echte Speicherdatei, das Buch ist wieder da")
    -- Angebote fuellt der Server nach dem Laden sofort neu auf
    local after = copy(AK.book)
    check(after.nextId >= before.nextId, name .. ": keine Nummer kommt zweimal")
    after.nextId = before.nextId
    for _, book in ipairs({before, after}) do
        for id, c in pairs(book.contracts) do
            if c.state == "offer" then book.contracts[id] = nil end
        end
    end
    local difference = T.difference(before, after, "book", "save", rawequal)
    check(difference == nil, name .. ": alles wie vor dem Speichern, " .. tostring(difference))
end

---------------------------------------------------------------------------------------------------
-- Zwoelf Monate
---------------------------------------------------------------------------------------------------

sim.begin(6, {}, buildWorld)
useDefaults()
T.spawned = {}
for farmId = 1, 2 do
    join(farmId)
    for _ = 1, 3 do sell(farmId) end
end

local HOURS = 12 * 24
for hour = 1, HOURS do
    T.gearFails, T.spawnBlocked = math.random() < 0.03, math.random() < 0.03
    for _ = 1, 3 do pressBoth() end
    finishSome()
    for farmId in pairs(players) do
        if math.random() < 0.5 then sell(farmId) end
    end
    local period = g_currentMission.environment.currentPeriod
    sim.hour()
    if g_currentMission.environment.currentPeriod ~= period then
        sim.settle()
        refreshFields()
    end
    sync()
    readHistory()
    checkRules()
    if hour % 8 == 0 then compare() end
    if hour == 60 or hour == 190 then restart("Neustart in Stunde " .. hour) end
    if hour == 100 then leave(2) end
    if hour == 150 then join(2) end
end

-- alles kuendigen, den Rest auslaufen lassen: danach steht jeder Euro unter "Erledigt"
T.gearFails, T.spawnBlocked = false, false
for _ = 1, 5 do sim.settle() end
for farmId = 1, 2 do
    for _, c in ipairs(sim.contracts()) do
        if sim.button(c, farmId, "cancel") ~= nil then check(sim.act(farmId, "cancel", c, 0), "am Ende kuendigen") end
    end
end
sync()
readHistory()
compare()
for _ = 1, 12 do
    if #sim.contracts(nil, "active") > 0 then
        sim.month()
        sim.settle()
        sync()
        readHistory()
    end
end
check(#sim.contracts(nil, "active") == 0, "kein Vertrag bleibt fuer immer offen")
sim.hour(48)    -- wer nicht gewaehlt hat, bekommt das Geld
sim.settle()
sync()
readHistory()
check(#AK.reward.list == 0, "keine Lohn-Wahl bleibt offen")

---------------------------------------------------------------------------------------------------
-- Ergebnis
---------------------------------------------------------------------------------------------------

for msg, n in pairs(problems) do check(false, msg .. " (" .. n .. "x)") end

local booked, sales = {0, 0}, 0
for _, m in ipairs(T.money) do
    if m.type == MoneyType.MISSIONS then booked[m.farmId] = booked[m.farmId] + m.amount else sales = sales + m.amount end
end
for farmId = 1, 2 do
    check(booked[farmId] == shown[farmId], string.format("Hof %d: Seite zeigt %d, gebucht %d", farmId, shown[farmId], booked[farmId]))
    check(booked[farmId] > 200000, "Hof " .. farmId .. " hat gearbeitet: " .. booked[farmId])
end
check(math.abs(sales - sold) < 1, "jede Fuhre einmal vom Spiel bezahlt")
check(vehicles == #T.spawned, string.format("Fahrzeuge: %d versprochen, %d geliefert", vehicles, #T.spawned))

local counts, all, together = {}, {}, 0
for farmId = 1, 2 do
    for id, c in pairs(closed[farmId]) do all[id] = c end
end
local n = 0
for _, c in pairs(all) do
    local name = kindOf(c) .. " " .. c.state
    counts[name] = (counts[name] or 0) + 1
    n = n + 1
    together = together + (c.shared and #c.parties == 2 and c.parties[1].share > 0 and c.parties[2].share > 0 and 1 or 0)
end
check(together > 0, "Vertraege, an denen beide Hoefe verdient haben: " .. together)
for _, kind in ipairs({"gemeinsam multi", "gemeinsam delivery", unpack(AK.KINDS)}) do check(isDone[kind] or kind == "lot" or kind == "toll", "erfuellt: " .. kind) end

local names = {}
for name, count in pairs(counts) do table.insert(names, name .. " " .. count) end
table.sort(names)
realPrintFn(string.format("  %d Vertraege: %s", n, table.concat(names, ", ")))
realPrintFn(string.format("  %d Knoepfe gedrueckt, %d abgelehnt, %d Reiter verglichen, %d Fahrzeuge; Hof 1: %d EUR, Hof 2: %d EUR", pressed, refused,
    compared, vehicles, booked[1], booked[2]))
return finish()

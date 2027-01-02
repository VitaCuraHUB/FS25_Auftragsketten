-- FS25_Auftragsketten - Auftragsbuch: Lohn mit Maschine, der Hof waehlt Geld oder Maschine
--
-- Bei jedem erfuellten Auftrag oder Vertrag mit Fahrzeug kommt eine Wahl in die Liste (Server). Sie steht unter "Besonderes",
-- bis der Hof gewaehlt hat. Waehlt niemand, kommt nach rewardChoiceHours Spielstunden das Geld. Eine Wahl wird zuerst aus der
-- Liste genommen und dann ausgefuehrt: nichts kommt doppelt. Die Liste steht im Spielstand (auftragsketten.rewardChoice).

local AK = Auftragsketten

AK.registerDefaults({
    rewardChoiceHours = 48
})

-- Werte in c.vehicle.choice (Auftragsbuch), auch beim Mitspieler gelesen
AK.CHOICE_VEHICLE, AK.CHOICE_OPEN, AK.CHOICE_MONEY = 0, 1, 2

AK.reward = {list = {}, nextId = 1, seen = {}, age = 0, QUIET = 10}
local R = AK.reward

local function indexOf(id)
    for i, e in ipairs(R.list) do
        if e.id == id then
            return i, e
        end
    end
    return nil
end

---Wahl im erledigten Vertrag vermerken (fuer den Reiter "Erledigt"); contractId 0 = Einzelauftrag
local function mark(e, choice)
    if e.contractId > 0 then
        for _, c in ipairs(AK.book.history[e.farmId] or {}) do
            if c.id == e.contractId and c.vehicle ~= nil then
                c.vehicle.choice = choice
                AK.touch(c)
            end
        end
    end
end

---Server: Lohn faellig. Rueckgabe AK.CHOICE_* fuer den Vertrag: offen, schon Geld (Fahrzeug gibt es nicht) oder Fahrzeug (kein Geld)
function R.add(farmId, v, money, contractId)
    if farmId == nil or farmId <= 0 then
        return AK.CHOICE_VEHICLE
    end
    money = math.floor(money or 0)
    local vehicle = {xml = v.xml, name = v.name, price = v.price, kind = v.kind}
    if money <= 0 then
        AK.giveVehicle(farmId, vehicle, 0)
        return AK.CHOICE_VEHICLE
    end
    local item = g_storeManager ~= nil and g_storeManager:getItemByXMLFilename(v.xml) or nil
    if item == nil or not AK.rulesAllowVehicle(farmId, item) then
        AK.pay(farmId, money)
        AK.notifyFarm(farmId, "ak_notify_vehicleMoney", v.name, "$" .. money)
        AK.log("Lohn-Wahl: %s gibt es fuer Hof %d nicht, %d EUR ausgezahlt", tostring(v.name), farmId, money)
        return AK.CHOICE_MONEY
    end
    local e = {id = R.nextId, farmId = farmId, contractId = contractId or 0, vehicle = vehicle, money = money,
        due = AK.getGameHours() + AK.cfg("rewardChoiceHours")}
    R.nextId = R.nextId + 1
    table.insert(R.list, e)
    AK.log("Lohn-Wahl %d fuer Hof %d: %d EUR oder %s", e.id, farmId, money, tostring(v.name))
    if e.contractId == 0 then
        AK.notifyFarm(farmId, "akb_farm_choice", v.name, "$" .. money)     -- Vertraege melden sich beim Schliessen
    end
    AK.markDirty()
    return AK.CHOICE_OPEN
end

---Server: der Hof hat gewaehlt (what = "money" oder "vehicle")
function R.take(farmId, id, what)
    local i, e = indexOf(id)
    if e == nil or e.farmId ~= farmId then
        return false, "akb_err_gone"
    elseif what ~= "money" and what ~= "vehicle" then
        return false, "akb_err_unknown"
    end
    table.remove(R.list, i)     -- zuerst: ein zweiter Klick und die Frist finden nichts mehr
    if what == "money" then
        AK.pay(farmId, e.money)
        mark(e, AK.CHOICE_MONEY)
    else
        AK.giveVehicle(farmId, e.vehicle, e.money)      -- das Geld nur, wenn das Fahrzeug nicht kommen kann
        mark(e, AK.CHOICE_VEHICLE)
    end
    AK.log("Lohn-Wahl %d fuer Hof %d: %s gewaehlt", e.id, farmId, what)
    AK.markDirty()
    return true, what == "money" and "akb_reward_okMoney" or "akb_reward_okVehicle"
end

---Server: Frist vorbei, das Geld kommt
function R.expire()
    local now = AK.getGameHours()
    for i = #R.list, 1, -1 do
        local e = R.list[i]
        if now >= e.due then
            table.remove(R.list, i)
            AK.pay(e.farmId, e.money)
            mark(e, AK.CHOICE_MONEY)
            AK.notifyFarm(e.farmId, "akb_farm_choiceExpired", "$" .. e.money)
            AK.log("Lohn-Wahl %d fuer Hof %d: keine Wahl, %d EUR ausgezahlt", e.id, e.farmId, e.money)
            AK.markDirty()
        end
    end
end

---------------------------------------------------------------------------------------------------
-- Eintraege unter "Besonderes"
---------------------------------------------------------------------------------------------------

---Trennzeichen haben in den Texten eine eigene Bedeutung
local function clean(name)
    return (string.gsub(tostring(name or "?"), "|", "/"))
end

function R.entries(farmId)
    local list = {}
    local now = AK.getGameHours()
    for _, e in ipairs(R.list) do
        if e.farmId == farmId then
            local name, money = clean(e.vehicle.name), "$" .. e.money
            table.insert(list, {
                key = tostring(e.id), revier = "", title = "@akb_reward_title", image = "xml:" .. e.vehicle.xml,
                lines = {"@akb_reward_intro", "@akb_reward_money|" .. money,
                    "@akb_reward_vehicle|" .. name .. "|$" .. math.floor(e.vehicle.price or 0),
                    "@akb_reward_deadline|" .. math.max(1, math.ceil(e.due - now))},
                buttons = {
                    {id = "money", text = "@akb_reward_btnMoney|" .. money, confirm = "@akb_reward_confirmMoney|" .. money .. "|" .. name},
                    {id = "vehicle", text = "@akb_reward_btnVehicle|" .. name,
                        confirm = "@akb_reward_confirmVehicle|" .. name .. "|" .. money}
                }
            })
        end
    end
    return list
end

if AK.special ~= nil then
    AK.special.register("reward", {entries = R.entries, action = function(farmId, key, id)
        return R.take(farmId, tonumber(key), id)
    end})
end

---offene Wahlen eines Hofs, auf jedem PC: {key = "s:reward:<id>", lines, buttons}
function R.openFor(farmId)
    local list = {}
    if g_server ~= nil then
        for _, p in ipairs(R.entries(farmId)) do
            table.insert(list, {key = "s:reward:" .. p.key, lines = p.lines, buttons = p.buttons})
        end
    else
        for _, p in ipairs(AK.special.cache[farmId] or {}) do
            if p.provider == "reward" then
                table.insert(list, p)
            end
        end
    end
    return list
end

---------------------------------------------------------------------------------------------------
-- Beim Spieler: gerade im Menue, dann oeffnet sich die Auswahl einmal von selbst
---------------------------------------------------------------------------------------------------

local function guard(fn, ...)
    local ok, err = pcall(fn, ...)
    if not ok then
        AK.log("Lohn-Wahl, Frage: %s", tostring(err))
    end
end

local function ask(farmId, entry)
    local texts = {}
    for i, b in ipairs(entry.buttons) do
        texts[i] = AK.special.text(b.text)
    end
    local lines = {}
    for i, line in ipairs(entry.lines) do
        lines[i] = AK.special.text(line)
    end
    OptionDialog.show(function(i)
        local b = i ~= nil and entry.buttons[i] or nil
        if b == nil then
            return
        end
        YesNoDialog.show(function(yes)
            -- waehrend der Frage den Hof gewechselt: die Antwort galt dem alten Hof
            if yes and g_currentMission:getFarmId() == farmId then
                guard(AK.sendBookAction, "special", entry.key, b.id)
            end
        end, nil, AK.special.text(b.confirm), AK.text("akb_reward_title"))
    end, table.concat(lines, "\n"), AK.text("akb_reward_title"), texts)     -- (callback, text, title, options)
end

local function gui(name)
    if g_gui == nil or g_gui[name] == nil then
        return false
    end
    local ok, visible = pcall(g_gui[name], g_gui)
    return ok and visible == true
end

local function mayChoose()
    local ok, allowed = pcall(g_currentMission.getHasPlayerPermission, g_currentMission, "manageContracts")
    return not ok or allowed ~= false
end

---Jede neue Wahl einmal: im Menue fragen, beim Fahren bleibt es bei der Meldung und dem Eintrag
function R.popup()
    local farmId = g_currentMission:getFarmId()
    if farmId == nil or farmId == FarmManager.SPECTATOR_FARM_ID or (g_server == nil and not AK.bookReceived) then
        return
    end
    R.age = R.age + 1
    for _, e in ipairs(R.openFor(farmId)) do
        if not R.seen[e.key] then
            if R.age <= R.QUIET or not gui("getIsGuiVisible") or not mayChoose() or OptionDialog == nil or YesNoDialog == nil then
                R.seen[e.key] = true        -- alte Wahl vom Beitritt oder gerade unterwegs
            elseif not gui("getIsDialogVisible") then
                R.seen[e.key] = true
                guard(ask, farmId, e)
                return
            end
        end
    end
end

---------------------------------------------------------------------------------------------------
-- Spielstand
---------------------------------------------------------------------------------------------------

function R.save(xml, key)
    setXMLInt(xml, key .. "#nextId", R.nextId)
    for i, e in ipairs(R.list) do
        local k = string.format("%s.choice(%d)", key, i - 1)
        setXMLInt(xml, k .. "#id", e.id)
        setXMLInt(xml, k .. "#farmId", e.farmId)
        setXMLInt(xml, k .. "#contractId", e.contractId)
        setXMLInt(xml, k .. "#money", e.money)
        setXMLFloat(xml, k .. "#due", e.due)
        setXMLString(xml, k .. "#xml", e.vehicle.xml)
        setXMLString(xml, k .. "#name", e.vehicle.name or "")
        setXMLInt(xml, k .. "#price", e.vehicle.price or 0)
        setXMLString(xml, k .. "#kind", e.vehicle.kind or "")
    end
end

function R.load(xml, key)
    R.nextId = getXMLInt(xml, key .. "#nextId") or 1
    local i = 0
    while true do
        local k = string.format("%s.choice(%d)", key, i)
        if not hasXMLProperty(xml, k) then
            break
        end
        local id, farmId, money = getXMLInt(xml, k .. "#id"), getXMLInt(xml, k .. "#farmId") or 0, getXMLInt(xml, k .. "#money") or 0
        local file = getXMLString(xml, k .. "#xml")
        if id ~= nil and farmId > 0 and file ~= nil and file ~= "" and indexOf(id) == nil then
            local kind = getXMLString(xml, k .. "#kind")
            table.insert(R.list, {id = id, farmId = farmId, contractId = getXMLInt(xml, k .. "#contractId") or 0, money = money,
                due = getXMLFloat(xml, k .. "#due") or AK.getGameHours() + AK.cfg("rewardChoiceHours"),
                vehicle = {xml = file, name = getXMLString(xml, k .. "#name") or "?", price = getXMLInt(xml, k .. "#price") or 0,
                    kind = kind ~= "" and kind or nil}})
            R.nextId = math.max(R.nextId, id + 1)
        end
        i = i + 1
    end
end

---farmId = nil: alles (vor dem Laden, Kartenwechsel); sonst ein geloeschter Hof, der naechste bekommt dieselbe Nummer
function R.clear(farmId)
    if farmId == nil then
        R.list, R.nextId = {}, 1
        return
    end
    for i = #R.list, 1, -1 do
        if R.list[i].farmId == farmId then
            table.remove(R.list, i)
        end
    end
end

AK.registerSaveNode("rewardChoice", {save = R.save, load = R.load, clear = R.clear})

AK.registerModule("reward", {
    onStartMission = function()
        R.seen, R.age = {}, 0
    end,
    onSecond = function()
        if g_server ~= nil then
            R.expire()
        end
        if g_dedicatedServer == nil then
            R.popup()
        end
    end,
    onFarmDeleted = R.clear,
    onDeleteMap = function()
        R.seen, R.age = {}, 0
        R.clear()
    end
})

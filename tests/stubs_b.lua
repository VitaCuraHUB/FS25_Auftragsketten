-- Nachbauten fuer Kunden, Lieferungen und mehrere Hoefe (test_b_*.lua).
-- Beim Laden kommt nur dazu, was die Mod-Dateien brauchen. Eine Spielwelt mit Hoefen, Waren und Verkaufsstellen baut T.tradeWorld(),
-- die Funktionen der anderen Pakete (Vertraege schliessen, zahlen, melden) ersetzt T.fakeBook().

-- Verkauf wie im Spiel: bucht das Geld und gibt den Preis zurueck
SellingStation = {}
local SellingStation_mt = {__index = SellingStation}
function SellingStation:getName() return self.name end
function SellingStation:getEffectiveFillTypePrice(index) return self.prices[index] end
function SellingStation:sellFillType(farmId, liters, fillTypeIndex, toolType, extraAttributes)
    local price = liters * self:getEffectiveFillTypePrice(fillTypeIndex)
    g_currentMission:addMoney(price, farmId, "SOLD")
    self.lastSale = {farmId = farmId, liters = liters, fillTypeIndex = fillTypeIndex, toolType = toolType, extraAttributes = extraAttributes}
    return price, "zweiter Wert"
end

function g_i18n:formatNumber(v) return string.format("%d", math.floor(v + 0.5)) end

---------------------------------------------------------------------------------------------------
-- Spielwelt
---------------------------------------------------------------------------------------------------

T.fillTypes = {{name = "WHEAT", title = "Weizen"}, {name = "MAIZE", title = "Mais"}, {name = "POTATO", title = "Kartoffeln"},
    {name = "GRASS", title = "Gras"}, {name = "FLOUR", title = "Mehl"}, {name = "BREAD", title = "Brot"}}

T.npcs = {FARMER = {name = "FARMER", title = "Bauer Otto"}, GRANDPA = {name = "GRANDPA", title = "Opa Walter"}}

---Verkaufsstelle, prices = {[Ware] = Preis je Liter}
function T.addStation(id, name, prices)
    local station = setmetatable({name = name, prices = {}, acceptedFillTypes = {}, missions = {}, isSellingPoint = true}, SellingStation_mt)
    for i, fillType in ipairs(T.fillTypes) do
        if prices[fillType.name] ~= nil then
            station.prices[i] = prices[fillType.name]
            station.acceptedFillTypes[i] = true
        end
    end
    local placeable = {owner = 0, rootNode = {x = 100 * (#T.stations + 1), z = 50}}
    function placeable:getUniqueId() return id end
    function placeable:getOwnerFarmId() return self.owner end
    function placeable:getName() return "Gebaeude " .. name end
    station.owningPlaceable = placeable
    table.insert(T.stations, station)
    return station
end

function T.removeStation(station) table.removeElement(T.stations, station) end

---eigenes Feld eines Hofs, state wie in stubs.lua
function T.addOwnField(id, farmId, ha, state)
    local field = Field.new(id, 0, 0, ha, true)
    field.state = state
    field.farmland = {id = id}
    T.landOwner[id] = farmId
    g_fieldManager.fields[id] = field
    return field
end

---Hoefe, von denen gerade jemand spielt
function T.setOnline(farmIds)
    T.onlineUsers = {}
    for i, farmId in ipairs(farmIds) do
        T.onlineUsers[i] = {getId = function() return 100 + farmId end}
    end
end

---Waren, Verkaufsstellen, Kunden und Laendereien; Hoefe und Felder bleiben, wie sie sind
function T.tradeWares()
    T.stations, T.landOwner = {}, {}
    g_currentMission.storageSystem = {getUnloadingStations = function() return T.stations end}
    g_farmlandManager = {getFarmlandOwner = function(_, id) return T.landOwner[id] or 0 end}
    g_npcManager = {getNPCByName = function(_, name) return T.npcs[name] end}
    local function indexOf(name) for i, ft in ipairs(T.fillTypes) do if ft.name == name then return i end end return nil end
    g_fillTypeManager = {
        getFillTypeNameByIndex = function(_, i) return T.fillTypes[i].name end,
        getFillTypeTitleByIndex = function(_, i) return T.fillTypes[i].title end,
        getFillTypeIndexByName = function(_, name) return indexOf(name) end,
        getFillTypeByName = function(_, name) return T.fillTypes[indexOf(name)] end
    }
    g_fruitTypeManager.getFillTypeByFruitTypeIndex = function(_, i) return T.fillTypes[indexOf(T.fruits[i].name)] end
end

function T.tradeWorld()
    T.tradeWares()
    T.farms = {}
    for farmId = 0, 3 do T.farms[farmId] = {farmId = farmId} end
    g_farmManager = {
        getFarms = function() local list = {} for id = 0, 9 do table.insert(list, T.farms[id]) end return list end,
        getFarmById = function(_, id) return T.farms[id] end,
        getFarmByUserId = function(_, userId) return T.farms[userId - 100] end
    }
    g_currentMission.userManager.getUsers = function() return T.onlineUsers end
    for _, desc in ipairs(T.fruits) do
        desc.getIsHarvestReady = function(self, state) return state == self.maxHarvestingGrowthState end
        desc.getIsCut = function(self, state) return state == self.cutState end
    end
    g_fieldManager.fields = {}
    g_currentMission.environment = {currentPeriod = 6}
    T.setOnline({1})
end

---Spielwelt starten: laden, fertig melden, erste Sekunde
function T.startWorld()
    Mission00.loadMission00Finished()
    g_messageCenter:publish(MessageType.SAVEGAME_LOADED)
    T.seconds(1)
end

function T.seconds(n)
    for _ = 1, n * 2 do
        g_time = g_time + 500
        T.listener:update(500)
    end
end

function T.hour()
    g_messageCenter:publish(MessageType.HOUR_CHANGED)
    T.seconds(1)
end

function T.month()
    local env = g_currentMission.environment
    env.currentPeriod = env.currentPeriod % 12 + 1
    g_messageCenter:publish(MessageType.PERIOD_CHANGED)
    g_messageCenter:publish(MessageType.FINISHED_GROWTH_PERIOD)
    T.hour()
end

---------------------------------------------------------------------------------------------------
-- Vertraege schliessen, zahlen, melden im Kleinen: so pruefen die Tests Kunden, Lieferungen und Anteile fuer sich
---------------------------------------------------------------------------------------------------

function T.fakeBook()
    local AK = Auftragsketten
    T.paid, T.farmNews, T.allNews, T.progressSent = {}, {}, {}, {}
    T.seen = nil    -- Funktion(farmId, from, to), sonst waren immer alle da

    -- die echten Module fuer Vertraege, Schritte und Fahrzeuge bleiben hier aus
    local own = {Schritte = true, Vertraege = true, Fahrzeuge = true}
    for i = #AK.modules, 1, -1 do
        if own[AK.modules[i].name] then table.remove(AK.modules, i) end
    end

    AK.pay = function(farmId, amount)
        if T.farms[farmId] == nil then return false end
        table.insert(T.paid, {farmId = farmId, amount = amount})
        return true
    end
    AK.notifyFarm = function(farmId, key, ...) table.insert(T.farmNews, {farmId = farmId, key = key, args = {...}}) end
    AK.notifyAll = function(key, ...) table.insert(T.allNews, {key = key, args = {...}}) end
    AK.touchProgress = function(c) T.progressSent[c.id] = (T.progressSent[c.id] or 0) + 1 end
    AK.farmWasOnline = function(farmId, from, to) return T.seen == nil or T.seen(farmId, from, to) end
    AK.buildMultiOffer = function() return nil end

    AK.getActions = function(c, farmId)
        local handler = AK.kindHandlers[c.kind]
        if handler ~= nil then return handler.getActions(c, farmId) end
        local list = {}
        for i, step in ipairs(c.steps) do
            if c.shared and step.farmId == 0 then
                table.insert(list, {id = "take", arg = i})
                table.insert(list, {id = "takeLease", arg = i})
            end
        end
        return list
    end
    AK.calcSums = function(c, farmId)
        local handler = AK.kindHandlers[c.kind]
        if handler ~= nil then return handler.sums(c, farmId) end
        local fixed, bonus = 0, AK.getSharedBonus(c)
        for _, step in ipairs(c.steps) do fixed = fixed + step.pay end
        return {fixed = fixed, bonus = bonus, total = fixed + bonus}
    end
    AK.takeStep = function(c, index, farmId, useLease, playerName)
        local step = c.steps[index]
        if step.farmId ~= 0 then return false, "akb_off_otherFarm", {} end
        step.farmId, step.by, step.useLease, step.state = farmId, playerName, useLease, "queued"
        return true, "akb_ok_queued", {}
    end
    AK.closeContract = function(c, state, reasonKey)
        c.state, c.closeReason, c.closedMonth = state, reasonKey, AK.cal.monthNo()
        if (state == "done" or state == "ended") and not c.bonusPaid then
            c.bonusPaid = true
            c.bonus = AK.calcSums(c, c.farmId).bonus
            if c.shared then
                for _, share in ipairs(AK.splitBonus(c, c.bonus)) do AK.pay(share.farmId, share.amount) end
            else
                AK.pay(c.farmId, c.bonus)
            end
        end
        AK.callModules("onContractClosed", c, state)
        AK.book.contracts[c.id] = nil
        table.removeElement(AK.book.order, c.id)
        local farms = {c.farmId}
        if c.shared then farms = {} for _, p in ipairs(c.parties) do table.insert(farms, p.farmId) end end
        for _, farmId in ipairs(farms) do
            AK.book.history[farmId] = AK.book.history[farmId] or {}
            table.insert(AK.book.history[farmId], 1, c)
        end
    end
    AK.runBookAction = function(farmId, action, key, playerName, arg)
        local c = AK.getContract(tonumber(string.sub(key, 2)))
        if c == nil then return false, "akb_err_gone", {} end
        for _, a in ipairs(AK.getActions(c, farmId)) do
            if a.id == action and a.arg == arg then
                if a.off ~= nil then return false, a.off, a.offArgs end
                if action == "accept" then
                    c.state, c.farmId, c.acceptedMonth, c.acceptedBy = "active", farmId, AK.cal.monthNo(), playerName
                    c.bonusPercent = c.bonusPercent + AK.getRepBonus(farmId, c.customer)
                    AK.touch(c)
                    return true, "akb_ok_accepted", {}
                elseif action == "cancel" then
                    return AK.kindHandlers[c.kind].cancel(c, farmId, playerName)
                end
                return AK.bookActions[action](farmId, c, arg, playerName)
            end
        end
        return false, "akb_err_already", {}
    end

    -- ABContracts.lua fragt die eigene Logik einer Vertragsart jede Stunde und jeden Monat
    local function callKinds(fnName)
        for _, id in ipairs({unpack(AK.book.order)}) do
            local c = AK.getContract(id)
            local handler = c ~= nil and AK.kindHandlers[c.kind] or nil
            if handler ~= nil then handler[fnName](c) end
        end
    end
    AK.registerModule("nachbau", {onHour = function() callKinds("onHour") end, onMonth = function() callKinds("onMonth") end})
end

---alle Meldungen mit diesem Schluessel an den Hof, danach geleert
function T.takeNews(farmId, key)
    local found = {}
    for i = #T.farmNews, 1, -1 do
        if T.farmNews[i].farmId == farmId and T.farmNews[i].key == key then
            table.insert(found, 1, table.remove(T.farmNews, i))
        end
    end
    return found
end

function T.sumPaid(farmId)
    local sum = 0
    for _, p in ipairs(T.paid) do if p.farmId == farmId then sum = sum + p.amount end end
    return sum
end

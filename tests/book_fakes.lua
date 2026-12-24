-- Nachbau der Grenzfunktionen aus den Paketen A und B fuer die Tests der Menueseite, gerechnet nach dem Bauplan (4.2, 4.5, 4.6).
-- So haengen diese Tests nicht am Zustand einer ganzen Spielwelt. F.realSums ist die echte Rechnung, test_d_entries vergleicht sie.

local AK = Auftragsketten
local F = {realSums = AK.calcSums}

local LEVEL_FROM, LEVEL_BONUS = {0, 3, 8, 16}, {0, 2, 5, 8}

function AK.cal.hoursPerMonth() return 8 end

function AK.customerOfField(field)
    local npc = field.farmland:getNPC()
    return "npc:" .. npc.name, npc.title
end

function AK.getCustomer(key)
    local kind, id = string.match(key, "^(%a+):(.*)$")
    if kind == "station" then
        return {key = key, kind = kind, name = "Getreidemuehle Goldcrest Valley", npcName = "", stationId = id}
    end
    local npc = g_npcManager:getNPCByName(id)
    return {key = key, kind = kind, name = npc ~= nil and npc.title or "", npcName = id, stationId = ""}
end

function AK.getRep(farmId, key)
    return (AK.book.rep[farmId] or {})[key] or 0
end

function AK.getRepLevel(points)
    for level = 2, 4 do
        if points < LEVEL_FROM[level] then return level - 1, LEVEL_FROM[level] - points end
    end
    return 4, nil
end

function AK.getRepBonus(farmId, key) return LEVEL_BONUS[(AK.getRepLevel(AK.getRep(farmId, key)))] end
function AK.getRepExtraMonths(farmId, key) return AK.getRepLevel(AK.getRep(farmId, key)) == 4 and 1 or 0 end
function AK.canTakeTier(farmId, key, tier)
    local level, missing = AK.getRepLevel(AK.getRep(farmId, key))
    if tier == "large" and level < 2 then return false, missing end
    return true, nil
end

function AK.getSharedFieldBonus(c, st) return AK.round100(st.pay * c.bonusPercent / 100) end
function AK.getSharedExtra(c)
    local sum = 0
    for _, st in ipairs(c.steps) do sum = sum + st.pay end
    return AK.round100(sum * 10 / 100)
end

---nur Vertraege eines Hofs; Angebote mit dem Zuschlag aus dem Ruf
function AK.calcSums(c, farmId)
    if c.delivery ~= nil then
        local d = c.delivery
        return {fixed = 0, optional = 0, bonus = d.premium, bonusPercent = d.premiumPercent, total = d.premium, lease = 0, paid = c.bonus, open = d.premium}
    end
    local s = {fixed = 0, optional = 0, lease = 0, paid = 0, bonusPercent = c.bonusPercent}
    if c.state == "offer" then s.bonusPercent = s.bonusPercent + AK.getRepBonus(farmId, c.customer) end
    for _, st in ipairs(c.steps) do
        if st.optional then s.optional = s.optional + st.pay else
            s.fixed = s.fixed + st.pay
            s.lease = s.lease + st.leaseCost
        end
        if st.state == "paid" then s.paid = s.paid + st.pay end
    end
    s.bonus = math.min(40000, AK.round100(s.fixed * s.bonusPercent / 100))
    s.total = s.fixed + s.bonus
    s.open = s.total - s.paid
    return s
end

---Knoepfe: was der Zustand hergibt; F.off[id] oder F.off[id .. arg] = {Schluessel, Werte} macht einen Knopf grau
F.off = {}
function AK.getActions(c, farmId)
    local list = {}
    local function put(id, arg)
        local off = F.off[id] or F.off[id .. arg]
        table.insert(list, {id = id, arg = arg, off = off ~= nil and off[1] or nil, offArgs = off ~= nil and off[2] or nil})
    end
    local party = false
    for _, p in ipairs(c.parties) do party = party or p.farmId == farmId end
    if c.delivery ~= nil then
        if c.shared then put(party and "cancel" or "join", 0) else put(c.state == "offer" and "accept" or "cancel", 0) end
        return list
    elseif c.state == "offer" and not c.shared then
        put("accept", 1)
        put("acceptLease", 1)
        return list
    end
    for i, st in ipairs(c.steps) do
        if c.shared and st.farmId == 0 then
            put("take", i)
            put("takeLease", i)
        elseif st.farmId == farmId and st.state == "ready" then
            put("start", i)
            put("startLease", i)
        elseif st.farmId == farmId and st.state == "finished" then
            put("settle", i)
        end
    end
    if c.farmId == farmId or party then put("cancel", 0) end
    return list
end

F.sent = {}
function AK.sendBookAction(action, key, arg) table.insert(F.sent, {action, key, arg}) end

return F

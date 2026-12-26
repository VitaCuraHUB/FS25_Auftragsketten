-- Anzeige im Buch: feste Praemien ohne Prozent, Kuendigen ohne die Schlusszahlung, Guete der Anbauzusage, Winterkunde,
-- "Nach Miete bleiben", Kundenname, Fund mit Rueckfrage und kurzer Meldung
local AK = Auftragsketten
local check, finish = T.suite()
T.tradeWorld()
T.addStation("ps1", "Muehle", {WHEAT = 0.34, FLOUR = 0.69})
T.startWorld()
local function find(tab, c)
    for _, e in ipairs(AK.getBookEntries(tab, 1)) do
        if e.key == "c" .. c.id then return e end
    end
    return nil
end
local function has(e, text)
    for _, r in ipairs(e.rows) do
        for _, column in ipairs({"c1", "c2", "c3"}) do
            if r[column] ~= nil and string.find(r[column], text, 1, true) ~= nil then return true end
        end
    end
    return false
end
local function add(c)
    c.state, c.offerUntil = c.state or "offer", AK.cal.monthNo() + 1
    c.customer = c.customer or "npc:FARMER"
    c.customerName = c.customerName or "Bauer Otto"
    c.tier = c.tier or "small"
    AK.addContract(c)
    return c
end
local function delivery(extra)
    local c = {kind = "delivery", forFarmId = 1, delivery = {fillType = "WHEAT", liters = 1000, stationId = "ps1", price = 0.34,
        premium = 3000, premiumPercent = 255, dueMonth = AK.cal.monthNo() + 2, delivered = 0}}
    for k, v in pairs(extra or {}) do c[k] = v end
    return add(c)
end

-- feste Praemien zeigen den Betrag, nie den errechneten Prozentsatz
for name, extra in pairs({feste = {bonusFix = 3000}, besondere = {}}) do
    local c = delivery(extra)
    if name == "besondere" then c.delivery.special = true end
    local e = find("offers", c)
    check(e ~= nil and has(e, AK.text("ak_hm_delivery_premium")) and not has(e, "255"), name .. " Praemie ohne Prozent")
    AK.dropOffer(c)
end
local normal = delivery()
check(has(find("offers", normal), "255"), "die Rufpraemie zeigt weiter ihren Prozentsatz")
AK.dropOffer(normal)

-- Winterkunde: ab wann geliefert wird
local winter = delivery({notBefore = AK.cal.monthNo() + 3, bonusFix = 500})
check(has(find("offers", winter), AK.text("ak_hm_not_before", AK.text("akb_month_" .. AK.cal.periodOf(winter.notBefore)))),
    "Winterkunde: Monat des Lieferbeginns")
AK.dropOffer(winter)

-- Anbauzusage: auch ohne die Lose sichtbar, Bedingungen mit Stand
g_fruitTypeManager.getFruitTypeByName = function() return {name = "WHEAT", fillType = g_fillTypeManager:getFillTypeByName("WHEAT"), literPerSqm = 0.89} end
AK.settings.bookLots = false
local function zusage(quality)
    return add({kind = "lot", forFarmId = 1, revier = "acker", fruit = "WHEAT", quality = quality, customer = "",
        lot = {fillType = "WHEAT", price = 0.4, percent = 10, draw = 7, sowFrom = AK.cal.monthNo(), sowTo = AK.cal.monthNo(),
            harvest = AK.cal.monthNo() + 6, dueMonth = AK.cal.monthNo() + 7, liters = 1000, delivered = 0, topUp = 0}})
end
local z = zusage(10 + 32 * 3)
local e = find("offers", z)
check(e ~= nil, "Anbauzusage steht trotz bookLots = false")
check(has(e, AK.text("ak_hm_q_limed")) and has(e, AK.text("ak_hm_q_weedfree")) and not has(e, AK.text("ak_hm_q_fertilized")),
    "genau die verlangten Bedingungen")
local function values()
    local t = {}
    for _, r in ipairs(e.rows) do
        if r.kind == "row" and (r.c1 == AK.text("ak_hm_q_limed") or r.c1 == AK.text("ak_hm_q_weedfree")) then t[#t + 1] = r.c2 end
    end
    return table.concat(t, ",")
end
check(values() == AK.text("ak_hm_q_open") .. "," .. AK.text("ak_hm_q_open"), "vor der Ernte noch offen")
z.quality = 10 + 32 * 3 + 256 * 1 + 2048
e = find("offers", z)
check(values() == AK.text("ak_hm_q_ok") .. "," .. AK.text("ak_hm_q_missed"), "nach der Ernte erfuellt und nicht erfuellt: " .. values())
AK.settings.bookGrowing = false
check(find("offers", z) == nil, "Baustein aus: keine Zusage")
AK.settings.bookGrowing, AK.settings.bookLots = true, true
AK.dropOffer(z)

-- Nach Miete bleiben und Kuendigen mit Schlusszahlung
g_fieldManager.fields[1] = Field.new(1, 0, 0, 5, true)
local function step(state, pay, lease)
    return {type = "harvestMission", types = "", fieldId = 1, state = state, pay = pay, leaseCost = lease, leaseGroup = 0, leaseCount = 0,
        farmId = state == "offer" and 0 or 1, group = 1, optional = false, extra = 0, useLease = false, dueMonth = AK.cal.monthNo() + 1,
        readyMonth = AK.cal.monthNo(), note = ""}
end
local c = add({kind = "multi", forFarmId = 1, fruit = "", areaHa = 5, bonusPercent = 0, finalShare = 25, parties = {},
    steps = {step("pending", 6000, 1000), step("pending", 6000, 500)}})
c.steps[1].farmId, c.steps[2].farmId = 0, 0
local sums = AK.calcSums(c, 1)
check(sums.final == 4000 and has(find("offers", c), AK.text("ak_hm_after_rent", AK.formatMoney(sums.total - 1500))),
    "Nach Miete bleiben " .. (sums.total - 1500))
AK.settings.bookStory = false
check(has(find("offers", c), AK.text("ak_hm_after_rent", AK.formatMoney(sums.total - 1500))), "auch ohne die Geschichten")
AK.settings.bookStory = true
c.state, c.farmId, c.forFarmId = "active", 1, 0
c.steps[1].state, c.steps[1].farmId = "paid", 1
c.steps[2].state, c.steps[2].farmId = "ready", 1
local function confirmOf(tab)
    for _, a in ipairs(find(tab, c).actions) do
        if a.id == "cancel" then return a.options[1].confirm end
    end
end
local text = confirmOf("active")
check(text ~= nil and string.find(text, AK.text("ak_hm_confirm_cancelPaid", AK.formatMoney(6000)), 1, true) ~= nil,
    "nur Schlusszahlung: kein Bonus als Verlust: " .. tostring(text))
c.bonusPercent = 20
sums = AK.calcSums(c, 1)
text = confirmOf("active")
check(string.find(text, AK.formatMoney(sums.bonus - sums.final), 1, true) ~= nil
    and string.find(text, AK.formatMoney(sums.bonus), 1, true) == nil, "Verlust ohne die Schlusszahlung: " .. text)
AK.book.contracts[c.id] = nil
table.removeElement(AK.book.order, c.id)

-- Kundenliste: der Name des Kunden, nicht der eines besonderen Vertrags an derselben Stelle
local b = delivery({customer = "station:ps1", customerName = "Wegebau der Gemeinde", bonusFix = 100})
local found = false
for _, k in ipairs(AK.getBookEntries("customers", 1)) do
    found = found or k.title == "Wegebau der Gemeinde"
end
check(not found, "Kundenliste nennt die Verkaufsstelle")
AK.dropOffer(b)

-- Fund: Rueckfrage vor dem Abloesen, Meldung hoechstens 90 Zeichen
local st = AK.fund.farm(1)
st.fund = {files = {"a.xml"}, values = {}, name = string.rep("Sehr langer Name ", 5) .. "+ Vorsatz", value = 1000, cash = 300,
    used = false, tier = "useful", from = "", side = "acker"}
local entry = AK.fund.entries(1)[1]
local cashOut
for _, button in ipairs(entry.buttons) do
    if button.id == "cashOut" then cashOut = button end
end
check(cashOut ~= nil and cashOut.confirm == AK.text("ak_hm_fund_confirm", AK.formatMoney(300)), "Abloesen fragt nach")
local notes = {}
local notify = AK.notify
AK.notify = function(_, key, ...)
    notes[#notes + 1] = {key, ...}
end
check(AK.fund.cashOut(1), "abgeloest")
AK.notify = notify
local note = notes[1]
local shown = AK.text(note[1], note[2], AK.formatMoney(300))
local _, chars = string.gsub(shown, "[^\128-\191]", "")
check(note[1] == "ak_hm_notify_fundCash" and chars <= 90, "Meldung " .. chars .. " Zeichen: " .. shown)
return finish()

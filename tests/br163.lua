-- Angebote auf den echten Feldgroessen der Karte BR-163 (Flaechen und Lage aus den Feldumrissen der Karte), jeden Monat des Jahres.
--   python -I tests\run.py br163
local AK, sim = Auftragsketten, T.sim
local check, finish = T.suite()
sim.neutral()
AK.DEFAULTS.marketReport, AK.DEFAULTS.bookLots = false, false
local list = dofileFn("br163_fields.lua")
sim.planRates()

local totals, perKind, months = {small = {}, medium = {}, large = {}}, {}, {}
for period = 1, 12 do
    math.randomseed(period)
    sim.begin(period, {offerEvening = 2, offerPrep = 2, offerSeason = 2, offerBale = 1, offerMulti = 3, tierProbSmall = 0.55, tierProbMedium = 0.35,
        tierProbLarge = 0.10, largeMaxOffers = 1}, function()
        for i, d in ipairs(list) do
            local kind = i % 4
            sim.field({id = d.id, x = d.x, z = d.z, ha = d.ha, ripe = kind == 0, cut = kind == 1, grass = kind == 2, plowed = kind == 3, fruit = kind ~= 3 and 1 or nil})
        end
    end)
    AK.settings.randomReward = true
    -- viele Runden: nach jeder verschwinden alle Angebote
    for _ = 1, 8 do
        AK.book.contracts, AK.book.order = {}, {}
        AK.updateOffers()
        for _, c in ipairs(sim.contracts()) do
            table.insert(totals[c.tier], AK.calcSums(c, 1).total)
            perKind[c.kind] = (perKind[c.kind] or 0) + 1
            months[c.kind] = months[c.kind] or {}
            months[c.kind][period] = true
        end
    end
end

local function range(t)
    table.sort(t)
    return #t == 0 and "-" or string.format("%d Angebote, %d bis %d EUR (Mitte %d)", #t, t[1], t[#t], t[math.ceil(#t / 2)])
end
for _, tier in ipairs({"small", "medium", "large"}) do realPrintFn("  " .. tier .. ": " .. range(totals[tier])) end
for _, kind in ipairs({"evening", "prep", "season", "grass", "multi"}) do
    local n = 0
    for _ in pairs(months[kind] or {}) do n = n + 1 end
    realPrintFn(string.format("  %s: %d Angebote in %d Monaten", kind, perKind[kind] or 0, n))
end
for kind, n in pairs({evening = 12, grass = 12, multi = 12, prep = 8, season = 6}) do
    local found = 0
    for _ in pairs(months[kind] or {}) do found = found + 1 end
    check(found >= n, kind .. ": Angebote in mindestens " .. n .. " Monaten, gefunden " .. found)
end
check(#totals.small > 0 and #totals.medium > 0 and #totals.large > 0, "alle drei Stufen kommen vor")
check(#totals.large / (#totals.small + #totals.medium + #totals.large) <= 0.2, "grosse Vertraege bleiben selten")
for _, sum in ipairs(totals.large) do check(sum <= 105000 * 1.05 + 20000, "Obergrenze: " .. sum) end

return finish()

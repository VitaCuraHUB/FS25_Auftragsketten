-- Die aelteren Tests rechnen mit den runden Zahlen von 0.9.0 (gleicher Mindestlohn fuer jede Arbeit). run.py laedt das vor ihnen,
-- nur test_a_lohnkurve.lua prueft die echten Vorgaben.
local AK = Auftragsketten
for name, v in pairs({chainMinSum = 8000, tierMediumSum = 19000, tierMediumMaxSum = 35000, tierLargeSum = 50000, tierLargeMaxSum = 150000,
    bonusSmall = 25, bonusMedium = 35, bonusLarge = 50, bonusMax = 40000, payScale = 1, rewardFloor = 5000, rewardFloorExp = 0.7,
    vehicleMinValue = 10000, vehicleMinPriceShare = 0.6,
    vehicleMaxPriceShare = 1.0, leaseShareSmall = 0, leaseShareMedium = 0, leaseShareLarge = 0}) do
    AK.DEFAULTS[name] = v
end
AK.WORK_WEIGHT = {}
-- Marktbericht und Lose: test_b_lose.lua
AK.DEFAULTS.marketReport, AK.DEFAULTS.bookLots = false, false
return 0

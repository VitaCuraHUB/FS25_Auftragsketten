-- FS25_Auftragsketten - Auftragsbuch: Monate, Reife, Saat- und Erntefenster
--
-- Fristen stehen im Buch immer als monthNo. Der zaehlt jeden Monatswechsel, egal wie viele Tage ein Monat hat.

local AK = Auftragsketten
AK.cal = {}

function AK.cal.monthNo()
    return AK.book.monthNo
end

---laufender Monat des Spiels: 1 = Maerz ... 12 = Februar
function AK.cal.period()
    local env = g_currentMission ~= nil and g_currentMission.environment or nil
    return env ~= nil and env.currentPeriod or 1
end

---Monat des Spiels (1-12) zu einer monthNo, auch fuer vergangene und kommende
function AK.cal.periodOf(monthNo)
    return (AK.cal.period() - 1 + monthNo - AK.cal.monthNo()) % 12 + 1
end

---NOCH LEER: echte Stunden je Monat
function AK.cal.hoursPerMonth()
    return 0
end

---NOCH LEER: letzter Tag (monoton gezaehlt) dieses Monats
function AK.cal.endDay(monthNo)
    return 0
end

---NOCH LEER: nach wie vielen Monaten reif, wie viele Monate reif, Endzustand; nil = wird nicht reif
function AK.cal.ripeWindow(desc, sowPeriod, startState)
    return nil, nil, nil
end

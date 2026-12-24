-- FS25_Auftragsketten - Auftragsbuch: Monate, Reife, Saat- und Erntefenster
--
-- Fristen stehen im Buch immer als monthNo. Der zaehlt jeden Monatswechsel, egal wie viele Tage ein Monat hat.

local AK = Auftragsketten
AK.cal = {}

-- Beim Wechsel p -> p+1 gilt die Wachstumstabelle des endenden Monats p (gemessen im Spiel am 24.12.2026).
-- Galt sie doch erst fuer den Monat danach: 1.
AK.cal.GROWTH_SHIFT = 0

local SEASONAL_GROWTH = 1       -- missionInfo.growthMode: Wachstum nach Jahreszeit
local MAX_RIPENING = 12         -- was laenger braucht, hat sein Jahr verpasst und zaehlt als "wird nicht reif"

local function getEnvironment()
    return g_currentMission ~= nil and g_currentMission.environment or nil
end

local function getDaysPerMonth()
    local env = getEnvironment()
    return env ~= nil and env.daysPerPeriod or 1
end

---------------------------------------------------------------------------------------------------
-- Monate, Tage, Stunden
---------------------------------------------------------------------------------------------------

function AK.cal.monthNo()
    return AK.book.monthNo
end

---laufender Monat des Spiels: 1 = Maerz ... 12 = Februar
function AK.cal.period()
    local env = getEnvironment()
    return env ~= nil and env.currentPeriod or 1
end

---Monat des Spiels (1-12) zu einer monthNo, auch fuer vergangene und kommende
function AK.cal.periodOf(monthNo)
    return (AK.cal.period() - 1 + monthNo - AK.cal.monthNo()) % 12 + 1
end

---echte Stunden je Monat bei laufendem Spiel
function AK.cal.hoursPerMonth()
    local info = g_currentMission ~= nil and g_currentMission.missionInfo or nil
    local timeScale = info ~= nil and info.timeScale or 1
    return getDaysPerMonth() * 24 / math.max(timeScale, 1)
end

---letzter Tag (monoton gezaehlt) dieses Monats
function AK.cal.endDay(monthNo)
    local env = getEnvironment()
    local today, days = env.currentMonotonicDay, getDaysPerMonth()
    return today + days - env:getDayInPeriodFromDay(today) + (monthNo - AK.cal.monthNo()) * days
end

---Stunde des Tages, 0 bis 23
function AK.cal.hour()
    local env = getEnvironment()
    return env ~= nil and math.floor((env.dayTime or 0) / 3600000) or 0
end

---Ist es am letzten Tag des Monats schon so spaet?
function AK.cal.isLastDayFrom(hour)
    local env = getEnvironment()
    if env == nil or env.currentMonotonicDay == nil then
        return false
    end
    return env.currentMonotonicDay == AK.cal.endDay(AK.cal.monthNo()) and AK.cal.hour() >= hour
end

---Dezember, Januar, Februar
function AK.cal.isWinter(period)
    return period >= 10
end

---------------------------------------------------------------------------------------------------
-- Saat und Reife; desc = Frucht aus g_fruitTypeManager
---------------------------------------------------------------------------------------------------

---Laesst sich die Frucht in diesem Monat saeen? Ohne Wachstumsart als ersten Wert sagt das Spiel immer ja.
function AK.cal.canSow(desc, period)
    return desc:getIsPlantableInPeriod(g_currentMission.missionInfo.growthMode, period) == true
end

function AK.cal.isRipe(desc, state)
    return desc:getIsHarvestReady(state) == true or desc:getIsPreparable(state) == true
end

---Waechst in diesem Spielstand alles nach Jahreszeit?
function AK.cal.isSeasonal()
    return g_currentMission.missionInfo.growthMode == SEASONAL_GROWTH
end

---Stufe nach dem Ende des Monats period
local function grow(desc, state, period)
    local info = desc.growthDataSeasonal.periods[(period - 1 + AK.cal.GROWTH_SHIFT) % 12 + 1]
    return info ~= nil and info.growthMapping ~= nil and info.growthMapping[state] or state
end

---Eine Frucht hat im Monat period die Stufe startState (Vorgabe 1 = frisch gesaet). Gibt zurueck:
---nach wie vielen Monaten sie reif ist (0 = schon jetzt), wie viele Monate sie reif bleibt (nil = sie verwelkt nicht), Endzustand.
---nil = sie wird in den naechsten zwoelf Monaten nicht reif oder waechst nicht nach Jahreszeit.
function AK.cal.ripeWindow(desc, sowPeriod, startState)
    if desc.growthDataSeasonal == nil or not AK.cal.isSeasonal() then
        return nil, nil, nil
    end
    local state = startState or 1
    local ripeAfter = AK.cal.isRipe(desc, state) and 0 or nil
    for months = 1, 2 * MAX_RIPENING do
        if ripeAfter == nil and months > MAX_RIPENING then
            return nil, nil, nil
        end
        state = grow(desc, state, (sowPeriod - 1 + months - 1) % 12 + 1)
        local ripe = AK.cal.isRipe(desc, state)
        if ripe and ripeAfter == nil then
            ripeAfter = months
        elseif not ripe and ripeAfter ~= nil then
            return ripeAfter, months - ripeAfter, state
        end
    end
    return ripeAfter, nil, state
end

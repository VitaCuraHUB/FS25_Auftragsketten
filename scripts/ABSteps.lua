-- FS25_Auftragsketten - Auftragsbuch: Bruecke zu den Auftraegen des Spiels

local AK = Auftragsketten

---------------------------------------------------------------------------------------------------
-- Schritte
---------------------------------------------------------------------------------------------------

---NOCH LEER: ein Hof uebernimmt ein Feld eines Vertrags fuer mehrere Hoefe
function AK.takeStep(c, index, farmId, useLease, playerName)
    return false, "akb_err_unknown", {}
end

---NOCH LEER: Frist eines Spiel-Auftrags auf das Ende dieses Monats setzen und den Mitspielern schicken
function AK.setMissionDeadline(mission, monthNo)
end

---------------------------------------------------------------------------------------------------
-- Lohn: Mindestlohn und Zufallsfaktor (Server und Mitspieler rechnen gleich)
---------------------------------------------------------------------------------------------------

---alle Auftragsarten, auch die anderer Mods
function AK.getMissionClasses()
    local classes = {AbstractMission, AbstractFieldMission}
    for _, mt in ipairs(g_missionManager ~= nil and g_missionManager.missionTypes or {}) do
        table.insert(classes, mt.classObject)
    end
    return classes
end

AK.wrappedReward = {}

---random reward: the outermost getReward multiplies with the contract's factor (server and clients
---use the same factor, so the menu shows what is paid)
local function wrapReward(cls)
    if cls == nil or AK.wrappedReward[cls] or rawget(cls, "getReward") == nil then
        return
    end
    AK.wrappedReward[cls] = true
    local orig = cls.getReward
    cls.getReward = function(self, ...)
        if AK.displayActive and not AK.inOwnCalc and not AK.inReward then
            AK.inOwnCalc = true
            local okD, d = pcall(AK.getDisplayReward, self)
            AK.inOwnCalc = false
            if okD and d ~= nil then
                return d
            end
        end
        if AK.inReward then
            return orig(self, ...)
        end
        AK.inReward = true
        local ok, r = pcall(orig, self, ...)
        AK.inReward = false
        if not ok then
            error(r)
        end
        if type(r) == "number" and self.field ~= nil then
            -- small fields: minimum reward (before the random factor)
            local okA, ha = pcall(AK.getAreaHa, self)
            if okA and ha ~= nil then
                r = math.max(r, AK.getRewardFloor(ha))
            end
        end
        if type(r) == "number" then
            local okF, f = pcall(AK.getFactor, self)
            if okF and f ~= nil and f ~= 1 then
                return r * f
            end
        end
        return r
    end
end

---beim Start, wenn alle Auftragsarten angemeldet sind
function AK.wrapRewards()
    for _, cls in ipairs(AK.getMissionClasses()) do
        wrapReward(cls)
    end
end

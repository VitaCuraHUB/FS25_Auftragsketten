-- FS25_Auftragsketten - Auftragsbuch: Leihgeraete je Schritt (Satz waehlen, Kosten, Kopie setzen, Kontrolle)
--
-- Das Spiel hat je Auftragsart und Feldgroesse mehrere Geraetesaetze (g_missionManager.missionVehicles). Der Satz eines Schritts
-- steht schon im Angebot fest. Seine Nummer gilt nur fuer diese Mod-Liste, darum merkt sich der Schritt auch die Dateinamen.

local AK = Auftragsketten

---alle Saetze einer Auftragsart fuer diese Groesse, variant = nil: egal welche
local function getGroups(typeName, size, variant)
    local sizes = g_missionManager.missionVehicles[typeName]
    local list = {}
    for _, group in ipairs(sizes ~= nil and sizes[size] or {}) do
        if variant == nil or group.variant == variant then
            table.insert(list, group)
        end
    end
    return list
end

local function getFiles(group)
    local files = {}
    for _, vehicle in ipairs(group.vehicles) do
        table.insert(files, vehicle.filename)
    end
    return table.concat(files, ";")
end

---Groessenklasse der Leihgeraete, Grenzen wie im Spiel
function AK.getLeaseSize(ha)
    if ha > AbstractFieldMission.FIELD_SIZE_LARGE then
        return "large"
    elseif ha > AbstractFieldMission.FIELD_SIZE_MEDIUM then
        return "medium"
    end
    return "small"
end

local SHARES = {small = "leaseShareSmall", medium = "leaseShareMedium", large = "leaseShareLarge"}

---Miete als Anteil am Lohn dieser Arbeit: grosse Geraete sparen viel Zeit und kosten darum mehr
function AK.getLeaseShareCost(pay, size)
    local key = SHARES[size or ""]
    return key ~= nil and AK.round10((pay or 0) * AK.cfg(key) / 100) or 0
end

---Miete fuer so viele Geraete, gerechnet vom Spiel selbst; mit Lohn und Groesse mindestens der Anteil am Lohn
function AK.getLeaseCost(count, pay, size)
    local vehicles = {}
    for i = 1, count do
        vehicles[i] = {}
    end
    local cost = math.floor(AbstractMission.getVehicleCosts({vehiclesToLoad = vehicles}) + 0.5)
    return count > 0 and math.max(cost, AK.getLeaseShareCost(pay, size)) or cost
end

local BY_FRUIT = {harvestMission = true, sowMission = true}

---Geraete-Variante ("GRAIN", "MAIZE", ...) zum Saeen oder Ernten dieser Frucht; nil = die Art unterscheidet nicht nach der Frucht.
---Beim Ernten im Spiel bestaetigt. Vermutet: beim Saeen fragt das Spiel genauso. Stimmt es nicht, waehlt AK.setLease beim Start neu.
function AK.getGearVariant(typeName, fruitIndex)
    local missionType = BY_FRUIT[typeName] and fruitIndex ~= nil and g_missionManager:getMissionType(typeName) or nil
    if missionType == nil then
        return nil
    end
    local ok, variant = pcall(missionType.classObject.getVehicleVariant, {fruitTypeIndex = fruitIndex})
    return ok and variant or nil
end

local function writeGroup(step, size, group)
    step.leaseSize, step.leaseVariant, step.leaseGroup = size, group.variant or "", group.identifier
    step.leaseCount, step.leaseFiles = #group.vehicles, getFiles(group)
    step.leaseCost = AK.getLeaseCost(step.leaseCount, step.pay, size)
end

---Geraetesatz fuer einen Schritt auswuerfeln und eintragen. Ohne passenden Satz bleibt leaseCount 0.
function AK.pickLease(step, typeName, ha, fruitIndex)
    local size = AK.getLeaseSize(ha)
    local groups = getGroups(typeName, size, AK.getGearVariant(typeName, fruitIndex))
    step.leaseSize, step.leaseVariant, step.leaseGroup, step.leaseCount, step.leaseCost, step.leaseFiles = size, "", 0, 0, 0, ""
    if #groups > 0 then
        writeGroup(step, size, groups[math.random(1, #groups)])
    end
end

---der Satz, den der Schritt meint: gleiche Dateien, am liebsten auch gleiche Nummer; nil = es gibt ihn nicht mehr
local function findGroup(step, groups)
    local found = nil
    for _, group in ipairs(groups) do
        if getFiles(group) == step.leaseFiles then
            found = group
            if group.identifier == step.leaseGroup then
                break
            end
        end
    end
    return found
end

---Dem Auftrag den Satz des Schritts geben, vor registerMission. Gibt es ihn nicht mehr, bekommt der Schritt einen neuen: dann true.
---Sonst bleibt die Miete, die im Vertrag steht, auch wenn die Schwierigkeit inzwischen eine andere ist.
---Immer eine eigene Liste: laedt ein Geraet nicht, leert das Spiel die Liste des Auftrags, sonst also den Satz fuer alle.
function AK.setLease(mission, step)
    local size = mission:getVehicleSize()
    local groups = getGroups(step.type, size, mission:getVehicleVariant())
    if #groups == 0 then
        step.leaseCount, step.leaseCost = 0, 0
        return false
    end
    local group = findGroup(step, groups)
    local isNew = group == nil
    if isNew then
        group = groups[math.random(1, #groups)]
    end
    if isNew then
        writeGroup(step, size, group)
    end
    mission.vehiclesToLoad = {unpack(group.vehicles)}
    mission.vehicleGroupIdentifier = group.identifier
    return isNew
end

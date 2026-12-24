-- Welt der alten Tests: Auftraege laufen sofort, vier Fruechte ohne Kalender, grosse Feldklassen, ein Geraet je Auftrag.
-- Faellt weg, sobald scenarios.lua und br163.lua das Auftragsbuch pruefen.
T.instantStart = true
AbstractMission.VEHICLE_USE_COST = 500
g_currentMission.missionInfo.economicDifficulty = 1
AbstractFieldMission.FIELD_SIZE_MEDIUM, AbstractFieldMission.FIELD_SIZE_LARGE = 8, 20
MissionManager.MAX_MISSIONS = 40
T.fruits = {T.fruits[1], T.fruits[2], T.fruits[3], T.fruits[4]}
T.fruits[1].periods, T.fruits[2].periods, T.fruits[3].periods, T.fruits[4].periods = {[7] = true}, {[2] = true, [7] = true}, {[1] = true, [7] = true}, {[7] = true}
T.types.stonePickMission.avail = function(f) return f.state.stones == true end
T.types.sowMission.apply = function(f) f.state.sown = true; f.state.growHours = 0 end
for _, name in ipairs({"plowMission", "cultivateMission"}) do T.types[name].apply = function(f) f.state.plowed = true end end
for _, sizes in pairs(g_missionManager.missionVehicles) do
    for _, groups in pairs(sizes) do
        for _, group in ipairs(groups) do group.vehicles = {{filename = "tractor.xml"}} end
    end
end
return 0

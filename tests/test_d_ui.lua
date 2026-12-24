-- Auftragsmenue des Spiels: Marken und Details der Einzelauftraege, Frage vor den Leihgeraeten, Meldungen, Stand vom Server
local AK = Auftragsketten
local check, finish = T.suite()

Mission00.loadMission00Finished()
g_messageCenter:publish(MessageType.SAVEGAME_LOADED)
AK.settings = {}
AK.factors, AK.vehicleRewards = {}, {}

---ein Auftrag des Spiels auf einem eigenen Feld mit ha Hektar
local function newMission(id, ha)
    local field = Field.new(id, 0, 0, ha)
    table.insert(g_fieldManager.fields, field)
    local mission = AbstractFieldMission.new(true, false, "Ernte", {__index = g_missionManager:getMissionType("harvestMission").classObject})
    mission.rewardPerHa = 2750
    mission.type = g_missionManager:getMissionType("harvestMission")
    mission:init(field)
    return mission
end
local function rowOf(details, title)
    for i, row in ipairs(details) do if row.title == title then return row.value, i end end
    return nil
end

---------------------------------------------------------------- Einzelauftrag

local plain = newMission(900, 1)
check(plain:getTitle() == "[Klein] Ernte", "Einzelauftrag: Groesse vor dem Titel: " .. plain:getTitle())
check(rowOf(plain:getDetails(), "Gr\195\182\195\159e") == "Klein (1.0 ha)", "Einzelauftrag: Groesse mit Flaeche")
check(rowOf(plain:getDetails(), "Bezahlung") == nil and rowOf(plain:getDetails(), "Lohn") ~= nil, "ohne Zufallslohn keine Zeile dazu")
AK.factors[AK.getMissionKey(plain)] = 1.5
check(plain:getTitle() == "[Top] [Klein] Ernte" and rowOf(plain:getDetails(), AK.text("ak_details_rating")) ~= nil, "besonders gut bezahlt: Marke und Zeile")
AK.vehicleRewards[AK.getMissionKey(plain)] = {name = "Ein sehr langer Fahrzeugname mit Zusatz", price = 12000}
check(string.find(plain:getTitle(), "[Fahrzeug]", 1, true) ~= nil, "Marke Fahrzeug: " .. plain:getTitle())
local details = plain:getDetails()
check(#details[1].value <= 24 and rowOf(details, AK.text("ak_details_vehicleValue")) == "ca. 12000 EUR", "Fahrzeug ganz oben, kurz genug")

---------------------------------------------------------------- Auftrag, der zu einem Vertrag gehoert

local own = newMission(901, 5)
AK.factors[AK.getMissionKey(own)] = 1.5
local c = {id = 7, kind = "season", state = "active", steps = {{typeName = "harvestMission", fieldId = 901, mission = own}}}
AK.book = AK.newBook()
AK.book.contracts[7] = c
check(AK.getContractOfMission(own) == c and AK.getContractOfMission(plain) == nil, "Vertrag eines Auftrags")
check(own:getTitle() == "[Vertrag] Ernte", "Marke Vertrag, keine andere: " .. own:getTitle())
details = own:getDetails()
check(details[1].value == "Saison auf Feld 901" and details[2].value == AK.text("akb_details_settleValue"), "Details: Vertrag und wo er abgerechnet wird")
check(#details == 3, "der Lohn steht fest: keine Groesse, kein Zufall")

---------------------------------------------------------------- Frage vor den Leihgeraeten (nur auf der Seite des Spiels)

g_client = {}
T.selectedMission, T.startContractCalls, T.dialogs = plain, 0, {}
local frame = setmetatable({}, {__index = InGameMenuContractsFrame})
local function answer(yes) local d = table.remove(T.dialogs); d.cb(yes); return d end
InGameMenuContractsFrame.startContract(frame, true)
check(#T.dialogs == 1 and T.startContractCalls == 0, "Leihen: erst fragen")
check(string.find(T.dialogs[1].text, AK.text("ak_lease_spaceFree"), 1, true) ~= nil, "Platz am Shop frei")
answer(false)
check(T.startContractCalls == 0, "Nein: nichts gestartet")
T.spawnBlocked = true
InGameMenuContractsFrame.startContract(frame, true)
check(string.find(answer(true).text, AK.text("ak_lease_spaceBlocked"), 1, true) ~= nil, "Platz belegt: steht in der Frage")
T.spawnBlocked = false
check(T.startContractCalls == 1 and T.startedWithLease == true, "Ja: gestartet")
InGameMenuContractsFrame.startContract(frame, false)
check(T.startContractCalls == 2 and #T.dialogs == 0, "ohne Leihgeraete: keine Frage")
AK.settings = {leaseConfirm = false}
InGameMenuContractsFrame.startContract(frame, true)
check(T.startContractCalls == 3 and #T.dialogs == 0, "Frage abgeschaltet")
g_client = nil

---------------------------------------------------------------- Meldungen

local kinds = {}
local shown = nil
local notify, message = g_currentMission.addIngameNotification, AKBookMenu.showMessage
g_currentMission.addIngameNotification = function(_, kind, text) table.insert(kinds, kind); shown = text end
local onPage, isBad = nil, nil
AKBookMenu.showMessage = function(text, bad) onPage, isBad = text, bad end
g_currentMission.farmId = 1
AK.showNotification(2, "akb_farm_missed", {"x", "y"})
check(shown == nil and onPage == nil, "Meldung fuer einen anderen Hof")
AK.showNotification(1, "akb_farm_accepted", {"Noah", "@ak_type_harvestMission", "$1200", "@akb_month_3"})
check(shown ~= nil and string.find(shown, "Noah", 1, true) ~= nil and string.find(shown, "Ernten", 1, true) ~= nil and onPage == shown,
    "Werte uebersetzt, auch auf der offenen Seite: " .. tostring(shown))
AK.showNotification(0, "ak_notify_vehicleMoney", {"Traktor", "9000"})
check(string.find(shown, "9000 EUR", 1, true) ~= nil, "Betrag einer alten Meldung")
AK.showNotification(1, "akb_farm_missed", {})
check(isBad == true, "schlechte Nachricht ist auch auf der Seite eine")
AK.showNotification(1, "akb_err_gear", {})
AK.showNotification(1, "akb_farm_done", {})
check(kinds[1] == FSBaseMission.INGAME_NOTIFICATION_INFO and kinds[2] == FSBaseMission.INGAME_NOTIFICATION_OK
    and kinds[3] == FSBaseMission.INGAME_NOTIFICATION_CRITICAL and kinds[4] == kinds[3] and kinds[5] == kinds[2], "Farben: blau, gruen, rot")
g_currentMission.addIngameNotification, AKBookMenu.showMessage = notify, message

---------------------------------------------------------------- Stand vom Server

local updates = 0
local page = {updateList = function() updates = updates + 1 end}
g_inGameMenu = {pageContracts = page, currentPage = page}
AK.onStateReceived({settings = {bookShared = false}, factors = {a = 1.2}, vehicleRewards = {}})
check(AK.cfg("bookShared") == false and AK.factors.a == 1.2 and AK.client.received and updates == 1, "Stand uebernommen, offene Auftragsseite neu")
g_inGameMenu.currentPage = {}
AK.onStateReceived({settings = {}, factors = {}, vehicleRewards = {}})
check(updates == 1 and AK.cfg("bookShared") == true, "andere Seite offen: nichts neu laden")
return finish()

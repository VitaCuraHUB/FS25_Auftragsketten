-- Anbieter-Karten: Kopf- und Standzeilen, eigene Tasten, Knoepfe nur an diesem PC, Netz
local AK = Auftragsketten
local check, finish = T.suite()
local W = dofileFn("hm_welt.lua")
AK.settings.bookEvents = false
AK.settings.bookStall = false
AK.settings.bookProject = false
W.has(1, "WHEAT")

AK.goal.publish()
check(g_currentMission.hofBesonderesKann == 2, "der Anbieter erfaehrt, was die Karten koennen")
local gedrueckt, lokal = {}, {}
g_currentMission.hofBesonderes("jahr", {entries = function() return {{key = "etappe:reihe", revier = "zusammen", title = "Vorhaben",
    tasten = 2, unter = "Etappe 2", lines = {"Henning", "\th\tEtappe 2 von 5\t", "\ts\tFeld\tM\195\164hen\t3/7", "Satz"},
    buttons = {{id = "zahlen", text = "Bezahlen"}, {id = "ansehen", text = "Ansehen"}, {id = "antw:a", text = "Ja"},
        {id = "antw:b", text = "Nein"}}}} end,
    action = function(farmId, key, id) gedrueckt[#gedrueckt + 1] = id return true end})
g_currentMission.hofBesonderesLokal = {jahr = {ansehen = function(raw) lokal[#lokal + 1] = raw end}}

local e
for _, x in ipairs(AK.getBookEntries("offers", 1)) do
    if x.key == "s:jahr:etappe:reihe" then e = x end
end
check(e ~= nil, "Karte da")
local kinds = {}
for _, r in ipairs(e.rows) do kinds[#kinds + 1] = r.kind end
check(table.concat(kinds, ",") == "text,head,stand,text", table.concat(kinds, ","))
check(e.rows[3].c1 == "Feld" and e.rows[3].c2 == "M\195\164hen" and e.rows[3].c3 == "3/7", "Standzeile")
check(e.customer == "Etappe 2", "zweite Zeile links")
check(#e.actions == 3, "drei Tasten")
check(e.actions[1].id == "special" and e.actions[1].text == "Bezahlen" and #e.actions[1].options == 1, "Bezahlen allein")
check(e.actions[2].id == "special2" and e.actions[2].options[1].id == "ansehen", "Ansehen allein")
check(e.actions[3].id == "special3" and #e.actions[3].options == 2, "Antworten teilen sich eine")
local fn, raw = AK.localButton(e.key, "ansehen")
check(fn ~= nil and raw == "etappe:reihe", "nur an diesem PC")
check(AK.localButton(e.key, "zahlen") == nil and AK.localButton("s:x:y", "ansehen") == nil, "alles andere geht zum Server")
local zeilen = AKBookView.displayRows(e)
local gefunden = false
for _, l in ipairs(zeilen) do gefunden = gefunden or l.kind == "stand" end
check(gefunden, "Anzeige kennt die Standzeile")

-- ueber das Netz kommen tasten und unter mit
local anna = T.join("Anna", {farmId = 1, rights = true})
AK.getConnectionFarmId = function() return 1 end
AK.special.sync()
local cache = AK.special.cache[1] or {}
local gleich
for _, x in ipairs(cache) do if x.key == "s:jahr:etappe:reihe" then gleich = x end end
check(gleich ~= nil and gleich.tasten == 2 and gleich.unter == "Etappe 2", "im Netz-Stand")
-- "Heute": eine neue Hofwirtschaft steht dort selbst, bei einer alten bleibt die Zeile der Auftragsketten
local function heuteZeile()
    for _, z in ipairs(AK.getHeute(1) or {}) do
        if z.key == "hof:ak:s:jahr:etappe:reihe" then return true end
    end
    return false
end
g_currentMission.hofMenu = g_currentMission.hofMenu or {api = 1}
g_currentMission.hofMenu.heute = g_currentMission.hofMenu.heute or {}
g_currentMission.hofMenu.heute.hwJahr = function() return {} end
check(not heuteZeile(), "neue Hofwirtschaft: nicht doppelt")
local lokalVorher = g_currentMission.hofBesonderesLokal
g_currentMission.hofBesonderesLokal = nil
check(heuteZeile(), "alte Hofwirtschaft: die Zeile auf Heute bleibt")
g_currentMission.hofBesonderesLokal = lokalVorher
return finish()

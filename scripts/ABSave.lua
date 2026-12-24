-- FS25_Auftragsketten - Auftragsbuch: Spielstand (auftragsbuch.xml, Version 2)
--
-- Das Wurzelelement heisst weiter "auftragsketten": AK.saveVehicles und AK.loadVehicles schreiben und lesen feste Pfade darunter.

local AK = Auftragsketten

AK.loadFailed = false   -- true: das Buch ist nicht sicher geladen, AKMain.lua speichert es dann nicht

---NOCH LEER: AK.book nach dir schreiben (Ordner des Spielstands). false = nicht geschrieben
function AK.saveBook(dir)
    return false
end

---NOCH LEER: AK.book aus dir lesen, sonst alte Datei umwandeln. false = Fehler; keine Datei ist kein Fehler
function AK.loadBook(dir)
    return true
end

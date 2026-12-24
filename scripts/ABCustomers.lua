-- FS25_Auftragsketten - Auftragsbuch: Kunden (Bauern der Karte, Verkaufsstellen), Ruf, Hof-Rollen

local AK = Auftragsketten

---NOCH LEER: Kunde eines Felds: key, Anzeigename
function AK.customerOfField(field)
    return "npc:UNKNOWN", AK.text("akb_customer_unknown")
end

---NOCH LEER: Angaben zu einem Kunden, auch beim Mitspieler. kind = "npc" oder "station"
function AK.getCustomer(key)
    return {key = key, kind = "npc", name = "", npcName = "", stationId = ""}
end

---NOCH LEER: Ruf-Punkte
function AK.getRep(farmId, key)
    return 0
end

---NOCH LEER: Stufe 1-4, Punkte bis zur naechsten Stufe (nil = hoechste Stufe)
function AK.getRepLevel(points)
    return 1, nil
end

---NOCH LEER: Zuschlag auf den Bonus in Prozentpunkten
function AK.getRepBonus(farmId, key)
    return 0
end

---NOCH LEER: zusaetzliche Monate Frist
function AK.getRepExtraMonths(farmId, key)
    return 0
end

---NOCH LEER: darf der Hof Vertraege dieser Groesse annehmen? Sonst false und die fehlenden Vertraege
function AK.canTakeTier(farmId, key, tier)
    return true, nil
end

---NOCH LEER: erlaubt die Hof-Rolle (FS25_ServerRules) diese Auftragsart? Ohne die Mod immer true
function AK.roleAllows(farmId, typeName)
    return true
end

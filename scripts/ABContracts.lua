-- FS25_Auftragsketten - Auftragsbuch: Vertraege (Zustaende, Aktionen, Summen, Bonus, Schliessen, alte Ketten)

local AK = Auftragsketten

---NOCH LEER: einziger Eingang fuer Wuensche der Spieler (nur Server). key = "c<id>", arg = Nummer des Schritts oder 0.
---Gibt ok, textKey, args zurueck (args: Liste, Werte wie bei AK.argText).
function AK.runBookAction(farmId, action, key, playerName, arg)
    return false, "akb_err_unknown", {}
end

---NOCH LEER: Knoepfe eines Vertrags fuer diesen Hof: Liste {id, arg, off, offArgs}, off = Textschluessel, warum grau.
---Laeuft bei Server und Mitspielern gleich.
function AK.getActions(c, farmId)
    return {}
end

---NOCH LEER: Geldsummen eines Vertrags fuer diesen Hof, nur aus den Daten gerechnet
function AK.calcSums(c, farmId)
    return {fixed = 0, optional = 0, bonus = 0, bonusPercent = 0, total = 0, lease = 0, paid = 0, open = 0}
end

---NOCH LEER: einzige Stelle, die einen Vertrag schliesst und Bonus oder Praemie zahlt (nur Server).
---Betrag = AK.calcSums(c, farmId).bonus, bei Lieferungen also das bonus aus handler.sums; bei shared verteilt ihn AK.splitBonus.
---Danach AK.callModules("onContractClosed", c, state) und c nach AK.book.history.
function AK.closeContract(c, state, reasonKey)
end

---NOCH LEER: einzige Stelle, die Geld bucht. false = Hof gibt es nicht mehr, nichts gezahlt.
function AK.pay(farmId, amount)
    return false
end

---NOCH LEER: war in diesen Monaten (beide mitgezaehlt) jemand vom Hof da?
function AK.farmWasOnline(farmId, fromMonth, toMonth)
    return true
end

---NOCH LEER: laufende Ketten einer Datei von Version 1 ins Buch uebernehmen, xml = offene Datei. Gibt die Anzahl zurueck.
function AK.loadV1(xml)
    return 0
end

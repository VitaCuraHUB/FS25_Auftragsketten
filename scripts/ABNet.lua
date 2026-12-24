-- FS25_Auftragsketten - Auftragsbuch: Stand, Wuensche, Antworten und Fristen zwischen Server und Mitspielern

local AK = Auftragsketten

---NOCH LEER: nur die gelieferte Menge hat sich geaendert (hoechstens einmal je Sekunde verschickt)
function AK.touchProgress(c)
end

---NOCH LEER: Wunsch des Spielers an diesem PC
function AK.sendBookAction(action, key, arg)
end

---NOCH LEER: Server: Frist eines Spiel-Auftrags an alle Mitspieler
function AK.sendDeadline(mission)
end

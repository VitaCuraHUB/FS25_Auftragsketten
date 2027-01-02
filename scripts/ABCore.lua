-- FS25_Auftragsketten - Auftragsbuch: gemeinsame Grundlage aller AB-Dateien
--
-- AK.book ist der ganze Stand des Buchs. Nur der Server aendert ihn, die Mitspieler bekommen eine Kopie.
-- Vertraege immer ueber AK.addContract anlegen, nach jeder Aenderung AK.touch(c) rufen und nur ueber
-- AK.closeContract schliessen.

local AK = Auftragsketten

---------------------------------------------------------------------------------------------------
-- Einstellungen
---------------------------------------------------------------------------------------------------

---Eigene Einstellungen eines Pakets, tbl = {name = Vorgabe} (Zahl, true/false oder Text). Beim Laden der Datei rufen.
---Eine Zahl ohne Nachkommastelle gilt als ganze Zahl; sind Nachkommastellen erlaubt: AK.FLOAT_KEYS[name] = true.
function AK.registerDefaults(tbl)
    local lists = {number = AK.NUMBER_KEYS, boolean = AK.BOOL_KEYS, string = AK.STRING_KEYS}
    local names = {}
    for name in pairs(tbl) do
        table.insert(names, name)
    end
    table.sort(names)
    for _, name in ipairs(names) do
        local v = tbl[name]
        if AK.DEFAULTS[name] ~= nil then
            AK.log("FEHLER: Einstellung %s ist doppelt angemeldet", name)
        else
            AK.DEFAULTS[name] = v
            table.insert(lists[type(v)], name)
            if type(v) == "number" and v ~= math.floor(v) then
                AK.FLOAT_KEYS[name] = true
            end
        end
    end
end

-- Aus heisst: keine Angebote dieser Art, Reiter und Zeilen fehlen, laufende Vertraege gehen normal zu Ende
AK.registerDefaults({
    bookCustomers = true,   -- Kunden und Ruf
    bookDelivery = true,    -- Liefervertraege
    bookShared = true       -- Vertraege fuer mehrere Hoefe
})

---------------------------------------------------------------------------------------------------
-- Haken ins Spiel
---------------------------------------------------------------------------------------------------

---func(self, superFunc, ...) ersetzt tbl[name]
function AK.hookOverwrite(tbl, name, func, label)
    if tbl ~= nil and tbl[name] ~= nil then
        tbl[name] = Utils.overwrittenFunction(tbl[name], func)
        return true
    end
    AK.log("Warnung: %s fehlt", label)
    return false
end

---func(self, ...) laeuft nach tbl[name]
function AK.hookAppend(tbl, name, func, label)
    if tbl ~= nil and tbl[name] ~= nil then
        tbl[name] = Utils.appendedFunction(tbl[name], func)
        return true
    end
    AK.log("Warnung: %s fehlt", label)
    return false
end

---------------------------------------------------------------------------------------------------
-- Module, Vertragsarten, Aktionen: jede Datei meldet sich beim Laden selbst an
---------------------------------------------------------------------------------------------------

AK.modules = {}         -- {name, mod} in der Reihenfolge der Anmeldung
AK.kindHandlers = {}    -- Vertragsart -> handler
AK.bookActions = {}     -- Aktion -> Funktion

local loggedErrors = {}

---mod: Tabelle mit Rueckrufen, alle freiwillig. AKMain.lua ruft sie.
---Server und Mitspieler:
---  onLoaded()                          Einstellungen und Buch sind geladen, die Auftraege des Spielstands noch nicht
---  onStartMission()                    Ladebildschirm ist zu, alle Menueseiten des Spiels sind da
---  onUpdate(dt), onSecond()            jedes Bild / jede echte Sekunde; am Server erst, wenn der Spielstand ganz da ist
---  onDeleteMap()                       vor dem Leeren des Buchs
---Nur Server:
---  onHour()                            jede Spielstunde
---  onMonth(monthNo, period)            genau einmal je Monat, nach dem Wachstum
---  onFarmDeleted(farmId)
---  onPlayerJoined(connection, farmId)  farmId 0 = noch in keinem Hof; nicht fuer den Gastgeber selbst
---  onContractClosed(c, state)          aus AK.closeContract
function AK.registerModule(name, mod)
    table.insert(AK.modules, {name = name, mod = mod})
end

---Ruft fnName in allen Modulen. Ein Fehler haelt die anderen nicht auf, derselbe Fehler steht nur einmal im Log.
function AK.callModules(fnName, ...)
    for _, m in ipairs(AK.modules) do
        local fn = m.mod[fnName]
        if fn ~= nil then
            local ok, err = pcall(fn, ...)
            if not ok then
                local text = string.format("%s.%s: %s", m.name, fnName, tostring(err))
                if not loggedErrors[text] then
                    loggedErrors[text] = true
                    AK.log("Fehler in %s", text)
                end
            end
        end
    end
end

---Vertragsart mit eigener Logik. handler: getActions(c, farmId), sums(c, farmId), onHour(c), onMonth(c)
function AK.registerKind(kind, handler)
    AK.kindHandlers[kind] = handler
end

---fn(farmId, c, arg, playerName) -> ok, textKey, args. Laeuft nur am Server, AK.runBookAction hat vorher geprueft,
---dass AK.getActions diese Aktion gerade erlaubt.
function AK.registerAction(id, fn)
    if AK.bookActions[id] ~= nil then
        AK.log("FEHLER: Aktion %s ist doppelt angemeldet", id)
    end
    AK.bookActions[id] = fn
end

---------------------------------------------------------------------------------------------------
-- Felder: Speichern und Netz laufen nur ueber diese Listen, in dieser Reihenfolge
---------------------------------------------------------------------------------------------------
--
-- name, typ, save (im Spielstand), net (an die Mitspieler), of, keys
--   typ   u8 u16 i32 f32 bool str | node = Auftrag des Spiels (NetworkUtil.writeNodeObject), kann nil sein
--         record = eine Tabelle nach AK.SCHEMA[of], kann nil sein | list = Liste solcher Tabellen
--   keys  das Feld ist eine Tabelle mit diesen Schluesseln, erst darin steht ein Wert vom Typ typ:
--         keys = {"u8", "str"} heisst feld[farmId][name]
-- Ausser node und record ist nie etwas nil: leer ist 0, "" oder false (AK.fillFields).

AK.KINDS = {"evening", "prep", "season", "grass", "multi", "delivery", "lot", "toll"}
AK.OFFER_RULES = 2      -- 1 = Lohn ab 0.9.1, 2 = Miete der Leihgeraete nach Groesse (0.10.1); aeltere Angebote verschwinden beim Laden
AK.GONE_FARM = 255      -- so eine Hofnummer vergibt das Spiel nie; die Nummer eines geloeschten Hofs bekommt der naechste neue

local S, N, NO = true, true, false

local function F(name, typ, save, net, of, keys)
    return {name = name, typ = typ, save = save, net = net, of = of, keys = keys}
end

AK.SCHEMA = {
    book = {
        F("contracts", "record", S, N, "contract", {"i32"}),        -- nach id
        F("nextId", "i32", S, NO),
        F("monthNo", "u16", S, N),                                  -- eigener Monatszaehler, +1 je Monatswechsel
        F("rep", "i32", S, N, nil, {"u8", "str"}),                  -- rep[farmId][customer] = Punkte
        F("sold", "record", S, NO, "sold", {"u8", "str"}),          -- sold[farmId][Name der Ware]
        F("farmSeen", "u16", S, NO, nil, {"u8"}),                   -- letzter Monat, in dem jemand vom Hof da war
        F("history", "list", S, N, "contract", {"u8"}),             -- geschlossene Vertraege je Hof, neueste zuerst
        F("market", "i32", S, N, nil, {"str"}),                     -- Marktbericht: market[Ware] = Prozent in diesem Jahr
        F("marketNext", "i32", S, N, nil, {"str"}),                 -- schon angekuendigt fuers naechste Jahr (Herbstsaat)
        F("marketSince", "u16", S, N),                              -- monthNo + 1 der letzten Ziehung, 0 = noch nie
        F("lotDrawn", "i32", S, NO, nil, {"str"}),                  -- wie oft eine Frucht schon ausgelost wurde
        F("tollTotal", "i32", S, N, nil, {"str"}),                  -- Fabriken der Karte: verarbeitete Liter je Gebaeude, alle Hoefe
        F("tollFarm", "i32", S, N, nil, {"u8", "str"}),             -- tollFarm[farmId][Gebaeude] = Liter
        F("rules", "u16", S, NO),                                   -- nach welchen Regeln die offenen Angebote stehen (AK.OFFER_RULES)
        F("done", "i32", S, NO, nil, {"u8", "str"}),                -- done[farmId][Ware oder "group:factory"] = Monat des letzten Abschlusses
        F("groups", "i32", S, NO, nil, {"u8", "str"}),              -- groups[farmId][Gruppe#Teil] = gezahlt; -1 offen, -2 verloren
        F("broken", "bool", NO, N)                                  -- der Spielstand des Buchs war nicht lesbar, alles ruht
    },
    contract = {
        F("id", "i32", S, N),
        F("rev", "u16", NO, N),                 -- zaehlt jede Aenderung
        F("kind", "str", S, N),                 -- AK.KINDS
        F("shared", "bool", S, N),              -- Vertrag fuer mehrere Hoefe
        F("state", "str", S, N),                -- offer active done ended missed cancelled
        F("farmId", "u8", S, N),                -- wer angenommen hat; 0 bei Angebot und bei shared
        F("forFarmId", "u8", S, N),             -- 0 = Angebot fuer alle
        F("customer", "str", S, N),             -- "npc:NAME" oder "station:uniqueId"
        F("customerName", "str", S, N),
        F("fruit", "str", S, N),                -- "WHEAT", "" = keine
        F("areaHa", "f32", S, N),
        F("tier", "str", S, N),                 -- small medium large
        F("payFactor", "f32", S, N),
        F("bonusPercent", "u8", S, N),
        F("bonus", "i32", S, N),                -- gezahlter Bonus
        F("bonusPaid", "bool", S, NO),          -- wird vor dem Zahlen gesetzt
        F("createdMonth", "u16", S, N),
        F("offerUntil", "u16", S, N),           -- Angebot gilt bis Ende dieses Monats
        F("acceptedMonth", "u16", S, N),
        F("acceptedBy", "str", S, N),
        F("closedMonth", "u16", S, N),
        F("closeReason", "str", S, N),          -- Textschluessel
        F("vehicle", "record", S, N, "vehicle"),
        F("heldMoney", "i32", S, NO),           -- zurueckgehaltener Lohn bei Fahrzeug-Vertraegen
        F("heldPaid", "bool", S, NO),           -- wird vor dem Zahlen gesetzt
        F("steps", "list", S, N, "step"),
        F("delivery", "record", S, N, "delivery"),
        F("parties", "list", S, N, "party"),
        F("lot", "record", S, N, "lot"),
        F("toll", "record", S, N, "toll"),
        -- Besondere Vertraege (Geschichten, Pakete, Gelegenheiten, Feld): leer = gewoehnlicher Vertrag
        F("group", "str", S, N),                -- zusammengehoerige Vertraege, je Ausgabe ein eigener Name
        F("chapter", "u8", S, N),               -- Kapitel oder Teil der Gruppe, 0 = keins
        F("revier", "str", S, N),               -- acker stall wald zusammen, "" = keine Marke
        F("groupBonus", "i32", S, N),           -- Bonus, wenn die Gruppe ganz fertig ist (zahlt, wer die Gruppe fuehrt)
        F("occasion", "str", S, N),             -- Gelegenheit, "" = keine
        F("bonusFix", "i32", S, N),             -- feste Praemie statt Prozenten, 0 = nach Ruf
        F("bonusCapShare", "f32", S, N),        -- Praemie hoechstens so viel Prozent des Warenwerts, 0 = kein Deckel
        F("notBefore", "u16", S, N),            -- Verkaeufe zaehlen erst ab diesem Monat (monthNo)
        F("once", "bool", S, N),                -- gibt es je Hof nur einmal
        F("months", "u8", S, N),                -- eigene Frist in Monaten, 0 = wie ueblich
        F("ownShop", "bool", S, N),             -- zaehlt Verkaeufe an den eigenen Verkaufsstellen des Hofs
        F("finalShare", "f32", S, N),           -- Schlusszahlung in Prozent (Feldvertraege)
        F("quality", "f32", S, N)               -- Guete (Anbauzusage)
    },
    step = {
        F("type", "str", S, N),                 -- Auftragsart des Spiels, "" = noch offen
        F("types", "str", S, N),                -- erlaubte Arten, mit Leerzeichen getrennt
        F("fieldId", "u16", S, N),
        F("group", "u8", S, N),                 -- gleiche Gruppe = gleichzeitig moeglich
        F("optional", "bool", S, N),
        F("state", "str", S, N),                -- pending ready queued running finished paid skipped missed failed
        F("pay", "i32", S, N),                  -- fester Lohn
        F("farmId", "u8", S, N),                -- wer den Schritt macht; AK.GONE_FARM = der Hof wurde geloescht
        F("by", "str", S, N),                   -- Spieler, der gestartet hat
        F("readyMonth", "u16", S, N),
        F("dueMonth", "u16", S, N),
        F("useLease", "bool", S, N),
        F("leaseSize", "str", S, N),            -- small medium large
        F("leaseVariant", "str", S, N),         -- "GRAIN", "" = Art ohne Varianten
        F("leaseGroup", "u8", S, N),            -- Nummer des Geraetesatzes, 0 = keiner
        F("leaseCount", "u8", S, N),
        F("leaseCost", "i32", S, N),
        F("leaseFiles", "str", S, NO),          -- Dateinamen mit ; getrennt
        F("extra", "i32", S, N),                -- was das Spiel beim Abrechnen noch abzog (fehlende Ware, minus) oder erstattete (Saatgut, plus)
        F("uniqueId", "str", S, NO),            -- uniqueId des Spiel-Auftrags
        F("mission", "node", NO, N),            -- beim Mitspieler evtl. erst spaeter da
        F("note", "str", S, N),                 -- Textschluessel "geht gerade nicht, weil"
        F("fruit", "str", S, N)                 -- was dieser Schritt erntet oder saet, "" = keine Frucht oder noch offen
    },
    delivery = {
        F("stationId", "str", S, N),            -- uniqueId des Gebaeudes; der Mitspieler kennt sie nur bei Gebaeuden der Karte
        F("x", "f32", S, N),                    -- wo es steht
        F("z", "f32", S, N),
        F("fillType", "str", S, N),             -- "FLOUR"
        F("liters", "i32", S, N),
        F("delivered", "f32", S, N),
        F("price", "f32", S, N),                -- Preis je Liter am Tag des Angebots
        F("premiumPercent", "u8", S, N),
        F("premium", "i32", S, N),
        F("dueMonth", "u16", S, N),
        F("harvest", "bool", NO, N),            -- hier laeuft gerade ein Ernteauftrag mit dieser Ware: er bekommt jede Ladung zuerst
        F("wareGroup", "str", S, N),            -- field farm factory wood stone, "" = Altbestand, wie field
        F("special", "bool", S, N)              -- ueber AK.delivery.makeOffer angelegt: eigene Plaetze, eigene Zaehlung
    },
    lot = {                                     -- Los: Festpreis fuer eine ausgeloste Frucht
        F("fillType", "str", S, N),
        F("price", "f32", S, N),                -- Festpreis je Liter
        F("percent", "u8", S, N),               -- so viel ueber dem besten Monat des Jahres
        F("liters", "i32", S, N),               -- 0 beim Angebot: die Menge haengt am Hof
        F("delivered", "f32", S, N),
        F("topUp", "i32", S, N),                -- schon gezahlter Aufschlag
        F("draw", "u16", S, N),                 -- Monat der Ziehung
        F("sowFrom", "u16", S, N),
        F("sowTo", "u16", S, N),
        F("harvest", "u16", S, N),              -- ab hier ist die Ernte reif
        F("dueMonth", "u16", S, N)              -- letzter Monat, in dem der Festpreis gilt
    },
    toll = {                                    -- Fabriken der Karte: Angebot je Betrieb oder Auftrag eines Hofs
        F("stationId", "str", S, N),            -- uniqueId des Gebaeudes
        F("name", "str", S, N),
        F("x", "f32", S, N),
        F("z", "f32", S, N),
        F("products", "list", S, N, "tollProduct"),     -- beim Auftrag genau eines
        F("liters", "i32", S, N),               -- noch bestellt
        F("delivered", "f32", S, N),            -- abgekippt, noch nicht verarbeitet
        F("done", "i32", S, N),                 -- verarbeitet
        F("paid", "i32", S, N),                 -- dafuer gezahlt
        F("dueMonth", "u16", S, N),             -- ab diesem Monatswechsel wird zum ersten Mal verarbeitet
        F("closing", "bool", S, N)              -- gekuendigt: das Gelieferte wird noch verarbeitet
    },
    tollProduct = {
        F("input", "str", S, N),                -- Hauptzutat, die der Hof bringt
        F("output", "str", S, N),               -- wertvollstes Produkt
        F("parts", "list", S, N, "tollPart")
    },
    tollPart = {
        F("fillType", "str", S, N),
        F("ratio", "f32", S, N)                 -- je Liter Hauptzutat: > 0 Produkt, < 0 Nebenzutat, die der Betrieb stellt
    },
    party = {
        F("farmId", "u8", S, N),
        F("amount", "f32", S, N),               -- Liter oder Hektar
        F("pay", "i32", S, N),
        F("share", "i32", S, N),                -- ausgezahlter Anteil
        F("joinedBy", "str", S, N)
    },
    vehicle = {
        F("xml", "str", S, N),
        F("name", "str", S, N),
        F("price", "i32", S, N),
        F("kind", "str", S, N),
        F("choice", "u8", S, N)                 -- am Ende: 0 Maschine (auch alte Staende), 1 Wahl offen, 2 Geld
    },
    sold = {                                    -- verkaufte Liter: dieser Monat, letzter, vorletzter
        F("month0", "f32", S, NO),
        F("month1", "f32", S, NO),
        F("month2", "f32", S, NO)
    }
}

local EMPTY = {u8 = 0, u16 = 0, i32 = 0, f32 = 0, bool = false, str = ""}

---Fehlende Felder nach AK.SCHEMA[schemaName] mit dem leeren Wert fuellen, auch in Unterlisten. Gibt t zurueck.
function AK.fillFields(t, schemaName)
    for _, f in ipairs(AK.SCHEMA[schemaName]) do
        local v = t[f.name]
        if f.keys ~= nil then
            t[f.name] = v or {}
        elseif f.typ == "list" then
            t[f.name] = v or {}
            for _, sub in ipairs(t[f.name]) do
                AK.fillFields(sub, f.of)
            end
        elseif f.typ == "record" then
            if v ~= nil then
                AK.fillFields(v, f.of)
            end
        elseif v == nil then
            t[f.name] = EMPTY[f.typ]
        end
    end
    return t
end

---------------------------------------------------------------------------------------------------
-- Das Buch
---------------------------------------------------------------------------------------------------

---leeres Buch. AK.book wird beim Laden und beim Kartenwechsel ersetzt: nie in einer lokalen Variable merken.
function AK.newBook()
    local book = AK.fillFields({}, "book")
    book.nextId = 1
    book.rules = AK.OFFER_RULES
    book.order = {}     -- ids in Anlage-Reihenfolge; ergibt sich beim Lesen aus der Reihenfolge der Vertraege
    return book
end

AK.book = AK.newBook()

function AK.getContract(id)
    return AK.book.contracts[id]
end

---Server: Vertrag aufnehmen. Fehlende Felder werden ergaenzt, createdMonth ist sonst der laufende Monat. Gibt die id zurueck.
function AK.addContract(c)
    local book = AK.book
    c.id = book.nextId
    book.nextId = book.nextId + 1
    c.createdMonth = c.createdMonth or book.monthNo
    AK.fillFields(c, "contract")
    book.contracts[c.id] = c
    table.insert(book.order, c.id)
    AK.touch(c)
    return c.id
end

---Server: der Vertrag hat sich geaendert, der neue Stand geht an alle
function AK.touch(c)
    c.rev = (c.rev or 0) % 65535 + 1
    AK.markDirty()
end

---------------------------------------------------------------------------------------------------
-- Gruppen: mehrere Vertraege, die zusammengehoeren
---------------------------------------------------------------------------------------------------

---Teil einer Gruppe: Kapitel, sonst der Vertrag selbst
local function partKey(c)
    return c.group .. "#" .. (c.chapter > 0 and c.chapter or "c" .. c.id)
end

---Server: Stand eines Teils merken; value = gezahlt, -1 offen, -2 verloren
function AK.setGroupPart(farmId, c, value)
    if c.group == "" then
        return
    end
    local groups = AK.book.groups
    groups[farmId] = groups[farmId] or {}
    groups[farmId][partKey(c)] = value
end

---Server: true, wenn jeder Vertrag der Gruppe erfuellt ist und keiner mehr offen steht; dazu die Summe der erfuellten.
---Teile, die noch nicht angelegt sind, kennt das Buch nicht: den Gruppenbonus setzt, wer die Gruppe fuehrt.
function AK.groupDone(farmId, group)
    local open = false
    for _, c in pairs(AK.book.contracts) do
        if c.group == group and group ~= "" and (c.farmId == farmId or c.forFarmId == farmId) then
            open = true
        end
    end
    local count, sum, prefix = 0, 0, group .. "#"
    for key, value in pairs(AK.book.groups[farmId] or {}) do
        if string.sub(key, 1, #prefix) == prefix then
            if value < 0 then
                open = true
            else
                count, sum = count + 1, sum + value
            end
        end
    end
    return not open and count > 0, sum
end

AK.registerModule("gruppen", {
    onContractClosed = function(c, state)
        -- ein geloeschter Hof: sein Gruppenstand ist schon weg und bleibt es
        if c.group == "" or c.shared or c.closeReason == "akb_reason_farm" then
            return
        end
        local value = -2
        if state == "done" then
            value = c.bonus
            for _, st in ipairs(c.steps) do
                if st.state == "paid" then
                    value = value + st.pay
                end
            end
        end
        AK.setGroupPart(c.farmId, c, value)
    end,
    onFarmDeleted = function(farmId)
        AK.book.groups[farmId] = nil
    end
})

---------------------------------------------------------------------------------------------------
-- Werte in Meldungen
---------------------------------------------------------------------------------------------------

---Nur "!<Vorsatz>_..." ist ein Schluessel: ein Herden- oder Spielername wie "!Rudi" bleibt, wie er ist
function AK.isModText(v)
    return string.match(v, "^!%a+_[%w_]") ~= nil
end

---"!schluessel|Wert|Wert": Text einer anderen Mod, g_currentMission.hofText[<Teil vor dem ersten _>](schluessel, ...).
---translate uebersetzt die Werte wie bei "@". Fehlt die Funktion, bleibt der Schluessel stehen.
function AK.modText(rest, translate)
    local key, values = nil, {}
    for part in string.gmatch(rest, "[^|]+") do
        if key == nil then
            key = part
        else
            table.insert(values, translate(part))
        end
    end
    key = key or ""
    local ok, text = pcall(function()
        return g_currentMission.hofText[string.match(key, "^([^_]+)_")](key, unpack(values))
    end)
    if ok and type(text) == "string" then
        return text
    end
    return key
end

---Der Server verschickt Werte sprachneutral (args von Aktionen, offArgs, AK.notifyFarm), uebersetzt wird beim Spieler:
---"@schluessel" = Text der Mod, "@schluessel|Wert|Wert" = Text mit Werten, "!schluessel|Wert" = Text einer anderen Mod
---(AK.modText), "$12000" = Geldbetrag, sonst wie es ist.
function AK.argText(v)
    v = tostring(v)
    local rest = string.sub(v, 2)
    if string.sub(v, 1, 1) == "$" and tonumber(rest) ~= nil then
        return AK.formatMoney(tonumber(rest))
    elseif string.sub(v, 1, 1) == "@" then
        local key, values = nil, {}
        for part in string.gmatch(rest, "[^|]+") do
            if key == nil then
                key = part
            else
                table.insert(values, AK.argText(part))
            end
        end
        return AK.text(key or "", unpack(values))
    elseif AK.isModText(v) then
        return AK.modText(rest, AK.argText)
    elseif string.sub(v, 1, 1) == "^" then
        -- vorgegebener Herdenname: "^<Schluessel der Art>:<Nummer>"
        local kind, number = string.match(rest, "^([%w_]+):(%d+)$")
        if kind ~= nil then
            return AK.text(kind, AK.text("ak_hm_herd_name_" .. number))
        end
    elseif string.sub(v, 1, 1) == "&" and g_fruitTypeManager ~= nil then
        -- Name einer Frucht: "&CANOLA"
        local desc = g_fruitTypeManager:getFruitTypeByName(rest)
        if desc ~= nil then
            return desc.fillType ~= nil and desc.fillType.title or rest
        end
    end
    return v
end

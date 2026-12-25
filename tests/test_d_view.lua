-- Zeilenaufbau der Seite ohne Oberflaeche: Umbruch, Zeilenarten, Signatur
local AK, V = Auftragsketten, AKBookView
local check, finish = T.suite()

local function chars(text) return select(2, string.gsub(text, "[^\128-\191]", "")) end

-- Umbruch
check(#V.wrap("kurz", "text") == 1 and V.wrap("kurz", "text")[1] == "kurz", "kurzer Text bleibt eine Zeile")
check(#V.wrap("", "text") == 1 and #V.wrap(nil, "text") == 1, "leerer Text ist eine leere Zeile")
local long = string.rep("Wort ", 60)
local lines = V.wrap(long, "text")
local allFit = true
for _, line in ipairs(lines) do allFit = allFit and V.fits(line, "text") end
check(#lines > 1 and allFit, "langer Text: jede Zeile passt")
check(table.concat(lines, " ") .. " " == long, "beim Umbruch geht kein Wort verloren")
lines = V.wrap("eins\n\nzwei\n", "text")
check(#lines == 3 and lines[1] == "eins" and lines[2] == "" and lines[3] == "zwei", "Zeilenwechsel und Leerzeile bleiben")
local umlauts = string.rep("\195\164", 80)
lines = V.wrap(umlauts, "customer")
local whole = true
for _, line in ipairs(lines) do whole = whole and #line % 2 == 0 and V.fits(line, "customer") end
check(#lines > 1 and whole and table.concat(lines) == umlauts, "zu langes Wort: getrennt, nie mitten im Umlaut")
check(V.firstFit("title", "Kurz", "K") == "Kurz", "firstFit: der erste passt")
check(V.firstFit("title", string.rep("lang ", 20), "Kurz") == "Kurz", "firstFit: der zweite passt")
check(V.firstFit("title", string.rep("lang ", 20)) == "lang lang lang lang", "firstFit: sonst am Wort gekuerzt")
check(string.match(V.firstFit("title", string.rep("lang, ", 20)), "^lang, .*lang$") ~= nil, "firstFit: kein haengendes Komma, " .. V.firstFit("title", string.rep("lang, ", 20)))
check(V.fits("ABCDEFGHIJKLMNOPQRSTUVWXYZABCDEFGHIJKLMNOPQRSTUVWX", "head") == V.fits("abcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwx", "head"),
    "Grossbuchstaben-Spalte misst gross")

-- mit der Messfunktion des Spiels
getTextWidth = function(size, text) return size * chars(text) * 0.5 end
local boldCalls = {}
setTextBold = function(bold) table.insert(boldCalls, bold) end
g_pixelSizeScaledX, g_pixelSizeScaledY = 0.5, 0.25
check(V.textWidth("abcd", 10, true) == 10 and boldCalls[1] == true and boldCalls[2] == false, "Messung des Spiels, fett danach wieder aus")
getTextWidth, setTextBold, g_pixelSizeScaledX, g_pixelSizeScaledY = nil, nil, nil, nil

-- Zeilenarten
local function kinds(rows, actions)
    local list = {}
    for _, r in ipairs(V.displayRows({rows = rows, actions = actions})) do table.insert(list, V.cellOf(r)) end
    return table.concat(list, " ")
end
check(kinds({}) == "", "leerer Eintrag: keine Zeile")
check(kinds({{kind = "row", c1 = "a", c2 = "b"}, {kind = "row", c1 = "a", c2 = "b"}}) == "row row", "Zeilen stehen dicht")
check(kinds({{kind = "row", c1 = "a", c2 = string.rep("Wort ", 25)}}) == "rowSlim rowSlim row", "umgebrochene Zeile: Teilzeilen sind niedrig")
check(kinds({{kind = "row", c1 = "a"}, {kind = "text", c1 = "t"}, {kind = "row", c1 = "a"}}) == "row air text air row", "Luft zwischen Text und Tabelle")
check(kinds({{kind = "gap"}, {kind = "text", c1 = "t"}, {kind = "gap"}, {kind = "gap"}, {kind = "head", c1 = "h"}, {kind = "gap"}})
    == "text gap head", "nie zwei Luecken, keine am Anfang oder Ende")
check(kinds({{kind = "head", c1 = "h", c3 = "x"}, {kind = "total", c1 = "s", c3 = "1"}}) == "head total", "Kopf und Summe")
local rows = V.displayRows({rows = {{kind = "step", c1 = "Arbeit", c2 = string.rep("Stand ", 8), c3 = "9 EUR"}}})
check(rows[1].slim and not rows[1].line and rows[1].c3 == "9 EUR" and rows[2].c3 == "" and rows[2].line, "Linie nur unter der letzten Teilzeile")

-- Geraete: 7 Bilder und viele Namen
local images = {"1", "2", "3", "4", "5", "6", "7"}
rows = V.displayRows({rows = {{kind = "gear", c1 = "1. Ernten", c3 = "5 EUR", images = images, names = string.rep("Hersteller Modell 700, ", 14)}}})
check(#rows == 3 and rows[1].kind == "gear" and rows[1].c1 == "1. Ernten" and rows[2].c1 == "" and rows[2].c3 == "", "viele Geraete: mehrere Zeilen, Titel einmal")
check(rows[1].images[5] == "5" and rows[2].images[1] == "6" and rows[2].images[2] == "7" and rows[2].images[3] == nil and next(rows[3].images) == nil,
    "Bilder laufen in der naechsten Zeile weiter")
check(rows[1].names[3] ~= nil and rows[2].names[1] ~= nil and rows[3].line and not rows[1].line, "Namen laufen weiter, eine Linie am Ende")
local names = {}
for _, r in ipairs(rows) do for i = 1, 3 do table.insert(names, r.names[i]) end end
check(select(2, string.gsub(table.concat(names, " "), "Hersteller", "")) == 14, "kein Geraet fehlt")
check(#V.displayRows({rows = {{kind = "gear", c1 = "a", images = {}, names = ""}}}) == 1, "Satz ohne Bilder: eine Zeile")

-- Gruende der grauen Knoepfe
local off = {{id = "start", text = "Starten", off = "Zu spaet."}, {id = "startLease", text = "Leihen", off = "Zu spaet."}, {id = "cancel", text = "Weg"}}
rows = V.displayRows({rows = {{kind = "row", c1 = "a"}}, actions = off})
check(#rows == 3 and rows[3].color == "dim" and rows[1].c1 == "a", "laufender Vertrag: der Grund bleibt unten und leise")
rows = V.displayRows({rows = {{kind = "row", c1 = "a"}}, actions = off, reasonsOnTop = true})
check(#rows == 3 and rows[1].c1 == AK.text("akb_button_off", "Starten, Leihen", "Zu spaet.") and rows[1].color == "warn", "ein Grund fuer zwei Knoepfe: eine Zeile, ganz oben")
check(#V.displayRows({rows = {{kind = "row", c1 = "a"}}, actions = off, statusReason = "Zu spaet."}) == 1, "steht der Grund in der Statuszeile: nicht noch einmal")
off[2].off = "Anderer Grund."
check(#V.displayRows({rows = {}, actions = off}) == 2, "zwei Gruende: zwei Zeilen")

check(V.cellOf(nil) == "text", "Zeile 0 und leere Liste haben eine gueltige Zelle")

-- Signatur
local function entry() return {key = "c1", title = "A", rows = {{kind = "gear", c1 = "x", images = {"1"}, names = "n"}},
    actions = {{id = "start", text = "S", options = {{arg = 1, text = "o", confirm = "k"}}}}} end
local base = V.signature({entry()})
check(base == V.signature({entry()}), "gleicher Inhalt, gleiche Signatur")
for name, change in pairs({
    title = function(e) e.title = "B" end, status = function(e) e.status = "x" end, image = function(e) e.image = "x" end,
    row = function(e) e.rows[1].c1 = "y" end, names = function(e) e.rows[1].names = "m" end, images = function(e) e.rows[1].images[2] = "2" end,
    off = function(e) e.actions[1].off = "x" end, confirm = function(e) e.actions[1].options[1].confirm = "z" end,
    durationColor = function(e) e.durationColor = "warn" end}) do
    local e = entry()
    change(e)
    check(V.signature({e}) ~= base, "Signatur merkt: " .. name)
end
return finish()

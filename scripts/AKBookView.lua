-- FS25_Auftragsketten - Menueseite "Auftragsbuch": Zeilenaufbau ohne Oberflaeche
--
-- Die Listen des Spiels zeigen je Zelle genau eine Textzeile mit fester Hoehe und kuerzen zu lange Texte. Darum wird
-- hier umgebrochen. Alle Breiten in Pixeln bei 1920 x 1080, passend zu gui/AKBookFrame.xml.

local AK = Auftragsketten
AKBookView = {}
local V = AKBookView

-- Breite, Schriftgroesse, fett, Grossbuchstaben: die Zellen der Seite abzueglich eines kleinen Rands
V.WIDTH = {
    text = {925, 17}, head = {700, 17, true, true}, standLabel = {175, 17}, standValue = {525, 18}, standState = {215, 18},
    label = {400, 17}, value = {510, 18}, state = {290, 18}, money = {200, 18}, long = {710, 17},
    gearLabel = {280, 17, true}, gearMoney = {160, 18}, gearName = {455, 16}, totalLabel = {595, 20, true},
    title = {242, 18, true}, sum = {124, 18, true}, customer = {182, 16, true}, duration = {186, 16, true},
    heading = {840, 28, true, true}, status = {840, 18}
}
V.GEAR_IMAGES = 5       -- Bilder je Geraetezeile
V.GEAR_NAMES = 3        -- Textzeilen mit Geraetenamen je Geraetezeile

---Breite eines Texts in Pixeln; ohne die Funktion des Spiels (Tests) eine vorsichtige Schaetzung
function V.textWidth(text, size, bold)
    if type(getTextWidth) == "function" and g_pixelSizeScaledX ~= nil and g_pixelSizeScaledY ~= nil then
        setTextBold(bold == true)
        local width = getTextWidth(size * g_pixelSizeScaledY, text) / g_pixelSizeScaledX
        setTextBold(false)
        return width
    end
    local _, chars = string.gsub(text, "[^\128-\191]", "")
    return chars * size * (bold and 0.64 or 0.55)
end

function V.fits(text, column)
    local w = V.WIDTH[column]
    if w[4] then
        text = utf8ToUpper ~= nil and utf8ToUpper(text) or string.upper(text)
    end
    return V.textWidth(text, w[2], w[3]) <= w[1]
end

-- zu langes Wort: zwischen zwei Buchstaben trennen, nie mitten in einem Umlaut
local function splitWord(word, column, lines)
    local piece = ""
    for char in string.gmatch(word, "[%z\1-\127\194-\244][\128-\191]*") do
        if piece ~= "" and not V.fits(piece .. char, column) then
            table.insert(lines, piece)
            piece = char
        else
            piece = piece .. char
        end
    end
    return piece
end

---bricht an Leerzeichen um, "\n" bleibt ein Zeilenwechsel
function V.wrap(text, column)
    local lines = {}
    for paragraph in string.gmatch(tostring(text or "") .. "\n", "(.-)\n") do
        local line = ""
        for word in string.gmatch(paragraph, "%S+") do
            local try = line == "" and word or (line .. " " .. word)
            if V.fits(try, column) then
                line = try
            else
                if line ~= "" then
                    table.insert(lines, line)
                end
                line = V.fits(word, column) and word or splitWord(word, column, lines)
            end
        end
        table.insert(lines, line)
    end
    while #lines > 1 and lines[#lines] == "" do
        table.remove(lines)
    end
    return lines
end

---Text fuer eine Zelle, die nicht umbricht: der erste von mehreren Vorschlaegen, der hineinpasst, sonst der Anfang des letzten
function V.firstFit(column, ...)
    local last = ""
    for _, text in ipairs({...}) do
        if V.fits(text, column) then
            return text
        end
        last = text
    end
    return (string.gsub(V.wrap(last, column)[1], "[,;:]$", ""))      -- abgeschnittene Aufzaehlung: kein haengendes Komma
end

local COLUMNS = {
    row = {"label", "value"},
    stand = {"standLabel", "standValue", "standState"},
    step = {"label", "state", "money"},
    amount = {"long", nil, "money"}
}

---Zeilen eines Eintrags -> Zeilen der Detailliste {kind, c1, c2, c3, color, line, slim, images, names}
---Zeilenarten im Eintrag: text | head | row (Name, Wert) | step (Arbeit, Stand, Lohn) | amount (Text, Betrag)
---  | gear (Arbeit, Miete, images, names) | total (Text, Betrag) | gap
function V.displayRows(entry)
    local out = {}
    local function put(kind, c1, c2, c3, color, line)
        local r = {kind = kind, c1 = c1 or "", c2 = c2 or "", c3 = c3 or "", color = color, line = line == true}
        table.insert(out, r)
        return r
    end
    local function gap()
        if #out > 0 and out[#out].kind ~= "gap" then
            put("gap")
        end
    end
    -- ein Text klebt nicht an der Linie darueber, eine Tabelle nicht am Text darueber
    local function air(kind)
        local before = out[#out]
        if before ~= nil and ((kind == "text" and before.line) or (kind ~= "text" and before.kind == "text")) then
            put("air")
        end
    end
    local function putText(text, color)
        for _, line in ipairs(V.wrap(text, "text")) do
            if line == "" then
                gap()
            else
                air("text")
                put("text", line, "", "", color)
            end
        end
    end
    local function putGear(r)
        local images = r.images or {}
        local names = V.wrap(r.names, "gearName")
        local count = math.max(1, math.ceil(#images / V.GEAR_IMAGES), math.ceil(#names / V.GEAR_NAMES))
        air("gear")
        for i = 1, count do
            local line = put("gear", i == 1 and V.firstFit("gearLabel", r.c1) or "", "", i == 1 and r.c3 or "", nil, i == count)
            line.images, line.names = {}, {}
            for n = 1, V.GEAR_IMAGES do
                line.images[n] = images[(i - 1) * V.GEAR_IMAGES + n]
            end
            for n = 1, V.GEAR_NAMES do
                line.names[n] = names[(i - 1) * V.GEAR_NAMES + n]
            end
        end
    end
    -- graue Knoepfe: einmal sagen, warum; was schon in der Statuszeile steht, nicht noch einmal.
    -- Beim Angebot (reasonsOnTop) ganz oben und auffaellig, sonst ist es meist normales Warten: unten und leise.
    local reasons, names = {}, {}
    for _, a in ipairs(entry.actions or {}) do
        if a.off ~= nil and a.off ~= entry.statusReason then
            if names[a.off] == nil then
                table.insert(reasons, a.off)
                names[a.off] = {}
            end
            table.insert(names[a.off], a.text)
        end
    end
    local function putReasons(color)
        for _, reason in ipairs(reasons) do
            putText(AK.text("akb_button_off", table.concat(names[reason], ", "), reason), color)
        end
    end
    if entry.reasonsOnTop and #reasons > 0 then
        putReasons("warn")
        gap()
    end
    for _, r in ipairs(entry.rows or {}) do
        if r.kind == "gap" then
            gap()
        elseif r.kind == "head" then
            gap()
            for _, line in ipairs(V.wrap(r.c1, "head")) do
                put("head", line, "", "", nil, true)
            end
            out[#out].c3 = r.c3 or ""
        elseif r.kind == "gear" then
            putGear(r)
        elseif r.kind == "total" then
            put("total", V.firstFit("totalLabel", r.c1), "", r.c3, r.color, true)
        elseif COLUMNS[r.kind] ~= nil then
            local widths, parts, n = COLUMNS[r.kind], {}, 1
            for i, v in ipairs({r.c1 or "", r.c2 or "", r.c3 or ""}) do
                parts[i] = (v ~= "" and widths[i] ~= nil) and V.wrap(v, widths[i]) or {}
                n = math.max(n, #parts[i])
            end
            air(r.kind)
            for i = 1, n do
                put(r.kind, parts[1][i], parts[2][i], parts[3][i], r.color, i == n).slim = i < n
            end
        else
            putText(r.c1, r.color)
        end
    end
    if not entry.reasonsOnTop and #reasons > 0 then
        gap()
        putReasons("dim")
    end
    while #out > 0 and out[#out].kind == "gap" do
        table.remove(out)
    end
    return out
end

---Zellenart einer Zeile. Das Spiel fragt auch fuer Zeile 0 und fuer die leere Liste, darum immer ein gueltiger Name.
function V.cellOf(line)
    if line == nil then
        return "text"
    end
    return line.slim and (line.kind .. "Slim") or line.kind
end

---alles, was man sieht oder druecken kann, als ein Text: gleicher Text = nichts neu zu zeichnen
function V.signature(entries)
    local parts = {}
    local function add(v)
        table.insert(parts, tostring(v))
    end
    for _, e in ipairs(entries) do
        for _, name in ipairs({"key", "header", "title", "listTitle", "sum", "moneyLine", "customer", "duration", "durationColor", "image", "status",
            "statusColor"}) do
            add(e[name])
        end
        for _, r in ipairs(e.rows or {}) do
            add(r.kind) add(r.c1) add(r.c2) add(r.c3) add(r.color) add(r.names)
            for _, image in ipairs(r.images or {}) do
                add(image)
            end
        end
        for _, a in ipairs(e.actions or {}) do
            add(a.id) add(a.text) add(a.off)
            for _, option in ipairs(a.options or {}) do
                add(option.arg) add(option.id) add(option.text) add(option.confirm)
                for _, sub in ipairs(option.options or {}) do
                    add(sub.arg) add(sub.text)
                end
            end
        end
        if e.marks ~= nil then
            add(table.concat(e.marks.fields, ","))
            for _, place in ipairs(e.marks.places) do
                add(place.name) add(place.stationId)
            end
        end
        add("\2")
    end
    return table.concat(parts, "\1")
end

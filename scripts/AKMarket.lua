-- FS25_Auftragsketten - Markt (Marktbericht und Festpreise) auf der Seite "Unser Hof" von FS25_ServerRules
--
-- ServerRules liest g_currentMission.srBoardTabs und zeigt je Eintrag der Tabelle einen Reiter:
--   title    Name des Reiters
--   entries  function(farmId) -> {{header = true, title} | {key, title, status, color, rows, buttons = {{id, text, disabled, run}}}}
-- Die Seite sagt mit srExtraApi, dass sie das kann. Ohne sie zeigt das Auftragsbuch selbst den Reiter Markt (AKBookMenu.lua).
-- Die Reihenfolge, in der beide Mods laden, ist egal: gefragt wird erst, wenn eine Seite offen ist.

local AK = Auftragsketten
AKMarket = {}
local K = AKMarket
local T = AK.text

local function hofPage()
    local page = g_inGameMenu ~= nil and g_inGameMenu.srBoardFrame or nil
    return page ~= nil and page.srExtraApi ~= nil and page or nil
end

function K.hasHofPage()
    return hofPage() ~= nil
end

local function isWaiting()
    return K.pending ~= nil and g_time < K.pending
end

local function refresh()
    local page = hofPage()
    if page ~= nil and page.srExtraChanged ~= nil then
        local ok, err = pcall(page.srExtraChanged, page)
        if not ok then
            AK.log("Markt: %s", tostring(err))
        end
    end
end

local function send(e, a, option, farmId)
    -- waehrend der Frage den Hof gewechselt: die Antwort galt dem alten Hof
    if g_currentMission:getFarmId() ~= farmId then
        return
    end
    K.pending = g_time + AKBookMenu.WAIT_MS
    AK.sendBookAction(a.id, e.key, option.arg)
    refresh()
end

local function press(e, a)
    local farmId, option = g_currentMission:getFarmId(), a.options[1]
    if a.off ~= nil or isWaiting() or option == nil then
        return
    end
    if option.confirm == nil then
        send(e, a, option, farmId)
        return
    end
    YesNoDialog.show(function(yes)
        if yes then
            send(e, a, option, farmId)
        end
    end, nil, option.confirm, a.text)
end

---Zeile des Auftragsbuchs -> Zeile der Seite "Unser Hof"
local function toRow(r)
    if r.kind == "text" then
        return {"text", r.c1, "", "", r.color}
    elseif r.kind == "head" then
        return {"header", r.c1, "", r.c3 or ""}
    elseif r.kind == "gap" then
        return {"text", ""}
    elseif r.kind == "row" then
        return {"row", r.c1, r.c2, "", r.color}
    end
    return {"row", r.c1, r.c3, "", r.color}        -- total und amount: Text und Betrag
end

function K.entries(farmId)
    local list = {}
    for _, e in ipairs(AK.getBookEntries("market", farmId)) do
        if e.header then
            table.insert(list, {header = true, title = e.title})
        else
            local out = {key = e.key, title = e.title, status = e.short or e.status, color = e.statusColor,
                rows = {}, buttons = {}}
            for _, r in ipairs(e.rows) do
                table.insert(out.rows, toRow(r))
            end
            for _, a in ipairs(e.actions) do
                if a.off ~= nil then
                    if a.id == "cancel" then       -- der Stand des laufenden bleibt stehen
                        table.insert(out.rows, 1, {"text", a.off, "", "", "warn"})
                    else
                        out.status, out.color = a.off, "warn"       -- warum der Knopf grau ist, steht oben
                    end
                end
                table.insert(out.buttons, {id = a.id, text = a.text, disabled = a.off ~= nil or isWaiting(), run = function()
                    press(e, a)
                end})
            end
            table.insert(list, out)
        end
    end
    return list
end

---ein neuer Stand ist da
function K.onDataChanged()
    refresh()
end

---Antwort des Servers. true = sie wurde auf der offenen Seite "Unser Hof" gezeigt: Meldungen des Spiels sind hinter dem Menue unsichtbar.
function K.onResult(text)
    local asked = K.pending ~= nil
    K.pending = nil
    local page = hofPage()
    if not asked or page == nil or page.srExtraShown == nil or not page:srExtraShown() then
        return false
    end
    InfoDialog.show(text)
    refresh()
    return true
end

function K.register()
    if g_dedicatedServer ~= nil or g_currentMission == nil then
        return
    end
    K.pending = nil
    g_currentMission.srBoardTabs = g_currentMission.srBoardTabs or {}
    g_currentMission.srBoardTabs.auftragsMarkt = {title = T("akb_tab_market"), entries = K.entries}
end

AK.registerModule("markt", {onStartMission = K.register})

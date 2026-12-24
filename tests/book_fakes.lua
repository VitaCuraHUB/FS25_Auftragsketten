-- Helfer fuer die Tests der Menueseite. Gerechnet wird mit der echten Mod, nur zwei Dinge sind ersetzt:
--   F.sent                          Wuensche, die die Seite geschickt haette: {Aktion, Schluessel, Nummer}
--   F.off[id] oder F.off[id .. arg] = {Schluessel, Werte}    macht einen Knopf grau

local AK = Auftragsketten
local F = {sent = {}, off = {}}

function AK.sendBookAction(action, key, arg) table.insert(F.sent, {action, key, arg}) end

local getActions = AK.getActions
function AK.getActions(c, farmId)
    local list = getActions(c, farmId)
    for _, a in ipairs(list) do
        local off = F.off[a.id] or F.off[a.id .. a.arg]
        if off ~= nil then a.off, a.offArgs = off[1], off[2] end
    end
    return list
end

return F

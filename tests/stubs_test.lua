-- Helfer fuer alle Testdateien:
--   local check, finish = T.suite()
--   check(bedingung, "was gilt")
--   return finish()      -- zaehlt auch unerwartete Fehlerzeilen im Log der Mod; erwartete vorher mit T.log = {} leeren

function T.suite()
    local passes, fails = 0, 0
    local function check(cond, msg)
        if cond then
            passes = passes + 1
        else
            fails = fails + 1
            realPrintFn("  FEHLER: " .. msg)
        end
    end
    local function finish()
        check(T.earlyStarts == 0, "jeder Schritt startet erst, wenn die Mitspieler den Auftrag kennen")
        for _, line in ipairs(T.log) do
            if string.find(line, "Fehler") ~= nil or string.find(line, "FEHLER") ~= nil then
                check(false, "Log: " .. line)
            end
        end
        realPrintFn(string.format("Ergebnis: %d ok, %d Fehler", passes, fails))
        return fails
    end
    return check, finish
end

---bei jeder offenen Lohn-Wahl denselben Knopf druecken ("vehicle" oder "money"), Rueckgabe: wie viele
function T.choose(what)
    local AK, n = Auftragsketten, 0
    for _, e in ipairs({unpack(AK.reward.list)}) do
        if AK.special.run(e.farmId, "s:reward:" .. e.id, what) then n = n + 1 end
    end
    return n
end

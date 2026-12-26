-- Die Tests von vor dem Feld-Paket zaehlen Angebote genau: dicker Auftrag, Gesellenstueck, Anbauzusage und Winterkunde sind dort aus.
-- Ihre eigenen Tests stehen in test_e_feld.lua.
local AK = Auftragsketten
for _, name in ipairs({"bookBig", "bookGesell", "bookGrowing", "bookWinter"}) do
    AK.DEFAULTS[name] = false
end

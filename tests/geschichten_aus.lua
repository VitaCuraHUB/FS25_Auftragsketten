-- Geschichten, Gelegenheiten, Herden und Dorffest legen eigene Angebote an: in den Tests von vorher sind sie aus.
-- Ihre eigenen Tests (test_e_story, _events, _stall, _projekt, _besonderes) lassen sie an.
local AK = Auftragsketten
for _, name in ipairs({"bookStory", "bookEvents", "bookStall", "bookProject"}) do
    AK.DEFAULTS[name] = false
end

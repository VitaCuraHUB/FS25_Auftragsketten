-- AK.VERSION gehoert zur Version der modDesc.xml
local check, finish = T.suite()
check(Auftragsketten.VERSION .. ".0" == MOD_VERSION, "AK.VERSION " .. tostring(Auftragsketten.VERSION) .. ", modDesc " .. tostring(MOD_VERSION))
return finish()

-- Texte und Dateien der Seite: alle Schluessel in beiden Sprachen, gui/*.xml passt zum Code, die linke Liste ist breit genug
local AK, V = Auftragsketten, AKBookView
local check, finish = T.suite()
local W = dofileFn("book_world.lua")

local german, english = W.texts("de"), W.texts("en")

---------------------------------------------------------------- Schluessel

-- Bauplan Abschnitt 5, ohne die Vorsilbe akb_
local PLAN = [[
    all_shared bonus bonus_rep btn_accept btn_acceptLease btn_cancel btn_join btn_map btn_settle btn_start btn_startLease btn_take
    button_off confirm_cancel confirm_cancelDelivery confirm_cancelLease confirm_cancelShared confirm_cancelVehicle confirm_lease
    customer_farmer customer_station customer_unknown delivery_hint delivery_noDirect delivery_premium delivery_progress
    delivery_progressValue delivery_what duration_long duration_months duration_now empty_active empty_customers empty_done
    empty_offers empty_title err_already err_busy err_field err_gear err_gone err_taken err_unknown farm_accepted farm_autoSettled
    farm_cancelled farm_delivered farm_deliveryHalf farm_done farm_doneVehicle farm_ended farm_lastDay farm_login farm_missed
    farm_ready farm_rep farm_ripe farm_settled farm_sharedDone farm_started farm_stepDone gear_changed gear_none
    group_delivery group_evening group_long group_multi group_shared group_todo group_waiting harvest_hint head_optional head_pay
    head_work lease_total name_delivery name_evening name_grass name_multi name_prep name_season name_sharedDelivery name_sharedMulti
    off_limit off_noFarm off_noGear off_notReady off_notRipe off_otherFarm off_permission off_rep off_role off_server off_space
    off_steps off_wait off_winter ok_accepted ok_cancelled ok_joined ok_queued ok_settled ok_settledNext
    optional_hint rating_good rating_top rep_done rep_max rep_next rep_next1 rep_perk_bonus rep_perk_large rep_perk_premium
    rep_perk_time row_acceptedBy row_customer row_duration row_field row_fieldValue row_fruit row_until season_hint shared_bonus
    shared_hint shared_part shared_partValue state_failed state_finished state_missed state_open state_other state_paid state_pending
    state_pendingMonth state_queued state_ready state_running state_skipped step_field step_line tab_active tab_customers tab_done
    tab_offers title total total_open total_paid total_vehicle until vehicle_hint vehicle_instead month_1 month_2 month_3 month_4
    month_5 month_6 month_7 month_8 month_9 month_10 month_11 month_12 rep_level_1 rep_level_2 rep_level_3 rep_level_4 reason_owned
    reason_calendar reason_away reason_station reason_farm
]]
local missing = {}
for name in string.gmatch(PLAN, "%S+") do
    local key = "akb_" .. name
    if (german[key] or "") == "" or (english[key] or "") == "" then table.insert(missing, key) end
end
check(#missing == 0, "alle Texte aus dem Bauplan: " .. table.concat(missing, " "))

local function placeholders(text)
    local list = {}
    for kind in string.gmatch(string.gsub(text, "%%%%", ""), "%%(%a)") do table.insert(list, kind) end
    return table.concat(list, " ")
end
local only, different, lonely = {}, {}, {}
for key, text in pairs(german) do
    if english[key] == nil then table.insert(only, key)
    elseif placeholders(text) ~= placeholders(english[key]) then table.insert(different, key) end
    -- ein einzelnes % bricht string.format ab
    if string.find(string.gsub(string.gsub(text, "%%%%", ""), "%%[sd]", ""), "%", 1, true) ~= nil then table.insert(lonely, key) end
end
for key in pairs(english) do if german[key] == nil then table.insert(only, key) end end
check(#only == 0, "jeder Schluessel in beiden Sprachen: " .. table.concat(only, " "))
check(#different == 0, "gleiche Platzhalter in beiden Sprachen: " .. table.concat(different, " "))
check(#lonely == 0, "kein einzelnes Prozentzeichen: " .. table.concat(lonely, " "))

-- jeder feste Schluessel im Code
local unknown, notAscii, sources = {}, {}, {}
W.walk(W.parse("modDesc.xml"), function(node)
    if node.tag == "sourceFile" then table.insert(sources, node.attrs.filename) end
end)
check(#sources > 20, "Quelldateien aus modDesc.xml")
for _, file in ipairs(sources) do
    local text = W.read(file)
    if string.find(text, "[\128-\255]") ~= nil then table.insert(notAscii, file) end
    for quote, key in string.gmatch(text, '(["@])(akb?_[%w_]*%w)') do
        -- "akb_month_" .. nr und "@akb_rep_level_" .. nr sind Anfaenge, die enden mit _ und fallen hier heraus
        if german[key] == nil and string.find(text, quote .. key .. "_", 1, true) == nil then table.insert(unknown, key) end
    end
end
check(#unknown == 0, "Schluessel im Code ohne Text: " .. table.concat(unknown, " "))
check(#notAscii == 0, "Lua nur ASCII: " .. table.concat(notAscii, " "))

local dots = {}
for key, text in pairs(german) do
    if string.sub(key, 1, 4) == "akb_" and (string.find(text .. english[key], "...", 1, true) or string.find(text .. english[key], "\226\128\166", 1, true)) then
        table.insert(dots, key)
    end
end
check(#dots == 0, "keine drei Punkte: " .. table.concat(dots, " "))

-- beim Abschluss ist das Fahrzeug noch unterwegs, "steht am Shop" meldet erst die Auslieferung
check(string.find(german.akb_farm_doneVehicle, "geliefert", 1, true) ~= nil and string.find(english.akb_farm_doneVehicle, "delivered", 1, true) ~= nil,
    "Fahrzeug-Vertrag erfuellt: das Fahrzeug kommt noch")

---------------------------------------------------------------- gui/*.xml

local frame, ids, cells = W.parse("gui/AKBookFrame.xml"), {}, {}
local badProfiles, badTexts, badIds = {}, {}, {}
W.walk(frame, function(node)
    local a = node.attrs
    if a.profile ~= nil and string.sub(a.profile, 1, 3) == "akb" and W.profiles[a.profile] == nil then table.insert(badProfiles, a.profile) end
    if a.text ~= nil and a.text ~= "" and german[string.match(a.text, "^%$l10n_(.+)$") or ""] == nil then table.insert(badTexts, a.text) end
    if a.id ~= nil then
        ids[a.id] = true
        if string.sub(a.id, 1, 3) ~= "akb" then table.insert(badIds, a.id) end
    end
    if a.dataElementId ~= nil and not ids[a.dataElementId] then table.insert(badIds, a.dataElementId) end
    if node.tag == "ListItem" then cells[a.name] = node end
end)
check(#badProfiles == 0, "Profile vorhanden: " .. table.concat(badProfiles, " "))
check(#badTexts == 0, "Texte im XML vorhanden: " .. table.concat(badTexts, " "))
check(#badIds == 0, "Kennungen mit akb: " .. table.concat(badIds, " "))
for name in pairs(W.profiles) do check(string.sub(name, 1, 3) == "akb", "Vorsilbe des Profils " .. name) end
for _, name in ipairs({"group", "entry", "text", "head", "row", "rowSlim", "step", "stepSlim", "amount", "amountSlim", "gear", "total", "gap", "air"}) do
    check(cells[name] ~= nil, "Zelle " .. name)
end
-- die Breiten in AKBookView.lua gehoeren zu den Zellen
local function widthOf(cell, name)
    for _, node in ipairs(cells[cell].children) do
        if node.attrs.name == name then return tonumber(string.match(node.attrs.size, "^(%d+)px")), W.profiles[node.attrs.profile] end
    end
end
for column, where in pairs({text = {"text", "c1"}, head = {"head", "c1"}, label = {"step", "c1"}, value = {"row", "c2"}, state = {"step", "c2"},
    money = {"step", "c3"}, long = {"amount", "c1"}, gearLabel = {"gear", "c1"}, gearMoney = {"gear", "c3"}, gearName = {"gear", "name1"},
    totalLabel = {"total", "c1"}, title = {"entry", "title"}, sum = {"entry", "sum"}, customer = {"entry", "customer"},
    duration = {"entry", "duration"}}) do
    local width, profile = widthOf(where[1], where[2])
    local v = V.WIDTH[column]
    check(v[1] <= width and v[1] >= width - 10, "Breite von " .. column .. " passt zum XML")
    check(profile.textSize == v[2] .. "px" and (v[3] == true) == (profile.textBold == "true" or profile.textSelectedBold == "true"),
        "Schrift von " .. column .. " passt zum XML")
end

---------------------------------------------------------------- linke Liste und feste Texte in beiden Sprachen

local function checkFits(column, text) check(V.fits(text, column), column .. " zu schmal fuer: " .. text) end
for _, texts in ipairs({german, english}) do
    g_i18n.texts = texts
    for _, kind in ipairs({"evening", "prep", "season", "grass"}) do checkFits("title", AK.text("akb_name_" .. kind, 999)) end
    for _, money in ipairs({"999.990 \226\130\172", "\226\130\172 999,990"}) do
        checkFits("sum", money)
        checkFits("money", money)
        checkFits("gearMoney", money)
    end
    for i = 1, 12 do
        checkFits("duration", AK.text("akb_until", AK.text("akb_month_" .. i)))
        checkFits("duration", AK.text("akb_state_pendingMonth", AK.text("akb_month_" .. i)))
    end
    for _, key in ipairs({"akb_duration_now", "akb_duration_month1", "akb_short_done", "akb_short_ended", "akb_short_missed", "akb_short_cancelled",
        "akb_short_settle", "akb_short_wait"}) do checkFits("duration", AK.text(key)) end
    checkFits("duration", AK.text("akb_duration_months", 24))
    checkFits("customer", AK.text("akb_customer_station"))
    checkFits("customer", AK.text("akb_customer_farmer"))
    for level = 1, 4 do checkFits("sum", AK.text("akb_rep_level_" .. level)) end
    for _, key in ipairs({"akb_total", "akb_total_own", "akb_total_free", "akb_total_vehicle", "akb_total_got"}) do checkFits("totalLabel", AK.text(key)) end
    checkFits("totalLabel", AK.text("akb_delivery_premium", 25))
    for _, tab in ipairs(AKBookMenu.TABS) do checkFits("title", AK.text("akb_tab_" .. tab)) end
end

---------------------------------------------------------------- Symbol: 512 x 512, DXT5, mit Verkleinerungsstufen

local header = python.eval("lambda path: list(open(path, 'rb').read(128))")(python.eval("__import__('sys').modules['__main__'].root") .. "/gui/akBookIcon.dds")
local function word(offset) return header[offset] + header[offset + 1] * 256 end
check(word(12) == 512 and word(16) == 512 and word(28) >= 8 and header[84] == 68 and header[87] == 53, "akBookIcon.dds")
return finish()

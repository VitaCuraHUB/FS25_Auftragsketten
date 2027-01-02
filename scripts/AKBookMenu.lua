-- FS25_Auftragsketten - Menueseite "Auftragsbuch": zeigt Daten und verschickt Wuensche, der Server entscheidet
--
-- Der Inhalt kommt aus AK.getBookEntries (ABEntries.lua), der Zeilenumbruch aus AKBookView.lua. Alle Kennungen und
-- Felder der Seite beginnen mit akb: das Spiel macht aus den Kennungen auch Felder seines eigenen Menues.

local AK = Auftragsketten
local V = AKBookView
AKBookMenu = {}
local M = AKBookMenu

M.TABS = {"offers", "active", "customers", "market"}     -- Erledigtes steht als Gruppe unter Kunden
M.TAB_MARKET = 4
M.HOF_TAB_MARKET = 5        -- Reiter des Markts auf der Seite "Hof" (FS25_ServerRules)
M.TAB_ACTIVE = 2
M.REFRESH_MS = 1000     -- der Fortschritt laufender Auftraege kommt vom Spiel, ohne neuen Stand vom Server
M.WAIT_MS = 3000        -- so lange sind die Knoepfe nach einem Wunsch hoechstens grau, sonst bis zur Antwort
M.MESSAGE_MS = 8000     -- so lange steht eine Antwort unter der Ueberschrift
M.MAP_ZOOM = 3

-- Farben wie in den Profilen des Spiels (linear)
local COLORS = {
    good = {0.22323, 0.40724, 0.00368, 1}, warn = {0.91, 0.45, 0.02, 1}, bad = {0.8, 0.06, 0.04, 1},
    white = {1, 1, 1, 1}, grey = {0.62, 0.62, 0.62, 1}, dim = {0.26, 0.26, 0.26, 1}, black = {0, 0, 0, 1}
}

-- nach diesen Wuenschen steht der Vertrag unter Laufende
local OPENS_CONTRACT = {accept = true, acceptLease = true, take = true, takeLease = true, join = true, process = true}
-- hier wird nicht gefragt, welches Feld gemeint ist
local NO_CHOICE = {settle = true, cancel = true}

local T = AK.text

---------------------------------------------------------------------------------------------------
-- Zellen fuellen
---------------------------------------------------------------------------------------------------

local function setText(element, text)
    if element ~= nil then
        element:setText(text or "")
    end
end

---keep = true: die Farbe bleibt, wenn die Liste die Zeile auswaehlt (Detailfeld). Sonst wird die Schrift schwarz.
local function paint(element, color, keep)
    if element == nil then
        return
    end
    element:setTextColor(color[1], color[2], color[3], color[4])
    local selected = keep and color or COLORS.black
    element.textSelectedColor = selected
    element.textFocusedSelectedColor = selected
    element.textHighlightedSelectedColor = selected
    if keep then
        element.textHighlightedColor = color
        element.textFocusedColor = color
    end
end

---ganze Bilddatei zeigen, ohne Datei ist das Bild unsichtbar
local function setImage(element, filename)
    if element == nil then
        return
    end
    local has = filename ~= nil and filename ~= ""
    element:setVisible(has)
    if has then
        element:setImageFilename(filename)
        element:setImageUVs(GuiOverlay.STATE_NORMAL, unpack(Overlay.DEFAULT_UVS))
    end
end

---------------------------------------------------------------------------------------------------
-- "Auf Karte zeigen"
---------------------------------------------------------------------------------------------------
-- Eigene Symbole immer nur als AbstractFieldMissionHotspot mit einem Feld: mit einem Symbol ohne Bezug zeichnet
-- das Spiel die ganze Karte nicht mehr.

function M.removeMark()
    local mark = M.mark
    M.mark = nil
    if mark == nil then
        return
    end
    if g_currentMission.currentMapTargetHotspot == mark.target then
        g_currentMission:setMapTargetHotspot(nil)
    end
    for _, hotspot in ipairs(mark.own) do
        g_currentMission:removeMapHotspot(hotspot)
        hotspot:delete()
    end
end

---key = Schluessel des Eintrags; das Spiel nimmt das Ziel selbst weg, wenn man dort ist
function M.isMarked(key)
    return M.mark ~= nil and M.mark.key == key and g_currentMission.currentMapTargetHotspot == M.mark.target
end

local function markFields(key, fieldIds)
    local mark = {key = key, own = {}}
    for _, fieldId in ipairs(fieldIds) do
        local field = AK.getFieldById(fieldId)
        if field ~= nil then
            local hotspot = AbstractFieldMissionHotspot.new()
            hotspot:setField(field)
            g_currentMission:addMapHotspot(hotspot)
            table.insert(mark.own, hotspot)
            if mark.target == nil then
                mark.target, mark.x, mark.z = hotspot, field.posX, field.posZ
            end
        end
    end
    return mark
end

---Ist der Ort bekannt? Ein Gebaeude genau bei 0, 0 gibt es nicht.
local function hasPosition(place)
    return place.x ~= 0 or place.z ~= 0
end

---Gebaeude einer Verkaufsstelle. Ein Mitspieler kennt die uniqueId nur bei Gebaeuden der Karte, spaeter gebaute findet er am Ort.
local function findPlaceable(place)
    local placeable = g_currentMission.placeableSystem:getPlaceableByUniqueId(place.stationId)
    if placeable ~= nil or not hasPosition(place) then
        return placeable
    end
    for _, s in ipairs(AK.trade.getStations()) do
        if math.abs(s.x - place.x) < 1 and math.abs(s.z - place.z) < 1 then
            return s.station.owningPlaceable
        end
    end
    return nil
end

-- Verkaufsstelle: ihr eigenes Symbol, das schon auf der Karte ist; ohne Symbol bleibt der Ort
local function markPlace(key, place)
    local placeable = findPlaceable(place)
    local spec = placeable ~= nil and placeable.spec_hotspots or nil
    local hotspot = spec ~= nil and spec.mapHotspots ~= nil and spec.mapHotspots[1] or nil
    local mark = {key = key, own = {}, target = hotspot}
    if hotspot ~= nil then
        mark.x, mark.z = hotspot:getWorldPosition()
    elseif hasPosition(place) then
        mark.x, mark.z = place.x, place.z
    end
    return mark
end

---Karte des Spielmenues oeffnen und auf eine Stelle stellen
local function openMapAt(x, z)
    local page = g_inGameMenu.pageMapOverview
    g_inGameMenu:goToPage(page)
    page.ingameMap:zoom(0, M.MAP_ZOOM)
    page.ingameMap:setCenterToWorldPosition(x, z)
end

---Die Felder oder, wenn place da ist, eine Verkaufsstelle {name, stationId, x, z} markieren und die Karte dort oeffnen
function M.showOnMap(key, fieldIds, place)
    M.removeMark()
    local mark = place ~= nil and markPlace(key, place) or markFields(key, fieldIds)
    if mark.x == nil then
        InfoDialog.show(T("akb_map_none"))
        return
    end
    if mark.target ~= nil then
        M.mark = mark
        g_currentMission:setMapTargetHotspot(mark.target)
    end
    local ok, err = pcall(openMapAt, mark.x, mark.z)
    if not ok then
        AK.log("Karte: %s", tostring(err))
    end
end

---------------------------------------------------------------------------------------------------
-- Seite
---------------------------------------------------------------------------------------------------

-- dieselbe Taste tut immer etwas Aehnliches
local function inputOf(id)
    if id == "special3" then
        return InputAction.MENU_EXTRA_2
    elseif id == "special2" or id == "acceptLease" or id == "startLease" or id == "takeLease" then
        return InputAction.MENU_EXTRA_1
    elseif id == "cancel" then
        return InputAction.MENU_CANCEL
    end
    return InputAction.MENU_ACTIVATE
end

local function createFrame()
    local cls = {}
    local frame = TabbedMenuFrameElement.new(nil, Class(cls, TabbedMenuFrameElement))
    frame.name = "akbBookFrame"         -- muss der Name der GUI sein, sonst gehen Tastatur und Gamepad nicht
    frame.akbTab = 1
    frame.akbVisibleTabs = {1, 2, 3, 4}
    frame.akbEntries = {}
    frame.akbLines = {}
    frame.akbSelected = 1
    frame.akbButtons = {{inputAction = InputAction.MENU_BACK}}

    -- ein Fehler dieser Seite darf das Menue des Spiels nicht mitreissen
    function cls:akbGuard(func, ...)
        local ok, err = pcall(func, self, ...)
        if not ok and self.akbLastError ~= tostring(err) then
            self.akbLastError = tostring(err)
            AK.log("Fehler im Auftragsbuch: %s", tostring(err))
        end
    end

    -------------------------------------------------------------------------------- Listen

    function cls:getNumberOfSections()
        return 1
    end

    function cls:getTitleForSectionHeader()
        return ""
    end

    function cls:getNumberOfItemsInSection(list)
        return list == self.akbDetailList and #self.akbLines or #self.akbEntries
    end

    function cls:getCellTypeForItemInSection(list, section, index)
        if list == self.akbDetailList then
            return V.cellOf(self.akbLines[index])
        end
        local e = self.akbEntries[index]
        if e ~= nil and e.header then
            return "group"
        end
        return e ~= nil and e.moneyLine ~= nil and "money" or "entry"
    end

    -- Zellen werden fuer andere Zeilen wieder benutzt: immer jeden Text, jede Farbe und jedes Bild setzen
    function cls:populateCellForItemInSection(list, section, index, cell)
        if list == self.akbDetailList then
            self:akbGuard(self.akbFillLine, self.akbLines[index] or {kind = "text", c1 = ""}, cell)
        else
            self:akbGuard(self.akbFillEntry, self.akbEntries[index] or {}, cell)
        end
    end

    function cls:akbFillEntry(e, cell)
        if e.header then
            setText(cell:getAttribute("group"), e.title)
            return
        end
        setText(cell:getAttribute("title"), e.listTitle)
        if e.moneyLine ~= nil then      -- Lieferung: Ware und Extra; rechts oben nur, warum es nicht geht
            setText(cell:getAttribute("money"), e.moneyLine)
            setText(cell:getAttribute("duration"), e.blocked and e.duration or "")
            paint(cell:getAttribute("title"), COLORS.white)
            paint(cell:getAttribute("money"), COLORS.good)
            paint(cell:getAttribute("duration"), COLORS[e.durationColor or "grey"])
            setImage(cell:getAttribute("image"), e.image)
            return
        end
        setText(cell:getAttribute("sum"), e.sum)
        setText(cell:getAttribute("customer"), e.customer)
        setText(cell:getAttribute("duration"), e.duration)
        paint(cell:getAttribute("title"), COLORS.white)
        paint(cell:getAttribute("sum"), COLORS[e.sumColor or "good"])
        paint(cell:getAttribute("customer"), COLORS.grey)
        paint(cell:getAttribute("duration"), COLORS[e.durationColor or "grey"])
        setImage(cell:getAttribute("image"), e.image)
    end

    function cls:akbFillLine(r, cell)
        local c1, c2, c3 = cell:getAttribute("c1"), cell:getAttribute("c2"), cell:getAttribute("c3")
        local color = r.color ~= nil and COLORS[r.color] or nil
        setText(c1, r.c1)
        setText(c2, r.c2)
        setText(c3, r.c3)
        if r.kind == "text" then
            paint(c1, color or COLORS.grey, true)
        elseif r.kind == "head" then
            paint(c1, COLORS.good, true)
            paint(c3, COLORS.grey, true)
        elseif r.kind == "stand" then
            paint(c1, COLORS.grey, true)
            paint(c2, COLORS.white, true)
            paint(c3, color or COLORS.good, true)
        elseif r.kind == "total" then
            paint(c1, COLORS.white, true)
            paint(c3, color or COLORS.good, true)
        else
            paint(c1, COLORS.grey, true)
            paint(c2, color or COLORS.white, true)
            paint(c3, COLORS.white, true)
        end
        if r.kind == "gear" then
            paint(c1, COLORS.white, true)
            for i = 1, V.GEAR_IMAGES do
                setImage(cell:getAttribute("image" .. i), r.images[i])
            end
            for i = 1, V.GEAR_NAMES do
                local name = cell:getAttribute("name" .. i)
                setText(name, r.names[i])
                paint(name, COLORS.grey, true)
            end
        end
        local line = cell:getAttribute("line")
        if line ~= nil then
            line:setVisible(r.line == true)
        end
    end

    ---naechster richtiger Eintrag ab index in Laufrichtung, Gruppenzeilen sind keine Eintraege
    function cls:akbNext(index, dir)
        for _, step in ipairs({dir, -dir}) do
            local i = index
            while self.akbEntries[i] ~= nil do
                if not self.akbEntries[i].header then
                    return i
                end
                i = i + step
            end
        end
        return index
    end

    function cls:onListSelectionChanged(list, section, index)
        if list ~= self.akbList or self.akbLoading then
            return
        end
        local e = self.akbEntries[index]
        if e ~= nil and e.header then
            local target = self:akbNext(index, index >= self.akbSelected and 1 or -1)
            if target ~= index then
                index = target
                self.akbLoading = true
                self.akbList:setSelectedIndex(target)
                self.akbLoading = false
            end
        end
        if index ~= self.akbSelected and self.akbEntries[index] ~= nil then
            self.akbSelected = index
            self.akbSelectedKey = self.akbEntries[index].key
            self.akbMessage = nil
            self:akbGuard(self.akbShowDetail)
        end
    end

    -------------------------------------------------------------------------------- Inhalt

    ---ein Wunsch ist unterwegs: die Knoepfe sind grau, damit niemand doppelt drueckt
    function cls:akbIsWaiting()
        return self.akbPending ~= nil and g_time < self.akbPending.untilTime
    end

    function cls:akbMessageText()
        return self.akbMessage ~= nil and g_time < self.akbMessage.untilTime and self.akbMessage.text or nil
    end

    ---zeichnet nur neu, wenn sich etwas Sichtbares geaendert hat, oder mit force
    function cls:akbReload(force)
        local farmId = g_currentMission:getFarmId()
        local entries = AK.getBookEntries(M.TABS[self.akbTab], farmId)
        local signature = table.concat({farmId, self.akbTab, tostring(self:akbIsWaiting()), self:akbMessageText() or "",
            M.mark ~= nil and M.isMarked(M.mark.key) and M.mark.key or "", V.signature(entries)}, "\1")
        if not force and signature == self.akbSignature then
            return
        end
        self.akbSignature = signature
        self.akbEntries = entries
        -- beim selben Vertrag bleiben, auch wenn die Liste sich verschoben hat
        local selected = nil
        for i, e in ipairs(entries) do
            if not e.header and e.key == self.akbSelectedKey then
                selected = i
            end
        end
        selected = self:akbNext(selected or math.max(1, math.min(self.akbSelected, #entries)), 1)
        self.akbSelected = selected
        self.akbSelectedKey = entries[selected] ~= nil and entries[selected].key or nil
        self.akbLoading = true          -- die Liste meldet beim Aufbauen Auswahlen, die keine sind
        self.akbList:reloadData(true)
        if #entries > 0 then
            self.akbList:setSelectedIndex(selected)
        end
        self.akbLoading = false
        self:akbShowDetail()
    end

    function cls:akbShowDetail()
        local e = self.akbEntries[self.akbSelected]
        if e == nil then
            local name = M.TABS[self.akbTab]
            if name == "customers" and not AK.cfg("bookCustomers") then
                name = "done"
            end
            local text = AK.book.broken and "akb_err_broken" or "akb_empty_" .. name
            e = {title = T("akb_empty_title"), rows = {{kind = "text", c1 = T(text)}}}
        end
        local message = self:akbMessageText()
        setText(self.akbDetailTitle, V.firstFit("heading", e.title))
        setText(self.akbDetailStatus, V.firstFit("status", message or e.status or ""))
        paint(self.akbDetailStatus, COLORS[message ~= nil and self.akbMessage.color or e.statusColor or "grey"], true)
        setImage(self.akbDetailImage, e.image)
        self.akbLines = V.displayRows(e)
        local list = self.akbDetailList
        if self.akbDetailKey ~= e.key then
            -- ein anderer Vertrag beginnt oben, derselbe behaelt seinen Platz
            list.viewOffset, list.targetViewOffset, list.isMovingToTarget = 0, 0, false
        end
        self.akbDetailKey = e.key
        list:reloadData(true)
        self:akbUpdateButtons(e)
    end

    -------------------------------------------------------------------------------- Knoepfe

    function cls:akbUpdateButtons(e)
        local buttons = {{inputAction = InputAction.MENU_BACK}}
        for _, a in ipairs(e.actions or {}) do
            table.insert(buttons, {
                inputAction = inputOf(a.id), text = a.text,
                disabled = a.off ~= nil or self:akbIsWaiting(),
                callback = function()
                    self:akbGuard(self.akbPress, e, a)
                end
            })
        end
        if e.marks ~= nil and (#e.marks.fields > 0 or #e.marks.places > 0) then
            local marked = M.isMarked(e.key)
            table.insert(buttons, {
                inputAction = InputAction.MENU_EXTRA_2, text = T(marked and "akb_btn_unmark" or "akb_btn_map"),
                showWhenPaused = true,
                callback = function()
                    self:akbGuard(self.akbToggleMark, e)
                end
            })
        end
        self.akbButtons = buttons
        self:setMenuButtonInfoDirty()
    end

    function cls:getMenuButtonInfo()
        return self.akbButtons
    end

    function cls:akbToggleMark(e)
        local places, texts = e.marks.places, {}
        if M.isMarked(e.key) then
            M.removeMark()
            self:akbReload()
            return
        elseif #places == 0 or (#places == 1 and #e.marks.fields == 0) then
            M.showOnMap(e.key, e.marks.fields, places[1])
            return
        end
        -- laufende Ernte: das Feld oder die Abladestelle?
        texts[1] = T("akb_map_field", table.concat(e.marks.fields, ", "))
        for _, place in ipairs(places) do
            table.insert(texts, T("akb_map_dropoff", place.name))
        end
        OptionDialog.show(function(i)
            if i ~= nil and texts[i] ~= nil then
                self:akbGuard(function()
                    M.showOnMap(e.key, e.marks.fields, places[i - 1])
                end)
            end
        end, T("akb_map_title"), T("akb_btn_map"), texts)
    end

    function cls:akbPress(e, a)
        if a.off ~= nil or self:akbIsWaiting() then
            return
        end
        if a.id == "tollFold" then      -- nur die Anzeige an diesem PC, kein Wunsch an den Server
            AK.tollShowAll = not AK.tollShowAll
            self:akbReload()
            return
        elseif a.id == "smallFold" then
            AK.smallShowAll = not AK.smallShowAll
            self:akbReload()
            return
        end
        local farmId = g_currentMission:getFarmId()
        if NO_CHOICE[a.id] then
            self:akbConfirm(e, a, a.options[1], farmId)
            return
        end
        self:akbChoose(e, a, a.options, farmId)
    end

    -- eine Auswahl kann eine zweite nach sich ziehen (erst das Produkt, dann die Menge)
    function cls:akbChoose(e, a, options, farmId)
        local function take(option)
            if option.options ~= nil then
                self:akbChoose(e, a, option.options, farmId)
            else
                self:akbConfirm(e, a, option, farmId)
            end
        end
        if #options == 1 then
            take(options[1])
            return
        end
        local texts = {}
        for i, option in ipairs(options) do
            texts[i] = option.text
        end
        OptionDialog.show(function(i)
            if i ~= nil and options[i] ~= nil then
                self:akbGuard(function() take(options[i]) end)
            end
        end, T(string.sub(a.id, 1, 7) == "special" and "ak_hm_choice_title" or "akb_choice_title"), a.text, texts)
    end

    function cls:akbConfirm(e, a, option, farmId)
        if option.confirm == nil then
            self:akbSend(e, a, option, farmId)
            return
        end
        YesNoDialog.show(function(yes)
            if yes then
                self:akbGuard(self.akbSend, e, a, option, farmId)
            end
        end, nil, option.confirm, a.text)
    end

    function cls:akbSend(e, a, option, farmId)
        -- waehrend der Frage den Hof gewechselt: die Antwort galt dem alten Hof
        if g_currentMission:getFarmId() ~= farmId then
            return
        end
        local here, raw = AK.localButton(e.key, option.id)
        if here ~= nil then     -- nur an diesem PC (eigenes Fenster, Kartenziel): nichts geht zum Server
            local ok, err = pcall(here, raw)
            if not ok then
                AK.log("Knopf %s: %s", tostring(option.id), tostring(err))
            end
            return
        end
        self.akbPending = {action = a.id, untilTime = g_time + M.WAIT_MS}
        self.akbMessage = nil
        AK.sendBookAction(a.id, e.key, option.id or option.arg)
        self:akbReload()
    end

    -------------------------------------------------------------------------------- Reiter

    function cls:akbSetTab(tab)
        for position, visible in ipairs(self.akbVisibleTabs) do
            if visible == tab then
                self.akbPaging:setState(position)
            end
        end
        if self.akbTab ~= tab then
            self.akbTab, self.akbSelected, self.akbSelectedKey = tab, 1, nil
            self:akbGuard(self.akbReload, true)
        end
    end

    function cls:onClickAkbTab1() self:akbSetTab(1) end
    function cls:onClickAkbTab2() self:akbSetTab(2) end
    function cls:onClickAkbTab3() self:akbSetTab(3) end
    function cls:onClickAkbTab4() self:akbSetTab(M.TAB_MARKET) end

    -- Pfeile links und rechts der Reiter
    function cls:onAkbPaging()
        self:akbSetTab(self.akbVisibleTabs[self.akbPaging:getState()] or 1)
    end

    ---ohne Kunden und Ruf heisst der dritte Reiter "Erledigt"
    function cls:akbSetupTabs()
        local texts = {}
        self.akbVisibleTabs = {}
        for i, name in ipairs(M.TABS) do
            local tab = self.akbTabs[i]
            local visible = true
            if name == "customers" then
                tab:setText(T(AK.cfg("bookCustomers") and "akb_tab_customers" or "akb_tab_done"))
            elseif name == "market" then
                visible = M.needsMarketTab()
            end
            local function isSelected()
                return self.akbTab == i
            end
            tab:setVisible(visible)
            tab.getIsSelected = isSelected
            tab:getDescendantByName("background").getIsSelected = isSelected
            if visible then
                table.insert(self.akbVisibleTabs, i)
                table.insert(texts, tostring(i))
            elseif self.akbTab == i then
                self.akbTab, self.akbSelected, self.akbSelectedKey = 1, 1, nil
            end
        end
        self.akbTabBox:invalidateLayout()
        self.akbPaging:setTexts(texts)
        self.akbPaging:setSize(self.akbTabBox.maxFlowSize + 140 * g_pixelSizeScaledX)
        self:akbSetTab(self.akbTab)
    end

    -------------------------------------------------------------------------------- Leben der Seite

    function cls:onGuiSetupFinished()
        TabbedMenuFrameElement.onGuiSetupFinished(self)
        for _, list in ipairs({self.akbList, self.akbDetailList}) do
            list:setDataSource(self)
            list:setDelegate(self)
        end
    end

    function cls:onFrameOpen()
        TabbedMenuFrameElement.onFrameOpen(self)
        self.akbOpen = true
        self.akbTimer = M.REFRESH_MS
        self.akbPending, self.akbMessage = nil, nil
        self:akbGuard(self.akbSetupTabs)
        self:akbGuard(self.akbReload, true)
        self:akbGuard(self.akbListExit)
        FocusManager:setFocus(self.akbList)
    end

    ---Steuerkreuz "hoch" auf dem ersten Eintrag verlaesst die Liste zu den Reitern. Sonst springt die Auswahl von der Gruppenzeile
    ---darueber gleich zurueck, und die Reiter sind ohne Maus nicht erreichbar.
    function cls:akbListExit()
        local list = self.akbList
        if not list.akbExit then
            list.akbExit = true
            local original = list.shouldFocusChange
            list.shouldFocusChange = function(l, direction, ...)
                if direction == FocusManager.TOP and (self.akbSelected or 1) <= self:akbNext(1, 1) then
                    return true
                end
                if original ~= nil then
                    return original(l, direction, ...)
                end
                return true
            end
        end
        if FocusManager.linkElements ~= nil then
            FocusManager:linkElements(list, FocusManager.TOP, self.akbPaging)
        end
    end

    function cls:onFrameClose()
        TabbedMenuFrameElement.onFrameClose(self)
        self.akbOpen = false
    end

    function cls:update(dt)
        TabbedMenuFrameElement.update(self, dt)
        if self.akbOpen then
            self.akbTimer = self.akbTimer - dt
            if self.akbTimer <= 0 then
                self.akbTimer = M.REFRESH_MS
                self:akbGuard(self.akbReload)
            end
        end
    end

    return frame
end

---------------------------------------------------------------------------------------------------
-- Vom Netz gerufen
---------------------------------------------------------------------------------------------------

local function openFrame()
    return M.frame ~= nil and M.frame.akbOpen and M.frame or nil
end

---Reiter "Markt" nur, wenn "Unser Hof" ihn nicht zeigen kann (Mod fehlt oder ist zu alt) und es etwas zu zeigen gibt
function M.needsMarketTab()
    if AKMarket.hasHofPage() then
        return false
    end
    local ok, entries = pcall(AK.getBookEntries, "market", g_currentMission:getFarmId())
    return ok and #entries > 0
end

---Sprung aus "Heute": Seite oeffnen, Reiter tab, wenn moeglich beim Eintrag key
function M.show(tab, key)
    local frame = M.frame
    if tab == M.TAB_MARKET and AKMarket.hasHofPage() then
        -- "Heute" liegt auf derselben Seite: ohne Reiterwechsel taete der Knopf nichts
        local page = g_inGameMenu.srBoardFrame
        if g_inGameMenu.currentPage ~= page then
            g_inGameMenu:goToPage(page)
        end
        if page.srSetTab ~= nil then
            page:srSetTab(M.HOF_TAB_MARKET)
        end
        return
    end
    if frame == nil then
        return
    end
    frame.akbTab, frame.akbSelected, frame.akbSelectedKey = tab, 1, key
    g_inGameMenu:goToPage(frame)
    if frame.akbOpen then
        frame:akbGuard(frame.akbSetupTabs)
        frame:akbGuard(frame.akbReload, true)
    end
end

---ein neuer Stand ist da
function M.onDataChanged()
    AKMarket.onDataChanged()
    local hofMenu = g_currentMission ~= nil and g_currentMission.hofMenu or nil
    if hofMenu ~= nil and hofMenu.neu ~= nil and g_dedicatedServer == nil then
        local ok, err = pcall(hofMenu.neu, "ak")
        if not ok then
            AK.log("Heute: %s", tostring(err))
        end
    end
    local frame = openFrame()
    if frame ~= nil then
        frame:akbGuard(frame.akbReload)
    end
end

---Antwort des Servers auf einen Wunsch, text ist fertig uebersetzt. Der neue Stand ist dann schon da (ABNet.lua).
function M.onResult(ok, text, contractId)
    local frame = openFrame()
    if frame == nil then
        if AKMarket.onResult(text) then
            return
        end
        g_currentMission:addIngameNotification(
            ok and FSBaseMission.INGAME_NOTIFICATION_OK or FSBaseMission.INGAME_NOTIFICATION_CRITICAL, text)
        return
    end
    local pending = frame.akbPending
    frame.akbPending = nil
    if not ok then
        InfoDialog.show(text)
        frame:akbGuard(frame.akbReload)
        return
    end
    frame.akbMessage = {text = text, color = "good", answer = true, untilTime = g_time + M.MESSAGE_MS}
    -- ein Festpreis bleibt im Markt, er steht nicht unter Laufende
    if pending ~= nil and OPENS_CONTRACT[pending.action] and frame.akbTab ~= M.TAB_MARKET then
        frame:akbSetTab(M.TAB_ACTIVE)
        frame.akbSelectedKey = "c" .. contractId
    end
    frame:akbGuard(frame.akbReload, true)
end

---Meldung an den Hof auch auf der offenen Seite zeigen: die Meldungen des Spiels sind hinter dem Menue unsichtbar.
---isBad = etwas ging verloren oder schief
function M.showMessage(text, isBad)
    local frame = openFrame()
    if frame == nil or (frame:akbMessageText() ~= nil and frame.akbMessage.answer) then
        return
    end
    frame.akbMessage = {text = text, color = isBad and "warn" or "good", untilTime = g_time + M.MESSAGE_MS}
    frame:akbGuard(frame.akbReload)
end

---------------------------------------------------------------------------------------------------
-- Ins Menue des Spiels
---------------------------------------------------------------------------------------------------

-- drei Listen des Menues kennen die Reihenfolge der Seiten, alle drei muessen gleich sein
local function place(menu, frame, anchor, behind)
    local function move(list, pick)
        local from = nil
        for i, item in ipairs(list) do
            if pick(item) == frame then
                from = i
            end
        end
        if from == nil then
            return
        end
        local item = table.remove(list, from)
        local to = nil
        for i, other in ipairs(list) do
            if pick(other) == anchor then
                to = behind and i + 1 or i
            end
        end
        table.insert(list, to or from, item)
    end
    move(menu.pagingElement.elements, function(x) return x end)
    move(menu.pagingElement.pages, function(x) return x.element end)
    move(menu.pageFrames, function(x) return x end)
end

function M.install()
    local menu = g_inGameMenu
    if g_dedicatedServer ~= nil or menu == nil or menu.akbBookFrame ~= nil then
        return
    end
    g_gui:loadProfiles(AK.MOD_DIR .. "gui/akBookProfiles.xml")
    local frame = createFrame()
    if g_gui:loadGui(AK.MOD_DIR .. "gui/AKBookFrame.xml", "akbBookFrame", frame, true) == nil then
        AK.log("FEHLER: Seite Auftragsbuch nicht geladen")
        return
    end
    -- neben "Unser Hof" (FS25_ServerRules), ohne diese Mod vor den Einstellungen: die bleiben ganz hinten
    local anchor, behind = menu.srBoardFrame, true
    if anchor == nil then
        anchor, behind = menu.pageSettings, false
    end
    if menu.controlIDs ~= nil then
        menu.controlIDs["akbBookFrame"] = nil
    end
    menu.akbBookFrame = frame
    menu.pagingElement:addElement(frame)
    menu:exposeControlsAsFields("akbBookFrame")
    place(menu, frame, anchor, behind)
    menu.pagingElement:updateAbsolutePosition()
    menu.pagingElement:updatePageMapping()
    menu:registerPage(frame, nil, function() return true end)
    menu:addPageTab(frame, Utils.getFilename("gui/akBookIcon.dds", AK.MOD_DIR), GuiUtils.getUVs({0, 0, 1024, 1024}))
    place(menu, frame, anchor, behind)      -- registerPage haengt die Seite ans Ende von pageFrames
    menu:rebuildTabList()
    M.frame = frame
    AK.log("Seite Auftragsbuch eingehaengt")
end

AK.registerModule("menueseite", {
    onStartMission = M.install,
    onDeleteMap = function()
        M.removeMark()
        M.frame = nil
        AK.tollShowAll, AK.smallShowAll = false, false
    end
})

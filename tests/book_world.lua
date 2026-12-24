-- Nachbau fuer die Tests der Menueseite: Karte, Shop, Leihgeraete und die Oberflaeche des Spiels.
-- Die Oberflaeche entsteht aus den echten Dateien gui/*.xml: gibt es dort eine Zelle, eine Kennung oder ein Profil nicht,
-- faellt der Test durch. Aufruf am Anfang einer Testdatei: local W = dofileFn("book_world.lua")

local W = {}

---------------------------------------------------------------------------------------------------
-- Dateien der Mod lesen
---------------------------------------------------------------------------------------------------

local root = python.eval("__import__('sys').modules['__main__'].root")
local readFile = python.eval("lambda path: open(path, encoding='utf-8').read()")

function W.read(file)
    return readFile(root .. "/" .. file)
end

local ENTITIES = {amp = "&", quot = '"', lt = "<", gt = ">", ["#xA"] = "\n"}

---XML-Datei als Baum {tag, attrs, children}
function W.parse(file)
    local text = string.gsub(W.read(file), "<!%-%-.-%-%->", "")
    local top = {children = {}}
    local stack = {top}
    for close, tag, rest in string.gmatch(text, "<(/?)(%w+)([^>]*)>") do
        if close == "/" then
            table.remove(stack)
        else
            local node = {tag = tag, attrs = {}, children = {}}
            for name, value in string.gmatch(rest, '([%w_]+)%s*=%s*"([^"]*)"') do
                node.attrs[name] = string.gsub(value, "&([%w#]+);", ENTITIES)
            end
            table.insert(stack[#stack].children, node)
            if string.sub(rest, -1) ~= "/" then
                table.insert(stack, node)
            end
        end
    end
    return top.children[1]
end

---ruft fn(node) fuer jeden Knoten
function W.walk(node, fn)
    fn(node)
    for _, child in ipairs(node.children) do
        W.walk(child, fn)
    end
end

---Texte einer Sprache {Schluessel = Text}
function W.texts(language)
    local list = {}
    W.walk(W.parse("l10n/translation_" .. language .. ".xml"), function(node)
        if node.tag == "text" then
            list[node.attrs.name] = node.attrs.text
        end
    end)
    return list
end

-- Zeilenwechsel richtig, run.py laesst sie als &#xA; stehen
g_i18n.texts = W.texts("de")

---------------------------------------------------------------------------------------------------
-- Profile: nur die eigenen, geerbt wird innerhalb der Datei
---------------------------------------------------------------------------------------------------

W.profiles = {}
for _, node in ipairs(W.parse("gui/akBookProfiles.xml").children) do
    local p = {}
    for name, value in pairs(W.profiles[node.attrs.extends] or {}) do
        p[name] = value
    end
    for _, child in ipairs(node.children) do
        p[child.tag] = child.attrs.value
    end
    W.profiles[node.attrs.name] = p
end

local function pixels(text)
    local x, y = string.match(text or "", "^(%-?%d+)px%s*(%-?%d*)")
    return tonumber(x), tonumber(y)
end

function W.heightOf(profile)
    return (pixels(W.profiles[profile].height))
end

---------------------------------------------------------------------------------------------------
-- Elemente der Oberflaeche
---------------------------------------------------------------------------------------------------

local Element = {}
local Element_mt = {__index = Element}

local function newElement(node)
    local e = setmetatable({node = node, visible = true, text = node.attrs.text, children = {}}, Element_mt)
    e.width = pixels(node.attrs.size)
    for _, child in ipairs(node.children) do
        table.insert(e.children, newElement(child))
    end
    return e
end

function Element:setText(text)
    assert(type(text) == "string", "setText braucht einen Text")
    self.text = text
end
function Element:setVisible(visible) self.visible = visible == true end
function Element:setTextColor(r, g, b, a) self.color = {r, g, b, a} end
function Element:setImageFilename(filename) self.image = filename end
function Element:setImageUVs() end
function Element:getDescendantByName(name)
    for _, child in ipairs(self.children) do
        if child.node.attrs.name == name then return child end
        local found = child:getDescendantByName(name)
        if found ~= nil then return found end
    end
    return nil
end
Element.getAttribute = Element.getDescendantByName
-- Reiter-Kasten und Pfeile
function Element:invalidateLayout() end
function Element:setSize() end
Element.maxFlowSize = 0.5
function Element:setTexts(texts) self.texts = texts; self.state = math.min(self.state or 1, #texts) end
function Element:getState() return self.state end
function Element:setState(state) self.state = math.max(1, math.min(state, #self.texts)) end

---ist ein Text breiter als seine Zelle? Gemessen mit Schrift und Breite aus den XML-Dateien. nil = passt
function Element:overflow()
    local p = W.profiles[self.node.attrs.profile]
    if self.node.tag ~= "Text" or p == nil or self.text == nil or self.width == nil then
        return nil
    end
    local bold = p.textBold == "true" or p.textSelectedBold == "true"
    local text = p.textUpperCase == "true" and string.upper(self.text) or self.text
    local width = AKBookView.textWidth(text, (pixels(p.textSize)), bold)
    return width > self.width and string.format("%s: %d > %d: %s", self.node.attrs.name or self.node.attrs.id or "?", width, self.width, text) or nil
end

-- Liste: fragt wie das Spiel auch nach Zeile 0 und meldet beim Aufbauen Auswahlen
function Element:setDataSource(source) self.dataSource = source end
function Element:setDelegate(delegate) self.delegate = delegate end
function Element:cellFor(index)
    local name = self.dataSource:getCellTypeForItemInSection(self, 1, index)
    for _, node in ipairs(self.node.children) do
        if node.attrs.name == name then
            return newElement(node)
        end
    end
    error("Zelle fehlt im XML: " .. tostring(name))
end
function Element:reloadData(force)
    assert(force == true, "reloadData ohne true laesst alte Zellen stehen")
    local count = self.dataSource:getNumberOfItemsInSection(self, 1)
    self.reloads = (self.reloads or 0) + 1
    self:cellFor(0)
    self.cells = {}
    for i = 1, count do
        self.cells[i] = self:cellFor(i)
        self.dataSource:populateCellForItemInSection(self, 1, i, self.cells[i])
    end
    self:setSelectedIndex(math.max(1, math.min(self.selected or 1, count)))
end
function Element:setSelectedIndex(index)
    self.selected = index
    self.delegate:onListSelectionChanged(self, 1, index)
end

TabbedMenuFrameElement = {}
local TabbedMenuFrameElement_mt = Class(TabbedMenuFrameElement)
function TabbedMenuFrameElement.new(target, mt) return setmetatable({}, mt or TabbedMenuFrameElement_mt) end
function TabbedMenuFrameElement:onGuiSetupFinished() end
function TabbedMenuFrameElement:onFrameOpen() end
function TabbedMenuFrameElement:onFrameClose() end
function TabbedMenuFrameElement:update() end
function TabbedMenuFrameElement:setMenuButtonInfoDirty() end

InputAction = {MENU_BACK = "BACK", MENU_ACTIVATE = "SPACE", MENU_EXTRA_1 = "X", MENU_EXTRA_2 = "C", MENU_CANCEL = "BACKSPACE"}
GuiOverlay = {STATE_NORMAL = "normal"}
Overlay = {DEFAULT_UVS = {0, 0, 0, 1, 1, 0, 1, 1}}
GuiUtils = {getUVs = function(t) return t end}
FocusManager = {setFocus = function() end}
Utils.getFilename = function(name, dir) return dir .. name end
g_pixelSizeScaledX = 1

-- Dialoge: der Test antwortet selbst
W.dialogs = {}
YesNoDialog = {show = function(callback, target, text, title) table.insert(W.dialogs, {kind = "yesNo", callback = callback, text = text, title = title}) end}
OptionDialog = {show = function(callback, text, title, options)
    table.insert(W.dialogs, {kind = "option", callback = callback, text = text, title = title, options = options})
end}
InfoDialog = {show = function(text) table.insert(W.dialogs, {kind = "info", text = text}) end}
function W.lastDialog() return table.remove(W.dialogs) end

---------------------------------------------------------------------------------------------------
-- Das Spielmenue mit den drei Listen der Seiten
---------------------------------------------------------------------------------------------------

g_gui = {profiles = {}}
function g_gui:loadProfiles(file) table.insert(self.profiles, file) end
function g_gui:loadGui(file, name, frame)
    local rootNode = W.parse(string.sub(file, #Auftragsketten.MOD_DIR + 1))
    assert(rootNode.attrs.name == name and frame.name == name, "Name der GUI")
    local function expose(e)
        local id = e.node.attrs.id
        local list, index = string.match(id or "", "^(%w+)%[(%d+)%]$")
        if list ~= nil then
            frame[list] = frame[list] or {}
            frame[list][tonumber(index)] = e
        elseif id ~= nil then
            frame[id] = e
        end
        for _, child in ipairs(e.children) do expose(child) end
    end
    frame.rootElement = newElement(rootNode)
    expose(frame.rootElement)
    frame:onGuiSetupFinished()
    return frame
end

---neues Menue; withBoard = die Seite "Unser Hof" von FS25_ServerRules ist da
function W.newMenu(withBoard)
    local menu = {pageFrames = {}, tabs = {}, controlIDs = {}, pageSettings = {name = "settings"}, pageMapOverview = {name = "map"}}
    menu.pagingElement = {elements = {}, pages = {}}
    function menu.pagingElement:addElement(e) table.insert(self.elements, e); table.insert(self.pages, {element = e}) end
    function menu.pagingElement:updateAbsolutePosition() end
    function menu.pagingElement:updatePageMapping() end
    function menu:exposeControlsAsFields(name) end
    function menu:registerPage(frame, position, enabled) assert(enabled()); table.insert(self.pageFrames, frame) end
    function menu:addPageTab(frame, icon) self.tabs[frame] = icon end
    function menu:rebuildTabList() end
    function menu:goToPage(page) self.currentPage = page end
    if withBoard then menu.srBoardFrame = {name = "board"} end
    for _, page in ipairs({menu.pageMapOverview, menu.srBoardFrame or false, {name = "other"}, menu.pageSettings}) do
        if page then
            menu.pagingElement:addElement(page)
            table.insert(menu.pageFrames, page)
        end
    end
    menu.pageMapOverview.ingameMap = {
        zoom = function(self, dir, target) self.zoomTarget = target end,
        setCenterToWorldPosition = function(self, x, z) self.center = {x, z} end
    }
    g_inGameMenu = menu
    return menu
end

---------------------------------------------------------------------------------------------------
-- Karte, Kunden, Waren, Shop
---------------------------------------------------------------------------------------------------

local NPCS = {{name = "FARMER", title = "Noah"}, {name = "GRANDPA", title = "Opa Walter"}, {name = "HELPER", title = "Lisa"},
    {name = "FORESTER", title = "Ben"}, {name = "ANIMAL_DEALER", title = "Maximiliane Oberhuber-Schmitt"}}
for _, npc in ipairs(NPCS) do
    function npc:getImageFilename() return "npc_" .. self.name .. ".dds" end
end
g_npcManager = {getNPCByName = function(self, name)
    for _, npc in ipairs(NPCS) do if npc.name == name then return npc end end
    return nil
end}
g_fieldManager.fields = {}
for i = 1, 40 do
    local field = Field.new(i == 40 and 999 or i, i * 10, i * 20, 5)
    field.posX, field.posZ = field.x, field.z
    field.farmland = {npc = NPCS[(i - 1) % #NPCS + 1], getNPC = function(self) return self.npc end}
    table.insert(g_fieldManager.fields, field)
end

local FILL_TYPES = {WHEAT = "Weizen", BARLEY = "Gerste", CANOLA = "Raps", FLOUR = "Mehl", GRASS = "Gras", SUNFLOWERSEEDS = "Sonnenblumenkerne aus Eigenanbau"}
g_fillTypeManager = {
    getFillTypeByName = function(self, name)
        return FILL_TYPES[name] ~= nil and {name = name, title = FILL_TYPES[name], hudOverlayFilename = "hud_" .. name .. ".dds"} or nil
    end,
    -- der Name dient hier auch als Nummer
    getFillTypeIndexByName = function(self, name) return FILL_TYPES[name] ~= nil and name or nil end,
    getFillTypeTitleByIndex = function(self, index) return FILL_TYPES[index] end
}
g_fruitTypeManager = {getFruitTypeByName = function(self, name)
    return FILL_TYPES[name] ~= nil and name ~= "FLOUR" and {name = name, fillType = self.fill(name)} or nil
end, fill = function(name) return g_fillTypeManager:getFillTypeByName(name) end}
function g_i18n:formatNumber(v, decimals) return string.format("%." .. (decimals or 0) .. "f", v) end

local ITEMS = {}
local function item(file, name, more)
    ITEMS[file] = more or {}
    ITEMS[file].name, ITEMS[file].imageFilename = name, "store_" .. file
    return {filename = file, configurations = {}}
end
local GROUPS = {
    small = {item("tractorS.xml", "Fendt 200 Vario"), item("toolS.xml", "Amazone Cenio 3000")},
    medium = {item("combine.xml", "Claas Trion 750"), item("header.xml", "Claas Vario 770"), item("trailer.xml", "Krampe Bandit 750"),
        item("tractorM.xml", "New Holland T7.315 HD Blue Power", {configurations = {design = {[2] = {vehicleIcon = "store_tractorM_2.dds"}}}}),
        item("wheels.xml", "Horsch Leeb 6.300 PT Zwillingsreifen")},
    large = {item("combineL.xml", "John Deere X9 1100"), item("headerL.xml", "John Deere HD50R")}
}
GROUPS.medium[4].configurations.design = 2
g_storeManager.getItemByXMLFilename = function(self, file) return ITEMS[file] end
g_missionManager.getVehicleGroupFromIdentifier = function(self, typeName, size, id)
    return typeName ~= "stonePickMission" and id == 1 and GROUPS[size] or nil
end

g_farmManager = {farms = {[1] = {farmId = 1, name = "Hof Nord"}, [2] = {farmId = 2, name = "Hof Mitte"}}}
function g_farmManager:getFarmById(id) return self.farms[id] end

local mission = g_currentMission
W.farmId, W.permission, W.marks = 1, true, {}
function mission:getFarmId() return W.farmId end
function mission:getHasPlayerPermission(name) return name == "manageContracts" and W.permission end
function mission:addMapHotspot(h) W.marks[h] = true end
function mission:removeMapHotspot(h) W.marks[h] = nil end
function mission:setMapTargetHotspot(h) self.currentMapTargetHotspot = h end
mission.environment = {currentPeriod = 6, currentDay = 1, dayTime = 0}
AbstractFieldMissionHotspot = {new = function()
    return {setField = function(self, field) self.field = field end, delete = function(self) self.deleted = true end}
end}
local mill = {getUniqueId = function() return "mill1" end, getOwnerFarmId = function() return 0 end, rootNode = {x = 505, z = 605},
    spec_hotspots = {mapHotspots = {{getWorldPosition = function() return 500, 600 end}}}}
mission.placeableSystem = {getPlaceableByUniqueId = function(self, id) return id == "mill1" and mill or nil end}
W.mill = {isSellingPoint = true, owningPlaceable = mill, getName = function() return "Getreidemuehle Goldcrest Valley" end,
    getEffectiveFillTypePrice = function() return 0.5 end}
W.stations = {W.mill}
mission.storageSystem = {getUnloadingStations = function() return W.stations end}

return W

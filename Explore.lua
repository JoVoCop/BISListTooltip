local _, ns = ...

-- A read-only window for browsing a list by build, built from Blizzard's own frame templates so it looks like the rest of
-- the UI and picks up whatever skins the player uses.
local Explore = {}
ns.Explore = Explore

local FRAME_NAME = "BISListTooltipExplorer"
local TITLE = "BIS List Tooltip"
local ICON_PATH = "Interface\\AddOns\\BISListTooltip\\Media\\Icon"
local QUESTION_MARK = "Interface\\Icons\\INV_Misc_QuestionMark"
local HIGHLIGHT = "Interface\\QuestFrame\\UI-QuestTitleHighlight"
local SEARCH_HINT = "Search items, builds or labels"
local NO_LISTS_TEXT = "You have no lists yet. Import one in the options."
local BROKEN_LIST_TEXT = "This list could not be read. Try importing it again."
local NO_MATCH_TEXT = 'Nothing in this list matches "%s".'
local EMPTY_BUILD_TEXT = "This build has no items in this list."
local LOADING_NAME = "Loading item %d..."

local WIDTH, HEIGHT = 860, 580
local TOP_BAR_Y = -30
-- The list picker starts clear of the round portrait, or near the edge when the portrait is hidden.
local PORTRAIT_GAP = 64
local EDGE_GAP = 12
local RAIL_WIDTH = 200
-- Only a fallback: the item area takes the width its scroll frame really has, which depends on the template.
local CONTENT_WIDTH = WIDTH - RAIL_WIDTH - 70
local CLASS_ROW = 24
local BUILD_ROW = 20
local SLOT_ROW = 26
local ITEM_ROW = 24
local ITEM_ICON = 20
local LABEL_WIDTH = 180
local KIND_WIDTH = 90

-- These slots mix kinds of weapon, so each line says which kind it is, as on bislist.io.
local MIXED_KIND_GROUPS = { weapon = true, ["main-hand"] = true, ["off-hand"] = true }

local frame
local widgets = {}
local pools = { classHeaders = {}, buildButtons = {}, slotHeaders = {}, itemRows = {} }
local modelCache = {}
local primed = {}
local tokenOf
local selectedListId, selectedBuildKey
local query = ""
local refreshQueued = false
-- EllesmereUI's skinning facade, handed over when EllesmereUI is installed and its skinning is on for this addon.
local skin
-- How each pooled region is skinned; filled in with the skin code below.
local skinPooled

local function escapePipes(text)
  return (tostring(text):gsub("|", "||"))
end

local function hasTemplate(name)
  return C_XMLUtil ~= nil and C_XMLUtil.GetTemplateInfo ~= nil and C_XMLUtil.GetTemplateInfo(name) ~= nil
end

-- A template's child region (Inset, TitleText, ...) when it has one.
local function child(region, key)
  local value = region[key]
  if type(value) == "table" then return value end
end

local function firstTemplate(...)
  for index = 1, select("#", ...) do
    local name = select(index, ...)
    if hasTemplate(name) then return name end
  end
end

local function classIcon(token, size)
  if not CreateAtlasMarkup then return "" end
  return CreateAtlasMarkup("classicon-" .. token:lower(), size, size) .. " "
end

local function classColor(token)
  local color = RAID_CLASS_COLORS and RAID_CLASS_COLORS[token]
  if color then return color.r, color.g, color.b end
  return 1, 1, 1
end

-- Item data -----------------------------------------------------------------------------------------------------------

local function getItemInfo(item)
  local lookup = (C_Item and C_Item.GetItemInfo) or GetItemInfo
  if not lookup then return nil end
  return lookup(item)
end

-- An entry with a bonus is a random suffix; asking for the item with that bonus gives its full name ("... of Shadow Wrath").
local function itemKey(entry)
  if not entry.bonusId then return entry.itemId end
  local fields = { entry.itemId }
  for _ = 2, 12 do fields[#fields + 1] = "" end
  fields[#fields + 1] = 1
  fields[#fields + 1] = entry.bonusId
  return "item:" .. table.concat(fields, ":")
end

local function itemInfo(entry)
  local name, link, quality, _, _, _, _, _, _, icon = getItemInfo(itemKey(entry))
  return name, link, quality, icon
end

local function itemIcon(entry, loadedIcon)
  if loadedIcon then return loadedIcon end
  local lookup = (C_Item and C_Item.GetItemIconByID) or GetItemIcon
  return (lookup and lookup(entry.itemId)) or QUESTION_MARK
end

local function itemKind(entry)
  if not MIXED_KIND_GROUPS[entry.slotGroup] then return nil end
  local lookup = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
  if not lookup then return nil end
  local _, _, _, equipLoc = lookup(entry.itemId)
  return equipLoc and equipLoc ~= "" and _G[equipLoc] or nil
end

local function tokenIdFor(entry)
  tokenOf = tokenOf or ns.ExploreData.TokensByReward(ns.TokenRewards)
  return tokenOf[entry.itemId]
end

-- Nil for an item that comes from no token, and until the game has loaded the token.
local function tokenName(entry)
  local tokenId = tokenIdFor(entry)
  return tokenId and (getItemInfo(tokenId)) or nil
end

-- Asks the game for every item in the list, and the tokens they come from, once, so names are there to show and to search.
local function primeItems(listId, model)
  if primed[listId] then return end
  primed[listId] = true
  local request = C_Item and C_Item.RequestLoadItemDataByID
  if not request then return end
  local requestedTokens = {}
  for _, itemId in ipairs(model.itemIds) do
    request(itemId)
    local tokenId = tokenIdFor({ itemId = itemId })
    if tokenId and not requestedTokens[tokenId] then
      requestedTokens[tokenId] = true
      request(tokenId)
    end
  end
end

-- Lists ---------------------------------------------------------------------------------------------------------------

local function getModel(record)
  local cached = modelCache[record.listId]
  if cached and cached.version == record.version then return cached.model or nil end
  local payload = ns.ImportString.Decode(record.importString)
  modelCache[record.listId] = { version = record.version, model = payload and ns.ExploreData.Build(payload) or false }
  return modelCache[record.listId].model or nil
end

-- The list shown when the window opens: the one asked for, else the one already shown, else the first list in tooltips.
local function chooseList(listId)
  if listId and ns.Lists.Get(listId) then return listId end
  if selectedListId and ns.Lists.Get(selectedListId) then return selectedListId end
  local active = ns.Lists.GetChosenLists()[1] or ns.Lists.All()[1]
  return active and active.listId or nil
end

-- The build kept when the list or search changes: the one already chosen if still shown, else the player's class, else the first.
local function chooseBuild(classes)
  local first, ownClass
  local _, playerClass = UnitClass and UnitClass("player")
  for _, class in ipairs(classes) do
    for _, shown in ipairs(class.builds) do
      if shown.build.key == selectedBuildKey then return shown end
      first = first or shown
      if not ownClass and class.classToken == playerClass and #shown.entries > 0 then ownClass = shown end
    end
  end
  return ownClass or first
end

-- Pools ---------------------------------------------------------------------------------------------------------------

local function acquire(pool, index, create, kind)
  local region = pool[index]
  if not region then
    region = create()
    pool[index] = region
    if skin then skinPooled[kind](region) end
  end
  region:Show()
  return region
end

local function releaseFrom(pool, firstUnused)
  for index = firstUnused, #pool do pool[index]:Hide() end
end

-- EllesmereUI skin ----------------------------------------------------------------------------------------------------

-- Calls one of EllesmereUI's skinning primitives if it has it; a failing call is reported and leaves that piece as it was.
local function paint(name, ...)
  if not skin or select("#", ...) == 0 or (...) == nil then return end
  local primitive = skin[name]
  if type(primitive) ~= "function" then return end
  local ok, message = pcall(primitive, ...)
  if not ok and geterrorhandler then geterrorhandler()(message) end
end

-- The selected build is marked in the user's EllesmereUI accent colour, or with the quest log's highlight without it.
local function paintSelection(texture)
  if skin and type(skin.GetAccentColor) == "function" then
    local r, g, b = skin.GetAccentColor()
    texture:SetColorTexture(r, g, b, 0.25)
    texture:SetBlendMode("BLEND")
  else
    texture:SetTexture(HIGHLIGHT)
    texture:SetBlendMode("ADD")
  end
end

skinPooled = {
  classHeaders = function(header) paint("Font", header) end,
  slotHeaders = function(header) paint("Font", header) end,
  buildButtons = function(button)
    paint("Font", button.text)
    paint("Font", button.count)
    paintSelection(button.selected)
  end,
  itemRows = function(row)
    for _, key in ipairs({ "rank", "name", "via", "kind", "label" }) do paint("Font", row[key]) end
    paint("SquareIcon", row.icon)
  end,
}

-- The round portrait hangs past the window's corner, which only suits the default frame's gold ring. Under a square
-- skin it is hidden and the list picker moves left into its space.
local function hidePortrait()
  if ButtonFrameTemplate_HidePortrait and child(frame, "PortraitContainer") then
    pcall(ButtonFrameTemplate_HidePortrait, frame)
  end
  for _, key in ipairs({ "PortraitContainer", "PortraitFrame", "portrait" }) do
    local region = child(frame, key)
    if region and region.Hide then region:Hide() end
  end
  if widgets.picker then
    widgets.picker:ClearAllPoints()
    widgets.picker:SetPoint("TOPLEFT", frame, "TOPLEFT", EDGE_GAP, TOP_BAR_Y)
  end
end

local function skinWindow()
  if not skin or not frame then return end
  paint("Shell", frame)
  hidePortrait()
  paint("CloseButton", child(frame, "CloseButton"))
  paint("Inset", child(frame, "Inset"))
  paint("EditBox", widgets.search, { padInput = true })
  if widgets.dropdown then paint("Dropdown", widgets.dropdown) end
  for _, button in ipairs({ widgets.cycler, widgets.optionsButton }) do
    paint("Button", button)
    paint("WhiteButtonLabel", button)
  end
  for _, scroll in ipairs({ widgets.railScroll, widgets.contentScroll }) do paint("ScrollBar", child(scroll, "ScrollBar")) end
  for _, text in ipairs({ widgets.buildHeading, widgets.buildSummary, widgets.message }) do paint("Font", text) end
  for kind, pool in pairs(pools) do
    for _, region in ipairs(pool) do skinPooled[kind](region) end
  end
end

-- EllesmereUI calls this once at login when its skinning is on for this addon; the window is built later, on first open,
-- so the facade is kept and used then and for every pooled row made afterwards.
if EllesmereUI and EllesmereUI.RegisterSkin then
  EllesmereUI.RegisterSkin("BISListTooltip", function(facade)
    skin = facade
    skinWindow()
  end)
end

local function newClassHeader()
  local header = widgets.railContent:CreateFontString(nil, "ARTWORK", "GameFontNormal")
  header:SetJustifyH("LEFT")
  header:SetWidth(RAIL_WIDTH - 8)
  return header
end

local function newBuildButton()
  local button = CreateFrame("Button", nil, widgets.railContent)
  button:SetSize(RAIL_WIDTH - 8, BUILD_ROW)
  button:SetHighlightTexture(HIGHLIGHT, "ADD")
  button.selected = button:CreateTexture(nil, "BACKGROUND")
  paintSelection(button.selected)
  button.selected:SetAllPoints()
  button.text = button:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
  button.text:SetPoint("LEFT", button, "LEFT", 16, 0)
  button.text:SetPoint("RIGHT", button, "RIGHT", -28, 0)
  button.text:SetJustifyH("LEFT")
  button.text:SetWordWrap(false)
  button.count = button:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
  button.count:SetPoint("RIGHT", button, "RIGHT", -4, 0)
  button:SetScript("OnClick", function(self) Explore.SelectBuild(self.buildKey) end)
  return button
end

local function newSlotHeader()
  local header = widgets.content:CreateFontString(nil, "ARTWORK", "GameFontNormal")
  header:SetJustifyH("LEFT")
  return header
end

local function showItemTooltip(row)
  if not GameTooltip then return end
  GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
  if row.link then
    GameTooltip:SetHyperlink(row.link)
  elseif GameTooltip.SetItemByID then
    GameTooltip:SetItemByID(row.itemId)
  end
  GameTooltip:Show()
end

local function newItemRow()
  local row = CreateFrame("Button", nil, widgets.content)
  row:SetSize(CONTENT_WIDTH, ITEM_ROW)
  row:SetHighlightTexture(HIGHLIGHT, "ADD")
  row:RegisterForClicks("LeftButtonUp")
  row.rank = row:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
  row.rank:SetPoint("LEFT", row, "LEFT", 0, 0)
  row.rank:SetWidth(20)
  row.rank:SetJustifyH("RIGHT")
  row.icon = row:CreateTexture(nil, "ARTWORK")
  row.icon:SetSize(ITEM_ICON, ITEM_ICON)
  row.icon:SetPoint("LEFT", row.rank, "RIGHT", 6, 0)
  row.label = row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
  row.label:SetPoint("RIGHT", row, "RIGHT", -4, 0)
  row.label:SetWidth(LABEL_WIDTH)
  row.label:SetJustifyH("RIGHT")
  row.label:SetWordWrap(false)
  row.kind = row:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
  row.kind:SetPoint("RIGHT", row.label, "LEFT", -8, 0)
  row.kind:SetWidth(KIND_WIDTH)
  row.kind:SetJustifyH("RIGHT")
  row.kind:SetWordWrap(false)
  row.name = row:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
  row.name:SetJustifyH("LEFT")
  row.name:SetWordWrap(false)
  row.via = row:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
  row.via:SetJustifyH("LEFT")
  row.via:SetWordWrap(false)
  row:SetScript("OnEnter", showItemTooltip)
  row:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
  -- Shift-click links the item in chat and Ctrl-click tries it on, like any item button.
  row:SetScript("OnClick", function(self)
    if self.link and HandleModifiedItemClick then HandleModifiedItemClick(self.link) end
  end)
  return row
end

-- Rendering -----------------------------------------------------------------------------------------------------------

local function renderRail(classes, selected)
  local y, classIndex, buildIndex = 0, 0, 0
  for _, class in ipairs(classes) do
    classIndex = classIndex + 1
    local header = acquire(pools.classHeaders, classIndex, newClassHeader, "classHeaders")
    header:SetText(classIcon(class.classToken, 16) .. (ns.Catalog.CLASS_NAMES[class.classToken] or class.classToken))
    header:SetTextColor(classColor(class.classToken))
    header:ClearAllPoints()
    header:SetPoint("TOPLEFT", widgets.railContent, "TOPLEFT", 4, -(y + 6))
    y = y + CLASS_ROW
    for _, shown in ipairs(class.builds) do
      buildIndex = buildIndex + 1
      local button = acquire(pools.buildButtons, buildIndex, newBuildButton, "buildButtons")
      button.buildKey = shown.build.key
      button.text:SetText(escapePipes(shown.build.name))
      button.count:SetText(#shown.entries)
      button.selected:SetShown(shown == selected)
      button:ClearAllPoints()
      button:SetPoint("TOPLEFT", widgets.railContent, "TOPLEFT", 4, -y)
      y = y + BUILD_ROW
    end
    y = y + 4
  end
  releaseFrom(pools.classHeaders, classIndex + 1)
  releaseFrom(pools.buildButtons, buildIndex + 1)
  widgets.railContent:SetHeight(math.max(y, 1))
end

-- Token gear is never a weapon, so its row has no kind: the name takes its own width and the token fills the space up to
-- the label's text, cut short if it is too long. Other rows keep the name clear of the kind.
local function layoutName(row, token)
  row.name:ClearAllPoints()
  row.name:SetPoint("LEFT", row.icon, "RIGHT", 6, 0)
  row.via:SetShown(token ~= nil)
  if not token then
    row.name:SetPoint("RIGHT", row.kind, "LEFT", -8, 0)
    return
  end
  row.via:SetText("via " .. escapePipes(token))
  local labelWidth = row.label:GetStringWidth()
  if type(labelWidth) ~= "number" or labelWidth > LABEL_WIDTH then labelWidth = LABEL_WIDTH end
  row.via:ClearAllPoints()
  row.via:SetPoint("LEFT", row.name, "RIGHT", 6, 0)
  row.via:SetPoint("RIGHT", row.label, "RIGHT", -(math.ceil(labelWidth) + 8), 0)
end

local function setItemRow(row, entry)
  local name, link, quality, icon = itemInfo(entry)
  row.itemId, row.link = entry.itemId, link
  row.rank:SetText(entry.rank .. ".")
  row.icon:SetTexture(itemIcon(entry, icon))
  row.kind:SetText(itemKind(entry) or "")
  row.label:SetText(escapePipes(entry.label))
  if name then
    row.name:SetText(name)
    local color = ITEM_QUALITY_COLORS and quality and ITEM_QUALITY_COLORS[quality]
    if color then row.name:SetTextColor(color.r, color.g, color.b) else row.name:SetTextColor(1, 1, 1) end
  else
    row.name:SetText(LOADING_NAME:format(entry.itemId))
    row.name:SetTextColor(0.5, 0.5, 0.5)
  end
  layoutName(row, tokenName(entry))
end

-- The visible width of the item area, so rows end where the scroll frame clips them rather than past it.
local function contentWidth()
  local width = widgets.contentScroll and widgets.contentScroll:GetWidth()
  if type(width) == "number" and width > 0 then return width end
  return CONTENT_WIDTH
end

local function renderBuild(shown)
  local build = shown.build
  local width = contentWidth()
  widgets.content:SetWidth(width)
  widgets.message:SetWidth(width)
  widgets.buildHeading:SetText(classIcon(build.classToken, 20) .. escapePipes(build.name))
  widgets.buildHeading:SetTextColor(classColor(build.classToken))
  local count = #shown.entries
  widgets.buildSummary:SetText(("%s, %d %s"):format(ns.Catalog.CLASS_NAMES[build.classToken] or build.classToken, count, count == 1 and "item" or "items"))
  widgets.buildHeading:Show()
  widgets.buildSummary:Show()

  local y, slotIndex, rowIndex = 50, 0, 0
  for _, group in ipairs(ns.ExploreData.GroupBySlot(shown.entries)) do
    slotIndex = slotIndex + 1
    local header = acquire(pools.slotHeaders, slotIndex, newSlotHeader, "slotHeaders")
    header:SetText(group.label)
    header:ClearAllPoints()
    header:SetPoint("TOPLEFT", widgets.content, "TOPLEFT", 0, -(y + 8))
    y = y + SLOT_ROW
    for _, entry in ipairs(group.entries) do
      rowIndex = rowIndex + 1
      local row = acquire(pools.itemRows, rowIndex, newItemRow, "itemRows")
      setItemRow(row, entry)
      row:SetWidth(width - 4)
      row:ClearAllPoints()
      row:SetPoint("TOPLEFT", widgets.content, "TOPLEFT", 0, -y)
      y = y + ITEM_ROW
    end
  end
  releaseFrom(pools.slotHeaders, slotIndex + 1)
  releaseFrom(pools.itemRows, rowIndex + 1)
  widgets.message:SetShown(count == 0)
  widgets.message:SetText(count == 0 and EMPTY_BUILD_TEXT or "")
  widgets.message:ClearAllPoints()
  widgets.message:SetPoint("TOPLEFT", widgets.content, "TOPLEFT", 0, -56)
  widgets.content:SetHeight(math.max(y + 8, 1))
end

local function showMessage(text)
  renderRail({}, nil)
  widgets.buildHeading:Hide()
  widgets.buildSummary:Hide()
  releaseFrom(pools.slotHeaders, 1)
  releaseFrom(pools.itemRows, 1)
  widgets.message:SetText(text)
  widgets.message:ClearAllPoints()
  widgets.message:SetPoint("TOPLEFT", widgets.content, "TOPLEFT", 0, -4)
  widgets.message:Show()
  widgets.content:SetHeight(1)
end

local function listLabel(record)
  return ("%s (v%s)"):format(escapePipes(record.title), ns.Catalog.FormatVersion(record.version))
end

local function refreshListPicker(records, current)
  if widgets.dropdown then
    widgets.dropdown:SetShown(#records > 0)
    if widgets.dropdown.SetupMenu then
      widgets.dropdown:SetupMenu(function(_, root)
        for _, record in ipairs(ns.Lists.All()) do
          local listId = record.listId
          root:CreateRadio(listLabel(record), function() return selectedListId == listId end, function() Explore.SelectList(listId) end)
        end
      end)
    end
  elseif widgets.cycler then
    widgets.cycler:SetShown(#records > 0)
    widgets.cycler:SetText(current and listLabel(current) or "")
  end
end

local function refresh()
  if not frame or not frame:IsShown() then return end
  local records = ns.Lists.All()
  selectedListId = chooseList(selectedListId)
  local record = ns.Lists.Get(selectedListId)
  refreshListPicker(records, record)
  if not record then return showMessage(NO_LISTS_TEXT) end

  local model = getModel(record)
  if not model then return showMessage(BROKEN_LIST_TEXT) end
  primeItems(record.listId, model)

  local classes = ns.ExploreData.Filter(model, query, function(entry) return (itemInfo(entry)) end, tokenName)
  local selected = chooseBuild(classes)
  if not selected then return showMessage(NO_MATCH_TEXT:format(escapePipes(query))) end
  selectedBuildKey = selected.build.key
  widgets.message:Hide()
  renderRail(classes, selected)
  renderBuild(selected)
end

Explore.Refresh = refresh

-- Item names arrive a few at a time after the window asks for them, so one redraw covers each burst.
local function queueRefresh()
  if refreshQueued or not frame or not frame:IsShown() then return end
  refreshQueued = true
  local function run()
    refreshQueued = false
    refresh()
  end
  if C_Timer and C_Timer.After then C_Timer.After(0.2, run) else run() end
end

-- Window --------------------------------------------------------------------------------------------------------------

local function setTitle(window)
  if window.SetTitle then
    window:SetTitle(TITLE)
  elseif child(window, "TitleText") then
    window.TitleText:SetText(TITLE)
  elseif child(window, "TitleContainer") and child(window.TitleContainer, "TitleText") then
    window.TitleContainer.TitleText:SetText(TITLE)
  else
    local title = window:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    title:SetPoint("TOP", window, "TOP", 0, -6)
    title:SetText(TITLE)
  end
end

local function createScroll(parent)
  local template = firstTemplate("ScrollFrameTemplate", "UIPanelScrollFrameTemplate")
  local scroll = CreateFrame("ScrollFrame", nil, parent, template)
  local child = CreateFrame("Frame", nil, scroll)
  scroll:SetScrollChild(child)
  if not template then
    scroll:EnableMouseWheel(true)
    scroll:SetScript("OnMouseWheel", function(self, delta)
      local maxScroll = math.max(0, child:GetHeight() - self:GetHeight())
      self:SetVerticalScroll(math.min(maxScroll, math.max(0, self:GetVerticalScroll() - delta * ITEM_ROW * 2)))
    end)
  end
  return scroll, child
end

local function buildListPicker()
  if hasTemplate("WowStyle1DropdownTemplate") then
    local dropdown = CreateFrame("DropdownButton", nil, frame, "WowStyle1DropdownTemplate")
    dropdown:SetWidth(280)
    dropdown:SetPoint("TOPLEFT", frame, "TOPLEFT", PORTRAIT_GAP, TOP_BAR_Y)
    widgets.dropdown = dropdown
    widgets.picker = dropdown
    return dropdown
  end
  -- Without the dropdown template, a button that cycles through the lists keeps choosing possible.
  local cycler = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
  cycler:SetSize(280, 22)
  cycler:SetPoint("TOPLEFT", frame, "TOPLEFT", PORTRAIT_GAP, TOP_BAR_Y)
  widgets.picker = cycler
  cycler:SetScript("OnClick", function()
    local records = ns.Lists.All()
    for index, record in ipairs(records) do
      if record.listId == selectedListId then
        Explore.SelectList((records[index + 1] or records[1]).listId)
        return
      end
    end
  end)
  widgets.cycler = cycler
  return cycler
end

local function buildSearchBox(anchor)
  local template = firstTemplate("SearchBoxTemplate", "InputBoxTemplate")
  local box = CreateFrame("EditBox", nil, frame, template)
  box:SetSize(220, 20)
  box:SetAutoFocus(false)
  box:SetPoint("LEFT", anchor, "RIGHT", 16, 0)
  if child(box, "Instructions") then box.Instructions:SetText(SEARCH_HINT) end
  -- Hooked rather than set, so the template keeps its own placeholder and clear button behaviour.
  local function onTextChanged(self) Explore.SetQuery(self:GetText()) end
  if box.HookScript then box:HookScript("OnTextChanged", onTextChanged) else box:SetScript("OnTextChanged", onTextChanged) end
  box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
  widgets.search = box
end

local function buildOptionsButton()
  local button = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
  button:SetSize(100, 22)
  button:SetText("Options")
  button:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -12, TOP_BAR_Y)
  button:SetScript("OnClick", function() Explore.OpenOptions() end)
  widgets.optionsButton = button
end

local function createWindow()
  local template = firstTemplate("ButtonFrameTemplate", "PortraitFrameTemplate", "BasicFrameTemplateWithInset")
  frame = CreateFrame("Frame", FRAME_NAME, UIParent, template)
  frame:SetSize(WIDTH, HEIGHT)
  frame:SetPoint("CENTER")
  frame:SetFrameStrata("HIGH")
  frame:SetToplevel(true)
  frame:SetClampedToScreen(true)
  frame:SetMovable(true)
  frame:EnableMouse(true)
  frame:RegisterForDrag("LeftButton")
  frame:SetScript("OnDragStart", frame.StartMoving)
  frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
  frame:Hide()
  -- Escape closes it like any other window.
  if UISpecialFrames then table.insert(UISpecialFrames, FRAME_NAME) end

  if template == "ButtonFrameTemplate" and ButtonFrameTemplate_HideButtonBar then ButtonFrameTemplate_HideButtonBar(frame) end
  setTitle(frame)
  if frame.SetPortraitToAsset then frame:SetPortraitToAsset(ICON_PATH) end
  if not template then
    local background = frame:CreateTexture(nil, "BACKGROUND")
    background:SetAllPoints()
    background:SetColorTexture(0, 0, 0, 0.85)
    local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, 0)
  end

  buildSearchBox(buildListPicker())
  buildOptionsButton()

  local inset = child(frame, "Inset")
  local area = inset or frame
  local rail
  rail, widgets.railContent = createScroll(area)
  widgets.railScroll = rail
  rail:SetPoint("TOPLEFT", area, "TOPLEFT", 4, inset and -6 or -60)
  rail:SetPoint("BOTTOMLEFT", area, "BOTTOMLEFT", 4, 6)
  rail:SetWidth(RAIL_WIDTH)
  widgets.railContent:SetSize(RAIL_WIDTH, 1)

  local divider = area:CreateTexture(nil, "ARTWORK")
  divider:SetColorTexture(1, 1, 1, 0.12)
  divider:SetWidth(1)
  divider:SetPoint("TOPLEFT", rail, "TOPRIGHT", 24, 0)
  divider:SetPoint("BOTTOMLEFT", rail, "BOTTOMRIGHT", 24, 0)

  local scroll
  scroll, widgets.content = createScroll(area)
  widgets.contentScroll = scroll
  -- The scroll frame's width is only known once the window is laid out, so a change redraws the rows to fit.
  if scroll.HookScript then scroll:HookScript("OnSizeChanged", queueRefresh) end
  scroll:SetPoint("TOPLEFT", divider, "TOPRIGHT", 12, 0)
  scroll:SetPoint("BOTTOMRIGHT", area, "BOTTOMRIGHT", -28, 6)
  widgets.content:SetSize(CONTENT_WIDTH, 1)

  widgets.buildHeading = widgets.content:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
  widgets.buildHeading:SetPoint("TOPLEFT", widgets.content, "TOPLEFT", 0, -4)
  widgets.buildSummary = widgets.content:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
  widgets.buildSummary:SetPoint("TOPLEFT", widgets.buildHeading, "BOTTOMLEFT", 0, -4)
  widgets.message = widgets.content:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
  widgets.message:SetJustifyH("LEFT")
  widgets.message:SetWidth(CONTENT_WIDTH)

  frame:RegisterEvent("GET_ITEM_INFO_RECEIVED")
  frame:SetScript("OnEvent", queueRefresh)
  skinWindow()
end

-- Public --------------------------------------------------------------------------------------------------------------

function Explore.Init()
  ns.Lists.OnChange(function() refresh() end)
end

function Explore.SelectList(listId)
  if not ns.Lists.Get(listId) then return end
  if listId ~= selectedListId then selectedBuildKey = nil end
  selectedListId = listId
  refresh()
end

function Explore.SelectBuild(buildKey)
  selectedBuildKey = buildKey
  refresh()
end

function Explore.SetQuery(text)
  query = text or ""
  refresh()
end

-- Opens the window, on the given list if there is one. The options panel closes so the two never sit on top of each other.
function Explore.Open(listId)
  if not frame then createWindow() end
  if SettingsPanel and SettingsPanel.IsShown and SettingsPanel:IsShown() and HideUIPanel then HideUIPanel(SettingsPanel) end
  if listId then Explore.SelectList(listId) end
  selectedListId = chooseList(selectedListId)
  frame:Show()
  refresh()
end

function Explore.Close()
  if frame then frame:Hide() end
end

function Explore.IsShown()
  return frame ~= nil and frame:IsShown()
end

function Explore.OpenOptions()
  Explore.Close()
  if ns.Options and ns.Options.Open then ns.Options.Open() end
end

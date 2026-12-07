local _, ns = ...

local Options = {}
ns.Options = Options

local CATEGORY_NAME = "BIS List Tooltip"
local UNAVAILABLE_MESSAGE = "BIS List Tooltip: options are unavailable on this client."
local REMOVE_PROMPT = 'Remove "%s"?\n\nThis removes it for all characters on this account.'
local NOTICES_LABEL = "Tell me when a guildmate has a newer version of one of my lists"
local BLANK_BEFORE_LABEL = "Add a blank line before the list"
local BLANK_AFTER_LABEL = "Add a blank line after the list"
local IMPORT_HINT ="Copy an import string from bislist.io and paste it here."
local NO_LISTS_TEXT = "No lists yet. Import one below."
local ENABLED_LABEL = "Enabled"
local EXPLORE_LABEL = "Explore lists"
local EXPLORE_BUTTON_WIDTH = 130
local OFF_TEXT = "BIS List Tooltip is disabled on this character. No BIS List information will be added to tooltips."
-- Grey even while the checkbox is enabled, so it reads as a note on the list rather than part of its title.
local DEFAULT_TAG = " |cff9d9d9d- Default|r"
local CLASSES_HINT = "Only classes checked will have their gear shown on tooltips. If a list contains gear for a class not checked, that information won't be shown in the tooltip."
local ACTIVE_LISTS_HINT = "Tick the lists whose BIS lines appear in item tooltips on this character."
local SEVERAL_WARNING = "WARNING: Displaying multiple lists at once may cause tooltips to get very long. It's recommended to only show one list at a time."

local MARGIN = 16
local ROW_HEIGHT = 36
local SECTION_GAP = 18
-- The full-width sections sit further below the two columns so they read as a separate area.
local FULL_SECTION_GAP = 30
local HEADER_HEIGHT = 32
local DIVIDER_ATLAS = "Options_HorizontalDivider"
local IMPORT_WIDTH = 560
local LEFT_WIDTH = 330
local COLUMN_GAP = 30
local CHECK_SIZE = 24
local CHECK_ROW = 24
local CHECK_TEXT_INDENT = CHECK_SIZE + 4
local IMPORT_LINES = 6
local IMPORT_LINE_HEIGHT = 14
local STATUS_LINE_HEIGHT = 18
local ICON_SIZE = 16

local GREEN = { 0.3, 1, 0.3 }
local RED = { 1, 0.3, 0.3 }
local YELLOW = { 1, 0.82, 0 }

local category
local panel
local scroll
local content
local blocks = {}
local rowFrames = {}
local classChecks = {}
local listChecks = {}
local widgets = {}

local function escapePipes(text)
  -- Pipes in a title would otherwise be read as colour/hyperlink escapes.
  return (tostring(text):gsub("|", "||"))
end

local function hasTemplate(name)
  return C_XMLUtil ~= nil and C_XMLUtil.GetTemplateInfo ~= nil and C_XMLUtil.GetTemplateInfo(name) ~= nil
end

local function listLabel(record)
  return ("%s (v%s)"):format(escapePipes(record.title), ns.Catalog.FormatVersion(record.version))
end

function Options.SetClassShown(token, shown)
  BISListTooltipCharDB.displayClass[token] = shown == true
end

function Options.SetEnabled(enabled)
  ns.Lists.SetEnabled(enabled == true)
  if Options.Refresh then Options.Refresh() end
end

function Options.SetListShown(listId, shown)
  ns.Lists.SetShown(listId, shown == true)
  if Options.Refresh then Options.Refresh() end
end

function Options.SetNoticesEnabled(enabled)
  BISListTooltipDB.noticesEnabled = enabled == true
end

function Options.SetBlankLineBefore(enabled)
  BISListTooltipDB.blankLineBefore = enabled == true
end

function Options.SetBlankLineAfter(enabled)
  BISListTooltipDB.blankLineAfter = enabled == true
end

function Options.ConfirmRemove(listId)
  local record = ns.Lists.Get(listId)
  if not record then return end
  StaticPopup_Show("BISLT_CONFIRM_REMOVE", escapePipes(record.title), nil, { listId = listId })
end

local function defineDialogs()
  StaticPopupDialogs.BISLT_CONFIRM_REMOVE = {
    text = REMOVE_PROMPT,
    button1 = "Remove",
    button2 = "Cancel",
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    preferredIndex = 3,
    OnAccept = function(_, data)
      local _, fallbackMessage = ns.Lists.Remove(data.listId)
      if fallbackMessage and widgets.status then
        widgets.status:SetText(fallbackMessage)
        widgets.status:SetTextColor(YELLOW[1], YELLOW[2], YELLOW[3])
      end
      Options.Refresh()
    end,
  }
end

function Options.Import(text)
  local ok, message = ns.Lists.Import(text)
  if widgets.status then
    widgets.status:SetText(message)
    local color = ok and GREEN or RED
    widgets.status:SetTextColor(color[1], color[2], color[3])
  end
  Options.Refresh()
  return ok, message
end

-- Blocks are stacked in the column that is current when they are added; "full" blocks start below both columns.
local currentColumn = "full"

local function addBlock(region, height, gapBefore)
  local block = { region = region, height = height, gap = gapBefore or 0, column = currentColumn }
  blocks[#blocks + 1] = block
  return block
end

local COLUMN_WIDTHS = { top = IMPORT_WIDTH, left = LEFT_WIDTH, right = IMPORT_WIDTH - LEFT_WIDTH - COLUMN_GAP, full = IMPORT_WIDTH }

-- The settings panel's own divider under each heading separates the areas; a faint line stands in without the atlas.
local function newDivider(header)
  local divider = content:CreateTexture(nil, "ARTWORK")
  local hasAtlas = C_Texture ~= nil and C_Texture.GetAtlasInfo ~= nil and C_Texture.GetAtlasInfo(DIVIDER_ATLAS) ~= nil
  if hasAtlas then
    divider:SetAtlas(DIVIDER_ATLAS)
  else
    divider:SetColorTexture(1, 1, 1, 0.15)
  end
  divider:SetSize(COLUMN_WIDTHS[currentColumn], hasAtlas and 2 or 1)
  divider:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 0, -4)
  return divider
end

local function newHeader(text, gapBefore)
  local header = content:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
  header:SetText(text)
  newDivider(header)
  addBlock(header, HEADER_HEIGHT, gapBefore or SECTION_GAP)
  return header
end

local function newText(text, font)
  local label = content:CreateFontString(nil, "ARTWORK", font or "GameFontHighlight")
  label:SetJustifyH("LEFT")
  label:SetText(text)
  return label
end

-- A label longer than its column wraps instead of running into the other column.
local function newCheckbox(label, onToggle)
  local check = CreateFrame("CheckButton", nil, content, "UICheckButtonTemplate")
  -- The standard checkbox drawn at 24px, as AceGUI does, keeps option rows dense.
  check:SetSize(CHECK_SIZE, CHECK_SIZE)
  local text = check.Text
  if not text then
    text = check:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    text:SetPoint("LEFT", check, "RIGHT", 4, 0)
    check.Text = text
  end
  text:SetText(label)
  if currentColumn == "left" then
    text:SetWidth(LEFT_WIDTH - CHECK_TEXT_INDENT)
    text:SetJustifyH("LEFT")
    text:SetWordWrap(true)
  end
  check:SetScript("OnClick", function(self) onToggle(self:GetChecked() and true or false) end)
  return check
end

-- A disabled checkbox's label is greyed too, so it is plain the setting does nothing right now.
local function setCheckEnabled(check, enabled)
  check:SetEnabled(enabled)
  if check.Text then
    if enabled then check.Text:SetTextColor(1, 1, 1) else check.Text:SetTextColor(0.5, 0.5, 0.5) end
  end
end

-- One checkbox per list, pooled like the overview rows; titles that are too long are cut off rather than wrapped.
local function listCheck(index)
  local check = listChecks[index]
  if check then return check end
  local previous = currentColumn
  currentColumn = "left"
  check = newCheckbox("", function(checked) Options.SetListShown(check.listId, checked) end)
  currentColumn = previous
  check.Text:SetWordWrap(false)
  listChecks[index] = check
  return check
end

-- The master switch sits above both columns; while it is off every setting below is greyed out.
local function buildEnabledSection()
  widgets.enabled = newCheckbox(ENABLED_LABEL, Options.SetEnabled)
  addBlock(widgets.enabled, CHECK_ROW)
  widgets.offText = newText(OFF_TEXT, "GameFontDisableSmall")
  widgets.offText:SetWidth(IMPORT_WIDTH)
  widgets.offBlock = addBlock(widgets.offText, 0, 2)
  -- The way into the list explorer, level with Enabled at the top right; it works whether or not the addon is enabled.
  widgets.exploreButton = CreateFrame("Button", nil, content, "UIPanelButtonTemplate")
  widgets.exploreButton:SetSize(EXPLORE_BUTTON_WIDTH, 22)
  widgets.exploreButton:SetText(EXPLORE_LABEL)
  widgets.exploreButton:SetPoint("TOPRIGHT", content, "TOPLEFT", MARGIN + IMPORT_WIDTH, -MARGIN)
  widgets.exploreButton:SetScript("OnClick", function() Options.Explore() end)
end

local function refreshEnabledSection(enabled)
  widgets.enabled:SetChecked(enabled)
  widgets.offText:SetShown(not enabled)
  widgets.offBlock.height = enabled and 0 or 16
  local gold, grey = { 1, 0.82, 0 }, { 0.5, 0.5, 0.5 }
  local color = enabled and gold or grey
  for _, header in ipairs(widgets.columnHeaders) do header:SetTextColor(color[1], color[2], color[3]) end
  for _, hint in ipairs({ widgets.activeListsHint, widgets.classesHint }) do
    if enabled then hint:SetTextColor(1, 1, 1) else hint:SetTextColor(0.5, 0.5, 0.5) end
  end
  for token, check in pairs(classChecks) do
    check:SetEnabled(enabled)
    local classColor = RAID_CLASS_COLORS and RAID_CLASS_COLORS[token]
    if not enabled then
      check.Text:SetTextColor(0.5, 0.5, 0.5)
    elseif classColor then
      check.Text:SetTextColor(classColor.r, classColor.g, classColor.b)
    end
  end
  setCheckEnabled(widgets.blankLineBefore, enabled)
  setCheckEnabled(widgets.blankLineAfter, enabled)
  setCheckEnabled(widgets.notices, enabled)
end

local function buildActiveListControl()
  widgets.emptyText = newText(NO_LISTS_TEXT)
  widgets.emptyBlock = addBlock(widgets.emptyText, 0)
  widgets.activeListsHint = newText(ACTIVE_LISTS_HINT, "GameFontHighlightSmall")
  widgets.activeListsHint:SetWidth(LEFT_WIDTH)
  widgets.activeListsHintBlock = addBlock(widgets.activeListsHint, 0)
  widgets.listChecksAnchor = CreateFrame("Frame", nil, content)
  widgets.listChecksAnchor:SetSize(LEFT_WIDTH, CHECK_ROW)
  widgets.listChecksBlock = addBlock(widgets.listChecksAnchor, 0, 6)
  widgets.severalWarning = newText(SEVERAL_WARNING, "GameFontNormalSmall")
  widgets.severalWarning:SetTextColor(YELLOW[1], YELLOW[2], YELLOW[3])
  widgets.severalWarning:SetWidth(LEFT_WIDTH)
  widgets.severalWarningBlock = addBlock(widgets.severalWarning, 0, 4)
end

local function refreshActiveListControl(records)
  local empty = #records == 0
  local enabled = not ns.Lists.IsOff()
  widgets.emptyText:SetShown(empty)
  widgets.emptyBlock.height = empty and 20 or 0
  widgets.activeListsHint:SetShown(not empty)
  widgets.activeListsHintBlock.height = empty and 0 or 28
  -- While disabled, the list checkboxes keep showing the chosen lists, greyed out, so enabling brings them back.

  for index, record in ipairs(records) do
    local check = listCheck(index)
    check.listId = record.listId
    check.Text:SetText(listLabel(record) .. (ns.Lists.IsDefault(record.listId) and DEFAULT_TAG or ""))
    check:SetChecked(ns.Lists.IsChosen(record.listId))
    setCheckEnabled(check, enabled)
    check:ClearAllPoints()
    check:SetPoint("TOPLEFT", widgets.listChecksAnchor, "TOPLEFT", 0, -(index - 1) * CHECK_ROW)
    check:Show()
  end
  for index = #records + 1, #listChecks do listChecks[index]:Hide() end
  widgets.listChecksBlock.height = #records * CHECK_ROW

  local warned = enabled and #ns.Lists.GetActiveLists() > 1
  widgets.severalWarning:SetShown(warned)
  widgets.severalWarningBlock.height = warned and 40 or 0
end

local function buildRow()
  local row = CreateFrame("Frame", nil, content)
  row:SetSize(IMPORT_WIDTH, ROW_HEIGHT)
  row.title = row:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
  row.title:SetPoint("TOPLEFT", row, "TOPLEFT", 0, 0)
  row.title:SetJustifyH("LEFT")
  row.title:SetWordWrap(false)
  row.meta = row:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
  row.meta:SetPoint("TOPLEFT", row.title, "BOTTOMLEFT", 0, -2)
  row.remove = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
  row.remove:SetSize(80, 22)
  row.remove:SetText("Remove")
  row.remove:SetPoint("RIGHT", row, "RIGHT", 0, 0)
  row.remove:SetScript("OnClick", function() Options.ConfirmRemove(row.listId) end)
  row.explore = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
  row.explore:SetSize(80, 22)
  row.explore:SetText("Explore")
  row.explore:SetScript("OnClick", function() Options.Explore(row.listId) end)
  return row
end

local function refreshRows(records)
  for index, record in ipairs(records) do
    local row = rowFrames[index]
    if not row then
      row = buildRow()
      rowFrames[index] = row
    end
    row.listId = record.listId
    row.title:SetText(escapePipes(record.title))
    local sourceLabel = record.source == "builtin" and "Built-in" or "Imported"
    row.meta:SetText(("v%s · %s · %s"):format(ns.Catalog.FormatVersion(record.version), date("!%Y-%m-%d", record.publishedAt) or "unknown date", sourceLabel))
    local removable = record.source ~= "builtin"
    row.remove:SetShown(removable)
    -- Explore sits at the right edge, or just left of Remove on imported lists.
    row.explore:ClearAllPoints()
    if removable then
      row.explore:SetPoint("RIGHT", row.remove, "LEFT", -6, 0)
    else
      row.explore:SetPoint("RIGHT", row, "RIGHT", 0, 0)
    end
    row.title:ClearAllPoints()
    row.title:SetPoint("TOPLEFT", row, "TOPLEFT", 0, 0)
    row.title:SetPoint("RIGHT", row.explore, "LEFT", -8, 0)
    row:Show()
  end
  for index = #records + 1, #rowFrames do rowFrames[index]:Hide() end
end

local function buildImportSection()
  local editBox
  if hasTemplate("InputScrollFrameTemplate") then
    local scroll = CreateFrame("ScrollFrame", nil, content, "InputScrollFrameTemplate")
    scroll:SetSize(IMPORT_WIDTH, IMPORT_LINES * IMPORT_LINE_HEIGHT + 12)
    if scroll.CharCount then scroll.CharCount:Hide() end
    editBox = scroll.EditBox
    editBox:SetWidth(IMPORT_WIDTH - 20)
    editBox:SetMaxLetters(0)
    addBlock(scroll, IMPORT_LINES * IMPORT_LINE_HEIGHT + 12)
  else
    editBox = CreateFrame("EditBox", nil, content, "InputBoxTemplate")
    editBox:SetMultiLine(true)
    editBox:SetAutoFocus(false)
    editBox:SetMaxLetters(0)
    editBox:SetFontObject("ChatFontNormal")
    editBox:SetSize(IMPORT_WIDTH, IMPORT_LINES * IMPORT_LINE_HEIGHT + 12)
    addBlock(editBox, IMPORT_LINES * IMPORT_LINE_HEIGHT + 12)
  end
  widgets.importBox = editBox

  local button = CreateFrame("Button", nil, content, "UIPanelButtonTemplate")
  button:SetSize(100, 24)
  button:SetText("Import")
  button:SetScript("OnClick", function()
    local ok = Options.Import(editBox:GetText())
    if ok then editBox:SetText("") end
  end)
  addBlock(button, 28, 6)

  widgets.status = newText("")
  -- Messages name the list and can run past the import box, so they wrap and the block grows to fit them.
  widgets.status:SetWidth(IMPORT_WIDTH)
  widgets.status:SetWordWrap(true)
  widgets.statusBlock = addBlock(widgets.status, STATUS_LINE_HEIGHT, 4)
  addBlock(newText(IMPORT_HINT, "GameFontDisableSmall"), 16, 2)
end

local function classLabel(token)
  local name = ns.Catalog.CLASS_NAMES[token] or token
  if not CreateAtlasMarkup then return name end
  return CreateAtlasMarkup("classicon-" .. token:lower(), ICON_SIZE, ICON_SIZE) .. " " .. name
end

local function buildClassSection()
  widgets.classesHint = newText(CLASSES_HINT, "GameFontHighlightSmall")
  widgets.classesHint:SetWidth(COLUMN_WIDTHS.right)
  addBlock(widgets.classesHint, 66) -- five lines in the narrow right column
  for _, token in ipairs(ns.Catalog.CLASS_TOKENS) do
    local check = newCheckbox(classLabel(token), function(checked) Options.SetClassShown(token, checked) end)
    local color = RAID_CLASS_COLORS and RAID_CLASS_COLORS[token]
    if color then check.Text:SetTextColor(color.r, color.g, color.b) end
    classChecks[token] = check
    addBlock(check, CHECK_ROW)
  end
end

local function buildTooltipSection()
  widgets.blankLineBefore = newCheckbox(BLANK_BEFORE_LABEL, Options.SetBlankLineBefore)
  addBlock(widgets.blankLineBefore, CHECK_ROW)
  widgets.blankLineAfter = newCheckbox(BLANK_AFTER_LABEL, Options.SetBlankLineAfter)
  addBlock(widgets.blankLineAfter, CHECK_ROW)
end

local function buildNoticesSection()
  widgets.notices = newCheckbox(NOTICES_LABEL, Options.SetNoticesEnabled)
  addBlock(widgets.notices, CHECK_ROW + 8) -- its label wraps to two lines in the left column
end

local function layout(rowCount)
  local x = { top = MARGIN, left = MARGIN, right = MARGIN + LEFT_WIDTH + COLUMN_GAP, full = MARGIN }
  local y = { top = MARGIN }
  local function place(block, column)
    y[column] = y[column] + block.gap
    block.region:ClearAllPoints()
    block.region:SetPoint("TOPLEFT", content, "TOPLEFT", x[block.column], -y[column])
    y[column] = y[column] + block.height
  end
  for _, block in ipairs(blocks) do
    if block.column == "top" then place(block, "top") end
  end
  y.left, y.right = y.top, y.top
  for _, block in ipairs(blocks) do
    if block.column == "left" or block.column == "right" then place(block, block.column) end
  end
  y.full = math.max(y.left, y.right)
  for _, block in ipairs(blocks) do
    if block.column == "full" then place(block, "full") end
  end
  for index = 1, rowCount do
    local row = rowFrames[index]
    row:ClearAllPoints()
    row:SetPoint("TOPLEFT", widgets.rowsAnchor, "TOPLEFT", 0, -(index - 1) * ROW_HEIGHT)
  end
  content:SetHeight(y.full + MARGIN)
end

local function refresh()
  if not panel then return end
  local records = ns.Lists.All()
  refreshActiveListControl(records)
  refreshRows(records)

  for _, block in ipairs(blocks) do
    if block.region == widgets.rowsAnchor then block.height = math.max(#records, 1) * ROW_HEIGHT end
  end
  local statusHeight = widgets.status:GetStringHeight()
  widgets.statusBlock.height = math.max(STATUS_LINE_HEIGHT, type(statusHeight) == "number" and math.ceil(statusHeight) + 4 or 0)
  layout(#records)

  local shown = BISListTooltipCharDB and BISListTooltipCharDB.displayClass or {}
  for token, check in pairs(classChecks) do check:SetChecked(shown[token] == true) end
  widgets.notices:SetChecked(BISListTooltipDB ~= nil and BISListTooltipDB.noticesEnabled == true)
  widgets.blankLineBefore:SetChecked(BISListTooltipDB ~= nil and BISListTooltipDB.blankLineBefore ~= false)
  widgets.blankLineAfter:SetChecked(BISListTooltipDB ~= nil and BISListTooltipDB.blankLineAfter ~= false)
  refreshEnabledSection(not ns.Lists.IsOff())
end

Options.Refresh = refresh

local function buildPanel()
  panel = CreateFrame("Frame")
  panel:SetScript("OnShow", function() Options.Refresh() end)

  local template = hasTemplate("ScrollFrameTemplate") and "ScrollFrameTemplate" or nil
  scroll = CreateFrame("ScrollFrame", nil, panel, template)
  scroll:SetPoint("TOPLEFT", panel, "TOPLEFT", 0, -4)
  scroll:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -28, 4)
  content = CreateFrame("Frame", nil, scroll)
  content:SetSize(IMPORT_WIDTH + 2 * MARGIN, 1)
  scroll:SetScrollChild(content)
  if not template then
    scroll:EnableMouseWheel(true)
    scroll:SetScript("OnMouseWheel", function(self, delta)
      local maxScroll = math.max(0, content:GetHeight() - self:GetHeight())
      self:SetVerticalScroll(math.min(maxScroll, math.max(0, self:GetVerticalScroll() - delta * ROW_HEIGHT)))
    end)
  end

  currentColumn = "top"
  buildEnabledSection()

  -- Settings sit in two columns; the list overview and import box need the full width below them.
  local headers = {}
  currentColumn = "left"
  headers[#headers + 1] = newHeader("Active lists")
  buildActiveListControl()

  headers[#headers + 1] = newHeader("Tooltip")
  buildTooltipSection()

  headers[#headers + 1] = newHeader("Guild update notices")
  buildNoticesSection()

  currentColumn = "right"
  headers[#headers + 1] = newHeader("Show classes")
  buildClassSection()
  widgets.columnHeaders = headers

  currentColumn = "full"
  newHeader("Manage lists", FULL_SECTION_GAP)
  widgets.rowsAnchor = CreateFrame("Frame", nil, content)
  widgets.rowsAnchor:SetSize(IMPORT_WIDTH, ROW_HEIGHT)
  addBlock(widgets.rowsAnchor, ROW_HEIGHT)

  newHeader("Import a list")
  buildImportSection()
end

function Options.Init()
  defineDialogs()
  if not Settings or not Settings.RegisterCanvasLayoutCategory then
    print(UNAVAILABLE_MESSAGE)
    return
  end

  blocks, rowFrames, classChecks, listChecks, widgets = {}, {}, {}, {}, {}
  buildPanel()
  category = Settings.RegisterCanvasLayoutCategory(panel, CATEGORY_NAME)
  Settings.RegisterAddOnCategory(category)
  ns.Lists.OnChange(refresh)
  refresh()
end

-- Opens the list explorer, on the given list if there is one; the explorer closes this panel itself.
function Options.Explore(listId)
  if ns.Explore and ns.Explore.Open then ns.Explore.Open(listId) end
end

function Options.Open()
  if not category or not Settings or not Settings.OpenToCategory then return end
  if ns.Explore and ns.Explore.Close then ns.Explore.Close() end
  Settings.OpenToCategory(category:GetID())
end

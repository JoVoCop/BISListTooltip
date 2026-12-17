local wow = require("wow")
local helpers = require("helpers")

local function listString(id, version, title, entryLines)
  local lines = { table.concat({ "H", id, tostring(version), "1761782400", "forever", title, "Author" }, "\t") }
  for _, line in ipairs(entryLines or {}) do lines[#lines + 1] = line end
  return helpers.encode(table.concat(lines, "\n"))
end

local function builtin(id, title, entryLines)
  return { listId = id, version = 1, publishedAt = 1761782400, title = title, author = "A", importString = listString(id, 1, title, entryLines) }
end

local ALPHA = builtin("a", "Alpha", {
  "E\tWARRIOR\tFury\t30\thead\t1\tBest",
  "E\tMAGE\tFire\t10\thead\t2\tAlt",
  "E\tMAGE\tFire\t11\thead\t1\tBest",
  "E\tMAGE\tFire\t12\tweapon\t1\tBest",
  "E\tMAGE\tFrost\t13\thead\t1\tFrosty",
})
local BETA = builtin("b", "Beta", { "E\tROGUE\tCombat\t40\tchest\t1\tTop" })

local NAMES = { [10] = "Hat of Alt", [11] = "Crown of Fire", [12] = "Dagger of Sparks", [13] = "Frost Cowl", [30] = "Fury Helm", [40] = "Rogue Vest", [90] = "Corrupted Helm" }

-- Item 13 has not loaded yet; the rest answer at once, as cached items do.
local function itemStubs(requested)
  return {
    C_Item = {
      GetItemInfo = function(item)
        local id = tonumber(tostring(item):match("^item:(%d+)") or item)
        if id == 13 or not NAMES[id] then return nil end
        return NAMES[id], "|Hitem:" .. id .. "|h[" .. NAMES[id] .. "]|h", 4, nil, nil, nil, nil, nil, nil, "icon" .. id
      end,
      GetItemInfoInstant = function(id) return id, "Weapon", "Daggers", id == 12 and "INVTYPE_WEAPON" or "INVTYPE_HEAD" end,
      GetItemIconByID = function(id) return "instant" .. id end,
      RequestLoadItemDataByID = function(id) requested[#requested + 1] = id end,
    },
    ITEM_QUALITY_COLORS = { [4] = { r = 0.64, g = 0.21, b = 0.93 } },
    INVTYPE_WEAPON = "One-Hand",
  }
end

local function setup(builtins, overrides)
  local requested = {}
  local all = itemStubs(requested)
  for key, value in pairs(overrides or {}) do all[key] = value end
  local ns, stubs = wow.load(all)
  ns.BuiltinLists = builtins or { ALPHA, BETA }
  ns.TokenRewards = {}
  stubs.fire("ADDON_LOADED", ns.ADDON_NAME)
  ns.Lists.EnsureActive()
  return ns, stubs, requested
end

local function shown(stubs, key)
  local result = {}
  for _, frame in ipairs(stubs.frames) do
    if rawget(frame, key) ~= nil and frame.shown then result[#result + 1] = frame end
  end
  return result
end

local function texts(frames, field)
  local result = {}
  for _, frame in ipairs(frames) do result[#result + 1] = frame[field].last.SetText[1] end
  return result
end

local function railTexts(stubs)
  local result = {}
  for _, button in ipairs(shown(stubs, "buildKey")) do
    result[#result + 1] = button.text.last.SetText[1] .. "=" .. tostring(button.count.last.SetText[1]) .. (button.selected.shown and "*" or "")
  end
  return result
end

local function textFrame(stubs, text)
  for _, frame in ipairs(stubs.frames) do
    local call = frame.last.SetText
    if call and call[1] == text and frame.shown then return frame end
  end
end

return {
  ["opening shows the first list in tooltips on the player's class, with items by slot"] = function(t)
    local ns, stubs = setup()
    ns.Explore.Open()
    t.ok(ns.Explore.IsShown())
    t.eq(railTexts(stubs), { "Fire=3*", "Frost=1", "Fury=1" })
    local rows = shown(stubs, "itemId")
    t.eq(texts(rows, "name"), { "Crown of Fire", "Hat of Alt", "Dagger of Sparks" })
    t.eq(texts(rows, "rank"), { "1.", "2.", "1." })
    t.eq(texts(rows, "label"), { "Best", "Alt", "Best" })
    t.eq(texts(rows, "kind"), { "", "", "One-Hand" })
    t.eq(rows[1].name.last.SetTextColor, { 0.64, 0.21, 0.93 })
    t.eq(rows[1].icon.last.SetTexture, { "icon11" })
    t.ok(textFrame(stubs, "Head"), "the Head slot heading is shown")
    t.ok(textFrame(stubs, "Weapon"), "the Weapon slot heading is shown")
    t.ok(textFrame(stubs, "Mage, 3 items"))
  end,

  ["an item the game has not loaded shows a placeholder, and each item is requested once"] = function(t)
    local ns, stubs, requested = setup()
    ns.Explore.Open()
    ns.Explore.SelectBuild(shown(stubs, "buildKey")[2].buildKey)
    local row = shown(stubs, "itemId")[1]
    t.eq(row.name.last.SetText, { "Loading item 13..." })
    t.eq(row.icon.last.SetTexture, { "instant13" })
    t.eq(row.name.last.SetTextColor, { 0.5, 0.5, 0.5 })
    ns.Explore.Close()
    ns.Explore.Open()
    t.eq(requested, { 30, 10, 11, 12, 13 })
  end,

  ["search narrows the builds and items, and says when nothing matches"] = function(t)
    local ns, stubs = setup()
    ns.Explore.Open()
    ns.Explore.SetQuery("helm")
    t.eq(railTexts(stubs), { "Fury=1*" })
    t.eq(texts(shown(stubs, "itemId"), "name"), { "Fury Helm" })
    ns.Explore.SetQuery("crown")
    t.eq(railTexts(stubs), { "Fire=1*" })
    ns.Explore.SetQuery("zzz")
    t.eq(railTexts(stubs), {})
    t.eq(#shown(stubs, "itemId"), 0)
    t.ok(textFrame(stubs, 'Nothing in this list matches "zzz".'))
    ns.Explore.SetQuery("")
    t.eq(#railTexts(stubs), 3)
  end,

  ["gear from a token names it, other items do not, and searching for the token finds the gear"] = function(t)
    local ns, stubs, requested = setup()
    ns.TokenRewards = { [90] = { 11, 13, 77 }, [91] = { 78 } }
    ns.Explore.Open()
    local rows = shown(stubs, "itemId")
    t.eq(texts(rows, "name"), { "Crown of Fire", "Hat of Alt", "Dagger of Sparks" })
    t.eq(rows[1].via.last.SetText, { "via Corrupted Helm" })
    t.eq({ rows[1].via.shown, rows[2].via.shown, rows[3].via.shown }, { true, false, false })
    t.eq(requested, { 30, 10, 11, 90, 12, 13 }, "the token is asked for once, and only tokens this list needs")
    ns.Explore.SetQuery("corrupted")
    t.eq(railTexts(stubs), { "Fire=1*", "Frost=1" })
    t.eq(texts(shown(stubs, "itemId"), "name"), { "Crown of Fire" })
  end,

  ["a reused row drops the token of the item it showed before"] = function(t)
    local ns, stubs = setup()
    ns.TokenRewards = { [90] = { 11 } }
    ns.Explore.Open()
    t.eq(shown(stubs, "itemId")[1].via.shown, true)
    ns.Explore.SelectBuild(shown(stubs, "buildKey")[3].buildKey)
    local row = shown(stubs, "itemId")[1]
    t.eq(row.name.last.SetText, { "Fury Helm" })
    t.eq(row.via.shown, false)
  end,

  ["choosing another list, or opening on one, shows that list"] = function(t)
    local ns, stubs = setup()
    ns.Explore.Open()
    ns.Explore.SelectList("b")
    t.eq(railTexts(stubs), { "Combat=1*" })
    ns.Explore.Close()
    ns.Explore.Open("a")
    t.eq(railTexts(stubs), { "Fire=3*", "Frost=1", "Fury=1" })
  end,

  ["with no lists the window says how to get one"] = function(t)
    local ns, stubs = setup({})
    ns.Explore.Open()
    t.ok(textFrame(stubs, "You have no lists yet. Import one in the options."))
    t.eq(#shown(stubs, "buildKey"), 0)
  end,

  ["hovering an item shows its tooltip and shift-click passes its link on"] = function(t)
    local tooltip = { calls = {} }
    for _, method in ipairs({ "SetOwner", "SetHyperlink", "SetItemByID", "Show", "Hide" }) do
      tooltip[method] = function(_, ...) tooltip.calls[#tooltip.calls + 1] = { method, ... } end
    end
    local clicked = {}
    local ns, stubs = setup(nil, { GameTooltip = tooltip, HandleModifiedItemClick = function(link) clicked[#clicked + 1] = link end })
    ns.Explore.Open()
    local row = shown(stubs, "itemId")[1]
    row.scripts.OnEnter(row)
    t.eq(tooltip.calls[2], { "SetHyperlink", "|Hitem:11|h[Crown of Fire]|h" })
    row.scripts.OnLeave(row)
    t.eq(tooltip.calls[#tooltip.calls], { "Hide" })
    row.scripts.OnClick(row)
    t.eq(clicked, { "|Hitem:11|h[Crown of Fire]|h" })
  end,

  ["the Options button closes the window and opens the options"] = function(t)
    local ns, stubs = setup()
    ns.Explore.Open()
    ns.Explore.OpenOptions()
    t.eq(ns.Explore.IsShown(), false)
    t.eq(stubs.opened, { "BIS List Tooltip" })
  end,

  ["opening the explorer closes the options panel, and opening the options closes the explorer"] = function(t)
    local hidden = {}
    local settingsPanel = { IsShown = function() return true end }
    local ns = setup(nil, { SettingsPanel = settingsPanel, HideUIPanel = function(panel) hidden[#hidden + 1] = panel end })
    ns.Explore.Open()
    t.ok(hidden[1] == settingsPanel)
    ns.Options.Open()
    t.eq(ns.Explore.IsShown(), false)
  end,

  ["the options panel opens the explorer from its top button and from each list"] = function(t)
    local ns, stubs = setup()
    local opened = {}
    local open = ns.Explore.Open
    ns.Explore.Open = function(listId) opened[#opened + 1] = tostring(listId); return open(listId) end
    local topButton = textFrame(stubs, "Explore lists")
    topButton.scripts.OnClick(topButton)
    local rows = {}
    for _, frame in ipairs(stubs.frames) do
      if rawget(frame, "explore") and frame.shown then rows[#rows + 1] = frame end
    end
    t.eq(#rows, 2)
    rows[2].explore.scripts.OnClick(rows[2].explore)
    t.eq(opened, { "nil", "b" })
    t.eq(railTexts(stubs), { "Combat=1*" })
  end,

  ["the window refreshes when lists change while it is open"] = function(t)
    local ns, stubs = setup({ ALPHA })
    ns.Explore.Open()
    ns.Lists.Import(listString("c", 1, "Gamma", { "E\tDRUID\tFeral\t50\thead\t1\tBest" }))
    ns.Explore.SelectList("c")
    t.eq(railTexts(stubs), { "Feral=1*" })
    ns.Lists.Remove("c")
    t.eq(railTexts(stubs), { "Fire=3*", "Frost=1", "Fury=1" })
  end,

  ["item rows take the width the scroll frame really has"] = function(t)
    local ns, stubs = setup()
    ns.Explore.Open()
    local scrolls = {}
    for _, frame in ipairs(stubs.frames) do if frame.last.SetScrollChild then scrolls[#scrolls + 1] = frame end end
    local itemScroll = scrolls[#scrolls]
    itemScroll.GetWidth = function() return 500 end
    ns.Explore.Refresh()
    t.eq(shown(stubs, "itemId")[1].last.SetWidth, { 496 })
    t.eq(itemScroll.last.SetScrollChild[1].last.SetWidth, { 500 })
  end,

  ["with EllesmereUI the explorer registers a skin and paints the window and its rows once opened"] = function(t)
    local registered
    local ellesmere = { RegisterSkin = function(name, apply) registered = { name = name, apply = apply } end }
    local ns, stubs = setup(nil, { EllesmereUI = ellesmere })
    t.eq(registered.name, "BISListTooltip")
    local calls = {}
    local facade = setmetatable({ GetAccentColor = function() return 0.1, 0.8, 0.6 end }, {
      __index = function(_, name) return function(region, ...) calls[#calls + 1] = { name = name, region = region, args = { ... } } end end,
    })
    registered.apply(facade)
    t.eq(#calls, 0, "nothing to paint before the window exists")
    ns.Explore.Open()
    local painted = {}
    for _, call in ipairs(calls) do painted[call.name] = (painted[call.name] or 0) + 1 end
    t.eq(painted.Shell, 1)
    t.eq(painted.EditBox, 1)
    t.eq(painted.Button, 2, "the list cycler and the Options button")
    t.eq(painted.ScrollBar, nil, "the stub scroll frames have no ScrollBar child")
    t.ok(painted.Font > 10, "headings, rail and rows take the EllesmereUI font")
    t.eq(painted.SquareIcon, 3, "one per item row")
    for _, call in ipairs(calls) do
      if call.name == "EditBox" then t.eq(call.args[1], { padInput = true }) end
    end
    local selected = shown(stubs, "buildKey")[1].selected
    t.eq(selected.last.SetColorTexture, { 0.1, 0.8, 0.6, 0.25 })
  end,

  ["a skin handed over after the window was built paints what is already there"] = function(t)
    local registered
    local ns = setup(nil, { EllesmereUI = { RegisterSkin = function(_, apply) registered = apply end } })
    ns.Explore.Open()
    local names = {}
    registered(setmetatable({}, { __index = function(_, name) return function() names[name] = true end end }))
    t.ok(names.Shell and names.SquareIcon and names.Font)
  end,

  ["without EllesmereUI the selected build uses the quest log highlight"] = function(t)
    local ns, stubs = setup()
    ns.Explore.Open()
    t.eq(shown(stubs, "buildKey")[1].selected.last.SetTexture, { "Interface\\QuestFrame\\UI-QuestTitleHighlight" })
  end,

  ["a failing skin primitive is reported and the window still works"] = function(t)
    local registered
    local reported = {}
    local ns, stubs = setup(nil, {
      EllesmereUI = { RegisterSkin = function(_, apply) registered = apply end },
      geterrorhandler = function() return function(message) reported[#reported + 1] = message end end,
    })
    registered({ Shell = function() error("shell broke") end })
    ns.Explore.Open()
    t.eq(#reported, 1)
    t.ok(reported[1]:find("shell broke", 1, true))
    t.eq(railTexts(stubs), { "Fire=3*", "Frost=1", "Fury=1" })
  end,

  ["under the EllesmereUI skin the portrait is hidden and the list picker moves to the edge"] = function(t)
    local registered
    local ns, stubs = setup(nil, { EllesmereUI = { RegisterSkin = function(_, apply) registered = apply end } })
    ns.Explore.Open()
    local picker = textFrame(stubs, "Alpha (v1)")
    t.eq(picker.last.SetPoint[4], 64)
    registered(setmetatable({}, { __index = function() return function() end end }))
    t.eq(picker.last.SetPoint[4], 12)
  end,
}

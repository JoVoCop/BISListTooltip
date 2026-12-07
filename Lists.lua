local _, ns = ...

local Lists = {}
ns.Lists = Lists

local db, charDB
local listeners = {}
local indexCache = {}

local function reportListenerError(message)
  if geterrorhandler then return geterrorhandler()(message) end
  print("BIS List Tooltip: " .. tostring(message))
end

-- A throwing listener must not abort the import/remove that triggered it or starve later listeners.
local function notify(reason, listId)
  for _, listener in ipairs(listeners) do
    xpcall(function() listener(reason, listId) end, reportListenerError)
  end
end

-- Titles are author-written and these messages are printed to chat, where "|" starts an escape sequence.
local function escapePipes(text)
  return (tostring(text):gsub("|", "||"))
end

local function withSource(record, source)
  local copy = {}
  for key, value in pairs(record) do copy[key] = value end
  copy.source = source
  return copy
end

local function builtinById(listId)
  for _, record in ipairs(ns.BuiltinLists or {}) do
    if record.listId == listId then return record end
  end
end

local function resolve(listId)
  local builtinRecord = builtinById(listId)
  local importedRecord = db.lists[listId]
  if importedRecord and (not builtinRecord or importedRecord.version > builtinRecord.version) then
    return withSource(importedRecord, "imported")
  end
  if builtinRecord then return withSource(builtinRecord, "builtin") end
end

-- Characters saved before several lists could be shown hold a single activeListId.
local function migrateActiveList()
  if type(charDB.activeLists) ~= "table" then
    charDB.activeLists = {}
    if charDB.activeListId ~= nil then
      charDB.activeLists[charDB.activeListId] = charDB.activeListTitle or charDB.activeListId
    end
  end
  charDB.activeListId, charDB.activeListTitle = nil, nil
  -- Left by test builds that had an opt-in for showing several lists.
  charDB.severalLists = nil
end

function Lists.Init(savedDb, savedCharDb)
  db, charDB = savedDb, savedCharDb
  db.lists = db.lists or {}
  migrateActiveList()
  indexCache = {}
end

function Lists.All()
  local result, seen = {}, {}
  for _, record in ipairs(ns.BuiltinLists or {}) do
    if not seen[record.listId] then
      seen[record.listId] = true
      result[#result + 1] = resolve(record.listId)
    end
  end
  local imported = {}
  for listId in pairs(db.lists) do
    if not seen[listId] then imported[#imported + 1] = resolve(listId) end
  end
  table.sort(imported, function(a, b)
    local titleA, titleB = (a.title or ""):lower(), (b.title or ""):lower()
    if titleA ~= titleB then return titleA < titleB end
    return a.listId < b.listId
  end)
  for _, record in ipairs(imported) do result[#result + 1] = record end
  return result
end

function Lists.Get(listId)
  if listId == nil then return nil end
  return resolve(listId)
end

function Lists.HeldVersion(listId)
  local record = Lists.Get(listId)
  return record and record.version or nil
end

function Lists.OnChange(listener)
  listeners[#listeners + 1] = listener
end

-- The chosen lists in the order of All(), whether or not BIS lines are off; lists no longer held are skipped.
local function chosenLists()
  local result = {}
  for _, record in ipairs(Lists.All()) do
    if charDB.activeLists[record.listId] ~= nil then result[#result + 1] = record end
  end
  return result
end

-- Choosing one list, by hand or by importing a new one, replaces the selection and turns BIS lines back on.
local function setOnlyActive(record)
  charDB.activeLists = { [record.listId] = record.title }
  charDB.off = nil
end

function Lists.SetActive(listId)
  local record = Lists.Get(listId)
  if not record then return end
  setOnlyActive(record)
  notify("active", listId)
end

-- Adds or takes away one list. Showing a list while BIS lines are off starts a new selection with just
-- that list. The last chosen list cannot be taken away: turning BIS lines off is its own setting.
function Lists.SetShown(listId, shown)
  local record = Lists.Get(listId)
  if not record then return end
  if shown then
    if charDB.off then
      setOnlyActive(record)
    else
      charDB.activeLists[listId] = record.title
    end
    notify("active", listId)
    return
  end
  if not Lists.IsChosen(listId) or #chosenLists() <= 1 then return end
  charDB.activeLists[listId] = nil
  notify("active", listId)
end

-- Hides BIS lines on this character; the chosen lists are kept so turning them back on is one click.
function Lists.SetOff()
  charDB.off = true
  notify("active", nil)
end

function Lists.IsOff()
  return charDB ~= nil and charDB.off == true
end

-- Turning BIS lines on brings back the chosen lists, or the starting list if none is held any more.
function Lists.SetEnabled(enabled)
  if not enabled then return Lists.SetOff() end
  charDB.off = nil
  if #chosenLists() == 0 then
    local first = Lists.StartingList()
    if first then setOnlyActive(first) end
  end
  local active = Lists.GetActive()
  notify("active", active and active.listId or nil)
end

-- Whether the list is chosen on this character, even while BIS lines are off.
function Lists.IsChosen(listId)
  return listId ~= nil and charDB.activeLists[listId] ~= nil and Lists.Get(listId) ~= nil
end

function Lists.GetChosenLists()
  return chosenLists()
end

function Lists.IsActive(listId)
  return not charDB.off and Lists.IsChosen(listId)
end

-- The lists the tooltip shows, in the order of All(); empty while BIS lines are off.
function Lists.GetActiveLists()
  if charDB.off then return {} end
  return chosenLists()
end

-- The first list the tooltip shows, for places that name a single list.
function Lists.GetActive()
  return Lists.GetActiveLists()[1]
end

function Lists.Import(text)
  local messages = ns.ImportString.ERROR_MESSAGES
  if type(text) ~= "string" or not text:find("%S") then return false, messages.empty end

  local payload, skippedOrCode = ns.ImportString.Decode(text)
  if not payload then return false, messages[skippedOrCode] end

  local held = Lists.HeldVersion(payload.listId)
  if held and held == payload.version then
    return false, ('You already have version %s of "%s".'):format(ns.Catalog.FormatVersion(held), escapePipes(payload.title))
  elseif held and held > payload.version then
    return false, ('You already have a newer version (%s) of "%s".'):format(ns.Catalog.FormatVersion(held), escapePipes(payload.title))
  end

  db.lists[payload.listId] = {
    listId = payload.listId,
    version = payload.version,
    publishedAt = payload.publishedAt,
    title = payload.title,
    author = payload.author,
    importString = (text:gsub("[ \t\r\n]", "")),
  }

  local message = ('Imported "%s" (version %s).'):format(escapePipes(payload.title), ns.Catalog.FormatVersion(payload.version))
  if not held then
    -- Someone already showing several lists gets the new one added; otherwise it becomes the one list shown.
    if not charDB.off and #chosenLists() > 1 then
      charDB.activeLists[payload.listId] = payload.title
      message = message .. " It is now shown in your tooltips with your other lists."
    else
      setOnlyActive(Lists.Get(payload.listId))
      message = message .. " It is now your active list."
    end
  elseif charDB.activeLists[payload.listId] ~= nil then
    charDB.activeLists[payload.listId] = payload.title
  end
  if skippedOrCode > 0 then
    message = message .. (" %d entries were skipped because this version of the addon doesn't know their class or slot. Update the addon to see them."):format(skippedOrCode)
  end
  notify("import", payload.listId)
  return true, message
end

-- The list bislist.io marks as the default, so a new character starts on the list we recommend rather than whichever sorts first.
local function startingList()
  for _, record in ipairs(ns.BuiltinLists or {}) do
    if record.isDefault then return Lists.Get(record.listId) end
  end
  return Lists.All()[1]
end
Lists.StartingList = startingList

-- Whether bislist.io marks this list as the default; the mark comes with the built-in lists.
function Lists.IsDefault(listId)
  for _, record in ipairs(ns.BuiltinLists or {}) do
    if record.listId == listId then return record.isDefault == true end
  end
  return false
end

-- Falls back to the starting list; returns the chat/status message naming what was lost and what is used now.
local function fallBackFrom(removedTitle)
  local first = startingList()
  if first then
    setOnlyActive(first)
    return ('"%s" was removed, so BIS List Tooltip is now using "%s".'):format(escapePipes(removedTitle), escapePipes(first.title))
  end
  charDB.activeLists = {}
  return ('"%s" was removed, so no list is active.'):format(escapePipes(removedTitle))
end

local function stillShownMessage(removedTitle)
  return ('"%s" was removed, so it is no longer shown in your tooltips.'):format(escapePipes(removedTitle))
end

function Lists.Remove(listId)
  local record = db.lists[listId]
  if not record then return false end
  db.lists[listId] = nil
  notify("remove", listId)
  if charDB.activeLists[listId] == nil or Lists.Get(listId) then return true end

  charDB.activeLists[listId] = nil
  local message
  if #chosenLists() == 0 then
    message = fallBackFrom(record.title or listId)
  else
    message = stillShownMessage(record.title or listId)
  end
  local active = Lists.GetActive()
  notify("active", active and active.listId or nil)
  return true, message
end

-- Drops chosen lists this account no longer holds (removed on another character) and returns what to tell the player.
function Lists.EnsureActive()
  if charDB.off then return nil end
  local missing = {}
  for listId, title in pairs(charDB.activeLists) do
    if not Lists.Get(listId) then missing[#missing + 1] = { listId = listId, title = title } end
  end
  table.sort(missing, function(a, b) return tostring(a.listId) < tostring(b.listId) end)
  for _, gone in ipairs(missing) do charDB.activeLists[gone.listId] = nil end

  if #chosenLists() > 0 then
    if #missing == 0 then return nil end
    local messages = {}
    for _, gone in ipairs(missing) do messages[#messages + 1] = stillShownMessage(gone.title or gone.listId) end
    return table.concat(messages, " ")
  end

  if #missing == 0 then
    local first = startingList()
    if first then setOnlyActive(first) end
    return nil
  end
  return fallBackFrom(missing[1].title or missing[1].listId)
end

function Lists.BuildIndex(payload)
  local classOrder = ns.Catalog.CLASS_ORDER
  local slotOrder = {}
  for position, id in ipairs(ns.Catalog.SLOT_GROUP_ORDER) do slotOrder[id] = position end
  local totals, buildPosition, buildCount = {}, {}, 0
  for _, entry in ipairs(payload.entries) do
    local buildKey = entry.classToken .. "\0" .. entry.build:lower()
    if not buildPosition[buildKey] then
      buildCount = buildCount + 1
      buildPosition[buildKey] = buildCount
    end
    local key = buildKey .. "\0" .. entry.slotGroup
    totals[key] = (totals[key] or 0) + 1
  end

  local index = {}
  for _, entry in ipairs(payload.entries) do
    local forItem = index[entry.itemId]
    if not forItem then
      forItem = {}
      index[entry.itemId] = forItem
    end
    local buildKey = entry.classToken .. "\0" .. entry.build:lower()
    forItem[#forItem + 1] = {
      classToken = entry.classToken,
      build = entry.build,
      label = entry.label,
      rank = entry.rank,
      total = totals[buildKey .. "\0" .. entry.slotGroup],
      slotGroup = entry.slotGroup,
      bonusId = entry.bonusId,
      buildPosition = buildPosition[buildKey],
    }
  end

  -- table.sort is unstable, so the slot group is the final tie-break to keep tooltip order deterministic.
  for _, forItem in pairs(index) do
    table.sort(forItem, function(a, b)
      if a.classToken ~= b.classToken then return (classOrder[a.classToken] or math.huge) < (classOrder[b.classToken] or math.huge) end
      if a.buildPosition ~= b.buildPosition then return a.buildPosition < b.buildPosition end
      if a.rank ~= b.rank then return a.rank < b.rank end
      if a.label ~= b.label then return a.label < b.label end
      return (slotOrder[a.slotGroup] or math.huge) < (slotOrder[b.slotGroup] or math.huge)
    end)
  end
  return index
end

-- One cached index per list, rebuilt when that list's version changes.
function Lists.GetIndex(record)
  if not record then return nil end

  local cached = indexCache[record.listId]
  if cached and cached.version == record.version then return cached.index or nil end

  local payload = ns.ImportString.Decode(record.importString)
  -- false marks a failed decode so a broken record isn't re-decoded on every hover.
  indexCache[record.listId] = { version = record.version, index = payload and Lists.BuildIndex(payload) or false }
  return indexCache[record.listId].index or nil
end

-- The index of the given record, or of the first active list.
function Lists.GetActiveIndex(activeRecord)
  return Lists.GetIndex(activeRecord or Lists.GetActive())
end

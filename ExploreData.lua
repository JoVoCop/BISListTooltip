local _, ns = ...

-- The list explorer's view of a list: builds grouped by class, each build's items grouped by slot, and a search filter.
local ExploreData = {}
ns.ExploreData = ExploreData

local function slotPositions()
  local positions = {}
  for position, id in ipairs(ns.Catalog.SLOT_GROUP_ORDER) do positions[id] = position end
  return positions
end

-- Builds come in class order, then in the order the list first names them, as bislist.io shows them.
function ExploreData.Build(payload)
  local slotOrder = slotPositions()
  local byClass, byKey, itemIds, seenItems = {}, {}, {}, {}
  for _, entry in ipairs(payload.entries) do
    local key = entry.classToken .. "\0" .. entry.build:lower()
    local build = byKey[key]
    if not build then
      build = { key = key, classToken = entry.classToken, name = entry.build, entries = {} }
      byKey[key] = build
      byClass[entry.classToken] = byClass[entry.classToken] or {}
      table.insert(byClass[entry.classToken], build)
    end
    build.entries[#build.entries + 1] = {
      itemId = entry.itemId, bonusId = entry.bonusId, slotGroup = entry.slotGroup, rank = entry.rank, label = entry.label,
    }
    if not seenItems[entry.itemId] then
      seenItems[entry.itemId] = true
      itemIds[#itemIds + 1] = entry.itemId
    end
  end

  local classes = {}
  for _, token in ipairs(ns.Catalog.CLASS_TOKENS) do
    local builds = byClass[token]
    if builds then
      for _, build in ipairs(builds) do
        -- table.sort is unstable, so the item ID is the final tie-break.
        table.sort(build.entries, function(a, b)
          local slotA, slotB = slotOrder[a.slotGroup] or math.huge, slotOrder[b.slotGroup] or math.huge
          if slotA ~= slotB then return slotA < slotB end
          if a.rank ~= b.rank then return a.rank < b.rank end
          if a.label ~= b.label then return a.label < b.label end
          return a.itemId < b.itemId
        end)
      end
      classes[#classes + 1] = { classToken = token, builds = builds }
    end
  end
  return { classes = classes, itemIds = itemIds }
end

local function contains(text, query)
  return text ~= nil and text:lower():find(query, 1, true) ~= nil
end

-- Searches as you type, ignoring case. A build or class whose name matches keeps all its items; otherwise a build keeps the
-- items whose name (when the game has loaded it), token, label or slot matches, and builds left with none are dropped.
-- itemName(entry) returns the item's name or nil; tokenName(entry), if given, the name of the token it comes from or nil.
function ExploreData.Filter(model, query, itemName, tokenName)
  local text = (query or ""):gsub("^%s+", ""):gsub("%s+$", ""):lower()
  local classes = {}
  for _, class in ipairs(model.classes) do
    local className = ns.Catalog.CLASS_NAMES[class.classToken]
    local builds = {}
    for _, build in ipairs(class.builds) do
      local entries
      if text == "" or contains(build.name, text) or contains(className, text) then
        entries = build.entries
      else
        entries = {}
        for _, entry in ipairs(build.entries) do
          if contains(itemName(entry), text) or (tokenName and contains(tokenName(entry), text))
            or contains(entry.label, text) or contains(ns.Catalog.SLOT_GROUP_LABELS[entry.slotGroup], text) then
            entries[#entries + 1] = entry
          end
        end
      end
      if text == "" or #entries > 0 then builds[#builds + 1] = { build = build, entries = entries } end
    end
    if #builds > 0 then classes[#classes + 1] = { classToken = class.classToken, builds = builds } end
  end
  return classes
end

-- Which token each reward comes from. A reward of several tokens gets the lowest token ID, so the choice never varies.
function ExploreData.TokensByReward(tokenRewards)
  local tokenOf = {}
  for tokenId, rewards in pairs(tokenRewards or {}) do
    for _, rewardId in ipairs(rewards) do
      if not tokenOf[rewardId] or tokenId < tokenOf[rewardId] then tokenOf[rewardId] = tokenId end
    end
  end
  return tokenOf
end

-- Entries already sorted by slot become one group per slot, in slot order.
function ExploreData.GroupBySlot(entries)
  local groups, current = {}, nil
  for _, entry in ipairs(entries) do
    if not current or current.slotGroup ~= entry.slotGroup then
      current = { slotGroup = entry.slotGroup, label = ns.Catalog.SLOT_GROUP_LABELS[entry.slotGroup] or entry.slotGroup, entries = {} }
      groups[#groups + 1] = current
    end
    current.entries[#current.entries + 1] = entry
  end
  return groups
end

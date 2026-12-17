local wow = require("wow")

local function entry(classToken, build, itemId, slotGroup, rank, label, bonusId)
  return { classToken = classToken, build = build, itemId = itemId, slotGroup = slotGroup, rank = rank, label = label, bonusId = bonusId }
end

local PAYLOAD = {
  entries = {
    entry("WARRIOR", "Fury", 30, "head", 1, "Best"),
    entry("MAGE", "Fire", 11, "neck", 1, "Best"),
    entry("MAGE", "Fire", 10, "head", 2, "Alt"),
    entry("MAGE", "Frost", 12, "head", 1, "Best"),
    entry("MAGE", "fire", 13, "head", 1, "Best", 12761),
    entry("MAGE", "Fire", 11, "trinket", 1, "Pre-raid"),
  },
}

local NAMES = { [10] = "Hat of Alt", [11] = "Amulet of Fire", [12] = "Frost Cowl", [13] = "Master's Hat", [30] = "Fury Helm" }
local function itemName(e) return NAMES[e.itemId] end

local function summary(classes)
  local result = {}
  for _, class in ipairs(classes) do
    for _, shown in ipairs(class.builds) do
      local ids = {}
      for _, e in ipairs(shown.entries) do ids[#ids + 1] = e.itemId end
      result[#result + 1] = class.classToken .. ":" .. shown.build.name .. ":" .. table.concat(ids, ",")
    end
  end
  return result
end

return {
  ["Build groups builds by class order, keeps first-named order and sorts items by slot then rank"] = function(t)
    local ns = wow.load()
    local model = ns.ExploreData.Build(PAYLOAD)
    t.eq(#model.classes, 2)
    t.eq(model.classes[1].classToken, "MAGE")
    t.eq(model.classes[2].classToken, "WARRIOR")
    local fire = model.classes[1].builds[1]
    t.eq(fire.name, "Fire")
    t.eq(model.classes[1].builds[2].name, "Frost")
    local order = {}
    for _, e in ipairs(fire.entries) do order[#order + 1] = e.slotGroup .. ":" .. e.rank .. ":" .. e.itemId end
    t.eq(order, { "head:1:13", "head:2:10", "neck:1:11", "trinket:1:11" })
    t.eq(fire.entries[1].bonusId, 12761)
    t.eq(model.itemIds, { 30, 11, 10, 12, 13 })
  end,

  ["an empty search keeps every build and item"] = function(t)
    local ns = wow.load()
    local model = ns.ExploreData.Build(PAYLOAD)
    t.eq(summary(ns.ExploreData.Filter(model, "  ", itemName)), { "MAGE:Fire:13,10,11,11", "MAGE:Frost:12", "WARRIOR:Fury:30" })
  end,

  ["a search for a build or class name keeps all of its items"] = function(t)
    local ns = wow.load()
    local model = ns.ExploreData.Build(PAYLOAD)
    t.eq(summary(ns.ExploreData.Filter(model, "FROST", itemName)), { "MAGE:Frost:12" })
    t.eq(summary(ns.ExploreData.Filter(model, "warrior", itemName)), { "WARRIOR:Fury:30" })
  end,

  ["a search keeps items whose name, label or slot matches and drops builds left empty"] = function(t)
    local ns = wow.load()
    local model = ns.ExploreData.Build(PAYLOAD)
    t.eq(summary(ns.ExploreData.Filter(model, "hat", itemName)), { "MAGE:Fire:13,10" })
    t.eq(summary(ns.ExploreData.Filter(model, "pre-raid", itemName)), { "MAGE:Fire:11" })
    t.eq(summary(ns.ExploreData.Filter(model, "trinket", itemName)), { "MAGE:Fire:11" })
    t.eq(summary(ns.ExploreData.Filter(model, "nothing", itemName)), {})
  end,

  ["a search for a token keeps the items it gives"] = function(t)
    local ns = wow.load()
    local model = ns.ExploreData.Build(PAYLOAD)
    local function tokenName(e) return e.itemId == 12 and "Corrupted Helm" or nil end
    t.eq(summary(ns.ExploreData.Filter(model, "corrupted", itemName, tokenName)), { "MAGE:Frost:12" })
  end,

  ["TokensByReward maps each reward to its token, the lowest when several give it"] = function(t)
    local ns = wow.load()
    t.eq(ns.ExploreData.TokensByReward({ [901] = { 10, 11 }, [900] = { 11, 12 } }), { [10] = 901, [11] = 900, [12] = 900 })
    t.eq(ns.ExploreData.TokensByReward(nil), {})
  end,

  ["items whose names have not loaded are only found by label or slot"] = function(t)
    local ns = wow.load()
    local model = ns.ExploreData.Build(PAYLOAD)
    t.eq(summary(ns.ExploreData.Filter(model, "amulet", function() return nil end)), {})
  end,

  ["GroupBySlot makes one labelled group per slot in order"] = function(t)
    local ns = wow.load()
    local fire = ns.ExploreData.Build(PAYLOAD).classes[1].builds[1]
    local groups = ns.ExploreData.GroupBySlot(fire.entries)
    local labels = {}
    for _, group in ipairs(groups) do labels[#labels + 1] = group.label .. ":" .. #group.entries end
    t.eq(labels, { "Head:2", "Neck:1", "Trinket:1" })
  end,
}

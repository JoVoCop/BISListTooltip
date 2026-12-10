local wow = require("wow")

-- These tests read the committed Data/ files, so CI checks what a release would ship, sync pull requests included.
-- tools/sync-builtin.py validates the lists in Python; these run them through the addon's own code.

local function isPositiveInteger(value)
  return type(value) == "number" and value >= 1 and value == math.floor(value)
end

local function describeList(record, index)
  return string.format("built-in list %d (%s)", index, tostring(record.title or record.listId))
end

return {
  ["ships at least one built-in list"] = function(t)
    local ns = wow.load()
    t.ok(type(ns.BuiltinLists) == "table" and #ns.BuiltinLists > 0, "Data/BuiltinLists.lua has no lists")
  end,

  ["every built-in list has well-formed fields, a unique id and at most one is the default"] = function(t)
    local ns = wow.load()
    local seen, defaults = {}, {}
    for index, record in ipairs(ns.BuiltinLists) do
      local name = describeList(record, index)
      t.ok(type(record.listId) == "string" and record.listId ~= "", name .. ": listId is not a non-empty string")
      t.ok(not seen[record.listId], name .. ": listId " .. tostring(record.listId) .. " appears twice")
      seen[record.listId] = true
      t.ok(isPositiveInteger(record.version), name .. ": version is not a positive integer")
      t.ok(isPositiveInteger(record.publishedAt), name .. ": publishedAt is not a positive integer")
      t.ok(type(record.title) == "string" and record.title ~= "", name .. ": title is not a non-empty string")
      t.ok(type(record.author) == "string", name .. ": author is not a string")
      t.ok(record.isDefault == nil or record.isDefault == true, name .. ": isDefault is neither true nor absent")
      if record.isDefault then defaults[#defaults + 1] = record.listId end
    end
    t.ok(#defaults <= 1, "more than one default list: " .. table.concat(defaults, ", "))
  end,

  ["every built-in list decodes with the addon's parser and matches its record"] = function(t)
    local ns = wow.load()
    for index, record in ipairs(ns.BuiltinLists) do
      local name = describeList(record, index)
      local payload, skippedOrCode = ns.ImportString.Decode(record.importString)
      t.ok(payload, name .. ": import string does not decode (" .. tostring(skippedOrCode) .. ")")
      for _, field in ipairs({ "listId", "version", "publishedAt", "title", "author" }) do
        t.ok(payload[field] == record[field], string.format("%s: %s is %s in the record but %s in the import string",
          name, field, tostring(record[field]), tostring(payload[field])))
      end
      -- A skipped entry names a class or slot this build of the addon doesn't know, so it would never show in game.
      t.ok(skippedOrCode == 0, name .. ": " .. tostring(skippedOrCode) .. " entries have a class or slot the addon doesn't know")
    end
  end,

  ["every token maps to a non-empty list of reward item ids"] = function(t)
    local ns = wow.load()
    t.ok(type(ns.TokenRewards) == "table", "Data/Tokens.lua does not define ns.TokenRewards")
    for tokenId, rewards in pairs(ns.TokenRewards) do
      local name = "token " .. tostring(tokenId)
      t.ok(isPositiveInteger(tokenId), name .. ": id is not a positive integer")
      t.ok(type(rewards) == "table" and #rewards > 0, name .. ": has no rewards")
      for _, rewardId in ipairs(rewards) do
        t.ok(isPositiveInteger(rewardId), name .. ": reward " .. tostring(rewardId) .. " is not a positive integer")
      end
    end
  end,
}

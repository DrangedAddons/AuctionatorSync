-- Favorites shared with the game's own auction house favorites (the star in Browse Auctions), both
-- ways. Those live on the server, and the game only lets them be read or changed while the
-- auction house is open, so the two lists are lined up each time it opens and kept in step while
-- it stays open.
--
-- The Price List's favorites (ns.db.favorites) are the hub: a change from here also reaches
-- Auctionator (FavoriteSync.lua), and one from Auctionator reaches here.
--
-- Matching: the game names an item by an item key { itemID, itemLevel, itemSuffix }. Its key ->
-- our price key goes through Auctionator's own DBKeyFromItemKey (it knows Forever's suffix gear).
-- Our key -> its key: every key the game shows us (its favorites, search results, a star clicked
-- in its window) is remembered in ns.db.favItemKeys. Without one yet, plain items and non-suffix
-- gear use the key Auctionator itself searches with (item level and suffix 0); suffix gear waits
-- until the item turns up in a search.
--
-- ns.db.favoritesBlizzard is the set both lists agreed on last time (see FavoriteSync.lua for why).
local _, ns = ...

local AH = C_AuctionHouse
if not (AH and AH.SetFavoriteItem and AH.IsFavoriteItem and AH.FavoritesAreAvailable) then return end

local GetInstant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant

local open = false
local setting = false -- we're calling SetFavoriteItem ourselves (the hook below ignores it)
local seen = {}       -- price key -> item key: on the game's list, seen this visit
local reconcileTimer, fullSaid
local Reconcile

local function Favorites()
  ns.db.favorites = ns.db.favorites or {}
  return ns.db.favorites
end

local function ItemKeys()
  ns.db.favItemKeys = ns.db.favItemKeys or {}
  return ns.db.favItemKeys
end

local function Copy(k)
  return { itemID = k.itemID, itemLevel = k.itemLevel or 0, itemSuffix = k.itemSuffix or 0,
    battlePetSpeciesID = k.battlePetSpeciesID or 0 }
end

local function KeyText(k)
  return string.format("%d/%d/%d/%d", k.itemID or 0, k.itemLevel or 0, k.itemSuffix or 0, k.battlePetSpeciesID or 0)
end

-- The game's item key for a price key, or nil when we can't know it yet.
local function ItemKeyFor(key)
  local known = ItemKeys()[key]
  if known then return known end
  if not key:match("^%d+$") then return nil end -- suffix gear, pets: only once the game shows them
  local id = tonumber(key)
  if not GetInstant(id) then return nil end
  return { itemID = id, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 0 }
end

-- Price key for a game item key: fn(key) (gear can take a moment while the item loads).
local function PriceKeyFor(itemKey, fn)
  local U = Auctionator and Auctionator.Utilities
  if U and U.DBKeyFromItemKey then
    local ok = pcall(U.DBKeyFromItemKey, itemKey, function(keys)
      if type(keys) == "table" and keys[1] then fn(tostring(keys[1])) end
    end)
    if ok then return end
  end
  if (itemKey.battlePetSpeciesID or 0) == 0 then fn(tostring(itemKey.itemID)) end
end

-- Each change is a request to the server: at most PER_PASS a pass, the rest a second later.
local PER_PASS = 25
local sets = 0
local function Set(itemKey, on)
  if sets >= PER_PASS then
    ns.BlizzardFavoritesSoon()
    return false
  end
  sets = sets + 1
  if on and AH.HasMaxFavorites and AH.HasMaxFavorites() then
    if not fullSaid then
      fullSaid = true
      ns.Log("the auction house favorites list is full; new favorites stay in the Price List and Auctionator")
    end
    return false
  end
  setting = true
  local ok, err = pcall(AH.SetFavoriteItem, itemKey, on and true or false)
  setting = false
  if not ok then ns.Detail("auction house favorite failed: %s", tostring(err)) end
  return ok
end

-- A favorite added or removed here or in Auctionator: the game's list too, if the auction
-- house is open (otherwise the next visit lines them up).
function ns.BlizzardFavoriteToggled(key, on)
  local base = ns.db.favoritesBlizzard
  if not open or not AH.FavoritesAreAvailable() then return end
  local itemKey = ItemKeyFor(key)
  if not itemKey then return end
  if AH.IsFavoriteItem(itemKey) ~= (on and true or false) then
    if Set(itemKey, on) and on then ItemKeys()[key] = Copy(itemKey) end
  end
  if base then base[key] = on and true or nil end
end

local function Soon()
  if not open or reconcileTimer then return end
  reconcileTimer = C_Timer.NewTimer(1, function() reconcileTimer = nil Reconcile() end)
end
ns.BlizzardFavoritesSoon = Soon

-- Both lists together (the auction house must be open).
Reconcile = function()
  if not open or not AH.FavoritesAreAvailable() then return end
  sets = 0
  local favs, base = Favorites(), ns.db.favoritesBlizzard
  local shared, changed = {}, false
  -- ours: onto the game's list, or taken off it there since last time
  for key in pairs(favs) do
    local itemKey = ItemKeyFor(key)
    if not itemKey then
      if base and base[key] then shared[key] = true end -- can't check it yet: no change
    elseif AH.IsFavoriteItem(itemKey) then
      shared[key] = true
    elseif base and base[key] then
      favs[key] = nil -- unstarred in the auction house
      changed = true
      if ns.FavoriteToggled then ns.FavoriteToggled(key, false) end
    elseif Set(itemKey, true) then
      ItemKeys()[key] = Copy(itemKey)
      shared[key] = true
    end
  end
  -- unstarred here since last time, still on the game's list
  for key in pairs(base or {}) do
    if not favs[key] then
      local itemKey = ItemKeyFor(key)
      if itemKey and AH.IsFavoriteItem(itemKey) then Set(itemKey, false) end
    end
  end
  -- on the game's list only
  for key, itemKey in pairs(seen) do
    if not favs[key] and AH.IsFavoriteItem(itemKey) then
      if base and base[key] then
        Set(itemKey, false) -- unstarred here
      else
        favs[key] = true -- starred in the auction house
        shared[key] = true
        changed = true
        if ns.FavoriteToggled then ns.FavoriteToggled(key, true) end
      end
    end
  end
  ns.db.favoritesBlizzard = shared
  if changed and ns.FavoritesChanged then ns.FavoritesChanged() end
end

-- A star clicked in the game's own window.
hooksecurefunc(AH, "SetFavoriteItem", function(itemKey, on)
  if setting or type(itemKey) ~= "table" then return end
  local k = Copy(itemKey)
  PriceKeyFor(k, function(key)
    ItemKeys()[key] = k
    ns.Detail("auction house favorite %s: %s (item key %s)", on and "added" or "removed", key, KeyText(k))
    local favs = Favorites()
    if (favs[key] and true or false) ~= (on and true or false) then
      favs[key] = on and true or nil
      if ns.FavoriteToggled then ns.FavoriteToggled(key, on and true or false) end
      if ns.FavoritesChanged then ns.FavoritesChanged() end
    end
    local base = ns.db.favoritesBlizzard
    if base then base[key] = on and true or nil end
  end)
end)

-- Search results: the game's favorites (its favorites search runs by itself when the auction
-- house opens), and item keys for our favorites that don't have one yet.
local function Wanted()
  local want = {}
  for key in pairs(Favorites()) do
    if not ItemKeys()[key] then
      local id = ns.ItemIDFromKey(key)
      if id and not key:match("^%d+$") then want[id] = true end -- suffix gear and other keyed gear
    end
  end
  return want
end

local function OnResults()
  if not open or not AH.GetBrowseResults then return end
  local ok, results = pcall(AH.GetBrowseResults)
  if not ok or type(results) ~= "table" then return end
  local want = Wanted()
  local favoritesShown = AuctionHouseFrame and AuctionHouseFrame.isDisplayingFavorites
  for _, r in ipairs(results) do
    local itemKey = r.itemKey
    if itemKey and (want[itemKey.itemID] or (favoritesShown and AH.IsFavoriteItem(itemKey))) then
      local k = Copy(itemKey)
      PriceKeyFor(k, function(key)
        if AH.IsFavoriteItem(k) then seen[key] = k end
        if Favorites()[key] and not ItemKeys()[key] then ItemKeys()[key] = k end
        ns.BlizzardFavoritesSoon()
      end)
    end
  end
end

local events = CreateFrame("Frame")
events:RegisterEvent("AUCTION_HOUSE_SHOW")
events:RegisterEvent("AUCTION_HOUSE_CLOSED")
pcall(events.RegisterEvent, events, "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
pcall(events.RegisterEvent, events, "AUCTION_HOUSE_BROWSE_RESULTS_ADDED")
events:SetScript("OnEvent", function(_, event)
  local ok, err = pcall(function()
    if event == "AUCTION_HOUSE_SHOW" then
      open, seen, fullSaid = true, {}, false
      -- after the game's own favorites search has had a moment to come back
      C_Timer.After(2, function() if open then Reconcile() end end)
    elseif event == "AUCTION_HOUSE_CLOSED" then
      open = false
      if reconcileTimer then reconcileTimer:Cancel() reconcileTimer = nil end
    else
      OnResults()
    end
  end)
  if not ok then ns.Log("auction house favorites sync failed: %s", tostring(err)) end
end)

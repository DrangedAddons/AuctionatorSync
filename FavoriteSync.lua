-- Favorites shared with Auctionator, both ways. Auctionator's favourites are the first group in
-- its Selling tab ("FAVOURITES"): a list of item links, saved account-wide like ours. Ours are
-- price keys in ns.db.favorites. Auctionator's own DBKeyFromLink turns its links into the same
-- price keys, so both lists can be compared.
--
-- ns.db.favoritesShared is the set both lists agreed on last time. A key on one side only was
-- then either added there (not in the set: copy it across) or removed from the other side (in the
-- set: remove it here too). With no set yet (first run), the two lists are merged.
--
-- Auctionator's list is only ever changed the way its own Selling tab does it (table.insert /
-- table.remove on the group's list, then its "Customise.EditMade" event, which redraws the tab).
-- None of Auctionator's files are edited.
local _, ns = ...

local GetInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo

local linkKey = {}    -- Auctionator's item link -> price key (false: not an item we can key)
local pendingAdd = {} -- price key -> true: being added to Auctionator (its link is loading)
local applying = false -- we're firing Auctionator's edit event ourselves
local reconcileTimer
local Reconcile
local ReconcileSoon

local function Favorites()
  ns.db.favorites = ns.db.favorites or {}
  return ns.db.favorites
end

-- Keys that can live on both sides: anything with an item link (not battle pets).
local function Shareable(key)
  return ns.ItemString(key) ~= nil
end

-- Auctionator's favourites list, or nil if its groups aren't there (older Auctionator, not loaded).
local function AucList()
  local G = Auctionator and Auctionator.Groups
  if not (G and G.GetGroupNameByIndex and G.GetGroupList) or type(AUCTIONATOR_SELLING_GROUPS) ~= "table" then
    return nil
  end
  local ok, list = pcall(function() return G.GetGroupList(G.GetGroupNameByIndex(1)) end)
  if ok and type(list) == "table" then return list end
end

-- Tell Auctionator its list changed (its Selling tab redraws), without reacting to it ourselves.
local function Edited()
  local reg = Auctionator.Groups.CallbackRegistry
  if not reg then return end
  applying = true
  local ok, err = pcall(reg.TriggerEvent, reg, "Customise.EditMade")
  applying = false
  if not ok then ns.Detail("Auctionator favourites refresh failed: %s", tostring(err)) end
end

-- Every link in the list keyed, then fn(). Gear keys need the item loaded, so this can take a
-- moment; a link that never loads is left unkeyed after 10 s (and left alone).
local function ResolveLinks(list, fn)
  local need = {}
  for _, link in ipairs(list) do
    if linkKey[link] == nil and type(link) == "string" then need[#need + 1] = link end
  end
  local finished = false
  local function Finish()
    if finished then return end
    finished = true
    local ok, err = pcall(fn)
    if not ok then ns.Log("favourites sync with Auctionator failed: %s", tostring(err)) end
  end
  local left = #need
  if left == 0 then return Finish() end
  local DBKeyFromLink = Auctionator.Utilities and Auctionator.Utilities.DBKeyFromLink
  if not DBKeyFromLink then return end
  C_Timer.After(10, Finish)
  for _, link in ipairs(need) do
    local ok = pcall(DBKeyFromLink, link, function(keys)
      linkKey[link] = (type(keys) == "table" and keys[1]) or false
      if finished then return ReconcileSoon() end -- loaded after we gave up waiting: go again
      left = left - 1
      if left == 0 then Finish() end
    end)
    if not ok then
      linkKey[link] = false
      left = left - 1
      if left == 0 then Finish() end
    end
  end
end

local function RemoveFromAuc(key)
  local list = AucList()
  if not list then return end
  local removed = false
  for i = #list, 1, -1 do
    if linkKey[list[i]] == key then
      table.remove(list, i)
      removed = true
    end
  end
  if removed then Edited() end
end

local function AddToAuc(key)
  local itemString = ns.ItemString(key)
  if not itemString or pendingAdd[key] then return end
  pendingAdd[key] = true
  local function Put(link)
    pendingAdd[key] = nil
    local list = AucList()
    if not list or not Favorites()[key] then return end -- unstarred again meanwhile
    for _, l in ipairs(list) do
      -- already there (by key, or the same item string while its key is still loading)
      if linkKey[l] == key or (tostring(l):match("|H(.-)|h") or l) == itemString then return end
    end
    table.insert(list, link)
    linkKey[link] = key
    Edited()
  end
  -- a real item link (suffix gear by its bonus ID, so "of the Whale" shows), once it's loaded
  local _, link = GetInfo(itemString)
  if link then return Put(link) end
  if Item and Item.CreateFromItemLink then
    local item = Item:CreateFromItemLink(itemString)
    if item and not item:IsItemEmpty() then
      item:ContinueOnItemLoad(function()
        local _, loaded = GetInfo(itemString)
        Put(loaded or itemString)
      end)
      return
    end
  end
  Put(itemString)
end

-- Bring both lists together (see the top of the file).
Reconcile = function()
  reconcileTimer = nil
  local list = AucList()
  if not list then return end
  ResolveLinks(list, function()
    list = AucList()
    if not list then return end
    local favs, base = Favorites(), ns.db.favoritesShared
    local theirs, unkeyedItems = {}, {}
    for _, link in ipairs(list) do
      local key = linkKey[link]
      if key then
        theirs[key] = true
      else
        -- not keyed (didn't load): don't add or remove anything for that item meanwhile
        local id = tonumber(tostring(link):match("item:(%d+)"))
        if id then unkeyedItems[id] = true end
      end
    end
    for key in pairs(pendingAdd) do theirs[key] = true end
    local oursChanged = false
    local function Unsure(key) return unkeyedItems[ns.ItemIDFromKey(key) or -1] end
    -- in Auctionator, not ours
    for key in pairs(theirs) do
      if not favs[key] and Shareable(key) then
        if base and base[key] then
          RemoveFromAuc(key) -- you unstarred it here
        else
          favs[key] = true -- starred in Auctionator
          oursChanged = true
        end
      end
    end
    -- ours, not in Auctionator
    for key in pairs(favs) do
      if not theirs[key] and Shareable(key) and not Unsure(key) then
        if base and base[key] then
          favs[key] = nil -- removed in Auctionator
          oursChanged = true
        else
          AddToAuc(key) -- starred here
        end
      end
    end
    local shared = {}
    for key in pairs(favs) do
      if Shareable(key) then shared[key] = true end
    end
    ns.db.favoritesShared = shared
    if oursChanged then
      if ns.FavoritesChanged then ns.FavoritesChanged() end
      if ns.BlizzardFavoritesSoon then ns.BlizzardFavoritesSoon() end
    end
  end)
end

ReconcileSoon = function()
  if reconcileTimer then return end
  reconcileTimer = C_Timer.NewTimer(0.5, Reconcile)
end

-- Prices.lua: a star clicked in the Price List.
function ns.FavoriteToggled(key, on)
  -- the auction house's own favorites too (AHFavorites.lua), while it's open
  if ns.BlizzardFavoriteToggled then ns.BlizzardFavoriteToggled(key, on) end
  if not Shareable(key) then return end
  local base = ns.db.favoritesShared
  if base then base[key] = on and true or nil end
  local list = AucList()
  if not list then return end
  if on then
    AddToAuc(key)
  else
    ResolveLinks(list, function() RemoveFromAuc(key) end)
  end
end

-- Watch Auctionator's edits (stars in its Selling tab, its group editor), and line both lists up
-- once after login.
local hooked = false
local function Hook()
  if hooked then return end
  local reg = Auctionator and Auctionator.Groups and Auctionator.Groups.CallbackRegistry
  if not reg or not reg.RegisterCallback then return end
  hooked = true
  reg:RegisterCallback("Customise.EditMade", function()
    if not applying then ReconcileSoon() end
  end, ns)
end

ns.On("PLAYER_LOGIN", function()
  C_Timer.After(5, function()
    local ok, err = pcall(function()
      Hook()
      Reconcile()
    end)
    if not ok then ns.Log("favourites sync with Auctionator failed: %s", tostring(err)) end
  end)
end)

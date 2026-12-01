-- The Price List: every price in the master list (Auctionator's prices on this character), browsable
-- away from the auction house. Category sidebar (All, then each category, expandable into its
-- subcategories), a search box, and a sortable list: Price | Name | Available | Last seen.
--
-- Item names and quality colours need the game to load each item's details. So:
--   * a name book (AuctionatorSyncDB.names) keeps every resolved name and quality across sessions;
--   * a background warm-up after login asks the game for any item the book doesn't have yet,
--     a few dozen at a time;
--   * a big first load shows a loading bar instead of half-drawn rows; a few new items just appear
--     once they resolve. Items that never resolve (removed from the game) are left out.
-- Icons and categories come from GetItemInfoInstant, which never needs loading.
--
-- Speed (51k prices): rows are made once and kept between opens; a price change moves only its
-- own row (Sync/Neutral call ns.PriceChanged), so a sync running while the list is open doesn't
-- redo the whole list. The rows stay sorted, so filtering never re-sorts, and with no filter
-- the sorted rows are shown as they are. Only the visible lines are drawn. Grey (poor) items
-- are left out: nobody shops for them.
local _, ns = ...

local GetInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
local GetInstant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
local ClassInfo = (C_Item and C_Item.GetItemClassInfo) or GetItemClassInfo
local SubClassInfo = (C_Item and C_Item.GetItemSubClassInfo) or GetItemSubClassInfo

----------------------------------------------------------------------------------------------
-- The name book and the warm-up

local WARM_BATCH = 40      -- items asked for per tick
local WARM_TICK = 0.1      -- seconds between ticks
local RETRY_AFTER = 20     -- seconds before asking again for an item that hasn't answered
local GIVE_UP_AFTER = 45   -- seconds before treating it as an item that won't resolve

local queue, qi = {}, 1
local waiting = {}  -- itemID -> { first asked, last asked }
local failed = {}   -- itemID -> true: not an item, or never answered (this session)
local warmTicker, warmTicks = nil, 0
local onProgress    -- the window's refresh, while it's open
local nameWait = {} -- itemID -> { [price key] = neutral? }: rows waiting for this item's name

local function Book() return ns.store.names end

local function Remember(id)
  local name, _, quality = GetInfo(id)
  if name then
    local reqLevel = select(5, GetInfo(id))
    Book()[id] = { name, quality or 1, reqLevel or 0 } -- name, quality, required level
    waiting[id] = nil
    local keys = nameWait[id]
    if keys then
      nameWait[id] = nil
      for key, neutral in pairs(keys) do ns.PriceChanged(key, neutral) end
    end
    return true
  end
end

-- Every distinct item ID in the price list.
local function ItemIDs()
  local ids, seen = {}, {}
  local function Add(key)
    local id = ns.ItemIDFromKey(key)
    if id and not seen[id] then
      seen[id] = true
      ids[#ids + 1] = id
    end
  end
  ns.ForEachPrice(Add)
  if ns.ForEachNeutralPrice then ns.ForEachNeutralPrice(Add) end
  return ids
end

function ns.NamesLoading() return warmTicker ~= nil end

-- This round of the warm-up: done = resolved or given up on, total = asked for.
function ns.NameProgress()
  local inFlight = 0
  for _ in pairs(waiting) do inFlight = inFlight + 1 end
  return math.max(0, qi - 1 - inFlight), #queue
end

local function WarmTick()
  local now = GetTime()
  local asked = 0
  while qi <= #queue and asked < WARM_BATCH do
    local id = queue[qi]
    qi = qi + 1
    local b = Book()[id]
    if (not b or not b[3]) and not failed[id] and not waiting[id] then
      if not GetInstant(id) then
        failed[id] = true -- not an item at all
      elseif not Remember(id) then
        waiting[id] = { now, now } -- GetItemInfo asked the game for it; the answer comes as an event
      end
      asked = asked + 1
    end
  end
  for id, w in pairs(waiting) do
    if now - w[1] > GIVE_UP_AFTER then
      waiting[id] = nil
      failed[id] = true
      ns.Detail("item %d never loaded its details; left out of the Price List", id)
    elseif now - w[2] > RETRY_AFTER and not Remember(id) then
      w[2] = now
    end
  end
  warmTicks = warmTicks + 1
  local finished = qi > #queue and not next(waiting)
  if onProgress and (finished or warmTicks % 5 == 0) then onProgress() end -- the bar, twice a second
  if finished then
    warmTicker:Cancel()
    warmTicker = nil
    ns.Detail("Price List item details ready (%s asked for)", ns.Plural(#queue, "item"))
    queue, qi = {}, 1
  end
end

-- Missing from the book, or saved before the book kept required levels.
local function NeedsName(id)
  local b = Book()[id]
  return (not b or not b[3]) and not failed[id]
end

-- Ask for these items' details in the background (ids already known or asked for are skipped).
local function WarmIDs(ids)
  local queued = {}
  for i = qi, #queue do queued[queue[i]] = true end
  local added = 0
  for _, id in ipairs(ids) do
    if NeedsName(id) and not waiting[id] and not queued[id] then
      queue[#queue + 1] = id
      queued[id] = true
      added = added + 1
    end
  end
  if added == 0 then return end
  ns.Detail("Price List: loading item details for %s in the background", ns.Plural(added, "item"))
  if not warmTicker then warmTicker = C_Timer.NewTicker(WARM_TICK, WarmTick) end
end

-- Queue every item the book doesn't know yet (once after login; the list queues its own later).
function ns.WarmNames()
  if not ns.store or not ns.store.names then return end
  WarmIDs(ItemIDs())
end

ns.On("GET_ITEM_INFO_RECEIVED", function(id, success)
  if not waiting[id] then return end
  if success == false then
    waiting[id] = nil
    failed[id] = true
  else
    Remember(id)
  end
end)

ns.On("PLAYER_ENTERING_WORLD", function(isLogin, isReload)
  if not (isLogin or isReload) then return end
  -- after the login rush, quietly
  C_Timer.After(20, function() ns.WarmNames() end)
end)

----------------------------------------------------------------------------------------------
-- Rows

local function Ago(ts)
  local s = ns.Now() - (ts or 0)
  if s < 60 then return "just now" end
  if s < 3600 then return math.floor(s / 60) .. "m ago" end
  if s < 86400 then return math.floor(s / 3600) .. "h ago" end
  return math.floor(s / 86400) .. "d ago"
end

local function AgeColor(ts)
  local age = ns.Now() - ts
  if age < 3600 then return "33ff99" end      -- this hour
  if age < 86400 then return "ffd100" end     -- today
  if age < 7 * 86400 then return "ff5555" end -- this week
  return "808080"
end

local function QualityColor(q)
  if C_Item and C_Item.GetItemQualityColor then
    local r, g, b = C_Item.GetItemQualityColor(q or 1)
    if r then return r, g, b end
  end
  local c = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q or 1]
  if c then return c.r, c.g, c.b end
  return 1, 1, 1
end

local COIN_GOLD = "|TInterface\\MoneyFrame\\UI-GoldIcon:0:0:2:0|t"
local COIN_SILVER = "|TInterface\\MoneyFrame\\UI-SilverIcon:0:0:2:0|t"
local COIN_COPPER = "|TInterface\\MoneyFrame\\UI-CopperIcon:0:0:2:0|t"

local function Money(copper)
  if GetMoneyString then return GetMoneyString(copper, true) end
  if C_CurrencyInfo and C_CurrencyInfo.GetCoinTextureString then return C_CurrencyInfo.GetCoinTextureString(copper) end
  return tostring(copper) .. "c"
end

local state -- (below) this session's selection; state.neutral = the Neutral AH tab

-- One set of rows per tab ([false] your faction's auction house, [true] neutral):
--   rows    every row we can show, kept sorted by the column sort (Less, below)
--   byKey   price key -> its row; false = grey or not an item (skipped)
--   changed price keys whose price moved since the rows were last brought up to date
--   all     true = make every row again (first time, a new list, a whole-list change)
--   gen     bumped whenever rows change, so a narrowed search knows its base is stale
local tabs = {}
local building -- the background build in progress: { t = tab, co = coroutine }
local StartBuild
local function Tab(neutral)
  neutral = neutral and true or false
  local t = tabs[neutral]
  if not t then
    t = { rows = {}, byKey = {}, changed = {}, nChanged = 0, all = true, gen = 0, neutral = neutral }
    tabs[neutral] = t
  end
  return t
end

-- Sync.lua / Neutral.lua: this price key's price or seen time moved (key nil = the whole list).
-- Nothing is redone here; the list catches up when it's next drawn (or in the background).
function ns.PriceChanged(key, neutral)
  local t = Tab(neutral)
  if key == nil then
    t.all, t.changed, t.nChanged = true, {}, 0
    -- made again in the background a little later, so opening the list doesn't have to
    C_Timer.After(5, function() if t.all then StartBuild(t) end end)
  elseif not t.all and not t.changed[key] then
    t.changed[key] = true
    t.nChanged = t.nChanged + 1
  end
end

-- Rows differ from what the open list last drew (drawnGen is set by Refresh).
local function TabStale(t) return t.all or t.nChanged > 0 or t.gen ~= t.drawnGen end
local function Building(t) return building ~= nil and building.t == t end

-- The column sort, as one comparison with a total order (name, then key, breaks ties).
local function MakeLess(key, desc)
  return function(a, b)
    local x, y
    if key == "name" then x, y = a.lname, b.lname
    elseif key == "price" then x, y = a.price, b.price
    elseif key == "avail" then x, y = a.avail or -1, b.avail or -1
    else x, y = b.seen, a.seen end -- "seen": most recent first
    if x ~= y then
      if desc then return x > y end
      return x < y
    end
    if a.lname ~= b.lname then return a.lname < b.lname end
    return a.key < b.key
  end
end
local sortKey = "name"
local Less = MakeLess("name", false)
local function SortSig()
  return (ns.db.priceSort or "name") .. (ns.db.priceSortDesc and "v" or "^")
end

-- A row's fixed parts (name, icon, category...). nil = no name yet (asked for; the row comes
-- when it arrives), false = never shown (grey, or not an item).
local function NewRow(key, neutral, missing)
  local id = ns.ItemIDFromKey(key)
  if not id then return false end
  local known = Book()[id]
  if known and known[2] == 0 then return false end -- grey: vendor trash, never bought
  if not known or not known[3] then
    local w = nameWait[id] or {}
    nameWait[id] = w
    w[key] = neutral
    missing[#missing + 1] = id
    if not known then return nil end -- (an old book entry has the name: shown while the rest loads)
  end
  local _, _, _, equipLoc, icon, classID, subClassID = GetInstant(id)
  local extra = key:match("^g:%d+:(%d+)")
  local suffix = ns.SuffixName(key) -- "of the Whale", not Auctionator's index
  local name = known[1]
  if suffix then name = name .. " " .. suffix end
  return {
    key = key, id = id, name = name, lname = name:lower(), extra = extra and ("ilvl " .. extra) or nil,
    quality = known[2], level = known[3] or 0,
    icon = icon, classID = classID or -1, subClassID = subClassID or -1,
    slot = ns.SlotOf(equipLoc),
    -- bags and quivers: their slot count, the category browser's third level
    bagSlots = (classID == 1 or classID == 11) and ns.BagSlotsOf(id) or nil,
  }
end

-- Sorting all 51k rows takes ~100 ms, too long for one frame in the background. This merge sort
-- (stable, bottom-up) calls Yield as it goes, so a coroutine can spread it over frames.
local function MergeSort(a, Less, Yield)
  local n = #a
  local src, dst = a, {}
  local width = 1
  while width < n do
    local i = 1
    while i <= n do
      local mid, hi = math.min(i + width, n + 1), math.min(i + 2 * width, n + 1)
      local l, r = i, mid
      for k = i, hi - 1 do
        if l < mid and (r >= hi or not Less(src[r], src[l])) then
          dst[k] = src[l]
          l = l + 1
        else
          dst[k] = src[r]
          r = r + 1
        end
      end
      Yield(hi - i)
      i = hi
    end
    src, dst = dst, src
    width = width * 2
  end
  return src
end

local function UseSort()
  sortKey = ns.db.priceSort or "name"
  Less = MakeLess(sortKey, ns.db.priceSortDesc and true or false)
end

-- Every row again, reusing the ones we have (their names and icons don't change). Yield: called
-- with a work count as it goes (the background build yields on it; drawn now, it's a no-op).
-- Prices that change meanwhile land in t.changed and are applied after.
local function BuildTab(t, Yield)
  local neutral = t.neutral
  t.all, t.changed, t.nChanged = false, {}, 0
  -- the keys first, in one go: the list can gain keys between slices, and a table can't be
  -- walked with pairs() while keys are being added
  local keys = neutral and ns.NeutralPriceKeys({}) or ns.PriceKeys({})
  local PriceOf = neutral and ns.NeutralPriceOf or ns.PriceOf
  local rows, byKey, old, missing = {}, {}, t.byKey, {}
  for i, key in ipairs(keys) do
    local price, seen, avail = PriceOf(key)
    if price then
      local row = old[key]
      if row == nil then row = NewRow(key, neutral, missing) end
      if row then
        row.price, row.seen, row.avail = price, seen, avail
        rows[#rows + 1] = row
      end
      if row ~= nil then byKey[key] = row end
    end
    if i % 500 == 0 then Yield(500) end
  end
  UseSort()
  local sig = SortSig()
  if Yield == ns.NoYield then
    table.sort(rows, Less) -- in C: fastest when it has to happen now
  else
    rows = MergeSort(rows, Less, Yield) -- (its own copy of Less: a sort click meanwhile can't mix two orders)
    if SortSig() ~= sig then sig = nil end -- the sort was changed meanwhile: Prepare re-sorts
  end
  t.rows, t.byKey, t.sortSig = rows, byKey, sig
  t.gen, t.sideStale = t.gen + 1, true
  if #missing > 0 then WarmIDs(missing) end
end
function ns.NoYield() end

-- The first index whose row doesn't sort before this one.
local function LowerBound(rows, row)
  local lo, hi = 1, #rows + 1
  while lo < hi do
    local mid = math.floor((lo + hi) / 2)
    if Less(rows[mid], row) then lo = mid + 1 else hi = mid end
  end
  return lo
end

-- A few rows moved: each is found by binary search (on its old values), taken out and put back.
local FEW = 64
local function ApplyFew(t, PriceOf, missing)
  local rows, byKey = t.rows, t.byKey
  for key in pairs(t.changed) do
    local price, seen, avail = PriceOf(key)
    local row = byKey[key]
    if row then
      local i = LowerBound(rows, row)
      if rows[i] ~= row then -- (only if the order broke; never leave a stale row behind)
        i = nil
        for j = 1, #rows do if rows[j] == row then i = j break end end
      end
      if i then table.remove(rows, i) end
      if price then
        row.price, row.seen, row.avail = price, seen, avail
        table.insert(rows, LowerBound(rows, row), row)
      else
        byKey[key] = nil
        t.sideStale = true
      end
    elseif row == nil and price then
      row = NewRow(key, t.neutral, missing)
      if row then
        row.price, row.seen, row.avail = price, seen, avail
        table.insert(rows, LowerBound(rows, row), row)
        t.sideStale = true
      end
      if row ~= nil then byKey[key] = row end
    end
  end
end

-- Only the rows whose prices moved. In the name sort a price change doesn't move a row, so it's
-- updated where it is. A few moved rows are re-placed one by one; many are taken out in one
-- pass, sorted on their own and merged back: one walk of the list however many changed.
local function ApplyChanged(t)
  local rows, byKey, missing = t.rows, t.byKey, {}
  local PriceOf = t.neutral and ns.NeutralPriceOf or ns.PriceOf
  UseSort()
  local inPlace = sortKey == "name"
  if not inPlace and t.nChanged <= FEW and t.sortSig == SortSig() then
    ApplyFew(t, PriceOf, missing)
    t.changed, t.nChanged = {}, 0
    t.gen = t.gen + 1
    if #missing > 0 then WarmIDs(missing) end
    return
  end
  local moved, out = {}, {}
  for key in pairs(t.changed) do
    local price, seen, avail = PriceOf(key)
    local row = byKey[key]
    if row then
      if not price then
        byKey[key] = nil
        out[row] = true
      elseif inPlace then
        row.price, row.seen, row.avail = price, seen, avail
      else
        out[row] = true
        row.price, row.seen, row.avail = price, seen, avail
        moved[#moved + 1] = row
      end
    elseif row == nil and price then
      row = NewRow(key, t.neutral, missing)
      if row then
        row.price, row.seen, row.avail = price, seen, avail
        moved[#moved + 1] = row
      end
      if row ~= nil then byKey[key] = row end
    end
  end
  t.changed, t.nChanged = {}, 0
  if next(out) or #moved > 0 then
    local kept = rows
    if next(out) then
      kept = {}
      for _, row in ipairs(rows) do
        if not out[row] then kept[#kept + 1] = row end
      end
    end
    -- each moved row's place is found by binary search, and the kept rows between are copied
    -- across: about one comparison per row moved (times log n), not one per row in the list
    table.sort(moved, Less)
    local merged, n, pos, nk = {}, 0, 1, #kept
    for _, m in ipairs(moved) do
      local lo, hi = pos, nk + 1
      while lo < hi do
        local mid = math.floor((lo + hi) / 2)
        if Less(kept[mid], m) then lo = mid + 1 else hi = mid end
      end
      for i = pos, lo - 1 do
        n = n + 1
        merged[n] = kept[i]
      end
      n = n + 1
      merged[n] = m
      pos = lo
    end
    for i = pos, nk do
      n = n + 1
      merged[n] = kept[i]
    end
    t.rows = merged
    t.sideStale = true
  end
  t.gen = t.gen + 1
  if #missing > 0 then WarmIDs(missing) end
end

-- The background build: a few milliseconds a frame until done, then the list (if open) redraws.
local FRAME_BUDGET = 4 -- ms per frame
local Clock = debugprofilestop or function() return GetTime() * 1000 end
StartBuild = function(t)
  if building or not t.all then return end
  local spent, sliceStart = 0, 0
  local b
  local function Yield(n)
    if b.now then return end -- Prepare is finishing it this frame
    spent = spent + n
    if spent >= 400 then
      spent = 0
      if Clock() - sliceStart > FRAME_BUDGET then coroutine.yield() end
    end
  end
  b = { t = t, co = coroutine.create(function() BuildTab(t, Yield) end) }
  building = b
  local function Step()
    if building ~= b then return end
    sliceStart = Clock()
    local ok, err = coroutine.resume(b.co)
    if not ok then
      building = nil
      t.all = true -- drawn in one go next time the list opens
      ns.Log("Price List background build failed: %s", tostring(err))
      return
    end
    if coroutine.status(b.co) == "dead" then
      building = nil
      if onProgress then onProgress() end -- open: show the new rows
      for _, other in pairs(tabs) do -- the other tab was waiting its turn
        if other.all then C_Timer.After(1, function() StartBuild(other) end) end
      end
    else
      C_Timer.After(0, Step)
    end
  end
  Step()
end

-- Bring a tab's rows up to date (and into the current column sort), now.
local function Prepare(t)
  if building and building.t == t then
    -- the list opened mid-build: finish it now
    local b = building
    b.now = true
    while coroutine.status(b.co) ~= "dead" do
      local ok, err = coroutine.resume(b.co)
      if not ok then
        ns.Log("Price List build failed: %s", tostring(err))
        t.all = true
        break
      end
    end
    building = nil
  end
  if t.all then BuildTab(t, ns.NoYield) end
  if t.nChanged > 0 then ApplyChanged(t) end
  if t.sortSig ~= SortSig() then
    UseSort()
    table.sort(t.rows, Less)
    t.sortSig, t.gen = SortSig(), t.gen + 1
  end
end

-- After login, make the rows in the background so the first /ah opens at once.
ns.On("PLAYER_ENTERING_WORLD", function(isLogin, isReload)
  if not (isLogin or isReload) then return end
  C_Timer.After(30, function() StartBuild(Tab(false)) end)
end)

----------------------------------------------------------------------------------------------
-- The window

local win
local ROW_H, SIDE_W, SIDE_ROW_H = 20, 180, 18
state = { classID = nil, subClassID = nil, slots = nil, search = "", favorites = false, neutral = false }

-- Favorites: price keys starred in the list, saved account-wide in ns.db.favorites.
local STAR = "Interface\\TargetingFrame\\UI-RaidTargetingIcon_1"
local function Favorites()
  ns.db.favorites = ns.db.favorites or {}
  return ns.db.favorites
end
local allRows = {} -- the current tab's rows (Tab(state.neutral).rows)
-- The filtered rows, kept between redraws: scrolling only redraws the visible lines.
-- Remade only when the search, category, sort or the prices change (anything through Refresh).
local visible, visibleDirty = {}, true
local filterGen = 0 -- bumped by anything but the search box (a narrowed search can't reuse its base)
local narrow        -- the last search's result: { list, search, gen, fgen, neutral }

-- The Filter dropdown (like the auction house's): level range, usable only, uncollected only and
-- rarity. Saved in ns.db.priceFilters. Nothing ticked = no filter; ticking turns one on. For
-- rarity, rarity[q] = true: with any ticked, only the ticked qualities show.
local CanUseItem = C_PlayerInfo and C_PlayerInfo.CanUseItem
local TMog = C_TransmogCollection
local HAS_COLLECTION = TMog and TMog.GetItemInfo and TMog.PlayerHasTransmogItemModifiedAppearance and true or false
local IsEquippable = (C_Item and C_Item.IsEquippableItem) or IsEquippableItem
local usableCache, uncollectedCache = {}, {}

local function Filters()
  ns.db.priceFilters = ns.db.priceFilters or { rarity = {} }
  local f = ns.db.priceFilters
  f.rarity = f.rarity or {}
  f.slot = f.slot or {}   -- [slot] = true: with any ticked, only those slots show
  f.stats = f.stats or {} -- [stat key] = true: with any ticked, only items with all of them show
  -- f.statSort = stat key to sort by (highest first; f.statLow flips it), nil = the column sort
  for q, v in pairs(f.rarity) do
    if v ~= true then f.rarity[q] = nil end -- 0.15.0 stored "hidden" as false; that meaning is gone
  end
  f.rarity[0] = nil -- grey items aren't listed any more
  return f
end

local function AnyRarity(f)
  return next(f.rarity) ~= nil
end

local function FiltersActive()
  local f = Filters()
  return (f.minLevel or f.maxLevel or f.usable or f.uncollected or AnyRarity(f) or next(f.slot)
    or next(f.stats) or f.statSort) and true or false
end

local function Usable(id)
  if not CanUseItem then return true end
  local u = usableCache[id]
  if u == nil then
    u = CanUseItem(id) and true or false
    usableCache[id] = u
  end
  return u
end

-- An appearance this account could collect but hasn't (gear only).
local function Uncollected(id)
  if not HAS_COLLECTION then return false end
  local u = uncollectedCache[id]
  if u ~= nil then return u end
  u = false
  if IsEquippable and IsEquippable(id) then
    local _, sourceID = TMog.GetItemInfo(id)
    if sourceID then
      local canCollect = true
      if TMog.AccountCanCollectSource then canCollect = select(2, TMog.AccountCanCollectSource(sourceID)) end
      u = canCollect and not TMog.PlayerHasTransmogItemModifiedAppearance(sourceID) or false
    end
  end
  uncollectedCache[id] = u
  return u
end

local function PassesFilters(row, f)
  if AnyRarity(f) and not f.rarity[row.quality] then return false end
  if f.minLevel and row.level < f.minLevel then return false end
  if f.maxLevel and row.level > f.maxLevel then return false end
  if f.usable and not Usable(row.id) then return false end
  if f.uncollected and not Uncollected(row.id) then return false end
  if next(f.slot) and not (row.slot and f.slot[row.slot]) then return false end
  if next(f.stats) then
    local st = ns.ItemStatsOf(row)
    for key in pairs(f.stats) do
      if (st[key] or 0) <= 0 then return false end
    end
  end
  return true
end
local sideEntries, sideDirty = {}, true -- the sidebar's categories and counts, likewise

local COLS = { -- x offsets inside the list
  -- Price is wide enough for the gold cap: "9,999,999g 99s 99c"
  -- (x 4-20 is the favorite star)
  { key = "price", label = "Price", x = 24, w = 142, right = true },
  { key = "name", label = "Name", x = 172, w = 206 },
  { key = "avail", label = "Available", x = 382, w = 62, right = true },
  { key = "seen", label = "Last seen", x = 452, w = 70 },
}

local function SortRows(rows)
  local f = Filters()
  local statKey, low = f.statSort, f.statLow
  if statKey then
    -- by one stat: items that have it first (highest, or lowest when flipped), the rest after by name
    for _, r in ipairs(rows) do r.sortStat = ns.ItemStatsOf(r)[statKey] end
    table.sort(rows, function(a, b)
      local x, y = a.sortStat, b.sortStat
      if x and y and x ~= y then
        if low then return x < y end
        return x > y
      end
      if (x ~= nil) ~= (y ~= nil) then return x ~= nil end
      return a.lname < b.lname
    end)
    return
  end
  -- the column sort: allRows is kept in it, and filtering keeps the order
end

local function Visible()
  if not visibleDirty then return visible end
  visibleDirty = false
  local search = state.search:lower()
  local f = Filters()
  local filtering = FiltersActive()
  if search == "" and not filtering and not state.favorites and not state.classID then
    visible, narrow = allRows, nil -- nothing to filter: the sorted rows as they are
    return visible
  end
  -- typing more of the same search only narrows the last result: filter that, not every row
  local from = allRows
  local t = Tab(state.neutral)
  if narrow and search ~= "" and narrow.gen == t.gen and narrow.fgen == filterGen
    and narrow.neutral == state.neutral and search:find(narrow.search, 1, true) then
    from = narrow.list
  end
  local list = {}
  local favs = Favorites()
  for _, row in ipairs(from) do
    if (not state.favorites or favs[row.key])
      and (not state.classID or row.classID == state.classID)
      and (not state.subClassID or row.subClassID == state.subClassID)
      and (not state.slots or row.bagSlots == state.slots)
      and (search == "" or row.lname:find(search, 1, true))
      and PassesFilters(row, f) then
      list[#list + 1] = row
    end
  end
  if f.statSort and from == allRows then SortRows(list) end
  visible = list
  narrow = { list = list, search = search, gen = t.gen, fgen = filterGen, neutral = state.neutral }
  return list
end

-- Sidebar entries: All, then each category (and its subcategories when expanded), with counts.
local function SideEntries()
  local classes, order = {}, {}
  for _, row in ipairs(allRows) do
    local c = classes[row.classID]
    if not c then
      c = { id = row.classID, count = 0, subs = {}, subOrder = {} }
      classes[row.classID] = c
      order[#order + 1] = row.classID
    end
    c.count = c.count + 1
    if not c.subs[row.subClassID] then
      c.subs[row.subClassID] = 0
      c.subOrder[#c.subOrder + 1] = row.subClassID
    end
    c.subs[row.subClassID] = c.subs[row.subClassID] + 1
    if row.bagSlots then
      c.slots = c.slots or {}
      local bySize = c.slots[row.subClassID] or {}
      c.slots[row.subClassID] = bySize
      bySize[row.bagSlots] = (bySize[row.bagSlots] or 0) + 1
    end
  end
  table.sort(order)
  local favs, favCount = Favorites(), 0
  for _, row in ipairs(allRows) do
    if favs[row.key] then favCount = favCount + 1 end
  end
  local entries = {
    { label = "All", count = #allRows, all = true },
    { label = "|T" .. STAR .. ":12:12|t Favorites", count = favCount, favorites = true },
  }
  ns.db.priceExpanded = ns.db.priceExpanded or {}
  for _, classID in ipairs(order) do
    local c = classes[classID]
    local expanded = ns.db.priceExpanded[classID]
    entries[#entries + 1] = { label = (ClassInfo and ClassInfo(classID)) or ("Category " .. classID),
      count = c.count, classID = classID, expandable = #c.subOrder > 1, expanded = expanded }
    if expanded then
      table.sort(c.subOrder)
      for _, sub in ipairs(c.subOrder) do
        -- bag and quiver types open one level further: one line per slot count
        local bySize = c.slots and c.slots[sub]
        local sizes = {}
        for n in pairs(bySize or {}) do sizes[#sizes + 1] = n end
        table.sort(sizes, function(a, b) return a > b end) -- biggest bags first
        local subKey = classID .. ":" .. sub
        local subExpanded = #sizes > 0 and ns.db.priceExpanded[subKey]
        entries[#entries + 1] = { label = (SubClassInfo and SubClassInfo(classID, sub)) or ("Type " .. sub),
          count = c.subs[sub], classID = classID, subClassID = sub, indent = 1,
          expandable = #sizes > 0, expanded = subExpanded, expandKey = subKey }
        if subExpanded then
          for _, n in ipairs(sizes) do
            entries[#entries + 1] = { label = n .. " slots", count = bySize[n], classID = classID,
              subClassID = sub, slots = n, indent = 2 }
          end
        end
      end
    end
  end
  return entries
end

local Refresh
local ToggleFavorite
local LinkClick

local function RefreshSide()
  if sideDirty then sideEntries, sideDirty = SideEntries(), false end
  local entries = sideEntries
  local side = win.side
  local fit = side.fit
  side.offset = math.max(0, math.min(side.offset, #entries - fit))
  for i = 1, fit do
    local b = side.buttons[i]
    local e = entries[side.offset + i]
    if e then
      local selected
      if state.favorites then
        selected = e.favorites and true or false
      else
        selected = (e.all and not state.classID)
          or (e.classID ~= nil and e.classID == state.classID and e.subClassID == state.subClassID
            and e.slots == state.slots)
      end
      local mark = e.expandable and (e.expanded and "|cffffd100-|r " or "|cffffd100+|r ") or "  "
      b.text:SetText(string.rep("      ", e.indent or 0) .. mark .. e.label .. "  |cff999999" .. ns.Num(e.count) .. "|r")
      b.text:SetTextColor(selected and 1 or 0.9, selected and 0.82 or 0.9, selected and 0 or 0.9)
      b.sel:SetShown(selected)
      b.entry = e
      b:Show()
    else
      b:Hide()
    end
  end
end

local function RefreshList()
  local rows = Visible()
  local list = win.list
  local fit = list.fit
  list.offset = math.max(0, math.min(list.offset, #rows - fit))
  list.scroll:SetMinMaxValues(0, math.max(0, #rows - fit))
  list.scroll:SetShown(#rows > fit)
  list.scroll.ignore = true
  list.scroll:SetValue(list.offset)
  list.scroll.ignore = nil
  for i = 1, fit do
    local line = list.lines[i]
    local row = rows[list.offset + i]
    if row then
      line.row = row
      local fav = Favorites()[row.key] and true or false
      line.star.tex:SetDesaturated(not fav)
      line.star.tex:SetAlpha(fav and 1 or 0.2)
      line.icon:SetTexture(row.icon)
      local statText = ""
      local sortKey = Filters().statSort
      if sortKey and row.sortStat then
        statText = string.format("  |cff66ccff+%s %s|r", ns.Num(row.sortStat), ns.StatLabel(sortKey))
      end
      line.name:SetText(row.name .. (row.extra and ("  |cff999999" .. row.extra .. "|r") or "") .. statText)
      line.name:SetTextColor(QualityColor(row.quality))
      local g, sv, c = math.floor(row.price / 10000), math.floor(row.price / 100) % 100, row.price % 100
      line.gold:SetText(g > 0 and (ns.Num(g) .. COIN_GOLD) or "")
      line.silver:SetText(string.format("%02d", sv) .. COIN_SILVER)
      line.copper:SetText(string.format("%02d", c) .. COIN_COPPER)
      line.avail:SetText(row.avail and ns.Num(row.avail) or "|cff808080-|r")
      line.seen:SetText("|cff" .. AgeColor(row.seen) .. Ago(row.seen) .. "|r")
      line:Show()
    else
      line:Hide()
    end
  end
  win.count:SetText(string.format("%s of %s", ns.Num(#rows), ns.Plural(#allRows, "item")))
  for _, b in ipairs(win.tabs) do
    local on = b.neutral == state.neutral
    if on then b:LockHighlight() else b:UnlockHighlight() end
    local fs = b:GetFontString()
    if fs then fs:SetTextColor(on and 1 or 0.75, on and 0.82 or 0.75, on and 0 or 0.75) end
  end
  win.title:SetText(state.neutral and "Price List  |cff999999- Neutral AH|r" or "Price List")
  local filtering = FiltersActive()
  win.clear:SetEnabled(state.classID ~= nil or state.favorites or state.search ~= "" or filtering)
  win.filterButton:SetText(filtering and "|cff66ccffFilter *|r" or "Filter")
  win.filterClear:SetEnabled(filtering)
  list.empty:SetText(state.favorites and state.search == "" and not filtering
    and "No favorites yet. Click the star on a row (or right-click the row) to add one."
    or "No prices match.")
  list.empty:SetShown(#rows == 0)
  for _, h in ipairs(list.headings) do
    local active = not Filters().statSort and (ns.db.priceSort or "name") == h.key
    h.text:SetText(h.label .. (active and (ns.db.priceSortDesc and " v" or " ^") or ""))
    h.text:SetTextColor(1, active and 1 or 0.82, active and 1 or 0)
  end
end

-- A first load (or a big batch of new items) shows a bar until it's in; a handful of new items
-- just appear in the list as their names arrive.
local BAR_FROM = 200
local drawnTab -- the tab the list last drew
local function ShowBar()
  if not ns.NamesLoading() then return false end
  local done, total = ns.NameProgress()
  return total - done >= BAR_FROM, done, total
end

-- what: "search" = only the search text changed; nil = anything (category, filter, sort, tab...)
Refresh = function(what)
  if not win or not win:IsShown() then return end
  local bar, done, total = ShowBar()
  if bar then
    -- still loading item details: show the bar, not half-drawn rows
    win.loading:Show()
    win.loading.bar:SetMinMaxValues(0, math.max(total, 1))
    win.loading.bar:SetValue(done)
    win.loading.text:SetText(string.format("Loading item details... %s / %s", ns.Num(done), ns.Num(total)))
    win.list:Hide()
    win.side:Hide()
    return
  end
  win.loading:Hide()
  win.list:Show()
  win.side:Show()
  local t = Tab(state.neutral)
  Prepare(t)
  allRows = t.rows
  if win.pickStart then
    -- just opened: Favorites if any starred item has a price, else All
    win.pickStart = false
    local any = false
    for key in pairs(Favorites()) do
      if t.byKey[key] then any = true; break end
    end
    state.favorites, state.classID, state.subClassID, state.slots = any, nil, nil, nil
    win.list.offset, win.side.offset = 0, 0
  end
  if what ~= "search" then filterGen = filterGen + 1 end
  -- the sidebar counts don't depend on the search, nor on prices: only on which rows exist
  if what == nil or t.sideStale then sideDirty = true end
  t.sideStale = false
  if what ~= "prices" or t.gen ~= t.drawnGen or drawnTab ~= t then visibleDirty = true end
  t.drawnGen, drawnTab = t.gen, t
  RefreshSide()
  RefreshList()
end

-- Clicking a row's item: Shift puts its link wherever the game would (the open chat box, the
-- auction house search, a profession search...). If nothing takes it, chat opens with the link
-- in it. Other modifiers (Ctrl: try it on) go to the game as usual. ns.ownLink keeps our own
-- link-watcher (OnInsertLink, below) from copying it into the /ah search.
local InsertLinkFn = (ChatFrameUtil and ChatFrameUtil.InsertLink) or ChatEdit_InsertLink
local OpenChatFn = (ChatFrameUtil and ChatFrameUtil.OpenChat) or ChatFrame_OpenChat
LinkClick = function(row, tries)
  -- suffix gear links as itself ("of the Whale"), not the plain item
  local _, link = GetInfo(ns.ItemString(row.key) or row.id)
  if not link then
    -- not in the item cache yet: ask for it and finish the click when it arrives
    if (tries or 0) < 1 and Item and Item.CreateFromItemID then
      Item:CreateFromItemID(row.id):ContinueOnItemLoad(function() LinkClick(row, (tries or 0) + 1) end)
    end
    return
  end
  if IsModifiedClick and IsModifiedClick("CHATLINK") and InsertLinkFn then
    ns.ownLink = true
    local ok, inserted = pcall(InsertLinkFn, link)
    ns.ownLink = false
    if not (ok and inserted) and OpenChatFn then OpenChatFn(link) end
  elseif HandleModifiedItemClick then
    HandleModifiedItemClick(link)
  end
end

-- Switch between your faction's auction house prices and the neutral ones.
function ns.ShowPriceTab(neutral)
  if not win or not win:IsShown() or state.neutral == neutral then return end
  state.neutral = neutral and true or false
  win.pickStart = true -- Favorites if any in this list, else All
  win.list.offset, win.side.offset = 0, 0
  Refresh()
end
-- opening a neutral auction house with the Price List open: show its tab
ns.OnNeutralChanged = function()
  if ns.atNeutralAH then ns.ShowPriceTab(true) end
end

-- Star or unstar a price key; the Favorites count and (in Favorites) the list update at once.
ToggleFavorite = function(key)
  local favs = Favorites()
  favs[key] = (not favs[key]) or nil
  if ns.FavoriteToggled then ns.FavoriteToggled(key, favs[key] == true) end -- Auctionator's too
  Refresh()
end
-- FavoriteSync.lua: starred or unstarred in Auctionator
function ns.FavoritesChanged()
  if win and win:IsShown() then Refresh() end
end

local function Build()
  win = CreateFrame("Frame", "AuctionatorSyncPriceListFrame", UIParent, "BackdropTemplate")
  win:SetSize(760, 500)
  win:SetPoint("CENTER")
  -- dragged somewhere: remember it (window positions survive reloads and updates)
  function win:OnMoved() ns.SavePosition(self, "priceList") end
  win:SetFrameStrata("DIALOG")
  win:SetMovable(true)
  win:EnableMouse(true)
  win:RegisterForDrag("LeftButton")
  win:SetScript("OnDragStart", ns.DragStart) -- moves its docked group; Alt-drag undocks it
  win:SetScript("OnDragStop", ns.DragStop)
  win:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
  win:SetBackdropColor(0.06, 0.06, 0.08, 0.96)
  win:SetBackdropBorderColor(0.3, 0.3, 0.35, 1)
  table.insert(UISpecialFrames, "AuctionatorSyncPriceListFrame")

  local title = win:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  title:SetPoint("TOP", 0, -10)
  title:SetText("Price List")

  -- top left: which auction house's prices. Neutral (Booty Bay, Gadgetzan, Everlook) is a list
  -- of its own (Neutral.lua); the other is Auctionator's, from your faction's auction houses.
  local faction = UnitFactionGroup("player")
  local TABS = {
    { neutral = false, label = (faction == "Horde" and "Horde" or faction == "Alliance" and "Alliance" or "Faction") .. " AH",
      tip = "Prices from your faction's auction houses (Auctionator's list)." },
    { neutral = true, label = "Neutral AH",
      tip = "Prices from the neutral auction houses in Booty Bay, Gadgetzan and Everlook, kept and synced as a list of their own." },
  }
  win.tabs = {}
  for i, t in ipairs(TABS) do
    local b = CreateFrame("Button", nil, win, "UIPanelButtonTemplate")
    b:SetSize(100, 20)
    b:SetPoint("TOPLEFT", 12 + (i - 1) * 104, -8)
    b:SetText(t.label)
    b.neutral = t.neutral
    b:SetScript("OnClick", function() ns.ShowPriceTab(t.neutral) end)
    b:SetScript("OnEnter", function(self)
      GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
      GameTooltip:SetText(t.label)
      GameTooltip:AddLine(t.tip, 1, 1, 1, true)
      GameTooltip:Show()
    end)
    b:SetScript("OnLeave", GameTooltip_Hide)
    win.tabs[i] = b
  end
  win.title = title
  local close = CreateFrame("Button", nil, win, "UIPanelCloseButton")
  close:SetPoint("TOPRIGHT", 2, 2)

  -- top right: opens / closes the /async settings window
  local settingsButton = CreateFrame("Button", nil, win, "UIPanelButtonTemplate")
  settingsButton:SetSize(80, 20)
  settingsButton:SetPoint("RIGHT", close, "LEFT", -2, 0)
  settingsButton:SetText("Settings")
  settingsButton:SetScript("OnClick", function() ns.ToggleWindow() end) -- opens or closes /async

  -- search
  local search = CreateFrame("EditBox", nil, win, "InputBoxTemplate")
  search:SetSize(240, 20)
  search:SetPoint("TOPLEFT", 12 + SIDE_W + 10 + 6, -38) -- over the list's left edge (the box art sticks out ~6px)
  search:SetAutoFocus(false)
  local hint = search:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  hint:SetPoint("LEFT", 4, 0)
  hint:SetText("Search")
  search:SetTextInsets(0, 18, 0, 0) -- room for the x

  -- x inside the right end: empties the search (only shown when there's something to clear)
  local clearSearch = CreateFrame("Button", nil, search)
  clearSearch:SetSize(16, 16)
  clearSearch:SetPoint("RIGHT", -2, 0)
  clearSearch.text = clearSearch:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  clearSearch.text:SetPoint("CENTER", 0, 1)
  clearSearch.text:SetText("x")
  clearSearch.text:SetTextColor(0.7, 0.7, 0.7)
  clearSearch:SetScript("OnEnter", function(self) self.text:SetTextColor(1, 0.82, 0) end)
  clearSearch:SetScript("OnLeave", function(self) self.text:SetTextColor(0.7, 0.7, 0.7) end)
  clearSearch:SetScript("OnClick", function()
    search:SetText("")
    search:ClearFocus()
  end)
  clearSearch:Hide()

  -- Typing waits for a short pause before the list is filtered (Enter: at once); a cleared box
  -- or text set by code (a shift-clicked link) applies at once.
  local SEARCH_DELAY = 0.3
  local searchTimer
  local function ApplySearch()
    if searchTimer then searchTimer:Cancel() searchTimer = nil end
    local text = search:GetText() or ""
    if text == state.search then return end
    state.search = text
    win.list.offset = 0
    Refresh("search")
  end
  search:SetScript("OnTextChanged", function(self, userInput)
    local text = self:GetText() or ""
    clearSearch:SetShown(text ~= "")
    hint:SetShown(text == "" and not self:HasFocus())
    if searchTimer then searchTimer:Cancel() searchTimer = nil end
    if not userInput or text == "" then
      ApplySearch()
    else
      searchTimer = C_Timer.NewTimer(SEARCH_DELAY, ApplySearch)
    end
  end)
  -- clicking in selects everything, so typing replaces it (a frame later: the click's cursor
  -- placement would undo it otherwise)
  search:SetScript("OnEditFocusGained", function(self)
    hint:Hide()
    C_Timer.After(0, function() if self:HasFocus() then self:HighlightText() end end)
  end)
  search:SetScript("OnEditFocusLost", function(self) hint:SetShown((self:GetText() or "") == "") end)
  search:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
  search:SetScript("OnEnterPressed", function(self)
    ApplySearch()
    self:ClearFocus()
  end)
  win.search = search

  -- Filter: a dropdown panel like the auction house's
  local filterButton = CreateFrame("Button", nil, win, "UIPanelButtonTemplate")
  filterButton:SetSize(90, 22)
  filterButton:SetPoint("LEFT", search, "RIGHT", 10, 0)
  filterButton:SetText("Filter")
  win.filterButton = filterButton

  -- just this dropdown's filters
  -- (a plain button like Filter/Settings: Forever has no loot-roll "pass" icon to draw)
  local filterClear = CreateFrame("Button", nil, win, "UIPanelButtonTemplate")
  filterClear:SetSize(24, 22)
  filterClear:SetPoint("LEFT", filterButton, "RIGHT", 4, 0)
  filterClear:SetText("X")
  filterClear:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:SetText("Clear the Filter dropdown")
    GameTooltip:Show()
  end)
  filterClear:SetScript("OnLeave", GameTooltip_Hide)
  win.filterClear = filterClear

  local panel = CreateFrame("Frame", nil, filterButton, "BackdropTemplate")
  panel:SetPoint("TOPLEFT", filterButton, "BOTTOMLEFT", 0, -2)
  panel:SetWidth(190)
  panel:SetFrameStrata("FULLSCREEN_DIALOG")
  panel:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
  panel:SetBackdropColor(0.08, 0.08, 0.1, 0.97)
  panel:SetBackdropBorderColor(0.4, 0.4, 0.45, 1)
  panel:EnableMouse(true)
  panel:Hide()
  local function Changed()
    win.list.offset = 0
    Refresh()
  end
  local y = -10
  local function Header(text)
    local fs = panel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    fs:SetPoint("TOPLEFT", 12, y)
    fs:SetText(text)
    y = y - 22
  end
  local function Check(label, color, get, set)
    local cb = CreateFrame("CheckButton", nil, panel, "UICheckButtonTemplate")
    cb:SetSize(22, 22)
    cb:SetPoint("TOPLEFT", 8, y)
    local fs = cb:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    fs:SetPoint("LEFT", cb, "RIGHT", 2, 0)
    fs:SetText(label)
    if color then fs:SetTextColor(color[1], color[2], color[3]) end
    cb:SetScript("OnClick", function(self)
      set(self:GetChecked() and true or false)
      Changed()
    end)
    cb.get = get
    y = y - 22
    return cb
  end
  panel.checks = {}

  Header("Level Range")
  local function LevelBox(field, x)
    local box = CreateFrame("EditBox", nil, panel, "InputBoxTemplate")
    box:SetSize(36, 20)
    box:SetPoint("TOPLEFT", 18 + x, y)
    box:SetAutoFocus(false)
    box:SetNumeric(true)
    box:SetMaxLetters(3)
    box:SetScript("OnTextChanged", function(self)
      local v = tonumber(self:GetText() or "")
      if Filters()[field] ~= v then
        Filters()[field] = v
        Changed()
      end
    end)
    box:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
    box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    return box
  end
  panel.minBox = LevelBox("minLevel", 0)
  local dash = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  dash:SetPoint("TOPLEFT", 64, y - 3)
  dash:SetText("-")
  panel.maxBox = LevelBox("maxLevel", 58)
  y = y - 32

  if HAS_COLLECTION then
    panel.checks[#panel.checks + 1] = Check("Uncollected Only", nil,
      function() return Filters().uncollected end, function(on) Filters().uncollected = on or nil end)
  end
  if CanUseItem then
    panel.checks[#panel.checks + 1] = Check("Usable Only", nil,
      function() return Filters().usable end, function(on) Filters().usable = on or nil end)
  end
  y = y - 8

  Header("Rarity")
  local RARITIES = { { 1, "Common" }, { 2, "Uncommon" }, { 3, "Rare" }, { 4, "Epic" }, { 5, "Legendary" } }
  for _, q in ipairs(RARITIES) do
    local r, g, b = QualityColor(q[1])
    panel.checks[#panel.checks + 1] = Check(q[2], { r, g, b },
      function() return Filters().rarity[q[1]] == true end,
      function(on) Filters().rarity[q[1]] = on or nil end)
  end
  y = y - 8

  -- Slot / Stats / Sort by stat: each opens a list to the right (like CraftRoute's filter)
  local fly = CreateFrame("Frame", nil, panel, "BackdropTemplate")
  fly:SetWidth(210)
  fly:SetFrameStrata("FULLSCREEN_DIALOG")
  fly:SetFrameLevel(panel:GetFrameLevel() + 10)
  fly:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
  fly:SetBackdropColor(0.08, 0.08, 0.1, 0.97)
  fly:SetBackdropBorderColor(0.4, 0.4, 0.45, 1)
  fly:EnableMouse(true)
  fly:Hide()
  fly.items = {}
  local FLY_H = 20
  local function FlyItem(i)
    local it = fly.items[i]
    if it then return it end
    it = CreateFrame("Button", nil, fly)
    it:SetHeight(FLY_H)
    it:SetPoint("TOPLEFT", 1, -4 - (i - 1) * FLY_H)
    it:SetPoint("RIGHT", -1, 0)
    it.hl = it:CreateTexture(nil, "HIGHLIGHT")
    it.hl:SetAllPoints()
    it.hl:SetColorTexture(1, 0.82, 0, 0.15)
    it.box = it:CreateTexture(nil, "ARTWORK")
    it.box:SetSize(18, 18)
    it.box:SetPoint("LEFT", 6, 0)
    it.box:SetTexture("Interface\\Buttons\\UI-CheckBox-Up")
    it.check = it:CreateTexture(nil, "OVERLAY")
    it.check:SetAllPoints(it.box)
    it.check:SetTexture("Interface\\Buttons\\UI-CheckBox-Check")
    it.text = it:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    it.text:SetJustifyH("LEFT")
    it:SetScript("OnClick", function(self)
      if not self.onClick then return end
      self.onClick()
      fly:Fill()
      panel:SyncOpeners()
      Changed()
    end)
    fly.items[i] = it
    return it
  end
  -- At most FLY_MAX rows (fewer if the screen ends sooner); longer lists scroll (mouse wheel
  -- or the bar on the right).
  local FLY_MAX = 14
  fly.offset = 0
  local flyScroll = CreateFrame("Slider", nil, fly, "BackdropTemplate")
  flyScroll:SetPoint("TOPRIGHT", -3, -4)
  flyScroll:SetPoint("BOTTOMRIGHT", -3, 4)
  flyScroll:SetWidth(8)
  flyScroll:SetOrientation("VERTICAL")
  flyScroll:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8" })
  flyScroll:SetBackdropColor(1, 1, 1, 0.05)
  flyScroll:SetThumbTexture("Interface\\Buttons\\WHITE8X8")
  flyScroll:GetThumbTexture():SetSize(8, 30)
  flyScroll:GetThumbTexture():SetVertexColor(1, 0.82, 0, 0.5)
  flyScroll:SetValueStep(1)
  flyScroll:SetObeyStepOnDrag(true)
  flyScroll:SetScript("OnValueChanged", function(self, value)
    if self.ignore then return end
    fly.offset = math.floor(value + 0.5)
    fly:Fill()
  end)
  fly:EnableMouseWheel(true)
  fly:SetScript("OnMouseWheel", function(self, delta)
    self.offset = math.max(0, self.offset - delta * 3)
    self:Fill()
  end)
  local function FlyRows()
    local rows = FLY_MAX
    local top = fly.anchor and fly.anchor:GetTop()
    if top then rows = math.min(rows, math.floor((top - 24) / FLY_H)) end
    return math.max(5, rows)
  end

  -- entries: { header = text [, onClick] } | { label, checked = bool, onClick }
  function fly:Fill()
    local all = self.build()
    local fit = math.min(#all, FlyRows())
    local maxOffset = math.max(0, #all - fit)
    self.offset = math.min(self.offset, maxOffset)
    local entries = {}
    for i = 1, fit do entries[i] = all[self.offset + i] end
    flyScroll:SetShown(maxOffset > 0)
    if maxOffset > 0 then
      flyScroll.ignore = true
      flyScroll:SetMinMaxValues(0, maxOffset)
      flyScroll:SetValue(self.offset)
      flyScroll.ignore = false
      flyScroll:GetThumbTexture():SetHeight(math.max(20, (fit * FLY_H) * fit / #all))
    end
    for i, e in ipairs(entries) do
      local it = FlyItem(i)
      it:SetPoint("RIGHT", maxOffset > 0 and -13 or -1, 0)
      it.onClick = e.onClick
      it.text:ClearAllPoints()
      if e.header then
        it.text:SetPoint("LEFT", 8, 0)
        it.text:SetText(e.header)
        it.text:SetTextColor(1, 0.82, 0)
        it.box:Hide()
        it.check:Hide()
      else
        it.text:SetPoint("LEFT", it.box, "RIGHT", 4, 0)
        it.text:SetText(e.label)
        it.text:SetTextColor(1, 1, 1)
        it.box:Show()
        it.check:SetShown(e.checked and true or false)
      end
      it.hl:SetShown(e.onClick ~= nil)
      it:EnableMouse(e.onClick ~= nil)
      it:Show()
    end
    for i = #entries + 1, #self.items do self.items[i]:Hide() end
    self:SetHeight(#entries * FLY_H + 8)
  end
  function fly:Open(anchor, build)
    if self:IsShown() and self.anchor == anchor then self:Hide(); return end
    self.anchor, self.build, self.offset = anchor, build, 0
    self:Fill()
    self:ClearAllPoints()
    -- beside the row you clicked, level with its arrow, just past the Filter panel's edge
    self:SetPoint("TOP", anchor, "TOP", 0, 4)
    self:SetPoint("LEFT", panel, "RIGHT", 2, 0)
    self:Show()
  end
  panel:SetScript("OnHide", function() fly:Hide() end)

  -- stat entries grouped under their headings; kind "check" (Stats) or "pick" (Sort by stat)
  local function StatEntries(entries, kind)
    local f, group = Filters(), nil
    for _, st in ipairs(ns.STATS) do
      if st[3] ~= group then
        group = st[3]
        entries[#entries + 1] = { header = group }
      end
      local key = st[1]
      if kind == "check" then
        entries[#entries + 1] = { label = st[2], checked = f.stats[key],
          onClick = function() f.stats[key] = (not f.stats[key]) or nil end }
      else
        entries[#entries + 1] = { label = st[2], checked = f.statSort == key,
          onClick = function() f.statSort = key end }
      end
    end
    return entries
  end

  local BUILDS = {
    slot = function()
      local f, present = Filters(), {}
      for _, row in ipairs(allRows) do
        if row.slot then present[row.slot] = true end
      end
      local entries = { { label = "Any slot", checked = not next(f.slot), onClick = function() wipe(f.slot) end } }
      for _, s in ipairs(ns.SLOT_ORDER) do
        if present[s] or f.slot[s] then
          entries[#entries + 1] = { label = ns.SlotLabel(s), checked = f.slot[s],
            onClick = function() f.slot[s] = (not f.slot[s]) or nil end }
        end
      end
      return entries
    end,
    stats = function()
      local f = Filters()
      return StatEntries({ { label = "Any stats", checked = not next(f.stats), onClick = function() wipe(f.stats) end } },
        "check")
    end,
    sort = function()
      local f = Filters()
      return StatEntries({
        { header = (f.statLow and "Lowest first" or "Highest first") .. "  |cff888888(click to flip)|r",
          onClick = function() f.statLow = (not f.statLow) or nil end },
        { label = "Columns (default)", checked = not f.statSort, onClick = function() f.statSort = nil end },
      }, "pick")
    end,
  }
  local function Count(t)
    local n = 0
    for _ in pairs(t) do n = n + 1 end
    return n
  end
  local OPENERS = {
    { key = "slot", label = "Slot", count = function(f) return Count(f.slot) end },
    { key = "stats", label = "Stats", count = function(f) return Count(f.stats) end },
    { key = "sort", label = "Sort by stat", count = function(f) return f.statSort and 1 or 0 end },
  }
  panel.openers = {}
  for _, o in ipairs(OPENERS) do
    local b = CreateFrame("Button", nil, panel)
    b:SetHeight(20)
    b:SetPoint("TOPLEFT", 8, y)
    b:SetPoint("RIGHT", panel, "RIGHT", -8, 0)
    local hl = b:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints()
    hl:SetColorTexture(1, 0.82, 0, 0.15)
    b.text = b:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    b.text:SetPoint("LEFT", 4, 0)
    local arrow = b:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    arrow:SetPoint("RIGHT", -4, 0)
    arrow:SetText(">")
    b.def = o
    b:SetScript("OnClick", function(self) fly:Open(self, BUILDS[o.key]) end)
    panel.openers[#panel.openers + 1] = b
    y = y - 22
  end
  function panel:SyncOpeners()
    local f = Filters()
    for _, b in ipairs(self.openers) do
      local extra = ""
      if b.def.key == "sort" and f.statSort then
        extra = "  |cff66ccff" .. ns.StatLabel(f.statSort) .. "|r"
      elseif b.def.count(f) > 0 then
        extra = "  |cff66ccff(" .. b.def.count(f) .. ")|r"
      end
      b.text:SetText(b.def.label .. extra)
    end
  end
  panel:SetHeight(-y + 8)

  function panel:Sync()
    local f = Filters()
    self.minBox:SetText(f.minLevel and tostring(f.minLevel) or "")
    self.maxBox:SetText(f.maxLevel and tostring(f.maxLevel) or "")
    for _, cb in ipairs(self.checks) do cb:SetChecked(cb.get() and true or false) end
    self:SyncOpeners()
    if fly:IsShown() then fly:Fill() end
  end
  -- a click anywhere else closes it
  panel:SetScript("OnUpdate", function(self)
    if (IsMouseButtonDown("LeftButton") or IsMouseButtonDown("RightButton"))
      and not self:IsMouseOver() and not fly:IsMouseOver() and not filterButton:IsMouseOver() then
      self:Hide()
    end
  end)
  filterButton:SetScript("OnClick", function()
    if panel:IsShown() then panel:Hide() else
      wipe(usableCache) -- your level / collection may have changed since last time
      wipe(uncollectedCache)
      panel:Sync()
      panel:Show()
    end
  end)
  win.filterPanel = panel
  win.filterClear:SetScript("OnClick", function()
    ns.db.priceFilters = { rarity = {} }
    if panel:IsShown() then panel:Sync() end
    Changed()
  end)

  -- above the categories: clears ALL filters - category, search and the Filter dropdown
  -- (greyed out while nothing is filtered)
  local clear = CreateFrame("Button", nil, win, "UIPanelButtonTemplate")
  clear:SetSize(SIDE_W, 22)
  clear:SetPoint("TOPLEFT", 12, -37)
  clear:SetText("Clear filters")
  clear:SetScript("OnClick", function()
    state.classID, state.subClassID, state.slots, state.favorites = nil, nil, nil, false
    ns.db.priceFilters = { rarity = {} }
    search:SetText("")
    search:ClearFocus()
    if win.filterPanel:IsShown() then win.filterPanel:Sync() end
    win.list.offset, win.side.offset = 0, 0
    Refresh()
  end)
  win.clear = clear

  win.count = win:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  win.count:SetPoint("RIGHT", win, "TOPRIGHT", -16, -48) -- level with the search box, at the far right
  win.count:SetJustifyH("RIGHT")

  -- sidebar
  local side = CreateFrame("Frame", nil, win, "BackdropTemplate")
  side:SetPoint("TOPLEFT", 12, -68)
  side:SetPoint("BOTTOMLEFT", 12, 12)
  side:SetWidth(SIDE_W)
  side:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
  side:SetBackdropColor(0, 0, 0, 0.3)
  side:SetBackdropBorderColor(0.25, 0.25, 0.3, 1)
  side.offset, side.buttons = 0, {}
  side.fit = math.floor((500 - 68 - 12 - 4) / SIDE_ROW_H)
  for i = 1, side.fit do
    local b = CreateFrame("Button", nil, side)
    b:SetHeight(SIDE_ROW_H)
    b:SetPoint("TOPLEFT", 2, -2 - (i - 1) * SIDE_ROW_H)
    b:SetPoint("RIGHT", -2, 0)
    b.sel = b:CreateTexture(nil, "BACKGROUND")
    b.sel:SetAllPoints()
    b.sel:SetColorTexture(1, 0.82, 0, 0.15)
    local hl = b:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints()
    hl:SetColorTexture(1, 1, 1, 0.08)
    b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    b.text:SetPoint("LEFT", 6, 0)
    b.text:SetPoint("RIGHT", -4, 0)
    b.text:SetJustifyH("LEFT")
    b.text:SetWordWrap(false)
    b:SetScript("OnClick", function(self)
      local e = self.entry
      if not e then return end
      state.favorites = e.favorites and true or false
      if e.all or e.favorites then
        state.classID, state.subClassID, state.slots = nil, nil, nil
      elseif e.slots then
        state.classID, state.subClassID, state.slots = e.classID, e.subClassID, e.slots
      elseif e.subClassID then
        -- a bag type: select it, and open/close its slot counts (like a category's types)
        if state.classID == e.classID and state.subClassID == e.subClassID and not state.slots and e.expandable then
          ns.db.priceExpanded[e.expandKey] = not ns.db.priceExpanded[e.expandKey]
        else
          state.classID, state.subClassID, state.slots = e.classID, e.subClassID, nil
          if e.expandable then ns.db.priceExpanded[e.expandKey] = true end
        end
      else
        -- a category: select it, and open/close its subcategories
        if state.classID == e.classID and not state.subClassID and e.expandable then
          ns.db.priceExpanded[e.classID] = not ns.db.priceExpanded[e.classID]
        else
          state.classID, state.subClassID, state.slots = e.classID, nil, nil
          if e.expandable then ns.db.priceExpanded[e.classID] = true end
        end
      end
      win.list.offset = 0
      Refresh()
    end)
    side.buttons[i] = b
  end
  side:EnableMouseWheel(true)
  side:SetScript("OnMouseWheel", function(self, delta)
    self.offset = math.max(0, self.offset - delta * 3)
    RefreshSide()
  end)
  win.side = side

  -- list
  local list = CreateFrame("Frame", nil, win, "BackdropTemplate")
  list:SetPoint("TOPLEFT", side, "TOPRIGHT", 10, 0)
  list:SetPoint("BOTTOMRIGHT", -12, 12)
  list:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
  list:SetBackdropColor(0, 0, 0, 0.3)
  list:SetBackdropBorderColor(0.25, 0.25, 0.3, 1)
  list.offset, list.lines, list.headings = 0, {}, {}

  local head = CreateFrame("Frame", nil, list)
  head:SetPoint("TOPLEFT", 2, -2)
  head:SetPoint("TOPRIGHT", -18, -2)
  head:SetHeight(20)
  local line = head:CreateTexture(nil, "ARTWORK")
  line:SetPoint("BOTTOMLEFT")
  line:SetPoint("BOTTOMRIGHT")
  line:SetHeight(1)
  line:SetColorTexture(1, 0.82, 0, 0.35)
  for _, col in ipairs(COLS) do
    local h = CreateFrame("Button", nil, head)
    h:SetPoint("TOPLEFT", col.x, 0)
    h:SetSize(col.w, 20)
    h.text = h:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    if col.right then h.text:SetPoint("RIGHT", -2, 0) else h.text:SetPoint("LEFT", 2, 0) end
    local hl = h:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints()
    hl:SetColorTexture(1, 0.82, 0, 0.12)
    h.key, h.label = col.key, col.label
    if col.key == "avail" then
      h:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("Available")
        GameTooltip:AddLine("How many were listed when the item was last seen, on that day's scan.", 1, 1, 1, true)
        GameTooltip:Show()
      end)
      h:SetScript("OnLeave", GameTooltip_Hide)
    end
    h:SetScript("OnClick", function(self)
      if Filters().statSort then
        -- sorted by a stat: a column click goes back to sorting by columns
        Filters().statSort = nil
        if win.filterPanel:IsShown() then win.filterPanel:Sync() end
      elseif (ns.db.priceSort or "name") == self.key then
        ns.db.priceSortDesc = not ns.db.priceSortDesc
      else
        ns.db.priceSort, ns.db.priceSortDesc = self.key, false
      end
      Refresh()
    end)
    list.headings[#list.headings + 1] = h
  end

  list.fit = math.floor((500 - 68 - 12 - 24 - 4) / ROW_H)
  for i = 1, list.fit do
    local l = CreateFrame("Button", nil, list)
    l:SetHeight(ROW_H)
    l:SetPoint("TOPLEFT", head, "BOTTOMLEFT", 0, -2 - (i - 1) * ROW_H)
    l:SetPoint("RIGHT", head, "RIGHT")
    local stripe = l:CreateTexture(nil, "BACKGROUND")
    stripe:SetAllPoints()
    stripe:SetColorTexture(1, 1, 1, i % 2 == 0 and 0.04 or 0)
    local hl = l:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints()
    hl:SetColorTexture(1, 0.82, 0, 0.12)
    -- price in three fixed, right-aligned parts so gold, silver and copper each line up
    local priceRight = COLS[1].x + COLS[1].w - 2
    for _, part in ipairs({ { "copper", 0 }, { "silver", 30 }, { "gold", 60 } }) do
      local fs = l:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
      fs:SetPoint("RIGHT", l, "LEFT", priceRight - part[2], 0)
      fs:SetJustifyH("RIGHT")
      l[part[1]] = fs
    end
    -- star, first in the row: click to add or remove a favorite (faint until starred)
    local star = CreateFrame("Button", nil, l)
    star:SetSize(16, 16)
    star:SetPoint("LEFT", 4, 0)
    star.tex = star:CreateTexture(nil, "ARTWORK")
    star.tex:SetAllPoints()
    star.tex:SetTexture(STAR)
    star:SetScript("OnClick", function() if l.row then ToggleFavorite(l.row.key) end end)
    star:SetScript("OnEnter", function(self)
      if not l.row then return end
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      GameTooltip:SetText(Favorites()[l.row.key] and "Remove from favorites" or "Add to favorites")
      GameTooltip:Show()
    end)
    star:SetScript("OnLeave", GameTooltip_Hide)
    l.star = star
    l.icon = l:CreateTexture(nil, "ARTWORK")
    l.icon:SetSize(16, 16)
    l.icon:SetPoint("LEFT", COLS[2].x + 2, 0)
    l.name = l:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    l.name:SetPoint("LEFT", l.icon, "RIGHT", 4, 0)
    l.name:SetWidth(COLS[2].w - 24)
    l.name:SetJustifyH("LEFT")
    l.name:SetWordWrap(false)
    l.avail = l:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    l.avail:SetPoint("RIGHT", l, "LEFT", COLS[3].x + COLS[3].w - 2, 0)
    l.avail:SetJustifyH("RIGHT")
    l.seen = l:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    l.seen:SetPoint("LEFT", COLS[4].x + 2, 0)
    l:SetScript("OnEnter", function(self)
      if not self.row then return end
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      -- the suffix version for suffix gear: its own name, stats and Auctionator price
      local itemString = ns.ItemString(self.row.key) or ("item:" .. self.row.id)
      local _, link = GetInfo(itemString)
      GameTooltip:SetHyperlink(link or itemString)
      GameTooltip:AddLine("Shift-click: link it in chat", 0.6, 0.6, 0.6)
      GameTooltip:AddLine(Favorites()[self.row.key] and "Right-click: remove from favorites"
        or "Right-click: add to favorites", 0.6, 0.6, 0.6)
      GameTooltip:Show()
    end)
    l:SetScript("OnLeave", GameTooltip_Hide)
    l:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    l:SetScript("OnClick", function(self, button)
      if button == "RightButton" then
        if self.row then
          ToggleFavorite(self.row.key)
          if self:IsMouseOver() and self:GetScript("OnEnter") then self:GetScript("OnEnter")(self) end
        end
        return
      end
      if self.row then LinkClick(self.row) end
    end)
    list.lines[i] = l
  end

  -- scroll bar (mouse wheel works anywhere on the list)
  local scroll = CreateFrame("Slider", nil, list, "BackdropTemplate")
  scroll:SetPoint("TOPRIGHT", -3, -24)
  scroll:SetPoint("BOTTOMRIGHT", -3, 4)
  scroll:SetWidth(12)
  scroll:SetOrientation("VERTICAL")
  scroll:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8" })
  scroll:SetBackdropColor(1, 1, 1, 0.05)
  scroll:SetThumbTexture("Interface\\Buttons\\WHITE8X8")
  local thumb = scroll:GetThumbTexture()
  thumb:SetSize(12, 40)
  thumb:SetVertexColor(1, 0.82, 0, 0.5)
  scroll:SetValueStep(1)
  scroll:SetObeyStepOnDrag(true)
  scroll:SetScript("OnValueChanged", function(self, value)
    if self.ignore then return end
    list.offset = math.floor(value + 0.5)
    RefreshList()
  end)
  list.scroll = scroll
  list:EnableMouseWheel(true)
  list:SetScript("OnMouseWheel", function(self, delta)
    self.offset = math.max(0, self.offset - delta * 3)
    RefreshList()
  end)

  list.empty = list:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  list.empty:SetPoint("TOP", head, "BOTTOM", 0, -20)
  list.empty:SetText("No prices match.")
  win.list = list

  -- loading bar, shown instead of the list until every item's details are in
  local loading = CreateFrame("Frame", nil, win)
  loading:SetPoint("TOPLEFT", 12, -68)
  loading:SetPoint("BOTTOMRIGHT", -12, 12)
  loading.text = loading:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  loading.text:SetPoint("CENTER", 0, 16)
  local bar = CreateFrame("StatusBar", nil, loading, "BackdropTemplate")
  bar:SetSize(320, 14)
  bar:SetPoint("CENTER", 0, -6)
  bar:SetStatusBarTexture("Interface\\Buttons\\WHITE8X8")
  bar:SetStatusBarColor(1, 0.82, 0, 0.8)
  bar:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
  bar:SetBackdropColor(0, 0, 0, 0.5)
  bar:SetBackdropBorderColor(0.4, 0.4, 0.45, 1)
  loading.bar = bar
  local sub = loading:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  sub:SetPoint("TOP", bar, "BOTTOM", 0, -6)
  sub:SetText("Only needed once: names are saved for next time.")
  win.loading = loading

  win:SetScript("OnShow", function()
    win.pickStart = true
    state.neutral = ns.atNeutralAH and true or false
    -- the warm-up: the bar while it's big, else the new names drop into the list
    onProgress = function()
      if win.loading:IsShown() or ShowBar() then Refresh()
      elseif TabStale(Tab(state.neutral)) and not Building(Tab(state.neutral)) then Refresh("prices") end
    end
    Refresh()
  end)
  win:SetScript("OnHide", function() onProgress = nil end)
  -- prices can change while it's open (a scan, a sync): only the rows that moved are redone
  C_Timer.NewTicker(5, function()
    local t = Tab(state.neutral)
    if win:IsShown() and not win.loading:IsShown() and TabStale(t) and not Building(t) then Refresh("prices") end
  end)
  win:Hide()
end

function ns.TogglePriceList()
  if not win then Build() end
  if not win:IsShown() then
    -- where you last put it; never placed yet: dock beside whatever's open
    if not ns.RestorePosition(win, "priceList") then ns.PlaceWindow(win) end
  end
  win:SetShown(not win:IsShown())
end

-- Shift-click an item (bags, chat, the list itself) while the Price List is open: its name goes
-- into the search box, like the auction house. Not while typing in chat (the link goes there).
-- Hooked from outside, like Auctionator does: replacing the function causes taint.
local function OnInsertLink(text)
  if ns.ownLink or not win or not win:IsShown() or type(text) ~= "string" then return end
  local focus = GetCurrentKeyBoardFocus and GetCurrentKeyBoardFocus()
  if focus and focus ~= win.search then return end -- a chat box (or something else) is taking it
  local name = text:match("|h%[(.-)%]|h") or text:match("%[(.-)%]")
  if not name or name == "" then return end
  win.search:SetText(name)
  win.search:SetCursorPosition(#name)
  ns.tookLinkAt = GetTime()
end

-- The same shift-click on a bag stack would also open the split box (Blizzard's, which
-- EllesmereUI's bags then replace with their own): we only watch the link go by, so the bag
-- never hears that it was used. If the split box opens in the very click we took the link from,
-- close it at once (EllesmereUI only takes over a split box that's still open, so it stays
-- quiet too). Any other shift-click splits as normal.
local function HookSplitBox()
  if not StackSplitFrame or StackSplitFrame.aucSyncHooked then return end
  StackSplitFrame.aucSyncHooked = true
  StackSplitFrame:HookScript("OnShow", function(self)
    if ns.tookLinkAt == GetTime() then self:Hide() end
  end)
end
HookSplitBox()
ns.On("PLAYER_LOGIN", HookSplitBox)

if ChatFrameUtil and ChatFrameUtil.InsertLink then
  hooksecurefunc(ChatFrameUtil, "InsertLink", OnInsertLink)
elseif ChatEdit_InsertLink then
  hooksecurefunc("ChatEdit_InsertLink", OnInsertLink)
end

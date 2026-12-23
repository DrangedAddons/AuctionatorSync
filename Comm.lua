-- Transport. Anyone running AuctionatorSync syncs, no restrictions. Messages are hidden addon
-- data (never chat) and reach other players through every route the game allows:
--   GUILD   - your guild
--   CHANNEL - a hidden custom channel every AuctionatorSync user joins, so players outside your
--             guild and friends list are found too (removed from your chat windows)
--   WHISPER - one player by name (direct replies, and in-game friends at login)
--   BN      - Battle.net friends in this game
-- Every logical message is an encoded table split into chunks "<id>:<part>:<total>:<data>".
-- A message arriving twice (e.g. guild AND channel) is only handled once.
local _, ns = ...

local CTL = ChatThrottleLib
-- Every route is capped at 255 bytes per message, header included: addon messages by the game,
-- and Battle.net game data by ChatThrottleLib (the game allows ~4KB, the library doesn't).
local MAX_MESSAGE = 255
local REASSEMBLY_TIMEOUT = 900 -- a sender can be held up by a whole boss fight
local CHANNEL_NAME = "AuctionatorSyncData"

ns.peers = {} -- short name -> { name, version, proto, routes = {}, bnID, lastSeen, st, d, os, host }

----------------------------------------------------------------------------------------------
-- The hidden channel

ns.channelId = nil

local function HideChannel()
  for i = 1, NUM_CHAT_WINDOWS or 10 do
    local frame = _G["ChatFrame" .. i]
    if frame and ChatFrame_RemoveChannel then pcall(ChatFrame_RemoveChannel, frame, CHANNEL_NAME) end
  end
end

-- Keep our channel numbered after every channel people chat in (General, Trade, Services, custom
-- channels shown in a chat window), so those keep /1, /2, /3. A new channel takes the lowest free
-- number, so joining before General does takes /1. Moved with the same swap as dragging channels
-- in Chat Settings. Hidden custom channels (other addons' own) are left alone, so two addons doing
-- this can't swap back and forth; a budget caps it anyway.
local REORDER_SECONDS, MAX_SWAPS = 90, 12
local reorderUntil, swapsLeft = 0, 0

local function ShownChannels()
  local shown = {}
  for i = 1, NUM_CHAT_WINDOWS or 10 do
    local list = { GetChatWindowChannels(i) } -- name, zone, name, zone...
    for j = 1, #list, 2 do
      if type(list[j]) == "string" then shown[list[j]:lower()] = true end
    end
  end
  return shown
end

local function ChatChannelNumbers()
  local out = {}
  if not (GetNumDisplayChannels and GetChannelDisplayInfo) then return out end
  local shown = ShownChannels()
  for i = 1, GetNumDisplayChannels() or 0 do
    local name, header, _, number, _, _, category = GetChannelDisplayInfo(i)
    local chat = category == "CHANNEL_CATEGORY_WORLD"
      or (category == "CHANNEL_CATEGORY_CUSTOM" and type(name) == "string" and shown[name:lower()])
    if not header and type(number) == "number" and number > 0 and chat then out[#out + 1] = number end
  end
  table.sort(out)
  return out
end

local function KeepChannelLast()
  local swap = C_ChatInfo and C_ChatInfo.SwapChatChannelsByChannelIndex
  local ours = GetChannelName(CHANNEL_NAME)
  if not swap or not ours or ours == 0 then return end
  local moved = false
  for _, n in ipairs(ChatChannelNumbers()) do
    if n > ours then
      if swapsLeft <= 0 or not pcall(swap, ours, n) then break end
      swapsLeft = swapsLeft - 1
      ours, moved = n, true
    end
  end
  if moved then
    ns.channelId = GetChannelName(CHANNEL_NAME)
    ns.Detail("moved the hidden channel to #%s, after the chat channels", tostring(ns.channelId))
  end
end

-- the game's own channels often join a few seconds after ours: keep moving past them for a while
ns.On("CHANNEL_UI_UPDATE", function()
  if GetTime() < reorderUntil then pcall(KeepChannelLast) end
end)

function ns.JoinChannel()
  local id = GetChannelName(CHANNEL_NAME)
  if not id or id == 0 then
    if JoinTemporaryChannel then pcall(JoinTemporaryChannel, CHANNEL_NAME) end
    id = GetChannelName(CHANNEL_NAME)
  end
  if id and id > 0 then
    if ns.channelId ~= id then
      ns.Detail("joined the hidden AuctionatorSync channel (#%d)", id)
      -- new to it (or it moved): put it last
      reorderUntil, swapsLeft = GetTime() + REORDER_SECONDS, MAX_SWAPS
      ns.channelId = id
      pcall(KeepChannelLast)
    end
    HideChannel()
  else
    ns.channelId = nil
    ns.Log("couldn't join the hidden channel: syncing with guild, friends and Battle.net only")
  end
end

-- Keep "joined channel" / "left channel" notices for our channel out of chat.
if ChatFrame_AddMessageEventFilter then
  -- the channel name sits at different argument positions for these events: check them all
  local function Filter(_, _, ...)
    for i = 1, select("#", ...) do
      local v = select(i, ...)
      if type(v) == "string" and v:find(CHANNEL_NAME, 1, true) then return true end
    end
    return false
  end
  for _, event in ipairs({ "CHAT_MSG_CHANNEL_NOTICE", "CHAT_MSG_CHANNEL_NOTICE_USER",
    "CHAT_MSG_CHANNEL_JOIN", "CHAT_MSG_CHANNEL_LEAVE" }) do
    ChatFrame_AddMessageEventFilter(event, Filter)
  end
end

----------------------------------------------------------------------------------------------
-- Friends (only used to find people at login; anyone with the addon is welcome)

local function OnlineFriends()
  local list = {}
  if C_FriendList and C_FriendList.GetNumFriends then
    for i = 1, C_FriendList.GetNumFriends() do
      local info = C_FriendList.GetFriendInfoByIndex(i)
      if info and info.name and info.connected then list[#list + 1] = info.name end
    end
  end
  return list
end

-- Online Battle.net friends playing this game: { {id, name}, ... }
local function BNetFriends()
  local list = {}
  if not (BNGetNumFriends and C_BattleNet and C_BattleNet.GetFriendAccountInfo) then return list end
  local _, numOnline = BNGetNumFriends()
  for i = 1, numOnline or 0 do
    local acc = C_BattleNet.GetFriendAccountInfo(i)
    local g = acc and acc.gameAccountInfo
    if g and g.isOnline and g.gameAccountID and g.characterName
      and (not BNET_CLIENT_WOW or g.clientProgram == BNET_CLIENT_WOW) then
      list[#list + 1] = { id = g.gameAccountID, name = g.characterName }
    end
  end
  return list
end

local function BNetNameFor(id)
  local info = C_BattleNet and C_BattleNet.GetGameAccountInfoByID and C_BattleNet.GetGameAccountInfoByID(id)
  return info and info.characterName
end

function ns.RefreshRosters() end -- kept for older callers; nothing to cache any more

----------------------------------------------------------------------------------------------
-- Lockdown. During boss fights (and wherever else the game restricts addons) addon messages are
-- refused and none arrive. That isn't anyone going offline or a host going quiet: everything
-- waits, and carries on from where it was once messages flow again.

local GetLockdown = C_ChatInfo and C_ChatInfo.InChatMessagingLockdown
local LOCKDOWN, OFFLINE = 11, 12 -- Enum.SendAddonMessageResult, on clients without the names
if Enum and Enum.SendAddonMessageResult then
  LOCKDOWN = Enum.SendAddonMessageResult.AddOnMessageLockdown or LOCKDOWN
  OFFLINE = Enum.SendAddonMessageResult.TargetOffline or OFFLINE
end
local pausedSince      -- server time the lockdown started, or nil
local refusedUntil = 0 -- a send was refused for lockdown: treat it as one until then
local whenResumed = {} -- to run once messages flow again
ns.resumedAt = 0       -- when the last lockdown ended: silence is counted from here at the earliest

local function Resume()
  local since = pausedSince
  pausedSince = nil
  ns.resumedAt = ns.Now()
  for _, peer in pairs(ns.peers) do
    if peer.lastSeen and since - peer.lastSeen < ns.OFFLINE_AFTER then peer.lastSeen = ns.resumedAt end
  end
  local fns = whenResumed
  whenResumed = {}
  for _, fn in ipairs(fns) do
    local ok, err = pcall(fn)
    if not ok then ns.Log("after a messaging lockdown: %s", tostring(err)) end
  end
  if ns.AnnounceState then ns.AnnounceState() end
end

-- Starts with a message actually being refused (chat can be restricted where addon messages still
-- work) and lasts while the game says it's restricted.
function ns.Paused()
  local on = GetTime() < refusedUntil or (pausedSince ~= nil and GetLockdown ~= nil and GetLockdown())
  if on and not pausedSince then
    pausedSince = ns.Now()
  elseif not on and pausedSince then
    Resume()
  end
  return pausedSince ~= nil
end

-- fn() now, or as soon as the lockdown ends.
function ns.WhenResumed(fn)
  if ns.Paused() then whenResumed[#whenResumed + 1] = fn else fn() end
end

C_Timer.NewTicker(2, ns.Paused)

----------------------------------------------------------------------------------------------
-- What the other side can read. Players say so in their STATE (cp):
--   2 = compact price lists, binary messages and the exact compare (1.6.0+)

local function CanDo(peer, level) return peer ~= nil and (peer.cp or 1) >= level end
ns.CanDo = CanDo

-- Everyone a broadcast is meant for.
function ns.EveryoneCan(level)
  for _, peer in pairs(ns.peers) do
    if ns.IsPeerOnline(peer) and not peer.otherRealm and ns.IsCompatible(peer) and not CanDo(peer, level) then
      return false
    end
  end
  return true
end

function ns.TargetCan(target, level)
  if not target or not target.name then return ns.EveryoneCan(level) end
  return CanDo(ns.peers[ns.ShortName(target.name)], level)
end

-- Binary messages are only used once this client has shown it carries them untouched: at login
-- we send ourselves every byte there is, and compare what comes back (guild and channel
-- messages are echoed to their sender). Until then, or if it doesn't match: base64.
local binaryWorks = false
local TEST = {}
do
  local low, high = {}, {}
  for i = 1, 127 do low[i] = string.char(i) end
  for i = 255, 128, -1 do high[#high + 1] = string.char(i) end
  TEST[1] = "|cff|H|T|K|n|r||" .. table.concat(low)
  TEST[2] = table.concat(high) .. "\195\40\226\130\240\159"
end
local testGot = {}

local function BinaryTest()
  local kind, target
  if IsInGuild() then
    kind = "GUILD"
  elseif ns.channelId then
    kind, target = "CHANNEL", tostring(ns.channelId)
  else
    return
  end
  for i, bytes in ipairs(TEST) do
    CTL:SendAddonMessage("ALERT", ns.PREFIX, "T" .. i .. ":" .. ns.SESSION .. ":" .. bytes, kind, target, "AucSyncTest")
  end
end

local function BinaryEcho(text)
  local i, sid, bytes = text:match("^T(%d):(%x+):(.*)$")
  if not i then return false end
  i = tonumber(i)
  if sid == ns.SESSION and TEST[i] == bytes then
    testGot[i] = true
    binaryWorks = testGot[1] and testGot[2] or false
  end
  return true
end
ns.On("PLAYER_ENTERING_WORLD", function()
  if not binaryWorks then C_Timer.After(5, function() if ns.canEncode then BinaryTest() end end) end
end)

----------------------------------------------------------------------------------------------
-- Sending

-- short name -> when we last whispered them addon data (to recognise "No player named..." errors)
local whispered = {}
local WHISPER_ERROR_WINDOW = 60

local msgCounter = 0
local function NextId()
  msgCounter = msgCounter + 1
  return string.format("%x%x", math.random(0, 255), msgCounter)
end

local function RouteName(target)
  if target.kind == "GUILD" then return "guild" end
  if target.kind == "CHANNEL" then return "channel" end
  return (target.name or tostring(target.id)) .. (target.kind == "BN" and " (Battle.net)" or "")
end

-- Liveness, chunk by chunk. A big message takes many seconds to cross, so "nothing finished
-- lately" isn't "nothing moving": every chunk to or from a player counts.
--   heardAny[short]    last chunk from them on any route (guild/channel too)
--   heardDirect[short] last chunk from them by whisper / Battle.net (handshake traffic)
--   sentDirect[short]  last chunk of ours to them by whisper / Battle.net that actually went out
local heardAny, heardDirect, sentDirect = {}, {}, {}
function ns.HeardFrom(peer, directOnly)
  local short = peer and peer.name and ns.ShortName(peer.name)
  if not short then return 0 end
  return (directOnly and heardDirect[short] or heardAny[short]) or 0
end
function ns.SentTo(peer)
  local short = peer and peer.name and ns.ShortName(peer.name)
  return short and sentDirect[short] or 0
end

-- Someone we send to isn't there any more.
local function PeerLeft(short, why)
  local peer = ns.peers[short]
  if not peer or peer.gone then return end
  peer.gone = true
  peer.lastHeard = nil
  ns.Log("%s is offline (%s)", peer.name, why)
  if ns.CancelTransfersTo then ns.CancelTransfersTo(peer.name, "they went offline") end
  if ns.AnnounceState then ns.AnnounceState() end
end

-- "I'm here" and state messages are out of date a moment later: never sent again or held back.
local MOMENTARY = { HELLO = true, STATE = true }
local CHUNK_TRIES = 5

-- target = { kind = "GUILD" | "CHANNEL" } | { kind = "WHISPER", name } | { kind = "BN", id, name }
-- onSent(ok): called once every chunk has gone out (the throttle queues them). A chunk the game
-- refuses is sent again by itself, after the lockdown if that's why; ok is false if one kept
-- failing or the player left (the receiver can't rebuild the message).
function ns.Send(target, msg, prio, id, onSent)
  if not target then return end
  local momentary = MOMENTARY[msg.t]
  if momentary and ns.Paused() then
    if onSent then C_Timer.After(0, function() onSent(false) end) end
    return
  end
  msg.v = ns.VERSION
  msg.mv = ns.MIN_VERSION -- so an older copy can tell its player it's being ignored
  msg.p = ns.PROTOCOL
  msg.sid = ns.SESSION
  msg.n = UnitName("player") -- Battle.net doesn't always give the receiver our character name
  local text = ns.Encode(msg, binaryWorks and not momentary and target.kind ~= "BN" and ns.TargetCan(target, 2))
  if not text then return end
  id = id or NextId()
  prio = prio or "NORMAL"
  -- header "<id>:<part>:<total>:" sized for the largest part number, so no chunk passes 255
  local size = MAX_MESSAGE - (#id + 3 + 2 * #tostring(math.ceil(#text / 200)))
  local total = math.ceil(#text / size)
  local direct = (target.kind == "WHISPER" or target.kind == "BN") and target.name and ns.ShortName(target.name)
  local failed, left = false, total
  local SendChunk
  local function Settled(good)
    if not good then failed = true end
    left = left - 1
    if left == 0 and onSent then onSent(not failed) end
  end
  SendChunk = function(i, try)
    if failed then return Settled(false) end
    local chunk = id .. ":" .. i .. ":" .. total .. ":" .. text:sub((i - 1) * size + 1, i * size)
    local function cb(_, didSend, result)
      if didSend ~= false then
        if direct then sentDirect[direct] = ns.Now() end
        return Settled(true)
      end
      if result == LOCKDOWN then
        refusedUntil = GetTime() + (GetLockdown and 1 or 10)
        ns.Paused()
        if momentary then return Settled(false) end
        ns.WhenResumed(function() SendChunk(i, try) end)
      elseif result == OFFLINE and direct then
        -- on the next frame: this can run in the middle of whatever is sending
        C_Timer.After(0, function() PeerLeft(direct, "not reachable") end)
        Settled(false)
      elseif try < CHUNK_TRIES and not momentary then
        C_Timer.After(2 * try, function() SendChunk(i, try + 1) end)
      else
        Settled(false)
      end
    end
    if target.kind == "BN" then
      CTL:BNSendGameData(prio, ns.PREFIX, chunk, "WHISPER", target.id, "AucSync" .. target.id, cb)
    elseif target.kind == "WHISPER" then
      whispered[ns.ShortName(target.name)] = GetTime()
      CTL:SendAddonMessage(prio, ns.PREFIX, chunk, "WHISPER", target.name, "AucSync" .. target.name, cb)
    elseif target.kind == "CHANNEL" then
      CTL:SendAddonMessage(prio, ns.PREFIX, chunk, "CHANNEL", tostring(target.channel), "AucSyncChannel", cb)
    else
      CTL:SendAddonMessage(prio, ns.PREFIX, chunk, "GUILD", nil, "AucSyncGuild", cb)
    end
  end
  local ok, err = pcall(function()
    for i = 1, total do SendChunk(i, 1) end
  end)
  if not ok then
    ns.Log("couldn't send to %s: %s", RouteName(target), tostring(err))
    return nil
  end
  return id
end

-- To everyone online with the addon: guild + channel, plus Battle.net/whisper for players we
-- only reach that way. With discover = true (login), also every online friend and Battle.net
-- friend, since we don't know yet who has the addon. The same id goes on every route, so a
-- player reached twice only handles it once.
function ns.Broadcast(msg, prio, discover, onSent)
  local id = NextId()
  -- onSent(ok) fires once, when every route is done with it. ok unless no route got it out.
  local waiting, anyOk, allStarted = 0, false, false
  local function Check()
    if onSent and allStarted and waiting == 0 then
      local fn = onSent
      onSent = nil
      fn(anyOk)
    end
  end
  local function Sent(ok)
    waiting = waiting - 1
    anyOk = anyOk or ok
    Check()
  end
  local function Send(target)
    waiting = waiting + 1
    if not ns.Send(target, msg, prio, id, Sent) and not (MOMENTARY[msg.t] and ns.Paused()) then
      Sent(false) -- couldn't even be queued: it won't report back
    end
  end
  local covered = {}
  local routes = {}
  if IsInGuild() then
    Send({ kind = "GUILD" })
    routes[#routes + 1] = "guild"
  end
  -- The hidden channel: always when looking for people (discover), otherwise only if someone
  -- online is reachable that way and not through the guild (no point sending everything twice).
  local needChannel = discover or not IsInGuild()
  if not needChannel then
    for _, peer in pairs(ns.peers) do
      if ns.IsPeerOnline(peer) and peer.routes.channel and not peer.routes.guild then
        needChannel = true
        break
      end
    end
  end
  -- its number can change (moved last, or dragged in Chat Settings): look it up each time
  if ns.channelId then
    local cid = GetChannelName(CHANNEL_NAME)
    ns.channelId = (cid and cid > 0) and cid or nil
  end
  if ns.channelId and needChannel then
    Send({ kind = "CHANNEL", channel = ns.channelId })
    routes[#routes + 1] = "channel"
  end
  for short, peer in pairs(ns.peers) do
    if peer.routes.guild or peer.routes.channel then covered[short] = true end
  end
  local direct = 0
  local function Direct(target, short)
    if covered[short] or ns.IsMe(target.name) then return end
    covered[short] = true
    Send(target)
    direct = direct + 1
  end
  for short, peer in pairs(ns.peers) do
    if ns.IsPeerOnline(peer) then Direct(ns.ReplyTarget(peer), short) end
  end
  if discover then
    for _, name in ipairs(OnlineFriends()) do Direct({ kind = "WHISPER", name = name }, ns.ShortName(name)) end
    for _, f in ipairs(BNetFriends()) do Direct({ kind = "BN", id = f.id, name = f.name }, ns.ShortName(f.name)) end
  end
  if direct > 0 then routes[#routes + 1] = ns.Plural(direct, "player") .. " directly" end
  allStarted = true
  C_Timer.After(0, Check) -- (nobody to send to, or it all went out at once)
  return table.concat(routes, ", ")
end

-- Where to answer one player directly.
function ns.ReplyTarget(peer)
  if peer.bnID and not peer.routes.whisper and not peer.routes.guild and not peer.routes.channel then
    return { kind = "BN", id = peer.bnID, name = peer.name }
  end
  return { kind = "WHISPER", name = peer.name }
end

----------------------------------------------------------------------------------------------
-- Who's online

ns.OFFLINE_AFTER = 200 -- seconds without a heartbeat
local AWAY_FOR = 900   -- in an instance: a boss fight keeps them silent longer than that

-- Silent, for as long as messages could have arrived (a lockdown of our own doesn't count).
local function SilentFor(peer)
  return (pausedSince or ns.Now()) - peer.lastSeen
end

function ns.IsPeerOnline(peer)
  return peer.lastSeen ~= nil and SilentFor(peer) < ns.OFFLINE_AFTER and not peer.gone
end

-- Went silent inside an instance: most likely in a boss fight, not gone. Nothing is sent to them
-- and they don't count for the master list, but they aren't called offline either.
function ns.IsPeerAway(peer)
  if peer.gone or not peer.lastSeen or not peer.ii then return false end
  local silent = SilentFor(peer)
  return silent >= ns.OFFLINE_AFTER and silent < AWAY_FOR
end

----------------------------------------------------------------------------------------------
-- Receiving

local buffers = {}
local handled = {} -- sender/id -> time, so a message arriving by two routes is handled once

local function Reassemble(key, text)
  local id, part, total, data = text:match("^(%x+):(%d+):(%d+):(.*)$")
  part, total = tonumber(part), tonumber(total)
  if not id or not part or not total or total < 1 or part > total then return nil end
  local bkey = key .. "/" .. id
  if handled[bkey] then return nil end
  local buf = buffers[bkey]
  if not buf then
    buf = { total = total, got = 0, parts = {}, time = GetTime() }
    buffers[bkey] = buf
  end
  if not buf.parts[part] then
    buf.parts[part] = data
    buf.got = buf.got + 1
  end
  buf.time = GetTime()
  if buf.got < buf.total then return nil end
  buffers[bkey] = nil
  handled[bkey] = GetTime()
  return table.concat(buf.parts)
end

C_Timer.NewTicker(60, function()
  local now = GetTime()
  for k, buf in pairs(buffers) do
    if now - buf.time > REASSEMBLY_TIMEOUT then buffers[k] = nil end
  end
  for k, t in pairs(handled) do
    if now - t > REASSEMBLY_TIMEOUT then handled[k] = nil end
  end
end)

-- The peer a raw chunk is from, before its message is whole (Battle.net: by account).
local function ChunkPeer(name, bnID)
  if bnID then
    for short, p in pairs(ns.peers) do
      if p.bnID == bnID then return short, p end
    end
    return nil
  end
  local short = name and ns.ShortName(name)
  return short, short and ns.peers[short]
end

local function Deliver(name, route, text, bnID)
  if name == "" then name = nil end
  if name and ns.IsMe(name) then return end
  local rkey = bnID and ("bn:" .. tostring(bnID)) or ns.ShortName(name)
  if not rkey then return end
  local short, known = ChunkPeer(name, bnID)
  if short then
    local now = ns.Now()
    heardAny[short] = now
    if route == "whisper" or route == "bnet" then heardDirect[short] = now end
    -- a long message still arriving keeps them online
    if known and known.lastSeen and not known.gone then known.lastSeen = now end
  end
  local whole = Reassemble(rkey, text)
  if not whole then return end
  local msg = ns.Decode(whole)
  if not msg or type(msg.t) ~= "string" or msg.sid == ns.SESSION then return end
  -- Battle.net names the game account's character, which can be empty or stale (still the alt
  -- they logged off). The name the sender put in the message wins over it.
  if bnID then
    local bySid, byAccount
    for _, p in pairs(ns.peers) do
      if p.name and p.name ~= "" then
        if msg.sid and p.sid == msg.sid then bySid = p end
        if p.bnID == bnID then byAccount = p end
      end
    end
    if bySid then
      name = bySid.name -- same login we already know (maybe through the guild)
    elseif type(msg.n) == "string" and msg.n ~= "" then
      name = msg.n
    elseif not name and byAccount then
      name = byAccount.name -- older version: no name in the message
    end
  end
  if not name or ns.IsMe(name) then return end
  ns.peers[""] = nil -- left by older versions that accepted a blank Battle.net name
  local short = ns.ShortName(name)
  local peer = ns.peers[short]
  if not peer then
    peer = { name = name, routes = {} }
    ns.peers[short] = peer
  end
  peer.name = name
  peer.routes[route] = true
  if bnID then peer.bnID = bnID end
  if peer.sid and msg.sid and peer.sid ~= msg.sid and ns.CancelTransfersTo then
    ns.CancelTransfersTo(name, "they reloaded")
  end
  peer.sid = msg.sid or peer.sid
  peer.version, peer.proto, peer.lastSeen, peer.gone = msg.v, tonumber(msg.p) or 1, ns.Now(), nil
  ns.OnMessage(msg, peer)
end

ns.On("CHAT_MSG_ADDON", function(prefix, text, channel, sender)
  if prefix ~= ns.PREFIX or not sender then return end
  if BinaryEcho(text) then return end
  local route = (channel == "GUILD" and "guild") or (channel == "WHISPER" and "whisper")
    or (channel == "CHANNEL" and "channel")
  if not route then return end
  Deliver(Ambiguate and Ambiguate(sender, "none") or sender, route, text)
end)

-- Whispering someone who logged off gives "No player named 'X' is currently playing." once per
-- chunk. If we whispered them recently: hide the message, mark them offline and stop sending.
local notFound
if type(ERR_CHAT_PLAYER_NOT_FOUND_S) == "string" then
  notFound = "^" .. ERR_CHAT_PLAYER_NOT_FOUND_S:gsub("[%%%(%)%.%+%-%*%?%[%]%^%$]", "%%%0"):gsub("%%%%s", "(.+)") .. "$"
end

local function WhisperFailed(text)
  -- Forever hands some system messages over as secret values: reading them errors
  if not notFound or type(text) ~= "string" or (issecretvalue and issecretvalue(text)) then return nil end
  local ok, name = pcall(string.match, text, notFound)
  if not ok then return nil end
  local short = name and ns.ShortName(name)
  local t = short and whispered[short]
  if not t or GetTime() - t > WHISPER_ERROR_WINDOW then return nil end
  return short
end

ns.On("CHAT_MSG_SYSTEM", function(text)
  local short = WhisperFailed(text)
  if short then PeerLeft(short, "whisper failed") end
end)

if ChatFrame_AddMessageEventFilter then
  ChatFrame_AddMessageEventFilter("CHAT_MSG_SYSTEM", function(_, _, text)
    return WhisperFailed(text) ~= nil
  end)
end

ns.On("BN_CHAT_MSG_ADDON", function(prefix, text, _, senderID)
  if prefix ~= ns.PREFIX or not senderID then return end
  Deliver(BNetNameFor(senderID), "bnet", text, senderID)
end)

ns.On("PLAYER_LOGIN", function()
  if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then
    C_ChatInfo.RegisterAddonMessagePrefix(ns.PREFIX)
  end
  if C_FriendList and C_FriendList.ShowFriends then C_FriendList.ShowFriends() end
end)

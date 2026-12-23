"""Several players running the real Core, Codec, ChatThrottleLib, Comm and Sync files, each in its
own Lua 5.1 state, joined by a model of the game's addon messages:

  - guild messages (and whispers inside instances): 10 in a burst, then 1 a second per prefix;
    whispers outside instances only have ChatThrottleLib's own limit
  - a boss fight ("lockdown"): sends return AddOnMessageLockdown, nothing arrives
  - whispering someone who left returns TargetOffline

    sim.World(seed).player("A", addon_dir, items, ...)   # a directory per player: mix versions
"""
import os, random, struct, sys, zlib, base64, heapq
sys.path[:0] = [p for p in (os.environ.get("LUPA_DIR"),) if p]
from lupa.lua51 import LuaRuntime, lua_type

HERE = os.path.dirname(os.path.abspath(__file__))
ADDON = os.path.dirname(os.path.dirname(HERE))
T0 = 1_797_900_000


# -- CBOR, as C_EncodingUtil does it (strings stay bytes; latin-1 on the Python side) -------
def head(mt, n):
    if n < 24: return bytes([mt << 5 | n])
    for a, l in ((24, 1), (25, 2), (26, 4), (27, 8)):
        if n < 1 << (8 * l): return bytes([mt << 5 | a]) + n.to_bytes(l, "big")


def dumps(v):
    if v is True: return b"\xf5"
    if v is False: return b"\xf4"
    if isinstance(v, float) and v == int(v): v = int(v)
    if isinstance(v, int): return head(0, v) if v >= 0 else head(1, -1 - v)
    if isinstance(v, float): return b"\xfb" + struct.pack(">d", v)
    if isinstance(v, str):
        b = v.encode("latin-1"); return head(2, len(b)) + b
    if lua_type(v) == "table":
        n = len(v)
        if n and sum(1 for _ in v.keys()) == n:
            return head(4, n) + b"".join(dumps(v[i]) for i in range(1, n + 1))
        items = list(v.items())
        return head(5, len(items)) + b"".join(dumps(k) + dumps(x) for k, x in items)
    raise TypeError(type(v))


def loads(L, b, i=0):
    x = b[i]; i += 1; mt, n = x >> 5, x & 31
    if mt == 7:
        if n == 27: return struct.unpack(">d", b[i:i + 8])[0], i + 8
        return n == 21, i
    if n >= 24:
        l = 1 << (n - 24); n = int.from_bytes(b[i:i + l], "big"); i += l
    if mt == 0: return n, i
    if mt == 1: return -1 - n, i
    if mt in (2, 3): return b[i:i + n].decode("latin-1"), i + n
    t = L.table()
    for k in range(1, n + 1):
        if mt == 5: k, i = loads(L, b, i)
        v, i = loads(L, b, i); t[k] = v
    return t, i


PRELUDE = r'''
local env = ...
local stub
stub = setmetatable({}, { __call = function() return stub end, __index = function() return stub end })
CLOCK = env.clock
GetTime = function() return CLOCK end
GetServerTime = function() return math.floor(CLOCK) end
time, date = GetServerTime, function() return "00:00:00" end
GetFramerate = function() return 60 end
local xp = xpcall
xpcall = function(f, h, ...) -- WoW's passes arguments on
  local a, n = { ... }, select("#", ...)
  return xp(function() return f(unpack(a, 1, n)) end, h)
end
wipe = function(t) for k in pairs(t) do t[k] = nil end return t end
table.wipe = wipe
securecallfunction = function(f, ...) return f(...) end
geterrorhandler = function() return function(e) ERRORS[#ERRORS + 1] = tostring(e) end end
hooksecurefunc = function(t, k, fn)
  if type(t) == "string" then t, k, fn = _G, t, k end
  local o = t[k] or function() end
  t[k] = function(...) local r = o(...) fn(...) return r end
end
ERRORS, TIMERS, FRAMES = {}, {}, {}
local seq = 0
local function add(d, fn)
  seq = seq + 1
  local t = { due = CLOCK + d, fn = fn, seq = seq }
  TIMERS[t] = true
  return t
end
C_Timer = {
  After = function(d, fn) add(d, fn) end,
  NewTimer = function(d, fn) local t = add(d, fn) t.Cancel = function(s) TIMERS[s] = nil end return t end,
  NewTicker = function(d, fn)
    local h = { Cancel = function(s) s.dead = true end }
    local function tick() if not h.dead then add(d, tick) fn() end end
    add(d, tick)
    return h
  end,
}
CreateFrame = function()
  local f = { ev = {}, sc = {}, shown = true }
  FRAMES[#FRAMES + 1] = f
  function f:RegisterEvent(e) self.ev[e] = true end
  function f:SetScript(k, fn) self.sc[k] = fn end
  function f:Show() self.shown = true end
  function f:Hide() self.shown = false end
  return f
end
function EVENT(e, ...) for _, f in ipairs(FRAMES) do if f.ev[e] and f.sc.OnEvent then f.sc.OnEvent(f, e, ...) end end end
function NEXTDUE()
  local due
  for t in pairs(TIMERS) do if not due or t.due < due then due = t.due end end
  for _, f in ipairs(FRAMES) do
    if f.shown and f.sc.OnUpdate then due = math.min(due or math.huge, math.max(CLOCK, (f.last or 0) + 0.1)) end
  end
  return due
end
function TICK(now)
  CLOCK = now
  local list = {}
  for t in pairs(TIMERS) do if t.due <= now then list[#list + 1] = t end end
  table.sort(list, function(a, b) if a.due ~= b.due then return a.due < b.due end return a.seq < b.seq end)
  for _, t in ipairs(list) do
    if TIMERS[t] then TIMERS[t] = nil t.fn() end
  end
  for _, f in ipairs(FRAMES) do
    if f.shown and f.sc.OnUpdate and now - (f.last or 0) >= 0.0999 then f.last = now f.sc.OnUpdate(f, 0.1) end
  end
end
Enum = { CompressionMethod = { Deflate = 0 }, SendAddonMessageResult = { Success = 0, AddonMessageThrottle = 3,
  NotInGroup = 5, ChannelThrottle = 8, GeneralError = 9, AddOnMessageLockdown = 11, TargetOffline = 12 } }
C_EncodingUtil = { SerializeCBOR = env.ser, DeserializeCBOR = env.de, CompressString = env.comp,
  DecompressString = env.decomp, EncodeBase64 = env.b64, DecodeBase64 = env.ub64 }
C_ChatInfo = { SendAddonMessage = env.send, SendAddonMessageLogged = function() end, SendChatMessage = function() end,
  RegisterAddonMessagePrefix = function() end, InChatMessagingLockdown = env.locked }
BNSendGameData = function() end
GetChannelName = function() return 0 end
IsInGuild = function() return env.guild end
IsInInstance = env.instance
UnitName = function() return env.name end
strsplit = nil
DEFAULT_CHAT_FRAME = { AddMessage = function() end }
Auctionator = { Utilities = {}, Constants = { SCAN_DAY_0 = 0 }, State = { CurrentRealm = "R" },
  Database = { db = {}, SetPrice = function(s, k, p, a)
    local e = s.db[k] or { h = {}, l = {}, a = {} } s.db[k] = e e.m = p end } }
SlashCmdList = {}
NS = {}
'''
FILES = ["Core.lua", "Codec.lua", "Comm.lua", "Sync.lua"]


class Player:
    def __init__(self, w, name, addon, items, last_sync=None, guild=True):
        self.w, self.name, self.guild = w, name, guild
        self.instance = self.lock = False
        self.online = True
        self.allow, self.allow_at = 10.0, w.now
        self.addon, self.items, self.last_sync = addon, items, last_sync
        self.boot(w.now)

    def boot(self, now):
        L = self.L = LuaRuntime(encoding="latin-1", unpack_returned_tuples=True)
        w = self.w
        def comp(s, m=None):
            c = zlib.compressobj(6, zlib.DEFLATED, -15)
            return (c.compress(s.encode("latin-1")) + c.flush()).decode("latin-1")
        env = L.table(name=self.name, clock=now, guild=self.guild,
            ser=lambda t: dumps(t).decode("latin-1"), de=lambda s: loads(L, s.encode("latin-1"))[0],
            comp=comp, decomp=lambda s, m=None: zlib.decompress(s.encode("latin-1"), -15).decode("latin-1"),
            b64=lambda s: base64.b64encode(s.encode("latin-1")).decode(), ub64=lambda s: base64.b64decode(s).decode("latin-1"),
            send=self.send, locked=lambda: self.lock, instance=lambda: self.instance)
        L.execute("math.randomseed(...)", w.rnd.randrange(1 << 30))
        L.execute(PRELUDE, env)
        ver = [l for l in open(os.path.join(self.addon, "AuctionatorSync.toc"), encoding="utf-8") if l.startswith("## Version")][0].split()[-1]
        L.execute("local v = ... GetAddOnMetadata = function() return v end", ver)
        load = L.eval("function(src, name) local f = assert(loadstring(src, name)) f('AuctionatorSync', NS) end")
        load(open(os.path.join(self.addon, "Libs", "ChatThrottleLib.lua"), encoding="latin-1").read(), "CTL")
        for f in FILES:
            load(open(os.path.join(self.addon, f), encoding="latin-1").read(), f)
        self.fill = L.eval("""function(keys, last)
          local ts = {}
          for i = 1, #keys, 3 do
            Auctionator.Database.db[keys[i]] = { m = keys[i + 1], h = {}, l = {}, a = {} }
            ts[keys[i]] = keys[i + 2]
          end
          AuctionatorSyncDB = { realms = { R = { ts = ts, lastCatchUp = last or 0 } } }
        end""")
        flat = L.table()
        i = 0
        for k, (p, t) in self.items.items():
            flat[i + 1], flat[i + 2], flat[i + 3] = k, p, t; i += 3
        self.fill(flat, self.last_sync)
        self.event = L.eval("EVENT")
        self.nextdue, self.tick = L.eval("NEXTDUE"), L.eval("TICK")
        self.event("ADDON_LOADED", "AuctionatorSync")
        self.event("PLAYER_LOGIN")
        self.event("PLAYER_ENTERING_WORLD")

    # the game's side of C_ChatInfo.SendAddonMessage
    def send(self, prefix, text, kind, target=None):
        w = self.w
        if not self.online: return 9
        assert len(text) <= 255 and "\0" not in text, "bad message"
        if self.lock: return 11
        if kind == "WHISPER" and not (target in w.P and w.P[target].online):
            return 12
        if kind != "WHISPER" or self.instance:
            self.allow = min(10.0, self.allow + (w.now - self.allow_at)); self.allow_at = w.now
            if self.allow < 1: return 3
            self.allow -= 1
        w.sent[self.name] = w.sent.get(self.name, 0) + len(text)
        w.msgs += 1
        w.post(self, prefix, text, kind, target)
        return 0

    def run(self, code, *a): return self.L.execute(code, *a)
    @property
    def fp(self): return self.run("return NS.Fingerprint()")
    @property
    def state(self): return self.run("return NS.state")
    def prices(self): return {k: e["m"] for k, e in self.L.eval("Auctionator.Database.db").items()}
    def log(self): return [l.split("|r  ")[-1] for l in self.run("return AuctionatorSyncDB.log").values()]
    def see(self, key, price): self.run("Auctionator.Database:SetPrice(...)", key, price)
    def shop(self, seen):
        self.event("AUCTION_HOUSE_SHOW")
        for k, p in seen: self.see(k, p)
        self.event("AUCTION_HOUSE_CLOSED")
    def logout(self): self.online = False


class World:
    def __init__(self, seed=1):
        self.rnd = random.Random(seed)
        self.now = float(T0)
        self.P, self.sent, self.msgs = {}, {}, 0
        self.q, self.n = [], 0
        self.binary_ok = True

    def player(self, name, addon, items, **kw):
        p = Player(self, name, addon, items, **kw); self.P[name] = p
        return p

    def post(self, src, prefix, text, kind, target):
        for p in list(self.P.values()):
            if kind == "WHISPER" and p.name != target: continue
            if kind == "GUILD" and not p.guild: continue
            self.n += 1
            heapq.heappush(self.q, (self.now + 0.1, self.n, src.name, p.name, prefix, text, kind))

    def run(self, seconds, until=None):
        end, start = self.now + seconds, self.now
        while self.now < end:
            due = [(p.nextdue() or 1e18, p) for p in self.P.values() if p.online]
            t = min([d for d, _ in due] + [self.q[0][0] if self.q else 1e18, end])
            self.now = max(self.now, t)
            while self.q and self.q[0][0] <= self.now:
                _, _, src, dst, prefix, text, kind = heapq.heappop(self.q)
                p = self.P.get(dst)
                if p and p.online and not p.lock:
                    if not self.binary_ok: text = "".join(c if c < "\x80" else "?" for c in text)
                    p.run("CLOCK = ...", self.now)
                    p.event("CHAT_MSG_ADDON", prefix, text, kind, src)
            for d, p in due:
                if d <= self.now: p.tick(self.now)
            if until and until(): return self.now - start
        return None if until else seconds

    def total(self): return sum(self.sent.values())
    def reset(self): self.sent, self.msgs = {}, 0
    def same(self, *names):
        ps = [self.P[n] for n in names] if names else [p for p in self.P.values() if p.online]
        return len({p.fp for p in ps}) == 1
    def settled(self): return self.same() and all(p.state == "ready" for p in self.P.values() if p.online)
    def errors(self):
        out = []
        for p in self.P.values():
            out += [p.name + ": " + e for e in p.run("return ERRORS").values()]
            out += [p.name + ": " + l for l in p.log() if "error" in l]
        return out


def price_list(n, rnd, age=0):
    """Keys spread like a real Forever list: mostly suffix gear, many suffixes per item."""
    out = {}
    while len(out) < n:
        if rnd.random() < 0.13: out[str(rnd.randrange(700, 25000))] = None
        else:
            item = rnd.randrange(6000, 16000)
            for s in rnd.sample(range(1, 70), min(8, n - len(out))): out["gr:%d:%d" % (item, s)] = None
    return {k: (int(10 ** rnd.uniform(1.5, 5.5)), T0 - age - rnd.randrange(3600, 86400)) for k in out}

"""Sync scenarios. Every one checks that all players end on the newest price of every item.

    LUPA_DIR=<folder with lupa> python run.py                    this copy
    python run.py --old <dir of an older release>                that release on its own
    python run.py --old <dir> --mixed                            half the players on the older one
    python run.py --only share,lockdown
"""
import argparse, os, random, sys, time
from concurrent.futures import ProcessPoolExecutor, as_completed
import sim

N = 10000


def newest(*lists):
    """What everyone should end with: newest seen wins, same second = the lower price."""
    out = {}
    for l in lists:
        for k, (p, t) in l.items():
            if k not in out or t > out[k][1] or (t == out[k][1] and p < out[k][0]): out[k] = (p, t)
    return {k: v[0] for k, v in out.items()}


def change(base, rnd, n, at):
    out = dict(base)
    for k in rnd.sample(sorted(base), n): out[k] = (base[k][0] + rnd.randrange(1, 500), at - rnd.randrange(600))
    return out


class S:
    def __init__(self, dirs, seed):
        self.w = sim.World(seed); self.rnd = random.Random(seed + 7); self.dirs = dirs; self.i = 0
        self.base = sim.price_list(N, self.rnd, age=86400)
        self.notes = []
    def add(self, name, items=None, **kw):
        d = self.dirs[self.i % len(self.dirs)]; self.i += 1
        kw.setdefault("last_sync", sim.T0 - 7200)
        return self.w.player(name, d, items or self.base, **kw)
    def group(self, n=5, items=None):
        for c in "ABCDEFG"[:n]: self.add(c, items); self.w.run(1)
        self.w.run(90); self.w.reset()
        assert self.w.settled(), "group didn't settle"
    def done(self, limit, expect):
        t = self.w.run(limit, self.w.settled)
        b = self.w.total()
        self.w.run(40)   # still settled a little later
        bad = {}
        for p in self.w.P.values():
            if p.online:
                got = p.prices(); bad[p.name] = sum(1 for k, v in expect.items() if got.get(k) != v)
        ok = t is not None and self.w.settled() and not any(bad.values()) and not self.w.errors()
        if not ok: self.notes.append("wrong=%s states=%s %s" % (bad, {p.name: p.state for p in self.w.P.values()}, self.w.errors()[:2]))
        return ok, t, b


def login_same(s):
    s.group(); s.add("N")
    return s.done(600, newest(s.base))

def login_night(s):
    new = change(s.base, s.rnd, 1500, sim.T0 - 1000); s.group(items=new); s.add("N", s.base)
    return s.done(1200, newest(new))

def login_old_news(s):
    """Changes the newcomer never got, seen before its last sync (someone else brought them later)."""
    new = change(s.base, s.rnd, 300, sim.T0 - 20000); s.group(items=new); s.add("N", s.base)
    return s.done(1200, newest(new))

def login_first(s):
    """Installed today, own Auctionator history: a third of the prices differ, both ways."""
    a = change(s.base, s.rnd, 2000, sim.T0 - 9000); b = change(s.base, s.rnd, 2000, sim.T0 - 9000)
    s.group(items=a); s.add("N", b, last_sync=0)
    return s.done(3000, newest(a, b))

def login_empty(s):
    s.group(); s.add("N", {"25": (1, sim.T0 - 90000)}, last_sync=0)
    return s.done(3000, newest(s.base))

def share(s, n=20):
    s.group(); keys = s.rnd.sample(sorted(s.base), n)
    exp = newest(s.base)
    for k in keys: exp[k] = 77
    s.w.P["B"].shop([(k, 77) for k in keys])
    s.w.run(5)
    return s.done(1500, exp)

def scan(s): return share(s, 3000)

def split(s):
    """One player holds newer prices nobody else has; the rest of the group agrees."""
    s.group(); new = change(s.base, s.rnd, 40, sim.T0 + 50)
    p = s.w.P["C"]
    for k in new:
        if new[k] != s.base[k]: p.run("local k, v, t = ... NS.Applied = nil Auctionator.Database.SetPrice(Auctionator.Database, k, v)", k, new[k][0], new[k][1])
    s.w.reset(); s.w.now += 1
    p.run("NS.SendEntries = (function(o) return function(...) NS.SendEntries = o end end)(NS.SendEntries)")  # the share is lost
    return s.done(1200, newest(s.base, new))

def lockdown(s, secs=420):
    """Everyone pulls a boss right after a share started."""
    s.group(); keys = s.rnd.sample(sorted(s.base), 1200); exp = newest(s.base)
    for k in keys: exp[k] = 77
    for p in s.w.P.values(): p.instance = True
    s.w.P["B"].shop([(k, 77) for k in keys]); s.w.run(22)
    for p in s.w.P.values(): p.lock = True
    s.w.run(secs)
    for p in s.w.P.values(): p.lock = False
    s.w.reset(); r = s.done(900, exp)
    gone = sum(l.endswith("went offline") for p in s.w.P.values() for l in p.log())
    s.notes.append("false offline lines: %d" % gone)
    return r

def host_leaves(s):
    a = change(s.base, s.rnd, 3000, sim.T0 - 1000); s.group(items=a); n = s.add("N", s.base, last_sync=0)
    s.w.run(300, lambda: n.run("local n = 0 for _, p in ipairs(NS.Pieces()) do n = n + (p.got or 0) end return n > 0 or (NS.Pieces()[1] ~= nil and NS.syncProgress > 5)"))
    h = n.run("return NS.Pieces()[1] and NS.Pieces()[1].host")
    if h: s.w.P[h].logout()
    s.notes.append("host %s left" % h)
    return s.done(2400, newest(a))

def host_fights(s):
    a = change(s.base, s.rnd, 3000, sim.T0 - 1000); s.group(items=a); n = s.add("N", s.base, last_sync=0)
    s.w.run(300, lambda: n.run("return NS.Pieces()[1] ~= nil"))
    h = n.run("return NS.Pieces()[1] and NS.Pieces()[1].host")
    if h: s.w.P[h].instance = s.w.P[h].lock = True
    s.w.run(300)
    if h: s.w.P[h].lock = False
    return s.done(2400, newest(a))

def price_mid_sync(s):
    """A price you see yourself while a sync is running must survive it."""
    a = change(s.base, s.rnd, 1500, sim.T0 - 1000); s.group(items=a); n = s.add("N", s.base)
    s.w.run(300, lambda: n.run("return NS.Pieces()[1] ~= nil")); s.w.run(1)
    keys = [k for k in sorted(a) if a[k] != s.base[k]][:60]; exp = newest(a)
    for k in keys: exp[k] = 33
    n.shop([(k, 33) for k in keys])
    return s.done(1200, exp)

def two_wait(s):
    """Two log in while the only other player's own sync is unfinished."""
    a = s.add("A"); s.w.run(60)
    b = s.add("B", change(s.base, s.rnd, 2000, sim.T0 - 1000), last_sync=0)
    s.w.run(60, lambda: b.state == "syncing"); s.w.run(2); a.logout(); s.w.run(8); s.w.reset()
    c = s.add("C"); d = s.add("D"); s.w.run(1)
    exp = newest(s.base, b.items)
    r = s.done(1500, exp)
    s.notes.append("came online lines: %d" % sum("came online" in l for p in (b, c, d) for l in p.log()))
    return r

def everyone_at_once(s):
    lists = [change(s.base, s.rnd, 400, sim.T0 - 1000 - 3000 * i) for i in range(5)]
    for c, l in zip("ABCDE", lists): s.add(c, l); s.w.run(0.5)
    return s.done(3000, newest(s.base, *lists))

def shopping_spree(s):
    """Four players shopping on and off for 10 minutes."""
    s.group(); exp = newest(s.base)
    for i in range(20):
        p = s.w.P["ABCD"[i % 4]]; keys = s.rnd.sample(sorted(s.base), 15)
        for k in keys: exp[k] = 1000 + i
        p.shop([(k, 1000 + i) for k in keys]); s.w.run(30)
    return s.done(600, exp)

def chaos(s):
    """40 random events: shopping, scans, relogs, logouts, boss fights, in any overlap."""
    s.group(6); w, r = s.w, s.rnd; exp = newest(s.base); keys = sorted(s.base)
    for i in range(40):
        p = r.choice(list(w.P.values())); what = r.random()
        if p.lock and what < 0.8: p.lock = False
        elif what < 0.45 and p.online and not p.lock:
            seen = r.sample(keys, r.choice([1, 5, 30, 600])); price = 2000 + i
            p.shop([(k, price) for k in seen]); w.run(1)
            for k in seen: exp[k] = price
        elif what < 0.7:
            if p.online: p.logout()
            else:
                got = p.prices(); ts = p.L.eval("AuctionatorSyncDB.realms.R")
                p.items = {k: (v, ts["ts"][k]) for k, v in got.items()}; p.last_sync = ts["lastCatchUp"]
                p.online, p.lock = True, False; p.boot(w.now)
        elif p.online: p.instance = p.lock = True
        w.run(r.choice([2, 10, 45, 130]))
    for p in w.P.values():
        p.instance = p.lock = False
        if not p.online:
            ts = p.L.eval("AuctionatorSyncDB.realms.R")
            p.items = {k: (v, ts["ts"][k]) for k, v in p.prices().items()}; p.last_sync = ts["lastCatchUp"]
            p.online = True; p.boot(w.now)
    w.reset()
    return s.done(1800, exp)

def no_binary(s):
    s.w.binary_ok = False
    return login_night(s)

ALL = [login_same, login_night, login_old_news, login_first, login_empty, share, scan, split, lockdown,
       host_leaves, host_fights, price_mid_sync, two_wait, everyone_at_once, shopping_spree, chaos, no_binary]


def one(job):
    name, dirs, seed = job
    t = time.time(); s = S(dirs, seed)
    try: ok, secs, b = globals()[name](s)
    except Exception as e: return name, False, None, 0, ["%s: %s" % (type(e).__name__, str(e)[:300])], time.time() - t
    return name, ok, secs, b, s.notes, time.time() - t


if __name__ == "__main__":
    a = argparse.ArgumentParser(); a.add_argument("--old"); a.add_argument("--mixed", action="store_true")
    a.add_argument("--only"); a.add_argument("--seed", type=int, default=1); a.add_argument("--jobs", type=int, default=6)
    a = a.parse_args()
    dirs = [sim.ADDON, a.old] if a.mixed else [a.old or sim.ADDON]
    names = a.only.split(",") if a.only else [f.__name__ for f in ALL]
    bad = 0
    with ProcessPoolExecutor(a.jobs) as ex:
        for f in as_completed([ex.submit(one, (n, dirs, a.seed)) for n in names]):
            name, ok, secs, b, notes, cpu = f.result()
            bad += not ok
            print("%s %-17s %7s s %9s bytes  %s [%.0fs]" % ("PASS" if ok else "FAIL", name,
                "-" if secs is None else "%.0f" % secs, format(b, ","), "; ".join(notes), cpu), flush=True)
    print("%d of %d passed" % (len(names) - bad, len(names)))
    sys.exit(bad > 0)

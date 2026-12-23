# Changelog

## 1.6.0
Syncing takes about half the data, finishes sooner and is more accurate. The full gain comes once everyone you sync with is on 1.6.0; it still syncs with older versions in the meantime.

- **Fixed players showing as "in sync" with different prices.** The check that compares two price lists could miss small changes that cancelled each other out, like one item going up a copper and another going down a copper. Those differences stayed until one of the items was seen again. The new check catches them.
- **Fixed prices you see during a sync being overwritten.** Searching the auction house while a sync was running could put the older price back, for you and everyone else. The newest price now always wins.
- **Boss fights no longer break syncing.** The game blocks addon messages during boss fights. Everyone used to be marked offline, syncs failed and shared prices could get lost. Syncing now pauses and carries on where it left off, and players who go quiet in an instance show as "no messages (in an instance)".
- Price messages are about half the size, so scans, logins and first syncs finish sooner.
- Logging in when nothing changed no longer runs a sync at all.
- When two lists do differ, players now work out exactly which prices, and send only those. This also finds older prices a quick login sync can't see, within seconds instead of minutes.
- When one player's list differs from the group's, only that player re-syncs, instead of everyone re-syncing with them.
- Players waiting for someone to sync with no longer call out to everyone every 10 seconds, which also filled the log with "came online".
- Players outside instances are picked first to sync from, because messages are slower inside.
- Less work at login: reading a big price list takes about 40% less time.

## 1.5.9
- **Fixed players flipping between "in sync" and "not in sync yet" while someone shops.** A player searching at the auction house (or mid-scan) holds prices nobody else has yet. Their list used to become the master list straight away, so everyone else turned red until they closed the auction house, and again with every search. That player now shows as "has new prices to share" (yellow) and everyone else stays in sync. Once the prices are shared, everyone picks them up and is in sync again.
- The 2-minute self-repair no longer starts full syncs with someone who's still shopping. Before, a long auction house visit or scan could set off a re-sync from every player online at once.
- Prices from searches go out 15 seconds after you close the auction house, and at least a minute after your last share. Opening it again in the meantime holds them until the next close, so quickly opening and closing it sends one share instead of many. Scans still share as soon as they finish. Nothing is lost: every search's prices are in the share.
- Players on older versions still flip everyone to "not in sync yet" while they shop, until they update.

## 1.5.8
- Fixed "error in CHAT_MSG_SYSTEM: invalid key to 'next'" in chat. When a player you were syncing from went offline mid-sync, moving their part of the sync to another player could break the loop doing it, leaving that part unmoved. The same could happen in the check that runs every 30 seconds for players who went offline, and in the check for stalled players.
- Errors like that now go to the sync log in the Sync Monitor instead of chat. The sync already recovers on its own, so they don't need your attention.

## 1.5.7
- **Favorites are shared with the auction house's own favorites too** (the star in Browse Auctions), both ways, on top of Auctionator's. Star or unstar an item in any of the three, the Price List, Auctionator or the auction house, and the other two follow. The game only lets addons change its favorites while the auction house is open, so changes made away from it are passed on the next time you open it; while it's open they go across at once. The first time, the lists are merged; nothing is removed.
- Suffix gear reaches the auction house's favorites once the game has shown that item (in its favorites or a search). Plain items and other gear go straight across.
- If the auction house's favorites list is full, new favorites stay in the Price List and Auctionator, and the log says so once.
- **Right-clicking a row in the Price List no longer adds or removes a favorite.** Only the star does, so right clicks (like TooltipExtras' Shift + right-click link) don't change your favorites by accident.

## 1.5.6
- **Favorites are shared with Auctionator, both ways.** Starring an item in the Price List (`/ah`) also adds it to Auctionator's Favourites (the first group in its Selling tab), and starring one there adds it here. Unstarring on either side removes it from both. Suffix gear goes across as itself ("of the Whale"). The first time, the two lists are merged; nothing is removed. Battle pets stay in the Price List only.

## 1.5.5
- The minimap button's clicks are swapped: **left-click opens the Price List**, right-click the settings. The addon list button at the top of the minimap does the same.

## 1.5.4
A Price List (`/ah`) that opens at once and doesn't stall the game while a sync runs.
- **Fixed a freeze every 5 seconds during syncs.** With the Price List open, every price that came in made it rebuild and re-sort all of its rows every 5 seconds (about a third of a second each time with 51,000 prices). Now only the rows whose prices changed are updated: in the default name sort a price change is a plain update, in other sorts the moved rows are slotted back into place.
- **`/ah` opens without the hitch.** The rows are made in the background a few milliseconds per frame, 30 seconds after login, and kept between opens. Opening used to rebuild the whole list from scratch every time (about half a second), reading the price list three times over.
- **The search waits until you stop typing** (0.3 s, or Enter for at once) instead of filtering the whole list on every key. Typing more of the same word only narrows the last result, and the list is never re-sorted for a search: it's kept in order.
- **Grey (poor) items are no longer listed**, and Poor is gone from the rarity filter. Their prices still sync.
- Only the lines on screen are drawn, as before. With nothing filtered, the list is shown as it is, with no copy.
- The log no longer repeats "X is in sync" every few seconds. A player hosting someone's handshake gets new prices merged in, which changes their fingerprint every few seconds while they stay in sync, and each change logged it again. It's now logged when they become in sync, and again only after they've been out of it.
- The fingerprint total is kept as prices change instead of added up from all 4,096 sections every time a status message or window refresh asks for it.

## 1.5.3
Handshakes that don't fail, and don't cost frames.
- **A slow sync is never dropped.** Whether the other player is still there is now judged by every piece of every message crossing between you, not by whole 500-price batches finishing. A busy host that takes minutes per batch is left to finish; only real silence (nothing at all for 2 minutes), logging off or reloading moves on.
- **Failures resume instead of starting over.** A handshake goes in pieces of about 1,500 prices. Each host works one piece at a time and takes the next when it's done, so a slow host simply does fewer. If a host drops out, only its unfinished piece moves to another host. If nobody is left, everything that arrived is kept and the next try only fetches what's still different.
- **No more 10-minute bench.** A host that goes silent sits out 2 minutes, then 4, 8, up to 10 if it keeps happening, and is forgiven once it finishes a piece. Retries back off too (20 s, 1, 3, 5 min) and keep going until a sync finishes; a half-finished list is never taken as the master list.
- **No login freeze on big lists.** Reading Auctionator's prices at login used to take one long frame (about 140 ms for 51,000 prices). It's now spread over frames at about 4 ms each, and syncing starts when it's done.
- **Sending a piece touches only its own prices.** Each section keeps its list of prices, so picking the prices for a piece or a reply no longer walks the whole list.
- The host's answer goes out before it shares what you brought with everyone else, and the sharing goes at the lowest priority.
- A message the game refused part of is sent again instead of leaving the other side with a hole.
- Fewer "progress" status messages during transfers (every 30 s instead of 10), leaving more of the send budget for prices.
- The old-suffix-name merge from 1.5.2 runs once per realm instead of every login.

## 1.5.2
- Fixed suffix gear showing twice in the Price List, once as a number ("Hyperion Legplates 6") and once by name ("Hyperion Legplates of the Whale"). Auctionator on Forever saves these items under a numbered suffix, and older copies saved the suffix name. Auctionator converted its own list once, but syncing kept bringing the old names back, so about 40,000 of a 91,000-price list were stale copies that Auctionator never reads. At login they're merged into Auctionator's own entries (newer price wins, price history from both kept), favorites move with them, and old names that come in from a sync are stored the right way.
- Hovering suffix gear in the Price List shows that item's own tooltip ("Glorious Legplates of the Falcon" with its stats and Auctionator price), and shift-click links it, instead of the plain item.
- Suffix gear is listed by its real name ("of the Whale", "of the Knight") instead of Auctionator's suffix number.
- Handshakes send far fewer prices. The list is now split into 4,096 sections instead of 256, so one changed price only sends the ~20 prices in its section along with it, not ~350. The compare stays as small as before: it still starts with 256 sums, and when only a few of those differ the answer says exactly which of their 16 sections do, in the same reply. When most of the list differs (a first sync), whole groups go as before.
- **Everyone needs 1.5.2 to sync.** 1.5.1 keeps the old copies, so its list could never match.

## 1.5.1
- Bag slot counts in the /ah category browser are listed biggest first.

## 1.5.0
- The /ah category browser goes one level deeper for bags and quivers: open Container > Bag (or Soul Bag, Herb Bag, Quiver...) to list its slot counts, e.g. "18 slots", and click one to see only those. Slot counts come from Wowhead Forever's bag and quiver lists; a bag that isn't on them is read from its tooltip.

## 1.4.7
- The hidden AuctionatorSync channel no longer takes /1. When it joins before General, Trade and the rest, it now moves itself after every channel you chat in (the same as dragging it down in Chat Settings), so General stays /1, Trade /2 and so on. Other addons' hidden channels are left where they are.

## 1.4.6
- Out-of-date notices only go to the player who's out of date. The chat line naming other players on an old version is gone; they still show as **needs update** in the /async online list, and the log notes it.
- When someone with a newer AuctionatorSync is online (any realm or faction), chat tells you once per session that a newer version is out. If that version no longer syncs with yours, the notice says so in red: they ignore your copy until you update.
- Every message now carries the oldest version the sender syncs with, so older copies from this one on can tell their player they're being ignored.

## 1.4.5
- Fixed "error in CHAT_MSG_SYSTEM ... attempt to index local 'text' (a secret string value)" in chat, e.g. on "has come online" lines. Forever passes some system messages as secret values that addons can't read; the whisper-failed check from 1.4.4 now skips those.

## 1.4.4
- Fixed chat filling with "No player named 'X' is currently playing." when someone logged from one character to another mid-sync. Battle.net still reported their old character's name, so their messages kept that character showing online and it kept getting whispered sync data. The name the sender puts in the message now comes first.
- If a whisper to a sync partner fails because they've logged off, AuctionatorSync now marks them offline right away, stops sending to them and hides those error lines. Before, it waited up to ~4 minutes of silence.

## 1.4.3
- No whisper to players on old versions after all. Instead, a chat line tells you who's on an old version and needs to update to 1.4.0 or newer.
- New: when someone online runs a newer AuctionatorSync than you, chat says so once per session, with a reminder to update in the DrangedAddons manager. Versions before this one can't show that message.

## 1.4.2
- **No more syncing with versions older than 1.4.0.** They don't keep neutral auction house prices apart, so a Booty Bay, Gadgetzan or Everlook scan from one of them would land in everyone's normal prices. Nothing they send is used any more, and they're never picked to host. 1.4.0 and newer sync as before.
- Players on an old version show as **needs update** in the online list. You get one chat note naming them.
- They get one whisper asking them to update ("[AuctionatorSync] Your AuctionatorSync (v1.3.2) is out of date..."). Only the player who has been online longest sends it, at most once a day per player, so they aren't flooded. Battle.net-only friends can't be whispered by character name, so they only show as needing an update.

## 1.4.1
- Neutral auction houses are told apart with every check available, strongest first:
  1. The auctioneer's NPC ID, from Forever's own list: Kresky, O'reely and Graves (Booty Bay), Beardo (Gadgetzan), Grizzlin (Everlook), and Quickcoin, Forever's Booty Bay goblin in Redridge and The Barrens. The faction auction houses' auctioneers are listed too.
  2. The auctioneer's faction: goblins are neither Alliance nor Horde. An auctioneer not on either list goes by this.
  3. Where you are: Booty Bay, Gadgetzan or Everlook.
- When the checks disagree, the log says so.
- `/async ahinfo` prints what the checks saw at the last auction house you opened. That's the auctioneer, its NPC ID and faction, the location and the verdict, plus any auction house functions in the client whose names mention Neutral, Faction, Cut or Deposit.

## 1.4.0
- **Neutral auction house list.** Booty Bay, Gadgetzan and Everlook have their own listings, but Auctionator keeps one price list for everything, so a visit there overwrote your faction prices (and AuctionatorSync then shared them). Now, when the auctioneer you open has no faction, the prices Auctionator saves go to a separate neutral list instead. Your faction prices aren't touched.
- The neutral list syncs on its own: new prices go out to everyone when you close the neutral auction house, and at login you get what's new from someone who has it. Prices seen while nobody was online go out at your next login. Older versions ignore these messages.
- **Tabs in the Price List (`/ah`):** your faction's auction house (Alliance AH / Horde AH) and **Neutral AH**. It opens on Neutral AH while you're at a neutral auction house. Favorites, search and the filters work on both.
- While you're at a neutral auction house, Auctionator's own windows (selling, tooltips) still show your faction prices; the neutral ones are in `/ah`.

## 1.3.2
- The Filter's Slot, Stats and Sort by stat lists open beside the row you clicked again, level with its arrow, still capped at 14 rows with a scroll bar.

## 1.3.1
- The Slot, Stats and Sort by stat lists in the Price List's Filter show at most 14 rows (fewer if the screen ends sooner) and scroll with the mouse wheel or the bar on the right. They open level with the top of the Filter panel instead of running off the bottom of the screen.

## 1.3.0
- **One window.** `/async` now holds everything: the settings and **Sync now** at the top, the online list under them, then the Sync Monitor and the log. The separate Sync Monitor window and its button are gone (`/async monitor` and `/async log` open `/async`). The Monitor's footer now lists only benched hosts, since the online list shows who's in sync.
- **Always on:** sharing your scans, syncing when you log in, and the log are no longer options. The `/async` settings are just **Show chat messages** and **Show minimap button**, side by side.
- **Price List filters like CraftRoute's.** The Filter dropdown in `/ah` has three new lists that open to the side:
  - **Slot:** show only gear for the ticked slots (Head, Chest, One-Hand, Trinket, Bag...). Only slots that have prices are listed.
  - **Stats:** show only items with every ticked stat: attributes, spell (healing, spell damage per school, spell crit and hit, mana per 5), physical (attack power, crit, hit), defense (armor, defense, dodge, parry, block, health per 5), resistances, bag slots.
  - **Sort by stat:** sort by one stat, highest first (click the top line to flip it). The value shows next to each item's name. Clicking a column heading goes back to the column sort.
  - Stats are read from each item's tooltip, so "Equip:" bonuses count. Each item is read once per session.

## 1.2.3
- Shift-clicking an item in the Price List (`/ah`) links it the way it would from your bags: into the open chat box, or the auction house or profession search if that's where you're typing. With nowhere to put it, chat opens with the link in it. Before, with no chat box open, the item's name went into the Price List's own search box instead.
- The row tooltip lists both clicks: Shift-click to link, right-click for favorites.

## 1.2.2
- The Price List (`/ah`) opens on **Favorites** when you have any favorite with a price, and on **All** otherwise. It picks again each time you open it.

## 1.2.1
- The favorite star is now the first thing in each Price List row, before the price, instead of between the price and the item icon.

## 1.2.0
- **Favorites in the Price List (`/ah`).** Every row has a star: click it (or right-click the row) to add the item to your favorites, and again to remove it. **Favorites**, under **All** in the sidebar, lists just those items, with their count. Search, sorting and the Filter work inside it too. Favorites are saved for the whole account. **Clear filters** goes back to All.

## 1.1.1
- Fixed: "error in CHAT_MSG_ADDON ... BNSendGameData(): message length cannot exceed 255 bytes". Messages to Battle.net friends went out in 4,000-byte pieces, but the bundled ChatThrottleLib only allows 255, so anything bigger than a status update to a Battle.net friend failed. Every route now uses pieces of at most 255 bytes, header included.
- A failed send is logged instead of raising an error in the middle of handling a message.
- Hosts are no longer picked ahead of others for being Battle.net friends (that relied on the bigger messages).

## 1.1.0
- **Bigger online list in `/async`.** The price check item is gone, and the player table takes its place. The window is wider, so long statuses ("handshaking with ... - receiving 1,200 / 4,000") fit. The table shows up to 16 players, then scrolls (mouse wheel or the bar on the right), with "1-16 of 20" underneath.
- **Search by name.** Type in the box next to "Online" to show only matching players; the matching part of each name is highlighted. Combines with the Version and Status filters ("Showing 3 of 12"). The x clears it.

## 1.0.1
- Fixed: an Auctionator scan could stop at 98-99%. Auctionator calls our price hook and our scan listener without error protection, so any error on our side stopped its last step. Both are now guarded, and the scan-complete work (sharing your prices) runs a frame later, outside Auctionator's own code.
- Fixed: players could stay on "waiting to sync" or "handshaking" until they relogged. Looking for a host now gives up after 60 seconds (or at once if the only candidates are benched), carries on with the player's own prices and retries 20 seconds later. A failed handshake also retries after 20 seconds instead of waiting for the 2-minute self-repair. A watchdog now ends any handshake that lost its timer, and restarts the sync if its own check errors.
- Fixed: a player with no name in the online list. Battle.net can report an empty character name; messages now carry the sender's name, and a Battle.net message from a player already known through the guild is matched to them by session.

## 1.0.0
- First live release for WoW Forever. The addon is now listed for Forever only (the Classic beta has ended). No changes in game.

## 0.20.2
- Fixed: the DrangedAddons manager showed a blank "A" instead of the icon. icon.ico held 24-bit images inside a 32-bit icon, which the manager can't read; it's now saved with transparency (32-bit) throughout, like CraftRoute's.

## 0.20.1
- New icon: the gold coin stack (game icon inv_misc_coin_02), upscaled to 64x64 and sharpened, the same way as CraftRoute's. Used for the addon list, the minimap button, the options page and the DrangedAddons manager (icon.ico: 64/48/32/16 px).

## 0.20.0
- **The log and the Sync Monitor are one window.** The log sits at the bottom of the Sync Monitor and moves down as the monitor rows above it grow. Drag the corner grip to make the log taller or shorter (remembered).
- The **Log** button is gone from `/async`; **Monitor** opens the combined window. Ticking **Verbose mode**, `/async log` and `/async monitor` all open it too.
- The window no longer docks itself to other windows. It opens where it was, and only moves (to a free spot beside, unattached) if that would put it on top of another AuctionatorSync window.

## 0.19.3
- The Price List remembers where you put it, across /reload, relogs and updates. Once moved, it always reopens there (other windows still dock beside it). Until you've moved it, it opens docked as before.

## 0.19.2
- **A much quieter log:** only activity now. Who came online or went offline, "X is syncing with Y", "X is in sync", scans being shared and updates arriving, and problems (dropped or benched hosts, failed syncs, players who can't sync). Batch-by-batch progress, section comparisons, piece splits and merge details are no longer logged: the Sync Monitor shows that live.

## 0.19.1
- **Less status chatter during transfers, so handshakes get more of the bandwidth.** Progress-only status updates (a percentage moving) now go out at most every 10 seconds; real changes (starting or finishing a sync, a new fingerprint, hosting) still go out within 2 seconds. Before, a transfer sent a status update every 2 seconds, which used up a large share of the game's limited allowance for addon messages.
- Status updates go on the hidden channel only when someone online can't be reached through the guild, instead of on both every time. Logins still look everywhere.
- (The log itself never sends anything: it's only on your own screen.)

## 0.19.0
- **Stalled handshakes are dropped and moved on.** A handshake piece is only kept alive while prices are actually moving (our upload batches going out or the host's reply batches arriving). Before, any message from the host, even its once-a-minute heartbeat, kept a stuck piece alive forever. If nothing moves for 60 seconds:
  - the host is told to stop (it stops sending that piece and stops hosting it),
  - our upload to it stops,
  - the piece goes to another in-sync host and starts again,
  - and the stalled host is **benched for 10 minutes**: it isn't picked as a host for any handshake until then. A host that doesn't answer the compare step within 45 seconds is benched the same way.
  - With no other host free, the handshake stops cleanly and tries again later.
- **Sync Monitor:** the activity is split into **Activity** (what they're doing: "Handshaking: sending", "Receiving", "Sharing", "Hosting") and **Amount** (its x / y, e.g. "1,500 / 4,000"), for everyone's rows. Benched hosts are listed at the bottom with the time they have left.

## 0.18.1
- Fixed handshakes getting stuck on "comparing". If a player reloaded mid-handshake (e.g. to update), their host kept sending them the whole old reply, minutes of data they'd throw away, and the new handshake's small "which sections differ" answer queued behind it.
  - Transfers now go out one batch at a time (the next batch is only queued once the last has actually been sent), so they can be stopped midway.
  - When a player reloads (a new login session) or goes offline, everything still unsent to them is dropped, along with any handshake piece being hosted for them. The log notes it.
- The compare step gives up on a host after 45 seconds (it was 3 minutes) and compares with another in-sync player instead.
- The compare step names who it's waiting for: "comparing - waiting for Confuciussay Dranged".

## 0.18.0
- **Much faster handshakes for returning players.** A login handshake now only moves prices that can actually be new: the newcomer sends the prices it has seen since its last sync (at which point its list matched the master list), and the host sends back the prices it has seen since then plus any that differ from what the newcomer sent. Before, any section with a single different price was exchanged in full both ways, which after a scan meant nearly the whole price list (minutes, given the game's limit on addon messages). Someone who synced yesterday and hasn't scanned since now moves a few hundred prices instead of thousands.
- If a quick handshake ever leaves someone not matching the master list (say they last synced with a different group), the self-repair runs a **full** handshake. A first-ever sync is always full. The log says which kind each handshake is.
- "Last sync" only moves on once a handshake really ends matching the master list.
- Item numbers are sent as numbers rather than text: about 15% less data.

## 0.17.2
- **Handshake progress covers the whole handshake**, not just the last step: comparing, then sending your prices to the hosts, then receiving theirs, weighted by how many prices each moves. The step shows next to the percentage: "handshaking with Lexi Ble +2 - sending 1,500 / 4,000 (31%)" in the online table, and "Handshaking: sending 1,500 / 4,000" in the Sync Monitor (other players see it too).
- The log covers the comparing step: when the section sums have actually gone out, and how many sections the host says differ.
- The Sync Monitor is a little wider to fit.

## 0.17.1
- The Sync Monitor has its own buttons instead of opening with the log: **Monitor** in `/async` (next to Log) and **Sync Monitor** at the top of the log window. Opened from the log while the settings window is closed, it docks to the log. Also `/async monitor`.
- The `/async` buttons are a little narrower to make room.

## 0.17.0
- **Sync Monitor:** a torrent-client style window that opens alongside the log (and closes with it), docked beside it.
  - Top line: the master list (short fingerprint), how many prices this character has, when the newest price was seen, and how many are online.
  - One row per player who is doing something right now: **Activity** (handshaking, looking for hosts, receiving, sharing, hosting, or a mix), a **Progress** bar, **Hosts** (how many hosts their handshake is pulling from), **Hosting** (how many handshakes they're serving) and **Syncing to** (the master list version they're catching up with).
  - **Transfers on this character:** each handshake piece (host, sections, prices so far) and each batch transfer in or out, with progress and a time-left estimate.
  - Everyone else is compacted underneath: **In sync**, **Not in sync yet**, and **Can't sync (old version)**.
- Players share a little more in their status (hosts in use, target master list, receive and send progress) so their rows can show it. Everyone needs 0.17.0 for other players' rows to fill in fully.

## 0.16.2
- **Whoever just scanned is in sync.** The master list is now the version holding the newest price (equally new: the one most players hold), so after a scan the scanner leads and shows "in sync", instead of being outvoted until the others caught up. Before, a long share could even make the scanner "re-sync" back to the older list.
- New status **receiving updates** (yellow): a player whose prices are still arriving shows this instead of "not in sync yet"; the self-repair also waits while prices are arriving.
- **Progress in the log:** big transfers log every batch on both ends: "Grove -> everyone: sent 1,000 / 1,876 prices (scan prices, 53%)" once a batch has actually gone out, and "Fred Dingo <- Grove: 1,000 / 1,876 prices (scan prices, 53%)" as it arrives. This covers scan shares, handshake pieces and replies, and share-outs.
- Prices travel in batches of 500 instead of 1,500, so progress moves in finer steps.

## 0.16.1
- The number of hosts a big sync uses now adapts: at most half of the in-sync players who aren't hosting anyone (so others logging in at the same time still find a free one), at least 16 sections per host, and never more than 6. Small groups end up much as before; busy guilds can spread a big sync wider.

## 0.16.0
**Protocol 4: any in-sync player can host, and big syncs pull from several hosts at once.** Everyone needs 0.16.0; older versions show as "needs update".
- **No single host any more.** Anyone who holds the master list can host a handshake. A newcomer picks the least busy one (Battle.net friends first among equals, then at random), so people logging in together spread out instead of queueing behind one player. Each finished player becomes another possible host.
- **Swarming:** when more than 16 of the 256 sections differ (a first sync, or someone back after a while), the sections are split across up to 4 in-sync hosts at once, each merging and sending back its share. The game limits how fast each player can send, so several senders make big syncs up to about 4x faster. If a host goes quiet, its share moves to another.
- **The master list is the fingerprint most ready players hold** (ties: the one with the newer newest price). Each player now also shares the time of their newest price. When two versions of the list meet, they're merged by the next handshake (the 2-minute self-repair), and nothing is lost, because merging is newest-wins per item in any order.
- **Online table:** "handshaking with Lexi Ble +2 (61%)" shows progress; "in sync - hosting 2" shows who's serving; the crown marks players hosting right now. Hover a row for that player's newest price time.
- **Log:** who is comparing with whom, how the differing sections were split ("splitting across 3 hosts: Lexi Ble (40), Fred Dingo (40), Grove (39)"), what each host sent, reassignments, and who is hosting.

## 0.15.13
- Descriptions now say when prices are shared: whenever someone views or scans the auction house and discovers new prices.

## 0.15.12
- Shorter, to-the-point descriptions (AddOns list tooltip, Options > AddOns page, README, repository description).

## 0.15.11
- Descriptions rewritten as feature lists (AddOns list tooltip, Options > AddOns page, README, repository description).

## 0.15.10
- Updated descriptions to match what the addon does now (the AddOns list tooltip, the Options > AddOns page, the README and the repository description): the shared, always-newest master price list, silent syncing at login and after scans, and the Price List.

## 0.15.9
- Shift-clicking a bag item into the Price List search no longer also opens the stack split box (Blizzard's or EllesmereUI's). When the Price List isn't the one taking the click, splitting works as normal.

## 0.15.8
- Price List search: a small **x** inside the end of the search box clears it (shown only when there's text), and clicking into the box selects what's there, so you can just start typing to replace it.

## 0.15.7
- Docked windows move as one group: dragging any of them (the Price List, the settings window or the log) moves the whole group together. Hold **Alt** while dragging to take just that window out of the group.

## 0.15.6
- Docked windows stay docked: a window that opened beside another is attached to it, so dragging the Price List (or whichever window it docked to) brings the docked windows along. Dragging a docked window itself detaches it.

## 0.15.5
- Price List: shift-click an item (in your bags, a chat link, anywhere) while the Price List is open and its name goes into the search box, like at the auction house. While you're typing in chat, the link goes to chat as usual.

## 0.15.4
- The Price List's **Settings** button now toggles the `/async` window: click it again to close it.

## 0.15.3
- The three windows (`/async`, the log and the Price List) no longer open on top of each other. One that opens while others are up docks beside them, edge to edge with the tops level: to the left of the first open window if it fits on screen, otherwise to its right, below or above, never overlapping. With nothing else open, a window opens where you last left it.

## 0.15.2
- Fixed: the clear button next to **Filter** was invisible (its icon doesn't exist on Forever). It's now a small **X** button in the same style as Filter and Settings, greyed out when there's nothing to clear.

## 0.15.1
- Price List Filter: nothing is ticked to start, and nothing ticked means no filter. Ticking something turns that filter on; for **Rarity**, ticking qualities shows only those (untick them all and every quality shows again).
- A small red X next to **Filter** clears just the Filter dropdown. The **Clear filters** button above the categories clears everything: category, search and the Filter dropdown.

## 0.15.0
- **Price List Filter**, like the auction house's: a **Filter** button next to the search box opens a panel with **Level Range** (min / max required level), **Uncollected Only** (gear whose appearance this account hasn't collected), **Usable Only** (items this character can use), and **Rarity** (Poor to Legendary, in their colours, all ticked to start). The button reads "Filter *" in blue while any of these are active, and **Clear filters** resets them along with the category and search. Uncollected Only and Usable Only only appear if the game client supports them.
- The name book now also keeps each item's required level (needed for Level Range). Items saved before this version get it added once, behind the usual loading bar.
- **Settings** button at the top right of the Price List opens the `/async` window.

## 0.14.0
- **Minimap button:** left-click opens the settings, right-click the Price List, drag to move. It works with minimap-button collector addons (LibDBIcon). **Show minimap button** in `/async` hides or shows it.
- The addon list button at the top of the minimap opens AuctionatorSync too (left-click settings, right-click Price List).
- **Options > AddOns > AuctionatorSync:** a page with the icon, a short description of what the addon does, and **Open settings** / **Open Price List** buttons.
- Price List: the Price column is wider, so even the gold cap (9,999,999g 99s 99c) fits inside it; the other columns moved over to make room.

## 0.13.5
- Price List: much smoother scrolling. Scrolling now only redraws the visible rows; the filtered, sorted list is kept and only remade when the search, category, sort or prices change (before, every scroll step re-sorted the whole list). Names are lowercased once per item instead of on every comparison, the sidebar keeps its counts between scrolls, and the background refresh only rebuilds when prices have actually changed.

## 0.13.4
- Quick ways to open the Price List: **`/ah`**, and a key binding. Set the key under Options > Keybindings > AddOns > AuctionatorSync ("Open / close the Price List"); there is no default key, so nothing of yours gets overwritten.

## 0.13.3
- Price List: a **Clear filters** button above the categories sets the category back to All and empties the search. It is greyed out while nothing is filtered.

## 0.13.2
- Price List: prices are split into aligned gold, silver and copper parts, so every gold amount lines up under the others, likewise silver and copper. Silver and copper always show two digits (12g 05s 00c); under 1 gold, the gold slot is left empty.

## 0.13.1
- Price List: tidied the top row. The search box lines up with the list, the item count sits at the far right, and the overlapping note is gone (hover the **Available** heading for what that column means).

## 0.13.0
- **Price List:** browse the master list's prices anywhere, without being at the auction house. Open it with the new **Price List** button in `/async` (or `/async prices`).
  - Laid out like the auction house: a category sidebar on the left (**All**, then each category with its item count; click one to show it, and its subcategories open underneath, click again to close them), a **search** box that filters by name as you type, and a list with **Price | Name | Available | Last seen** columns. Click a column to sort, again to reverse.
  - Names in their quality colours, item icons, gear with its item level. Hover an item for its full tooltip (including Auctionator's price lines); Shift-click to link it in chat.
  - Last seen is coloured: green this hour, yellow today, red this week, grey older. Available is the quantity the last scan saw that day.
- **Item names always display properly.** A background warm-up after login quietly asks the game for each item's name and quality, and a saved name book keeps them for next time. If the window is opened before that's finished, it shows a "Loading item details... 1,240 / 1,284" bar instead of half-drawn rows; anything that never loads (an item removed from the game) is left out.
- The text beside **Sync now** shows just the last sync time (the realm is still in `/async status`).

## 0.12.7
- When there's no last-sync time to show for the host, the Last sync column says **host** (in green): the host holds the master list, so it's in sync by definition.
- The log window opens to the left of the `/async` window (its top-right corner against the `/async` window's top-left) instead of underneath it. It can still be dragged anywhere.

## 0.12.6
- **Click a column heading for a dropdown** with its sort choices and, on Version and Status, its filters, each ticked when active: Player - A to Z / Z to A; Version - Newest first / Oldest first, then All / Up to date / Old; Status - In sync first / Not in sync first, then All / In sync / Not in sync; Last sync - Most recent first / Longest ago first. Each heading has a small arrow to show it opens a menu; the sorted column's heading is white, a filtered one shows the filter in blue.
- No more tooltips on the column headings, and the separate filter arrows are gone.

## 0.12.5
- **Last sync** is coloured too: **green** under 10 minutes ago, **yellow** under an hour, **red** under a day, **grey** older or unknown.
- The heading filter lists colour their choices to match (Up to date / In sync green, Old / Not in sync red).

## 0.12.4
- Status uses the same colours as Version: **green** in sync, **yellow** handshaking or waiting to sync, **red** not in sync yet, **grey** needs update.

## 0.12.3
- Version numbers in the online list are coloured against the newest version anyone online runs: **green** the newest, **yellow** the same release with an older patch (0.12.1 when 0.12.2 is out), **red** an older release that still syncs (0.11.x), **grey** too old to sync at all.

## 0.12.2
- **Filters moved into the column headings; the Show dropdown is gone.** Click a heading to sort (again to reverse), as before. **Version** and **Status** also have a small arrow next to the name that opens a filter: Version - All / Up to date / Old (older than the newest version anyone online runs); Status - All / In sync / Not in sync. Each choice shows how many players it matches, with a tick on the current one. While a filter is on, the heading shows it in blue ("Old", "Not in sync"); both filters can be on at once.
- The host is always pinned to the top of the list, whichever column you sort by.

## 0.12.1
- The online list's filter is a dropdown: "Show: All" with an arrow; click it for All / In sync / Not in sync / Needs update, each with how many players it shows, and a tick by the current one. Clicking anywhere else closes it.

## 0.12.0
- **The online list is a table:** Player, Version, Status and **Last sync** columns, with column headings over a gold line and striped rows. The host has a crown (like a group leader's). Hover a row for the full status, version and the exact last-sync time.
- **Last sync** per player: when they last finished a handshake (either side), received prices from a sync, or shared their own scan, shown as "just now", "5m ago", "2h ago". Players share it with each other, so everyone sees everyone's.
- **Sort:** click a column heading to sort by it, and click again to reverse; an arrow marks the active one. Sorting by Status keeps the host first.
- **Filter:** the **Show:** button cycles through All, In sync, Not in sync and Needs update.
- `/async status` adds each player's last sync time. The window is a little wider to fit the new column.

## 0.11.1
- The online list, `/async status` and the log use the character's own name instead of "You" / "you" ("Confuciussay is handshaking with Lexi Ble (host)", "Lexi Ble received 340 prices from Fred Dingo; 40 newer than Lexi Ble's"). The price check says "From <name>'s scan".

## 0.11.0
**Sync redone around a master list.** Everyone needs 0.11.0; older versions show as "needs update" and can't sync.
- **Everyone with AuctionatorSync syncs.** The guild / friends list / Battle.net options are gone: players are found through your guild, friends list, Battle.net friends and a hidden AuctionatorSync channel (kept out of your chat windows), and nobody is filtered out. Before, a whisper from a friend was ignored unless *you* also had *them* on your friends list, which is why friends and Battle.net friends often never synced.
- **A fingerprint of everyone's prices.** Each player's price list has a fingerprint (256 section sums). Equal fingerprints mean the same master list, so "in sync" is something the addon knows, not a guess.
- **Two triggers:**
  1. Someone comes online: they handshake with the host (picked automatically from players already in sync, online longest). Only the sections whose fingerprints differ are exchanged, so logging in when nothing changed sends almost nothing. The host merges the newest prices into the master list, sends the newcomer what it was missing, and shares what the newcomer brought with everyone else.
  2. Your Auctionator prices change: when a full scan finishes, or you close the auction house after searching, the changed prices go to everyone online. This replaces the 1-minute share timer.
- **Safety net:** if your prices differ from the host's for 2 minutes (say two people logged in at once), you quietly handshake with the host again.
- **Online list redone:** everyone online, you included, with their version and status: **in sync**, **handshaking with ...**, **waiting to sync**, **not in sync yet** or **needs update**. The host is first, marked with a star and "host". The header shows how many are in sync; click it to fold the list into one summary line.
- **Detailed log (Verbose mode), with player names:** who came online or went offline, who is handshaking with whom, which sections differed, how many prices were sent and received, "new master list generated", "master list ready: sharing ... with N other players", who is now in sync, scans starting and finishing, and what your scans shared.
- Same-time ties (two different prices seen in the same second) go to the lower price on every player, so everyone ends up identical.
- `/async status` prints the same overview: your fingerprint and every player's status.
- All prices count now; the 7-day limit on synced prices is gone.

## 0.10.1
- The realm and last-sync text in `/async` no longer runs under the new Log button.

## 0.10.0
- **Verbose mode and log window.** Tick **Verbose mode** in `/async` (off by default) and a log window opens showing what AuctionatorSync is doing, step by step and timestamped: Auctionator scans starting and finishing, changed prices shared or kept for later, every hidden message sent (>>) and received (<<), who answered at login, which host was picked and why, how many prices were uploaded, received and changed, what a host sent back and passed on, and anything ignored (another realm or faction, someone not in your guild or friends list).
- The log keeps the last 500 lines, even across `/reload`, so you can look back at what happened. **Clear** empties it; scroll with the mouse wheel (Shift jumps to the top or bottom); drag the corner to resize. Only you can see it.
- Open it any time with the **Log** button in `/async` or `/async log`. It only records while Verbose mode is ticked.
- `/async debug` now opens the log too (the old debug chat lines are gone).

## 0.9.0
**New way of syncing at login: compare with a host.** Everyone needs 0.9.0; older versions can't act as host.
- When you log in, the addon picks a host automatically: whoever online has been on longest, preferring people who've finished their own sync. You never pick anything yourself.
- You and the host compare prices item by item. For each item, whichever of you saw it more recently wins. You get every price where the host's is newer or you don't have it, and the host gets every price where yours is newer.
- The host then passes the new prices you brought on to everyone else online. Everyone online ends up with the newest prices any of you has seen, and that combined data travels on to whoever logs in next. Prices from a group of friends you were never online with now reach everyone too, carried along by whoever overlaps both groups.
- If the host logs off or goes quiet partway through, the addon moves on to the next person.
- Alone, nothing happens. Your prices simply go into the compare the next time you're online with someone.
- Replaces the old one-way catch-up, which only pulled toward whoever logged in, from just one friend, and could skip data from friends you'd never been online with.
- Everything still travels as hidden addon data, never chat. The chat line reads "Synced: updated N prices." or "Up to date.", and you can turn it off.
- Live sharing of your new scans to friends online is unchanged.

## 0.8.0
- **Your scans reach friends even if nobody was online when you scanned.** Changed prices that couldn't be sent now wait in a queue, kept across logouts, instead of being dropped. As soon as anyone with AuctionatorSync comes online, whether they log in while you're on or you log in while they're on, the queue goes out a few seconds later (one guild message covers the whole guild). Before, a catch-up only ever pulled prices toward whoever had just logged in, so your scan could miss friends who were online before you.
- An item a friend has since updated with a newer price is dropped from your queue; an item whose price went back to what you last sent is skipped.
- Updates are only sent to people who are still online, so you no longer see "No player named ... is currently playing." for friends who logged off.

## 0.7.2
- New icon: a bronze gavel on its sound block with a blue sync badge (two circling arrows) in the corner, replacing the goblin auctioneer. Original artwork, in the spirit of Auctionator's gavel.

## 0.7.1
- New icon: a goblin auctioneer behind his podium, gavel raised. Shown in the game's AddOns list and in the DrangedAddons manager.

## 0.7.0
- **Online list grouped by version.** The `/async` window shows everyone online with AuctionatorSync, you included, as one compact line of counts per version ("v0.7.0 ×3   v0.6.1 ×1"). Click the header to expand it into names per version, and click again to collapse; the window remembers which you chose. The newest version is green and older ones are orange, so you can see who needs to update. Only people who are actually online are listed, and the window resizes to fit.
- `/async status` lists who's online the same way, grouped by version.
- Fixed: the first `/async` after logging in did nothing, and you had to type it twice.

## 0.6.1
- Messages no longer name who prices came from. Chat says "Updated 37 prices.", "Caught up: updated 812 prices." and "Up to date.", and the price check says "From AuctionatorSync" (or "From your scan").

## 0.6.0
- **Price check in `/async`:** the latest item whose price changed, as an item button with its icon, name, new price (and what it was), and whether it came from your scan or a friend, and when. Hover for the full tooltip, including Auctionator's price lines; Shift-click to link it in chat. If a friend's price for the same item matches, you're in sync.
- **You no longer sync with yourself.** Your own messages could come back to you and be taken for a friend's (you'd see "Catching up ... from <your own name>"). Every message now carries a random per-login ID, and anything carrying your own ID or name is ignored.
- **Accurate catch-ups after a scan** (replaces 0.5.0's "nothing to catch up"). A catch-up still waits for a running scan, then asks a friend for what the scan didn't cover: your request lists the items your scan priced, and the friend skips those it saw before your scan, since yours are newer. Prices for items your scan didn't see (nothing listed at the time) still come through, as does anything newer than your scan.
- Friends who were offline when you scanned get your changes in their next catch-up, as before; friends online get them with the next update.

## 0.5.0
- **No catch-up from friends right after your own scan.** AuctionatorSync now knows when an Auctionator full scan starts and finishes (it listens to Auctionator's own scan events and still changes nothing in Auctionator).
  - While a scan runs, a catch-up waits for it. If it was still asking around, it's called off.
  - When the scan finishes, your prices are the newest, so instead of fetching prices you'd only throw away you get one line: "Your scan is the newest, so there's nothing to catch up."
  - Later catch-ups only ask friends for prices they saw *after* your last full scan, so anything your scan already covers isn't sent.

## 0.4.0
- **Sign-in message:** a few seconds after you're in the world, one line says the addon is ready, who it syncs with and that `/async` has the options. A few seconds later, one more line gives the catch-up result: "Up to date with Bob and Alice.", "Caught up: updated 812 prices from Bob." or "No one online with AuctionatorSync yet."
- **Shorter, clearer chat.** Updates from friends are one line: "Updated 37 prices from Bob." Updates from several friends arriving together share one line ("Updated 52 prices from Bob, Alice and 2 others."). Nothing is said when nothing changed, and sending is never announced. Big numbers get thousands separators.
- **Show chat messages** box in `/async` (on by default): untick it to hide the sign-in and sync messages. Replies to `/async` commands and **Sync now** still show, since you asked for them.
- `/async status` reads as three short lines; `/async help` is one line.

## 0.3.0
- **Changes go out on a timer.** Your scans' changed prices are collected and sent as one update every minute (every 5 minutes once we go live), not straight after each scan. An item that changes several times in that window is sent once, with its newest price; one that goes back to the price it had at the last update isn't sent at all. **Sync now** sends what's collected straight away.
- **Only different prices are written.** A friend's price only goes into your Auctionator data when it's newer *and* different from yours. A newer sighting of the same price just updates AuctionatorSync's own timestamp, and an older price is never written.
- **One chat line per sync, with the total:** "Synced 4213 changed prices from Bob (6000 checked)." Big syncs still travel in batches of 1500, but you only hear about it once the last batch is in.

## 0.2.0
- **Only changed prices are sent.** AuctionatorSync now remembers each item's price before a scan, so a rescan that finds the same price sends nothing. Catch-ups only carry prices that changed since your last catch-up, not every price seen since then.
- A newer sighting of the same price still updates the item's timestamp (so the freshest sighting keeps winning), but it isn't counted or announced.
- **One chat line per transfer:** "N changed prices from Bob." when the last batch arrives, instead of a line for every batch of 1500. Only real changes are counted.
- After a catch-up, if the friend you caught up from sent prices that are older than yours and different, your newer ones go back to them, so you both end up with the same prices.

## 0.1.0
First version.
- Shares Auctionator prices with your **guild**, **friends list** and **Battle.net friends** on the same realm and faction who also run AuctionatorSync.
- **Your scans go out automatically:** a few seconds after a scan finishes, the prices it found are sent to everyone online with the addon.
- **Catch up on login:** when you log in, the addon asks who has prices you missed, picks the friend with the most, and fetches them (only prices from the last 7 days).
- **The newest price wins.** AuctionatorSync times every price, so an older price never replaces a newer one. Friends' prices also go into Auctionator's day-by-day history on the day they were seen.
- Works alongside Auctionator without changing it: it watches Auctionator's price saving from outside and writes into the same price table a scan fills.
- `/async` opens a window with the settings, **Sync now** and who's online with the addon. `/async sync`, `/async status`, `/async debug`.

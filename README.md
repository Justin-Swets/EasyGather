<img src="branding/easygather-logo-wordmark-400.png" alt="EasyGather" width="200" align="right">

# EasyGather — Mining and Herbalism helper for World of Warcraft: Forever

A small, lightweight gathering addon. It shows what a node needs and what it's worth, remembers where you found it,
and tracks what your gathering earns. Everything is information; it never gathers or clicks anything for you.

## Install
1. Find your Forever install: `World of Warcraft\_forever_\`.
2. Copy the `EasyGather` folder into `<that folder>\Interface\AddOns\` so you have `...\AddOns\EasyGather\EasyGather.toc`.
3. `/reload` or restart, and enable it on the AddOns screen. `/eg` lists the commands; there is also a minimap button.

## Features

### Skill and price on node tooltips
- Hover any ore vein or herb in the world to see the required skill and the current AH price for one item.
- The skill is coloured by your own level: red (can't gather yet), orange, yellow, green, grey (no more skill-ups).

### Saved nodes
- Every node you gather is saved with its position, how many times you've gathered it and when.
- **Minimap:** a tiny red dot per saved node, small enough to sit inside the game's own node icon so you can still
  see whether the node is up. Hover it for skill, price and history.
- **World map:** item icons mark your saved nodes. The EasyGather button in the map's bottom-left corner opens a
  filter: tick the herbs and ores you want to see (sorted by AH price, most profitable first). The filter applies to
  the minimap dots too. Right-click the button to hide or show all pins.
- Nodes you tried without enough skill are saved too and marked with a red X on the world map.

### Scarce drops
- Tracks how often each node type gives something rare besides its main item (gems, Elemental Earth, Black Vitriol,
  Swiftthistle, Wildvine...). Common stones aren't counted.
- Shown in node tooltips, e.g. `Scarce drops: 12% (3 of 25)`, with your most common finds.

### Gold per hour bar
- A slim bar at the top of the screen: **Gold/hr**, **Gathered** (ore and herbs at AH price), overall **Scarce**
  rate, **Vendor** (grey and white mob drops at vendor price), **Coin** looted and session **Time**.
- Hover any section for its statistics. Left-click EG to open session history; right-click EG or Time to reset.
- A new session starts at each login (`/reload` keeps it); finished sessions where you gathered something are saved
  to history.
- Gold/hr is recalculated once a minute.
- With **AHledger** installed it sits right below AHledger's bar and moves with it.

### EasyGather window
- Left-click the minimap button or `/eg window`. Tabs: **Sessions** (current and past sessions with gold/hr,
  earnings and top zone; click one for its route), **Gathered items** (this session, today, all time, with value), **Nodes & scarce**
  (skill, saved locations, gathers, scarce rate, best zone), **Routes** and **Settings** (pin, bar and button toggles,
  reset and clear tools).
- Updating from 1.0 imports what 1.0 saved: gathers per node type and exact scarce-drop counts.
- A one-time "What's new" popup appears after an update; `/eg news` shows it again.

### Routes
- The path you ride is recorded per session (one point every ~30 yards; only the main zone is kept when the session
  ends). Click a session to see it on the world map. Code: `EasyGather/Routes.lua`.
- **Plan Route** (map filter panel, or click a zone on the Routes tab): a loop through the ticked node types.
- **Optimized Route** (map panel, or shift-click a zone): groups worth-it nodes into hotspots and draws one smooth
  loop. A node is worth a stop when its value (AH price x measured yield) beats your average gold/hr over ~14 seconds
  of stop and detour; others are greyed out, listed in the banner and marked in tooltips.
- The optimized loop has 8, 12 or 16 stops (**Length** button) and follows ground EasyGather has learned from your
  riding (a 50x50 grid per zone of where you ride, swim and fight), avoiding water and fights. Click a stop to avoid
  that area; **Mark blocked** lets you paint mountains and other ground you can't cross. Both are saved per zone.
- Recording and planning can each be turned off in Settings.

### AH prices
- Uses **Auctionator** prices when Auctionator is installed.
- Otherwise click **Scan Ore/Herbs** at the top of the Auction House (or `/eg scan`). The button shows progress;
  click it again to cancel. A fresh EasyGather scan is used over older Auctionator prices.

## Commands

| Command | What it does |
|---|---|
| `/eg` | List all commands |
| `/eg window` | Open the EasyGather window |
| `/eg scan` | Scan AH prices for ore and herbs (Auction House must be open) |
| `/eg list` | Nodes saved in your current zone |
| `/eg minimap` / `/eg map` | Show or hide minimap / world map pins |
| `/eg gph` | Show or hide the gold per hour bar |
| `/eg reset` | Start a new gold per hour session |
| `/eg button` | Show or hide the minimap button |
| `/eg news` | Show what's new in this version |
| `/eg status` | Details to include when reporting a problem |
| `/eg clear` / `/eg clear all` | Delete saved nodes for this zone / everywhere |

**Minimap button:** left-click opens the EasyGather window, right-click shows or hides the gold per hour bar, shift-right-click
lists this zone's nodes. Drag to move.

## Good to know
- The game blocks addons from reading the names of its own minimap node icons, so EasyGather can't add skill or
  price to the game's minimap tooltip. It shows them on the world node tooltip and on its own pins instead.
- A node needs to be gathered (or attempted) once before it gets a pin.

## Releasing
Push a version tag and GitHub Actions packages the addon (see `.pkgmeta`) and publishes it:

```
git tag -a v1.3.0 -m "EasyGather 1.3.0"
git push origin v1.3.0
```

The CurseForge upload needs the `CF_API_KEY` repository secret and `## X-Curse-Project-ID` in `EasyGather/EasyGather.toc`.

## Branding
`python branding/make_logo.py` redraws the logo (needs Microsoft Edge for rendering). Lettering is Cinzel, under the
SIL Open Font License (`branding/fonts/OFL.txt`).

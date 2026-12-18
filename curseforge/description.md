# EasyGather

A small, lightweight Mining and Herbalism helper. It shows you what a node needs and what it's worth, remembers where you found it, and tracks what your gathering is earning.

## Features

**Skill and price on node tooltips**
- Hover any ore vein or herb in the world to see the required skill and the current AH price for one item.
- The skill is colored by your own skill level: red (can't gather yet), orange, yellow, green, grey (no more skill-ups).

**Saved nodes on your maps**
- Every node you gather is saved: where it was, how many times you've gathered it, and when.
- **Minimap:** a tiny red dot marks each saved node. It's small enough to sit inside the game's own node icon, so you can still see whether the node is up. Hover the dot for skill, price and history.
- **World map:** item icons mark your saved nodes. Click the EasyGather button in the map's bottom-left corner to filter which herbs and ores are shown, sorted by AH price so the most profitable are on top. The filter applies to the minimap dots too. Right-click the button to hide or show all pins.
- Nodes you tried to gather without enough skill are saved too and marked with a red X on the world map.

**Scarce drops**
- Tracks how often each node type gives something rare besides its main item: gems, Elemental Earth, Black Vitriol, Swiftthistle, Wildvine and so on. Common stones aren't counted.
- Shown as a percentage in node tooltips, e.g. `Scarce drops: 12% (3 of 25)`, with your most common finds listed.

**Gold per hour bar**
- A slim bar at the top of the screen showing **Gold/hr**, **Gathered** (ore and herbs at AH price), **Scarce** rate, **Vendor** (grey and white mob drops at vendor price), **Coin** looted, and session **Time**.
- Hover any section for its statistics (per hour, share of earnings, top items, your average and best gold/hr). Click **EG** to open your session history.
- A new session starts each time you log in (`/reload` keeps the current one), and finished sessions where you gathered something are saved to your history.
- Gold/hr is recalculated once a minute, so the number stays steady.
- If you use **AHledger**, the bar attaches right below AHledger's bar and moves with it.

**EasyGather window**
- Left-click the minimap button or type `/eg window`. Five tabs:
- **Sessions:** your current session and every past one, with time, gold/hr, gathered, vendor and coin earnings and your top zone. Hover a session to see what you gathered; click it to see the route you rode on the world map.
- **Gathered items:** everything you've gathered, counted for this session, today and all time, with its value at current prices.
- **Nodes & scarce:** every node type with its skill, saved locations, gathers, scarce rate, top finds and best zone.
- **Routes:** every zone with saved nodes, your sessions and best gold/hr there. Click to plan a loop, shift-click for the optimized route, right-click for your best recorded route.
- **Settings:** turn minimap pins, world map pins, the gold bar and the minimap button on or off; reset the session, scan AH prices and clear saved nodes or history.

**Routes** (new in 1.3)
- **Session routes:** EasyGather records the path you ride while gathering. Click a session to see it on the world map, from your first gather (green) to your last (red).
- **Plan Route:** a loop through the node types you've ticked in the map filter, numbered from the node closest to you.
- **Optimized Route:** a general path through the best areas of the map. Nodes that aren't worth a stop at your average gold/hr are greyed out and listed, so you know what to ride past. It uses your measured mount speed and how much each node type gives you.
- The optimized loop learns your zones as you ride: it follows your usual paths and stays away from water and places you've fought. Choose a Short, Medium or Long loop, click a stop to avoid that area, and use **Mark blocked** to paint mountains or anything you can't cross.
- Node tooltips say whether a node is worth stopping for at your gold/hr.
- Both features can be turned off in Settings.

**AH prices**
- Uses **Auctionator** prices when Auctionator is installed.
- Otherwise click **Scan Ore/Herbs** at the top of the Auction House (or type `/eg scan`) to scan prices for every ore and herb. The button shows the scan's progress (click again to cancel), and a fresh scan is used over older Auctionator prices.

## Commands

| Command | What it does |
|---|---|
| `/eg` | List all commands |
| `/eg window` | Open the EasyGather window |
| `/eg scan` | Scan AH prices for ore and herbs (Auction House must be open) |
| `/eg list` | List the nodes saved in your current zone |
| `/eg minimap` | Show or hide minimap pins |
| `/eg map` | Show or hide world map pins |
| `/eg gph` | Show or hide the gold per hour bar |
| `/eg reset` | Start a new gold per hour session |
| `/eg button` | Show or hide the minimap button |
| `/eg news` | Show what's new in this version |
| `/eg status` | Details to include when reporting a problem |
| `/eg clear` / `/eg clear all` | Delete saved nodes for this zone / everywhere |

**Minimap button:** left-click opens the EasyGather window, right-click shows or hides the gold per hour bar, shift-right-click lists this zone's nodes. Drag it to move it.

## Good to know

- The game blocks addons from reading the names of its own minimap node icons. So EasyGather can't add skill or price to the game's minimap tooltip. It shows them on the world node tooltip and on its own pins instead.
- A node needs to be gathered (or attempted) once before it gets a pin.
- Optional: **Auctionator** (prices), **AHledger** (bar placement).

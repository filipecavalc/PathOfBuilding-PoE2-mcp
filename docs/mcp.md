# Local MCP server

This fork of Path of Building (PoE2) can run a small [Model Context Protocol](https://modelcontextprotocol.io) (MCP) server,
so MCP clients on the same computer can read and change the build open in the window: its stats, its notes, opening,
saving, sharing and managing builds, exporting them to the in-game build planner, the level, class and ascendancy,
loadouts, the Configuration, Skills (with the spectre and beast libraries), Items (with crafting) and Tree tabs, the Party
tab, comparing builds, importing your characters, what a change would do before making it, the Calcs tab, and the Items
tab's Trader (trade site searches and pricing). It also offers prompts for common jobs (pricing an item, analysing the
build, finding upgrades, setting up a party). Every number comes from Path of Building's own calculations, and every change shows in the
window as if it had been made by hand.

The server is **off by default**.

## Installing this version

1. Download `PathOfBuilding-PoE2-MCP-Setup.exe` from this fork's
   [latest release](https://github.com/filipecavalc/PathOfBuilding-PoE2-mcp/releases/latest) and run it. It installs
   for your Windows user only, with no administrator rights needed.
2. Start **Path of Building PoE2 (MCP)** from the Start menu or the desktop.
3. Turn the server on as described below.

It installs next to the official Path of Building (PoE2), if you have it, and does not change it: its own folder
(`%APPDATA%\Path of Building PoE2 (MCP)`), its own shortcuts and its own entry in *Installed apps*, where you can
uninstall it. Both show the same builds (`Documents\Path of Building (PoE2)\Builds`). This one keeps its settings,
the server's included, in `Settings-MCP.xml` beside the official `Settings.xml`, because the official app rewrites
`Settings.xml` without them. On its first start it copies the official settings, so it starts with your options and
Path of Exile login. Uninstalling it leaves your builds and settings.

**Without installing.** Download `PathOfBuilding-PoE2-MCP-Portable.zip` instead, extract it to a new, empty folder
(not over another Path of Building) and run `Path of Building-PoE2.exe`. That folder is self-contained: its builds
and settings stay in it. To use your usual builds folder, set it in **Options** → *Build save path*.

Both update themselves from this fork, the same way the official one does: Path of Building checks on start and shows *Update Ready* at the bottom left. New
official versions reach it once they are merged into this fork and released.

## Turning it on

1. Open **Options** (bottom left) and, under *Application options*, click **Configure...** next to *Local MCP server*.
2. Tick **Enable MCP server**, keep the port (49291) or choose another (1024 to 65535), and click **Save**. The status
   line shows `Listening on http://127.0.0.1:49291/mcp`.
3. Connect your MCP client: the Claude desktop app with the extension below, or another client with **Copy client
   configuration**.

### Claude desktop app

The Claude desktop app runs a local server through an extension, so there is nothing to copy or type:

1. Download `PathOfBuilding-PoE2-MCP.mcpb` from this fork's
   [latest release](https://github.com/filipecavalc/PathOfBuilding-PoE2-mcp/releases/latest).
2. In the Claude desktop app, open **Settings** → **Desktop app**, and click **Manage** next to **Extensions**.
3. Drag the file onto that page, then click **Install**. Leave its settings empty.

The extension finds the server's port and token in the installed version's settings file by itself, and reads them again
for every message: a new token, another port, or Path of Building started after Claude needs nothing more. For a portable
copy, choose its `Settings.xml` in the extension's settings (**Configure**). Path of Building must be open with the server
on when you use it; otherwise Claude is told how to turn it on. The web version (claude.ai) cannot reach a server on your
computer, so use the desktop app.

### Other clients

**Copy client configuration** gives the setup for clients that connect over HTTP. It looks like this:

```json
{
  "mcpServers": {
    "path-of-building-poe2": {
      "type": "http",
      "url": "http://127.0.0.1:49291/mcp",
      "headers": { "Authorization": "Bearer <token>" }
    }
  }
}
```

With Claude Code, the same can be added from a terminal:

```
claude mcp add --transport http path-of-building-poe2 http://127.0.0.1:49291/mcp --header "Authorization: Bearer <token>"
```

Any client that speaks the *Streamable HTTP* transport and sends custom headers can connect. Path of Building must be
running for the client to reach it; the server stops when Path of Building closes. The same dialog lists the most recent
requests, so you can see what a client did.

## Safety

- The server listens on `127.0.0.1` only, so other computers cannot reach it.
- Every request must carry the token shown in the dialog (stored in the settings file: `Settings-MCP.xml` in the installed
  version, `Settings.xml` otherwise). **New token** makes the old one stop
  working. Requests addressed to another host, or with a foreign `Origin` header, are refused, so web pages cannot use the
  server.
- Nothing replaces the open build while it has unsaved changes, unless the client explicitly asks to discard them; clients
  are told to do that only when you agree. A build that cannot be opened leaves the open one as it was.
- Tools that change the build are refused while you have a dialog open in Path of Building. Changes mark the build as
  unsaved, so Path of Building asks before closing it. The server never saves on its own: build files are written only by
  `build_save`, `build_export_planner` (the game's BuildPlanner folder) and `builds_manage`, and none of them replaces an
  existing file unless told to; deleting a build or folder needs your agreement.
- Build links are downloaded by Path of Building itself. A build is uploaded only by `build_upload`, which is refused
  unless you agreed.
- `trade_search` and `trade_price` search the Path of Exile 2 trade site with the Path of Exile login Path of Building
  keeps (*Authorize with Path of Exile*, Import/Export tab or the Trader); the login never leaves Path of Building, and no
  session cookie is used. Their requests go through Path of Building's own queue and the trade site's rate limits, shared
  with the Trader: a call waits up to 2 minutes when the site asks it to, then gives up saying when to try again. They
  only read listings: nothing is bought, posted or sent to sellers. `trade_query` sends nothing to the trade site (it may
  read the league list), and `trade_price` prices bulk items with no login: from the Currency Exchange data, or from the
  trade site's currency exchange, which refuses Path of Building's login (its scope covers trade searches) and is asked
  without it.

## Tools

| Tool | What it does |
|---|---|
| `app_status` | Version, what is open, unsaved changes, dialogs, whether Path of Building is logged in to Path of Exile (never the login itself) |
| `builds_list` | Saved builds and folders, with Path of Building's search and sort |
| `build_open` | Open a saved build, a build code, a build link (pobb.in, poe.ninja, Maxroll) or a new build |
| `build_save` | Save, or save under a new name |
| `build_export` | The build's share code, or its XML in pages |
| `build_export_planner` | Write the build as a `.build` file for the in-game build planner (one tree, skill set and item set, or one file per loadout), as Import/Export's export does |
| `build_import_planner` | List the `.build` files of the in-game build planner, and add one's passive tree or skills to the build as a new tree or skill set, as Import/Export's *Import Tree* and *Import Skills* do |
| `builds_manage` | The build list's New Folder, Copy, Rename, Move and Delete; delete only when you agreed |
| `build_upload` | Upload the build to pobb.in, Maxroll, poe.ninja or poe2db.tw as Import/Export's Share does, and return the link; only when you agreed |
| `build_notes` | A build's notes: the open build, a saved build, a code or a link, without opening it |
| `build_stats` | The side bar as shown (Spirit and Deflection included), Path of Building's warnings, raw output values |
| `build_edit` | Level and level mode, class and ascendancy, notes |
| `loadouts_get` | The loadouts the top bar's Loadouts dropdown lists, each with the tree, item set, skill set and configuration set it switches to; the active loadout and the active tree and sets; the trees and sets in no loadout |
| `loadouts_set` | Switch loadouts as the dropdown does (with the side bar stats that moved); create, copy, rename and delete loadouts and make one from four chosen sets, as the Manage dialog does; sync the list |
| `skills_get` | Skill groups and their gems in the active skill set, as the Skills tab shows them (weapon sets, groups Path of Building adds itself, why a gem does nothing), the skill sets, the main skill as the side bar shows it, and the limits Path of Building only warns about; one group's tooltip text on request |
| `skills_set` | Add, edit (label, enabled, Full DPS, weapon sets, position) and delete skill groups; add, edit and delete their gems; pick the main skill as the side bar does; switch, create, copy, rename and delete skill sets; set, group and gem changes are all checked before any is made |
| `skills_rank_supports` | The gems that would most improve a skill group, as the gem selector's Sort by DPS works them out, by any of its stats; spread over frames so the window keeps responding |
| `skills_minions` | The spectre and beast libraries (*Manage Spectres...* / *Manage Beasts...*): list the build's spectres and beasts; search the monsters a library offers with its filters (search text in names or skills, monster types, Show All, sort) and what it shows per monster (its tooltip and the stats panel at a gem level); add and remove monsters as the dialog's buttons and Save do |
| `config_get` | Configuration options that differ from their default, a search, or every option; whether the window shows each one for this build; configuration sets and custom modifier groups |
| `config_set` | Change Configuration options, by var or label, or put them back to their default; wrong values are rejected one by one, with the reason. Switch, create, copy, rename and delete configuration sets. Add, edit, enable or disable, rename and delete custom modifier groups, with the lines Path of Building does not recognise |
| `items_get` | The Items tab as it shows in the active item set: each slot's item (sockets, runes, mod lines as the tooltip shows them, flasks and charms on or off, the charms past the belt's limit), the empty slots, both weapon sets, the character's rune slots, the item sets, and the build's other items in pages; on request one item's text, its variant dropdowns, or its tooltip with what equipping it changes |
| `items_set` | Add, equip, unequip, edit (runes, sockets, quality, variants, catalyst, or a whole new text) and delete items, turn flasks and charms on or off, choose the character's runes; switch, create, copy, rename and delete item sets; show Weapon Set I or II; every change is checked before any is made |
| `items_db_search` | Path of Building's uniques or rare templates with the Items tab's list filters, sorted by name or by a stat as the list's Sort by works it out (spread over frames so the window keeps responding); one item's text or variant dropdowns |
| `items_craft` | The Items tab's crafting, returning the item's text with nothing in the build changed: *Craft item...*'s base types and bases, a new item of a base; a crafted item's prefix and suffix dropdowns by tier and roll; *Add modifier...* (Prefix, Suffix, Essence, Desecrated, Rune-Influenced, Emotion, a custom line); *Anoint...*; from item text or a slot's item, each option list in pages and sorted by a stat as the dialogs' Sort by does (spread over frames so the window keeps responding) |
| `tree_get` | The active passive tree as the Tree tab shows it: class, ascendancy and version, the top bar's point counter (passives, Weapon Set 1 and 2, and 3 when the build has it, ascendancy) with Path of Building's point warnings, keystones, notables, ascendancy passives, quest rewards, the passives in each weapon set, the attribute nodes by the attribute chosen, the choice made on passives with choices, the allocated jewel sockets with their jewel, the passives items grant (anoints and other "Allocates" lines, with the item and slot), and the tree list; every allocated passive in pages on request |
| `tree_search` | The Tree tab's search, without touching its search box: each passive's stats, whether it is allocated and in which weapon set, the points needed to reach it, the attributes an attribute node offers, the choices a passive with choices offers and the one made |
| `tree_set` | Allocate and remove passives as clicks do, in the main tree or a weapon set, with the attribute of attribute nodes and the choice of passives with choices; change an allocated attribute node's attribute or a passive's choice; switch, create, copy, rename, delete and convert trees; every change is checked before any is made |
| `tree_node_power` | The Tree tab's Power Report for a stat: what each passive would give, or what removing it would cost, per point and with the points needed (spread over frames so the window keeps responding) |
| `compare_get` | The Compare tab: the builds compared with the open one, their sets and main skill, and the Summary's stats; on request the tree, items (one slot's mod lines marked as the expanded view marks them), skills, calcs and configuration as the tab compares them |
| `compare_set` | Add a build to compare (a code, a link, a saved build or a copy of the open build), remove one, pick the one shown and its tree, item, skill and configuration sets and main skill |
| `compare_copy` | Copy a compared build's tree, one of its items (or equip it) or its configuration into the open build, as the tab's buttons do |
| `compare_power` | The Compare tab's Power Report: how much each passive, item, skill group, support and option the compared build has would change a metric of the open build (spread over frames) |
| `party_get` | The Party tab: for each destination (party member stats, auras, curses, warcries, links, enemy conditions and modifiers) the lines in its box and what is in effect, each aura, curse, warcry and link with its effect; whether anything is in effect; boxes with text that is not in effect, and effects still on with their box empty; whether the open build has Export Support on and what it then exports; box text on request |
| `party_set` | Import a party member's build (a code, a link or a saved build exported with Export Support) into a destination, replacing or appending; clear a destination; replace a box's text; Disable Party Effects and Rebuild All; turn the open build's Export Support on or off |
| `import_character` | List the characters of the Path of Exile account Path of Building is signed in to, and import one into the open build through the Import/Export tab |
| `simulate` | What a change would do, without making it: one item in a slot (or a slot emptied) or one character rune, flasks and charms turned on or off, passives removed and allocated, Configuration options; the side bar stats that change, as Path of Building's tooltips word them, the requirement warnings afterwards, and raw numbers before and after |
| `calcs_breakdown` | The Calcs tab's cells with the values it shows, for the skill, mode and actor it details or another chosen for the call; one cell's breakdown, as hovering it shows it (the formula's lines, the tables of modifiers with their source, items, damage types) |
| `trade_query` | The weighted trade search the Items tab's Trader ("Find best") builds for a slot, a jewel socket or one of its unique rows, with the Query Options dialog's choices and the stat weights: the query, the weighted stats in readable form and the trade site link (spread over frames so the window keeps responding) |
| `trade_search` | Runs that search, a trade search link or a ready query on the trade site and measures every listing on the build as the Trader does: prices as listed and in exalted and divine orbs, when listed, the score per weighted stat, the seller's whisper or a link, and the item text to equip |
| `trade_price` | Prices an item pasted from the game (Ctrl+Alt+C) for selling it, no build needed: comparable listings of the last 3 days, searched looser or tighter (at most 3 searches), summed up as quick sale, fair and ceiling prices with a confidence; bulk items (currency, runes, gems) from the Currency Exchange |

The build file tools work through Path of Building's own paths: `build_export_planner` and `build_import_planner` through
the Import/Export tab's *Export Selected Sets*, *Import Tree* and *Import Skills* (and the listing its *Refresh* uses) in its
*In-game build planner* section (`Modules/BuildExportPoE2`), `builds_manage` does what the build list's buttons do
(New Folder, Copy, Rename, Delete, and moving by drag or Ctrl+X / Ctrl+V: the same file operations; folders through
Path of Building's own CopyFolder and MoveFolder), and `build_upload` through the tab's *Share*.

- `build_export_planner` writes one passive tree, one skill set and one item set, or with `all_loadouts` one file per
  loadout of the Loadouts dropdown, to the folder of the tab's save location (by default the game's
  `Documents/My Games/Path of Exile 2/BuildPlanner`), named as the tab names them (the build name and the tree version,
  and the loadout). Without a tree, skill set or item set it exports the active ones (what the side bar calculates),
  not the tab's dropdowns, which go back to the first of each whenever the sets change. The name is the tab's Build
  name box, or the build's own name when the box is empty; author, description and *Generated text for empty item
  notes* are the tab's unless given. The tab itself is left as it is, and the build is not changed. Every file is
  checked before any is written: an existing file is not replaced unless `overwrite` (the tab asks first too), and two
  loadouts that would write the same file are refused. When only some loadouts' files can be written, the result lists
  the loadouts and files written and, in `failed`, each file not written with why. The format holds the passives (with weapon sets and passive
  notes), the ascendancy, each skill group's chosen active skill and supports, and a note per item slot; it leaves out
  the configuration, the level, the main skill, jewels, the choice made on passives with choices, the attribute chosen
  on attribute passives (but as the note `Allocate Strength` on one without a note of its own), and gem levels and
  quality (only as note text); the result says so. Path of Building's export stops with an error on a gem it does not
  know (old builds keep gems since renamed), so such a skill set is refused, naming the gems. Measured: about 600 bytes,
  6.4 KB for a build with 50 loadouts.
- `build_import_planner` lists the `.build` files the tab's list shows after *Refresh*: those in the folder of its save
  location; the tab's own list is left as it is, as its Import buttons leave it. From one of them, `tree` adds its passive tree as a new tree titled with the file's build name and makes it
  active, and `skills` adds its skills as a new skill set and makes it active, as the tab's buttons do; the file is read
  first, so one Path of Building cannot read changes nothing. As in the window, the class comes from the file's
  ascendancy, or is guessed from the passives (the active tree's class first); unknown passives and those that do not
  connect to the class start are skipped; only what is still planned at the plan's highest level is taken; attribute
  passives take the attribute their note recommends, or Strength; gems get the Skills tab's default level and quality,
  and unknown gems are skipped. The file has no items, configuration or choices on passives with choices: quest rewards
  with a choice come in without one (`tree_get` marks them `noChoice`; give it with `tree_set`). The result has Path of
  Building's warnings about what it skipped. As in the window, the new skill set adds a step to the Skills tab's undo
  (Ctrl+Z), and the new tree, as other tree list changes, has no undo. The files come 50 at a time (up to 100).
  Measured: with names as long as a file name can be, 12.7 KB for 50 files and 25.3 KB for 100; a real build's tree and
  skills, 1.1 KB.
- `builds_manage` takes paths as `builds_list` returns them and keeps them inside the builds folder (no `..`, `./`, drive or
  wildcards); names lose the characters a file name cannot have, as the list's name boxes do. Nothing replaces an
  existing build or folder (where the list's paste would add "[2]" to the name, the tool refuses instead), and a folder
  cannot be copied or moved into itself. A folder copy or move that fails partway says so: part of it may already be
  in the new place, to check with `builds_list`. Delete removes for good, as in Path of Building (no undo or recycle bin): it is
  refused unless `user_agreed: true`, which clients are told to pass only when you agreed; a folder that is not empty is
  listed in the refusal and deleted with all it holds. The open build's own file, or a folder holding it, is not renamed,
  moved or deleted (the build list only does that with no build open, and the build would go on saving to its old
  file); copying it copies its saved file, and the result says when its unsaved changes are not in the copy. When the
  build list is showing, it is refreshed. Measured: about 100 bytes; deleting a folder lists at most 50 of the entries
  it held.
- `build_upload` uploads the open build's share code (unsaved changes included) with Path of Building's own upload
  (`buildSites.UploadBuild`, in the background), to pobb.in unless another site is named. It publishes the build: anyone
  with the link can see it, and it cannot be taken down from Path of Building. It is refused unless `user_agreed: true`,
  which clients are told to pass only when you agreed. It answers when the site does (at most 60 seconds); a refusal
  says what the site answered. Measured: about 50 bytes.

The Loadouts tools work through the top bar's Loadouts dropdown and its Manage dialog (its list, its New, Rename, Copy,
Delete and New/Copy Custom buttons and their name boxes, the dropdown's Sync), so every change shows in the window and
marks the build unsaved. Path of Building does not store loadouts: the dropdown lists each tree whose title an item set,
a skill set and a configuration set share (a kind with only one set goes with every tree), and each `{tag}` that a tree's
and the sets' titles share ("tagged" loadouts, which the Manage dialog does not list). Loadout changes have no undo, as in
the window; a single tree or set is changed with the Tree, Items, Skills and Configuration tools.

- The active loadout is the one whose tree and sets are all active; when the active ones are not one loadout's, there is
  none, and `loadouts_get` still gives the active tree and sets. It also lists the trees and sets no loadout uses (at most
  30 of each kind, counting the others).
- `new` makes an empty tree, item set, skill set and configuration set with the name as title; `copy` copies a loadout's
  four; `custom` copies a chosen tree and sets (by index, id or title), with a new empty one for each kind not chosen. The
  new loadout becomes the active one. `rename` retitles the tree and sets, a kind's only set too; `delete` removes them
  except a kind's only set, answers the window's confirmation, and switches to the loadout before it.
- Names are checked as the dialog's name box checks them: not blank, at most 100 bytes, and not the title of a tree. A
  `{tag}` in the name makes a tagged loadout with `new` and `rename`; `copy` and `custom` refuse one, as Path of Building
  fails on it. Rename, copy and delete take only the loadouts the Manage dialog lists; delete needs another listed
  loadout, and is refused while the dropdown shows a tagged loadout (Path of Building fails there too). Everything is
  checked before anything changes.
- Deleting the first loadout while it is active leaves Path of Building on the deleted tree; the tool then makes the
  listed tree active, as the tree selector does.
- A copy can take other loadouts apart (copying a kind's only set means it no longer goes with every tree); the result
  names them.
- Measured: the Grim Pillars build, 0.5 KB; switching loadouts there, 1.9 KB in 0.13 s; 62 loadouts with titles of about
  45 characters, a 50-loadout page 22.8 KB.

The Skills tools work on the active skill set, through the Skills tab's own controls (the group list, the group's and
each gem slot's controls, the side bar's main skill lists, the set selector and the Manage dialog), so every change shows
in the window and marks the build unsaved. Group, gem and skill set changes can be undone with Ctrl+Z in the Skills tab, as
changes made by hand; the main skill, as in the side bar, has no undo.

- Gem names go through the gem selector's own search (exact names, and abbreviations), among the gems it offers; an
  ambiguous or unknown name is refused with close names.
- What the window does not allow is refused: deleting a group Path of Building adds itself (from an item, a passive or the
  default attack) or changing its first gem, the weapon sets of a group that follows its weapon. Where Path of Building puts
  a group in other weapon sets than asked (a skill that reserves Spirit goes in every set), the result says so. Weapon
  set 3 is there only when the build has "Gain an additional Weapon Set", as the window shows its checkbox.
- Limits Path of Building only warns about (more than 5 supports in a group, lineage supports, more skill groups than
  allowed) are allowed, as in the window, and listed in the result.
- The set action and every group and gem change are checked before any is made. The main skill choices follow each other
  (each list depends on the ones above it), so they are made one by one and put back if one is not offered. In a call that
  also changes skill sets or groups, only the main group can be chosen, by its position.
- `skills_rank_supports` calculates the build once per candidate (100 to 300 of them), a few per frame, so the window keeps
  responding; it takes a few seconds. If the build changes meanwhile, it stops and says to run it again. It leaves the
  build as it was.

`skills_minions` opens the spectre or beast library as the *Manage Spectres...* and *Manage Beasts...* buttons do, works its
controls (search box and mode, monster type check boxes, Show All, sort dropdown, Gem Level box, Add, Remove, Save) and
closes it again; the result is what the dialog shows. By default a search lists, as the dialog does, only the monsters Path
of Building recommends (35 spectres, 40 beasts); `showAll` lists every one it offers (617 spectres; the beast library
offers 191 beasts). Each monster comes with its row's tooltip (reservations, category, multipliers, resistances, base
damage, speeds, skills, spawn areas) and the stats panel's life, energy shield, armour, evasion and block at the Gem Level
box's level (default 20). `add` and `remove` act on the dialog's copy of the library and click Save only once every monster
is found, so an unknown monster, one already in the library or one not in it refuses the whole call before anything
changes. `add` finds every monster the library offers, recommended or not. Monsters are named by name or by id: 51 names
are shared by several monsters, and those are refused with their ids (and category and spawn area, to tell them apart).
The main skill's minion is left as Path of Building leaves it; pick one with `skills_set` `mainSkill.minion`. Measured: a
monster is 0.35 to 0.8 KB, a page of 20 at most 12.7 KB, of 50 at most 34 KB (40 KB limit).

The Configuration tools work on the active configuration set, through the tab's own controls, so every change shows in the
tab and marks the build unsaved. Option and custom modifier changes can be undone with Ctrl+Z in that tab, as changes made
by hand; as in the window, its undo does not bring back a deleted configuration set.

- `config_set` takes values as the window does: true or false for checkboxes, numbers as the box takes them (whole numbers
  except a few options; some cannot be negative; at most 7 characters) and list entries by the label shown. Each wrong
  value is refused with the reason (and the list's choices) while the others still apply. Setting an option to the value
  it already has, the one Path of Building fills in by itself included, leaves the build as it was. At most 100 options
  per call.
- An option the build does not use can still be set; the result says so, as the window shows it in red (or hides it).
- The set action and every custom modifier change are checked before anything changes: a set or group that does not
  exist, a blank or too long set title (100 bytes, as the Manage dialog's box) or a missing text refuses the whole
  call. The last configuration set cannot be deleted.
- A set's custom modifier groups may take at most 5000 bytes of a result (titles, text and the lines Path of Building
  does not recognise, which are listed); a change past that is refused unless it shrinks them. Real builds were
  measured at about 150 bytes.

The Items tools work on the active item set, through the Items tab's own paths (the slots' lists and check boxes, the
editor and its Save, the item list's Delete, the set selector and the Manage dialog, the Weapon Set buttons, the character
rune lists), so every change shows in the window and marks the build unsaved. Each change can be undone with Ctrl+Z in the
Items tab, one at a time, as changes made by hand.

- A new item's text, or a unique or rare template from the lists, goes through what pasting or a double click does: an
  unknown base is refused, quality is normalised, and the anoint and runes of the item in the slot are copied (the result
  says what; `copyAugments: false` keeps the item's own). Variants are chosen by the editor's dropdowns, which `items_get`
  and `items_db_search` list.
- Only slots the window shows and lets the item into are used: Ring 3 without the extra ring slot, a jewel socket whose
  passive or item is not there, another weapon set, or a slot that does not take the item is refused, naming the slots it
  goes in. Equipping without a slot takes the first empty one that fits, outside the passive tree. Requirements the build
  does not meet are allowed and listed, as in the window.
- Edits go through the editor's own controls, only where the editor shows them for that item (the runes its sockets offer,
  a catalyst only on amulets, rings and jewels with crafted or tagged mods); a whole new text replaces the item and keeps its id and slots. An edited
  item changes in every item set that uses it, as Save does, and the result names them. The item the user has open in the
  editor is put back afterwards, and editing that same item is refused.
- Deleting an item is the item list's Delete: it leaves every item set and passive tree; as the window does, the sockets a
  jewel was in are taken back in the other passive trees, not in the active one. The result says where it was used.
- The set action runs first, then the weapon set, then the item changes, in the set left active; all are checked before
  anything changes. Ring 3 and the character's rune slots show only as the calculation finds them, so a call that changes
  the active set, the weapon set or the items before them leaves them to a second call. Path of Building calculates with
  the main skill's weapon set: switching Weapon Set I, II or III moves the stats when the main skill is in that set too.
  Weapon Set III, its button and its slots are there only when the build has "Gain an additional Weapon Set".
- An item's tooltip (`items_get` `tooltip`) is Path of Building's own, with the stat differences on even when the window has
  them off, and each comparison it makes (one full calculation per slot, at most about 0.1 s on real builds); the build is
  left as it was. The skill an item grants has no tooltip of its own there, as without Shift.
- `items_db_search` uses a list of its own, so the Items tab's lists keep the user's filters. Sorting by a stat calculates
  the build with each item in every slot it fits, a few items per frame: about 2 seconds of calculation for all the
  uniques on real builds, under one for one slot's, longer in the window. One sort runs at a time; if the build changes
  meanwhile, it stops and says to run it again. The values it writes on the shared database items are put back.

`items_craft` runs the Items tab's own crafting (*Craft item...*, the crafted item's prefix and suffix dropdowns and roll
sliders, *Add modifier...*, *Anoint...*) on a stand-in for the tab, so the item open in the editor, its dropdowns and the
choices the dialogs remember are left as they are, and the dialogs it opens are closed again. It only returns item text:
nothing in the build or the Items tab changes. Try the item with `simulate` and equip it with `items_set` (`text`).

- An action starts from an item's text (as `create` or a previous call returns it, or copied from the game) or from the
  item in a slot of the open build; with a slot the item is compared in that slot, otherwise where Path of Building
  compares it (where an item from the build is equipped, else its first slot).
- `create` makes the item as *Craft item...* does: magic and rare items are crafted items, with prefix and suffix
  dropdowns; flasks and charms are magic at most; a unique or relic comes without modifiers (the window opens its text
  editor for them). `affix` chooses a prefix or suffix of a crafted item as its dropdown and roll slider do: the options
  are the dropdown's (a modifier group another prefix or suffix already has is not offered), by label or mod id, `tier` 1
  the best, `roll` 0 to 1. `modifier` offers the sources *Add modifier...* offers for the item (Prefix and Suffix only for
  items that are not crafted, Essence, Desecrated and Rune-Influenced where the base has them, Emotion for jewels, Custom).
  `anoint` takes a notable of the anoint list, in the anoint slots the editor shows (*Anoint 2...* to *4...* only where the
  item allows them and the one before is taken), or removes one; it says when the notable is already allocated or anointed.
- An unknown base, item, slot, source, modifier or notable is refused with close names; a slot that does not take the item
  is refused too.
- Left without a choice, an action lists its options, 25 at a time (up to 100), narrowed by `search`. `sort_by` orders them
  by a stat as the dialogs' Sort by does: each option is added to the item and the build calculated with it in the
  comparison slot (the anoint list in the item's type's slot, as the window's), a little every frame. Measured headless on
  a real build: every anointable notable (875) in 2.3 to 2.6 seconds, an item's 137 to 304 Desecrated modifiers in 0.5 to
  1.4 seconds, longer in the window. One sort runs at a time; if the build changes meanwhile, it stops and says to run it
  again. The anoint list's values are kept off the tree's notables, which the window's own anoint list shares. Values and
  changes are rounded as Path of Building's stat comparisons show the stat (whole numbers for Life, one decimal for Full
  DPS).
- Measured on a real build: a page of 25 options 2.3 to 4.9 KB, of 100 at most 14 KB (Desecrated modifiers sorted), the
  anoint list's 100 notables 17.6 KB, 19.5 KB sorted, an item 0.65 to 2 KB, the base types 2.7 KB, 100 bases 13 KB. The
  limit is about 43 KB: an item result holds the item's text and its mod lines, at most about twice the 20,000 characters the
  `item` argument takes.
- Corrupting is not offered: Path of Building's own *Corrupt...* is still PoE1's.

The Tree tools work on the active passive tree, through the Tree tab's own paths (a click on a passive, the weapon set
chosen with Alt+scroll, the attribute and choice dialogs and the attribute hotkeys, the tree selector and the Manage trees dialog, the convert
buttons), so every change shows in the window and marks the build unsaved. Passive changes can be undone with Ctrl+Z in the
Tree tab, one at a time, as clicks; as in the window, tree list changes have no undo.

- Passives are given by id (`tree_get` and `tree_search` list them) or exact name; a name several passives share (the
  attribute nodes, many small passives) is refused with the ids of the candidates and the notable near each. A passive
  with choices is also found by its own name, whatever was chosen.
- Allocating takes the shortest path, as a click; another route is taken by allocating its passives in order. A passive
  goes in the main tree unless `weaponSet` is 1 or 2, or 3 when the build has "Gain an additional Weapon Set". As in the window, keystones and jewel sockets go only in the main
  tree and not through weapon set passives, and ascendancy passives go in the main tree, but for the Master at Arms ones
  that go only in a weapon set, which need `weaponSet`; allocating a second of those linked to the same passive in the same
  weapon set takes the first off. Removing a passive removes
  the ones that depend on it, and the result lists them; to move a passive to the other weapon set, remove it and
  allocate it again in the same call.
- An attribute node allocated directly needs its attribute, as the window's dialog asks; the attribute nodes on a path
  get the last attribute chosen, Strength before any, and the result says which each got. The attributes offered are
  those the dialog lists: Strength, Dexterity and Intelligence, and others once a passive that unlocks them (such as
  Traveller's Wisdom) is allocated. Giving an attribute for an
  allocated attribute node changes it, as the hotkeys do.
- Quest rewards (Uhtred's Boon, the tattoos, Karui Lesson...) stand on their own in the tree: they are allocated without
  a path. The top bar's counter leaves them out of the passives, but one allocated in a weapon set counts in that set's
  points, as Path of Building counts it. `tree_search` finds them with `quest` in `types`; each keeps its own `type`.
- A passive with choices (the quest rewards that offer two or three, and ascendancy passives such as Lessons in War)
  allocated directly needs its choice, as the window's dialog asks, one of the choices `tree_search` lists as the
  dialog does; those on a path get their first choice, as a click gives them. Giving a choice for an allocated one
  changes it, whatever weapon set it is in, as the dialog a right click opens. Passives a choice hides (each Warband's passives behind Lessons in War)
  are left out of `tree_search`, as the window hides them. `tree_get` gives the choice made; `noChoice` marks one
  allocated without a choice, as a build without it saved or a build planner file leaves it. Saved builds keep the
  choices, and `import_character` brings the character's in, as the Import tab reads them.
- A passive of another ascendancy of the class switches to that ascendancy, as a click does; another class's ascendancy
  is refused (change the class with `build_edit`).
- The tree list action runs first, then the removals, then the allocations, on the tree it leaves active; all are checked
  on a copy of that tree before anything changes, so one that cannot be made leaves the build as it was. At most 100
  passives per call. New and copied trees do not become active, as in the window. Converting an older tree keeps the old
  one, as the button above it does, unless `replaceOld`; the result lists the passives the conversion did not keep.
- `tree_node_power` runs Path of Building's own node power calculation and Power Report on stand-ins for the tree's
  passives, so the Tree tab's own node power and heat map are left as they are. It calculates the build once per passive,
  a little every frame: 7 to 18 seconds of calculation for the whole tree on real builds, longer in the window, less with
  `maxDepth`. One runs at a time; if the build changes meanwhile, it stops and says to run it again.
- `tree_get` lists the passives items grant (an amulet's anoint, other "Allocates" lines) as the calculation adds them to
  the tree, with the item and slot granting each, and whether the passive is also allocated; an item in the weapon set
  Path of Building does not calculate with grants nothing.
- There is no tree link: Path of Building has no official PoE2 tree link, and its own export leaves out weapon sets and
  attribute choices. Comparing trees, per-passive notes, importing tree links and the timeless jewel finder are not
  offered.

The Compare tools work through the Compare tab's own paths (its import, the build list and Remove, the set and skill lists
above its views, the Copy tree, Copy, Equip and Copy Config buttons, its Power Report), and read what its views show.
Comparisons are kept only while the build is open, as in the window: they are not saved with it and adding or changing
them does not mark the build unsaved, so `compare_set` works with a dialog open.

- A comparison is added from a build code, a build link (the same sites as `build_open`), a saved build in the builds
  folder, or a copy of the open build as it is now; it becomes the one shown. Comparisons are named by number or label.
- `compare_get` gives the Summary's stats as the tab writes them, and on request the other views: passives only one side
  has (small passives counted, all of them in pages), passives in another weapon set or with another attribute, each
  slot's items with the tab's (match) / (different) / (missing) / (extra) mark (as the tab, two items with the same name
  match), skill groups paired as the tab pairs them, the Calcs rows and the Configuration options that differ. Only
  differences unless `onlyDifferences` is false. Measured on real builds: about 22 KB with every view, 9 to 21 KB per view
  with everything listed, up to 42 KB for every option with `configShowAll`; asking for all of it at once is refused as
  over the 48 KB limit.
- `compare_copy` copies as the buttons: a tree copy leaves its jewels out and becomes active only with `use`; as in the
  window, a second copy titled as an earlier one leaves that one active (the result says which tree is active). An item
  is equipped only in a slot the open build shows and that takes it (not Ring 3 without the extra ring slot, nor a jewel
  socket its tree does not allocate); copying it to the item list is always allowed. The configuration copy keeps the
  options only the open build has, and the result lists those that still differ. Item copies can be undone with Ctrl+Z;
  tree and configuration copies add no undo step, as in the window.
- `compare_power` runs the tab's own calculation on its own, so the tab's report, metric and check boxes stay as they
  are; it took under a second on real builds. One runs at a time; it stops if either build changes meanwhile.

`import_character` works through the Import/Export tab's character import: the character is picked in its League and
character lists, the tab's check boxes apply, and the tree, items and skills are imported as its buttons do (both from
one download). Only the user can sign in, with **Authorize with Path of Exile** on that tab; the tool never shows the
login and refuses when Path of Building is not signed in. As in the window, importing the tree also sets the level, the
resistance penalty and the broken boss faces in the Configuration (quest rewards are passives on the tree); the result lists them, with the items Path of Building
could not import and the mod lines it does not understand. Characters of other accounts are imported as build links.

The Party tools work through the Party tab's own controls (the Import button with the destination list and Append box,
Clear, Disable Party Effects, Rebuild All, the text boxes) and the Import/Export tab's *Export Support* check box, so
every change shows in the window and marks the build unsaved; the result lists the side bar stats that moved.

- A party member is imported from a build code (or build XML), a build link (the same sites as `build_open`) or a saved
  build in the builds folder. It must have been saved with *Export Support* on: a build without it, or without anything
  for the destination chosen, is refused before anything changes (the window would empty the destination and import
  nothing). Without `append` the destination's boxes are replaced; with it, they are added to, except curses and link
  skills, which still replace, as in the window.
- The tab's own destination list, Append box and code box are left as the user had them; only the boxes change.
- As in the window, Clear empties the boxes of the destination chosen and stops the auras, curses, warcries and links in
  them, and it stops every enemy condition and modifier whatever the destination (until Rebuild All, which reads the
  boxes again), but it keeps the party member stats in effect with their box empty until Rebuild All (`effects: true`)
  or Disable Party Effects (`effects: false`). A replaced box takes effect only with Rebuild All, and Disable Party
  Effects keeps the boxes' text. `party_get` names the boxes with text that is not in effect (`inactiveNote`) and those
  still in effect with their box empty (`emptyBoxNote`), and `effectsOn` says whether anything from the tab is in
  effect (false after Disable Party Effects until Rebuild All). A replaced box's text goes in as a paste does (characters outside ASCII become '?'), so
  Ctrl+Z in the tab undoes it; text with other control characters than line breaks and tabs is refused.
- `party_set` changes, in order: clear, import, text, effects, Export Support; everything is checked first, and clear and
  import go in separate calls. A call that changes nothing leaves the build saved and says `unchanged`. It refuses while
  the tab is downloading a build for its own Import button.
- *Export Support* is the open build's own setting: with it on, its code, link or file carries its auras, curses, enemy
  conditions and modifiers and party member stats for other builds' Party tabs, and `party_get` lists those sections.
- Measured with a real build's export (a level 93 Blood Mage: party member stats, 20 enemy conditions, 7 enemy modifiers)
  imported into a new build: `party_get` 1.3 KB, 2.3 KB with every box's text (limit 64 KB); `party_set` 1.5 KB (limit
  32 KB). The lists are not paged: a destination holds one support's few effects.

`simulate` works a change out with the calculator Path of Building's tooltips use, so its numbers are the ones the window's
tooltips show, and nothing in the build or the window changes.

- An item, a rune, flasks and charms are taken and checked as `items_set` takes them (`equip`, `unequip`, `characterRune`,
  `toggle`), passives as `tree_set` takes them (`allocate`, `remove`), options as `config_set` takes them (`config`); one
  that cannot be made refuses the call. The calculator compares one slot at a time, so one item or one rune per call; the
  rest combine with it.
- Flasks and charms are switched as their check boxes are, for the calculation only. Passives are made on a copy of the tree,
  worked out as the tree selector's tooltip works out another tree; an item's jewel socket is checked against the tree they
  leave. Options are set as the Configuration tab's tooltips set them, then put back.
- As the tooltips do, it keeps the character level as it is, even when the level is automatic (the result says so), and an
  item in the weapon set Path of Building does not calculate with changes nothing (the result says so too).
- Measured on real builds: at most 0.09 s and about 1 KB, so it answers at once. Gems are not simulated:
  `skills_rank_supports` ranks them.

`calcs_breakdown` reads the Calcs tab as it draws it: the cells' values, and a cell's breakdown through the tab's own
breakdown pane, run on a stand-in so the user's pinned breakdown stays as it is.

- It details the skill, stat set, part, mode and actor the tab has chosen, or another given for the call (`group`,
  `activeSkill`, `statSet`, `skillPart`, `mode`, `minion`), chosen as the tab's dropdowns choose them. The tab's selection
  and the choices a calculation fills in on the skill groups (which the build saves) are put back afterwards. The minion's
  own choices (which minion, its skill) stay the tab's.
- A cell is named by its id (as listed), the output it shows, its breakdown or its labels; several cells the tab shows for
  one name are refused with their ids. A breakdown's tables show at most 100 rows each (real builds measured at most 35).

The Trade tools work like the Items tab's Trader (*Trade for these items*), without opening it: its rows, its Query Options
dialog, its stat weights, its Sort By and its Fetch Pages. What is not given is what the Trader last had, and the Trader's
own choices, results and the build's saved trade weights are left as they are.

- `trade_query` runs Path of Building's own weight generator, which calculates the build once per modifier that can appear
  on the item, a little every frame (a few seconds; 2 to 3 seconds for Megalomaniac on real builds). If the build changes
  meanwhile, it stops and says to run it again. A slot the Trader cannot weight (flasks, charms) is refused with its reason.
- `trade_search` measures each listing on the build with the Trader's own code, on a stand-in for it, a few per frame. Its
  listings come 20 at a time (`offset` pages through the same search for 15 minutes without asking the site again); one
  call fetches at most 5 pages of 10. Prices are converted with the Currency Exchange rates the Trader uses, which have
  none for Orbs of Transmutation and Augmentation: those listings show no converted price, and a price sort falls back to
  stat value, as in the Trader. A link is read only when it carries its search, as the Trader's *Price Item* needs.
- `trade_price` picks what drives the price: maximum life, resistances, skill levels and movement speed, weapon damage
  (physical and elemental DPS), defences (armour, evasion, energy shield totals), spirit, rune sockets, then the rest, at
  most 6, each at 80% of the item's value; a unique by name and its rolls (90%); a white base or a magic item without such
  stats by its base and item level. It searches Instant Buyout listings of the last 3 days, cheapest first, loosens the
  search when it finds fewer than 5 (leaving out the least important filter; a unique by name alone) and tightens it when
  more than 300 items match (95%), at most 3 searches. Quick sale is the 2nd cheapest, fair the median of the cheapest 10
  and ceiling the 75th percentile of up to 20, converted with the Currency Exchange rates of every currency. `dryRun` shows
  the filters and the search without the site; `drop` leaves filters out. Bulk items are priced per item and for the
  stack: those Path of Building names from the Currency Exchange's last hour, the others (runes, soul cores, gems,
  wombgifts) from the offers on the trade site's currency exchange, counted by the items in stock rather than by the offers
  (a few offers at absurd prices are common there): quick sale is the cheapest offer, fair the price below which half the
  stock is offered, ceiling three quarters. Map items (tablets, waystones) are not priced.
- The trade site allows few searches (measured: 5 in 10 seconds, 30 in 5 minutes, then a 30 minute lockout for the whole
  connection, the user's browser included), so the tools run one search at a time and a `trade_price` call at most 3.

Links from the other sites Path of Building knows (poe2db, Pastebin, Rentry) are refused for now: no real PoE2 link from
them could be checked yet.

Large results come in pages (`offset`, `next_offset`): a build's XML is often 40 to 150 KB, so it is returned 20000
characters at a time, `config_get` lists every option 50 at a time (up to 200), `skills_rank_supports` its candidates 25 at a time,
`loadouts_get` its loadouts 25 at a time (up to 50), `skills_minions` its monsters 20 at a time (up to 50),
`items_get` the build's items not equipped 10 at a time (up to 25), `items_db_search` its results 25 at a time (up to 100), `items_craft` its options and bases 25 at a time (up to 100; 875 anointable notables),
`tree_get` the allocated passives 100 at a time (up to 200), `tree_search` and `tree_node_power` their passives 25 at a
time (up to 100), `compare_get` the Calcs rows 50 at a time (up to 200) and the differing passives 100 at a time (up to
200), `compare_power` its rows 25 at a time (up to 100), `import_character` the characters 50 at a time (up to 200), `build_import_planner` the .build files 50 at a time (up to 100), and
`calcs_breakdown` the Calcs tab's cells 50 at a time (up to 200; real builds have 240 to 330), and `trade_search` its
listings 20 at a time (up to 50).

## Prompts

The server also offers MCP prompts: ready requests a client shows its user, often as slash commands, that walk the
client through the tools for one job. Their text is in English; each tells the client to answer in the user's language
and to keep game terms (item, base, mod, gem, skill, passive and stat names) exactly as Path of Building shows them,
untranslated.

| Prompt | Arguments | What it does |
|---|---|---|
| `price_check` | `item` (required): the item text as the game copies it | Prices an item to sell with `trade_price`: what each verdict means (bulk items are priced by the tool itself), a retry without the least important filter when nothing comparable is found, and the answer as a range (quick sale, fair, ceiling in exalted and divine orbs), its basis (listings, the search's filters, confidence, link), why, and how to list it. Read only: nothing is bought, listed or sent |
| `analyze_build` | `focus` (optional), for example `bossing` | Reads the open build (stats and warnings, Configuration, tree, items, skills, notes), reports strengths and weaknesses, and recommends only changes measured with `simulate` |
| `best_upgrade` | `slot`, `budget` (both optional) | Finds item upgrades (uniques and rare templates, crafted items, and the trade site only with a budget or when the user agrees), measures each with `simulate` and ranks them; equips only when asked |
| `party_setup` | `support` (required): a build code or link exported with Export Support | Imports the support player's build into the Party tab with `party_set` and shows what it changes |

Prompts change nothing by themselves: each is one user message; the client then calls the tools, under the same rules as
any other call.

## Running from the repository

Path of Building runs in Dev Mode when started from a copy of this repository (`runtime/Path{space}of{space}Building-PoE2.exe`).
Dev Mode **saves the open build to its file when the build is closed or replaced**. When trying the server this way, use
copies of your builds in the repository's own builds folder (`src/Builds`), never your real builds folder.

## Troubleshooting

- **The status shows an error about the port:** another program uses it. Choose another port and update the client.
- **The client gets 401:** the token in the client does not match; copy the configuration again.
- **The client cannot connect:** Path of Building is not running, or the server is off. Start it, then reconnect the client.
- **Requests are slow while the window is idle:** nothing to do. While nobody uses the window the server waits up to 90 ms
  for a request between frames, so Path of Building uses little CPU in the background (measured: about 0.8% of one core
  minimised, about 3% visible on another screen); a request is still answered at once.
- **Responses arrive broken:** security software that inspects local web traffic can rewrite responses. The server answers
  HTTP/1.1 requests in the framing such software was seen to pass through intact; HTTP/1.0 replies were seen being
  corrupted by it, so use a client that speaks HTTP/1.1, or allow local connections to Path of Building in that software.

## For developers

| File | Purpose |
|---|---|
| `src/Modules/McpHttp.lua` | Parses HTTP/1.1 requests and composes responses. No sockets. |
| `src/Modules/McpProtocol.lua` | MCP over Streamable HTTP: protocol versions, Host/Origin/token checks, argument validation, prompts. No sockets. |
| `src/Modules/McpServer.lua` | The LuaSocket listener polled from `main:OnFrame`, its settings, the idle wait. |
| `src/Modules/McpSettingsDialog.lua` | The *Local MCP server* dialog. |
| `src/Modules/McpTools.lua` | The tool framework: registration, calls, dialogs, deferred results, size limits, paging; the prompts. |
| `src/Modules/McpTools/*.lua` | The tools, one file per area of the window. |
| `mcpb/` | The Claude desktop app extension: `manifest.json` and `server/index.js`, a stdio-to-HTTP bridge without dependencies that reads the port and token from the settings file. Tests: `node --test mcpb/test/*.test.js`. |
| `src/Modules/McpPricing.lua` | `trade_price`'s pricing: reads the item, picks what drives its price, builds the searches, reads the Currency Exchange rates and sums up the listings. No requests. |

**Protocol.** One endpoint, `POST /mcp`, answered with `application/json` (no event stream; `GET` and `DELETE` get 405). It
serves protocol version 2026-07-28 (no `initialize`; version and client capabilities in every request's `_meta`, mirrored
in the `MCP-Protocol-Version`, `Mcp-Method` and `Mcp-Name` headers; `server/discover`) and, for clients that start with
`initialize`, version 2025-11-25. No session ids are issued. Prompts: `prompts/list` and `prompts/get`, with the `prompts`
capability (in `initialize` and `server/discover`), in both versions; 2026-07-28 caches the list as it does the tool list
and mirrors the prompt's name in `Mcp-Name`. Prompt arguments are checked before the prompt is made: strings only, only
the prompt's own, required ones present and not blank (-32602 otherwise, as for an unknown prompt, whose message lists the
prompts).

**Frames.** Everything runs on the main thread between frames, on the objects the UI uses. SimpleGraphic skips `OnFrame`
for an unfocused window unless a coroutine is yielded, so while the server runs it keeps one yielded and `McpServer:Poll`
waits in `socket.select` (at most 90 ms) while nobody uses the window. A deferred tool call (a download, a support ranking) can do some work every frame until it answers; the
window does not wait idle while one is pending. Changes to Path of Building's own files are
kept to hooks: `main:ProcessModeChange`, `main:SettingsPath` (an installed copy's `Settings-MCP.xml`) and the server calls in `Main.lua`, `buildMode:ProcessBuildFlag` and
`buildMode:HasUnsavedChanges` in `Build.lua`, and each Configuration option control's `eligible` in `ConfigTab.lua`
(whether the build shows the option, whatever the search box and *Show All* say).

**Adding a tool.** Register it in the matching `McpTools/*.lua` with `T.Tool { name, title, description, input, required,
readOnly/destructive/idempotent/openWorld, modifies/usesDialog/replacesBuild, needsBuild, maxBytes, run }`. Call the same
functions the window's controls call, so behaviour stays identical. Fail with `T.Fail(message)` and say what to do instead.
Call `ctx:Changed()` after changing the build: the framework marks it unsaved, recalculates it and reports the side bar
stats that changed. Measure the tool's results on real builds before setting `maxBytes`, and page long lists with `T.Page`.
A tool that needs another tab's checks gets them through `T` from that tab's file (`simulate` uses `T.SimulateItems`,
`T.SimulatePassives` and `T.SimulateConfig`), and its file loads after those files.

**Tests.** `spec/System/TestMcp*_spec.lua` drive the protocol, the server (with a stand-in socket library) and the tools
headless: `docker-compose up`, or `busted --lua=luajit -p TestMcp`. Headless, `Deflate`/`Inflate` and file searches are
stubs and nothing downloads, so the specs stand in for them (on `_G`: busted gives each spec file its own environment); the
Trade specs stand in for the trade site with its real answers, recorded in `spec/System/fixtures`.

**Releasing.** Run the *MCP release* workflow in the fork's Actions tab from `feature/mcp-server`, with the version of the
official release it contains followed by `-mcp.N` (`0.23.1-mcp.1`, `0.23.1-mcp.2`, then `0.24.0-mcp.1` once 0.24.0 is
merged in). It runs the specs (`.github/mcp_specs.sh`: a spec file that also fails in the official release it is based on,
with no more failures there, only warns, since official releases sometimes ship with failing specs), and with
`.github/mcp_release.py` adds the release to `changelog.txt` (the pull requests
merged since the last release, so the update popup shows them), rewrites `manifest.xml` (new hashes, the version, download
URLs pointing at this fork), builds and checks the portable zip, builds the installer from it (`mcp_release.py installer`,
with NSIS and `.github/mcp_installer.nsi`), packs the Claude desktop extension from `mcpb/` (`mcp_release.py extension`,
after its bridge's tests pass), tags `v<version>`, publishes the release, and moves the
fork's `master` and `beta` branches (and `mcp-release`, for installs of 0.23.1-mcp.1 and -mcp.2) to that commit. Installs
read `manifest.xml` and download changed files from `master`: every Save in **Options** sets the install's branch to
`master`, or `beta` with *Opt-in to weekly beta test builds* ticked, so both must hold our release. Only the workflow
moves them: never use *Sync fork* on them, or installs update to the official version and lose the server.
`manifest.xml` on `feature/mcp-server` stays as upstream has it. To bring in a new official version, merge its tag
(`upstream/master`) into `feature/mcp-server` through a pull request, then release.
Lua changes need Path of Building restarted, and the client reconnected, to take effect.

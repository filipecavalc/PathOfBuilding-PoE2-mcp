# Path of Building PoE2 (MCP)

Path of Building for Path of Exile 2, plus a local MCP server that lets MCP clients on the same computer read and change the build open in the window. Everything except the MCP server belongs to upstream; the game itself is the authority on how mechanics work.

## Builds

**Build**:
One saved plan for a character: passive trees, items, skills, configuration, notes and party. Saved as one file in the builds folder.
_Avoid_: profile, save

**Character**:
The player's character in the game, on their Path of Exile account. A build can be imported from one; the two are not the same thing.

**Open build**:
The one build loaded in the window. The MCP server only ever reads and changes this build.
_Avoid_: current build, active build

**Unsaved changes**:
Changes to the open build not yet written to its file. Never thrown away without the user's agreement.

**Build code**:
A whole build packed into one text string for sharing.
_Avoid_: share code, export string

**Item set**, **Skill set**, **Config set**:
Named alternative versions, inside one build, of the equipped items, of the skill groups, and of the configuration.

**Loadout**:
A passive tree, an item set, a skill set and a config set that go together, matched by their titles.

**Build planner file**:
A file for the in-game build planner, written from a build. It is the game's format, not a Path of Building build.
_Avoid_: .build file, export

## Passive tree

**Passive tree**:
One allocation of passives in a build. A build can hold several, listed in its tree list; one is active.
_Avoid_: spec (a code name that clashes with test specs and exporter specs)

**Weapon set passives**:
Passive points that count only while a given weapon set is in use.

**Attribute node**:
A passive whose bonus the player switches between Strength, Dexterity and Intelligence.

**Node power**:
How much an unallocated passive would add to a chosen stat if it were taken.
_Avoid_: heat map (that is only how it is drawn)

## Skills

**Skill group**:
One active skill gem with its support gems, as a row of the Skills tab.
_Avoid_: socket group (the code name), gem group, link

**Main skill**:
The skill group whose numbers the sidebar shows.

**Stat set**:
One of several sets of stats inside a single skill. One is selected at a time.

**Full DPS**:
The combined damage of every skill group marked to be included in it.

**Weapon set**:
One of the character's weapon swap configurations.

**Spectre library**, **Beast library**:
The per-build lists of monsters that Spectre and Companion skills can choose from.

## Items and modifiers

**Modifier**:
One stat change from any source: an item line, a passive, a skill, a configuration option.
_Avoid_: stat line, affix (for modifiers that are not prefixes or suffixes)

**Affix**:
An explicit modifier on an item, either a prefix or a suffix.

**Unsupported line**:
Item or modifier text that Path of Building does not understand, so it has no effect on the numbers.

**Custom modifier**:
A modifier the user types in the Configuration tab, without an item or passive behind it.

## Calculations

**Sidebar stats**:
The headline numbers shown beside the open build; the first thing to read after any change.

**Stat changes**:
How the sidebar stats moved after a change, in Path of Building's own comparison wording.

**Configuration**:
The assumptions a calculation is made under: the enemy, buffs, conditions and custom modifiers.
_Avoid_: settings (those belong to the app, not to the build)

**Breakdown**:
How one number in the Calcs tab is made, step by step.

**Simulation**:
Calculating what a change would do without making it in the open build.
_Avoid_: preview, dry run

## Party and compare

**Party member**:
Another build whose auras, curses and other support effects are applied to the open build through the Party tab.

**Export Support**:
A build's switch that makes its own support effects available to other builds as a party member.

**Compare build**:
A second build loaded only to compare against the open build.
_Avoid_: comparison, compare entry (the code name)

## Trade

**Trade site**:
The official Path of Exile trade website. It allows only a few searches in a short time.

**Listing**:
One item offered for sale on the trade site.

**Trader**:
The Items tab feature that builds a weighted search for one item slot from the open build's calculations.

**Weighted search**:
A trade search that ranks listings by the sum of their stats times weights.
_Avoid_: stat search

**Bulk item**:
A currency-like item priced from the Currency Exchange, not from its stats.

**Price driver**:
A stat on an item that decides most of its price.

## MCP server

**MCP server**:
The part of this fork that serves Path of Building's features to MCP clients on the same computer. Off until the user turns it on.

**MCP client**:
A program that connects to the MCP server and calls its tools, such as the Claude desktop app.

**Tool**:
One action the MCP server offers to clients, named by area (build, tree, items, skills, config, trade, party, compare and others).

**Prompt**:
A ready-made request the MCP server offers to clients for a common job, such as pricing an item or finding the best upgrade.

**Token**:
The secret every request to the MCP server must carry. Making a new one stops the old one from working.

**Extension**:
The Claude desktop app add-on that connects that app to the MCP server.

**Settings file**:
Where the app keeps its options, the MCP server's included. An installed copy uses its own file beside the official one, so the official app cannot drop the server's settings.

**Installed copy**, **Portable copy**, **Dev Mode**:
The three ways to run Path of Building: installed by the installer, unpacked from the portable zip, or run from the repository.

## Fork and releases

**Upstream**:
The official Path of Building PoE2 repository, maintained by the Path of Building Community.
_Avoid_: origin (in this repository that name points at the fork)

**Fork**:
This repository: upstream plus the MCP server.

**Official release**:
A version of Path of Building published by upstream.

**MCP release**:
A version of this fork, named after the official release it contains plus a counter.

**Official release baseline**:
The rule that a test may fail in this fork only if it fails at least as badly in the official release.

**PoE1 fork**:
The separate MCP fork of Path of Building for Path of Exile 1. A reference for this fork, not shared code.

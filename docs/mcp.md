# Local MCP server

This fork of Path of Building (PoE2) can run a small [Model Context Protocol](https://modelcontextprotocol.io) (MCP) server,
so MCP clients on the same computer can read and change the build open in the window: its stats, its notes, opening and
saving builds, the level, class and ascendancy, and the Configuration tab. Every number comes from Path of Building's own calculations, and every
change shows in the window as if it had been made by hand.

The server is **off by default**.

## Turning it on

1. Open **Options** (bottom left) and, under *Application options*, click **Configure...** next to *Local MCP server*.
2. Tick **Enable MCP server**, keep the port (49291) or choose another (1024 to 65535), and click **Save**. The status
   line shows `Listening on http://127.0.0.1:49291/mcp`.
3. Click **Copy client configuration** and add it to your MCP client. It looks like this:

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
- Every request must carry the token shown in the dialog (stored in `Settings.xml`). **New token** makes the old one stop
  working. Requests addressed to another host, or with a foreign `Origin` header, are refused, so web pages cannot use the
  server.
- Nothing replaces the open build while it has unsaved changes, unless the client explicitly asks to discard them; clients
  are told to do that only when you agree. A build that cannot be opened leaves the open one as it was.
- Tools that change the build are refused while you have a dialog open in Path of Building. Changes mark the build as
  unsaved, so Path of Building asks before closing it. The server never saves on its own: only `build_save` writes build
  files, and it never replaces another existing file unless told to.
- Build links are downloaded by Path of Building itself. Nothing is uploaded.

## Tools

| Tool | What it does |
|---|---|
| `app_status` | Version, what is open, unsaved changes, dialogs, whether Path of Building is logged in to Path of Exile (never the login itself) |
| `builds_list` | Saved builds and folders, with Path of Building's search and sort |
| `build_open` | Open a saved build, a build code, a build link (pobb.in, poe.ninja, Maxroll) or a new build |
| `build_save` | Save, or save under a new name |
| `build_export` | The build's share code, or its XML in pages |
| `build_notes` | A build's notes: the open build, a saved build, a code or a link, without opening it |
| `build_stats` | The side bar as shown (Spirit and Deflection included), Path of Building's warnings, raw output values |
| `build_edit` | Level and level mode, class and ascendancy, notes |
| `skills_get` | Skill groups and their gems in the active skill set, as the Skills tab shows them (weapon sets, groups Path of Building adds itself, why a gem does nothing), the skill sets, the main skill as the side bar shows it, and the limits Path of Building only warns about; one group's tooltip text on request |
| `skills_set` | Add, edit (label, enabled, Full DPS, weapon sets, position) and delete skill groups; add, edit and delete their gems; pick the main skill as the side bar does; switch, create, copy, rename and delete skill sets; set, group and gem changes are all checked before any is made |
| `skills_rank_supports` | The gems that would most improve a skill group, as the gem selector's Sort by DPS works them out, by any of its stats; spread over frames so the window keeps responding |
| `config_get` | Configuration options that differ from their default, a search, or every option; whether the window shows each one for this build; configuration sets and custom modifier groups |
| `config_set` | Change Configuration options, by var or label, or put them back to their default; wrong values are rejected one by one, with the reason. Switch, create, copy, rename and delete configuration sets. Add, edit, enable or disable, rename and delete custom modifier groups, with the lines Path of Building does not recognise |

The Skills tools work on the active skill set, through the Skills tab's own controls (the group list, the group's and
each gem slot's controls, the side bar's main skill lists, the set selector and the Manage dialog), so every change shows
in the window and marks the build unsaved. Group, gem and skill set changes can be undone with Ctrl+Z in the Skills tab, as
changes made by hand; the main skill, as in the side bar, has no undo.

- Gem names go through the gem selector's own search (exact names, and abbreviations), among the gems it offers; an
  ambiguous or unknown name is refused with close names.
- What the window does not allow is refused: deleting a group Path of Building adds itself (from an item, a passive or the
  default attack) or changing its first gem, the weapon sets of a group that follows its weapon. Where Path of Building puts
  a group in other weapon sets than asked (a skill that reserves Spirit goes in both), the result says so.
- Limits Path of Building only warns about (more than 5 supports in a group, lineage supports, more skill groups than
  allowed) are allowed, as in the window, and listed in the result.
- The set action and every group and gem change are checked before any is made. The main skill choices follow each other
  (each list depends on the ones above it), so they are made one by one and put back if one is not offered. In a call that
  also changes skill sets or groups, only the main group can be chosen, by its position.
- `skills_rank_supports` calculates the build once per candidate (100 to 300 of them), a few per frame, so the window keeps
  responding; it takes a few seconds. If the build changes meanwhile, it stops and says to run it again. It leaves the
  build as it was.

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

Links from the other sites Path of Building knows (poe2db, Pastebin, Rentry) are refused for now: no real PoE2 link from
them could be checked yet.

Large results come in pages (`offset`, `next_offset`): a build's XML is often 40 to 150 KB, so it is returned 20000
characters at a time, `config_get` lists every option 50 at a time (up to 200), and `skills_rank_supports` its candidates 25 at a time.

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
| `src/Modules/McpProtocol.lua` | MCP over Streamable HTTP: protocol versions, Host/Origin/token checks, argument validation. No sockets. |
| `src/Modules/McpServer.lua` | The LuaSocket listener polled from `main:OnFrame`, its settings, the idle wait. |
| `src/Modules/McpSettingsDialog.lua` | The *Local MCP server* dialog. |
| `src/Modules/McpTools.lua` | The tool framework: registration, calls, dialogs, deferred results, size limits, paging. |
| `src/Modules/McpTools/*.lua` | The tools, one file per area of the window. |

**Protocol.** One endpoint, `POST /mcp`, answered with `application/json` (no event stream; `GET` and `DELETE` get 405). It
serves protocol version 2026-07-28 (no `initialize`; version and client capabilities in every request's `_meta`, mirrored
in the `MCP-Protocol-Version`, `Mcp-Method` and `Mcp-Name` headers; `server/discover`) and, for clients that start with
`initialize`, version 2025-11-25. No session ids are issued.

**Frames.** Everything runs on the main thread between frames, on the objects the UI uses. SimpleGraphic skips `OnFrame`
for an unfocused window unless a coroutine is yielded, so while the server runs it keeps one yielded and `McpServer:Poll`
waits in `socket.select` (at most 90 ms) while nobody uses the window. A deferred tool call (a download, a support ranking) can do some work every frame until it answers; the
window does not wait idle while one is pending. Changes to Path of Building's own files are
kept to hooks: `main:ProcessModeChange` and the server calls in `Main.lua`, `buildMode:ProcessBuildFlag` and
`buildMode:HasUnsavedChanges` in `Build.lua`, and each Configuration option control's `eligible` in `ConfigTab.lua`
(whether the build shows the option, whatever the search box and *Show All* say).

**Adding a tool.** Register it in the matching `McpTools/*.lua` with `T.Tool { name, title, description, input, required,
readOnly/destructive/idempotent/openWorld, modifies/usesDialog/replacesBuild, needsBuild, maxBytes, run }`. Call the same
functions the window's controls call, so behaviour stays identical. Fail with `T.Fail(message)` and say what to do instead.
Call `ctx:Changed()` after changing the build: the framework marks it unsaved, recalculates it and reports the side bar
stats that changed. Measure the tool's results on real builds before setting `maxBytes`, and page long lists with `T.Page`.

**Tests.** `spec/System/TestMcp*_spec.lua` drive the protocol, the server (with a stand-in socket library) and the tools
headless: `docker-compose up`, or `busted --lua=luajit -p TestMcp`. Headless, `Deflate`/`Inflate` and file searches are
stubs and nothing downloads, so the specs stand in for them (on `_G`: busted gives each spec file its own environment).
Lua changes need Path of Building restarted, and the client reconnected, to take effect.

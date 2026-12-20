# Path of Building PoE2 (MCP)

This fork is upstream Path of Building PoE2 plus a local MCP server. Use the terms in `GLOSSARY-MAP.md`'s two glossaries when you name things in code, tests, issues and pull requests.

## Evidence

- The game is the authority on how mechanics work; the code is the authority on what Path of Building does. Back every claim about either with evidence: a `path:line`, game data, or a spec you ran. When something could not be checked, say so plainly.
- Read the ADRs in `docs/adr/` that touch an area before changing it.

## Where changes go

- MCP code lives in its own files: `src/Modules/Mcp*.lua`, `src/Modules/McpTools/`, `mcpb/` and `spec/System/TestMcp*`. Changes to upstream files stay small hooks, so upstream merges stay easy (ADR-0001).
- Adding or changing a tool: follow `docs/mcp.md`, "For developers" (the tool framework, the hooks into upstream files, tests, releasing).
- Changing Path of Building's own code: follow upstream's `AGENTS.md`. Its pull request section is about upstream PRs; this fork's PRs follow Publishing below.

## Specs

- Run specs in the test image from the repo root, where `.busted` sets `src` as the working directory, one spec file per run as CI does:
  `MSYS_NO_PATHCONV=1 docker run --rm -e HOME=/tmp -v "<checkout>:/workdir" -w /workdir ghcr.io/pathofbuildingcommunity/pathofbuilding-tests:latest busted --lua=luajit "../spec/System/<Name>_spec.lua"`
- Fix bugs test-first: a spec that goes red on the bug and green with the fix. The full suite then adds no new failures (the official release baseline).
- `spec/System/TestItemsTab_spec.lua` replaces `build.AddStatComparesToTooltip`; a spec that needs the real one restores it in `before_each`.

## Running the app

- Try changes in a Dev Mode copy started from your own checkout or worktree, with copies of builds in its `src/Builds`. Its settings live in `src/Settings.xml`, which is gitignored, so a fresh worktree starts with the server off and no token.
- An installed copy on this computer belongs to the user: its port (49291 by default), its `Settings-MCP.xml` and its builds. If it holds the port, ask the user to close it.
- Scripts read the server token from the settings file themselves; keep it out of output and files.

## Publishing

Pushing, opening pull requests or issues, and commenting all publish in the maintainer's name: get their OK for each one first.

## Agent skills

### Issue tracker

Issues live in GitHub Issues on the fork `filipecavalc/PathOfBuilding-PoE2-mcp` (always pass `--repo`; `gh` defaults to upstream here). See `docs/agents/issue-tracker.md`.

### Triage labels

Default five-role vocabulary: `needs-triage`, `needs-info`, `ready-for-agent`, `ready-for-human`, `wontfix`. See `docs/agents/triage-labels.md`.

### Domain docs

Multi-context: `GLOSSARY-MAP.md` points at Path of Building's `GLOSSARY.md` (upstream's) and the fork's `docs/agents/GLOSSARY.md`; ADRs are in `docs/adr/`. See `docs/agents/domain.md`.

The code is the source of truth. If a glossary, an ADR or these docs disagree with the code, follow the code and point out the conflict instead of acting on the stale text.

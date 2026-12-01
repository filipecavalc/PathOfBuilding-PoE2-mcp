---
status: accepted
---

# The PoE1 MCP server is a reference, not shared code

The PoE1 fork (`filipecavalc/PathOfBuilding-mcp`, `feature/mcp-server`) already has an MCP server, but PoE2 is a different game and an audit found PoE1 assumptions even in its "game-agnostic" layers (the `PathOfBuilding` XML root, PoE1 mechanics in instructions and prompts) as well as weak spots worth fixing. So each layer is rewritten for PoE2 and checked against PoE2's code and real PoE2 data, and the two repos are not kept in sync. Copying the files unchanged, or sharing them as a common library, was rejected.

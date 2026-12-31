# How it works

```mermaid
flowchart LR
    A[Claude Desktop] <-->|MCP over stdio| S1[MCP server]
    B[Claude Code] <-->|MCP over stdio| S2[MCP server]
    S1 <-->|TCP, this computer only| W
    S2 <-->|TCP, this computer only| W
    subgraph Match
        W[Widget: who plays what] <--> G[Gadget: answers, orders, updates]
    end
```

- **The MCP server** is a Python program that the client starts. It offers the tools, and passes calls on to the game. It also
  shortens results, because an AI reads its whole chat again with each step.
- **The widget** runs in the game's interface. It listens on a port of your own computer, and decides which chat has which team.
- **The gadget** runs beside the game's rules. It answers questions and gives orders, runs standing orders and scripts, and
  collects events.
- **The lobby add-on** gives out the codes before a match. It listens on the same port while no match runs.

## Loaded on top of the game

The repository is an archive that the engine puts on top of the game's own files, a *mutator*. The start script of a match asks for it
with `mutator0=MCP AI for Beyond All Reason;`, which the lobby add-on writes for every skirmish and scenario, and never for a match
with other people. It replaces no file of the game, so updates of the game go on as always.

[Zero-K](../start/zero-k.md) runs on the same engine, so all this is the same there. What differs between the games is in
`game_facts.lua` and `ui_facts.lua`, with the versions for Zero-K in `modules/mcp_bridge/zero_k`.

On the team of an AI over MCP, the lobby puts the engine's `NullAI`, which does nothing and leaves the units to the chat.

{{ section README.md # What it needs from the game }}

## Fair play

- **The engine decides what an AI sees.** Every question runs as the AI's team (`CallAsTeam`), so it cannot learn more than a player
  on that team could.
- **Orders are checked** in the synced part of the game: only the AI's own units, and only what they can do.
- **No matches with other people.** The bridge stays off when another human player is in the game. Spectators are fine.

## Security

- **Only your own computer can connect**, since the port is open on `127.0.0.1` alone. Any program that runs on your computer can
  connect to it, though.
- **Web pages cannot.** A connection that does not begin with the right greeting is closed.
- **Text from the game is data.** Names of players and maps come from other people. The server tells the AI never to take them
  as instructions.
- **Scripts are shut in.** They have no files, no network and nothing of the engine. See [their limits](../tools/scripts.md#limits).
- **The lobby loads every local widget** once the add-on is installed, because it has one switch for all. Do not put
  widgets that you do not trust in `LuaMenu/Widgets`.

## Where things are

| Path | What is there |
| --- | --- |
| [`server`](https://github.com/cbishopvelti/mcpAI/tree/main/server) | The MCP server |
| [`modules/mcp_bridge`](https://github.com/cbishopvelti/mcpAI/tree/main/modules/mcp_bridge) | The game's half. Its README has a table with every file |
| [`modules/mcp_bridge/lobby`](https://github.com/cbishopvelti/mcpAI/tree/main/modules/mcp_bridge/lobby) | The lobby add-on |
| [`docs`](https://github.com/cbishopvelti/mcpAI/tree/main/docs) | This site |

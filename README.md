# MCP AI for Beyond All Reason

Lets AIs such as Claude play [Beyond All Reason](https://www.beyondallreason.info/) and
[Zero-K](https://zero-k.info/) over [MCP](https://modelcontextprotocol.io/). Each chat commands a team of its own, or helps you with yours.

**[Read the docs](https://cbishopvelti.github.io/mcpAI/)**: how to install and play, every tool, and how it works.

It is an add-on: the game and the lobby stay as they are, and it works with the released game as well as with its source
code.

## Setup

You need the game, [uv](https://docs.astral.sh/uv/) and an MCP client such as Claude Desktop or Claude Code.

1. Start the lobby once, and close it.
2. Clone this repository into the `games` folder of the BAR data folder, the one that also holds `LuaMenu`. The name of the
   clone must end in `.sdd`:

   ```sh
   git clone https://github.com/cbishopvelti/mcpAI.git games/mcpAI.sdd
   ```
3. Install the lobby add-on:

   ```sh
   uv run --directory games/mcpAI.sdd/server bar-mcp --install-lobby
   ```
4. Start the lobby. In a skirmish, press Add AI, then the cog beside "AI over MCP", and copy the settings for your client.

The [server's README](server/README.md) says how to connect chats, and what to do when an AI does not play.

For Zero-K, do the same in the Zero-K data folder, and in step 3 name that folder after `--install-lobby`. See [Zero-K](#zero-k).

To update, close the lobby, pull, and do step 3 again. The MCP client can stay open: see [Updates of the server](server/README.md#updates-of-the-server).

### If you used it from a fork of the game

The server was in `BAR.sdd/tools/mcp_server`. Do the setup above, and in the configuration of your MCP client change that path
to `games/mcpAI.sdd/server`. Scripts, instructions and settings are kept, because they are in the data folder.

## How it reaches the game

| Part | Where it runs |
| --- | --- |
| [`modules/mcp_bridge`](modules/mcp_bridge/README.md) | In the match: a widget and gadgets, which the game finds as a module of its own |
| `modules/mcp_bridge/lobby` | In the lobby, which loads the copy that `--install-lobby` makes |
| `language` | In the match: the texts of the "AI players" panel |
| [`server`](server/README.md) | Beside the game: the MCP server that the client starts |

This repository is an archive for the engine, a mutator: when a start script has `mutator0=MCP AI for Beyond All Reason;` in
its `[GAME]` section, the engine puts these files on top of those of the game. The lobby add-on writes that line for every
skirmish and scenario, and never for a match with other people. It replaces no file of the game.

The repository can also be packed as an archive in the `games` folder of the engine, so that it comes with the engine. When
both are there, the engine uses the one in the data folder.

Replays and saved games name the mutator too, so they need this repository to play.

## Zero-K

Both games run on the Recoil engine, so the bridge, the server, the lobby add-on, the tools and the codes are the same. Zero-K has its own
strategy guide, and the files in `modules/mcp_bridge/zero_k` hold what differs. Zero-K finds the bridge through the small
files in `LuaRules/Gadgets` and `LuaUI/Widgets`, which do nothing in Beyond All Reason.

What is different for the player:

- There is no "AI players" panel in the match. Choose who plays what in the lobby. There is no warning for a chat that has
  stopped either, and the switch for new scripts is out of reach.
- The lobby add-on turns on the mod option `luapathrequest`, which `get_path` needs.
- The name of the server in your MCP client stays `beyond-all-reason`, so one entry serves both games. Its path leads to one copy
  of this repository, and that is enough: only one of the games can run at a time.

## What it needs from the game

A change to one of these in the game can break the add-on:

- the module loader, `modules/module_handler.lua`, and the shared files that the bridge includes from `common` and `modules`
- the gadget named "Stockpile control", its `AllowCommand`, and the `ready/wanted` text of its button
- the gadget named "APM Broadcast", when it sends its figures, and `GG.teamAPM`, where it keeps them
- the gadget named "AI namer", and the `ainame_` rules params
- in the lobby, `AiListWindow`, `MakeScriptTXT`, `StartGameFromString` and the rows of `UserHandler`

## Development

```sh
cd server && uv run pytest                      # the server
./run_specs.sh /path/to/Beyond-All-Reason       # the Lua code, with busted 2.2 and the source code of the game
stylua --check .                                # the format of the Lua code, with stylua 2.5
```

The docs are in `docs`, and a push to `main` publishes them. Much of them is filled in from the code by `docs/hooks.py`:

```sh
uv run --directory server --group docs mkdocs serve --config-file ../docs/mkdocs.yml
```

## License

GNU GPL, version 2 or later, as the game: see [LICENSE](LICENSE).

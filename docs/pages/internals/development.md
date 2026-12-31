# Development

## Set up

```sh
git clone https://github.com/cbishopvelti/mcpAI.git
cd mcpAI/server
uv run pytest
```

The server's tests need no game: they run it between an MCP client and a simulated game. To try your changes in a match, clone into
`games/mcpAI.sdd` as in [Install](../start/install.md).

## Check a change

| What | Command, from the root of the repository |
| --- | --- |
| The server | `cd server && uv run pytest` |
| The Lua code | `./run_specs.sh /path/to/Beyond-All-Reason`, with busted 2.2 and the source code of the game |
| The format of the Lua code | `stylua --check .`, with stylua 2.5 |
| This site | `uv run --directory server --group docs mkdocs build --config-file ../docs/mkdocs.yml` |

## Add a tool

1. Write the method in the game's half: `queries.lua` for one that reads, `orders.lua` for one that acts.
2. Give it a model in `server/src/bar_mcp/tools.py`, with its parameters. The docstring is what the AI reads, and it reads it
   again with each step, so keep it short.
3. Add a row to the table of methods in `modules/mcp_bridge/README.md`.
4. Put `{{ tool its_name }}` on a page of this site. The build fails until you do.

## Change this site

The pages are Markdown in `docs/pages`. To see them as you write:

```sh
uv run --directory server --group docs mkdocs serve --config-file ../docs/mkdocs.yml
```

Much of the reference comes from the code when the site is built, by `docs/hooks.py`: the tools with their parameters, the tables of
events and commands, the default instructions, the strategy guide and the scripts. So change those in the code, not here.

A push to `main` builds the site and publishes it.

## License

GNU GPL, version 2 or later, as the game.

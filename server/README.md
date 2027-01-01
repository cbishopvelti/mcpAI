# BAR MCP server

Lets LLMs play in a match of Beyond All Reason or Zero-K, each with its own team. It is the server half of the
[MCP bridge](../modules/mcp_bridge/README.md), which describes the game half and the protocol between them.

## Setup

You need [uv](https://docs.astral.sh/uv/), this repository in the `games` folder of your game (see the
[main README](../README.md#setup)), and an MCP client. The client starts
the server. For Claude Code:

```sh
claude mcp add beyond-all-reason -- uv run --directory /path/to/games/mcpAI.sdd/server bar-mcp
```

For a client with a JSON configuration:

```json
{
  "mcpServers": {
    "beyond-all-reason": {
      "command": "uv",
      "args": ["run", "--directory", "/path/to/games/mcpAI.sdd/server", "bar-mcp"]
    }
  }
}
```

The game shows both with your own path filled in, ready to copy: open "Connect an AI" in its "AI players" panel, or with the
[lobby add-on](#lobby-add-on) the cog beside "AI over MCP" in the lobby's Choose AI window.

### Claude Desktop

In Claude's Settings, open the Developer tab and press Edit Config. Put the JSON above into the file, with `"--chats"` after
`"bar-mcp"` in `args`, and quit and reopen Claude Desktop. It starts the server itself.

`--chats` is for clients whose chats share one server. A chat enters the game when you give it a
[code from the lobby](#lobby-add-on), and gets the team of that code. Without the lobby add-on, ask it to play, or to help
you with your own team. A chat leaves the game when you tell it to, or after 30 minutes without a tool call, or 6 hours
if it has a code.

A chat is one player. The server cannot see which chat a call comes from, but a code is for one player: a chat that joins
twice with its code stays one, and it gets no second team without a second code.

A web address does not work there, because Claude Desktop reaches those from Anthropic's servers, not from your computer.
If it cannot find `uv`, give the full path to it as the `command`.

### A match

The game listens in every match without other players. Start one in one of two ways:

- **An LLM plays a team of its own.** In the lobby, press Add AI on that team and pick `AI over MCP`, which
  needs the [lobby add-on](#lobby-add-on). Without the add-on, pick `Inactive AI`. You play another team, or spectate.
- **An LLM plays your team.** Add neither.

Ask the LLM to play. The game and the server may start in either order, and the server connects again when the game
restarts.

### Saved games

A saved game keeps the codes, and the groups, standing orders, scripts and settings of each AI. A chat that is still open
comes back by itself once the game has loaded, and is told of it. After a restart of the MCP client, tell the chat to join
with the same code again. If you no longer have it, the "AI players" panel in the match shows it. The codes that the lobby
shows are for new matches.

### Updates of the server

After a `git pull`, the server changes to the new version by itself, and the MCP client and its chats go on. It does so within a few
seconds, or once no chat plays in a match any more. To have it change at once, also in a match, run:

```sh
uv run --directory /path/to/games/mcpAI.sdd/server bar-mcp --restart
```

The client starts a small launcher, which runs the real server as a process of its own. For an update it starts the new server,
checks that it answers, lets the old one finish its calls, and hands over the players with their codes, plans and unread
updates. If the new server does not start, the old one goes on, and the client's log says why.

Claude Desktop goes on showing Claude the tools that it found at its own start (by reports of late 2026, it asks for the new list but does
not use it). So after an update that adds or changes tools, each chat is told which, and reaches them through `call_tool`. The
`instructions` of the server, and `launcher.py` itself, only change when the client restarts.

### Lobby add-on

The lobby is a program of its own, so the add-on is installed into its folder. Close the lobby, and run:

```sh
uv run --directory /path/to/games/mcpAI.sdd/server bar-mcp --install-lobby
```

This finds the BAR data folder, the one that holds `games` and `LuaMenu`, when the repository is its `games/mcpAI.sdd`. Else
give the folder at the end of the command. It copies fourteen files into `LuaMenu`, and turns on `loadLocalWidgets` in
`LuaMenu/Config/IGL_data.lua`, which lets the lobby load every widget in `LuaMenu/Widgets`. Run it again after updating
the repository. To remove the add-on, delete `LuaMenu/Widgets/gui_mcp_ai_list.lua` and `LuaMenu/mcp_bridge`.

In a skirmish, the row of each AI over MCP then shows a code, such as `4827`. Your own row has one too once you turn on help
for yourself: press "Adv Options" ("Options" in Zero-K), open the "AI help" tab, tick "AI help for me" and press Apply. It
is off at first, and the lobby remembers it. To connect a chat:

1. To have it help you, turn that on, open "AI help" on your row and choose "Connect a chat...". To have it play as an AI, press Add AI
   on either team and choose "AI over MCP".
2. Press "Copy message", paste it in a chat and send it: `Join my Beyond All Reason game with the code 4827 to help
   me.`

The window says when the chat has joined, and the row then shows its name. Every player and AI has a code of its own, also
two AIs on one team, and a code is for one chat. "Connect another chat"
in the same window makes a new one, and ends the old one. A code that you did not use before the match still works in it.

"Instructions" in that window shows what the chat is told about its job, and lets you change it. Unless you do, a chat that
helps you carries out your orders and does nothing on its own, and one that plays an AI plays to win by itself. You and
each AI have separate instructions, and "Save for all AIs" gives every AI the same. They reach the chat when it joins,
when the match starts, and when you change them before that. Your own and those for all AIs are kept for later matches;
those for one AI go when it is removed.

The chat also tells you itself, as soon as it has joined, which player or AI it is connected to. If the window says that a
chat is connected without the code, paste the message in that chat. A server from before there were codes takes none:
restart the MCP client then.

A session is told as soon as it gets a team, and when you move it or remove it. It hears that while it waits in
`wait_for_update`, or else with its next tool call.

### When an AI does not play

In Beyond All Reason, the "AI players" panel in the match plays a sound and shows a warning when no chat has joined for an AI over MCP, when the
chat has not reacted since the match started, and when it has stopped for a minute and a half. It says what to write in
the chat. A chat that has ended its turn stays connected, but only you can wake it.

### Several AIs at once

Every session of Claude Code starts its own server, and plays one team. In Claude Desktop, every chat plays one. So for two LLMs, open two sessions, of the same
client or of different ones, and add a team for each in the lobby. All of them connect to the one game, with no further
setup.

In a match that you start without the lobby add-on, a session gets a free team as it connects. The MCP panel in the game shows who plays what,
and lets you change it. The LLM is told its team when it gets one, and again when that changes.

The lobby and the panel list a session under its client's name, such as `claude-code`. To choose the name, add `--name` to the end of
the command:

```sh
claude mcp add beyond-all-reason -- uv run --directory /path/to/games/mcpAI.sdd/server bar-mcp --name red
```

### Port

The game listens on `127.0.0.1:51235`. To use another port, set `MCPBridgePort` in the game and `BAR_MCP_PORT` for every
server.

## Tools

There is one tool for each method in the [bridge README](../modules/mcp_bridge/README.md#methods), with the same name
and parameters. `join` is one more, for the codes from the lobby. The result of `give_orders` counts the orders that went through as `done`, and lists only the `others`, with
their position in the call. When a call fails, the LLM gets the reason as the tool's result.

## Updates

The game sends an update on a schedule and when something important happens; `set_updates` changes both. Updates that
arrive while the LLM is busy are merged into one, with the newest summary and all events. Past 1000 events, the oldest
are dropped and counted in `dropped_events`. When the LLM's team changes, updates about the earlier team are dropped.

An LLM reads its whole chat again at each step, so the server shortens updates. The first one has the whole `summary`.
Later ones have `changes`: what differs from the update before, with the new count of each unit type whose count changed.
`time`, `metal` and `energy` always come; an unchanged `storage`, and an `expense` equal to `pull`, are left out.
Events of one type within 1000 elmos become one, with `units` in place of the single names and IDs: counts for
`unit_destroyed`, `enemy_spotted` and `enemy_destroyed`, unit IDs for `unit_finished` and `unit_idle`, and names plus
`hits` for `under_attack`. `fight` events of one fight are added up, with the latest `advantage`.
`paused_factories` come with each update as long as there are any, so that the LLM does not forget them.

| Mode | How the LLM gets updates | Works in |
| --- | --- | --- |
| Default | It calls `wait_for_update`, which returns when there is an update, or after `timeout_seconds` (at most 120) | Any MCP client |
| `--channel` | The server pushes them into the session, and `wait_for_update` is left out | Claude Code |

A wait lasts 110 seconds unless the LLM gives another time. With `--chats` it lasts 30 seconds until the chat has a team,
and while several chats play, because Claude Desktop may make them wait for each other. Some clients cut a tool call off
sooner. If `wait_for_update` fails there, ask the LLM to pass a lower `timeout_seconds`.

### Fewer steps

Each step of an LLM costs about as much as its whole context, so a match gets cheaper with fewer of them:

- `give_orders` and `set_group` with `then_wait` return the next update under `update`, as `wait_for_update` would. They
  return at once when an order failed. Channel mode has no `then_wait`.
- A `build` order finds the nearest legal place itself, for up to 20 buildings. The result has `places`, by the order's
  number, when there are several or when one went more than 32 elmos from where it was asked.
- The update with `game_over` has `your_calls`: how often the LLM called each tool, how many waits brought no news, and
  about how many `steps` it took. Calls made side by side count as one step. The server also logs it.

### Channel mode

[Channels](https://code.claude.com/docs/en/channels) are a research preview in Claude Code. Add `--channel` to the end of
the command above, and start Claude Code with:

```sh
claude --dangerously-load-development-channels server:beyond-all-reason
```

Without that option, Claude Code drops the updates and reports no error. It ignores the option in `-p` mode.

Claude Code takes no channel messages over MCP's 2026-07-28 revision, so with `--channel` the server offers only the
earlier ones.

A channel is not told when Claude finishes a turn, so the server sends the next update once Claude has made no tool
call for 5 seconds.

## Development

```sh
uv run pytest
```

The tests run the server between an MCP client and a simulated game on a socket. They need no game.

| File | Holds |
| --- | --- |
| `src/bar_mcp/game.py` | The connection to the game, the team it gives, requests, and merging of updates |
| `src/bar_mcp/digest.py` | What shortens updates and the results of orders |
| `src/bar_mcp/tally.py` | What counts the LLM's calls and steps |
| `src/bar_mcp/tools.py` | The tools' descriptions and parameters |
| `src/bar_mcp/chats.py` | The server for `--chats`: a player for each chat |
| `src/bar_mcp/lobby.py` | The installer of the lobby add-on |
| `src/bar_mcp/launcher.py` | What the client starts: it runs the server, and swaps in a new one after an update |
| `src/bar_mcp/server.py` | The MCP server, `wait_for_update`, the channel, and the command line |

A new method in the bridge needs a model in `tools.py`, and nothing else here. What the server remembers between calls belongs in
`export` and `restore`, or it is lost in an update.

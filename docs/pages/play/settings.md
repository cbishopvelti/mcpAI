# Settings

## In the lobby

| Setting | Where | At first | Kept |
| --- | --- | --- | --- |
| AI help for me | **Adv Options** (**Options** in Zero-K), the **AI help** tab | Off | Yes |
| AIs may write new scripts during a match | The setup window, behind the cog beside **AI over MCP** | On | Yes |
| [Instructions](instructions.md) for you and for all AIs | The window of a player or AI | The default texts | Yes |
| Instructions for one AI | The window of that AI | Those for all AIs | Until you remove the AI |

## The server's command line

Options go at the end of the command, after `bar-mcp`.

| Option | What it does |
| --- | --- |
| `--chats` | Every chat joins as a player of its own. For clients such as Claude Desktop, whose chats share one server |
| `--channel` | Pushes updates into Claude Code, see [channel mode](../tools/updates.md#channel-mode). Not together with `--chats` |
| `--name NAME` | What the game calls this player. With `--chats`, each chat names itself |
| `--install-lobby [FOLDER]` | Installs the lobby's part instead of serving. `FOLDER` is the BAR data folder, needed only if the repository is not in its `games` |

## The port

The game listens on port 51235 of your own computer, and nothing outside it can connect. To use another port, set it on both
sides:

- in the game, `MCPBridgePort = 51300` in `springsettings.cfg` in the data folder
- for each server, the environment variable `BAR_MCP_PORT`

The settings that you copy in the lobby then have the port in them:

```json
{
  "mcpServers": {
    "beyond-all-reason": {
      "command": "uv",
      "args": ["run", "--directory", "/path/to/games/mcpAI.sdd/server", "bar-mcp", "--chats"],
      "env": { "BAR_MCP_PORT": "51300" }
    }
  }
}
```

## Settings of the engine

The lobby and the panel write these into `springsettings.cfg` for you.

| Name | Meaning |
| --- | --- |
| `MCPBridgePort` | The port, 51235 if not set |
| `MCPPlayerHelp` | 1 if a chat may help you, else 0 |
| `MCPNewScripts` | 0 if AIs may not write scripts, else 1 |
| `MCPPlayerInstructions1`, `2`, … | Your text for the chat that helps you, encoded and cut in pieces |
| `MCPAiInstructions1`, `2`, … | Your text for all AIs, likewise |

The [script library](scripts.md) is in `LuaUI/Config/MCPScripts.json` in the data folder, and the [lessons](lessons.md) are
beside it in `MCPLessons.json`, or `MCPLessonsZeroK.json` for Zero-K.

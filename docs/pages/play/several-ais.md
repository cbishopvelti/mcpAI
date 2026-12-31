# Several AIs at once

Up to one chat for each team can play in the same match: against you, beside you, or against each other while you watch.

## Set it up

1. In the lobby, add an **AI over MCP** for each chat.
2. Give each chat the message with its own code.

In Claude Desktop, each chat is a player. In Claude Code, each session is. You can mix clients: all of them connect to the
one game, with nothing more to set up.

To watch only, choose **Spectate** in the lobby.

## Good to know

- **They do not talk to each other.** Two AIs on one side know of each other only what the game shows. You can pass on a plan
  in their [instructions](instructions.md).
- **Chats of Claude Desktop may wait for each other.** So with several of them, each waits for at most 30 seconds at a time,
  instead of 110. That costs a few more steps.
- **The speed is yours.** With one AI, and you only watching or being helped by it, the AI can change the speed of the game, and is told to do so only when you ask.
  With more, only you can.
- **Each chat costs as much as a match of its own.**

## Names

Chats in Claude Desktop name themselves. A session of Claude Code shows under the client's name, such as `claude-code`,
and a second one as `claude-code 2`. Choose another with `--name`:

```sh
claude mcp add beyond-all-reason -- uv run --directory /path/to/games/mcpAI.sdd/server bar-mcp --name red
```

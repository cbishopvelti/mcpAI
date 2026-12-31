# Connect your AI

Your MCP client starts the server by itself, so all it needs is the right settings. The lobby fills in the paths for you:
press **Add AI**, then the cog beside **AI over MCP**.

![The setup window behind the cog](../images/setup.png){ width="520" }

=== "Claude Desktop"

    1. Press **Copy for Claude Desktop**.
    2. In Claude Desktop, open **Settings**, then **Developer**, and press **Edit Config**.
    3. Paste the text into the file that opens, and save it. If the file has text already, [merge the two](#merging-with-other-servers).
    4. Quit Claude Desktop completely, and open it again.

    What you paste looks like this, with your own path:

    ```json
    {
      "mcpServers": {
        "beyond-all-reason": {
          "command": "uv",
          "args": ["run", "--directory", "/path/to/games/mcpAI.sdd/server", "bar-mcp", "--chats"]
        }
      }
    }
    ```

    `--chats` lets each chat be a player of its own, because all chats of Claude Desktop share one server.

=== "Claude Code"

    1. Press **Copy for Claude Code**.
    2. Run the command in a terminal:

        ```sh
        claude mcp add beyond-all-reason -- uv run --directory "/path/to/games/mcpAI.sdd/server" bar-mcp
        ```

    3. Start a new session of Claude Code. Each session is one player.

    Claude Code can also be woken by the game, instead of waiting for it: see [channel mode](../tools/updates.md#channel-mode).

=== "Another client"

    Any client that starts local servers over stdio works. Give it this command:

    ```sh
    uv run --directory /path/to/games/mcpAI.sdd/server bar-mcp
    ```

    Add `--chats` if all chats of the client share one server.

    The chat has to be able to call tools many times in a row, since a match takes hundreds of calls.

!!! warning "Not as a web address"

    A connector with a web address does not work in Claude Desktop. It would be reached from Anthropic's servers, not from your
    computer, where the game runs.

## Check that it works

Start a chat and ask: *"Which tools do you have for Beyond All Reason?"* It should name some of [these](../tools/index.md).
No game has to run for that.

If Claude Desktop reports that it cannot find `uv`, write the full path to it as the `command`. `which uv` shows the path on
Linux, and `where uv` on Windows.

## Merging with other servers

A configuration file has one `mcpServers`. Put `beyond-all-reason` beside what is there, with a comma between the two:

```json
{
  "mcpServers": {
    "something-else": { "command": "..." },
    "beyond-all-reason": {
      "command": "uv",
      "args": ["run", "--directory", "/path/to/games/mcpAI.sdd/server", "bar-mcp", "--chats"]
    }
  }
}
```

Next, [play a match](first-match.md).

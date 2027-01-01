# Install

This is for Beyond All Reason. For Zero-K, see [its own page](zero-k.md).

## What you need

- **Beyond All Reason**, as you play it now. The add-on works with the released game and with its source code.
- **[uv](https://docs.astral.sh/uv/getting-started/installation/)**, which runs the MCP server and fetches the Python that it
  needs.
- **Git**, to get the add-on and to update it.
- **An MCP client that can start a program on your computer**, such as Claude Desktop or Claude Code.

## Find the BAR data folder

It is the folder that holds `LuaMenu`, among others, once you have started the lobby.

| How you installed BAR | Data folder |
| --- | --- |
| Windows | The folder `data` in the folder where BAR is installed |
| Linux, AppImage | `~/.local/state/Beyond All Reason`, or `Beyond All Reason` in your documents if you have it since long ago |
| Linux, Flatpak | `~/.var/app/info.beyondallreason.bar/data` |

## Install the add-on

1. Start the lobby once, and close it. That makes the files that the next steps change.
2. Open a terminal in the data folder, and clone the repository into `games`. The name must end in `.sdd`, or the engine does
   not see it:

    ```sh
    git clone https://github.com/cbishopvelti/mcpAI.git games/mcpAI.sdd
    ```

3. Install the lobby's part, while the lobby is closed:

    ```sh
    uv run --directory games/mcpAI.sdd/server bar-mcp --install-lobby
    ```

    It answers `Installed the add-on in …`.

4. Start the lobby, open a skirmish and press **Add AI**. The list now begins with **AI over MCP, such as Claude**.

    ![The Choose AI window, with AI over MCP at the top](../images/choose-ai.png){ width="380" }

Next, [connect your AI](connect.md).

??? info "What step 3 changes"

    It copies the add-on into `LuaMenu/Widgets` and `LuaMenu/mcp_bridge`, and turns on `loadLocalWidgets` in
    `LuaMenu/Config/IGL_data.lua`. That setting lets the lobby load every widget in `LuaMenu/Widgets`, not only this one.

    If the repository is not in `games` of the data folder, name the data folder at the end of the command.

## Update

1. Close the lobby.
2. In the data folder, get the new version and install the lobby's part again:

    ```sh
    git -C games/mcpAI.sdd pull
    uv run --directory games/mcpAI.sdd/server bar-mcp --install-lobby
    ```

The server needs nothing. Within a few seconds, or once the running match is over, it changes to the new version by itself, and
your MCP client and its chats stay open. To have it change at once, also in a match:

```sh
uv run --directory games/mcpAI.sdd/server bar-mcp --restart
```

Quit your MCP client completely and start it again only when:

- you update from a version of before January 2027, which could not do this yet
- a chat needs a new tool and does not get it with `call_tool`

## Remove

Delete `LuaMenu/Widgets/gui_mcp_ai_list.lua`, the folder `LuaMenu/mcp_bridge`, the pictures `anims/mcp_text_*.png` and
`games/mcpAI.sdd`, and take `beyond-all-reason` out of your MCP client's settings. Replays and saved games of matches that
ran with the add-on need it to open.

Your own texts and scripts stay behind: the scripts are in `LuaUI/Config/MCPScripts.json`.

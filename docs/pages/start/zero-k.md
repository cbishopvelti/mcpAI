# Zero-K

The add-on works in [Zero-K](https://zero-k.info/) too, with the same lobby windows, codes and tools. An AI gets a
[strategy guide](../tools/guide.md#the-text-for-zero-k) made for Zero-K.

!!! note "New, and little tested"

    Matches with a scripted player worked on Linux, with Zero-K built from its source code. Not tried yet: a real AI playing a match, the
    Steam release, and Windows. [Tell us](https://github.com/cbishopvelti/mcpAI/issues) how it goes.

## Set it up

You need the same things as for [Beyond All Reason](install.md#what-you-need).

1. Start Zero-K's lobby once, and close it.
2. Find Zero-K's data folder, the one that holds `LuaMenu`. Open a terminal there, and clone the repository into `games`:

    ```sh
    git clone https://github.com/cbishopvelti/mcpAI.git games/mcpAI.sdd
    ```

3. Install the lobby's part, while the lobby is closed. Name the data folder at the end:

    ```sh
    uv run --directory games/mcpAI.sdd/server bar-mcp --install-lobby "/path/to/the/Zero-K/folder"
    ```

4. [Connect your AI](connect.md), unless it is connected for Beyond All Reason already. One entry in your client serves both
   games, and keeps the name `beyond-all-reason`.
5. Start the lobby, and add an **AI over MCP** in a skirmish. From here it goes as in [your first match](first-match.md).

To update, pull and do step 3 again in each game's folder. The server [changes by itself](install.md#update).

Play one of the games at a time, because both use the same port.

## What is different

| In Beyond All Reason | In Zero-K |
| --- | --- |
| The [AI players panel](../play/panel.md) shows who plays what, and lets you change it | There is no panel. Choose in the lobby, before the match |
| The panel warns you when a chat has stopped | No warning. If the AI stands idle, write *"Carry on."* in its chat |
| The panel shows a code that you still need in the match | Look for it in the message that you gave the chat |
| You can stop scripts, and turn new ones off, during the match | Turn new scripts off in the lobby's setup window before the match |
| Units have tech levels and factions | There are none, so `tech_level` is missing from the results |

The lobby add-on also turns on the mod option `luapathrequest` for your skirmishes, which the tool
[`get_path`](../tools/queries.md#get_path) needs.

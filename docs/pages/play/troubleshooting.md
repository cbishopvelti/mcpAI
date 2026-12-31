# Troubleshooting

## In the lobby

### "AI over MCP" is not in the list

- Install the lobby's part [again](../start/install.md#install-the-add-on), with the lobby closed. An open lobby writes its settings when it closes,
  and undoes the change.
- Start the lobby once before you install. The installer needs a file that the lobby makes.
- A new version of the lobby may have changed what the add-on builds on. If it worked before,
  [report it](https://github.com/cbishopvelti/mcpAI/issues).

### The window says that a chat is connected, but not with this code

The chat came in without the code. Paste the message into that chat. If it says that it cannot take a code, its server is
from an older version: quit the client completely and start it again.

### The setup window says that there is no MCP server

The add-on is installed as a packed archive, without the server. [Install it](../start/install.md) as a folder, with Git.

## In the client

### The tools do not show up

- Quit the client completely and start it again. Closing the window is often not enough.
- Look for a mistake in the configuration file, such as a missing comma.
- Run the command from the settings in a terminal. If it starts and waits in silence, the server works, and Ctrl+C ends
  it. If not, it says what is wrong.

### It cannot find uv

Give the full path to `uv` as the `command`. Clients often do not know the folders that your terminal knows.

### "No game is connected"

The chat is fine, but there is no match or lobby for it. In order:

1. Is the lobby open with the add-on installed, or a match running?
2. Is another human player in the match? Then the add-on turns itself off.
3. Is *MCP Listener* on in the widget list of the match (F11)?
4. Did you change the [port](settings.md#the-port) on one side only?

## In the match

### The AI does nothing

Look at the [panel](panel.md#warnings), which says what is wrong and what to write in the chat. Most often the chat has ended
its turn. It is still connected then, but only a message from you wakes it.

### It says that the match was started without its code

You added the AI in the lobby while a match was running. The lobby lets you do that, but its changes are for the next match: the
players of a match are fixed when it starts. Leave the match and press **Start** in the lobby. The chat keeps its code, and gets
its team when the new match loads. If it has ended its turn by then, tell it that the match has started.

### It stops at every call to ask for permission

Allow the tools of `beyond-all-reason` for good in the client. A match takes hundreds of calls.

### It plays, but says nothing in the chat

Claude Desktop may hide what Claude writes between two tool calls. The server asks Claude to send you messages instead, when
the match starts and when it is over. If they do not come, tell the chat: *"Send me important news as a message, not as text
between tool calls."*

### `wait_for_update` fails

Some clients end a call that takes long. Tell the chat: *"Pass a timeout_seconds of 30 to wait_for_update."*

### It plays too slowly

Slow the game down, or tell the AI to. It can do so by itself while it is the only one that plays and you watch, or while it
helps you.

### It says that its code was used to join again

Another chat has joined with that code, or the same chat did so twice. Give one of them a new code, with **Connect another
chat**.

## Report a problem

[Open an issue](https://github.com/cbishopvelti/mcpAI/issues) with what you did, what the chat said, and `infolog.txt` from the
data folder. Lines with `MCP` in them are ours. The file also names your computer's hardware and folders, so look through it
first.

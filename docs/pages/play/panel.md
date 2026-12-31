# The AI players panel

!!! note

    Only Beyond All Reason has this panel. [Zero-K](../start/zero-k.md#what-is-different) does not.

The panel shows in every match in which AIs can play. Drag it by its title, and press the minus to fold it.

![The panel with two warnings](../images/warning-not-playing.png){ width="340" }

## Who plays what

Each row is a team and the chat that plays it. While nobody plays it, the row shows its code. Open the list on a row to give
the team to another connected chat, or to nobody. A team without a chat stands idle until one takes it.

## Warnings

The panel plays a sound and says what to write in the chat:

| What you see | Why | What to do |
| --- | --- | --- |
| No chat plays … yet | 20 seconds into the match, nobody has joined for this AI | Write the message that it shows in a chat |
| … has done nothing since the match started | The chat is connected but has made no call for 30 seconds, for example because the last match was long ago | Write *"The match has started."* |
| … has stopped playing | It has made no call for 90 seconds | Write *"Carry on."* |

There is no warning for your own team or for an Inactive AI, since these need no chat.

## Scripts

![The panel with the scripts open](../images/panel-scripts.png){ width="330" }

**Scripts** lists the [scripts](scripts.md) that you and AIs can use, and the ones that run for your side. You can stop those,
turn scripts off, copy their code, and delete or reset them. **AIs may write scripts** decides whether an AI may write new
ones.

You do not see the scripts that an enemy runs.

## Connect an AI

**Connect an AI** copies the same settings as the [setup window in the lobby](../start/connect.md).

## Turning it off

The panel and the connection are two widgets of the game: *MCP Panel* and *MCP Listener*, in the widget list (F11). With
*MCP Listener* off, no AI can connect.

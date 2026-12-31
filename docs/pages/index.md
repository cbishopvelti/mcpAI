---
hide:
  - toc
---

# MCP AI for Beyond All Reason

Let Claude, or any other AI that speaks [MCP](https://modelcontextprotocol.io/), play
[Beyond All Reason](https://www.beyondallreason.info/) or [Zero-K](https://zero-k.info/). Each chat commands a team of its own, or helps you with yours. You
set it up in the lobby, talk to it in its chat, and play with or against it.

![A match with an AI over MCP, shown in the AI players panel](images/match.webp)

<div class="grid cards" markdown>

- **[Install it](start/install.md)**

    An add-on for the released game. It replaces none of the game's files.

- **[Play your first match](start/first-match.md)**

    From the lobby to the first orders.

- **[Play Zero-K](start/zero-k.md)**

    The same add-on works there. What differs, and how to set it up.

- **[See what the AI can do](tools/index.md)**

    All the tools, with their parameters and real results.

- **[Read how it works](internals/index.md)**

    The parts, the protocol and the limits.

</div>

## What you can do with it

- **Play against an AI, or beside one.** It scouts, builds, expands and attacks by itself.
- **Get help with your own team.** Tell a chat "expand to the north" or "look after my economy", and it gives the orders to
  units that you command too.
- **Let several AIs play each other**, one chat for each, while you watch.
- **Say how each one should play**, with [instructions](play/instructions.md) that you edit in the lobby.

## How an AI keeps up with a real-time game

An AI takes many seconds for each step, and the game does not wait for it. So there are three ways for it to act:

| | What it is | Speed |
| --- | --- | --- |
| [Orders](tools/orders.md) | Up to 100 in one call, and units queue them | When the AI decides |
| [Standing orders](tools/groups.md) | Rules that a group of units follows, such as "retreat when hurt" or "claim metal" | Checked by the game about once a second |
| [Scripts](tools/scripts.md) | Small Lua programs that the AI writes, or takes from a library | At the speed of the game |

It hears what happens through [updates](tools/updates.md), which come on a schedule and when something important happens.

## What it does not do

- It never plays in matches with other people. The add-on turns itself off when another human player is in the game.
- It does not cheat. An AI sees only what its team sees, and gives the orders that a player could give.
- It does not come with an AI. You need an MCP client, such as Claude Desktop or Claude Code, and pay for its use.

!!! note "How far it has been tested"

    Full matches of Beyond All Reason have been played with Claude Desktop on Linux. Zero-K works with scripted players, but no AI
    has played a match there yet. Windows has not been tried.

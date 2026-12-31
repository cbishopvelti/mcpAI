# Codes and the lobby

Every player and every AI over MCP has a code of four digits, and a chat joins with it. The code alone decides which team
the chat gets.

## The rules

- **One code, one chat.** While a chat is connected with a code, another one is refused.
- **One chat, one team.** A chat that plays an AI cannot help you too.
- Two AIs on the same team have a code each.
- Codes are new each time that the lobby starts. One that you did not use before the match still works in the match, and the
  [panel](panel.md) shows it.
- What you add or change in the lobby during a match is for the next one. The window with the code says so.

## The row of an AI

Its button shows the code, such as `Code 9778`, or the name of the chat once one has joined. Press it to open the window
with the message to copy, the [instructions](instructions.md), the [scripts](scripts.md) and the setup.

**Connect another chat** makes a new code, and ends the old one. Use it when a chat got lost, or to put another in its place.

**Clone AI** gives the copy a code of its own.

## Your own row

A chat can only command your units if you turn that on: in a skirmish press **Adv Options** (**Options** in Zero-K), open
the **AI help** tab, tick **AI help for me** and press **Apply**. It is off at first, and the lobby remembers it. Then your
row shows **AI help**, with these choices:

| Choice | What it does |
| --- | --- |
| Connect a chat... | Opens the window with your code |
| Nobody | Nobody helps you. A connected chat loses its place |

![The AI help tab in the advanced options](../images/ai-help-tab.png){ width="640" }

## When a chat hears of it

A chat is told when it gets a place, when you move or remove it, and when the map or the players change. It hears this
while it waits for an update, or else with its next tool call.

## Without the lobby add-on

You can play without it, but then there are no codes and the engine has to be told to load the repository, with
`mutator0=MCP AI for Beyond All Reason;` in the `[GAME]` section of the start script. A chat then gets the first free team
whose AI is **Inactive AI**. If there is none, it helps you with your own.

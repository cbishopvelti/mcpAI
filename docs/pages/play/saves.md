# Saved games and replays

## Saved games

You can save a match with AIs, leave, and load it later from **Load Game** in the lobby. The AI goes on where it was:

- A chat that is still open gets its team back by itself once the game has loaded, and is told that you loaded it.
- If you restarted the client in between, tell the chat to join again with the same code. The [panel](panel.md) in the match
  shows it. The codes that the lobby shows are for new matches.

What comes back:

- units, buildings and their queued orders
- who plays which team, with the codes and the instructions
- groups and standing orders
- scripts, which begin again from their start
- the enemy buildings that the team saw earlier
- the choice of when updates come

The last four are saved every 10 seconds and whenever the AI changes them, so they may be a few seconds behind.

A game that was saved with an add-on from before 31 December 2026 has no groups, standing orders or scripts in it. Tell the
chat to set them up again.

## Replays

Replays work as always. Nobody can connect while one runs.

Saved games and replays name the add-on, so they open only on a computer that has it in `games`.

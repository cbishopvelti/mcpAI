# Strategy guide

[`get_guide`](queries.md#get_guide) gives this to an AI at the start of a match. The AI keeps it in its chat for the whole match, so it is
short. The result also has:

- `win_condition`: how this match is won, from its settings
- `siege_ranges`: the ranges of the AI's own long-range units
- `enemy_defence_ranges`: the ranges of the defences that the enemy's faction can build

## The text for Beyond All Reason

This is the one for Beyond All Reason, with the names of the Armada's units. Another faction gets its own.

{{ guide arm }}

## Where it comes from

The advice for Beyond All Reason rests on the game's unit files and on the official guides to
[starting](https://www.beyondallreason.info/guide/how-to-start-manage-your-economy),
[economy](https://www.beyondallreason.info/guide/in-depth-look-at-economy),
[advanced mechanics](https://www.beyondallreason.info/guide/important-knowledge-on-advanced-mechanics) and
[air](https://www.beyondallreason.info/guide/basics-of-air-warfare). The targets by time are approximate, and the ones for 5 and 30
minutes are estimates without a source.

## The text for Zero-K

{{ guide zero_k }}

## Change how an AI plays

The guide is part of the add-on. To add advice of your own, put it in the AI's [instructions](../play/instructions.md), which go before the
guide.

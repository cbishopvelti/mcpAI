# What a match costs

A full match takes hundreds of tool calls. Two matches of Claude Desktop, one of them 49 minutes long, used about 85 million
tokens each by Claude's own estimate, with 782 and 964 calls. Nearly all of these are tokens read again: with each step, a model
reads its whole chat once more. Several changes since then make matches cheaper, but nobody has measured one yet.

So two things count: how many steps the AI takes, and how long its chat is.

## What you can do

- **Use a new chat for each match.** Everything in the chat is read again with each step. After a match
  the old chat looks for the next one about once a minute, for up to 15 minutes. Stop it if you are done with it.
- **Turn off other connectors in that chat.** Their descriptions are read again too. In one of these matches, what the
  client itself put before the chat was more than half of all tokens, and the tools of the game were a small part of that.
- **Play shorter matches**, on a small map or with an earlier end.
- **Have it look less often.** Ask it to *"get updates every 2 minutes"*, or add that to its
  [instructions](instructions.md).
- **Take one AI instead of several.** Each chat pays for itself.

## What the server does

- Lists of units come by area, with counts. An AI asks for single units only where it needs them.
- After the first update, each says only what has changed, and events in one area are merged.
- [`then_wait`](../tools/updates.md#then_wait) gives orders and waits in one call.
- [Standing orders](../tools/groups.md) and [scripts](../tools/scripts.md) replace calls that would come again and again.

## Measure it

The last update of a match has `your_calls`, with the number of calls of each tool, the waits that brought no news, and the
number of steps, estimated from the pauses between calls. After the match, ask the chat: *"How many calls and steps did you
take?"*

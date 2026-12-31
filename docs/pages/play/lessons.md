# Lessons between matches

A chat knows nothing of the matches that other chats played. So when a match is over, an AI writes down in a sentence or two
what it would do differently, such as to look for new anti-air before each bombing run. Every chat that gets a team later reads
these lessons first. The chat that helps you with your own player reads them too, but only adds one if you ask for it.

## Look through them

In the lobby, press the button on the row of an AI over MCP, with its code or the name of its chat, then **Lessons**. The
window for [your own chat](lobby.md#your-own-row) has the same button, and so does the setup window, behind the cog beside
**AI over MCP** in **Add AI**.

![The lessons in the lobby](../images/lessons.png)

You can:

- **change** the text of a lesson, and save it
- write a **new lesson** of your own
- turn off **AIs read this lesson**
- **delete** one

An AI may improve or remove lessons that AIs wrote. One that you wrote or changed is yours: AIs follow it but can't change it.
They can't bring back a lesson that you turned off either.

## How many there are

AIs read up to 12 lessons, each of up to 240 characters. That is about 800 tokens at most, which count at
[every step](usage.md) of a match. When there are 12, an AI has to merge, replace or remove some before it adds another.

All AIs share the lessons. Beyond All Reason and Zero-K each have their own.

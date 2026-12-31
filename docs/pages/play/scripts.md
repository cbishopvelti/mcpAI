# The script library

A script is a small program that commands a group of units at the speed of the game. An AI runs one when no
[standing order](../tools/groups.md) does what it wants, such as to raid several places in turn. It can take a script from the library
or write its own, which the library then keeps for later matches.

## Look through it

In the lobby, press **Add AI**, then the cog beside **AI over MCP**, then **Scripts**.

![The library in the lobby](../images/script-library.png)

Each script shows how it did: in how many matches it ran and how they ended, and the metal that its units destroyed and lost.
You can:

- **change** its name, description or code, and save it
- add a **new script**, for AIs to use
- turn off **AIs may run this script**
- **delete** one, or **reset** one that comes with the add-on

A script that you wrote or changed is yours: an AI can run it but not replace it. The [panel](panel.md#scripts) in the match
has the most important of these too.

The library holds up to 60 scripts. When it is full, the script by an AI that was unused for longest makes room.

## Decide what AIs may write

**AIs may write new scripts during a match** is on at first. Turn it off in the setup window or in the panel, and AIs can only
run what is in the library. Scripts that run already go on.

## Are they safe?

A script reaches nothing but its own group of units: no files, no network, and nothing of the game that the AI could not see or
do anyway. One that works too long is stopped. See [the limits](../tools/scripts.md#limits).

## The scripts that come with it

### raid

{{ script raid }}

### escort

{{ script escort }}

### kite

{{ script kite }}

### focus_fire

{{ script focus_fire }}

### keep_numbers

{{ script keep_numbers }}

To write one, see [Scripts](../tools/scripts.md) in the tool reference.

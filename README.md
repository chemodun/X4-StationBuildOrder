# Station Build Order

Change the order in which a station builds its planned modules, right in the build menu. Only the order changes: every module keeps its place, connections, loadout and resources.

## Features

- **Build order in the vanilla list**: **Change build order** numbers the modules the station has yet to build in the order the builder takes them, right in the build menu's own **Planned and Changed Modules** list, and they are reordered there.
- **Game paused while reordering**: the game stays paused until the changes are confirmed or cancelled and **Done** is pressed, so no module starts building in the middle of a new order.
- **Nothing else changes meanwhile**: until **Done**, modules cannot be added, removed, copied, dragged or rotated, plans cannot be loaded or imported, and loadouts cannot be edited; a line under the buttons says so when tried. **Undo** and **Redo** reach only the reorders until then.
- **Station Architect** (version **1.43** or higher): with it installed, **Change build order** waits until its panel is collapsed and its run is over, and the panel cannot be expanded until **Done**.
- **Move up, Move down, Move to first, Move to last**: select one module, or several with **Ctrl** or **Shift**, and move them together; selected modules keep their order among themselves and stay selected after the move. By default they move as one set and keep the gaps between them, and a move the whole set cannot make is not available; with the option off, the gaps close up at the top or the bottom of the order.
- **Move to...**: move the selected modules together straight to a module clicked in the list.
- **The plan stays the same**: the moved modules keep their positions, rotations, weapons, turrets and shields, and the station needs exactly the same wares and money as before.
- **Checked after every reorder**: when anything but the order came out different, the moves are undone and a line under the buttons says why.
- **Any plan**: modules of a plan loaded from a file or made by a script move as well, also where the build editor would not let you place them by hand today.
- **Undo and Redo**: the build menu's **Undo** takes a whole reorder back in one press, **Redo** brings it again, however long ago it was made, until **Confirm module changes**.
- **Vanilla confirm**: nothing reaches the station until **Confirm module changes** is pressed; **Cancel module changes** and closing the menu discard the new order as they discard any other change. Moves that bring the order back to the confirmed one, by **Undo**, **Redo** or moves that cancel each other out, leave nothing to confirm.
- Works for a station under construction, a station being extended and a plan that is not confirmed yet.

## Limitations

- Only modules that are not built yet can be moved. A module under construction has no number: it is finished first, whatever the order.
- A reorder takes about one frame per module that has to change place, so moving one module to the first place of a long list takes a moment; the progress shows under the buttons.
- Fixed parts of a plan show greyed and keep their place in the build order: no module can move in front of them, and the modules before them can only move to the last places. A reorder that would need one says so by name and changes nothing.
- A module that comes to be built before the module it was attached to stays at its place, but unattached in the plan; the module it was attached to attaches to another neighbour where it can.
- When the plan already had unconfirmed changes as **Change build order** was pressed, an order that comes back to the one it had then still counts as changed, as the modules moved on the way do for the build menu: a line under the buttons says so, and **Done** waits for **Confirm module changes** or **Cancel module changes**.

> **Notice:** the build menu keeps only its last 100 changes, and a reorder makes two for each module it moves. A reorder that moved more than 50 modules, or one followed by others that together made more than 100 changes, is undone or redone by moving its modules again: a line under the buttons says how many modules that moves and asks first. That takes as long as a reorder and works only until **Done**. **Confirm module changes** ends **Undo** and **Redo**, as it does for any other change. **Cancel module changes** always goes back to the plan as last confirmed.

## Requirements

- **X4: Foundations**: Version **8.00** or higher.
- **Mod Support APIs**: Version **1.95** or higher by [SirNukes](https://next.nexusmods.com/profile/sirnukes?gameId=2659).
  - Available on Steam: [SirNukes Mod Support APIs](https://steamcommunity.com/sharedfiles/filedetails/?id=2042901274)
  - Available on Nexus Mods: [Mod Support APIs](https://www.nexusmods.com/x4foundations/mods/503)
- **Options Helper**: Version **1.10** or higher by [Chem O`Dun](https://next.nexusmods.com/profile/ChemODun/mods?gameId=2659).
  - Available on Steam: [Options Helper](https://steamcommunity.com/sharedfiles/filedetails/?id=3715253556)
  - Available on Nexus Mods: [Options Helper](https://www.nexusmods.com/x4foundations/mods/2089)
- **Print Extension List**: Version **1.00** or higher by [Chem O`Dun](https://next.nexusmods.com/profile/ChemODun/mods?gameId=2659).
  - Available on Steam: [Print Extension List](https://steamcommunity.com/sharedfiles/filedetails/?id=3770927339)
  - Available on Nexus Mods: [Print Extension List](https://www.nexusmods.com/x4foundations/mods/2191)
- **Lua Log API**: Version **1.00** or higher by [Chem O`Dun](https://next.nexusmods.com/profile/ChemODun/mods?gameId=2659).
  - Available on Steam: [Lua Log API](https://steamcommunity.com/sharedfiles/filedetails/?id=3823580916)
  - Available on Nexus Mods: [Lua Log API](https://www.nexusmods.com/x4foundations/mods/2473)
- **Extra UI API**: Version **1.07** or higher by [Chem O`Dun](https://next.nexusmods.com/profile/ChemODun/mods?gameId=2659).
  - Available on Steam: [Extra UI API](https://steamcommunity.com/sharedfiles/filedetails/?id=3839783822)
  - Available on Nexus Mods: [Extra UI API](https://www.nexusmods.com/x4foundations/mods/2602)

## Installation

You can download the latest version via Steam client - [Station Build Order](https://steamcommunity.com/sharedfiles/filedetails/?id=3859034727)
Or you can do it via the Nexus Mods - [Station Build Order](https://www.nexusmods.com/x4foundations/mods/2681)

## Save state

**No** (removing the extension does not break saves).

## Usage

Open the build menu of a station (**Station Configuration**). When the station has modules yet to build, the **Change build order** button sits under the module list in the plan panel on the right.

![The Change build order button under the Planned and Changed Modules list](docs/images/build_menu_button.png)
![The plan panel close up: the Change build order button](docs/images/panel_build_menu_button.png)

1. Press **Change build order**: the game pauses, and the **Planned and Changed Modules** list numbers the modules the station has yet to build, in the order it builds them. The move buttons and **Done** take the button's place.

![The build order mode: the modules yet to build are numbered in build order, the pier under construction has no number](docs/images/reorder_mode.png)
![The plan panel close up: the numbered list, the move buttons and Done](docs/images/panel_reorder_mode.png)

2. Select the modules to move: a click selects one, **Ctrl**+click adds or removes one, **Shift**+click selects a range.

![Two Claytronics Productions selected, at 55 and 58](docs/images/reorder_selected.png)
![The plan panel close up: the two selected modules](docs/images/panel_reorder_selected.png)

3. Press **Move up** or **Move down** to move them one place, or **Move to first** or **Move to last** to move them to the top or to the bottom of the order. Modules selected at 5, 7 and 10 of 20 go to 1, 3 and 6 with **Move to first**; with **Keep gaps between selected modules** off they go to 1, 2 and 3.

![After Move to last: the two modules at 85 and 88 with the gap between them kept, each changed number with its old one in brackets](docs/images/reorder_moved.png)
![The plan panel close up: 85. [55] and 88. [58]](docs/images/panel_reorder_moved.png)

   To move them further in one go, press **Move to...** and click the module they should go to: further up they go right in front of it, further down right behind it, so a click on the last module puts them all at the end. With gaps between them and **Keep gaps between selected modules** on, the first one takes the clicked place and the others follow with their gaps: 55 and 58 of 88 go to 12 and 15 with a click on 12. They cannot go where the others do not fit below: here 85 is the last place for the first one, and a click on 86, 87 or 88 moves nothing and says so. With the keyboard or a gamepad, go to the module and select it. **Cancel** ends the wait without a move.

![After Move to...: Cancel has taken its place, and the line under the buttons asks for a click on a module](docs/images/reorder_move_to.png)
![The plan panel close up: Cancel and the line under the buttons](docs/images/panel_reorder_move_to.png)

4. Press **Confirm module changes** to keep the new order, or **Cancel module changes** to drop it.

![The new order confirmed: Done is active, the old numbers stay until Done](docs/images/reorder_confirmed.png)
![The plan panel close up: Done active after Confirm module changes](docs/images/panel_reorder_confirmed.png)

5. Press **Done**: the numbers go and the game runs again. A game that was paused before stays paused. **Done** stays inactive while the plan has changes to confirm or cancel.

![After Done: the list in the new build order](docs/images/reorder_done.png)
![The plan panel close up: the list after Done](docs/images/panel_reorder_done.png)

The station builds the numbered modules from 1 on. Selecting a row still selects its module in the build view, which can be turned and zoomed but takes no edits until **Done**. After a move the selection follows the moved modules, and a module whose number changed shows the one it had when **Change build order** was pressed in square brackets, as in **85. [55]**, until **Done**. Closing the build menu also ends the reordering and lets the game run again.

![A right-click on a row in the build order mode: no context menu, the line under the buttons says why](docs/images/reorder_edit_refused.png)
![The plan panel close up: the line under the buttons](docs/images/panel_reorder_edit_refused.png)

The build menu's **Undo** takes a whole move back in one press and **Redo** brings it again, until **Confirm module changes**.

![Undo: both modules back at 55 and 58, still selected](docs/images/reorder_undo.png)
![The plan panel close up: both modules back at 55 and 58](docs/images/panel_reorder_undo.png)

The build menu keeps only its last 100 changes, two for each moved module. A reorder past them, as **Move to first** of both Claytronics Productions here, is undone or redone by moving its modules again: the line under the buttons says how many modules that moves, **Yes** moves them, **No** leaves the order as it is.

![Undo after Move to first: the line under the buttons offers to move 34 modules again](docs/images/reorder_undo_again.png)
![The plan panel close up: the offer with Yes and No under Done](docs/images/panel_reorder_undo_again.png)

A new order needs the same wares as the old one. Here both Claytronics Productions move one place up and the order is confirmed: **Resources needed to complete changes** under **Build Resources** lists the same wares and amounts before and after.

![Before: the two Claytronics Productions near the end of the list, the resources needed](docs/images/panel_reorder_resources_before.png)![After Move up and Confirm module changes: each one place up, the same resources needed](docs/images/panel_reorder_resources_after.png)

## Options

The **Station Build Order** page in **Extension Options** holds:

- **Keep gaps between selected modules** (on by default): selected modules move as one set and keep the gaps between them; a move the whole set cannot make is not available. Off: the gaps close up when the outermost module reaches the top or the bottom of the order, and **Move to first**, **Move to last** and **Move to...** put the modules together.
- The debug level for the game log: **None**, **Debug** (one line per reorder) or **Trace** (one line per module moved).

![The Station Build Order page in Extension Options](docs/images/options_page.png)

## Videos

- [Intro video](https://www.youtube.com/watch?v=tk-uqcZ621U)

## Credits

- Author: Chem O`Dun, on [Nexus Mods](https://next.nexusmods.com/profile/ChemODun/mods?gameId=2659) and [Steam Workshop](https://steamcommunity.com/id/chemodun/myworkshopfiles/?appid=392160)
- *"X4: Foundations"* is a trademark of [Egosoft](https://www.egosoft.com).

## Acknowledgements

- [EGOSOFT](https://www.egosoft.com) - for the X series.
- [SirNukes](https://next.nexusmods.com/profile/sirnukes?gameId=2659) - for the Mod Support APIs that power the UI hooks.

## Changelog

### [1.01] - 2026-12-22

- **Added**
  - **Move to...**: move the selected modules straight to a module clicked in the list.

### [1.00] - 2026-12-19

- **Added**
  - Initial public version

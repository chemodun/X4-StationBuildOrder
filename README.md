# Station Build Order

Change the order in which a station builds its planned modules, right in the build menu. Only the order changes: every module keeps its place, connections, loadout and resources.

## Features

- **Build order list**: a new **Build order** section in the plan panel of the build menu lists the modules the station has yet to build, numbered in the order the builder takes them, the module under construction first.
- **Move up, Move down, Move to first, Move to last**: select one module, or several with **Ctrl** or **Shift**, and move them together; selected modules keep their order among themselves and stay selected after the move.
- **The plan stays the same**: the moved modules keep their positions, rotations, weapons, turrets and shields, and the station needs exactly the same wares and money as before.
- **Checked after every reorder**: when anything but the order came out different, the moves are undone and a line under the buttons says why.
- **Any plan**: modules of a plan loaded from a file or made by a script move as well, also where the build editor would not let you place them by hand today.
- **Undo and Redo**: the build menu's **Undo** takes a whole reorder back in one press, **Redo** brings it again.
- **Vanilla confirm**: nothing reaches the station until **Confirm module changes** is pressed; **Cancel module changes** and closing the menu discard the new order as they discard any other change.
- Works for a station under construction, a station being extended and a plan that is not confirmed yet.

## Limitations

- Only modules that are not built yet can be moved. A module under construction is shown, but it is built first whatever the list says.
- A reorder takes about two frames per module that has to change place, so moving one module to the first place of a long list takes a moment; the progress shows under the buttons.
- Fixed parts of a plan show greyed and keep their place in the build order: no module can move in front of them, and the modules before them can only move to the last places. A reorder that would need one says so by name and changes nothing.
- A module that comes to be built before the module it was attached to stays at its place, but unattached in the plan; the module it was attached to attaches to another neighbour where it can.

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

You can download the latest version via Steam client - [Station Build Order](https://steamcommunity.com/sharedfiles/filedetails/?id=)
Or you can do it via the Nexus Mods - [Station Build Order](https://www.nexusmods.com/x4foundations/mods/)

## Save state

**No** (removing the extension does not break saves).

## Usage

Open the build menu of a station (**Station Configuration**). The plan panel on the right gets a **Build order** section under the module groups, with the number of modules the station has yet to build. Its **+** / **-** button expands and collapses it.

1. Select the modules to move: a click selects one, **Ctrl**+click adds or removes one, **Shift**+click selects a range.
2. Press **Move up** or **Move down** to move each of them one place, or **Move to first** or **Move to last** to move them all to the top or to the bottom of the list.
3. Press **Confirm module changes** to keep the new order.

The station builds the list from the top down. Selecting a row selects its module in the build view, as the other rows of the plan panel do. After a move the selection follows the moved modules.

## Options

The **Station Build Order** page in **Extension Options** holds the debug level for the game log: **None**, **Debug** (one line per reorder) or **Trace** (one line per module moved).

## Credits

- Author: Chem O`Dun, on [Nexus Mods](https://next.nexusmods.com/profile/ChemODun/mods?gameId=2659) and [Steam Workshop](https://steamcommunity.com/id/chemodun/myworkshopfiles/?appid=392160)
- *"X4: Foundations"* is a trademark of [Egosoft](https://www.egosoft.com).

## Acknowledgements

- [EGOSOFT](https://www.egosoft.com) - for the X series.
- [SirNukes](https://next.nexusmods.com/profile/sirnukes?gameId=2659) - for the Mod Support APIs that power the UI hooks.

## Changelog

### [1.00] - 2026-12-??

- **Added**
  - Initial public version

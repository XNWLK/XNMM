# XNMM

**One minimap button for all the others.** XNMM gathers the minimap buttons your addons make into a small dropdown
that opens from a single XNMM button, so your minimap isn't ringed with icons. Built for WoW: Forever (interface
16001).

## Install

Download `XNMM-x.y.zip` from the newest entry on the [Releases page](https://github.com/XNWLK/XNMM/releases), unzip it into
`World of Warcraft\_forever_\Interface\AddOns`, so that there is a folder `AddOns\XNMM`, restart the game
and tick **XNMM** in the AddOns list.

## Use

- **Left-click** the XNMM button: the dropdown with your addon buttons. They work exactly as before (left-click,
  right-click, tooltips).
- The dropdown closes when the mouse leaves it for a moment, or with Escape. It stays open while a right-click
  menu from one of its buttons is open.
- Buttons set to show only when the mouse is over the minimap are always visible in the dropdown.
- **Right-click:** look for buttons that appeared late.
- **Drag** the XNMM button to move it around the minimap.

Blizzard's own buttons (clock, calendar, tracking, mail, addon compartment) stay on the minimap. Map pins (quest
objectives, notes) are left alone too. Buttons an addon hides with its own setting stay hidden.

## Commands

| | |
|---|---|
| `/xnmm` | open or close the dropdown |
| `/xnmm list` | which buttons are in the dropdown, and which were left on the minimap and why |
| `/xnmm ignore <name>` | put a button back on the minimap (run it again to undo) |
| `/xnmm add <name>` | collect a button XNMM missed (names from `/xnmm list`) |
| `/xnmm cols <n>` | buttons per row (5) |
| `/xnmm stay` | keep the dropdown open until you click XNMM again |
| `/xnmm lock` | lock the XNMM button in place |
| `/xnmm reset` | back to the defaults |

Settings are saved per account (`XNMMDB`).

## License

Copyright (c) 2026 XNWLK. This project is free software under the GNU General Public License, version 3 (GPL-3.0): you may
use, change and share it, and a version you share must come under the same license, with its source code. The full text
is in [LICENSE](LICENSE). It comes without any warranty.

Made by Xn for WoW: Forever.

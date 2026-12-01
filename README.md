# awesome config

Extra bindings:

- `Mod+R` dmenu run
- `Mod+O` jump to window by name
- `Mod+Up` / `Mod+Down` volume
- `Mod+D` move window under mouse
- `Mod+T` toggle on top
- Right-click a window in the tasklist for its menu: minimize, on top, floating, move to desktop

![Window menu](screenshots/window-menu.png)

All extra bindings are docsumented in `Mod+S`

## Window switcher

`Mod+O` lists every window grouped by desktop. Type to filter, Enter to jump. Tab stacks are marked with a bar on the left, with a dot on the front tab. Terminals also show the command running in them, and you can search by it.

![Window switcher](screenshots/switcher.png)

## Tabs

Windows can be stacked into tabs to combine many windows into one virtual window.

![Tab stack](screenshots/tabs.png)

- `Mod+G`, keep holding `Mod`, click windows to pull them into the focused window's stack (outlined in green), release `Mod` when done
- `Mod+Shift+Enter` open a terminal as a new tab on the focused window
- `Mod+[` / `Mod+]` previous / next tab
- `Mod+Shift+G` detach focused window from its stack
- Click or scroll the tab bar to switch tabs
- Drag the current tab to move the stack
- `Mod`+drag a tab to pull it out
- Middle-click a tab to detach it

In group mode the window under the mouse is outlined in green:

![Group mode](screenshots/group-mode.png)

## Desktops

Beyond the numbered tags, you can create named spillover desktops on demand. They stay out of the taglist and are reached from the `▾ N` button in the bar.

- `Mod+P` pick a desktop to go to, typing a name that doesn't exist creates it. On a spillover desktop the list also offers to close it
- `Mod+Shift+P` move the focused window to a desktop and follow it
- Click the `▾ N` button to list the spillover desktops, right-click an empty one to close it
- Right-click the desktop and pick "new desktop…" to open the same picker. On a spillover desktop this menu also has "close desktop"

![Desktop picker](screenshots/desktop-picker.png)

![Creating a desktop](screenshots/desktop-picker-create.png)

![Spillover dropdown](screenshots/dropdown.png)

![Desktop menu](screenshots/desktop-menu.png)

## Testing

`test/run.sh` runs the scenarios in `test/scenarios/` against this config in a nested awesome on a virtual display, so the running session isn't affected. Screenshots and logs go to `test/out/`.

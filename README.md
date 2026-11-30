# awesome config

Extra bindings:

- `Mod+R` dmenu run
- `Mod+O` jump to window by name
- `Mod+Up` / `Mod+Down` volume
- `Mod+D` move window under mouse
- `Mod+T` toggle on top
- Right-click a window in the tasklist for its menu: minimize, on top, floating, move to desktop

All extra bindings are docsumented in `Mod+S`

## Tabs

Windows can be stacked into tabs to combine many windows into one virtual window.

- `Mod+G`, keep holding `Mod`, click windows to pull them into the focused window's stack (outlined in green), release `Mod` when done
- `Mod+Shift+Enter` open a terminal as a new tab on the focused window
- `Mod+[` / `Mod+]` previous / next tab
- `Mod+Shift+G` detach focused window from its stack
- Click or scroll the tab bar to switch tabs
- Drag the current tab to move the stack
- `Mod`+drag a tab to pull it out
- Middle-click a tab to detach it


## Desktops

Named project desktops can be created on demand, alongside the numbered tags. They live on the primary monitor only. The taglist only shows a project desktop while it's selected. Their names survive `awesome.restart()`.

- `Mod+P` pick a desktop to go to, typing a name that doesn't exist creates it. On a project desktop the list also offers to close it
- `Mod+Shift+P` move the focused window to a desktop and follow it
- Click the `▾ N` button in the bar to list the project desktops, right-click an empty one in the list to close it
- Right-click the desktop and pick "new desktop…" to name a new one

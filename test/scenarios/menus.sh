# Menus and the keyboard: hover focus, focus changes, stacking with the
# switcher, width fitting.

M='MENU'
OPEN='package.loaded["leaf.switcher"].is_open()'

window "left"
window "right"
lua "client.focus = $(by_name left)
$M = require('awful').menu({ items = { { 'one', 'true' }, { 'a much longer menu label than the others', 'true' } } })
return 'ok'" >/dev/null

lua "$M:show({ coords = { x = 300, y = 300 } }) return 'ok'" >/dev/null
settle
expect "menus widen to fit their longest label" "local tb = require('wibox').widget.textbox('a much longer menu label than the others')
return tostring($M.wibox.width > tb:get_preferred_size(screen[1]))" "true"

expect "hovering a window doesn't take focus from an open menu" "$(by_name right):emit_signal('mouse::enter')
return client.focus.name .. ' ' .. tostring($M.wibox.visible)" "left true"

window "newcomer"
settle
expect "a new window taking focus closes the menu" "return tostring($M.wibox.visible) .. ' ' .. tostring(keygrabber.isrunning())" "false false"

expect "hover focus works again once nothing is open" "$(by_name right):emit_signal('mouse::enter')
return client.focus.name" "right"

lua 'package.loaded["leaf.switcher"].show() return "ok"' >/dev/null
settle
lua "$M:show({ coords = { x = 300, y = 300 } }) return 'ok'" >/dev/null
settle
expect "opening a menu closes the switcher" "return tostring($OPEN) .. ' ' .. tostring($M.wibox.visible)" "false true"
lua "$M:hide() return 'ok'" >/dev/null
settle
expect "nothing left holding the keyboard" "return tostring(keygrabber.isrunning()) .. ' ' .. tostring(package.loaded['leaf.focus_border'].held())" "false false"

# The "new desktop…" item opens the desktop picker from inside a menu; the
# menu then hides, and the picker must keep the keyboard.
lua "NEWMENU = require('awful').menu({ items = { { 'new desktop…', function() package.loaded['leaf.desktop_picker'].go.show() end } } })
NEWMENU:show({ coords = { x = 300, y = 300 } })
NEWMENU:exec(1)
return 'ok'" >/dev/null
settle
expect "a picker opened from a menu item stays open after the menu hides" "return tostring(NEWMENU.wibox.visible) .. ' ' .. tostring(package.loaded['leaf.desktop_picker'].go.is_open()) .. ' ' .. tostring(keygrabber.isrunning()) .. ' ' .. tostring(package.loaded['leaf.focus_border'].held())" "false true true true"
key Escape
settle
expect "and releases everything when closed" "return tostring(keygrabber.isrunning()) .. ' ' .. tostring(package.loaded['leaf.focus_border'].held())" "false false"

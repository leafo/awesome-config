# Mod+o window switcher: filtering, picking, closing, tab stacks, errors.

S='package.loaded["leaf.switcher"]'
OPEN='package.loaded["leaf.switcher"].is_open()'
HELD='package.loaded["leaf.focus_border"].held()'

window "alpha web"
window "beta notes"
window "gamma shell"
window "delta logs"
lua "local s = screen[1]
$(by_name 'alpha web'):move_to_tag(s.tags[1])
$(by_name 'beta notes'):move_to_tag(s.tags[2])
$(by_name 'gamma shell'):move_to_tag(s.tags[2])
$(by_name 'delta logs'):move_to_tag(s.tags[2])
package.loaded['leaf.tabs'].pull($(by_name 'gamma shell'), $(by_name 'delta logs'))
s.tags[1]:view_only()
client.focus = $(by_name 'alpha web')
return 'ok'" >/dev/null

lua "$S.show() return 'ok'" >/dev/null
settle
expect "opens and grabs the keyboard" "return tostring($OPEN) .. ' ' .. tostring(keygrabber.isrunning())" "true true"
shot open

type_text "beta"
settle
shot filtered
key Return
settle
expect "typing then Enter jumps to the match" "return client.focus.name .. ' on ' .. client.focus.first_tag.name" "beta notes on dev"
expect "closes and releases the keyboard" "return tostring($OPEN) .. ' ' .. tostring(keygrabber.isrunning()) .. ' ' .. tostring($HELD)" "false false false"

lua "$S.show() return 'ok'" >/dev/null
settle
type_text "gamma"
settle
key Return
settle
expect "picking a background tab brings it to the front" "local c = $(by_name 'gamma shell') return tostring(c.hidden) .. ' ' .. tostring(client.focus == c)" "false true"

lua "$S.show() return 'ok'" >/dev/null
settle
key Escape
settle
expect "Escape closes without jumping" "return tostring($OPEN) .. ' ' .. client.focus.name" "false gamma shell"

# Mod+Shift+o lists only the current desktop.
lua "$S.show({ current = true }) return 'ok'" >/dev/null
settle
shot current_desktop
type_text "alpha"
settle
key Return
settle
expect "current-desktop mode leaves out other desktops" "return tostring($OPEN) .. ' ' .. client.focus.name" "false gamma shell"
lua "$S.show({ current = true }) return 'ok'" >/dev/null
settle
type_text "beta"
settle
key Return
settle
expect "current-desktop mode picks a window on this desktop" "return client.focus.name" "beta notes"
lua "$(by_name 'gamma shell'):jump_to() return 'ok'" >/dev/null
settle

lua "$S.show() return 'ok'" >/dev/null
settle
lua "$(by_name 'alpha web'):kill() return 'ok'" >/dev/null
settle 0.5
type_text "alpha"
settle
key Return
settle
expect "a window closed while open can't be picked" "return tostring($OPEN) .. ' ' .. client.focus.name" "false gamma shell"

lua "$S.show() return 'ok'" >/dev/null
settle
lua "local g = $(by_name 'gamma shell'):geometry()
root.fake_input('motion_notify', false, g.x + 5, g.y + g.height - 5)
root.fake_input('button_press', 1); root.fake_input('button_release', 1)
return 'ok'" >/dev/null
settle
expect "clicking outside closes it" "return tostring($OPEN) .. ' ' .. tostring(keygrabber.isrunning())" "false false"

expect "an error while opening leaves nothing held" "local tabs = package.loaded['leaf.tabs']
local real = tabs.stack
local run = require('awful').keygrabber.run
tabs.stack = function() tabs.stack = real; error('boom') end
local ok = pcall($S.show)
return tostring(ok) .. ' ' .. tostring($HELD) .. ' ' .. tostring(keygrabber.isrunning()) .. ' ' .. tostring(require('awful').keygrabber.run == run)" "false false false true"

lua "$S.show() return 'ok'" >/dev/null
settle
expect "opens normally after an error" "return tostring($OPEN)" "true"
key Escape
settle

lua "screen[1].tags[1]:view_only() return 'ok'" >/dev/null
settle
lua "$S.show({ current = true }) return 'ok'" >/dev/null
settle
expect "current-desktop mode opens on an empty desktop" "return tostring($OPEN)" "true"
key Return
settle
expect "and Enter there just closes it" "return tostring($OPEN) .. ' ' .. tostring(keygrabber.isrunning())" "false false"
lua "$(by_name 'gamma shell'):jump_to() return 'ok'" >/dev/null
settle

# awesome 4.3's clienticon handler errors if any icon widget has no client;
# run.sh fails the scenario on errors in the log.
lua "for _, c in ipairs(client.get()) do c:emit_signal('property::icon') end return 'ok'" >/dev/null
settle
expect "icon changes after the switcher has been open don't error" "return 'ok'" "ok"

# Terminals show what's running in their foreground, and it's searchable.
if command -v alacritty >/dev/null; then
    alacritty --title idle-term -e bash --norc --noprofile -i >/dev/null 2>&1 &
    alacritty --title busy-term -e bash --norc --noprofile -i >/dev/null 2>&1 &
    wait_until "by_name('idle-term') ~= nil and by_name('busy-term') ~= nil"
    lua "local c = $(by_name busy-term) c:jump_to() return 'ok'" >/dev/null
    settle 0.5
    type_text "sleep 300"
    key Return
    settle 1
    lua "$(by_name idle-term):jump_to() return 'ok'" >/dev/null
    settle
    lua "$S.show() return 'ok'" >/dev/null
    settle
    shot terminals
    type_text "sleep"
    settle
    key Return
    settle
    expect "a terminal is found by the command running in it" "return client.focus.name" "busy-term"

    # A program started directly with -e owns the terminal itself.
    alacritty --title direct-term -e sleep 301 >/dev/null 2>&1 &
    wait_until "by_name('direct-term') ~= nil"
    lua "$(by_name idle-term):jump_to() return 'ok'" >/dev/null
    settle
    lua "$S.show() return 'ok'" >/dev/null
    settle
    type_text "301"
    settle
    shot terminals-direct
    key Return
    settle
    expect "a program started with -e shows as the command" "return client.focus.name" "direct-term"

    # The display cuts commands at 40 characters; search uses all of it.
    alacritty --title long-term -e sleep 1000 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 7777 >/dev/null 2>&1 &
    wait_until "by_name('long-term') ~= nil"
    lua "$(by_name idle-term):jump_to() return 'ok'" >/dev/null
    settle
    lua "$S.show() return 'ok'" >/dev/null
    settle
    type_text "7777"
    settle
    shot terminals-long
    key Return
    settle
    expect "the end of a long command is still searchable" "return client.focus.name" "long-term"
else
    echo "  skip  terminal checks (no alacritty)"
fi

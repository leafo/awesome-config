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

# awesome 4.3's clienticon handler errors if any icon widget has no client;
# run.sh fails the scenario on errors in the log.
lua "for _, c in ipairs(client.get()) do c:emit_signal('property::icon') end return 'ok'" >/dev/null
settle
expect "icon changes after the switcher has been open don't error" "return 'ok'" "ok"

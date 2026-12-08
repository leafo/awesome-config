# Spillover desktops: creating, layouts, closing, monitors, restarts.

D='package.loaded["leaf.desktops"]'
TAGS='(function() local n = {} for _, t in ipairs(screen[1].tags) do table.insert(n, t.name .. "=" .. t.layout.name) end return table.concat(n, " ") end)()'

window "worker"

expect "a new desktop inherits the visible layout" "local awful = require('awful')
screen[1].tags[1].layout = awful.layout.suit.max
screen[1].tags[1]:view_only()
local t = $D.go('proj')
return t.name .. '=' .. t.layout.name" "proj=max"

lua "local t = $D.go('proj'); $(by_name 'worker'):move_to_tag(t); return 'ok'" >/dev/null
lua "$D.go('empty') return 'ok'" >/dev/null
lua "$D.go('proj').layout = require('awful').layout.suit.tile.bottom return 'ok'" >/dev/null

expect "closing a non-visible desktop doesn't switch away" "local empty = $D.go('empty')
$D.go('proj')
$D.close(empty)
return screen[1].selected_tag.name" "proj"

lua 'awesome.restart()' >/dev/null 2>&1
sleep 1
wait_for_awesome
settle
expect "desktops and layouts survive a restart" "return $TAGS" "www=max dev=tile term=tile music=tile float=floating proj=tilebottom"
expect "windows come back on their desktop" "return $(by_name 'worker').first_tag.name" "proj"

expect "desktops are rescued when their screen is unplugged" "local s2 = screen.fake_add(1600, 0, 800, 600)
local proj
for _, t in ipairs(screen[1].tags) do if t.name == 'proj' then proj = t end end
proj.screen = s2
s2:fake_remove()
return 'ok'" "ok"
settle
expect "...with their windows on the remaining screen" "local c = $(by_name 'worker') return c.first_tag.name .. ' screen ' .. c.screen.index .. ' of ' .. screen.count()" "proj screen 1 of 1"

# The taglist keeps the last used spillover desktop so it's easy to go back.
SHOWN='(function() local n = {} for _, t in ipairs(screen[1].tags) do if package.loaded["leaf.desktops"].taglist_filter(t) then table.insert(n, t.name) end end return table.concat(n, " ") end)()'
lua "$D.go('first') screen[1].tags[2]:view_only() return 'ok'" >/dev/null
expect "the last used spillover desktop stays in the taglist" "return $SHOWN" "www dev term music float first"
lua "$D.go('second') screen[1].tags[2]:view_only() return 'ok'" >/dev/null
expect "using another one replaces it" "return $SHOWN" "www dev term music float second"
lua "$D.close($D.go('second')) return 'ok'" >/dev/null
expect "closing it leaves only the standard desktops" "return $SHOWN" "www dev term music float"
lua "$D.go('first') $D.go('second') return 'ok'" >/dev/null
lua "$D.close($D.go('second')) return 'ok'" >/dev/null
expect "closing one reached from another doesn't bring that one back" "return $SHOWN" "www dev term music float"
lua "$D.go('third') screen[1].tags[2]:view_only() return 'ok'" >/dev/null
expect "go_visible goes to the spillover desktop in the taglist" "$D.go_visible() return screen[1].selected_tag.name" "third"
lua "$D.close($D.go('third')) return 'ok'" >/dev/null
expect "go_visible does nothing once it's closed" "screen[1].tags[2]:view_only() $D.go_visible() return screen[1].selected_tag.name" "dev"

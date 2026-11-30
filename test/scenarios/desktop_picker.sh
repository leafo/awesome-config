# Mod+p / Mod+Shift+p desktop pickers.

P='package.loaded["leaf.desktop_picker"]'
CURRENT='screen[1].selected_tag.name'

window "worker"
lua "client.focus = $(by_name worker) return 'ok'" >/dev/null

lua "$P.go.show() return 'ok'" >/dev/null
settle
shot open
type_text "mus"
settle
key Return
settle
expect "typing part of a name then Enter goes there" "return $CURRENT" "music"

lua "$P.go.show() return 'ok'" >/dev/null
settle
type_text "scratch"
settle
shot create
key Return
settle
expect "a new name creates the desktop" "return $CURRENT" "scratch"

lua "$P.go.show() return 'ok'" >/dev/null
settle
type_text "close"
settle
shot close
key Return
settle
expect "typing close removes the current spillover desktop" "local n = {} for _, t in ipairs(screen[1].tags) do table.insert(n, t.name) end return table.concat(n, ' ')" "www dev term music float"

lua "screen[1].tags[1]:view_only() client.focus = $(by_name worker) return 'ok'" >/dev/null
lua "$P.move.show() return 'ok'" >/dev/null
settle
shot move
type_text "ter"
settle
key Return
settle
expect "move sends the window there and follows it" "local c = $(by_name worker) return c.first_tag.name .. ' ' .. $CURRENT .. ' ' .. tostring(client.focus == c)" "term term true"

lua "$P.go.show() return 'ok'" >/dev/null
settle
key Escape
settle
expect "Escape closes without switching" "return tostring($P.go.is_open()) .. ' ' .. $CURRENT .. ' ' .. tostring(keygrabber.isrunning())" "false term false"

lua "client.focus = nil return 'ok'" >/dev/null
lua "$P.move.show() return 'ok'" >/dev/null
expect "move does nothing without a focused window" "return tostring($P.move.is_open())" "false"

lua "screen[1].tags[1]:view_only() return 'ok'" >/dev/null
lua "$P.go.show() return 'ok'" >/dev/null
settle
type_text "Music"
settle
key Return
settle
expect "a name differing only in case goes to the existing desktop" "local n = 0 for _, t in ipairs(screen[1].tags) do if t.name:lower() == 'music' then n = n + 1 end end return $CURRENT .. ' ' .. n" "music 1"

window "doomed"
lua "screen[1].tags[1]:view_only() client.focus = $(by_name doomed) return 'ok'" >/dev/null
lua "$P.move.show() return 'ok'" >/dev/null
settle
lua "$(by_name doomed):kill() return 'ok'" >/dev/null
settle 0.5
type_text "brandnew"
settle
key Return
settle
expect "moving a window that closed meanwhile does nothing" "local n = {} for _, t in ipairs(screen[1].tags) do table.insert(n, t.name) end return $CURRENT .. ' | ' .. table.concat(n, ' ')" "www | www dev term music float"

# xmessage can't set a UTF-8 title; GTK windows can. A prompt with broken
# UTF-8 markup logs an error, which fails the scenario.
LONG="this title is long enough to cut!: 日本語のタイトル テスト"
zenity --info --title "$LONG" --text x >/dev/null 2>&1 &
wait_until "by_name('$LONG') ~= nil"
lua "client.focus = by_name('$LONG') return 'ok'" >/dev/null
lua "$P.move.show() return 'ok'" >/dev/null
settle
shot long-title
key Escape
settle

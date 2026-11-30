# Helpers for scenario scripts, sourced by test/run.sh with the nested
# awesome already running.

failures=0

# Evaluate Lua in the nested awesome and print the returned value. Strings
# come back from awesome-client as `   string "..."`; that wrapper is removed.
lua() {
    awesome-client "$1" 2>&1 | sed -e '1s/^ *string "//' -e '1s/^ *//' -e '$s/"$//'
}

wait_for_awesome() {
    local i
    for i in $(seq 50); do
        if [ "$(lua 'return "up"')" = "up" ]; then
            lua 'function by_name(name)
                for _, c in ipairs(client.get()) do
                    if c.name == name then return c end
                end
            end
            return "ok"' >/dev/null
            return 0
        fi
        sleep 0.1
    done
    echo "nested awesome did not start (see test/out/$TEST_NAME.log)"
    exit 1
}

# Poll until the Lua expression returns the string "true".
wait_until() {
    local expr=$1 i
    for i in $(seq 50); do
        [ "$(lua "return tostring($expr)")" = "true" ] && return 0
        sleep 0.1
    done
    echo "  timed out waiting for: $expr"
    failures=$((failures + 1))
    return 1
}

# Compare what a Lua chunk returns against the expected string.
expect() {
    local label=$1 expr=$2 want=$3 got
    got=$(lua "$expr")
    if [ "$got" = "$want" ]; then
        echo "  ok    $label"
    else
        echo "  FAIL  $label"
        echo "        want: $want"
        echo "        got:  $got"
        failures=$((failures + 1))
    fi
}

# Open a window titled $1 and wait until awesome manages it.
window() {
    xmessage -title "$1" "$1" >/dev/null 2>&1 &
    wait_until "by_name('$1') ~= nil"
}

key() {
    lua "root.fake_input('key_press', '$1'); root.fake_input('key_release', '$1'); return 'ok'" >/dev/null
}

type_text() {
    local i
    for ((i = 0; i < ${#1}; i++)); do
        local ch=${1:i:1}
        [ "$ch" = " " ] && ch=space
        key "$ch"
    done
}

click() {
    lua "root.fake_input('motion_notify', false, $1, $2); root.fake_input('button_press', 1); root.fake_input('button_release', 1); return 'ok'" >/dev/null
}

# Fake input is processed asynchronously; give awesome a moment to catch up.
settle() {
    sleep "${1:-0.3}"
}

shot() {
    if command -v import >/dev/null; then
        import -window root "$TEST_OUT/$TEST_NAME-$1.png"
    fi
}

# Lua snippet: the client with the given title. A plain call rather than an
# inline function, since a line starting with "(" would be read as a call on
# the line before it.
by_name() {
    echo "by_name('$1')"
}

finish() {
    if [ "$failures" -ne 0 ]; then
        echo "  $failures failed"
        exit 1
    fi
}

#!/bin/bash
# Run scenarios against this config in a nested awesome on a virtual X display
# with its own D-Bus session, so the running session is never touched.
#
#   test/run.sh                         every scenario
#   test/run.sh test/scenarios/foo.sh   just these
#
# Needs Xvfb, dbus-run-session, awesome-client and xmessage; zenity and
# alacritty for the checks that use them (skipped when missing); ImageMagick's
# `import` for screenshots. Screenshots and the nested awesome's log go to
# test/out/.

set -u

ROOT=$(cd "$(dirname "$0")/.." && pwd)
OUT="$ROOT/test/out"

# awesome-client talks to whichever awesome owns the session bus name, so the
# nested one needs a bus of its own.
if [ -z "${NESTED_BUS:-}" ]; then
    NESTED_BUS=1 exec dbus-run-session -- "$0" "$@"
fi

mkdir -p "$OUT"

scenarios=("$@")
if [ ${#scenarios[@]} -eq 0 ]; then
    scenarios=("$ROOT"/test/scenarios/*.sh)
fi

free_display() {
    local n
    for n in $(seq 90 130); do
        if [ ! -e "/tmp/.X11-unix/X$n" ] && [ ! -e "/tmp/.X$n-lock" ]; then
            echo ":$n"
            return
        fi
    done
    echo "no free X display" >&2
    exit 1
}

status=0
for scenario in "${scenarios[@]}"; do
    name=$(basename "$scenario" .sh)
    export DISPLAY
    DISPLAY=$(free_display)
    export TEST_OUT="$OUT" TEST_NAME="$name"

    Xvfb "$DISPLAY" -screen 0 1600x900x24 >/dev/null 2>&1 &
    xvfb_pid=$!
    for _ in $(seq 50); do
        [ -e "/tmp/.X11-unix/X${DISPLAY#:}" ] && break
        sleep 0.1
    done

    awesome -c "$ROOT/rc.lua" --search "$ROOT" >"$OUT/$name.log" 2>&1 &
    awesome_pid=$!

    echo "== $name"
    (
        # shellcheck source=lib.sh
        . "$ROOT/test/lib.sh"
        wait_for_awesome
        # shellcheck disable=SC1090
        . "$scenario"
        finish
    )
    result=$?
    [ $result -ne 0 ] && status=1

    kill "$awesome_pid" 2>/dev/null
    pkill -P $$ xmessage 2>/dev/null
    kill "$xvfb_pid" 2>/dev/null
    wait 2>/dev/null

    # The X server going away at the end always logs this; anything else is
    # a real error from the config. -a because an error about bad UTF-8 can
    # make grep treat the log as binary and print nothing.
    errors=$(grep -ai "error\|traceback" "$OUT/$name.log" | grep -av "a_xcb_io_cb")
    if [ -n "$errors" ]; then
        echo "awesome logged errors (see test/out/$name.log):"
        echo "$errors" | head -10
        status=1
    fi
done

exit $status

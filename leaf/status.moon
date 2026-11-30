
textbox = require "wibox.widget.textbox"
awful = require "awful"
gears = require "gears"
naughty = require "naughty"

local selfwatch_text, battery_text

make_selfwatch_textbox = (timeout=60) ->
  return selfwatch_text if selfwatch_text

  w = textbox!

  check_running = (fn) ->
    awful.spawn.easy_async "pidof selfwatch", (stdout, stderr, reason, code) ->
      fn code == 0

  get_status = (fn) ->
    awful.spawn.easy_async "selfwatch status", (stdout, stderr, reason, code) ->
      fn stdout

  t = with gears.timer(:timeout)
    \connect_signal "timeout", ->
      check_running (running) ->
        if running
          get_status (status) ->
            w\set_markup '<span color="#B7CE42">✓ ' .. status .. '</span> '
        else
          w\set_markup '<span color="#F00060">✕ SW</span> '

    \start!
    \emit_signal "timeout"

  w\connect_signal "button::press", ->
    t\emit_signal "timeout"

  selfwatch_text = w
  w

make_battery_textbox = (timeout=30) ->
  return battery_text if battery_text

  w = textbox!

  read_file = (path) ->
    f = io.open path
    return nil unless f
    contents = f\read "*a"
    f\close!
    contents and contents\match "[^%s]+"

  base = "/sys/class/power_supply/BATT"

  refresh_battery = ->
    capacity = tonumber read_file "#{base}/capacity"
    status = read_file "#{base}/status"

    unless capacity
      w\set_markup ""
      return

    color = if capacity <= 15
      "#F00060"
    elseif capacity <= 30
      "#E8D33A"
    else
      "#B7CE42"

    icon = if status == "Charging" then "+" else ""
    w\set_markup "<span color='#{color}'>#{icon}#{capacity}%</span> "

  with gears.timer(:timeout)
    \connect_signal "timeout", refresh_battery
    \start!
    \emit_signal "timeout"

  battery_text = w
  w

{ :make_selfwatch_textbox, :make_battery_textbox }

local textbox = require("wibox.widget.textbox")
local awful = require("awful")
local gears = require("gears")
local naughty = require("naughty")
local selfwatch_text, battery_text
local make_selfwatch_textbox
make_selfwatch_textbox = function(timeout)
  if timeout == nil then
    timeout = 60
  end
  if selfwatch_text then
    return selfwatch_text
  end
  local w = textbox()
  local check_running
  check_running = function(fn)
    return awful.spawn.easy_async("pidof selfwatch", function(stdout, stderr, reason, code)
      return fn(code == 0)
    end)
  end
  local get_status
  get_status = function(fn)
    return awful.spawn.easy_async("selfwatch status", function(stdout, stderr, reason, code)
      return fn(stdout)
    end)
  end
  local t
  do
    local _with_0 = gears.timer({
      timeout = timeout
    })
    _with_0:connect_signal("timeout", function()
      return check_running(function(running)
        if running then
          return get_status(function(status)
            return w:set_markup('<span color="#B7CE42">✓ ' .. status .. '</span> ')
          end)
        else
          return w:set_markup('<span color="#F00060">✕ SW</span> ')
        end
      end)
    end)
    _with_0:start()
    _with_0:emit_signal("timeout")
    t = _with_0
  end
  w:connect_signal("button::press", function()
    return t:emit_signal("timeout")
  end)
  selfwatch_text = w
  return w
end
local make_battery_textbox
make_battery_textbox = function(timeout)
  if timeout == nil then
    timeout = 30
  end
  if battery_text then
    return battery_text
  end
  local w = textbox()
  local read_file
  read_file = function(path)
    local f = io.open(path)
    if not (f) then
      return nil
    end
    local contents = f:read("*a")
    f:close()
    return contents and contents:match("[^%s]+")
  end
  local base = "/sys/class/power_supply/BATT"
  local refresh_battery
  refresh_battery = function()
    local capacity = tonumber(read_file(tostring(base) .. "/capacity"))
    local status = read_file(tostring(base) .. "/status")
    if not (capacity) then
      w:set_markup("")
      return 
    end
    local color
    if capacity <= 15 then
      color = "#F00060"
    elseif capacity <= 30 then
      color = "#E8D33A"
    else
      color = "#B7CE42"
    end
    local icon
    if status == "Charging" then
      icon = "+"
    else
      icon = ""
    end
    return w:set_markup("<span color='" .. tostring(color) .. "'>" .. tostring(icon) .. tostring(capacity) .. "%</span> ")
  end
  do
    local _with_0 = gears.timer({
      timeout = timeout
    })
    _with_0:connect_signal("timeout", refresh_battery)
    _with_0:start()
    _with_0:emit_signal("timeout")
  end
  battery_text = w
  return w
end
return {
  make_selfwatch_textbox = make_selfwatch_textbox,
  make_battery_textbox = make_battery_textbox
}

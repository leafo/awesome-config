-- Run dmenu over a list of lines from Lua.

local awful = require("awful")

local dmenu = {}

-- Set from rc.lua so every picker shares the same look.
dmenu.command = "dmenu -i"

-- Show `items` with `prompt`, calling `cb` with the chosen line. Typed text
-- that matches no item is passed through as is.
function dmenu.pick(prompt, items, cb)
    local quoted = {}
    for _, item in ipairs(items) do
        table.insert(quoted, "'" .. item:gsub("'", "'\\''") .. "'")
    end
    local cmd = "printf '%s\\n' " .. table.concat(quoted, " ")
        .. " | " .. dmenu.command .. " -p '" .. prompt .. "'"
    awful.spawn.easy_async_with_shell(cmd, function(stdout)
        local choice = stdout:gsub("\n$", "")
        if choice ~= "" then cb(choice) end
    end)
end

return dmenu

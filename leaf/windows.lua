-- Jump to any window by picking it from a dmenu list.

local awful = require("awful")
local dmenu = require("leaf.dmenu")

local windows = {}

local function width(s)
    return utf8.len(s) or #s
end

local function pad(s, n)
    return s .. string.rep(" ", n - width(s))
end

-- Most recently focused first and the focused window last, so the top entry
-- is the previous window.
local function ordered_clients()
    local seen, list = {}, {}
    local function push(c)
        if seen[c] or not c.valid then return end
        if c.type == "desktop" or c.type == "dock" then return end
        seen[c] = true
        table.insert(list, c)
    end
    for _, c in ipairs(awful.client.focus.history.list) do
        if c ~= client.focus then push(c) end
    end
    for _, c in ipairs(client.get()) do
        if c ~= client.focus then push(c) end
    end
    if client.focus then push(client.focus) end
    return list
end

function windows.picker()
    local rows, desktop_w, class_w = {}, 0, 0
    for _, c in ipairs(ordered_clients()) do
        local t = c.first_tag
        local row = {
            client = c,
            desktop = c.sticky and "all" or (t and t.name or "-"),
            class = c.class or "?",
            title = (c.name or ""):gsub("[\r\n]", " "),
        }
        desktop_w = math.max(desktop_w, width(row.desktop))
        class_w = math.max(class_w, width(row.class))
        table.insert(rows, row)
    end

    local items, by_label = {}, {}
    for _, row in ipairs(rows) do
        local label = pad(row.desktop, desktop_w) .. "  "
            .. pad(row.class, class_w) .. "  " .. row.title
        -- dmenu hands back only the chosen line, so identical lines get a
        -- suffix to keep each one mapped to its own window.
        local base, n = label, 1
        while by_label[label] do
            n = n + 1
            label = base .. " (" .. n .. ")"
        end
        by_label[label] = row.client
        table.insert(items, label)
    end

    dmenu.pick("Window:", items, function(choice)
        local c = by_label[choice]
        -- jump_to switches desktop and screen, unminimizes, and emits
        -- request::activate, which leaf.tabs uses to bring a background tab
        -- to the front.
        if c and c.valid then
            c:jump_to()
        end
    end)
end

return windows

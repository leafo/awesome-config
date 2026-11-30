-- Jump to any window by picking it from a dmenu list.

local awful = require("awful")
local dmenu = require("leaf.dmenu")
local tabs = require("leaf.tabs")

local windows = {}

local function width(s)
    return utf8.len(s) or #s
end

local function pad(s, n)
    return s .. string.rep(" ", n - width(s))
end

local function listable(c)
    return c.valid and c.type ~= "desktop" and c.type ~= "dock"
end

-- Most recently focused first and the focused window last, so the top entry
-- is the previous window.
local function ordered_clients()
    local seen, list = {}, {}
    local function push(c)
        if seen[c] or not listable(c) then return end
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

-- Each entry is { client, marker }. Tab stacks are kept together in tab-bar
-- order at the position of their most recent member; the marker brackets the
-- stack and flags its front tab with "•".
local function entries()
    local list, done = {}, {}
    for _, c in ipairs(ordered_clients()) do
        if not done[c] then
            local members, front = tabs.stack(c)
            if members then
                local stacked = {}
                for _, m in ipairs(members) do
                    if listable(m) then table.insert(stacked, m) end
                end
                for i, m in ipairs(stacked) do
                    local bracket = i == 1 and "┌"
                        or i == #stacked and "└"
                        or "│"
                    table.insert(list, {
                        client = m,
                        marker = bracket .. (m == front and "•" or " "),
                    })
                    done[m] = true
                end
            else
                table.insert(list, { client = c, marker = "  " })
                done[c] = true
            end
        end
    end
    return list
end

function windows.picker()
    local rows, desktop_w, class_w = {}, 0, 0
    for _, e in ipairs(entries()) do
        local c = e.client
        local t = c.first_tag
        local row = {
            client = c,
            marker = e.marker,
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
            .. pad(row.class, class_w) .. "  " .. row.marker .. " " .. row.title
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

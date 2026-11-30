-- Named project desktops for awesome 4.3
--
-- Project desktops are extra tags created on demand, after the standard
-- ones. The taglist only shows a project desktop while it's selected; the
-- rest are listed in a dropdown. Their names are saved in an X property on
-- the root window so they survive `awesome.restart()`.
--
-- Project desktops live only on the primary screen. Its bar is the only one
-- with the dropdown, and switching to a desktop from another screen moves
-- focus to the primary.

local awful = require("awful")
local gears = require("gears")
local wibox = require("wibox")
local beautiful = require("beautiful")
local focus_border = require("leaf.focus_border")

local desktops = {}

local XPROP = "_LEAF_DESKTOPS"
awesome.register_xproperty(XPROP, "string")

local CLOSE_PREFIX = "✕ close "

local is_project = setmetatable({}, { __mode = "k" })
local config = {}
local more_widgets = {}

local function primary()
    return screen.primary or screen[1]
end

local function find(name)
    for _, t in ipairs(primary().tags) do
        if t.name == name then return t end
    end
end

local function projects()
    local list = {}
    for _, t in ipairs(primary().tags) do
        if is_project[t] then
            table.insert(list, t)
        end
    end
    return list
end

local function save()
    local names = {}
    for _, t in ipairs(projects()) do
        table.insert(names, t.name)
    end
    awesome.set_xproperty(XPROP, table.concat(names, "\n"))
end

local function update_more()
    local n = #projects()
    for _, w in ipairs(more_widgets) do
        w.label:set_text(" ▾ " .. n .. " ")
        w.widget.visible = n > 0 and w.screen == primary()
    end
end

local function add(name, layout)
    local t = awful.tag.add(name, {
        screen = primary(),
        layout = layout or awful.layout.layouts[1],
    })
    is_project[t] = true
    return t
end

-- Go to the desktop called `name`, creating a project desktop if needed.
function desktops.go(name)
    name = name and name:match("^%s*(.-)%s*$")
    if not name or name == "" then return end
    local t = find(name)
    if not t then
        -- New desktops inherit the layout of the one currently visible.
        local current = primary().selected_tag
        t = add(name, current and current.layout)
        save()
        update_more()
    end
    t:view_only()
    if awful.screen.focused() ~= primary() then
        awful.screen.focus(primary())
    end
    return t
end

-- Close project desktop `t`; its windows move to the fallback desktop.
function desktops.close(t)
    if not (t and is_project[t]) then return end
    local fallback = find(config.fallback) or primary().tags[1]
    local was_selected = t.selected
    if t:delete(fallback, true) then
        is_project[t] = nil
        if was_selected then
            fallback:view_only()
        end
        save()
        update_more()
    end
end

-- Taglist filter: standard desktops, plus a project desktop while selected.
function desktops.taglist_filter(t)
    return not is_project[t] or t.selected
end

-- Run dmenu over `items`, calling `cb` with the chosen line.
local function dmenu(prompt, items, cb)
    local quoted = {}
    for _, item in ipairs(items) do
        table.insert(quoted, "'" .. item:gsub("'", "'\\''") .. "'")
    end
    local cmd = "printf '%s\\n' " .. table.concat(quoted, " ")
        .. " | " .. config.dmenu .. " -p '" .. prompt .. "'"
    awful.spawn.easy_async_with_shell(cmd, function(stdout)
        local choice = stdout:gsub("\n$", "")
        if choice ~= "" then cb(choice) end
    end)
end

local function desktop_names()
    local names = {}
    for _, t in ipairs(primary().tags) do
        table.insert(names, t.name)
    end
    return names
end

-- All desktops, standard and project, in taglist order.
function desktops.list()
    return primary().tags
end

-- Menu label for a desktop; the selected one is marked. Terminus is
-- monospaced, so the two-space pad keeps unmarked names aligned.
function desktops.menu_label(t, suffix)
    return (t.selected and "• " or "  ") .. t.name .. (suffix or "")
end

-- Send `c` to desktop `t` and follow it there.
function desktops.move_client(c, t)
    if not (c.valid and t) then return end
    c:move_to_tag(t)
    t:view_only()
    client.focus = c
    c:raise()
end

-- The selected project desktop, or nil when on a standard one. With `s`, also
-- nil unless `s` is the primary screen.
function desktops.current_project(s)
    if s and s ~= primary() then return end
    local t = primary().selected_tag
    if t and is_project[t] then
        return t
    end
end

-- Pick a desktop to go to. Typing a new name creates it. When on a project
-- desktop, the list also offers to close it.
function desktops.picker()
    local items = desktop_names()
    local current = desktops.current_project()
    if current then
        table.insert(items, CLOSE_PREFIX .. current.name)
    end
    dmenu("Desktop:", items, function(choice)
        if current and choice == CLOSE_PREFIX .. current.name then
            desktops.close(current)
        else
            desktops.go(choice)
        end
    end)
end

-- Pick a desktop to send the focused window to, and follow it there.
function desktops.move_picker()
    local c = client.focus
    if not c then return end
    dmenu("Move window to:", desktop_names(), function(choice)
        if not c.valid then return end
        desktops.move_client(c, desktops.go(choice))
    end)
end

-- Ask for a name in a popup centered on the focused screen and create that
-- desktop.
function desktops.prompt_new()
    local s = awful.screen.focused()
    local textbox = wibox.widget.textbox()
    local pad = math.floor(beautiful.menu_height / 3)
    local popup = awful.popup {
        widget = {
            textbox,
            margins = pad,
            widget = wibox.container.margin,
        },
        screen = s,
        placement = awful.placement.centered,
        ontop = true,
        visible = true,
        -- Fixed width so the popup doesn't jump around as the name grows.
        minimum_width = math.floor(s.workarea.width / 3),
        maximum_width = math.floor(s.workarea.width / 3),
        bg = beautiful.menu_bg_normal or beautiful.bg_normal,
        fg = beautiful.menu_fg_normal or beautiful.fg_normal,
        border_width = beautiful.menu_border_width,
        border_color = beautiful.menu_border_color,
    }
    focus_border.grab(popup)
    awful.prompt.run {
        prompt = "New desktop: ",
        textbox = textbox,
        exe_callback = desktops.go,
        done_callback = function()
            popup.visible = false
            focus_border.release(popup)
        end,
    }
end

-- The "▾ N" button that lists project desktops in a dropdown.
function desktops.more_widget(s)
    local label = wibox.widget.textbox()
    local widget = wibox.widget {
        label,
        widget = wibox.container.background,
    }
    local menu

    widget:buttons(gears.table.join(
        awful.button({}, 1, function()
            if menu and menu.wibox.visible then
                menu:hide()
                menu = nil
                return
            end
            local tags = projects()
            local items = {}
            for _, t in ipairs(tags) do
                table.insert(items, {
                    desktops.menu_label(t, " (" .. #t:clients() .. ")"),
                    function() t:view_only() end,
                })
            end
            menu = awful.menu({ items = items })
            -- Right-click closes an empty desktop. awful.menu's own
            -- right-click binding on the item still hides the menu.
            for i, t in ipairs(tags) do
                menu.items[i].widget:buttons(awful.button({}, 3, function()
                    if #t:clients() == 0 then
                        desktops.close(t)
                    end
                end))
            end
            menu:show()
        end)
    ))

    table.insert(more_widgets, { label = label, widget = widget, screen = s })
    update_more()
    return widget
end

-- Call after the standard tags exist and before windows are managed.
-- `opts.dmenu` is the dmenu command, `opts.fallback` the desktop that
-- windows of a closed project desktop move to.
function desktops.setup(opts)
    config = opts

    local saved = awesome.get_xproperty(XPROP)
    if saved and saved ~= "" then
        for name in saved:gmatch("[^\n]+") do
            if not find(name) then
                add(name)
            end
        end
    end
    update_more()
    screen.connect_signal("primary_changed", update_more)
end

return desktops

-- Named spillover desktops for awesome 4.3
--
-- Spillover desktops are extra tags created on demand, after the standard
-- ones. The taglist only shows a spillover desktop while it's selected; the
-- rest are listed in a dropdown. Their names are saved in an X property on
-- the root window, along with each one's layout, so they survive
-- `awesome.restart()`.
--
-- Spillover desktops live together on one "home" screen: the primary when the
-- first one is created, after that wherever they actually are. They stay put
-- if the primary changes and only move when their screen is unplugged. The
-- dropdown is on the home screen's bar, so they can't become unreachable.

local awful = require("awful")
local gears = require("gears")
local wibox = require("wibox")
local beautiful = require("beautiful")
local focus_border = require("leaf.focus_border")

local desktops = {}

local XPROP = "_LEAF_DESKTOPS"
awesome.register_xproperty(XPROP, "string")

local CLOSE_PREFIX = "✕ close "

local is_spillover = setmetatable({}, { __mode = "k" })
local config = {}
local more_widgets = {}

local function primary()
    return screen.primary or screen[1]
end

local function spillovers()
    local list = {}
    for s in screen do
        for _, t in ipairs(s.tags) do
            if is_spillover[t] then
                table.insert(list, t)
            end
        end
    end
    return list
end

-- The screen holding the spillover desktops, or the primary when there are
-- none.
local function home()
    local t = spillovers()[1]
    return t and t.screen or primary()
end

-- Spillover desktops are matched on any screen; standard ones on the home
-- screen.
local function find(name)
    for _, t in ipairs(spillovers()) do
        if t.name == name then return t end
    end
    for _, t in ipairs(home().tags) do
        if t.name == name then return t end
    end
end

-- View `t` and move focus to its screen if it's elsewhere.
local function show(t)
    t:view_only()
    if awful.screen.focused() ~= t.screen then
        awful.screen.focus(t.screen)
    end
end

-- One "name\tlayout" line per desktop; layouts are stored by name.
local function save()
    local lines = {}
    for _, t in ipairs(spillovers()) do
        local layout = t.layout and t.layout.name or ""
        table.insert(lines, t.name .. "\t" .. layout)
    end
    awesome.set_xproperty(XPROP, table.concat(lines, "\n"))
end

local function layout_named(name)
    for _, l in ipairs(awful.layout.layouts) do
        if l.name == name then return l end
    end
end

local function update_more()
    local list = spillovers()
    local holds = {}
    for _, t in ipairs(list) do
        holds[t.screen] = true
    end
    for _, w in ipairs(more_widgets) do
        w.label:set_text(" ▾ " .. #list .. " ")
        w.widget.visible = holds[w.screen] or false
    end
end

local function add(name, layout)
    local t = awful.tag.add(name, {
        screen = home(),
        layout = layout or awful.layout.layouts[1],
    })
    is_spillover[t] = true
    return t
end

-- Go to the desktop called `name`, creating a spillover desktop if needed.
function desktops.go(name)
    name = name and name:match("^%s*(.-)%s*$")
    if not name or name == "" then return end
    local t = find(name)
    if not t then
        -- New desktops inherit the layout of the one currently visible.
        local current = home().selected_tag
        t = add(name, current and current.layout)
        save()
        update_more()
    end
    show(t)
    return t
end

-- Close spillover desktop `t`; its windows move to the fallback desktop.
function desktops.close(t)
    if not (t and is_spillover[t]) then return end
    local fallback
    for _, ft in ipairs(t.screen.tags) do
        if ft.name == config.fallback then fallback = ft end
    end
    fallback = fallback or t.screen.tags[1]
    local was_selected = t.selected
    if t:delete(fallback, true) then
        is_spillover[t] = nil
        if was_selected then
            fallback:view_only()
        end
        save()
        update_more()
    end
end

-- Taglist filter: standard desktops, plus a spillover desktop while selected.
function desktops.taglist_filter(t)
    return not is_spillover[t] or t.selected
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
    for _, t in ipairs(home().tags) do
        table.insert(names, t.name)
    end
    return names
end

-- All desktops, standard and spillover, in taglist order.
function desktops.list()
    return home().tags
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

-- The spillover desktop selected on screen `s` (default: the home screen), or
-- nil when it's showing a standard one.
function desktops.current_spillover(s)
    local t = (s or home()).selected_tag
    if t and is_spillover[t] then
        return t
    end
end

-- Pick a desktop to go to. Typing a new name creates it. When on a spillover
-- desktop, the list also offers to close it.
function desktops.picker()
    local items = desktop_names()
    local current = desktops.current_spillover()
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

-- The "▾ N" button that lists spillover desktops in a dropdown.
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
            local tags = spillovers()
            local items = {}
            for _, t in ipairs(tags) do
                table.insert(items, {
                    desktops.menu_label(t, " (" .. #t:clients() .. ")"),
                    function() show(t) end,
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
-- windows of a closed spillover desktop move to.
function desktops.setup(opts)
    config = opts

    local saved = awesome.get_xproperty(XPROP)
    if saved and saved ~= "" then
        for line in saved:gmatch("[^\n]+") do
            -- Lines saved before layouts were stored are just the name.
            local name, layout = line:match("^(.*)\t([^\t]*)$")
            name = name or line
            if not find(name) then
                add(name, layout_named(layout))
            end
        end
    end
    update_more()

    tag.connect_signal("property::layout", function(t)
        if is_spillover[t] then save() end
    end)

    tag.connect_signal("property::screen", update_more)

    -- When a screen is unplugged awful deletes any tag that no handler moves
    -- off it, so rescue spillover desktops, preferring the primary.
    local rescued = {}
    tag.connect_signal("request::screen", function(t)
        if not is_spillover[t] then return end
        local target = primary()
        if target == t.screen then
            for s in screen do
                if s ~= t.screen then target = s break end
            end
        end
        if target ~= t.screen then
            t.screen = target
            table.insert(rescued, t)
        end
    end)
    -- Moving a selected tag makes awful restore the old screen's tag history,
    -- which can re-select tags that already moved and leave the new screen
    -- showing two desktops. Deselect them once the whole batch has moved.
    screen.connect_signal("removed", function()
        gears.timer.delayed_call(function()
            for _, t in ipairs(rescued) do
                t.selected = false
            end
            rescued = {}
            update_more()
        end)
    end)
end

return desktops

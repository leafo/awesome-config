-- Window switcher: lists every window grouped the way they're arranged
-- (screen, then desktop in taglist order, then windows in layout order, tab
-- stacks kept together). Typing filters it; Enter jumps.

local awful = require("awful")
local gears = require("gears")
local wibox = require("wibox")
local beautiful = require("beautiful")
local tabs = require("leaf.tabs")
local picker = require("leaf.picker")

local markup, span, set = picker.markup, picker.span, picker.set

local class_widths = {}
local measure_box = wibox.widget.textbox()

local function listable(c)
    return c.valid and c.type ~= "desktop" and c.type ~= "dock"
end

local function screen_name(s)
    for name in pairs(s.outputs or {}) do
        return name
    end
    return "screen " .. s.index
end

-- Windows of desktop `t` in layout order. A tab stack is placed at its front
-- window's slot, members in tab-bar order.
local function desktop_windows(s, t)
    local rows, done = {}, {}
    local function add(c, pos, front)
        done[c] = true
        table.insert(rows, { client = c, tag = t, stack = pos, front = front })
    end
    local all = client.get(s)
    for _, c in ipairs(all) do
        if not done[c] and listable(c) and c.first_tag == t then
            local members, front = tabs.stack(c)
            if not members then
                add(c)
            elseif c == front then
                local stacked = {}
                for _, m in ipairs(members) do
                    if listable(m) and m.first_tag == t then
                        table.insert(stacked, m)
                    end
                end
                for i, m in ipairs(stacked) do
                    local pos = (#stacked == 1 and nil)
                        or (i == 1 and "first")
                        or (i == #stacked and "last")
                        or "mid"
                    add(m, pos, m == front)
                end
            end
        end
    end
    -- Background tabs whose front window is somewhere else still get listed.
    for _, c in ipairs(all) do
        if not done[c] and listable(c) and c.first_tag == t then
            add(c)
        end
    end
    return rows
end

-- Every non-empty desktop as { screen, tag, windows }, in screen and taglist
-- order. Windows that fit under no desktop, such as untagged ones, go in a
-- last group so every window stays reachable.
local function collect()
    local groups, placed = {}, {}
    for s in screen do
        for _, t in ipairs(s.tags) do
            local rows = desktop_windows(s, t)
            if #rows > 0 then
                table.insert(groups, { screen = s, tag = t, windows = rows })
                for _, row in ipairs(rows) do placed[row.client] = true end
            end
        end
    end
    local other = { name = "other" }
    local rows = {}
    for _, c in ipairs(client.get()) do
        if listable(c) and not placed[c] then
            table.insert(rows, { client = c, tag = other })
        end
    end
    if #rows > 0 then
        table.insert(groups, { tag = other, windows = rows })
    end
    return groups
end

-- Terminals that run one process per window, so the window's process has a
-- single child: the shell or program it was started with. Terminals that can
-- share a process across windows (urxvtd, kitty --single-instance) are left
-- out, since their windows can't be told apart this way.
local terminal_classes = {
    alacritty = true, foot = true, xterm = true, ["st-256color"] = true,
}

local shells = {
    bash = true, zsh = true, fish = true, sh = true, dash = true, ksh = true,
    tcsh = true, nu = true, xonsh = true,
}

local function read(path)
    local f = io.open(path)
    if not f then return end
    local data = f:read("*a")
    f:close()
    return data
end

local function cmdline(pid)
    local cmd = read("/proc/" .. pid .. "/cmdline")
    if not cmd or cmd == "" then return end
    cmd = cmd:gsub("%z+$", ""):gsub("%c", " "):gsub("^%S*/", "")
    -- Arguments can be any bytes; invalid UTF-8 would make Pango reject the
    -- row's markup.
    if not utf8.len(cmd) then cmd = cmd:gsub("[\128-\255]", "?") end
    return cmd
end

-- Command running in the foreground of a terminal window, or nil for an idle
-- shell or a window that isn't a terminal. The child's stat names the process
-- group that owns the terminal; its leader's cmdline is the command.
local function foreground(c)
    if not c.pid or not terminal_classes[(c.class or ""):lower()] then return end
    local children = read("/proc/" .. c.pid .. "/task/" .. c.pid .. "/children") or ""
    local child, extra = children:match("(%d+)%s+(%d+)")
    if extra then return end
    child = children:match("%d+")
    if not child then return end
    local stat = read("/proc/" .. child .. "/stat")
    if not stat then return end
    -- The name in parentheses is free-form and can itself contain ") ", so
    -- split at the last one. After it: state ppid pgrp session tty_nr tpgid.
    local name, rest = stat:match("^%d+ %((.*)%)(.*)$")
    local tpgid = rest and rest:match("^%s+%S+%s+%S+%s+%S+%s+%S+%s+%S+%s+(%-?%d+)")
    if not tpgid or tonumber(tpgid) <= 0 then return end
    if tpgid == child then
        -- The child owns the terminal: an idle shell, or a program started
        -- directly with -e.
        if shells[name] then return end
        return cmdline(child)
    end
    return cmdline(tpgid)
end

-- Shortened for display only; matching uses the full command.
local function short(cmd)
    local cut = utf8.offset(cmd, 41)
    if cut and cut <= #cmd then return cmd:sub(1, cut - 1) .. "…" end
    return cmd
end

-- Cached per window and title for the life of one open: a foreground change
-- usually retitles the window, and keystrokes then skip the /proc reads.
local function foreground_cached(state, c)
    local entry = state.foreground[c]
    if not entry or entry.name ~= c.name then
        entry = { name = c.name, cmd = foreground(c) }
        state.foreground[c] = entry
    end
    return entry.cmd
end

local function matches(row, terms)
    local c = row.client
    return picker.matches(row.tag.name .. " " .. (c.class or "") .. " "
        .. (c.name or "") .. " " .. (row.cmd or ""), terms)
end

-- Visible desktops for `terms`. A tab stack is kept whole when any member
-- matches, so the stack still reads as one unit.
local function filter(groups, terms)
    if #terms == 0 then return groups end
    local out = {}
    for _, g in ipairs(groups) do
        local keep, i = {}, 1
        while i <= #g.windows do
            local row = g.windows[i]
            if row.stack == "first" then
                local j = i
                while g.windows[j + 1] and g.windows[j].stack ~= "last" do
                    j = j + 1
                end
                local any = false
                for k = i, j do
                    g.windows[k].matched = matches(g.windows[k], terms)
                    any = any or g.windows[k].matched
                end
                if any then
                    for k = i, j do table.insert(keep, g.windows[k]) end
                end
                i = j + 1
            else
                row.matched = matches(row, terms)
                if row.matched then table.insert(keep, row) end
                i = i + 1
            end
        end
        if #keep > 0 then
            table.insert(out, { screen = g.screen, tag = g.tag, windows = keep })
        end
    end
    return out
end

-- Reads `row` at draw time, so a reused slot only needs a redraw.
local function bracket(row, color, w)
    local widget = wibox.widget.base.make_widget()
    function widget:fit(_, _, h) return w, h end
    function widget:draw(_, cr, _, h)
        if not row.stack then return end
        cr:set_source(gears.color(color))
        local y0 = row.stack == "first" and h / 2 or 0
        local y1 = row.stack == "last" and h / 2 or h
        cr:rectangle(0, y0, 3, y1 - y0)
        cr:fill()
        if row.front then
            cr:arc(10, h / 2, 3, 0, 2 * math.pi)
            cr:fill()
        end
    end
    return widget
end

local function show_kind(slot, kind, widget, left)
    if slot.kind ~= kind then
        slot.kind = kind
        slot.margin.widget = widget
    end
    set(slot.margin, "left", left)
end

local spec = {
    live = {
        "manage", "unmanage", "property::name", "property::minimized",
        "tagged", "untagged",
    },
}

function spec.prompt()
    return "Window: "
end

function spec.open(state)
    local s = state.screen
    state.foreground = setmetatable({}, { __mode = "k" })
    state.class_w = 0
    for _, c in ipairs(client.get()) do
        local class = c.class or ""
        local key = s.dpi .. ":" .. class
        if not class_widths[key] then
            -- This box is made at load time, before the theme sets its font.
            measure_box.font = beautiful.font
            measure_box.text = class
            class_widths[key] = measure_box:get_preferred_size(s)
        end
        state.class_w = math.max(state.class_w, class_widths[key])
    end
end

-- Screen and desktop headings, then windows; windows are keyed by client.
function spec.lines(state)
    local lines, last_screen = {}, nil
    local groups = collect()
    for _, g in ipairs(groups) do
        for _, row in ipairs(g.windows) do
            row.cmd = foreground_cached(state, row.client)
        end
    end
    for _, g in ipairs(filter(groups, state.terms)) do
        if state.multi and g.screen and g.screen ~= last_screen then
            table.insert(lines, { kind = "screen", screen = g.screen })
            last_screen = g.screen
        end
        table.insert(lines, { kind = "desktop", tag = g.tag })
        for _, row in ipairs(g.windows) do
            table.insert(lines, { kind = "window", row = row, key = row.client })
        end
    end
    return lines
end

function spec.initial(state, lines)
    if state.query == "" then return client.focus end
    for _, l in ipairs(lines) do
        if l.kind == "window" and l.row.matched then return l.key end
    end
end

function spec.new_slot(theme)
    local slot = {}
    slot.screen_label = wibox.widget.textbox()
    slot.screen_w = wibox.widget {
        slot.screen_label,
        {
            {
                orientation = "horizontal",
                thickness = 1,
                color = theme.dim,
                widget = wibox.widget.separator,
            },
            left = theme.pad,
            widget = wibox.container.margin,
        },
        nil,
        layout = wibox.layout.align.horizontal,
    }
    slot.desktop_name = wibox.widget.textbox()
    slot.desktop_layout = wibox.widget.textbox()
    slot.desktop_w = wibox.widget {
        slot.desktop_name,
        nil,
        slot.desktop_layout,
        layout = wibox.layout.align.horizontal,
    }
    slot.icon_place = wibox.container.place()
    slot.icon_place.valign = "center"
    slot.icon_place.forced_width = theme.row_h - 8
    slot.class = wibox.widget.textbox()
    slot.bracket = bracket(slot, theme.accent, theme.pad + 8)
    slot.title = wibox.widget.textbox()
    slot.title.ellipsize = "end"
    slot.cmd = wibox.widget.textbox()
    slot.cmd.ellipsize = "end"
    -- Capped so a long command can't squeeze the title out of the row.
    slot.cmd_limit = wibox.container.constraint(slot.cmd, "max")
    slot.cmd_margin = wibox.container.margin(slot.cmd_limit)
    slot.window_w = wibox.widget {
        slot.icon_place,
        slot.class,
        slot.bracket,
        -- The title takes the space left of the command and is the one cut
        -- short, so the command stays readable.
        {
            nil,
            slot.title,
            slot.cmd_margin,
            layout = wibox.layout.align.horizontal,
        },
        spacing = theme.pad,
        fill_space = true,
        layout = wibox.layout.fixed.horizontal,
    }
    slot.margin = wibox.container.margin(nil, 0, theme.pad)
    slot.widget = slot.margin
    return slot
end

function spec.fill(slot, l, ctx)
    local theme, state, terms = ctx.theme, ctx.state, ctx.terms
    local pad, dim, accent = theme.pad, theme.dim, theme.accent
    local indent = state.multi and theme.row_h or math.floor(theme.row_h / 2)
    if l.kind == "screen" then
        show_kind(slot, "screen", slot.screen_w, pad)
        slot.screen_label.markup = span(dim, gears.string.xml_escape(screen_name(l.screen):upper()))
    elseif l.kind == "desktop" then
        show_kind(slot, "desktop", slot.desktop_w, state.multi and indent or pad)
        slot.desktop_name.markup = "<b>" .. markup(l.tag.name, terms, accent) .. "</b>"
        slot.desktop_layout.markup = span(dim,
            gears.string.xml_escape(l.tag.layout and l.tag.layout.name or ""))
    else
        local row = l.row
        local c = row.client
        local fg = ctx.selected and beautiful.fg_focus
            or (c.minimized and dim)
            or beautiful.fg_normal
        local class_fg = ctx.selected and beautiful.fg_focus or dim
        local title = (c.name or ""):gsub("[\r\n]", " ")
        show_kind(slot, "window", slot.window_w, indent + pad)
        set(slot.class, "forced_width", state.class_w)
        -- awesome 4.3's clienticon errors on any icon change while an
        -- instance has no client, so it's only made once there is one.
        if slot.icon then
            slot.icon.client = c
        else
            slot.icon = awful.widget.clienticon(c)
            slot.icon.forced_width = theme.row_h - 8
            slot.icon.forced_height = theme.row_h - 8
            slot.icon_place.widget = slot.icon
        end
        slot.class.markup = span(class_fg, markup(c.class or "", terms, accent))
        slot.title.markup = span(fg, markup(title, terms, accent))
        slot.cmd.markup = row.cmd and span(class_fg, markup(short(row.cmd), terms, accent)) or ""
        -- Only leave a gap when there's a command, or titles lose that width.
        set(slot.cmd_margin, "left", row.cmd and theme.pad * 2 or 0)
        set(slot.cmd_limit, "width", math.floor(state.screen.workarea.width / 2 * 0.3))
        if slot.stack ~= row.stack or slot.front ~= row.front then
            slot.stack, slot.front = row.stack, row.front
            slot.bracket:emit_signal("widget::redraw_needed")
        end
    end
end

-- jump_to switches desktop and screen, unminimizes, and emits
-- request::activate, which leaf.tabs uses to bring a background tab to the
-- front.
function spec.pick(c)
    if c.valid then c:jump_to() end
end

return picker.new(spec)

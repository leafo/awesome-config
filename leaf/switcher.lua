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

local function matches(row, terms)
    local c = row.client
    return picker.matches(row.tag.name .. " " .. (c.class or "") .. " " .. (c.name or ""), terms)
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
    for _, g in ipairs(filter(collect(), state.terms)) do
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
    slot.window_w = wibox.widget {
        slot.icon_place,
        slot.class,
        slot.bracket,
        slot.title,
        spacing = theme.pad,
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

-- Window switcher: a centered popup listing every window grouped the way
-- they're arranged (screen, then desktop in taglist order, then windows in
-- layout order, tab stacks kept together). Typing filters it; Enter jumps.

local awful = require("awful")
local gears = require("gears")
local wibox = require("wibox")
local beautiful = require("beautiful")
local focus_border = require("leaf.focus_border")
local tabs = require("leaf.tabs")

local switcher = {}

-- Closes the open switcher, if any.
local close_active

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

local function terms_of(query)
    local terms = {}
    for term in query:lower():gmatch("%S+") do
        table.insert(terms, term)
    end
    return terms
end

-- Byte ranges of each term's occurrences in `text`.
local function find_ranges(text, terms)
    local ranges = {}
    local lower = text:lower()
    for _, term in ipairs(terms) do
        local from = 1
        while true do
            local a, b = lower:find(term, from, true)
            if not a then break end
            table.insert(ranges, { a, b })
            from = b + 1
        end
    end
    table.sort(ranges, function(x, y) return x[1] < y[1] end)
    local merged = {}
    for _, r in ipairs(ranges) do
        local last = merged[#merged]
        if last and r[1] <= last[2] + 1 then
            last[2] = math.max(last[2], r[2])
        else
            table.insert(merged, { r[1], r[2] })
        end
    end
    return merged
end

local function markup(text, terms, color)
    local ranges = find_ranges(text, terms)
    local out, pos = {}, 1
    for _, r in ipairs(ranges) do
        if r[1] >= pos then
            table.insert(out, gears.string.xml_escape(text:sub(pos, r[1] - 1)))
            table.insert(out, '<span underline="single" underline_color="'
                .. color .. '">'
                .. gears.string.xml_escape(text:sub(r[1], r[2])) .. "</span>")
            pos = r[2] + 1
        end
    end
    table.insert(out, gears.string.xml_escape(text:sub(pos)))
    return table.concat(out)
end

local function matches(row, terms)
    local c = row.client
    local hay = (row.tag.name .. " " .. (c.class or "") .. " " .. (c.name or "")):lower()
    for _, term in ipairs(terms) do
        if not hay:find(term, 1, true) then return false end
    end
    return true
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

function switcher.hide()
    if close_active then close_active() end
end

function switcher.show()
    if close_active then return end
    local s = awful.screen.focused()
    local row_h = beautiful.menu_height
    local pad = math.floor(row_h / 3)
    local accent = beautiful.border_focus
    local dim = beautiful.border_normal
    local width = math.floor(s.workarea.width / 2)
    local max_lines = math.floor(s.workarea.height * 0.7 / row_h)

    local prompt_box = wibox.widget.textbox()
    local list = wibox.layout.fixed.vertical()
    local list_area = wibox.container.margin(list, 0, 0, pad / 2, pad)
    local popup = awful.popup {
        widget = {
            {
                { prompt_box, margins = pad, widget = wibox.container.margin },
                {
                    orientation = "horizontal",
                    forced_height = 1,
                    color = dim,
                    widget = wibox.widget.separator,
                },
                list_area,
                layout = wibox.layout.fixed.vertical,
            },
            forced_width = width,
            widget = wibox.container.constraint,
        },
        screen = s,
        placement = awful.placement.centered,
        ontop = true,
        visible = true,
        bg = beautiful.menu_bg_normal or beautiful.bg_normal,
        fg = beautiful.menu_fg_normal or beautiful.fg_normal,
        border_width = beautiful.menu_border_width,
        border_color = beautiful.menu_border_color,
    }
    focus_border.grab(popup)

    local class_w = 0
    local measure = wibox.widget.textbox()
    for _, c in ipairs(client.get()) do
        measure.text = c.class or ""
        class_w = math.max(class_w, (measure:get_preferred_size(s)))
    end

    local multi = screen.count() > 1
    local query, selected, scroll = "", client.focus, 0

    -- Flatten the groups into display lines; windows are the selectable ones.
    local function lines_of(groups)
        local lines, last_screen = {}, nil
        for _, g in ipairs(groups) do
            if multi and g.screen and g.screen ~= last_screen then
                table.insert(lines, { kind = "screen", screen = g.screen })
                last_screen = g.screen
            end
            table.insert(lines, { kind = "desktop", tag = g.tag })
            for _, row in ipairs(g.windows) do
                table.insert(lines, { kind = "window", row = row })
            end
        end
        return lines
    end

    local lines = {}
    local pick, move

    local function index_of_selected()
        for i, l in ipairs(lines) do
            if l.kind == "window" and l.row.client == selected then return i end
        end
    end

    local function first_window(pred)
        for _, l in ipairs(lines) do
            if l.kind == "window" and (not pred or pred(l.row)) then
                return l.row.client
            end
        end
    end

    local function render()
        local terms = terms_of(query)
        local indent = multi and row_h or math.floor(row_h / 2)
        local sel = index_of_selected() or 1
        if sel <= scroll then scroll = math.max(0, sel - 2) end
        if sel > scroll + max_lines then scroll = sel - max_lines end

        list:reset()
        for i = scroll + 1, math.min(#lines, scroll + max_lines) do
            local l = lines[i]
            local w
            if l.kind == "screen" then
                w = wibox.widget {
                    {
                        markup = '<span foreground="' .. dim .. '">'
                            .. gears.string.xml_escape(screen_name(l.screen):upper())
                            .. "</span>",
                        widget = wibox.widget.textbox,
                    },
                    {
                        {
                            orientation = "horizontal",
                            thickness = 1,
                            color = dim,
                            widget = wibox.widget.separator,
                        },
                        left = pad,
                        widget = wibox.container.margin,
                    },
                    nil,
                    layout = wibox.layout.align.horizontal,
                }
                -- The separator would otherwise claim all the height offered.
                w = wibox.container.margin(w, pad, pad)
                w.forced_height = row_h
            elseif l.kind == "desktop" then
                local layout_name = l.tag.layout and l.tag.layout.name or ""
                w = wibox.widget {
                    {
                        markup = "<b>" .. markup(l.tag.name, terms, accent) .. "</b>",
                        widget = wibox.widget.textbox,
                    },
                    nil,
                    {
                        markup = '<span foreground="' .. dim .. '">'
                            .. gears.string.xml_escape(layout_name) .. "</span>",
                        widget = wibox.widget.textbox,
                    },
                    layout = wibox.layout.align.horizontal,
                }
                w = wibox.container.margin(w, multi and indent or pad, pad)
            else
                local row = l.row
                local c = row.client
                local is_sel = c == selected
                local fg = is_sel and beautiful.fg_focus
                    or (c.minimized and dim)
                    or beautiful.fg_normal
                local class_fg = is_sel and beautiful.fg_focus or dim
                local title = (c.name or ""):gsub("[\r\n]", " ")
                local icon = awful.widget.clienticon(c)
                icon.forced_width = row_h - 8
                icon.forced_height = row_h - 8
                w = wibox.widget {
                    {
                        {
                            { icon, valign = "center", widget = wibox.container.place },
                            {
                                markup = '<span foreground="' .. class_fg .. '">'
                                    .. markup(c.class or "", terms, accent) .. "</span>",
                                forced_width = class_w,
                                widget = wibox.widget.textbox,
                            },
                            bracket(row, accent, pad + 8),
                            {
                                markup = '<span foreground="' .. fg .. '">'
                                    .. markup(title, terms, accent) .. "</span>",
                                ellipsize = "end",
                                widget = wibox.widget.textbox,
                            },
                            spacing = pad,
                            layout = wibox.layout.fixed.horizontal,
                        },
                        left = indent + pad,
                        right = pad,
                        widget = wibox.container.margin,
                    },
                    forced_height = row_h,
                    bg = is_sel and beautiful.bg_focus or nil,
                    widget = wibox.container.background,
                }
                w:buttons(awful.button({}, 1, function() pick(c) end))
            end
            list:add(w)
        end
    end

    local function refresh(keep_selection)
        lines = lines_of(filter(collect(), terms_of(query)))
        if not keep_selection then scroll = 0 end
        scroll = math.max(0, math.min(scroll, #lines - max_lines))
        if not (keep_selection and index_of_selected()) then
            if query == "" then
                selected = client.focus
            else
                selected = first_window(function(row) return row.matched end)
            end
            if not index_of_selected() then selected = first_window() end
        end
        render()
    end

    function move(step)
        local windows = {}
        for _, l in ipairs(lines) do
            if l.kind == "window" then table.insert(windows, l.row.client) end
        end
        if #windows == 0 then return end
        local cur = 1
        for i, c in ipairs(windows) do
            if c == selected then cur = i end
        end
        selected = windows[math.max(1, math.min(#windows, cur + step))]
        render()
    end

    -- Deferred so an unmanaged window is already gone from client.get(), and
    -- coalesced so a burst of title changes rebuilds once.
    local closed, pending = false, false
    local live = function()
        if pending then return end
        pending = true
        gears.timer.delayed_call(function()
            pending = false
            if not closed then refresh(true) end
        end)
    end
    local live_signals = {
        "manage", "unmanage", "property::name", "property::minimized",
        "tagged", "untagged",
    }
    for _, sig in ipairs(live_signals) do
        client.connect_signal(sig, live)
    end

    -- awful.prompt keeps its keygrabber private, so catch it as the prompt
    -- starts it; a mouse pick has to stop it to end the prompt.
    local grabber
    local function close()
        if closed then return end
        closed = true
        close_active = nil
        -- stop(nil) would stop whichever grabber is on top, not ours.
        if grabber then awful.keygrabber.stop(grabber) end
        for _, sig in ipairs(live_signals) do
            client.disconnect_signal(sig, live)
        end
        popup.visible = false
        focus_border.release(popup)
    end
    close_active = close

    -- The jump is deferred past close so an error in jump_to can't leave the
    -- popup up. jump_to switches desktop and screen, unminimizes, and emits
    -- request::activate, which leaf.tabs uses to bring a background tab to
    -- the front.
    function pick(c)
        close()
        gears.timer.delayed_call(function()
            if c and c.valid then c:jump_to() end
        end)
    end

    list_area:buttons(gears.table.join(
        awful.button({}, 4, function() move(-1) end),
        awful.button({}, 5, function() move(1) end)
    ))

    refresh(false)

    local run = awful.keygrabber.run
    awful.keygrabber.run = function(g)
        grabber = g
        return run(g)
    end
    awful.prompt.run {
        prompt = "Window: ",
        textbox = prompt_box,
        changed_callback = function(cmd)
            if cmd ~= query then
                query = cmd
                refresh(false)
            end
        end,
        keypressed_callback = function(mod, key)
            local page = math.max(1, max_lines - 2)
            if key == "Down" or key == "Tab" or (mod.Control and key == "n") then
                move(1)
            elseif key == "Up" or key == "ISO_Left_Tab" or (mod.Control and key == "p") then
                move(-1)
            elseif key == "Next" then
                move(page)
            elseif key == "Prior" then
                move(-page)
            else
                return false
            end
            return true
        end,
        exe_callback = function() pick(selected) end,
        done_callback = close,
    }
    awful.keygrabber.run = run
end

return switcher

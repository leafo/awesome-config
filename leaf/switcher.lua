-- Window switcher: lists every window grouped the way they're arranged
-- (screen, then desktop in taglist order, then windows in layout order, tab
-- stacks kept together). Typing filters it; Enter jumps.
-- show({ current = true }) lists only the focused screen's current desktop.

local gears = require("gears")
local beautiful = require("beautiful")
local lgi = require("lgi")
local cairo = lgi.cairo
local tabs = require("leaf.tabs")
local picker = require("leaf.picker")

local text = picker.text
local matches_lower = picker.matches_lower

local class_widths = {}

local function listable(c)
    return c.valid and c.type ~= "desktop" and c.type ~= "dock"
end

local function screen_name(s)
    for name in pairs(s.outputs or {}) do
        return name
    end
    return "screen " .. s.index
end

-- Client icons already scaled to row size, so a row redraw blits one instead
-- of fetching and downscaling the icon again.
local icon_cache = setmetatable({}, { __mode = "k" })

client.connect_signal("property::icon", function(c)
    icon_cache[c] = nil
end)

local function find_best_icon(sizes, width, height)
    local best, best_size
    for k = 1, #sizes do
        local size = sizes[k]
        if not best then
            best, best_size = k, size
        else
            local best_too_small = best_size[1] < width or best_size[2] < height
            local best_too_large = best_size[1] > width or best_size[2] > height
            local better_bigger = best_too_small and size[1] > best_size[1] and size[2] > best_size[2]
            local better_smaller = best_too_large and size[1] < best_size[1] and size[2] < best_size[2]
                and size[1] >= width and size[2] >= height
            if better_bigger or better_smaller then
                best, best_size = k, size
            end
        end
    end
    return best, best_size
end

local function client_icon_surface(c, size)
    if not c.valid or size <= 0 then return nil end
    local entry = icon_cache[c]
    if entry and entry.size == size then
        return entry.surf or nil
    end
    local sizes = c.icon_sizes
    local index, best
    if sizes then
        index, best = find_best_icon(sizes, size, size)
    end
    if not index or best[1] <= 0 or best[2] <= 0 then
        icon_cache[c] = { size = size, surf = false }
        return nil
    end
    local src = gears.surface(c:get_icon(index))
    local img = cairo.ImageSurface(cairo.Format.ARGB32, size, size)
    local icr = cairo.Context(img)
    local aspect = math.min(size / best[1], size / best[2])
    local dw, dh = best[1] * aspect, best[2] * aspect
    icr:translate((size - dw) / 2, (size - dh) / 2)
    icr:scale(aspect, aspect)
    icr:set_source_surface(src, 0, 0)
    icr:paint()
    icon_cache[c] = { size = size, surf = img }
    return img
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
local function foreground(c, class_lower)
    if not c.pid or not terminal_classes[class_lower] then return end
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
-- usually retitles the window, and other refreshes then skip the /proc reads.
local function foreground_cached(state, c, class_lower, name)
    local entry = state.foreground[c]
    if not entry or entry.name ~= name then
        entry = { name = name, cmd = foreground(c, class_lower) }
        state.foreground[c] = entry
    end
    return entry.cmd
end

local function update_row_fields(state, row)
    local c = row.client
    local raw_name = c.name or ""
    local class = c.class or ""
    local class_lower = class:lower()
    local title = raw_name:gsub("[\r\n]", " ")
    local cmd = foreground_cached(state, c, class_lower, raw_name)
    local short_cmd = cmd and short(cmd) or nil
    local minimized = c.minimized

    local changed = row.class ~= class
        or row.title ~= title
        or row.cmd ~= cmd
        or row.minimized ~= minimized
    if not changed and row.haystack then return false end

    row.class = class
    row.class_lower = class_lower
    row.title = title
    row.title_lower = title:lower()
    row.cmd = cmd
    row.short_cmd = short_cmd
    row.short_cmd_lower = short_cmd and short_cmd:lower() or nil
    row.minimized = minimized
    row.haystack = (row.tag.name .. " " .. class .. " " .. raw_name .. " " .. (cmd or "")):lower()
    if row._line then
        row._line._gen = row._line._gen + 1
    end
    return true
end

local function make_row(state, c, t, pos, front)
    local row = { client = c, tag = t, stack = pos, front = front }
    row._line = { kind = "window", row = row, key = c, _gen = 0 }
    update_row_fields(state, row)
    state.row_by_client[c] = row
    return row
end

-- Windows of desktop `t` in layout order from pre-bucketed `tag_clients`. A
-- tab stack is placed at its front window's slot, members in tab-bar order.
local function desktop_windows(state, t, tag_clients)
    local rows, done = {}, {}
    local function add(c, pos, front)
        done[c] = true
        table.insert(rows, make_row(state, c, t, pos, front))
    end
    for _, c in ipairs(tag_clients) do
        if not done[c] then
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
                for j, m in ipairs(stacked) do
                    local pos = (#stacked == 1 and nil)
                        or (j == 1 and "first")
                        or (j == #stacked and "last")
                        or "mid"
                    add(m, pos, m == front)
                end
            end
        end
    end
    -- Background tabs whose front window is somewhere else still get listed.
    for _, c in ipairs(tag_clients) do
        if not done[c] then add(c) end
    end
    return rows
end

-- Every non-empty desktop as { screen, tag, windows }, in screen and taglist
-- order. Windows that fit under no desktop, such as untagged ones, go in a
-- last group so every window stays reachable. With state.only_tag, just that
-- desktop.
local function collect(state)
    local groups, placed = {}, {}
    local only = state.only_tag
    state.row_by_client = {}
    for s in screen do
        local by_tag = {}
        for _, c in ipairs(client.get(s)) do
            if listable(c) then
                local t = c.first_tag
                if t then
                    local bucket = by_tag[t]
                    if not bucket then
                        bucket = {}
                        by_tag[t] = bucket
                    end
                    table.insert(bucket, c)
                end
            end
        end
        local s_line = { kind = "screen", label = screen_name(s):upper() }
        for _, t in ipairs(s.tags) do
            local bucket = by_tag[t]
            if bucket and (not only or t == only) then
                local rows = desktop_windows(state, t, bucket)
                if #rows > 0 then
                    local g = {
                        screen = s,
                        tag = t,
                        tag_name = t.name,
                        tag_name_lower = t.name:lower(),
                        layout_name = t.layout and t.layout.name or "",
                        windows = rows,
                        _screen_line = s_line,
                    }
                    g._desktop_line = { kind = "desktop", group = g }
                    table.insert(groups, g)
                    for _, row in ipairs(rows) do placed[row.client] = true end
                end
            end
        end
    end
    if only then return groups end
    local other = { name = "other" }
    local rows = {}
    for _, c in ipairs(client.get()) do
        if listable(c) and not placed[c] then
            table.insert(rows, make_row(state, c, other))
        end
    end
    if #rows > 0 then
        local g = {
            tag = other,
            tag_name = other.name,
            tag_name_lower = other.name,
            layout_name = "",
            windows = rows,
        }
        g._desktop_line = { kind = "desktop", group = g }
        table.insert(groups, g)
    end
    return groups
end

-- Visible desktops for `terms`. A tab stack is kept whole when any member
-- matches, so the stack still reads as one unit.
local function filter(groups, terms)
    if #terms == 0 then return groups end
    local out = {}
    for gi = 1, #groups do
        local g = groups[gi]
        local wins = g.windows
        local keep, i = {}, 1
        while i <= #wins do
            local row = wins[i]
            if row.stack == "first" then
                local j = i
                while wins[j + 1] and wins[j].stack ~= "last" do
                    j = j + 1
                end
                local any = false
                for k = i, j do
                    local m = matches_lower(wins[k].haystack, terms)
                    wins[k].matched = m
                    if m then any = true end
                end
                if any then
                    for k = i, j do table.insert(keep, wins[k]) end
                end
                i = j + 1
            else
                local m = matches_lower(row.haystack, terms)
                row.matched = m
                if m then table.insert(keep, row) end
                i = i + 1
            end
        end
        if #keep > 0 then
            table.insert(out, {
                screen = g.screen,
                tag = g.tag,
                windows = keep,
                _screen_line = g._screen_line,
                _desktop_line = g._desktop_line,
            })
        end
    end
    return out
end

local spec = {
    live = {
        "manage", "unmanage", "property::name", "property::minimized",
        "tagged", "untagged",
    },
}

function spec.prompt(state)
    if not state.only_tag then return "Window: " end
    return "Window on " .. gears.string.xml_escape(state.only_tag.name) .. ": "
end

function spec.open(state)
    local s = state.screen
    local dpi = s.dpi
    state.foreground = setmetatable({}, { __mode = "k" })
    state.dirty = {}
    state.class_w = 0
    state.cmd_max_w = math.floor(s.workarea.width / 2 * 0.3)
    local only = state.args.current and s.selected_tag or nil
    state.only_tag = only
    -- One desktop needs no screen heading above it.
    if only then state.multi = false end
    for _, c in ipairs(only and only:clients() or client.get()) do
        local class = c.class or ""
        local key = dpi .. ":" .. class
        local w = class_widths[key]
        if not w then
            w = text.measure(dpi, class, false)
            class_widths[key] = w
        end
        if w > state.class_w then state.class_w = w end
    end
end

-- A retitled or minimized window only needs its own row brought up to date;
-- anything else changes which rows there are. Rows are updated in
-- spec.lines, so a burst of title changes reads /proc once per refresh.
function spec.on_live(state, sig, c)
    local row = state.groups and state.row_by_client[c]
    if row and (sig == "property::name" or sig == "property::minimized") then
        state.dirty[row] = true
    else
        state.groups = nil
    end
end

-- Screen and desktop headings, then windows; windows are keyed by client.
function spec.lines(state)
    if state.groups then
        for row in pairs(state.dirty) do
            if row.client.valid then update_row_fields(state, row) end
        end
    else
        state.groups = collect(state)
    end
    state.dirty = {}
    local lines, last_screen = {}, nil
    for _, g in ipairs(filter(state.groups, state.terms)) do
        if state.multi and g.screen and g.screen ~= last_screen then
            table.insert(lines, g._screen_line)
            last_screen = g.screen
        end
        table.insert(lines, g._desktop_line)
        for _, row in ipairs(g.windows) do
            table.insert(lines, row._line)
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

function spec.draw_row(cr, l, ctx, w, h, dpi)
    local theme, state, terms = ctx.theme, ctx.state, ctx.terms
    local pad, dim, accent = theme.pad, theme.dim, theme.accent
    local indent = state.multi and theme.row_h or math.floor(theme.row_h / 2)

    if l.kind == "screen" then
        local lw = text.draw(cr, dpi, l.label, pad, h, w - 2 * pad, dim)
        local sep_x = pad + lw + pad
        local sep_w = (w - pad) - sep_x
        if sep_w > 0 then
            cr:set_source(gears.color(dim))
            cr:rectangle(sep_x, math.floor(h / 2), sep_w, 1)
            cr:fill()
        end
    elseif l.kind == "desktop" then
        local g = l.group
        local left = state.multi and indent or pad
        local right = w - pad
        local rw = text.draw(cr, dpi, g.layout_name, right, h, right - left, dim, { right = true })
        local name_w = right - left - (rw > 0 and (rw + pad) or 0)
        text.draw(cr, dpi, g.tag_name, left, h, name_w, beautiful.fg_normal,
            { terms = terms, accent = accent, lower = g.tag_name_lower, bold = true })
    else
        local row = l.row
        local fg = ctx.selected and beautiful.fg_focus
            or (row.minimized and dim)
            or beautiful.fg_normal
        local class_fg = ctx.selected and beautiful.fg_focus or dim

        local x = indent + pad
        local icon_sz = theme.row_h - 8
        local surf = client_icon_surface(row.client, icon_sz)
        if surf then
            cr:set_source_surface(surf, x, math.floor((h - icon_sz) / 2))
            cr:paint()
        end
        x = x + icon_sz + pad

        text.draw(cr, dpi, row.class, x, h, state.class_w, class_fg,
            { terms = terms, accent = accent, lower = row.class_lower })
        x = x + state.class_w + pad

        if row.stack then
            cr:set_source(gears.color(accent))
            local y0 = row.stack == "first" and h / 2 or 0
            local y1 = row.stack == "last" and h / 2 or h
            cr:rectangle(x, y0, 3, y1 - y0)
            cr:fill()
            if row.front then
                cr:arc(x + 10, h / 2, 3, 0, 2 * math.pi)
                cr:fill()
            end
        end
        x = x + pad + 8 + pad

        -- The command is capped so it can't squeeze the title out of the
        -- row; the title takes what's left and is the one cut short.
        local right = w - pad
        local title_w = right - x
        if row.short_cmd then
            local cmd_w = text.draw(cr, dpi, row.short_cmd, right, h,
                math.min(state.cmd_max_w, title_w), class_fg,
                { terms = terms, accent = accent, lower = row.short_cmd_lower, right = true })
            if cmd_w > 0 then title_w = title_w - cmd_w - pad * 2 end
        end
        text.draw(cr, dpi, row.title, x, h, title_w, fg,
            { terms = terms, accent = accent, lower = row.title_lower })
    end
end

-- jump_to switches desktop and screen, unminimizes, and emits
-- request::activate, which leaf.tabs uses to bring a background tab to the
-- front.
function spec.pick(c)
    if c.valid then c:jump_to() end
end

return picker.new(spec)

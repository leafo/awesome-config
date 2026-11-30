-- Desktop pickers: go to a desktop (Mod+p) or send the focused window to one
-- and follow it (Mod+Shift+p). Typing a name that doesn't exist offers to
-- create it.

local gears = require("gears")
local wibox = require("wibox")
local beautiful = require("beautiful")
local desktops = require("leaf.desktops")
local picker = require("leaf.picker")

local markup, span = picker.markup, picker.span

local function trimmed(query)
    return query:match("^%s*(.-)%s*$")
end

local function quoted(name)
    return "“" .. gears.string.xml_escape(name) .. "”"
end

local function count_label(t)
    local n = #t:clients()
    if n == 0 then return "empty" end
    return n == 1 and "1 window" or (n .. " windows")
end

local function new_spec(mode)
    local spec = { live = { "manage", "unmanage", "tagged", "untagged" } }

    function spec.open(state)
        if mode == "move" then
            state.client = client.focus
            if not state.client then return false end
        else
            state.closable = desktops.current_spillover()
        end
    end

    function spec.prompt(state)
        if mode == "go" then return "Desktop: " end
        local title = (state.client.name or ""):gsub("[\r\n]", " ")
        -- Cut by characters: cutting by bytes can split a UTF-8 sequence,
        -- and Pango rejects the whole prompt markup.
        local cut = utf8.offset(title, 41)
        if cut and cut <= #title then title = title:sub(1, cut - 1) .. "…" end
        return "Move " .. quoted(title) .. " to: "
    end

    -- Matching desktops keyed by tag, then a "close" row for the current
    -- spillover desktop, then a "create" row when the typed name is new.
    function spec.lines(state)
        local lines, name = {}, trimmed(state.query)
        local exact = false
        for _, t in ipairs(desktops.list()) do
            if t.name:lower() == name:lower() then exact = true end
            if picker.matches(t.name, state.terms) then
                table.insert(lines, { kind = "desktop", tag = t, key = t })
            end
        end
        local t = state.closable
        if t and t.activated and picker.matches("close " .. t.name, state.terms) then
            table.insert(lines, { kind = "close", tag = t, key = "close" })
        end
        if name ~= "" and not exact then
            table.insert(lines, { kind = "create", name = name, key = "create:" .. name })
        end
        return lines
    end

    function spec.initial(state, lines)
        local name = trimmed(state.query)
        if name == "" then
            for _, t in ipairs(desktops.list()) do
                if t.selected then return t end
            end
            return
        end
        -- An exact name wins, then any matching desktop, then closing
        -- (typing "close"), and creating only when nothing else fits.
        local first, close
        for _, l in ipairs(lines) do
            if l.kind == "desktop" then
                if l.tag.name:lower() == name:lower() then return l.key end
                first = first or l.key
            elseif l.kind == "close" then
                close = l.key
            end
        end
        return first or close or ("create:" .. name)
    end

    function spec.new_slot(theme)
        local slot = {}
        slot.mark = wibox.widget.textbox()
        slot.mark.forced_width = theme.row_h / 2
        slot.name = wibox.widget.textbox()
        slot.name.ellipsize = "end"
        slot.layout = wibox.widget.textbox()
        slot.count = wibox.widget.textbox()
        slot.widget = wibox.widget {
            {
                {
                    slot.mark,
                    slot.name,
                    layout = wibox.layout.fixed.horizontal,
                },
                nil,
                {
                    slot.layout,
                    slot.count,
                    spacing = theme.pad * 2,
                    layout = wibox.layout.fixed.horizontal,
                },
                layout = wibox.layout.align.horizontal,
            },
            left = theme.pad,
            right = theme.pad,
            widget = wibox.container.margin,
        }
        return slot
    end

    function spec.fill(slot, l, ctx)
        local theme = ctx.theme
        local fg = ctx.selected and beautiful.fg_focus or beautiful.fg_normal
        local dim = ctx.selected and beautiful.fg_focus or theme.dim
        if l.kind == "desktop" then
            local t = l.tag
            slot.mark.markup = t.selected and span(theme.accent, "•") or ""
            slot.name.markup = span(fg, markup(t.name, ctx.terms, theme.accent))
            slot.layout.markup = span(dim,
                gears.string.xml_escape(t.layout and t.layout.name or ""))
            slot.count.markup = span(dim, count_label(t))
        else
            slot.mark.markup = ""
            local label = l.kind == "create"
                and ("+ create " .. quoted(l.name))
                or ("✕ close " .. quoted(l.tag.name))
            slot.name.markup = span(fg, label)
            slot.layout.markup = ""
            slot.count.markup = ""
        end
    end

    function spec.pick(key, state)
        if mode == "move" and not state.client.valid then return end
        local t
        if key == "close" then
            if state.closable and state.closable.activated then
                desktops.close(state.closable)
            end
            return
        elseif type(key) == "string" then
            t = desktops.go(key:sub(#"create:" + 1))
        else
            t = desktops.go(key.name)
        end
        if mode == "move" and state.client.valid then
            desktops.move_client(state.client, t)
        end
    end

    return spec
end

return {
    go = picker.new(new_spec("go")),
    move = picker.new(new_spec("move")),
}

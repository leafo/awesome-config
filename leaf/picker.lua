-- Centered search popup shared by the window switcher and the desktop
-- pickers: a prompt, a scrolling list of rows, keyboard and mouse picking.
--
-- A picker is made from a spec:
--   prompt(state)          prompt markup
--   open(state)            per-open setup; return false to not open
--   lines(state)           rows to show for state.query; a row with a `key`
--                          is selectable, others are headings
--   initial(state, lines)  key to select after the query changes
--   new_slot(theme)        widgets for one row: { widget = ... }
--   fill(slot, line, ctx)  show `line` in `slot`; ctx.selected, ctx.terms
--   pick(key, state)       run after the popup has closed
--   live                   client signals that should refresh the list
-- Only one picker is open at a time.

local awful = require("awful")
local gears = require("gears")
local wibox = require("wibox")
local beautiful = require("beautiful")
local focus_border = require("leaf.focus_border")

local picker = {}

-- Closes whichever picker is open.
local close_active

function picker.hide()
    if close_active then close_active() end
end

function picker.terms_of(query)
    local terms = {}
    for term in query:lower():gmatch("%S+") do
        table.insert(terms, term)
    end
    return terms
end

function picker.matches(text, terms)
    text = text:lower()
    for _, term in ipairs(terms) do
        if not text:find(term, 1, true) then return false end
    end
    return true
end

-- Byte ranges of each term's occurrences in `text`, overlaps merged.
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

-- Escaped `text` with the parts matching `terms` underlined in `color`.
function picker.markup(text, terms, color)
    local out, pos = {}, 1
    for _, r in ipairs(find_ranges(text, terms)) do
        table.insert(out, gears.string.xml_escape(text:sub(pos, r[1] - 1)))
        table.insert(out, '<span underline="single" underline_color="'
            .. color .. '">'
            .. gears.string.xml_escape(text:sub(r[1], r[2])) .. "</span>")
        pos = r[2] + 1
    end
    table.insert(out, gears.string.xml_escape(text:sub(pos)))
    return table.concat(out)
end

function picker.span(color, text)
    return '<span foreground="' .. color .. '">' .. text .. "</span>"
end

-- Assign only when different; widget setters redraw even on equal values.
function picker.set(obj, key, value)
    if obj[key] ~= value then obj[key] = value end
end

function picker.new(spec)
    local self = {}

    -- The popup, its widgets and the row slots are built on first use and
    -- kept for later opens: creating and first-painting a new popup was most
    -- of the cost of opening.
    local ui
    local open = false

    function self.is_open()
        return open
    end

    local function build_ui(s, theme)
        ui = { slots = {} }
        ui.prompt_box = wibox.widget.textbox()
        ui.list = wibox.layout.fixed.vertical()
        -- Widget sizes are cached by the exact space offered, so rows must be
        -- offered the same size on every pass or each one is measured again:
        -- awful.popup first fits everything at 9999x9999, and a fractional
        -- margin offers 841.5 one time and 841 the next. Exact constraints on
        -- the frame width and list height, and whole-pixel margins, keep the
        -- offer fixed.
        ui.list_box = wibox.container.constraint(ui.list, "exact")
        ui.list_area = wibox.container.margin(ui.list_box, 0, 0, math.floor(theme.pad / 2), theme.pad)
        ui.list_area:buttons(gears.table.join(
            awful.button({}, 4, function() ui.move(-1) end),
            awful.button({}, 5, function() ui.move(1) end)
        ))
        ui.frame = wibox.widget {
            {
                { ui.prompt_box, margins = theme.pad, widget = wibox.container.margin },
                {
                    orientation = "horizontal",
                    forced_height = 1,
                    color = theme.dim,
                    widget = wibox.widget.separator,
                },
                ui.list_area,
                layout = wibox.layout.fixed.vertical,
            },
            strategy = "exact",
            widget = wibox.container.constraint,
        }
        ui.popup = awful.popup {
            widget = ui.frame,
            screen = s,
            placement = awful.placement.centered,
            ontop = true,
            visible = false,
            bg = beautiful.menu_bg_normal or beautiful.bg_normal,
            fg = beautiful.menu_fg_normal or beautiful.fg_normal,
            border_width = beautiful.menu_border_width,
            border_color = beautiful.menu_border_color,
        }
    end

    function self.show(args)
        if close_active then return end
        local s = awful.screen.focused()
        local row_h = beautiful.menu_height
        local theme = {
            row_h = row_h,
            pad = math.floor(row_h / 3),
            accent = beautiful.border_focus,
            dim = beautiful.border_normal,
        }
        local max_lines = math.floor(s.workarea.height * 0.7 / row_h)
        local state = {
            screen = s,
            args = args or {},
            multi = screen.count() > 1,
            query = "",
            terms = {},
        }
        if spec.open and spec.open(state) == false then return end

        if not ui then build_ui(s, theme) end
        local popup, list, slots = ui.popup, ui.list, ui.slots
        ui.frame.width = math.floor(s.workarea.width / 2)
        popup.screen = s

        local lines, selected, scroll = {}, nil, 0

        local function index_of_selected()
            if selected == nil then return end
            for i, l in ipairs(lines) do
                if l.key == selected then return i end
            end
        end

        local function first_key()
            for _, l in ipairs(lines) do
                if l.key ~= nil then return l.key end
            end
        end

        -- Rows are a pool of slots refilled in place. Widget setters skip
        -- unchanged values, so an arrow move only redraws the two rows whose
        -- highlight changed.
        local function new_slot()
            local slot = spec.new_slot(theme)
            slot.bg = wibox.container.background(slot.widget)
            slot.bg.forced_height = row_h
            slot.bg:buttons(awful.button({}, 1, function()
                if slot.key ~= nil then ui.pick(slot.key) end
            end))
            return slot
        end

        local function render()
            local sel = index_of_selected() or 1
            if sel <= scroll then scroll = math.max(0, sel - 2) end
            if sel > scroll + max_lines then scroll = sel - max_lines end

            local n = 0
            for i = scroll + 1, math.min(#lines, scroll + max_lines) do
                n = n + 1
                local slot = slots[n]
                if not slot then
                    slot = new_slot()
                    slots[n] = slot
                    list:add(slot.bg)
                end
                picker.set(slot.bg, "visible", true)
                local line = lines[i]
                local is_sel = line.key ~= nil and line.key == selected
                slot.key = line.key
                spec.fill(slot, line, {
                    selected = is_sel,
                    terms = state.terms,
                    theme = theme,
                    state = state,
                })
                -- background's getter returns a pattern, not the color
                -- string, so track what was applied instead of comparing.
                local bg = is_sel and beautiful.bg_focus or nil
                if slot.applied_bg ~= bg then
                    slot.applied_bg = bg
                    slot.bg.bg = bg
                end
            end
            for j = n + 1, #slots do
                picker.set(slots[j].bg, "visible", false)
            end
        end

        local function refresh(keep_selection)
            state.terms = picker.terms_of(state.query)
            lines = spec.lines(state)
            if not keep_selection then scroll = 0 end
            scroll = math.max(0, math.min(scroll, #lines - max_lines))
            if not (keep_selection and index_of_selected()) then
                selected = spec.initial and spec.initial(state, lines)
                if not index_of_selected() then selected = first_key() end
            end
            render()
        end

        local function move(step)
            local keys, cur = {}, 1
            for _, l in ipairs(lines) do
                if l.key ~= nil then
                    table.insert(keys, l.key)
                    if l.key == selected then cur = #keys end
                end
            end
            if #keys == 0 then return end
            selected = keys[math.max(1, math.min(#keys, cur + step))]
            render()
        end

        -- Deferred so an unmanaged window is already gone from client.get(),
        -- and coalesced so a burst of title changes rebuilds once.
        local closed, pending = false, false
        local function live()
            if pending then return end
            pending = true
            gears.timer.delayed_call(function()
                pending = false
                if not closed then refresh(true) end
            end)
        end
        for _, sig in ipairs(spec.live or {}) do
            client.connect_signal(sig, live)
        end

        -- awful.prompt keeps its keygrabber private, so catch it as the
        -- prompt starts it; a mouse pick has to stop it to end the prompt.
        local grabber
        local function close()
            if closed then return end
            closed = true
            open = false
            close_active = nil
            -- stop(nil) would stop whichever grabber is on top, not ours.
            if grabber then awful.keygrabber.stop(grabber) end
            for _, sig in ipairs(spec.live or {}) do
                client.disconnect_signal(sig, live)
            end
            popup.visible = false
            focus_border.release(popup)
        end
        close_active = close
        open = true

        -- Deferred past close so an error in the action can't leave the
        -- popup up.
        local function pick(key)
            close()
            gears.timer.delayed_call(function()
                if key ~= nil then spec.pick(key, state) end
            end)
        end

        ui.pick, ui.move = pick, move

        -- If opening fails partway, close properly and restore
        -- keygrabber.run: otherwise the picker counts as open and holds focus
        -- until restart.
        local run = awful.keygrabber.run
        local ok, err = pcall(function()
            focus_border.grab(popup)
            refresh(false)
            -- The list keeps its opening height so filtering doesn't resize
            -- and re-center the popup under the cursor; later lines scroll.
            max_lines = math.max(1, math.min(#lines, max_lines))
            ui.list_box.height = max_lines * row_h
            render()
            awful.placement.centered(popup, { parent = s })
            popup.visible = true

            awful.keygrabber.run = function(g)
                grabber = g
                return run(g)
            end
            awful.prompt.run {
                prompt = spec.prompt(state),
                textbox = ui.prompt_box,
                changed_callback = function(cmd)
                    if cmd ~= state.query then
                        state.query = cmd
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
        end)
        awful.keygrabber.run = run
        if not ok then
            close()
            error(err)
        end
    end

    return self
end

return picker

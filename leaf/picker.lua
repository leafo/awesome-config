-- Centered search popup shared by the window switcher and the desktop
-- pickers: a prompt, a scrolling list of rows, keyboard and mouse picking.
--
-- A picker is made from a spec:
--   prompt(state)           prompt markup
--   open(state)             per-open setup; return false to not open
--   live                    client signals that should refresh the list
--   on_live(state, sig, c)  optional; called as each live signal arrives
--   lines(state)            rows to show for state.query; a row with a `key`
--                           is selectable, others are headings. A row is
--                           redrawn when its table or its `_gen` changes.
--   initial(state, lines)   key to select after the query changes
--   draw_row(cr, line, ctx, w, h, dpi)
--                           paint one row over its background with
--                           picker.text; ctx.selected, ctx.terms, ctx.theme,
--                           ctx.state
--   pick(key, state)        run after the popup has closed
-- Only one picker is open at a time.

local awful = require("awful")
local gears = require("gears")
local wibox = require("wibox")
local beautiful = require("beautiful")
local lgi = require("lgi")
local Pango = lgi.Pango
local PangoCairo = lgi.PangoCairo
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

local function terms_equal(a, b)
    if #a ~= #b then return false end
    for i = 1, #a do
        if a[i] ~= b[i] then return false end
    end
    return true
end

function picker.matches_lower(lower, terms)
    for i = 1, #terms do
        if not lower:find(terms[i], 1, true) then return false end
    end
    return true
end

function picker.matches(text, terms)
    return picker.matches_lower(text:lower(), terms)
end

-- Byte ranges of each term's occurrences in `lower`, overlaps merged; nil
-- when nothing matches.
local function find_ranges(lower, terms)
    local ranges = {}
    for _, term in ipairs(terms) do
        local from = 1
        while true do
            local a, b = lower:find(term, from, true)
            if not a then break end
            table.insert(ranges, { a, b })
            from = b + 1
        end
    end
    if #ranges == 0 then return end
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

-- Markup of `text` with the parts matching `terms` underlined in `color`, or
-- nil when nothing matches.
local function highlighted(text, terms, color, lower)
    local ranges = find_ranges(lower or text:lower(), terms)
    if not ranges then return end
    local out, pos = {}, 1
    for _, r in ipairs(ranges) do
        table.insert(out, gears.string.xml_escape(text:sub(pos, r[1] - 1)))
        table.insert(out, '<span underline="single" underline_color="'
            .. color .. '">'
            .. gears.string.xml_escape(text:sub(r[1], r[2])) .. "</span>")
        pos = r[2] + 1
    end
    table.insert(out, gears.string.xml_escape(text:sub(pos)))
    return table.concat(out)
end

-- Rows are drawn with one shared layout instead of a textbox per field.
local pango_ctx = PangoCairo.font_map_get_default():create_context()
local pango_layout = Pango.Layout.new(pango_ctx)
pango_layout:set_ellipsize("END")
pango_layout:set_wrap("WORD_CHAR")

local pango_dpi = -1
local pango_font_name
local pango_font_normal, pango_font_bold
local pango_is_bold = false
local pango_has_attrs = false
local pango_metrics = {}
local pango_cr_ready = false

local function set_plain_text(str)
    pango_layout.text = str
    if pango_has_attrs then
        pango_layout.attributes = nil
        pango_has_attrs = false
    end
end

-- Points the layout at the theme font for `dpi`; returns the height and
-- baseline of a line set in that font alone.
local function ensure_pango(dpi, bold)
    local fname = beautiful.font
    if pango_font_name ~= fname then
        pango_font_name = fname
        pango_font_normal = beautiful.get_font(fname)
        pango_font_bold = pango_font_normal:copy()
        pango_font_bold:set_weight("BOLD")
        pango_is_bold = nil
        pango_metrics = {}
        pango_cr_ready = false
    end
    if pango_dpi ~= dpi then
        pango_dpi = dpi
        pango_ctx:set_resolution(dpi)
        pango_layout:context_changed()
        pango_metrics = {}
        pango_cr_ready = false
    end
    bold = not not bold
    if pango_is_bold ~= bold then
        pango_is_bold = bold
        pango_layout:set_font_description(bold and pango_font_bold or pango_font_normal)
    end
    local m = pango_metrics[bold]
    if not m then
        pango_layout.width = -1
        set_plain_text("Ag")
        local _, logical = pango_layout:get_pixel_extents()
        m = { logical.height, pango_layout:get_baseline() / Pango.SCALE }
        pango_metrics[bold] = m
    end
    return m[1], m[2]
end

local text_helper = {}

function text_helper.measure(dpi, str, bold)
    ensure_pango(dpi, bold)
    pango_layout.width = -1
    set_plain_text(str)
    local _, logical = pango_layout:get_pixel_extents()
    return logical.width, logical.height
end

local no_opts = {}

-- Draws `str` on one line, ellipsized to `max_w` and vertically centered in
-- `row_h`; returns its width. opts:
--   terms, accent  underline the parts matching `terms` in `accent`
--   lower          `str` lowercased, when the caller already has it
--   bold
--   right          end the text at `x` instead of starting it there
function text_helper.draw(cr, dpi, str, x, row_h, max_w, col, opts)
    if not str or str == "" or max_w <= 0 then return 0 end
    opts = opts or no_opts
    local lh, baseline = ensure_pango(dpi, opts.bold)
    pango_layout.width = math.floor(max_w * Pango.SCALE)
    local terms = opts.terms
    local markup = terms and #terms > 0 and highlighted(str, terms, opts.accent, opts.lower)
    local attr, parsed
    if markup then attr, parsed = Pango.parse_markup(markup, -1, 0) end
    if attr then
        pango_layout.text = parsed
        pango_layout.attributes = attr
        pango_has_attrs = true
    else
        set_plain_text(str)
    end
    if not pango_cr_ready then
        cr:update_layout(pango_layout)
        pango_cr_ready = true
    end
    local _, logical = pango_layout:get_pixel_extents()
    cr:set_source(gears.color(col))
    -- A glyph from a taller fallback font grows the line and lowers its
    -- baseline; keep the baseline where the theme font alone would put it.
    local y = (row_h - lh) / 2 + baseline - pango_layout:get_baseline() / Pango.SCALE
    cr:move_to(opts.right and x - logical.width or x, y)
    cr:show_layout(pango_layout)
    return logical.width
end

picker.text = text_helper

-- Signals a busy window can emit many times a second.
local property_signals = {
    ["property::name"] = true,
    ["property::minimized"] = true,
}

-- Flat vertical list of fixed-height row widgets. Never fits its children, so
-- row redraws never trigger hierarchy relayouts.
local function make_row_list(slots)
    local w = wibox.widget.base.make_widget(nil, "picker.row_list")
    w._slots = slots
    w._count = 0
    w._row_h = 20

    function w:fit(_, width, height)
        return width, math.min(height, self._count * self._row_h)
    end

    function w:layout(_, width, _)
        local res = {}
        local rh = self._row_h
        for i = 1, self._count do
            res[i] = wibox.widget.base.place_widget_at(self._slots[i].widget, 0, (i - 1) * rh, width, rh)
        end
        return res
    end

    function w:set_rows(count, row_h)
        if self._count ~= count or self._row_h ~= row_h then
            self._count = count
            self._row_h = row_h
            self:emit_signal("widget::layout_changed")
        end
    end

    return w
end

function picker.new(spec)
    local self = {}

    -- The popup, its prompt and its flat row widgets are built on first use
    -- and kept for later opens.
    local ui
    local open = false

    function self.is_open()
        return open
    end

    local function new_slot()
        local slot = {}
        local widget = wibox.widget.base.make_widget(nil, "picker.row")
        function widget:fit(_, width, height)
            return width, height
        end
        function widget:draw(context, cr, width, height)
            local line = slot._line
            if not line then return end
            if slot._ctx.selected then
                cr:set_source(gears.color(beautiful.bg_focus))
                cr:rectangle(0, 0, width, height)
                cr:fill()
            end
            spec.draw_row(cr, line, slot._ctx, width, height, context.dpi)
        end
        slot.widget = widget
        return slot
    end

    local function build_ui(s, theme)
        ui = { slots = {} }

        -- awful.prompt calls set_font and set_markup on every keystroke, and
        -- both ask for a relayout of the whole popup. The prompt's box is
        -- fixed while open, so repeated fonts are skipped and a new markup
        -- only redraws. set_markup_silently mirrors wibox.widget.textbox's,
        -- minus its widget::layout_changed.
        local prompt_box = wibox.widget.textbox()
        local orig_set_font = prompt_box.set_font
        local orig_set_markup_silently = prompt_box.set_markup_silently
        local applied_font
        function prompt_box:set_font(font)
            if font == applied_font then return end
            applied_font = font
            return orig_set_font(self, font)
        end
        function prompt_box:set_markup_silently(text)
            if not ui.prompt_locked then
                return orig_set_markup_silently(self, text)
            end
            if self._private.markup == text then
                return true
            end
            local attr, parsed = Pango.parse_markup(text, -1, 0)
            if not attr then
                return false, parsed.message or tostring(parsed)
            end
            self._private.markup = text
            self._private.layout.text = parsed
            self._private.layout.attributes = attr
            self:emit_signal("widget::redraw_needed")
            return true
        end
        ui.prompt_box = prompt_box

        ui.list = make_row_list(ui.slots)
        ui.list:connect_signal("button::press", function(_, _, ly, button)
            if button == 1 then
                local idx = math.floor(ly / ui.list._row_h) + 1
                local slot = ui.slots[idx]
                if slot and slot.key ~= nil then ui.pick(slot.key) end
            end
        end)

        ui.list_area = wibox.container.margin(ui.list, 0, 0, math.floor(theme.pad / 2), theme.pad)
        ui.list_area:buttons(gears.table.join(
            awful.button({}, 4, function() ui.move(-1) end),
            awful.button({}, 5, function() ui.move(1) end)
        ))

        ui.prompt_margin = wibox.container.margin(ui.prompt_box, theme.pad, theme.pad, theme.pad, theme.pad)
        ui.sep = wibox.widget {
            orientation = "horizontal",
            forced_height = 1,
            color = theme.dim,
            widget = wibox.widget.separator,
        }
        ui.frame = wibox.widget {
            ui.prompt_margin,
            ui.sep,
            ui.list_area,
            layout = wibox.layout.fixed.vertical,
        }
        ui.popup = wibox {
            widget = ui.frame,
            screen = s,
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
        local popup, slots = ui.popup, ui.slots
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

        local function render()
            local sel = index_of_selected() or 1
            if sel <= scroll then scroll = math.max(0, sel - 2) end
            if sel > scroll + max_lines then scroll = sel - max_lines end

            local n = 0
            for i = scroll + 1, math.min(#lines, scroll + max_lines) do
                n = n + 1
                local slot = slots[n]
                local line = lines[i]
                local is_sel = line.key ~= nil and line.key == selected
                local gen = line._gen or 0
                slot.key = line.key
                if slot._line ~= line
                    or slot._selected ~= is_sel
                    or slot._terms ~= state.terms
                    or slot._state ~= state
                    or slot._gen ~= gen
                then
                    slot._line = line
                    slot._selected = is_sel
                    slot._terms = state.terms
                    slot._state = state
                    slot._gen = gen
                    local ctx = slot._ctx
                    if not ctx then
                        ctx = {}
                        slot._ctx = ctx
                    end
                    ctx.selected = is_sel
                    ctx.terms = state.terms
                    ctx.theme = theme
                    ctx.state = state
                    slot.widget:emit_signal("widget::redraw_needed")
                end
            end
            for j = n + 1, max_lines do
                local slot = slots[j]
                if slot and slot._line ~= nil then
                    slot._line = nil
                    slot._selected = nil
                    slot.key = nil
                    slot.widget:emit_signal("widget::redraw_needed")
                end
            end
        end

        local function refresh(keep_selection, skip_render)
            local new_terms = picker.terms_of(state.query)
            if not terms_equal(new_terms, state.terms) then
                state.terms = new_terms
            end
            lines = spec.lines(state)
            if not keep_selection then scroll = 0 end
            scroll = math.max(0, math.min(scroll, #lines - max_lines))
            if not (keep_selection and index_of_selected()) then
                selected = spec.initial and spec.initial(state, lines)
                if not index_of_selected() then selected = first_key() end
            end
            if not skip_render then render() end
        end

        local closed = false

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

        -- Deferred so an unmanaged window is already gone from client.get().
        -- Property bursts, such as a terminal animating its title, are
        -- throttled so they can't starve typing.
        local live_pending = false
        local prop_timer = nil
        local function do_live_refresh()
            live_pending = false
            if prop_timer then
                prop_timer:stop()
                prop_timer = nil
            end
            if not closed then
                refresh(true)
            end
        end

        local function schedule_live(sig)
            if closed or live_pending then return end
            if property_signals[sig] then
                if prop_timer then return end
                prop_timer = gears.timer.start_new(0.1, function()
                    prop_timer = nil
                    if not closed then do_live_refresh() end
                    return false
                end)
            else
                live_pending = true
                gears.timer.delayed_call(do_live_refresh)
            end
        end

        local live_handlers = {}
        for _, sig in ipairs(spec.live or {}) do
            local fn = function(c)
                if spec.on_live then spec.on_live(state, sig, c) end
                schedule_live(sig)
            end
            live_handlers[sig] = fn
            client.connect_signal(sig, fn)
        end

        -- awful.prompt keeps its keygrabber private, so catch it as the
        -- prompt starts it; a mouse pick has to stop it to end the prompt.
        local grabber
        local function close()
            if closed then return end
            closed = true
            open = false
            close_active = nil
            ui.prompt_locked = false
            if prop_timer then
                prop_timer:stop()
                prop_timer = nil
            end
            -- stop(nil) would stop whichever grabber is on top, not ours.
            if grabber then awful.keygrabber.stop(grabber) end
            for sig, fn in pairs(live_handlers) do
                client.disconnect_signal(sig, fn)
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
            local prompt_markup = spec.prompt(state)
            ui.prompt_locked = false
            ui.prompt_box:set_font(beautiful.font)
            ui.prompt_box:set_markup(prompt_markup .. " ")
            local _, prompt_h = ui.prompt_box:get_preferred_size(s)
            prompt_h = math.max(1, math.ceil(prompt_h))
            if ui.prompt_box.forced_height ~= prompt_h then
                ui.prompt_box.forced_height = prompt_h
            end

            refresh(false, true)
            -- The list keeps its opening height so filtering doesn't resize
            -- and re-center the popup under the cursor; later lines scroll.
            max_lines = math.max(1, math.min(#lines, max_lines))
            for i = 1, max_lines do
                if not slots[i] then slots[i] = new_slot() end
            end
            ui.list:set_rows(max_lines, row_h)
            render()

            local popup_w = math.floor(s.workarea.width / 2)
            local _, popup_h = ui.frame:fit({ dpi = s.dpi, screen = s }, popup_w, 9999)
            popup:geometry({ width = popup_w, height = popup_h })
            awful.placement.centered(popup, { parent = s })
            ui.prompt_locked = true
            popup.visible = true

            awful.keygrabber.run = function(g)
                grabber = g
                return run(g)
            end
            awful.prompt.run {
                prompt = prompt_markup,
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

-- While a menu or prompt popup holds the keyboard, it carries the focus border
-- and the focused client is drawn with the normal border.
--
-- Holders are a set rather than a flag because they overlap: picking
-- "new desktop…" opens the desktop picker before the menu that launched it
-- hides.

local beautiful = require("beautiful")

local focus_border = {}

local holders = {}

function focus_border.update(c)
    c = c or client.focus
    if c then
        c.border_color = next(holders) and beautiful.border_normal
            or beautiful.border_focus
    end
end

-- Whether a menu or popup currently holds the keyboard.
function focus_border.held()
    return next(holders) ~= nil
end

function focus_border.grab(holder)
    holders[holder] = true
    focus_border.update()
end

function focus_border.release(holder)
    holders[holder] = nil
    focus_border.update()
end

return focus_border

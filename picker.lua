-- Rex-facing I/O for quick select: read the focused pane's screen, load the
-- extraction logic, and show the picker
---@diagnostic disable: undefined-global

-- Resolve this file's directory, so the checkout can live anywhere.
-- Rex's chunkname is the bare path; standard Lua uses "@path" and some use "=name"
local src = debug.getinfo(1, "S").source or ""
local dir = src:match("^@(.*)[/\\]") or src:match("^=(.*)[/\\]") or src:match("^(.*)[/\\]") or "./"
local quick_select = dofile(dir .. "/extract.lua")

-- Show the picker. Returns nil when the user cancelled (not an error)
local function pick(title, items)
	local sel, why = rex.ui.pick({ title = title, placeholder = "Filter", items = items })
	if not sel and why ~= "cancelled" then
		error("Quick Select: could not show the picker: " .. tostring(why), 0)
	end
	return sel
end

local function read_screen()
	local r, ferr = rex.block.call("com.superlogical.terminal", "format", { format = "text" })
	if not (r and r.content) then
		error("Failed to read screen text: " .. tostring(ferr), 0)
	end
	-- format returns the whole scrollback and there is no API for just the
	-- viewport. The screen is the last `rows` lines of the buffer, so cut from
	-- the tail (up to 4 UTF-8 bytes per cell) and drop the partial lines
	-- shortcut: lines longer than 4 bytes/cell (e.g. ZWJ emoji runs) eat into the top of the screen
	-- shortcut: format does not return trailing blank screen lines, so blank bottom rows let lines off-screen in. Needs a viewport-limited format/capture API to fix
	local size = rex.block.call("com.superlogical.terminal", "size", {})
	local rows = size and size.rows or 96
	local cols = size and size.columns or 80
	return quick_select.last_lines(r.content:sub(-(rows * (cols * 4 + 1))), rows)
end

return { extract = quick_select.extract, read_screen = read_screen, pick = pick }

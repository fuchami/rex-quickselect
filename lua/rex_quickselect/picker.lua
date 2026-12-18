-- Rex-facing I/O for quick select: read the focused pane's text, show the
-- picker, and return the chosen item
---@diagnostic disable: undefined-global

local quick_select = require("rex_quickselect.extract")

local TERMINAL = "com.superlogical.terminal"
-- Search the last 512 KiB of the pane text. The oldest scrollback past this is ignored.
-- shortcut: only the newest MAX_SCROLLBACK bytes are searched; scan the head too if old links matter
local MAX_SCROLLBACK = 524288
-- format returns the first part of the text, plus its total size and a blob id when cut
local HEAD_BYTES = 4096
-- blob_read's cap per reply
local BLOB_BYTES = 983040

-- Show the picker. Returns nil when the user cancelled (not an error)
local function pick(title, items)
	local display = {}
	for i, it in ipairs(items) do
		display[i] = { id = it.id, title = it.title, subtitle = it.subtitle, icon = it.icon, detail = it.detail }
	end
	local sel, why = rex.ui.pick({ title = title, placeholder = "Filter", items = display })
	if sel == nil then
		if why ~= "cancelled" then
			error("Quick Select: could not show the picker: " .. tostring(why), 0)
		end
		return nil
	end
	for _, it in ipairs(items) do
		if it.id == sel then
			return it
		end
	end
	return nil
end

local function read_screen()
	local r, ferr = rex.block.call(TERMINAL, "format", { format = "text", unwrap = true, max_bytes = HEAD_BYTES })
	if not (r and r.content) then
		error("Failed to read screen text: " .. tostring(ferr), 0)
	end
	if r.id == nil then
		return r.content
	end
	local total = r.total or 0
	local start = math.max(0, total - MAX_SCROLLBACK - 1)
	local parts, offset, first = {}, start, true
	while true do
		local b, berr = rex.block.call(TERMINAL, "blob_read", { id = r.id, offset = offset, max_bytes = BLOB_BYTES })
		if not (b and b.data) then
			error("Failed to read screen text: " .. tostring(berr), 0)
		end
		local data, used = b.data, #b.data
		if first then
			first = false
			local cut = 0
			-- a read starting mid-character gets one U+FFFD per cut byte
			while data:sub(1, 3) == "\239\191\189" do
				data = data:sub(4)
				cut = cut + 1
			end
			used = #data + cut
		end
		parts[#parts + 1] = data
		offset = offset + used
		if b.eof or used == 0 then
			break
		end
	end
	local text = table.concat(parts)
	if start > 0 then
		-- drop the line cut at the front
		local nl = text:find("\n", 1, true)
		if nl then
			return text:sub(nl + 1)
		end
		return (text:sub(-MAX_SCROLLBACK):gsub("^\239\191\189+", ""):gsub("^[\128-\191]+", ""))
	end
	return text
end

return { extract = quick_select.extract, read_screen = read_screen, pick = pick }

-- Verify picker.read_screen's tail read, picker.pick's item mapping and setup's
-- pattern checks with a fake rex global (no Rex needed)
-- Run: lua tests/picker_test.lua

local here = (arg and arg[0] and arg[0]:match("^(.*)/")) or "."
local root = here .. "/.."
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path

local LIMIT = 524288
local CHUNK = 100000
local REPLACEMENT = "\239\191\189" -- U+FFFD

local text = ""
local calls = {}

-- Like the terminal: bytes cut inside a character become one U+FFFD each,
-- and a reply never ends partway through a character.
local function slice(offset, stop)
	local i = offset
	local parts = {}
	while i < stop do
		local b = text:byte(i + 1)
		if b < 0x80 or b >= 0xC0 then
			break
		end
		parts[#parts + 1] = REPLACEMENT
		i = i + 1
	end
	parts[#parts + 1] = text:sub(i + 1, stop)
	return table.concat(parts)
end

rex = {
	block = {
		call = function(_, method, args)
			calls[#calls + 1] = method
			if method == "format" then
				assert(args.format == "text" and args.unwrap == true, "format uses text and unwrap")
				local n = math.min(args.max_bytes, #text)
				local r = { content = text:sub(1, n) }
				if n < #text then
					r.id, r.total, r.eof = 1, #text, false
				end
				return r
			end
			assert(method == "blob_read", "unexpected call: " .. tostring(method))
			local stop = math.min(#text, args.offset + math.min(args.max_bytes, CHUNK))
			local next_b = text:byte(stop + 1)
			while stop > args.offset and next_b and next_b >= 0x80 and next_b <= 0xBF do
				stop = stop - 1
				next_b = text:byte(stop + 1)
			end
			return { id = 1, data = slice(args.offset, stop), eof = stop >= #text, total = #text }
		end,
	},
	ui = {
		pick = function()
			return "id2"
		end,
	},
	action = function() end,
	bind = function() end,
}

local picker = require("rex_quickselect.picker")

local function read(t)
	text = t
	calls = {}
	return picker.read_screen()
end

-- small pane: format returns everything, no blob_read
local small = "hello\nworld\n"
assert(read(small) == small, "small text comes from format")
assert(#calls == 1 and calls[1] == "format", "no blob_read for small text")

-- large pane: only the newest LIMIT bytes are read, partial first line dropped
local big = "OLD\n" .. string.rep("a", LIMIT - 1) .. "\nNEW\n"
assert(read(big) == "NEW\n", "keeps the tail after dropping the cut line")
assert(calls[1] == "format" and calls[2] == "blob_read" and #calls > 2, "loops blob_read until eof")

-- size boundaries
local at = string.rep("x", LIMIT - 1) .. "\n"
assert(#at == LIMIT, "at length")
assert(read(at) == at, "total == LIMIT returns whole text")
assert(read(at:sub(2)) == at:sub(2), "total == LIMIT - 1 returns whole text")
assert(read("a" .. at) == "a" .. at, "total == LIMIT + 1 returns whole text")
local over = "cutline\n" .. string.rep("y", LIMIT - 6)
assert(#over == LIMIT + 2, "over length")
assert(read(over) == over:sub(9), "total == LIMIT + 2 drops the cut first line")

-- boundary exactly at a newline keeps the first line after it
local rest = "FIRST\n" .. string.rep("x", LIMIT - #"FIRST\n" - #"LAST\n") .. "LAST\n"
assert(#rest == LIMIT, "rest length")
assert(read("OLD\n" .. rest) == rest, "a newline at the boundary keeps the next line")

-- a cut inside a multi-byte character is replaced and dropped cleanly
local tail = string.rep("b", 990) .. "\nEND\n"
local utf8_text = "\240\159\152\128" .. string.rep("a", LIMIT - 998) .. "\n" .. tail
assert(#utf8_text == LIMIT + 2, "utf8 text length: " .. #utf8_text)
assert(read(utf8_text) == tail, "cut inside a multi-byte character keeps the rest")

-- pick returns the whole item for the chosen id
local items = {
	{ id = "id1", title = "one", detail = "URL", icon = "link", target = "id1", kind = "url" },
	{ id = "id2", title = "two", detail = "Link", icon = "link", subtitle = "line", target = "https://x", kind = "url" },
}
local chosen = picker.pick("t", items)
assert(chosen and chosen.id == "id2" and chosen.target == "https://x", "pick maps the id back to the item")

-- setup checks pattern config up front
local plugin = require("rex_quickselect.init")
local ok, err = pcall(plugin.setup, { patterns = { { match = "^(%u+)$", url = "https://x/%1" } } })
assert(ok, "valid patterns pass setup: " .. tostring(err))
ok, err = pcall(plugin.setup, { patterns = { { match = "^(%u+)$" } } })
assert(not ok and tostring(err):find("patterns%[1%]") ~= nil, "missing url is rejected at setup")
ok = pcall(plugin.setup, { patterns = { { match = "(", url = "u" } } })
assert(not ok, "invalid Lua pattern is rejected at setup")

print("OK")
